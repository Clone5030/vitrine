#import <objc/runtime.h>
#import "SkinView.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/ContextMenu/ContextMenu.h"
#import "Redesigned/Player/Player.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Navigation/TabItems.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PlayerVoice.h"

// The player reports a tap's play or pause a moment after it, and may report the old state once more before.
static const CFTimeInterval kTapTrust = 1;

@interface SGRSkinView () <SGPlayerStateObserver, UIGestureRecognizerDelegate>
@end

@implementation SGRSkinView {
    NSTimer *_clock, *_lineClock;
    CFTimeInterval _tapped;
    BOOL _tappedPlaying;
    NSString *_track, *_coverIdentity;
    NSArray<SGKaraokeLine *> *_words;
    NSInteger _line;
    NSArray<UILabel *> *_placedLines;
    UIFont *_lineFont;
    SGRDeviceName *_deviceName;
    BOOL _moves;
}

static UILabel *label(SGRSkinView *host) {
    UILabel *made = [[host.class labelClass] new];
    [host addSubview:made];
    return made;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.clipsToBounds = YES;
    self.opaque = YES;
    _line = NSNotFound;
    _title = label(self);
    _artist = label(self);
    _elapsed = label(self);
    _remaining = label(self);
    _title.accessibilityTraits |= UIAccessibilityTraitHeader;
    _elapsed.isAccessibilityElement = _remaining.isAccessibilityElement = NO;   // the progress speaks them
    _lines = @[label(self), label(self), label(self)];

    __weak SGRSkinView *weakSelf = self;
    SGRSkinButton *(^button)(NSString *, NSString *, void (^)(SGRSkinView *)) = ^(NSString *symbol, NSString *name, void (^tapped)(SGRSkinView *)) {
        SGRSkinButton *made = [SGRSkinButton buttonWithSymbol:symbol label:SGL(name) onTap:^{
            SGRSkinView *skin = weakSelf;
            if (skin) tapped(skin);
        }];
        [weakSelf addSubview:made];
        return made;
    };
    _progress = [SGRSkinProgress new];
    [self addSubview:_progress];
    _chorus = [SGRChorusButton new];
    _chorus.plain = YES;
    [self addSubview:_chorus];
    _close = button(@"chevron.down", @"Close", ^(SGRSkinView *skin) { [skin fire:@"now-playing-minimize-button"]; });
    // Its touches go to the mod's button over Spotify's ⋯ (PlayerSkin.x), which lies in the same corner; VoiceOver's
    // tap comes here.
    _more = button(@"ellipsis", @"More", ^(SGRSkinView *skin) { [skin fire:@"Context menu"]; });
    _like = button(@"heart", @"Like", ^(SGRSkinView *skin) { [skin fire:@"Components.UI.AddToButton"]; });
    _previous = button(@"backward.fill", @"Previous track", ^(SGRSkinView *skin) { [skin skip:NO]; });
    _play = button(@"play.fill", @"Play", ^(SGRSkinView *skin) { [skin togglePlay]; });
    _next = button(@"forward.fill", @"Next track", ^(SGRSkinView *skin) { [skin skip:YES]; });
    _lyrics = button(@"quote.bubble", @"Lyrics", ^(SGRSkinView *skin) { SGRPlayerToggleLyrics(); });
    SGRPlayerLyricsMenuWatch(_lyrics);
    _device = button(@"airplayaudio", @"Devices", ^(SGRSkinView *skin) { [skin fire:@"Components.ConnectButtonOutputSwitcher"]; });
    _queue = button(@"list.bullet", @"Queue", ^(SGRSkinView *skin) { [skin fire:@"QueueButtonNowPlaying"]; });

    _progress.scrubbed = ^(CGFloat share) { [weakSelf showTimes:share * SGPlayerState().duration]; };
    _progress.sought = ^(CGFloat share) { [weakSelf seek:share]; };
    _progress.spoken = ^NSString *{ return [weakSelf spokenTime]; };

    // The cover list Spotify swipes through is under the style.
    for (NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
        UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
        swipe.direction = (UISwipeGestureRecognizerDirection)direction.unsignedIntegerValue;
        swipe.delegate = self;
        [self addGestureRecognizer:swipe];
    }

    [self build];
    [self setMoving:NO];
    [self watch];
    return self;
}

- (void)watch {
    SGAddPlayerStateObserver(self);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationWillResignActiveNotification,
                                      NSProcessInfoPowerStateDidChangeNotification, NSProcessInfoThermalStateDidChangeNotification,
                                      UIAccessibilityReduceMotionStatusDidChangeNotification, SGRCoveringWindowDidChangeNotification]) {
        [center addObserver:self selector:@selector(updateMotionSoon) name:name object:nil];
    }
    [center addObserver:self selector:@selector(coverCame) name:SGRNowPlayingArtworkDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(linesCame:) name:SGKaraokeLinesKeptNotification object:nil];
    [center addObserver:self selector:@selector(followLines) name:SGLyricsDelayDidChangeNotification object:nil];
    SGRObservePlayerTransition(self, ^(SGRSkinView *skin) { [skin updateMotion]; }, ^(SGRSkinView *skin) { [skin updateMotion]; });
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_clock invalidate];
    [_lineClock invalidate];
}

+ (Class)labelClass { return UILabel.class; }
- (void)build {}
- (void)place {}
- (void)showCover:(BOOL)animated {}
- (void)setMoving:(BOOL)moving {}
- (BOOL)isLight { return YES; }

#pragma mark - placing

- (CGFloat)unit { return self.bounds.size.width / SGRSkinPage; }
- (CGFloat)top { return MAX(self.window.safeAreaInsets.top, 20) / self.unit - 62; }
- (CGFloat)less { return 956 - self.bounds.size.height / self.unit; }

- (CGRect)x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h {
    CGFloat unit = self.unit;
    return CGRectMake(x * unit, y * unit, w * unit, h * unit);
}

- (void)put:(UIView *)view x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h {
    // Bounds and center, so a pressed button's transform is left alone.
    CGFloat unit = self.unit;
    view.bounds = CGRectMake(0, 0, w * unit, h * unit);
    view.center = CGPointMake(x * unit, y * unit);
}

// A line of text starting at `x`, or ending there where `w` is negative, centered on `y`.
- (void)line:(UILabel *)label font:(UIFont *)font x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w {
    if (![label.font isEqual:font]) label.font = font;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.6;
    label.baselineAdjustment = UIBaselineAdjustmentAlignCenters;
    label.textAlignment = w < 0 ? NSTextAlignmentRight : NSTextAlignmentLeft;
    CGFloat height = ceil(font.lineHeight) / self.unit;
    label.frame = [self x:w < 0 ? x + w : x y:y - height / 2 w:fabs(w) h:height];
}

- (BOOL)nameDevice:(UIFont *)font color:(UIColor *)color x:(CGFloat)x top:(CGFloat)top w:(CGFloat)w {
    if (!_deviceName) {
        _deviceName = [SGRDeviceName new];
        [self addSubview:_deviceName];
    }
    _deviceName.font = font;
    _deviceName.textColor = color;
    _deviceName.frame = [self x:x - w / 2 y:top w:w h:ceil(font.lineHeight) / self.unit];
    return !_deviceName.hidden;
}

- (void)chorusAt:(CGFloat)y above:(CGFloat)above below:(CGFloat)below {
    CGFloat unit = self.unit;
    [_chorus placeAt:CGPointMake(SGRSkinPage / 2 * unit, y * unit) like:_elapsed];
    CGFloat half = _chorus.bounds.size.height / 2;
    _chorus.reach = UIEdgeInsetsMake(MAX(0, above * unit - half), 12, MAX(0, below * unit - half), 12);
}

- (void)lines:(NSArray<UILabel *> *)labels font:(UIFont *)font x:(CGFloat)x y:(CGFloat)y step:(CGFloat)step w:(CGFloat)w {
    _placedLines = labels;
    _lineFont = font;
    for (UILabel *label in labels) {
        [self line:label font:font x:x y:y w:w];
        label.adjustsFontSizeToFitWidth = NO;
        y += step;
    }
    [self fitLines];
}

- (void)fitLines {
    CGFloat widest = 0, width = _placedLines.firstObject.bounds.size.width;
    if (!_lineFont || width <= 0) return;
    for (UILabel *label in _placedLines) widest = MAX(widest, [label.text sizeWithAttributes:@{NSFontAttributeName: _lineFont}].width);
    CGFloat share = widest > width ? MAX(0.6, width / widest * 0.99) : 1;
    UIFont *font = [_lineFont fontWithSize:_lineFont.pointSize * share];
    for (UILabel *label in _placedLines) if (![label.font isEqual:font]) label.font = font;
}

- (void)titleFont:(UIFont *)font kern:(CGFloat)kern x:(CGFloat)x bottom:(CGFloat)bottom w:(CGFloat)w most:(CGFloat)most {
    CGFloat unit = self.unit;
    CGFloat height = SGRSkinFit(_title, self.songTitle, font, kern, w * unit, most * unit, 0.45) / unit;
    _title.frame = [self x:x y:bottom - height w:w h:height];
}

- (void)put:(UIImageView *)view image:(UIImage *)image animated:(BOOL)animated {
    if (!animated) { view.image = image; return; }
    [UIView transitionWithView:view duration:0.35 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                    animations:^{ view.image = image; } completion:nil];
}

// The mod's button over Spotify's ⋯ takes the touches of the style's, wherever that lies: the menu it opens is the
// system's, which only a real touch opens. It is under the style, in the same corner.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit != _more || !_spotify) return hit;
    UIView *button = _spotify(@"Context menu");
    return (button ? SGRSystemMenuFront(button) : nil) ?: hit;
}

#pragma mark - what the buttons do

- (void)fire:(NSString *)identifier {
    UIView *control = _spotify ? _spotify(identifier) : nil;
    if (!control) {
        SGLog(@"redesign player style: no %@ in the player", identifier);
        return;
    }
    if ([identifier isEqualToString:@"Components.ConnectButtonOutputSwitcher"]) {
        forwardTap(control);   // it answers only its tap recognizer, not accessibility
        return;
    }
    UIControl *front = [identifier isEqualToString:@"Context menu"] ? SGRSystemMenuFront(control) : nil;
    SGRActivate(front ?: control);
}

- (id<SPTPlayer>)player { return SGKaraokePlayer(); }

- (void)togglePlay {
    BOOL plays = _tapped && CACurrentMediaTime() - _tapped < kTapTrust ? _tappedPlaying : !SGPlayerState().isPaused;
    SGPlayFeedback(plays ? SGFeedbackPause : SGFeedbackPlay);
    if (plays) [self.player pause:nil];
    else [self.player resume:nil];
    _tapped = CACurrentMediaTime();
    _tappedPlaying = !plays;
    [self showPlaying:!plays];
}

- (void)skip:(BOOL)onward {
    SGPlayFeedback(SGFeedbackSkip);
    if (onward) [self.player skipToNextTrackWithOptions:nil];
    else [self.player skipToPreviousTrackWithOptions:nil];
}

- (void)swiped:(UISwipeGestureRecognizer *)swipe {
    [self skip:swipe.direction == UISwipeGestureRecognizerDirectionLeft];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *view = touch.view;
    return ![view isKindOfClass:UIControl.class] || ([view isKindOfClass:SGRSkinButton.class] && ((SGRSkinButton *)view).swipeable);
}
// Or the player's own pans, which take any touch that moves, would leave a swipe nothing.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

// VoiceOver's two-finger scrub.
- (BOOL)accessibilityPerformEscape {
    [self fire:@"now-playing-minimize-button"];
    return YES;
}

- (void)seek:(CGFloat)share {
    double duration = SGPlayerState().duration;
    if (duration <= 0) return;
    SGKaraokeSeek((NSInteger)(share * duration * 1000));
    [self showTimes:share * duration];
}

#pragma mark - the song

- (BOOL)isPlaying {
    BOOL plays = !SGPlayerState().isPaused;
    if (_tapped && CACurrentMediaTime() - _tapped < kTapTrust && plays != _tappedPlaying) return _tappedPlaying;
    return plays;
}

- (void)showPlaying:(BOOL)playing {
    _play.symbol = playing ? @"pause.fill" : @"play.fill";
    _play.accessibilityLabel = _play.largeContentTitle = SGL(playing ? @"Pause" : @"Play");
    [self updateMotion];
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    [self refreshState];
}
- (void)playerStateDidReport:(SPTPlayerState *)state {
    [self tick];   // a seek, or another speed
    [self followLines];
}

- (void)refreshState {
    if (!self.window) return;   // read again as the player opens
    SPTPlayerState *state = SGPlayerVoiceShown(SGPlayerState());
    [self showPlaying:self.isPlaying];
    NSString *track = SGURIString(state.track.URI);
    BOOL another = !(track == _track || [track isEqualToString:_track]);
    if (another || ![_title.accessibilityLabel isEqualToString:state.track.trackTitle]) {
        _track = track;
        _title.accessibilityLabel = state.track.trackTitle;
        _artist.text = self.artistNames;
        [self readLines];
        [self setNeedsLayout];
    }
    [self coverCame];
    [self likeChanged];
    [self tick];
}

- (NSString *)songTitle { return SGPlayerVoiceShown(SGPlayerState()).track.trackTitle ?: @""; }

// Every credited artist, as Spotify's own subtitle names them.
- (NSString *)artistNames {
    SPTPlayerTrack *track = SGPlayerVoiceShown(SGPlayerState()).track;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    if (track.artistName.length) [names addObject:track.artistName];
    for (NSUInteger i = 1; i < 8; i++) {
        NSString *name = track.metadata[[NSString stringWithFormat:@"artist_name:%lu", (unsigned long)i]];
        if (![name isKindOfClass:NSString.class] || !name.length) break;
        [names addObject:name];
    }
    return [names componentsJoinedByString:@", "];
}

- (void)likeChanged {
    UIView *button = _spotify ? _spotify(@"Components.UI.AddToButton") : nil;
    _liked = [button isKindOfClass:UIControl.class] && ((UIControl *)button).selected;
    _like.symbol = _liked ? @"heart.fill" : @"heart";
    _like.accessibilityTraits = (_like.accessibilityTraits & ~UIAccessibilityTraitSelected) | (_liked ? UIAccessibilityTraitSelected : 0);
}

- (void)coverCame {
    // Drawn as the app comes back (updateMotionSoon), not in the background.
    if (!self.window || UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    NSString *identity = nil;
    UIImage *cover = SGRNowPlayingArtwork(NULL, &identity);
    if (!cover || cover == _cover || (identity && [identity isEqualToString:_coverIdentity] && _cover.size.width >= cover.size.width)) return;
    BOOL first = !_cover;
    _cover = cover;
    _coverIdentity = identity;
    _coverKey = [NSString stringWithFormat:@"%@ %.0f", identity ?: @(cover.hash), cover.size.width];
    [self showCover:!first && _showing];
}

#pragma mark - the clock

static NSString *clockText(double seconds) {
    long whole = MAX(0, (long)seconds);
    return whole >= 3600 ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", whole / 3600, whole / 60 % 60, whole % 60]
                         : [NSString stringWithFormat:@"%ld:%02ld", whole / 60, whole % 60];
}

- (void)showTimes:(double)position {
    double duration = SGPlayerVoiceShown(SGPlayerState()).duration;
    NSString *elapsed = clockText(position), *remaining = [@"-" stringByAppendingString:clockText(floor(duration) - floor(position))];
    if (![_elapsed.text isEqualToString:elapsed]) _elapsed.text = elapsed;
    if (![_remaining.text isEqualToString:remaining]) _remaining.text = remaining;
}

- (NSString *)spokenTime {
    static NSDateComponentsFormatter *formatter;
    if (!formatter) {
        formatter = [NSDateComponentsFormatter new];
        formatter.unitsStyle = NSDateComponentsFormatterUnitsStyleFull;
        formatter.allowedUnits = NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
    }
    return [formatter stringFromTimeInterval:_progress.share * SGPlayerState().duration];
}

- (BOOL)clockRuns {
    return _showing && self.window && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground && !SGRCoveredByWindow(self);
}

// Once a second, as the position passes a whole one: the times change then and the line moves by a point or two. A sheet
// that came over the player or left it is noticed here too, as nothing reports one.
- (void)tick {
    [_clock invalidate];
    _clock = nil;
    if (!self.clockRuns) return;
    [self updateMotion];
    SPTPlayerState *state = SGPlayerVoiceShown(SGPlayerState());
    double position = state.position, duration = state.duration;
    if (!_progress.tracking) {
        _progress.share = duration > 0 ? position / duration : 0;
        [self showTimes:position];
    }
    if (state.isPaused || duration <= 0 || position >= duration) return;
    double speed = state.playbackSpeed > 0 ? state.playbackSpeed : 1;
    _clock = [NSTimer timerWithTimeInterval:(floor(position) + 1 - position) / speed + 0.02 target:self selector:@selector(tick) userInfo:nil repeats:NO];
    _clock.tolerance = 0.08;
    [NSRunLoop.mainRunLoop addTimer:_clock forMode:NSRunLoopCommonModes];
}

#pragma mark - the lyrics lines

// The song just reported: the player itself still names the one before as a song begins, and says where that one was.
static NSString *songTrack(void) {
    return SGKaraokeTrackIn(SGPlayerState());
}

- (void)linesCame:(NSNotification *)note {
    if (!self.window || ![note.object isEqual:songTrack()]) return;
    [self readLines];
    [self enableLyrics];
    [self setNeedsLayout];
}

- (void)enableLyrics {
    BOOL there = SGRPlayerLyricsAvailable() || SGRPlayerLyricsComing();
    if (_lyrics.enabled == there) return;
    _lyrics.enabled = there;
    [self setNeedsLayout];   // some styles draw its name on their page
}

- (void)readLines {
    NSArray<SGKaraokeLine *> *words = SGKaraokeLinesForTrack(songTrack());
    if (words && SGKaraokeLinesTiming(words) == SGKaraokeTimingNone) words = nil;
    BOOL had = _words.count > 0;
    _words = words;
    _showsLines = words.count > 0;
    _line = NSNotFound;
    for (UILabel *line in _lines) line.hidden = !_showsLines;
    if (had != _showsLines) [self setNeedsLayout];
    [self followLines];
}

- (NSString *)textOfLine:(NSInteger)index {
    return index >= 0 && index < (NSInteger)_words.count ? SGKaraokeLineText(_words[(NSUInteger)index]) : @"";
}

// Woken when a line begins, never in between, and not for a style without lines on it, which has their labels clear.
- (void)followLines {
    [_lineClock invalidate];
    _lineClock = nil;
    if (!_lines.firstObject.alpha || !_words.count || !self.clockRuns) return;
    SPTPlayerState *state = SGPlayerState();
    if (!state) return;
    NSInteger position = (NSInteger)((state.isPaused ? state.positionAsOfTimestamp : state.position) * 1000) - SGLyricsDelayMs() - SGLyricsTrackOffsetMs(songTrack());
    NSInteger line = SGKaraokeLeadLine(_words, position);
    if (line != _line) {
        BOOL animated = _line != NSNotFound && _showing;
        _line = line;
        NSArray<UILabel *> *labels = _lines;
        void (^write)(void) = ^{
            for (NSUInteger i = 0; i < labels.count; i++) labels[i].text = [self textOfLine:line - 1 + (NSInteger)i];
            [self fitLines];
        };
        if (!animated) write();
        else for (UILabel *label in labels) {
            [UIView transitionWithView:label duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction
                            animations:label == labels.firstObject ? write : ^{} completion:nil];
        }
    }
    NSInteger wait = SGKaraokeMsToChange(_words, position, -1);
    if (state.isPaused || wait < 0) return;
    double speed = state.playbackSpeed > 0 ? state.playbackSpeed : 1;
    _lineClock = [NSTimer timerWithTimeInterval:MAX(0.03, wait / 1000.0 / speed) target:self selector:@selector(followLines) userInfo:nil repeats:NO];
    _lineClock.tolerance = 0.03;
    [NSRunLoop.mainRunLoop addTimer:_lineClock forMode:NSRunLoopCommonModes];
}

#pragma mark - showing and moving

- (void)setShowing:(BOOL)showing {
    if (_showing == showing) return;
    _showing = showing;
    [self refresh];
}

- (void)refresh {
    [self refreshState];
    [self followLines];
    [self enableLyrics];
    [self updateMotion];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self readLines];
    [self refresh];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.bounds.size.width > 0) [self place];
}

// The power and thermal states are reported off the main thread.
- (void)updateMotionSoon {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self coverCame];
        [self updateMotion];
        [self tick];
        [self followLines];
    });
}

// Whether a sheet is over the style and dims it. One that does not, as Customize Player, is there for the style to be
// watched above it. Spotify's own sheets say that they do not, and dim it themselves.
- (BOOL)underSheet {
    UIViewController *top = SGTopController();
    if (!top.viewIfLoaded || [self isDescendantOfView:top.view]) return NO;
    UISheetPresentationController *sheet = top.sheetPresentationController;
    BOOL theSystems = [NSBundle bundleForClass:sheet.class] == [NSBundle bundleForClass:UIView.class];
    return !theSystems || !sheet.largestUndimmedDetentIdentifier;
}

- (void)updateMotion {
    NSProcessInfo *phone = NSProcessInfo.processInfo;
    BOOL moves = _showing && self.window && self.isPlaying && UIApplication.sharedApplication.applicationState == UIApplicationStateActive
              && !SGRPlayerIsTransitioning() && !SGRReduceMotion() && !phone.lowPowerModeEnabled
              && phone.thermalState < NSProcessInfoThermalStateSerious && !SGRCoveredByWindow(self) && !self.underSheet;
    if (moves == _moves) return;
    _moves = moves;
    [self setMoving:moves];
}
@end

void SGRSkinRun(CALayer *layer, BOOL running) {
    if (running == (layer.speed > 0)) return;
    if (running) {
        CFTimeInterval at = layer.timeOffset;
        layer.speed = 1;
        layer.timeOffset = layer.beginTime = 0;
        layer.beginTime = [layer convertTime:CACurrentMediaTime() fromLayer:nil] - at;
    } else {
        CFTimeInterval at = [layer convertTime:CACurrentMediaTime() fromLayer:nil];
        layer.speed = 0;
        layer.timeOffset = at;
    }
}

void SGRSkinLoop(CALayer *layer, NSString *path, id by, CFTimeInterval seconds, BOOL back) {
    CABasicAnimation *loop = [CABasicAnimation animationWithKeyPath:path];
    loop.byValue = by;
    loop.duration = seconds;
    loop.repeatCount = HUGE_VALF;
    loop.autoreverses = back;
    if (back) loop.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    loop.removedOnCompletion = NO;   // kept over a trip to the background
    loop.preferredFrameRateRange = CAFrameRateRangeMake(15, 30, 30);   // slow enough that more is not seen
    [layer addAnimation:loop forKey:path];
}

void SGRSkinDraw(UIView *owner, const void *slot, NSString *key, UIImage *(^draw)(void), void (^done)(UIImage *image)) {
    static NSCache<NSString *, UIImage *> *drawn;
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        drawn = [NSCache new];
        drawn.countLimit = 12;
        drawn.totalCostLimit = 48 << 20;   // three pictures as large as the screen
        queue = dispatch_queue_create("com.vitrine.player.style", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    objc_setAssociatedObject(owner, slot, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    UIImage *kept = [drawn objectForKey:key];
    if (kept) { done(kept); return; }
    __weak UIView *weakOwner = owner;
    dispatch_async(queue, ^{
        UIImage *image = draw();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (image) [drawn setObject:image forKey:key cost:CGImageGetBytesPerRow(image.CGImage) * CGImageGetHeight(image.CGImage)];
            UIView *view = weakOwner;
            if (image && [objc_getAssociatedObject(view, slot) isEqual:key]) done(image);
        });
    });
}
