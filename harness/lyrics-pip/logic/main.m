// When the Picture in Picture window asks for lyrics, closes, is held ready and lays its picture out: the tweak's own
// LyricsPiP.m on the Mac. The system's window, SpringBoard's lock state, the app's state, the player and the lyrics are
// this file's, so nothing comes on screen and nothing plays. Exits 1 on any failure. The lines are made up.
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <notify.h>
#import <objc/runtime.h>
#import <time.h>
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsPiP/LyricsPiP.h"
#import "Shared/LyricsPiP/SGLyricsPiPFrame.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/PlayerSettings.h"
#import "Shared/Player/PlayerState.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("  %s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    fflush(stdout);
    if (!ok) failures++;
}

static void pass(NSTimeInterval seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static void post(NSNotificationName name) { [NSNotificationCenter.defaultCenter postNotificationName:name object:nil]; }
static id pip(void) { return [NSClassFromString(@"SGLyricsPiP") valueForKey:@"shared"]; }
static BOOL up(void) { return [[pip() valueForKey:@"_up"] boolValue]; }

#pragma mark - the system's window

static NSInteger sg_windows, sg_pictures;   // controllers made, pictures given

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
@implementation AVPictureInPictureController {   // HarnessPiP here
    AVPictureInPictureControllerContentSource *_contentSource;
    BOOL _automatic;
}
@synthesize delegate = _delegate, requiresLinearPlayback = _requiresLinearPlayback;
+ (BOOL)isPictureInPictureSupported { return YES; }
- (instancetype)initWithContentSource:(AVPictureInPictureControllerContentSource *)source {
    if (!(self = [super init])) return nil;
    _contentSource = source;
    sg_windows++;
    return self;
}
- (AVPictureInPictureControllerContentSource *)contentSource { return _contentSource; }
- (void)setContentSource:(AVPictureInPictureControllerContentSource *)source { _contentSource = source; }
- (BOOL)canStartPictureInPictureAutomaticallyFromInline { return _automatic; }
- (void)setCanStartPictureInPictureAutomaticallyFromInline:(BOOL)automatic { _automatic = automatic; }
- (BOOL)isPictureInPicturePossible { return YES; }
- (BOOL)isPictureInPictureActive { return up(); }
- (BOOL)isPictureInPictureSuspended { return NO; }
- (void)invalidatePlaybackState {}
- (void)startPictureInPicture { [_delegate pictureInPictureControllerWillStartPictureInPicture:self]; }
- (void)stopPictureInPicture {
    [_delegate pictureInPictureControllerWillStopPictureInPicture:self];
    [_delegate pictureInPictureControllerDidStopPictureInPicture:self];
}
@end
#pragma clang diagnostic pop

static AVPictureInPictureController *controller(void) { return [pip() valueForKey:@"_pip"]; }

#pragma mark - the phone

static uint64_t sg_locked;
static void (^sg_lockChanged)(int);

uint32_t notify_get_state(int token, uint64_t *state) {
    *state = sg_locked;
    return NOTIFY_STATUS_OK;
}
uint32_t notify_register_dispatch(const char *name, int *token, dispatch_queue_t queue, notify_handler_t handler) {
    *token = 1;
    sg_lockChanged = [handler copy];
    return NOTIFY_STATUS_OK;
}
static void lock(BOOL on) {
    sg_locked = on;
    sg_lockChanged(1);
}

@interface HarnessWindow : UIView
@property (nonatomic) UIWindowLevel windowLevel;
@end
@implementation HarnessWindow
@end
// The lyrics, on screen.
@interface HarnessLyrics : UIView
@end
@implementation HarnessLyrics
- (UIWindow *)window { return (UIWindow *)NSNull.null; }
@end

@interface HarnessScene : NSObject
@property (nonatomic, strong) NSArray *windows;
@end
@implementation HarnessScene
- (BOOL)isKindOfClass:(Class)kind { return kind == UIWindowScene.class || [super isKindOfClass:kind]; }
@end

@interface HarnessApp : NSObject
@property (nonatomic) UIApplicationState applicationState;
@property (nonatomic, strong) NSSet *connectedScenes;
@end
@implementation HarnessApp
@end
static HarnessApp *sg_app;
static HarnessWindow *sg_window;

static void leave(void) {
    sg_app.applicationState = UIApplicationStateInactive;
    post(UIApplicationWillResignActiveNotification);
    sg_app.applicationState = UIApplicationStateBackground;
    post(UIApplicationDidEnterBackgroundNotification);
}
static void comeBack(void) {
    sg_app.applicationState = UIApplicationStateActive;
    post(UIApplicationDidBecomeActiveNotification);
}
// With Spotify in front: SpringBoard's word first, then the app goes.
static void lockOver(void) {
    lock(YES);
    leave();
}
// Left while a window is held ready, iOS starts it.
static void systemStarts(void) {
    if (controller().canStartPictureInPictureAutomaticallyFromInline) [controller() startPictureInPicture];
}

#pragma mark - the player

@interface Track : NSObject
@property (nonatomic, copy) NSString *URI, *trackTitle, *artistName;
@end
@implementation Track
@end
@interface State : NSObject
@property (nonatomic, strong) Track *track;
@property (nonatomic) BOOL isPaused;
@property (nonatomic) double duration, playbackSpeed;
@end
@implementation State
@end

static State *sg_state;
static id<SGPlayerStateObserver> sg_observer;
static NSInteger sg_from;
static CFTimeInterval sg_since;

NSString *SGURIString(id uri) { return uri; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) { sg_observer = observer; }
SPTPlayerState *SGPlayerState(void) { return (SPTPlayerState *)sg_state; }
id SGPlayer(void) { return nil; }
NSInteger SGKaraokePositionMs(void) { return sg_from + (sg_state.isPaused ? 0 : (NSInteger)((CACurrentMediaTime() - sg_since) * 1000)); }
void SGKaraokeSeek(NSInteger ms) { sg_from = ms; sg_since = CACurrentMediaTime(); }
NSString *SGKaraokePlayingTrack(void) { return [sg_state.track.URI componentsSeparatedByString:@":"].lastObject; }

static void report(void) {
    [sg_observer playerStateDidReport:(SPTPlayerState *)sg_state];
    [sg_observer playerStateDidChange:(SPTPlayerState *)sg_state];
}
static void play(NSString *track) {
    State *state = [State new];
    state.track = [Track new];
    state.track.URI = [@"spotify:track:" stringByAppendingString:track];
    state.track.trackTitle = track;
    state.duration = 300;
    state.playbackSpeed = 1;
    sg_state = state;
    SGKaraokeSeek(0);
    report();
}
static void setPaused(BOOL paused) {
    SGKaraokeSeek(SGKaraokePositionMs());
    sg_state.isPaused = paused;
    report();
}

#pragma mark - the lyrics

NSNotificationName const SGKaraokeLinesKeptNotification = @"kept";
NSNotificationName const SGLyricsTranslationsDidChangeNotification = @"translations";
NSString *const SGPlayerTransitionEndedNotification = @"transition";

// A line every 3 s, eight words with no rest between them.
static NSArray<SGKaraokeLine *> *song(void) {
    NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray array];
    for (NSInteger i = 0; i < 60; i++) {
        NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
        for (NSString *text in [@"all of the lights go down in town" componentsSeparatedByString:@" "]) {
            SGKaraokeWord *word = [SGKaraokeWord new];
            word.text = text;
            word.start = i * 3000 + (NSInteger)words.count * 375;
            word.end = word.start + 375;
            [words addObject:word];
        }
        SGKaraokeLine *line = [SGKaraokeLine new];
        line.words = words;
        line.start = i * 3000;
        line.end = line.start + 3000;
        [lines addObject:line];
    }
    return lines;
}

static NSMutableDictionary<NSString *, NSArray<SGKaraokeLine *> *> *sg_lyrics;
static NSMutableSet<NSString *> *sg_requested, *sg_looking;
static NSMutableDictionary *sg_look;
static NSInteger sg_asked, sg_lookReads;

NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *track) { return track ? sg_lyrics[track] : nil; }
BOOL SGKaraokeRuns(void) { return YES; }
BOOL SGKaraokeLooking(NSString *track) { return track && [sg_looking containsObject:track]; }
NSInteger SGKaraokeDelayMs(void) { return 0; }
NSDictionary *SGLyricsLookPlist(void) { sg_lookReads++; return [sg_look copy]; }
void SGLyricsSyncSavedTranslationOnce(NSString *track, NSArray<SGKaraokeLine *> *lines) {}

// As KaraokeSource.x does it. "none": a source of the mod's that has nothing, and nothing to ask Spotify with, so the
// song may be asked for again at once. "lost": the first request is lost and pauses for a second, the second has lines.
void SGKaraokeRequestLyrics(NSString *track) {
    if (!track || sg_lyrics[track] || [sg_requested containsObject:track]) return;
    sg_asked++;
    [sg_requested addObject:track];
    [sg_looking addObject:track];
    BOOL lost = [track isEqualToString:@"lost"], answers = lost && sg_asked > 1;
    dispatch_async(dispatch_get_main_queue(), ^{
        [sg_looking removeObject:track];
        if (answers) sg_lyrics[track] = song();
        else if (!lost) [sg_requested removeObject:track];
        else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [sg_requested removeObject:track]; });
        post(SGKaraokeLinesKeptNotification);
    });
}

BOOL SGPlayerIsOpen(void) { return YES; }
static BOOL sg_video;
BOOL SGPlayerVideoShowing(void) { return sg_video; }
NSString *SGL(NSString *english) { return english; }
void SGShowNotice(UIViewController *owner, NSString *title, NSString *message) {}

#pragma mark - the parts

static void set(NSString *key, id value) {
    NSMutableDictionary *all = [[NSUserDefaults.standardUserDefaults volatileDomainForName:NSArgumentDomain] mutableCopy];
    all[key] = value;
    [NSUserDefaults.standardUserDefaults setVolatileDomain:all forName:NSArgumentDomain];
    SGPrefsChanged();
}

static void toggle(BOOL wanted) {
    if (up() == wanted) return;
    [SGLyricsPiPAction() performWithSender:nil target:nil];
    pass(0.3);
    if (up() != wanted) check(NO, wanted ? @"the window comes up" : @"the window goes");
}

static void lyrics(void) {
    printf("asking for lyrics\n");
    play(@"song");
    toggle(YES);
    sg_asked = 0;
    play(@"none");
    pass(2);
    check(sg_asked == 1, [NSString stringWithFormat:@"a song without lyrics is asked for once at first: %ld in 2 s", (long)sg_asked]);
    pass(4);
    check(sg_asked == 2, [NSString stringWithFormat:@"and once more after 5 s: %ld in 6 s", (long)sg_asked]);
    setPaused(YES);
    sg_asked = 0;
    pass(6);
    check(sg_asked == 0, [NSString stringWithFormat:@"not while it is paused: %ld in 6 s", (long)sg_asked]);
    sg_asked = 0;
    play(@"lost");
    pass(7);
    NSInteger from = sg_pictures;
    pass(1);
    check(sg_asked == 2 && sg_pictures - from > 5, [NSString stringWithFormat:@"a request that was lost is made again, and the lyrics come: %ld requests", (long)sg_asked]);
    play(@"song");
    toggle(NO);
}

static void hold(BOOL on) {
    set(SGKeyLyricsPiPAuto, @(on));
    SGLyricsPiPSettingsChanged();
}

static void locks(void) {
    printf("locks\n");
    play(@"song");
    toggle(YES);
    lockOver();
    pass(3);
    lock(NO);
    pass(0.5);
    comeBack();
    check(up(), @"locked over Spotify and unlocked to it, the window stays");
    pass(2);
    post(UIApplicationWillResignActiveNotification);
    post(UIApplicationDidBecomeActiveNotification);
    check(up(), @"and after Notification Center later on");
    lockOver();
    lock(NO);
    pass(3);
    comeBack();
    check(!up(), @"unlocked to another app, it goes once Spotify is back");
    toggle(YES);
    lockOver();
    lock(NO);
    pass(3);
    lock(YES);
    lock(NO);
    comeBack();
    check(!up(), @"and with that app locked over before");
    toggle(YES);
    leave();
    lock(YES);
    lock(NO);
    comeBack();
    check(!up(), @"left for another app and locked there, it goes");

    hold(YES);
    leave();
    systemStarts();
    check(up(), @"started by itself");
    comeBack();
    check(!up(), @"it goes once Spotify is back");
    lockOver();
    systemStarts();
    check(up(), @"started by itself at a lock");
    lock(NO);
    pass(0.5);
    comeBack();
    check(!up(), @"it goes though Spotify was in front all along");
    hold(NO);
    toggle(NO);
}

static void held(void) {
    printf("held ready\n");
    play(@"song");
    hold(YES);
    AVPictureInPictureController *first = controller();
    check(first.canStartPictureInPictureAutomaticallyFromInline, @"a playing song's lyrics have a window ready");
    NSInteger made = sg_windows;
    for (int i = 0; i < 5; i++) {
        setPaused(YES);
        if (controller().canStartPictureInPictureAutomaticallyFromInline) check(NO, @"paused, it may not start");
        setPaused(NO);
    }
    check(sg_windows == made && controller() == first, [NSString stringWithFormat:@"five pauses make no other: %ld made", (long)(sg_windows - made)]);
    check(controller().canStartPictureInPictureAutomaticallyFromInline, @"playing again, it may start");
    setPaused(YES);
    NSInteger from = sg_pictures;
    double (^cpu)(void) = ^{ return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) / 1e6; };
    double before = cpu();
    pass(3);
    CMTimebaseRef clock = controller() ? ((AVSampleBufferDisplayLayer *)((UIView *)[pip() valueForKey:@"_host"]).layer).controlTimebase : NULL;
    check(sg_pictures == from && ![pip() valueForKey:@"_timer"] && (!clock || CMTimebaseGetRate(clock) == 0),
          [NSString stringWithFormat:@"paused, no picture, no timer and a clock that stands: %.1f ms of CPU in 3 s", cpu() - before]);
    leave();
    check(!controller().canStartPictureInPictureAutomaticallyFromInline && sg_pictures == from, @"left while paused, it does not start");
    comeBack();
    setPaused(NO);
    pass(0.1);
    from = sg_pictures;
    leave();
    check(controller().canStartPictureInPictureAutomaticallyFromInline && sg_pictures == from + 1, @"left while playing, it may, with a new picture");
    comeBack();
    hold(NO);
    check(!controller(), @"switched off, it goes");
}

// A song switched to its music video while its lyrics are in the window.
static void video(void) {
    printf("a music video\n");
    play(@"song");
    toggle(YES);
    sg_video = YES;
    report();
    pass(0.3);
    check(up(), @"the window stays as the video starts");
    toggle(NO);
    toggle(YES);
    check(up(), @"and comes up over a video");
    leave();
    comeBack();
    check(!up(), @"left for another app, it goes once Spotify is back");
    hold(YES);
    check(!controller(), @"none is held ready over a video");
    sg_video = NO;
    report();
    check(controller() != nil, @"until the song is sound alone again");
    hold(NO);
}

static void steps(void) {
    printf("steps of a word\n");
    sg_lyrics[@"song"] = song();
    play(@"song");
    toggle(YES);
    SGKaraokeSeek(200);
    [pip() performSelector:@selector(sync)];
    NSInteger reads = sg_lookReads, from = sg_pictures;
    pass(2);
    check(sg_pictures - from > 15 && sg_lookReads - reads <= 1,
          [NSString stringWithFormat:@"within a line, %ld pictures and the look read %ld times", (long)(sg_pictures - from), (long)(sg_lookReads - reads)]);
    reads = sg_lookReads;
    from = sg_pictures;
    pass(6);
    check(sg_lookReads - reads >= 2 && sg_lookReads - reads <= 4, [NSString stringWithFormat:@"over two lines, %ld pictures and %ld times", (long)(sg_pictures - from), (long)(sg_lookReads - reads)]);

    // Each of these has to be in the picture at once, in the middle of a line.
    id (^frame)(void) = ^{ return [pip() valueForKey:@"_frame"]; };
    void (^changes)(NSString *, void (^)(void)) = ^(NSString *what, void (^change)(void)) {
        SGKaraokeSeek(30200);
        [pip() performSelector:@selector(sync)];
        id was = frame();
        pass(0.2);
        BOOL steady = frame() == was;
        change();
        pass(0.2);
        check(steady && frame() != was, what);
    };
    sg_lyrics[@"song"][10].translation = @"todas las luces";
    changes(@"the translation switched on", ^{ sg_look[@"translation"] = @YES; post(SGLyricsDisplayDidChangeNotification); });
    changes(@"another translation of the line", ^{ sg_lyrics[@"song"][10].translation = @"se apagan"; });
    changes(@"other lines for the song", ^{
        NSArray<SGKaraokeLine *> *lines = song();
        lines[10].translation = @"las luces";
        sg_lyrics[@"song"] = lines;
    });
    changes(@"the text size", ^{ set(SGKeyLyricsPiPTextSize, @2); SGLyricsPiPSettingsChanged(); });
    changes(@"the window's size", ^{ [pip() pictureInPictureController:controller() didTransitionToRenderSize:(CMVideoDimensions){1000, 562}]; });
    changes(@"the next line", ^{ SGKaraokeSeek(33100); [pip() performSelector:@selector(sync)]; });
    changes(@"the line before, after a skip", ^{ SGKaraokeSeek(27100); [pip() performSelector:@selector(sync)]; });

    // What a step costs besides drawing: the same moment again and again draws nothing.
    setPaused(YES);
    pass(0.2);
    from = sg_pictures;
    double before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) / 1e3;
    for (int i = 0; i < 5000; i++) [pip() performSelector:@selector(sync)];
    printf("  a step without its drawing: %.1f us on this Mac's CPU, %ld lines\n", (clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) / 1e3 - before) / 5000,
           (long)sg_lyrics[@"song"].count);
    check(sg_pictures == from, @"which draws nothing");
    setPaused(NO);
    toggle(NO);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        sg_app = [HarnessApp new];
        sg_window = [[HarnessWindow alloc] initWithFrame:CGRectMake(0, 0, 390, 844)];
        HarnessScene *scene = [HarnessScene new];
        scene.windows = @[sg_window];
        sg_app.connectedScenes = [NSSet setWithObject:scene];
        method_setImplementation(class_getClassMethod(UIApplication.class, @selector(sharedApplication)), imp_implementationWithBlock(^(id self) { return sg_app; }));
        method_setImplementation(class_getInstanceMethod(AVSampleBufferDisplayLayer.class, @selector(enqueueSampleBuffer:)),
                                 imp_implementationWithBlock(^(id self, CMSampleBufferRef sample) { sg_pictures++; }));
        sg_lyrics = [@{@"song": song()} mutableCopy];
        sg_requested = [NSMutableSet set];
        sg_looking = [NSMutableSet set];
        sg_look = [@{@"order": @[@0, @1, @2], @"pronunciation": @NO, @"translation": @NO} mutableCopy];
        HarnessLyrics *shown = [HarnessLyrics new];
        SGLyricsPiPWatch(shown);
        NSString *part = argc > 1 ? @(argv[1]) : nil;
        if (!part || [part isEqualToString:@"lyrics"]) lyrics();
        if (!part || [part isEqualToString:@"locks"]) locks();
        if (!part || [part isEqualToString:@"held"]) held();
        if (!part || [part isEqualToString:@"video"]) video();
        if (!part || [part isEqualToString:@"steps"]) steps();
    }
    printf(failures ? "FAILED: %d\n" : "all passed\n", failures);
    return failures ? 1 : 0;
}
