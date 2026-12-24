// UIKit owns the live surfaces. The same renderer, without a view or display link, writes the
// Lock Screen movie in SGShaderPortClip.m. All view and library access stays on main.
#import "SGPortHost.h"
#import "SGPortPerformance.h"
#import <CoreMotion/CoreMotion.h>
#import "Core/SGCore.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

SGPortFrame SGPortSnapshot(CGSize size, CGFloat scale, BOOL lyrics) {
    SPTPlayerState *state = SGPlayerState();
    NSString *uri = SGURIString(state.track.URI);
    SGPortFrame frame = {
        .size = size, .scale = scale, .position = state.position, .duration = state.duration,
        .playing = state.isPlaying && !state.isPaused, .rate = state.playbackSpeed,
        .reduceMotion = UIAccessibilityIsReduceMotionEnabled(), .focusLine = -1,
        .trackSeed = (uri.hash & 0xffffff) / 16777216.f,
    };
    if (lyrics) {
        NSString *track = SGKaraokePlayingTrack();
        NSArray<SGKaraokeLine *> *lines = track ? SGKaraokeLinesForTrack(track) : nil;
        NSInteger ms = SGKaraokePositionMs();
        frame.lineCount = lines.count;
        if (ms >= 0 && lines.count && lines.firstObject.timing != SGKaraokeTimingNone) {
            ms -= SGKaraokeDelayMs();
            NSInteger index = SGKaraokeLeadLine(lines, ms);
            frame.focusLine = index;
            if (index >= 0) frame.sinceLine = MAX(0, ms - lines[index].start) / 1000.f;
            if (index + 1 < frame.lineCount) frame.nextLineIn = MAX(0, lines[index + 1].start - ms) / 1000.f;
        }
    }
    return frame;
}

// The redesign's visualizer owns the audio tap; only read its latest analysis here.
enum { SGPortBands = 24 };
extern uint64_t SGRSpectrumRead(float levels[SGPortBands]);

SGShaderPortFeed *SGShaderPortCurrentFeed(void) {
    static SGShaderPortFeed *feed;
    if (!feed) feed = [SGShaderPortFeed new];
    return feed;
}

// A renderer owns mutable frame textures. Warm one per selection and transfer
// it to the first surface only; concurrent surfaces still get their own.
@interface SGPortPreparation : NSObject
@property (nonatomic, strong) SGPortShader *shader;
@property (nonatomic, strong) SGPortRenderer *renderer;
@property (nonatomic, copy) void (^deliver)(SGPortRenderer *);
@end
@implementation SGPortPreparation
@end

static SGPortPreparation *prepared[SGShaderPortSpotLockScreen + 1];

void SGShaderPortPrepare(SGShaderPortSpot spot, SGPortShader *shader) {
    if (spot != SGShaderPortSpotPlayer && spot != SGShaderPortSpotLyrics) return;
    if (SGCloverPaused()) shader = nil;
    if (prepared[spot].shader == shader) return;
    prepared[spot] = nil;
    if (!shader || shader.problem) return;
    SGPortPreparation *job = [SGPortPreparation new];
    prepared[spot] = job;
    job.shader = shader;
    __weak SGPortPreparation *weak = job;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (!weak) return;
        SGPortRenderer *renderer = [[SGPortRenderer alloc] initWithShader:shader];
        dispatch_async(dispatch_get_main_queue(), ^{
            SGPortPreparation *result = weak;
            if (result.deliver) result.deliver(renderer);
            else result.renderer = renderer;
        });
    });
}

// Whatever is kept for a later surface costs GPU memory. Gone with the player and when iOS runs low.
static void dropPrepared(void) {
    for (int i = 0; i <= SGShaderPortSpotLockScreen; i++) prepared[i] = nil;
}

@interface SGShaderPortView : UIView <UIGestureRecognizerDelegate, SGPlayerStateObserver>
@property (nonatomic) BOOL replacesCover;
@property (nonatomic, readonly) SGPortShader *shader;
- (instancetype)initWithShader:(SGPortShader *)shader;
- (void)makeWayFor:(SGPortShader *)next;
@end

static char kViewKey, kSpotKey, kTopKey;

// Main-thread only. A selection does not take over until its lyrics view can render.
static NSHashTable<UIView *> *activeLyrics;

static BOOL shaderVisible(UIView *view) {
    for (UIView *host = view; host; host = host.superview) {
        if (host.hidden || host.alpha < .01) return NO;
    }
    return YES;
}

static BOOL lyricsCoverPlayer(UIWindow *window) {
    for (UIView *lyrics in activeLyrics) {
        UIWindow *other = lyrics.window;
        if (!other || !shaderVisible(lyrics)) continue;
        if (other == window || (other.windowScene && other.windowScene == window.windowScene &&
                                other.windowLevel > window.windowLevel)) return YES;
    }
    return NO;
}

@implementation SGShaderPortView {
    SGPortPreparation *_preparation;
    SGPortRenderer *_renderer;
    CADisplayLink *_link;
    CFTimeInterval _started, _lastFrame, _frozenAt;
    float _frameRate;
    SGPerformanceLimits _limits;
    BOOL _idle;
    double _idlePosition;
    BOOL _observesPlayer;
    uint32_t _index;
    uint64_t _analysis;
    float _levels[3];
    float _spectrum[128], _wave[256], _keys[12], _pulse, _average, _bpm, _motion;
    NSUInteger _beats;
    CFTimeInterval _beatAt, _trackAt, _sampleAt;
    UITapGestureRecognizer *_tap;
    CGPoint _tapUV;
    CFTimeInterval _tapAt;
    NSUInteger _tapCount, _tapStreak, _newTaps;
    NSString *_track;
    CMMotionManager *_tilt;
    AVPlayerItemVideoOutput *_output;
    __weak AVPlayerItem *_item;
    CVMetalTextureCacheRef _cache;
    CVMetalTextureRef _video;
    __weak id<SGPortLyricsHost> _page;
    __weak UIView *_canvas;
    CAMetalLayer *_backdrop;
    BOOL _noDrawable, _reading, _makesWay, _gpuFailed;
#ifdef SG_SHADER_COMPANION
    BOOL _ownsField;
#endif
    SGKaraokeLine *_line;
    NSArray<SGKaraokeLine *> *_lyricSource;
    NSInteger _lyricFocus;
    CFTimeInterval _askLyricsAt;
}

+ (Class)layerClass { return CAMetalLayer.class; }

- (instancetype)initWithShader:(SGPortShader *)shader {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _shader = shader;
#ifdef SG_SHADER_COMPANION
    // Older hosts without transport callbacks keep their display-link fallback.
    void (*observe)(id<SGPlayerStateObserver>) = ShaderHostSymbol("SGAddPlayerStateObserver");
    _observesPlayer = observe != NULL;
    if (observe) observe(self);
#else
    _observesPlayer = YES;
    SGAddPlayerStateObserver(self);
#endif
    self.userInteractionEnabled = NO;
    self.opaque = NO;
    self.backgroundColor = UIColor.clearColor;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[UIApplicationDidBecomeActiveNotification, UIApplicationWillResignActiveNotification,
                             UIApplicationDidEnterBackgroundNotification, NSProcessInfoPowerStateDidChangeNotification,
                             NSProcessInfoThermalStateDidChangeNotification, SGPerformanceChanged])
        [center addObserver:self selector:@selector(stateChanged:) name:name object:nil];

    if (!shader.builtInPrism)
        [center addObserver:self selector:@selector(feedChanged:) name:SGShaderPortPaletteReadyNotification object:nil];

    // Compilation can take much longer than a layout pass. If a picker or rescan replaces this
    // view before it finishes, the weak reference prevents a stale result getting attached.
    __weak SGShaderPortView *weak = self;
    SGPortPreparation *job = prepared[shader.spot];
    if (job.shader == shader) {
        prepared[shader.spot] = nil;
        if (job.renderer) [self compiled:job.renderer];
        else {
            _preparation = job;
            job.deliver = ^(SGPortRenderer *renderer) { [weak compiled:renderer]; };
        }
    } else {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            SGPortRenderer *renderer = [[SGPortRenderer alloc] initWithShader:shader];
            dispatch_async(dispatch_get_main_queue(), ^{ [weak compiled:renderer]; });
        });
    }
    return self;
}

- (void)fail:(NSString *)message {
    _shader.problem = message ?: @"Metal failed to render this shader.";
    SGLog(@"shader port: %@ failed: %@", SGShaderPortLogName(_shader), SGShaderPortLogProblem(_shader.problem));
    [self updateMotion];
    [self.superview setNeedsLayout];
    [self removeFromSuperview];
}

// A GPU error can come from other work on the phone, so a shader gets one more try in each launch.
- (void)gpuFailed:(NSString *)message {
    if (_gpuFailed) return; // the frames that were under way fail with it
    _gpuFailed = YES;
    static NSMutableSet<NSString *> *failed;
    if (!failed) failed = [NSMutableSet set];
    NSString *key = [NSString stringWithFormat:@"%ld:%@", (long)_shader.spot, _shader.identifier];
    if ([failed containsObject:key]) { [self fail:message]; return; }
    [failed addObject:key];
    SGLog(@"shader port: %@ failed once, trying again: %@", SGShaderPortLogName(_shader), SGShaderPortLogProblem(message));
    UIView *host = self.superview;
    [self stop];
    if (objc_getAssociatedObject(host, &kViewKey) == self)
        objc_setAssociatedObject(host, &kViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self removeFromSuperview];
    [host setNeedsLayout];
    [host.superview setNeedsLayout];
}

// The player's field swaps between the Player and the Lyrics shader. The compiled one that makes way is kept for the
// way back, without its surface, while the other one draws. Not with more than 16 MB of images.
- (void)makeWayFor:(SGPortShader *)next {
    _makesWay = YES;
    [self stop];
    [self removeFromSuperview];
    // Another pick for the same spot, or the library was read again since: this one is not asked for anymore.
    if (next.spot == _shader.spot || SGShaderPortPick(_shader.spot) != _shader) return;
    if (!_renderer || _shader.problem || prepared[_shader.spot].shader == _shader || [_renderer rest] > 16 << 20) return;
    SGPortPreparation *job = [SGPortPreparation new];
    job.shader = _shader;
    job.renderer = _renderer;
    prepared[_shader.spot] = job;
}

- (void)compiled:(SGPortRenderer *)renderer {
    _preparation = nil;
    if (renderer.problem || !renderer) { [self fail:renderer.problem]; return; }
    _renderer = renderer;
    CAMetalLayer *metal = (CAMetalLayer *)self.layer;
    metal.device = renderer.device;
    metal.pixelFormat = MTLPixelFormatBGRA8Unorm;
    metal.framebufferOnly = !renderer.feedback;
    metal.opaque = NO;
    _started = CACurrentMediaTime();
    NSArray *uses = _shader.manifest[@"uses"];
    if ([uses isKindOfClass:NSArray.class] && [uses containsObject:@"tilt"]) {
        _tilt = [CMMotionManager new];
    }
    [self applyProfile];
    [self updateMotion];
}

- (void)applyProfile {
    if (!_renderer) return;
    SGPerformanceMode mode = SGSelectedMode();
    _limits = SGLimits(mode == SGAutomatic ? SGDeviceMode(_renderer.device) : mode,
                       NSProcessInfo.processInfo.thermalState);
    _renderer.backgroundScale = MIN(_shader.backgroundScale ?: 1, _limits.scale);
    [self setNeedsLayout];
    [self wakeFrame];
    _idle = NO;
    _idlePosition = -INFINITY;
    _frameRate = 0;
}

- (void)stateChanged:(NSNotification *)note {
    if ([note.name isEqualToString:UIApplicationWillResignActiveNotification] && NSThread.isMainThread)
        [self stop];
    else dispatch_async(dispatch_get_main_queue(), ^{
        [self applyProfile];
        [self updateMotion];
    });
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (void)recordTap:(UITapGestureRecognizer *)gesture {
    CGPoint p = [gesture locationInView:self];
    if (!_reading || !CGRectContainsPoint(self.bounds,p)) return;
    CFTimeInterval now = CACurrentMediaTime();
    _tapStreak = now-_tapAt < .35 ? _tapStreak+1 : 1;
    _tapAt = now;
    _tapUV = CGPointMake(p.x/self.bounds.size.width,1-p.y/self.bounds.size.height);
    _tapCount++;
    _newTaps++;
}

- (void)readInputs:(BOOL)active {
    if (active == _reading) return;
    _reading = active;
    SGRShaderAudio(active);
    if (active && _shader.spot == SGShaderPortSpotPlayer &&
        [_shader.manifest[@"uses"] isKindOfClass:NSArray.class] && [_shader.manifest[@"uses"] containsObject:@"touch"]) {
        _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(recordTap:)];
        _tap.delegate = self;
        _tap.cancelsTouchesInView = NO;
        _tap.delaysTouchesEnded = NO;
        [self.window addGestureRecognizer:_tap];
    } else {
        [_tap.view removeGestureRecognizer:_tap];
        _tap = nil;
    }
    if (active) {
        if (_tilt.deviceMotionAvailable && !UIAccessibilityIsReduceMotionEnabled()) [_tilt startDeviceMotionUpdates];
    } else {
        [_tilt stopDeviceMotionUpdates];
        [self detachVideo];
    }
}

- (void)stop {
#ifdef SG_SHADER_COMPANION
    ShaderHostOwnField(self, nil);
    _ownsField = NO;
    self.hidden = YES;
#endif
    if (_shader.spot == SGShaderPortSpotLyrics) [activeLyrics removeObject:self];
    [_backdrop removeFromSuperlayer];
    _canvas = nil;
    self.replacesCover = NO;
    [self readInputs:NO];
    [_link invalidate];
    _link = nil;
    _frozenAt = 0;
    [_page sg_restoreWords];
    _page = nil;
    _renderer.lines = nil;
    if (_shader.linePass || _shader.workshop) self.hidden = YES;
}

- (void)setReplacesCover:(BOOL)active {
    if (_replacesCover == active) return;
    _replacesCover = active;
#ifdef SG_SHADER_COMPANION
    ShaderHostCoverChanged(self.superview);
#endif
    [self.superview setNeedsLayout];
    [self.superview.superview setNeedsLayout];
}

// A paused player keeps its last drawable. Track changes, resizing and new
// artwork can request a single frame without polling the playback clock.
- (void)wakeFrame {
    if (!_link.paused) return;
    CFTimeInterval now = CACurrentMediaTime();
    _started += now - _frozenAt;
    _lastFrame = now;
    _frozenAt = 0;
    _link.paused = NO;
}

- (void)freeze {
    [self readInputs:NO];
    _frozenAt = CACurrentMediaTime();
    _link.paused = YES;
}

- (void)feedChanged:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_renderer.wantsClip) [self wakeFrame];
    });
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (!self.window) return;
    [self updateMotion];
    if (!_link) return;
    if (state.isPlaying && !state.isPaused) [self wakeFrame];
    else if (![_track isEqual:SGURIString(state.track.URI)] || self.hidden) [self wakeFrame];
    else if (!_link.paused) [self freeze];
}

- (void)updateMotion {
    SPTPlayerState *state = SGPlayerState();
    // A frozen lyric overlay would obstruct scrolling and scrubbing.
    if (!_renderer || _shader.problem || !self.window || CGRectIsEmpty(self.bounds) ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive || SGCloverPaused() ||
        (_observesPlayer && _shader.spot == SGShaderPortSpotLyrics && (!state.isPlaying || state.isPaused))) {
        [self stop];
        return;
    }
    BOOL fresh = !_link;
    if (fresh) {
        _idle = NO;
        _idlePosition = -INFINITY;
        self.hidden = NO;
        _lastFrame = CACurrentMediaTime();
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
    }
    float rate = MIN(ceil(_shader.fps ?: 60), self.window.screen.maximumFramesPerSecond);
    rate = MIN(rate, _limits.fps);
    if (NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateFair) rate = MIN(rate, 20.f);
    if (fresh || _frameRate != rate) {
        _frameRate = MAX(1.f, rate);
        _link.preferredFrameRateRange = CAFrameRateRangeMake(MIN(15.f, _frameRate), _frameRate, _frameRate);
        _tilt.deviceMotionUpdateInterval = 1. / MIN(_limits.motionHz, _frameRate);
    }
    if (fresh) [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window && !_makesWay) dropPrepared();
    if (_shader.backgroundPass && self.window) [self.superview setNeedsLayout];
    [self setNeedsLayout];
    [self updateMotion];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CAMetalLayer *metal = (CAMetalLayer *)self.layer;
    CGFloat factor = _shader.scale ?: 1;
    if (_shader.spot == SGShaderPortSpotPlayer && _limits.scale > 0) factor = MIN(factor, _limits.scale);
    CGFloat scale = (self.window.screen.scale ?: self.contentScaleFactor) * factor;
    metal.contentsScale = scale;
    CGSize size = self.bounds.size;
    CGSize pixels = CGSizeMake(MAX(1, round(size.width * scale)), MAX(1, round(size.height * scale)));
    if (!CGSizeEqualToSize(metal.drawableSize, pixels)) {
        metal.drawableSize = pixels;
        _idlePosition = -INFINITY;
        if (_idle) { _idle = NO; _frameRate = 0; }
        [self wakeFrame];
    }
    [self updateMotion];
}

- (void)detachVideo {
    if (_output && [_item.outputs containsObject:_output]) [_item removeOutput:_output];
    _output = nil;
    _item = nil;
    _renderer.clip = nil;
    if (_video) { CFRelease(_video); _video = NULL; }
    if (_cache) { CFRelease(_cache); _cache = NULL; }
}

// The stage is between the title and scrubber. Its background belongs behind
// both, so use a separate drawable without moving the interactive lyrics view.
- (id<CAMetalDrawable>)backdropFor:(SGPortFrame *)frame {
    if (!_shader.backgroundPass) return nil;
    UIView *page = self.superview;
    if (!_canvas || _canvas.window != self.window) {
#ifdef SG_SHADER_COMPANION
        if (_ownsField) ShaderHostOwnField(self, nil);
        _ownsField = NO;
#endif
        [_backdrop removeFromSuperlayer];
        _canvas = SGRShaderLyricsCanvas(page);
    }
    UIView *canvas = _canvas;
    if (!canvas || canvas.window != self.window) return nil;
    if (!_backdrop) {
        _backdrop = [CAMetalLayer layer];
        _backdrop.device = _renderer.device;
        _backdrop.pixelFormat = MTLPixelFormatBGRA8Unorm;
        _backdrop.framebufferOnly = !_renderer.feedback;
        _backdrop.opaque = NO;
    }
    CGRect full = [canvas convertRect:self.window.bounds fromView:self.window];
    if (CGRectIsEmpty(full)) return nil;
    CGSize pixels = CGSizeMake(MAX(1,round(full.size.width*frame->scale)),MAX(1,round(full.size.height*frame->scale)));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_backdrop.superlayer != canvas.layer) {
        if ([page isDescendantOfView:canvas])
            [canvas.layer insertSublayer:_backdrop atIndex:0];
        else {
            _backdrop.zPosition = 2;
            [canvas.layer addSublayer:_backdrop];
        }
    }
    if (!CGRectEqualToRect(_backdrop.frame,full)) _backdrop.frame = full;
    if (!CGSizeEqualToSize(_backdrop.drawableSize,pixels)) _backdrop.drawableSize = pixels;
    if (_backdrop.hidden) _backdrop.hidden = NO;
    [CATransaction commit];
    id<CAMetalDrawable> drawable = [_backdrop nextDrawable];
    if (!drawable) return nil;
    return drawable;
}

- (void)placeLinesInWindow:(SGPortFrame *)frame {
    UIView *page = self.superview;
    CGPoint offset = CGPointMake(-self.frame.origin.x,-self.frame.origin.y);
    _renderer.stagePixels = CGRectMake(offset.x*frame->scale,offset.y*frame->scale,
                                       page.bounds.size.width*frame->scale,page.bounds.size.height*frame->scale);
    frame->anchor += offset.y;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    frame->safeArea = (simd_float4){safe.top,safe.right,safe.bottom,safe.left};
    for (SGPortLine *item in _renderer.lines) {
        SGPortLineRecord r = item.record;
        r.rect.x += offset.x;
        r.rect.y += offset.y;
        item.record = r;
    }
}

- (void)videoAt:(CFTimeInterval)time {
    AVPlayerItem *item = SGRShaderMotionItem();
    if (_item != item || (!item && _output)) {
        [self detachVideo];
        if (!item || CVMetalTextureCacheCreate(NULL,NULL,_renderer.device,NULL,&_cache) != kCVReturnSuccess) return;
        _item = item;
        _output = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{
            (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferMetalCompatibilityKey:@YES}];
        [item addOutput:_output];
    }
    if (!_output) return;
    CMTime when = [_output itemTimeForHostTime:time];
    if (![_output hasNewPixelBufferForItemTime:when]) return;
    CVPixelBufferRef pixels = [_output copyPixelBufferForItemTime:when itemTimeForDisplay:NULL];
    if (!pixels) return;
    CVMetalTextureRef next = NULL;
    if (CVMetalTextureCacheCreateTextureFromImage(NULL,_cache,pixels,NULL,MTLPixelFormatBGRA8Unorm,
        CVPixelBufferGetWidth(pixels),CVPixelBufferGetHeight(pixels),0,&next) == kCVReturnSuccess) {
        if (_video) CFRelease(_video);
        _video = next;
        _renderer.clip = CVMetalTextureGetTexture(next);
    }
    CVPixelBufferRelease(pixels);
}

- (void)audio:(SGPortFrame *)frame at:(CFTimeInterval)now {
    float bands[SGPortBands];
    uint64_t analysis = SGRSpectrumRead(bands);
    if (_shader.builtInPrism) {
        if (analysis != _analysis && frame->playing) {
            _analysis = analysis;
            _sampleAt = now;
            _levels[0] = 0;
            for (int i=0; i<8; i++) _levels[0] += fmaxf(0,(bands[i]+60)/60)/8;
        } else if (!frame->playing || now-_sampleAt > .1) {
            _levels[0] *= .88f;
        }
        frame->bass = MIN(1,_levels[0]);
        return;
    }
    if (analysis != _analysis && frame->playing) {
        _analysis = analysis;
        _sampleAt = now;
        SGRSpectrumShaderRead(_spectrum,_wave,_keys);
        memset(_levels,0,sizeof(_levels));
        for (int i=0; i<SGPortBands; i++) _levels[i/8] += fmaxf(0,(bands[i]+60)/60)/8;
        float kick = _levels[0];
        if (kick > .12 && kick > _average*1.25 && now-_beatAt > .27) {
            double interval = now-_beatAt;
            if (interval < 1.1) _bpm = _bpm ? _bpm*.8+12/interval : 60/interval;
            _beatAt = now;
            _pulse = 1;
            _beats++;
        }
        _average += (kick-_average)*.12f;
    } else if (!frame->playing || now-_sampleAt > .1) {
        for (int i=0; i<3; i++) _levels[i] *= .88f;
        for (int i=0; i<128; i++) _spectrum[i] *= .88f;
        memset(_wave,0,sizeof(_wave));
        memset(_keys,0,sizeof(_keys));
    }
    frame->bass = MIN(1,_levels[0]);
    frame->mid = MIN(1,_levels[1]);
    frame->treble = MIN(1,_levels[2]);
    frame->bpm = _bpm;
    frame->beat = _pulse;
    frame->beatCount = _beats;
    frame->beatPhase = fmin(1,(now-_beatAt)*_bpm/60);
    frame->beatConfidence = _bpm && frame->playing ? fmax(0,1-fmax(0,now-_beatAt-60/_bpm)) : 0;
    _pulse *= expf(-frame->delta*6);
    memcpy(frame->keys,_keys,sizeof(_keys));
    [_renderer takeSound:_spectrum wave:_wave];
}

- (void)playerLyrics:(SGPortFrame *)frame at:(CFTimeInterval)now {
    NSString *track = SGKaraokePlayingTrack();
    NSArray<SGKaraokeLine *> *lines = track ? SGKaraokeLinesForTrack(track) : nil;
    if (track && !lines && now >= _askLyricsAt) {
        _askLyricsAt = now+5;
        if (!SGKaraokeLooking(track)) SGKaraokeRequestLyrics(track);
        lines = SGKaraokeLinesForTrack(track);
    }
    NSInteger ms = SGKaraokePositionMs();
    if (ms >= 0) frame->position = MAX(0,ms-SGKaraokeDelayMs())*.001;
    if (lines != _lyricSource && lines.count && SGKaraokeLinesTiming(lines) != SGKaraokeTimingNone)
        frame->focusLine = SGKaraokeLeadLine(lines,round(frame->position*1000));
    NSInteger focus = frame->focusLine;
    frame->lineCount = lines.count;
    if (!_renderer.wantsWordAtlas) {
        SGKaraokeLine *line = (NSUInteger)focus < lines.count ? lines[focus] : nil;
        if (line != _line) {
            _line = line;
            [_renderer takeLyrics:line ? SGKaraokeLineText(line) : nil];
        }
        return;
    }
    if (_lyricSource == lines && _lyricFocus == focus) return;
    _lyricSource = lines;
    _lyricFocus = focus;
    SGKaraokeTiming timing = SGKaraokeLinesTiming(lines);
    if (!lines.count || timing == SGKaraokeTimingNone) {
        [_renderer takeLyricRows:nil timing:0];
        return;
    }
    NSMutableArray *rows = [NSMutableArray array];
    for (NSInteger i=focus-1; i<=focus+2; i++) {
        NSMutableArray *row = [NSMutableArray array];
        [rows addObject:row];
        if ((NSUInteger)i >= lines.count) continue;
        SGKaraokeLine *line = lines[i];
        for (SGKaraokeWord *word in line.words) {
            SGPortWord *w = [SGPortWord new];
            w.text = word.text;
            w.flags = word.joined;
            w.start = word.start*.001;
            w.end = MAX(word.start+1,word.end)*.001;
            [row addObject:w];
        }
    }
    [_renderer takeLyricRows:rows timing:timing == SGKaraokeTimingWords ? 2 : 1];
}

- (void)step:(CADisplayLink *)link {
    if (link != _link) return;
    if (!self.window || CGRectIsEmpty(self.bounds) || _shader.problem ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self stop];
        return;
    }
    SPTPlayerState *state = SGPlayerState();
    BOOL playing = state.isPlaying && !state.isPaused;
    if (_observesPlayer && !playing) [self freeze];
    if (!shaderVisible(self.superview)) {
#ifdef SG_SHADER_COMPANION
        if (_ownsField) ShaderHostOwnField(self, nil);
        _ownsField = NO;
#endif
        self.replacesCover = NO;
        if (_shader.spot == SGShaderPortSpotLyrics) [activeLyrics removeObject:self];
        if (_backdrop && !_backdrop.hidden) _backdrop.hidden = YES;
        [self readInputs:NO];
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (_shader.spot == SGShaderPortSpotPlayer) {
        BOOL pausedForLyrics = lyricsCoverPlayer(self.window);
        if (self.hidden != pausedForLyrics) self.hidden = pausedForLyrics;
        if (pausedForLyrics) {
            [self readInputs:NO];
            _started += now - _lastFrame;
            _lastFrame = now;
            return;
        }
    }
    // Older hosts have no resume callback. Check playback at low frequency
    // while holding the last frame, and redraw on track changes or seeks.
    if (!_observesPlayer && !playing && _index && fabs(state.position - _idlePosition) < .05 &&
        [_track isEqual:SGURIString(state.track.URI)]) {
        [self readInputs:NO];
        if (!_idle) link.preferredFrameRateRange = CAFrameRateRangeMake(1, 5, 5);
        _idle = YES;
        _started += now - _lastFrame;
        _lastFrame = now;
        return;
    }
    if (_idle) {
        _idle = NO;
        _frameRate = 0;
        [self updateMotion];
    }
    if (now - _lastFrame < .92 / _frameRate && (playing || !_observesPlayer)) return;
    _idlePosition = playing ? -INFINITY : state.position;
    [self readInputs:playing];
    CAMetalLayer *metal = (CAMetalLayer *)self.layer;
    SGPortFrame frame = SGPortSnapshot(self.bounds.size, metal.contentsScale,
        _shader.spot == SGShaderPortSpotLyrics || _renderer.wantsLyrics);
    frame.delta = MIN(.1, now - _lastFrame);
    frame.time = now - _started;
    frame.index = _index;
    _lastFrame = now;
    SGShaderPortFeed *feed = SGShaderPortCurrentFeed();
    SPTPlayerTrack *track = SGPlayerState().track;
    NSString *uri = SGURIString(track.URI);
    if (!_trackAt || (uri != _track && ![uri isEqual:_track])) {
        _track = uri;
        _askLyricsAt = 0;
        _lyricSource = nil;
        _lyricFocus = NSIntegerMin;
        _trackAt = now;
        _beatAt = _average = _bpm = _pulse = _beats = 0;
        _index = frame.index = 0;
        feed.trackURI = uri;
        feed.labels = @[track.trackTitle ?: @"",track.artistName ?: @"",[track.metadata[@"album_title"] description] ?: @""];
    }
    frame.sinceTrackChange = now-_trackAt;
    frame.tapX = _tapUV.x;
    frame.tapY = _tapUV.y;
    frame.tapAge = now-_tapAt;
    frame.tapStreak = _tapStreak;
    frame.tapCount = _tapCount;
    frame.newTaps = _newTaps;
    _newTaps = 0;
    if (frame.playing) _motion += frame.delta*(1+_pulse*.5f);
    frame.motion = _motion;
    UIEdgeInsets safe = self.safeAreaInsets;
    frame.safeArea = (simd_float4){safe.top,safe.right,safe.bottom,safe.left};
    if (!_shader.builtInPrism && _shader.spot == SGShaderPortSpotPlayer) {
        CGRect cover = SGRShaderCover(self);
        if (!CGRectIsNull(cover) && !CGRectIsEmpty(cover)) {
            frame.focusX = CGRectGetMidX(cover)/frame.size.width;
            frame.focusY = 1-CGRectGetMidY(cover)/frame.size.height;
            frame.focusRadius = cover.size.width/MIN(frame.size.width,frame.size.height);
        }
    }
    CMDeviceMotion *motion = _tilt.deviceMotion;
    if (motion && !frame.reduceMotion) {
        frame.tiltX = motion.gravity.x;
        frame.tiltY = motion.gravity.y;
        CMRotationRate rate = motion.rotationRate;
        frame.gyro = (simd_float4){rate.x,rate.y,rate.z,0};
    }
    if (!_shader.builtInPrism) [_renderer takeFeed:feed];
    if (playing && _renderer.wantsClip) [self videoAt:link.targetTimestamp];
    if (playing && _renderer.wantsLyrics) [self playerLyrics:&frame at:now];
    [self audio:&frame at:now];
    id<CAMetalDrawable> drawable = [metal nextDrawable];
    if (!drawable) {
        if (!_noDrawable) SGLog(@"shader port: %@ has no drawable", SGShaderPortLogName(_shader));
        _noDrawable = YES;
        return;
    }
    _noDrawable = NO;
    id<CAMetalDrawable> background = [self backdropFor:&frame];
    // The full-size opaque pass must never land in front of the player controls,
    // even during presentation when the background field has not attached yet.
    if (_shader.backgroundPass && !background) {
        if (!_backdrop.superlayer) {
            [_page sg_restoreWords];
            _page = nil;
        }
        return;
    }
    if (_shader.linePass) {
        _page = (id)self.superview;
        _renderer.lines = [_page sg_shaderLines:_shader device:_renderer.device frame:&frame];
        if (background) [self placeLinesInWindow:&frame];
    }
    _renderer.backdrop = background.texture;
    id<MTLCommandBuffer> command = [_renderer draw:frame into:drawable.texture opaque:NO];
    _renderer.backdrop = nil;
    if (!command) { [self fail:@"Could not encode the Metal frame."]; return; }
    if (_shader.spot == SGShaderPortSpotLyrics) {
        if (!activeLyrics) activeLyrics = [NSHashTable weakObjectsHashTable];
        [activeLyrics addObject:self];
    }
    __weak SGShaderPortView *weak = self;
    BOOL player = _shader.workshop && _shader.spot == SGShaderPortSpotPlayer;
    BOOL first = _index++ == 0;
#ifdef SG_SHADER_COMPANION
    BOOL takeField = !_ownsField && (!_shader.linePass || background);
#else
    BOOL takeField = NO;
#endif
    BOOL reveal = player && !_replacesCover;
    CVMetalTextureRef held = _video ? (CVMetalTextureRef)CFRetain(_video) : NULL;
    [command addCompletedHandler:^(id<MTLCommandBuffer> result) {
        if (held) CFRelease(held);
        if (result.status == MTLCommandBufferStatusError) {
            NSString *error = result.error.localizedDescription;
            dispatch_async(dispatch_get_main_queue(), ^{ [weak gpuFailed:error]; });
        } else if (first || reveal || takeField) {
            dispatch_async(dispatch_get_main_queue(), ^{
                SGShaderPortView *view = weak;
#ifdef SG_SHADER_COMPANION
                if (takeField && view && view->_link && view.window && !view.hidden && shaderVisible(view.superview)) {
                    ShaderHostOwnField(view, view.shader.backgroundPass ? view->_canvas : view.superview);
                    view->_ownsField = YES;
                }
#endif
                if (reveal && view && view->_link && view.window) view.replacesCover = YES;
                if (first) SGLog(@"shader port: first frame %@ on %@", SGShaderPortLogName(weak.shader), NSStringFromClass(weak.superview.class));
            });
        }
    }];
    if (background) [command presentDrawable:background];
    [command presentDrawable:drawable];
    [command commit];
}

- (void)dealloc {
    [_tap.view removeGestureRecognizer:_tap];
    [_backdrop removeFromSuperlayer];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_link invalidate];
}
@end

// A field, the fullscreen page and a landscape window can coexist. Never reparent the same
// CAMetalLayer among them. Remember even the hosts with no pick so enabling applies immediately.
BOOL SGShaderPortReplacesCover(UIView *host) {
    SGShaderPortView *view = objc_getAssociatedObject(host, &kViewKey);
    return view.replacesCover;
}
static NSHashTable<UIView *> *hosts;

void SGShaderPortAttach(UIView *host, SGShaderPortSpot spot, BOOL onTop) {
    if (!host) return;
    if (!hosts) {
        hosts = [NSHashTable weakObjectsHashTable];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) { dropPrepared(); }];
        [NSNotificationCenter.defaultCenter addObserverForName:SGShaderPortDidChangeNotification object:nil queue:nil
            usingBlock:^(NSNotification *note) {
                dispatch_block_t refresh = ^{
                    NSNumber *changed = note.object;
                    [UIView performWithoutAnimation:^{
                        for (UIView *view in hosts.allObjects) {
                            NSNumber *spot = objc_getAssociatedObject(view, &kSpotKey);
                            BOOL field = [objc_getAssociatedObject(view, &kTopKey) boolValue];
                            if (changed && ![spot isEqual:changed] && !(field &&
                                (changed.integerValue == SGShaderPortSpotPlayer || changed.integerValue == SGShaderPortSpotLyrics))) continue;
                            [view setNeedsLayout];
                            if (field) [view.superview setNeedsLayout];
                            if (view.window) {
                                if (field) [view.superview layoutIfNeeded];
                                [view layoutIfNeeded];
                            }
                        }
                    }];
                };
                if (NSThread.isMainThread) refresh();
                else dispatch_async(dispatch_get_main_queue(), refresh);
            }];
    }
    if (![objc_getAssociatedObject(host, &kSpotKey) isEqual:@(spot)]) {
        [hosts addObject:host];
        objc_setAssociatedObject(host, &kSpotKey, @(spot), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(host, &kTopKey, @(onTop), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SGPortShader *pick = SGShaderPortOn() ? SGShaderPortPick(spot) : nil;
    if (pick.linePass != [host conformsToProtocol:@protocol(SGPortLyricsHost)]) pick = nil;
    SGShaderPortView *view = objc_getAssociatedObject(host, &kViewKey);
    if (view.shader != pick) {
        if (pick) [view makeWayFor:pick];
        else {
            [view stop];
            [view removeFromSuperview];
        }
        view = pick ? [[SGShaderPortView alloc] initWithShader:pick] : nil;
        objc_setAssociatedObject(host, &kViewKey, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (view) {
            SGLog(@"shader port: attaching %@ to %@", SGShaderPortLogName(pick), NSStringFromClass(host.class));
            // The visualizer can bring itself to the front every layout. Avoid a reorder loop.
            if (onTop) view.layer.zPosition = 1;
            if (onTop) [host addSubview:view];
            else [host insertSubview:view atIndex:0];
        }
    }
    if (!view) return;
    CGRect frame = host.bounds;
    if (pick.backgroundPass && host.window) {
        frame = [host convertRect:host.window.bounds fromView:host.window];
    } else if (onTop && host.window) frame.size.height = host.window.bounds.size.height;
    if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
    if (!onTop && host.subviews.firstObject != view) [host sendSubviewToBack:view];
    [view updateMotion];
}
