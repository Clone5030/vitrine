// The window is an AVPictureInPictureController over a sample buffer display layer, which needs only the audio
// background mode Spotify has, and brings the system's play, pause and skip buttons. (The video call kind of window
// takes no touches at all.) The layer sits in Spotify's window behind everything, as the system only takes one that is
// in a window. Pictures are drawn on the CPU (SGLyricsPiPFrame.h) and only when one changes: the strict timer sleeps
// until SGLyricsPiPMsToDraw, and stands still while the song is paused, has no timed lyrics, or nobody can see.
//
// It never touches the audio session or the now playing info: Spotify keeps both, and its buttons go to Spotify's
// player, so they work on a Connect device too.
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <notify.h>
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Lyrics/KaraokeLines.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/PlayerSettings.h"
#import "Shared/Player/PlayerState.h"
#import "LyricsPiP.h"
#import "SGLyricsPiPFrame.h"

// A word fills in steps this far apart: 15 a second.
static const NSInteger kStepMs = 66;
// While the player says no position, look again this soon.
static const NSTimeInterval kNoPosition = 0.25;
// How often to ask for lyrics that are not in while nothing is out for them, as LockScreenLyrics.x does.
static const NSTimeInterval kAskLyricsAgain = 5;
// How long the system gets to say that a window is possible before the start is given up.
static const NSTimeInterval kGiveUp = 6, kAskAgain = 0.1;
static const CFTimeInterval kCoverSoon = 5, kCoverAgain = 5;
// The player takes a moment to do as it is told: for this long the window goes by what it was told.
static const NSTimeInterval kTold = 1.5;
// The app that was in front at a lock is active again within this long of the unlock.
static const CFTimeInterval kUnlocking = 2;
// The least and most drawn, in pixels. The least is sharp in the window's usual size, and what it starts with.
static const CGFloat kLeastWidth = 720, kMostWidth = 1080;
// The width the window reports is the last picture's as it fits there, a few pixels off for the picture's even sides.
// Following those would make each picture smaller than the one before, without end.
static const CGFloat kSameWidth = 16;

@interface SGLyricsPiPLayerView : UIView
@end
@implementation SGLyricsPiPLayerView
+ (Class)layerClass { return AVSampleBufferDisplayLayer.class; }
@end

typedef NS_ENUM(NSInteger, SGLyricsPiPKind) { SGLyricsPiPNothing, SGLyricsPiPAd, SGLyricsPiPEpisode, SGLyricsPiPSong };

static int sg_lockToken = NOTIFY_TOKEN_INVALID;

// By SpringBoard's word (SGHapticRelay.m): protected data stays available on a phone without a passcode, and for a
// while on one with it, and AVKit does not call the window suspended on a locked phone.
static BOOL locked(void) {
    uint64_t state = 0;
    return notify_get_state(sg_lockToken, &state) == NOTIFY_STATUS_OK && state != 0;
}

@interface SGLyricsPiP : NSObject <AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate, SGPlayerStateObserver>
@end

@implementation SGLyricsPiP {
@public
    __weak UIView *_lyrics;
    AVPictureInPictureController *_pip;   // nil with no window, wanted or up
    SGLyricsPiPLayerView *_host;
    CVPixelBufferPoolRef _pool;
    CMVideoFormatDescriptionRef _format;
    dispatch_source_t _timer;
    BOOL _asked, _up;        // a start was asked for and has not come yet; the window is up
    BOOL _closing;           // the window is going
    BOOL _behind;            // Spotify is in the background
    BOOL _left;              // and not by locking the phone over it
    CFTimeInterval _unlockedAt;   // the phone, while it is there; 0 for not
    BOOL _itself;            // the system started the window as Spotify went
    CGFloat _width;
    int32_t _reported;       // the window's, as AVKit last said

    SGLyricsPiPFrame *_frame;
    NSString *_frameKey, *_track;
    // What the frame was laid out from, and the ms from and until which that line, or the break after it, is the one to
    // show. A step of a word in between, up to 15 a second, reads and looks up nothing else.
    BOOL _changed;           // something else it was laid out from
    NSArray<SGKaraokeLine *> *_lines;   // nil for a message
    SGKaraokeLine *_line;
    NSString *_translation;  // the line's: translators write it into the line without a word
    NSInteger _from, _until;
    NSInteger _drawnMs;
    UIImage *_cover;
    CFTimeInterval _songAt, _coverAskedAt;
    CGImageRef _backdrop;
    NSString *_backdropKey;

    NSNumber *_toldPlaying;  // what the window's button told the player
    NSInteger _toldMs;
    CFAbsoluteTime _toldAt, _soughtAt;
}

+ (instancetype)shared {
    static SGLyricsPiP *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SGLyricsPiP new]; });
    return shared;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    SGAddPlayerStateObserver(self);
    _behind = UIApplication.sharedApplication.applicationState == UIApplicationStateBackground;
    // All posted on the main thread.
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[SGLyricsDisplayDidChangeNotification, SGLyricsTranslationsDidChangeNotification,
                                      UIAccessibilityDarkerSystemColorsStatusDidChangeNotification]) {
        [center addObserver:self selector:@selector(changed) name:name object:nil];
    }
    [center addObserver:self selector:@selector(sync) name:SGPlayerTransitionEndedNotification object:nil];
    // Not sync: a request that can be answered at once posts this, and asking from here again would go on without end.
    [center addObserver:self selector:@selector(follow) name:SGKaraokeLinesKeptNotification object:nil];
    [center addObserver:self selector:@selector(follow) name:SGLyricsDelayDidChangeNotification object:nil];
    notify_register_dispatch("com.apple.springboard.lockstate", &sg_lockToken, dispatch_get_main_queue(), ^(int token) {
        self->_left = self.wasLeft;
        self->_unlockedAt = self->_behind && !locked() ? CACurrentMediaTime() : 0;
        [self sync];
    });
    [center addObserver:self selector:@selector(leaving) name:UIApplicationWillResignActiveNotification object:nil];
    [center addObserver:self selector:@selector(left) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(back) name:UIApplicationDidBecomeActiveNotification object:nil];
    return self;
}

#pragma mark - what is playing

static SGLyricsPiPKind kindOf(SPTPlayerState *state) {
    NSString *uri = SGURIString(state.track.URI);
    if (!uri.length) return SGLyricsPiPNothing;
    if ([uri hasPrefix:@"spotify:ad:"]) return SGLyricsPiPAd;
    return [uri hasPrefix:@"spotify:episode:"] ? SGLyricsPiPEpisode : SGLyricsPiPSong;
}

// The song's lines when they can be followed, else nil.
static NSArray<SGKaraokeLine *> *timedLines(void) {
    NSString *track = kindOf(SGPlayerState()) == SGLyricsPiPSong ? SGKaraokePlayingTrack() : nil;
    NSArray<SGKaraokeLine *> *lines = track ? SGKaraokeLinesForTrack(track) : nil;
    return lines.count && SGKaraokeLinesTiming(lines) != SGKaraokeTimingNone ? lines : nil;
}

- (BOOL)paused {
    if (_toldPlaying && CFAbsoluteTimeGetCurrent() - _toldAt < kTold) return !_toldPlaying.boolValue;
    SPTPlayerState *state = SGPlayerState();
    return !state || state.isPaused;
}

- (double)rate {
    double speed = SGPlayerState().playbackSpeed;
    return speed > 0 ? speed : 1;
}

// The song's position in ms, negative while unknown; right after a skip, where the skip went.
- (NSInteger)position {
    CFTimeInterval since = CFAbsoluteTimeGetCurrent() - _soughtAt;
    if (since < kTold) return _toldMs + (self.paused ? 0 : (NSInteger)(since * 1000 * self.rate));
    return SGKaraokePositionMs();
}

// Seen by no one: the window is stowed away by the system, or the phone is locked.
- (BOOL)unseen {
    return _pip.pictureInPictureSuspended || locked();
}

#pragma mark - the window

// Spotify's own, and not the lyrics': the landscape player is in a window of the mod's that goes as the phone is turned
// back (PlayerLandscape.x), and the layer would go with it.
static UIWindow *spotifysWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (!window.hidden && window.windowLevel == UIWindowLevelNormal) return window;
        }
    }
    return nil;
}

- (void)prepare {
    UIWindow *window = spotifysWindow();
    if (!window) return;
    _width = kLeastWidth;
    _reported = 0;
    _host = [SGLyricsPiPLayerView new];
    _host.userInteractionEnabled = NO;
    _host.accessibilityElementsHidden = YES;
    [window insertSubview:_host atIndex:0];
    [self placeHost];

    AVSampleBufferDisplayLayer *layer = (AVSampleBufferDisplayLayer *)_host.layer;
    layer.preventsDisplaySleepDuringVideoPlayback = NO;
    CMTimebaseRef clock = NULL;
    CMTimebaseCreateWithSourceClock(kCFAllocatorDefault, CMClockGetHostTimeClock(), &clock);
    layer.controlTimebase = clock;
    if (clock) CFRelease(clock);
    [self setClock];
    [self draw];

    _pip = [[AVPictureInPictureController alloc] initWithContentSource:
        [[AVPictureInPictureControllerContentSource alloc] initWithSampleBufferDisplayLayer:layer playbackDelegate:self]];
    _pip.delegate = self;
    [_pip addObserver:self forKeyPath:@"pictureInPictureSuspended" options:0 context:NULL];
}

// The window flies out of the layer's place, and back to it.
- (void)placeHost {
    CGSize in = _host.superview.bounds.size;
    CGSize size = SGLyricsPiPSize((SGLyricsPiPShape)SGInt(SGKeyLyricsPiPShape, SGLyricsPiPWide), MIN(in.width, in.height));
    _host.frame = CGRectMake((in.width - size.width) / 2, (in.height - size.height) / 2, size.width, size.height);
}

- (void)end {
    if (_timer) dispatch_source_cancel(_timer);
    _timer = nil;
    AVPictureInPictureController *pip = _pip;
    _pip = nil;   // first: what it still calls is then known as late
    [pip removeObserver:self forKeyPath:@"pictureInPictureSuspended"];
    pip.delegate = nil;
    pip.contentSource = nil;
    [_host removeFromSuperview];
    _host = nil;
    _asked = _up = _closing = _itself = NO;
    _frame = nil;
    _frameKey = _backdropKey = _translation = nil;
    _lines = nil;
    _line = nil;
    CGImageRelease(_backdrop);
    _backdrop = NULL;
    CVPixelBufferPoolRelease(_pool);
    _pool = NULL;
    if (_format) CFRelease(_format);
    _format = NULL;
}

- (void)toggle {
    if (_up) {
        [_pip stopPictureInPicture];
        return;
    }
    if (_asked) return;
    if (!_pip) [self prepare];
    if (!_pip) return;
    _asked = YES;
    AVPictureInPictureController *pip = _pip;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kGiveUp * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (pip == self->_pip && self->_asked) [self failed:nil];
    });
    [self start];
}

// One just made can say that it is possible and still refuse without a word, so it is asked until it comes up.
- (void)start {
    if (!_asked) return;
    AVPictureInPictureController *pip = _pip;
    if (pip.pictureInPicturePossible) [pip startPictureInPicture];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kAskAgain * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (pip == self->_pip) [self start];
    });
}

- (void)failed:(NSError *)error {
    SGLog(@"lyrics pip: did not start, possible %d, %@", _pip.pictureInPicturePossible, error);
    BOOL asked = _asked;
    [self end];
    if (asked) SGShowNotice(nil, SGL(@"Picture in Picture did not start"), SGL(@"Another app may be using it. Close that window and try again."));
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (object != self->_pip) return;
        [self sync];
    });
}

#pragma mark - starting by itself

- (BOOL)waits {
    return SGFlag(SGKeyLyricsPiPAuto, NO) && _lyrics && SGPlayerIsOpen() && timedLines() && !SGPlayerVideoShowing();
}

// With the switch on, a window is held ready while the player is open, as the system starts only one that is
// there before Spotify leaves; it has one picture and no timer until then. It is made as the song plays and kept through
// a pause, which only keeps the system from starting it: making one lays a picture out and blurs a cover. A video gets
// the window: it closes this one while Spotify is in front. In the background it stays, since the video's own cannot
// come up there any more.
- (void)settle {
    if (_asked || _up) {
        if (!_behind && SGPlayerVideoShowing()) _up ? [_pip stopPictureInPicture] : [self end];
        return;
    }
    if (_behind) return;
    BOOL waits = self.waits, paused = self.paused;
    if (waits && !_pip && !paused) [self prepare];
    if (!waits && _pip) [self end];
    _pip.canStartPictureInPictureAutomaticallyFromInline = waits && !paused;
}

- (void)leaving {
    [self settle];
    if (!_pip || _up || _asked || self.paused) return;
    _pip.canStartPictureInPictureAutomaticallyFromInline = _lyrics.window != nil;
    [self setClock];
    [self draw];
}

- (void)left {
    _behind = YES;
    _left = !locked();   // a lock says so before Spotify goes
    _unlockedAt = 0;
}

// Locked over and unlocked to another app, by a notification say, Spotify was left at the unlock.
- (BOOL)wasLeft {
    return _left || (_unlockedAt && CACurrentMediaTime() - _unlockedAt > kUnlocking);
}

- (void)back {
    _behind = NO;
    // It stood in for Spotify. Notification Center and the window's own start end here too, with Spotify never left. One
    // the system started, at a lock too, was only ever for while Spotify is away.
    if (_up && (self.wasLeft || _itself)) [_pip stopPictureInPicture];
    _left = NO;
    _unlockedAt = 0;
    [self sync];
}

#pragma mark - following the song

- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (_toldPlaying && state.isPaused != _toldPlaying.boolValue) _toldPlaying = nil;   // it did as told
    if (![SGURIString(state.track.URI) isEqualToString:_track]) _soughtAt = 0;
    if (_pip) [_pip invalidatePlaybackState];
    [self sync];
}

- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (_up) [self sync];
}

- (void)setClock {
    CMTimebaseRef clock = ((AVSampleBufferDisplayLayer *)_host.layer).controlTimebase;
    if (!clock) return;
    double rate = self.paused ? 0 : self.rate, at = self.position / 1000.0, length = SGPlayerState().duration;
    if (fabs(CMTimebaseGetRate(clock) - rate) > 0.001) CMTimebaseSetRate(clock, rate);
    if (at < 0) return;
    if (length > 0) at = MIN(at, length);
    if (fabs(CMTimeGetSeconds(CMTimebaseGetTime(clock)) - at) > 0.1) CMTimebaseSetTime(clock, CMTimeMakeWithSeconds(at, 1000));
}

- (void)changed {
    _changed = YES;
    [self sync];
}

- (void)sync {
    // First: an imported file's lines are kept, and drawn, before this returns.
    if ((_up || _asked) && !self.unseen) SGKaraokeRequestLyrics(SGKaraokePlayingTrack());
    [self follow];
}

// Draws what the song is at now and sleeps until that can change.
- (void)follow {
    [self settle];
    if (!_pip) return;
    BOOL linear = kindOf(SGPlayerState()) < SGLyricsPiPEpisode;
    if (_pip.requiresLinearPlayback != linear) _pip.requiresLinearPlayback = linear;
    [self setClock];
    // One held ready is drawn again only for another song, and not behind another app.
    if (!_up && !_asked && (_behind || [_track isEqualToString:SGURIString(SGPlayerState().track.URI)])) return;
    NSTimeInterval wait = self.unseen ? -1 : [self draw];
    if (!_up || self.paused || wait < 0) {
        if (_timer) dispatch_source_set_timer(_timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        return;
    }
    if (!_timer) {
        // Strict, as the main run loop's timers are throttled in the background (LockScreenLyrics.x).
        _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, dispatch_get_main_queue());
        dispatch_source_set_event_handler(_timer, ^{ [SGLyricsPiP.shared sync]; });
        dispatch_resume(_timer);
    }
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER, 10 * NSEC_PER_MSEC);
}

#pragma mark - the picture

static SGLyricsPiPScene *message(NSString *title, NSString *artist, NSString *note) {
    SGLyricsPiPScene *scene = [SGLyricsPiPScene new];
    scene.main = title.length ? title : @"Spotify";
    NSMutableArray<NSString *> *under = [NSMutableArray array];
    if (artist.length) [under addObject:artist];
    if (note) [under addObject:note];
    scene.under = under;
    scene.right = SGKaraokeReadsRightToLeft(scene.main);
    return scene;
}

// Spotify's cover for the song, once its now playing info is this song's.
- (void)findCover:(SPTPlayerTrack *)track {
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    MPMediaItemArtwork *artwork = info[MPMediaItemPropertyArtwork];
    if (track.trackTitle && [info[MPMediaItemPropertyTitle] isEqual:track.trackTitle] && [artwork isKindOfClass:MPMediaItemArtwork.class]) {
        _cover = [artwork imageWithSize:CGSizeMake(600, 600)];
        _changed = YES;
    }
}

// Draws the picture for now, unless it is the one showing. Returns the seconds until another is due, negative for not
// before the player or the lyrics say something. It asks for no lyrics itself (sync).
- (NSTimeInterval)draw {
    SPTPlayerState *state = SGPlayerState();
    NSString *uri = SGURIString(state.track.URI) ?: @"";
    if (![uri isEqualToString:_track]) {
        _track = uri;
        _cover = nil;
        _songAt = CACurrentMediaTime();
        _changed = YES;
    }
    // Spotify gives the cover a little after the song. One that has not come by then is not looked for at every picture.
    CFTimeInterval now = CACurrentMediaTime();
    if (!_cover && (now - _songAt < kCoverSoon || now - _coverAskedAt >= kCoverAgain) && SGInt(SGKeyLyricsPiPBackground, SGLyricsPiPCover) != SGLyricsPiPBlack) {
        _coverAskedAt = now;
        [self findCover:state.track];
    }

    NSString *trackID = kindOf(state) == SGLyricsPiPSong ? SGKaraokePlayingTrack() : nil;
    NSArray<SGKaraokeLine *> *kept = SGKaraokeLinesForTrack(trackID);
    NSArray<SGKaraokeLine *> *lines = kept == _lines ? kept : timedLines();   // the ones laid out are timed
    NSInteger position = lines ? self.position : 0, ms = lines ? MAX(position, 0) - SGKaraokeDelayMs() : 0;
    // Whole words on a hot phone and in Low Power Mode, as Sing and the lock screen's lines do with less then.
    BOOL smooth = NSProcessInfo.processInfo.thermalState < NSProcessInfoThermalStateSerious && !NSProcessInfo.processInfo.lowPowerModeEnabled;
    BOOL same = _frame && !_changed && lines && lines == _lines && ms >= _from && ms < _until && _line.translation == _translation;
    BOOL fresh = !same && [self layOut:lines at:ms];
    if (fresh || (_frame.words && ms != _drawnMs)) [self show:ms smooth:smooth];
    // A look that ends says so (follow). A lost one is asked again after a pause that tells no one.
    if (!lines) return trackID && !kept && !SGKaraokeLooking(trackID) ? kAskLyricsAgain : -1;
    if (position < 0) return kNoPosition;
    NSInteger change = SGLyricsPiPMsToDraw(_until == NSIntegerMax ? -1 : _until - ms, _frame.words, ms, smooth ? kStepMs : 0);
    // A ms on, past the truncation of the position.
    return change > 0 ? (change + 1) / 1000.0 / self.rate : -1;
}

// Lays out what `lines` have at `ms`, or without them a message. NO when that is the picture there already.
- (BOOL)layOut:(NSArray<SGKaraokeLine *> *)lines at:(NSInteger)ms {
    SPTPlayerState *state = SGPlayerState();
    SGLyricsPiPScene *(^scene)(void);
    NSString *key;
    _changed = NO;
    _lines = lines;
    _line = nil;
    if (lines) {
        NSInteger index = SGKaraokeLeadLine(lines, ms), change = SGKaraokeMsToChange(lines, ms, -1);
        BOOL resting = index >= 0 && SGKaraokeInBreak(lines, index, ms);
        NSDictionary *look = SGLyricsLookPlist();
        SGLyricsPiPTexts texts = {.romanised = SGFlag(SGKeyLyricsRomanised, NO), .estimates = SGFlag(SGKeyLyricsSimulateWords, NO)};
        texts.replace = texts.romanised && SGFlag(SGKeyLyricsRomanisedReplace, NO);
        if ([look[@"translation"] boolValue]) SGLyricsSyncSavedTranslationOnce(SGKaraokePlayingTrack(), lines);
        _line = index >= 0 ? lines[(NSUInteger)index] : nil;
        _from = ms;
        _until = change > 0 ? ms + change : NSIntegerMax;
        key = [NSString stringWithFormat:@"%p %ld %d %@%@%@ %d%d%d %@", lines, (long)index, resting, look[@"pronunciation"], look[@"translation"],
               [look[@"order"] componentsJoinedByString:@""], texts.romanised, texts.replace, texts.estimates, _line.translation];
        scene = ^{ return SGLyricsPiPSceneFor(lines, index, resting, look, texts); };
    } else {
        SGLyricsPiPKind kind = kindOf(state);
        NSString *title = state.track.trackTitle, *artist = state.track.artistName, *note = nil;
        NSString *trackID = kind == SGLyricsPiPSong ? SGKaraokePlayingTrack() : nil;
        if (kind == SGLyricsPiPAd) {
            title = SGL(@"Advertisement");
            artist = nil;
            note = SGL(@"The lyrics come back with the next song");
        } else if (kind == SGLyricsPiPEpisode) {
            note = SGL(@"Podcasts have no lyrics here");
        } else if (kind == SGLyricsPiPNothing) {
            note = SGL(@"Nothing is playing");
        } else if (trackID) {
            BOOL plain = SGKaraokeLinesForTrack(trackID).count > 0;
            note = plain ? SGL(@"These lyrics have no timing to follow") : SGKaraokeLooking(trackID) ? SGL(@"Looking for lyrics") : SGL(@"No lyrics for this song");
        }
        key = [NSString stringWithFormat:@"%@ %@ %@ %@", _track, title, artist, note];
        scene = ^{ return message(title, artist, note); };
    }
    _translation = _line.translation;

    SGLyricsPiPBackground background = (SGLyricsPiPBackground)SGInt(SGKeyLyricsPiPBackground, SGLyricsPiPCover);
    NSInteger textSize = MIN(MAX(SGInt(SGKeyLyricsPiPTextSize, 1), 0), 2);
    CGSize size = SGLyricsPiPSize((SGLyricsPiPShape)SGInt(SGKeyLyricsPiPShape, SGLyricsPiPWide), _width);
    BOOL contrast = UIAccessibilityDarkerSystemColorsEnabled();
    NSString *backdropKey = [NSString stringWithFormat:@"%ld %@ %@", (long)background, NSStringFromCGSize(size), background == SGLyricsPiPBlack ? @"" : _cover ? _track : nil];
    key = [NSString stringWithFormat:@"%@ %@ %ld %d", key, backdropKey, (long)textSize, contrast];
    if ([key isEqualToString:_frameKey]) return NO;
    if (![backdropKey isEqualToString:_backdropKey]) {
        CGImageRelease(_backdrop);
        _backdrop = SGLyricsPiPBackdrop(_cover.CGImage, size, background);
        _backdropKey = backdropKey;
    }
    _frame = [[SGLyricsPiPFrame alloc] initWithScene:scene() size:size textScale:SGLyricsPiPTextScales[textSize] contrast:contrast backdrop:_backdrop];
    _frameKey = key;
    return YES;
}

- (void)show:(NSInteger)ms smooth:(BOOL)smooth {
    AVSampleBufferDisplayLayer *layer = (AVSampleBufferDisplayLayer *)_host.layer;
    CGSize size = _frame.size;
    if (_format) {
        CMVideoDimensions held = CMVideoFormatDescriptionGetDimensions(_format);
        if (held.width != (int32_t)size.width || held.height != (int32_t)size.height) {
            CFRelease(_format);
            _format = NULL;
            CVPixelBufferPoolRelease(_pool);
            _pool = NULL;
        }
    }
    if (!_pool) {
        NSDictionary *attributes = @{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(size.width),
                                     (id)kCVPixelBufferHeightKey: @(size.height), (id)kCVPixelBufferIOSurfacePropertiesKey: @{}};
        CVPixelBufferPoolCreate(kCFAllocatorDefault, NULL, (__bridge CFDictionaryRef)attributes, &_pool);
    }
    CVPixelBufferRef pixels = NULL;
    if (!_pool || CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, _pool, &pixels) != kCVReturnSuccess) return;
    CVPixelBufferLockBaseAddress(pixels, 0);
    [_frame drawAt:ms smooth:smooth into:CVPixelBufferGetBaseAddress(pixels) bytesPerRow:CVPixelBufferGetBytesPerRow(pixels)];
    CVPixelBufferUnlockBaseAddress(pixels, 0);
    if (!_format) CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, pixels, &_format);
    CMSampleTimingInfo timing = {kCMTimeInvalid, CMTimebaseGetTime(layer.controlTimebase), kCMTimeInvalid};
    CMSampleBufferRef sample = NULL;
    if (_format) CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, pixels, _format, &timing, &sample);
    CVPixelBufferRelease(pixels);
    if (!sample) return;
    CFMutableDictionaryRef attachments = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(CMSampleBufferGetSampleAttachmentsArray(sample, true), 0);
    CFDictionarySetValue(attachments, kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
    // The layer fails when the system takes its decoder away in the background, and holds only so many pictures.
    if (layer.status == AVQueuedSampleBufferRenderingStatusFailed || layer.requiresFlushToResumeDecoding || !layer.readyForMoreMediaData) [layer flush];
    [layer enqueueSampleBuffer:sample];
    CFRelease(sample);
    _drawnMs = ms;
}

#pragma mark - AVPictureInPictureControllerDelegate

- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)pip {
    if (pip != _pip) return;
    _itself = !_asked;
    SGLog(@"lyrics pip: up%@", _itself ? @" by itself" : @"");
    _asked = NO;
    _up = YES;
    [self sync];
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pip failedToStartPictureInPictureWithError:(NSError *)error {
    if (pip == _pip) [self failed:error];
}

- (void)pictureInPictureControllerWillStopPictureInPicture:(AVPictureInPictureController *)pip {
    if (pip != _pip) return;
    _closing = YES;
    SGLog(@"lyrics pip: closing, last reported %d wide, %.0f pixels a point here, drawn %.0f wide", _reported, _host.traitCollection.displayScale, _width);
}

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)pip {
    if (pip != _pip) return;
    SGLog(@"lyrics pip: closed");
    [self end];
    [self settle];
}

// Spotify comes back as it was left; there is no page of the window's to bring up.
- (void)pictureInPictureController:(AVPictureInPictureController *)pip restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL))done {
    done(YES);
}

#pragma mark - AVPictureInPictureSampleBufferPlaybackDelegate

// The window's close button is a pause as well, and says that the window goes only after it, in the same turn of the
// main queue. So the player is told on the next one, and not when the window is going: the song plays on.
- (void)pictureInPictureController:(AVPictureInPictureController *)pip setPlaying:(BOOL)playing {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (pip == self->_pip && !self->_closing) [self tellPlaying:playing];
    });
}

- (void)tellPlaying:(BOOL)playing {
    if (playing != self.paused) return;
    id<SPTPlayer> player = SGPlayer();
    _toldPlaying = @(playing);
    _toldAt = CFAbsoluteTimeGetCurrent();
    if (playing) [player resume:nil];
    else [player pause:nil];
    AVPictureInPictureController *pip = _pip;
    [pip invalidatePlaybackState];
    [self sync];
    // Should the player not do it, the button goes back to what is so.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kTold + 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (pip != self->_pip) return;
        [pip invalidatePlaybackState];
        [self sync];
    });
}

- (CMTimeRange)pictureInPictureControllerTimeRangeForPlayback:(AVPictureInPictureController *)pip {
    double length = SGPlayerState().duration;
    return CMTimeRangeMake(kCMTimeZero, length > 0 ? CMTimeMakeWithSeconds(length, 1000) : kCMTimePositiveInfinity);
}

- (BOOL)pictureInPictureControllerIsPlaybackPaused:(AVPictureInPictureController *)pip {
    return self.paused;
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pip didTransitionToRenderSize:(CMVideoDimensions)size {
    if (pip != _pip || size.width <= 0) return;
    _reported = size.width;
    // In points on the simulator, whatever its type says. Should a phone say pixels, this draws more than it needs, up to
    // the most.
    CGFloat width = MIN(MAX(size.width * _host.traitCollection.displayScale, kLeastWidth), kMostWidth);
    if (fabs(width - _width) < kSameWidth) return;
    _width = width;
    _changed = YES;
    // Later: this is also called from inside enqueueSampleBuffer:, where drawing gives the next picture, and so on.
    dispatch_async(dispatch_get_main_queue(), ^{ [self sync]; });
}

// The button says how many seconds, so it goes about that far, to the start of the line there.
- (void)pictureInPictureController:(AVPictureInPictureController *)pip skipByInterval:(CMTime)interval completionHandler:(void (^)(void))done {
    NSInteger position = self.position;
    if (pip == _pip && position >= 0) {
        NSInteger delay = SGKaraokeDelayMs(), length = (NSInteger)(SGPlayerState().duration * 1000);
        NSInteger target = SGLyricsPiPSkipTarget(timedLines(), position - delay, (NSInteger)(CMTimeGetSeconds(interval) * 1000), length) + delay;
        _toldMs = MAX(target, 0);
        _soughtAt = CFAbsoluteTimeGetCurrent();
        SGKaraokeSeek(_toldMs);
        [self sync];
    }
    done();   // always, or the window's buttons wait for it
}

// Spotify's sound goes on when the window closes and when the phone locks.
- (BOOL)pictureInPictureControllerShouldProhibitBackgroundAudioPlayback:(AVPictureInPictureController *)pip {
    return NO;
}

@end

#pragma mark - what the rest of the mod asks

UIAction *SGLyricsPiPAction(void) {
    SGLyricsPiP *pip = SGLyricsPiP.shared;
    if (!pip->_up && (!AVPictureInPictureController.isPictureInPictureSupported || !SGKaraokeRuns() || !timedLines() || SGPlayerVideoShowing())) return nil;
    return [UIAction actionWithTitle:pip->_up ? SGL(@"Close Picture in Picture") : SGL(@"Lyrics in Picture in Picture")
                               image:[UIImage systemImageNamed:pip->_up ? @"pip.exit" : @"pip.enter"] identifier:nil
                             handler:^(UIAction *action) { [pip toggle]; }];
}

void SGLyricsPiPWatch(UIView *lyrics) {
    if (!AVPictureInPictureController.isPictureInPictureSupported || !SGKaraokeRuns()) return;
    SGLyricsPiP *pip = SGLyricsPiP.shared;
    pip->_lyrics = lyrics;
    [pip settle];
}

void SGLyricsPiPSettingsChanged(void) {
    SGLyricsPiP *pip = SGLyricsPiP.shared;
    // One held ready has the old shape: made again.
    if (pip->_pip && !pip->_up && !pip->_asked) [pip end];
    [pip placeHost];
    [pip changed];
}
