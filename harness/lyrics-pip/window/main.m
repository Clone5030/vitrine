// The Picture in Picture window itself: the tweak's own LyricsPiP.m and SGLyricsPiPFrame.m in a small app, with a
// player, lines and settings of the harness's own, on a simulator that has Picture in Picture (an iPad). It starts the
// real AVPictureInPictureController, plays silence, and counts the pictures given to the display layer. Every call back
// into the window's drawing from inside one of its own calls is kept, with its stack: a crash of 2026-12-22 was
// one of those without end. build.sh runs it. Exits 1 on any failure. The lines are made up.
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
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

static void say(NSString *line) {
    printf("%s\n", line.UTF8String);
    fflush(stdout);
}

// What AVKit calls and what the player is told, in order.
static void event(NSString *what) {
    static CFTimeInterval last;
    CFTimeInterval now = CACurrentMediaTime();
    say([NSString stringWithFormat:@"  +%.0f ms %@", last ? (now - last) * 1000 : 0, what]);
    last = now;
}

static void check(BOOL ok, NSString *what) {
    say([NSString stringWithFormat:@"  %@ %@", ok ? @"ok  " : @"FAIL", what]);
    if (!ok) failures++;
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
static __weak id<SGPlayerStateObserver> sg_observer;
static NSInteger sg_told;       // how often it was told to pause or play
static NSInteger sg_from;       // the position at sg_since, in ms
static CFTimeInterval sg_since;

NSString *SGURIString(id uri) { return uri; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) { sg_observer = observer; }
SPTPlayerState *SGPlayerState(void) { return (SPTPlayerState *)sg_state; }
NSInteger SGKaraokePositionMs(void) { return sg_from + (sg_state.isPaused ? 0 : (NSInteger)((CACurrentMediaTime() - sg_since) * 1000)); }
void SGKaraokeSeek(NSInteger ms) { sg_from = ms; sg_since = CACurrentMediaTime(); }
NSString *SGKaraokePlayingTrack(void) { return [sg_state.track.URI componentsSeparatedByString:@":"].lastObject; }

static void report(void) {
    [sg_observer playerStateDidReport:(SPTPlayerState *)sg_state];
    [sg_observer playerStateDidChange:(SPTPlayerState *)sg_state];
}

@interface Player : NSObject
@end
@implementation Player
- (id)pause:(id)options { [self setPaused:YES]; return nil; }
- (id)resume:(id)options { [self setPaused:NO]; return nil; }
- (void)setPaused:(BOOL)paused {
    sg_told++;
    event(paused ? @"the player pauses" : @"the player resumes");
    SGKaraokeSeek(SGKaraokePositionMs());
    sg_state.isPaused = paused;
    dispatch_async(dispatch_get_main_queue(), ^{ report(); });
}
@end
id SGPlayer(void) {
    static Player *player;
    return player ?: (player = [Player new]);
}

static void play(NSString *track) {
    State *state = [State new];
    state.track = [Track new];
    state.track.URI = [@"spotify:track:" stringByAppendingString:track];
    state.track.trackTitle = track;
    state.track.artistName = @"The Harness";
    state.duration = 300;
    state.playbackSpeed = 1;
    sg_state = state;
    SGKaraokeSeek(0);
    report();
}

#pragma mark - the lyrics

// A line every 3 s: eight words with no rest between them, or timed by the line alone.
static NSArray<SGKaraokeLine *> *song(SGKaraokeTiming timing) {
    NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray array];
    for (NSInteger i = 0; i < 100; i++) {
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
        line.timing = timing;
        [lines addObject:line];
    }
    return lines;
}

NSNotificationName const SGKaraokeLinesKeptNotification = @"kept";
NSNotificationName const SGLyricsTranslationsDidChangeNotification = @"translations";
NSString *const SGPlayerTransitionEndedNotification = @"transition";

NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *track) {
    static NSDictionary<NSString *, NSArray *> *songs;
    if (!songs) songs = @{@"words": song(SGKaraokeTimingWords), @"lines": song(SGKaraokeTimingLine)};
    return songs[track];
}
BOOL SGKaraokeRuns(void) { return YES; }
BOOL SGKaraokeLooking(NSString *track) { return NO; }
void SGKaraokeRequestLyrics(NSString *track) {}
NSInteger SGKaraokeDelayMs(void) { return 0; }
NSDictionary *SGLyricsLookPlist(void) { return @{@"order": @[@0, @1, @2], @"pronunciation": @NO, @"translation": @NO}; }
void SGLyricsSyncSavedTranslationOnce(NSString *track, NSArray<SGKaraokeLine *> *lines) {}
BOOL SGPlayerIsOpen(void) { return YES; }
BOOL SGPlayerVideoShowing(void) { return NO; }
NSString *SGL(NSString *english) { return english; }

static UIWindow *sg_window;
void SGShowNotice(UIViewController *owner, NSString *title, NSString *message) { say([NSString stringWithFormat:@"  notice: %@", title]); }

#pragma mark - what is watched

static NSInteger sg_pictures, sg_sizes, sg_depth;      // main thread
static CGSize sg_picture, sg_widest;
static CGFloat sg_window_width;                          // as last reported
static NSMutableOrderedSet<NSString *> *sg_ways;

// The stack from the call just made out to the window's own call around it; nil when nothing of the system's is between.
static NSString *way(void) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    BOOL systems = NO;
    for (NSString *frame in NSThread.callStackSymbols) {
        BOOL own = [frame containsString:@"LyricsPiPWindow"];
        if (own && ![frame containsString:@"SGLyricsPiP"]) continue;
        [names addObject:[[frame substringFromIndex:MIN(frame.length, (NSUInteger)59)] componentsSeparatedByString:@" + "][0]];
        if (own && systems) return [names componentsJoinedByString:@"\n      "];
        systems = !own;
    }
    return nil;
}

// Wraps a method of the window without arguments, and says so when it is entered from within any other of them.
static void watch(NSString *name) {
    SEL selector = NSSelectorFromString(name);
    Method method = class_getInstanceMethod(NSClassFromString(@"SGLyricsPiP"), selector);
    IMP before = method_getImplementation(method);
    BOOL counts = [@(method_copyReturnType(method)) isEqualToString:@"d"];
    void (^enter)(void) = ^{
        NSString *stack = sg_depth++ ? way() : nil;
        if (stack) [sg_ways addObject:[NSString stringWithFormat:@"%@ from\n      %@", name, stack]];
    };
    if (counts) method_setImplementation(method, imp_implementationWithBlock(^double(id self) {
        enter();
        double value = ((double (*)(id, SEL))before)(self, selector);
        sg_depth--;
        return value;
    }));
    else method_setImplementation(method, imp_implementationWithBlock(^(id self) {
        enter();
        ((void (*)(id, SEL))before)(self, selector);
        sg_depth--;
    }));
}

static void watchPictures(void) {
    Method method = class_getInstanceMethod(AVSampleBufferDisplayLayer.class, @selector(enqueueSampleBuffer:));
    void (*before)(id, SEL, CMSampleBufferRef) = (void (*)(id, SEL, CMSampleBufferRef))method_getImplementation(method);
    static NSInteger within;
    method_setImplementation(method, imp_implementationWithBlock(^(id self, CMSampleBufferRef sample) {
        CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(CMSampleBufferGetFormatDescription(sample));
        sg_picture = CGSizeMake(size.width, size.height);
        if (size.width > sg_widest.width) sg_widest = sg_picture;
        sg_pictures++;
        if (++within > 20) {
            check(NO, [NSString stringWithFormat:@"a picture is given from inside giving a picture, %ld deep:\n      %@", (long)within, way()]);
            exit(1);
        }
        before(self, @selector(enqueueSampleBuffer:), sample);
        within--;
    }));

    SEL selector = @selector(pictureInPictureController:didTransitionToRenderSize:);
    method = class_getInstanceMethod(NSClassFromString(@"SGLyricsPiP"), selector);
    void (*told)(id, SEL, id, CMVideoDimensions) = (void (*)(id, SEL, id, CMVideoDimensions))method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^(id self, id pip, CMVideoDimensions size) {
        sg_sizes++;
        sg_window_width = size.width;
        if (within < 3 && sg_sizes < 60) say([NSString stringWithFormat:@"  the window says %d x %d%@, the last picture was %@", size.width, size.height,
                            within ? @" while a picture is given" : @"", NSStringFromCGSize(sg_picture)]);
        told(self, selector, pip, size);
    }));
}

// The delegate's other calls: said, and passed on where the window has them.
static void watchCalls(void) {
    Class window = NSClassFromString(@"SGLyricsPiP");
    SEL play = @selector(pictureInPictureController:setPlaying:);
    void (*playing)(id, SEL, id, BOOL) = (void (*)(id, SEL, id, BOOL))class_getMethodImplementation(window, play);
    class_replaceMethod(window, play, imp_implementationWithBlock(^(id self, id pip, BOOL on) {
        event(on ? @"setPlaying:YES" : @"setPlaying:NO");
        playing(self, play, pip, on);
    }), "v@:@B");
    SEL restore = @selector(pictureInPictureController:restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:);
    void (*restoring)(id, SEL, id, id) = (void (*)(id, SEL, id, id))class_getMethodImplementation(window, restore);
    class_replaceMethod(window, restore, imp_implementationWithBlock(^(id self, id pip, id done) {
        event(@"restoreUserInterface");
        restoring(self, restore, pip, done);
    }), "v@:@@");
    for (NSString *name in @[@"WillStart", @"WillStop", @"DidStop"]) {
        SEL selector = NSSelectorFromString([NSString stringWithFormat:@"pictureInPictureController%@PictureInPicture:", name]);
        Method method = class_getInstanceMethod(window, selector);
        void (*before)(id, SEL, id) = method ? (void (*)(id, SEL, id))method_getImplementation(method) : NULL;
        class_replaceMethod(window, selector, imp_implementationWithBlock(^(id self, id pip) {
            event(name);
            if (before) before(self, selector, pip);
        }), "v@:@");
    }
}

// A stop of the window's own is told to AVKit as one by its close button, by the reason it is given: AVKit then says
// setPlaying:NO too. Only the order differs: with the button pressed by hand (`stay`) WillStop comes after it.
static BOOL sg_asCloseButton;
static void watchReason(void) {
    SEL selector = NSSelectorFromString(@"pictureInPictureProxy:willStopPictureInPictureWithAnimationType:reason:");
    Method method = class_getInstanceMethod(NSClassFromString(@"AVPictureInPicturePlatformAdapter"), selector);
    void (*before)(id, SEL, id, NSInteger, NSInteger) = (void (*)(id, SEL, id, NSInteger, NSInteger))method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^(id self, id proxy, NSInteger animation, NSInteger reason) {
        event([NSString stringWithFormat:@"the window stops, reason %ld", (long)reason]);
        before(self, selector, proxy, animation, sg_asCloseButton ? 1 : reason);
    }));
}

static void watchApp(void) {
    for (NSNotificationName name in @[UIApplicationWillResignActiveNotification, UIApplicationDidEnterBackgroundNotification, UIApplicationDidBecomeActiveNotification,
                                      UIApplicationProtectedDataWillBecomeUnavailable, UIApplicationProtectedDataDidBecomeAvailable]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) { event(name); }];
    }
    static int token;
    notify_register_dispatch("com.apple.springboard.lockstate", &token, dispatch_get_main_queue(), ^(int t) {
        uint64_t locked = 0;
        notify_get_state(t, &locked);
        event([NSString stringWithFormat:@"locked %llu, suspended %@, %ld pictures", locked,
               [[NSClassFromString(@"SGLyricsPiP") valueForKey:@"shared"] valueForKeyPath:@"_pip.pictureInPictureSuspended"], (long)sg_pictures]);
    });
}

#pragma mark - the steps, off the main thread

static void onMain(void (^block)(void)) { dispatch_sync(dispatch_get_main_queue(), block); }

static BOOL until(NSTimeInterval most, BOOL (^met)(void)) {
    for (NSTimeInterval t = 0; t < most; t += 0.05) {
        __block BOOL done = NO;
        onMain(^{ done = met(); });
        if (done) return YES;
        [NSThread sleepForTimeInterval:0.05];
    }
    return NO;
}

static double perSecond(NSTimeInterval seconds) {
    __block NSInteger from = 0, to = 0;
    CFTimeInterval start = CACurrentMediaTime();
    onMain(^{ from = sg_pictures; });
    [NSThread sleepForTimeInterval:seconds];
    onMain(^{ to = sg_pictures; });
    return (to - from) / (CACurrentMediaTime() - start);
}

static void rate(NSString *when, double least, double most) {
    [NSThread sleepForTimeInterval:1];
    double pictures = perSecond(4);
    check(pictures >= least && pictures <= most, [NSString stringWithFormat:@"%@: %.1f pictures a second", when, pictures]);
}

static BOOL up(void) { return [SGLyricsPiPAction().title hasPrefix:@"Close"]; }

static void toggle(BOOL wanted, NSString *what) {
    onMain(^{ [SGLyricsPiPAction() performWithSender:nil target:nil]; });
    check(until(8, ^{ return (BOOL)(up() == wanted); }), what);
}

static AVAudioPlayer *silence(void) {
    NSMutableData *wav = [NSMutableData dataWithBytes:"RIFF\0\0\0\0WAVEfmt \x10\0\0\0\x01\0\x01\0\x40\x1f\0\0\x80\x3e\0\0\x02\0\x10\0data\0\0\0\0" length:44];
    uint32_t bytes = 16000, all = bytes + 36;
    [wav replaceBytesInRange:NSMakeRange(4, 4) withBytes:&all];
    [wav replaceBytesInRange:NSMakeRange(40, 4) withBytes:&bytes];
    [wav increaseLengthBy:bytes];
    AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithData:wav error:NULL];
    player.numberOfLoops = -1;
    [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:NULL];
    [AVAudioSession.sharedInstance setActive:YES error:NULL];
    return [player play] ? player : nil;
}

// How often the window looks for the song's cover, which this app never gives.
static void covers(void) {
    static _Atomic int asked;
    Method method = class_getInstanceMethod(MPNowPlayingInfoCenter.class, @selector(nowPlayingInfo));
    method_setImplementation(method, imp_implementationWithBlock(^NSDictionary *(id self) { asked++; return nil; }));
    say(@"a song with no cover");
    toggle(YES, @"the window comes up");
    [NSThread sleepForTimeInterval:6];
    asked = 0;
    double drawn = perSecond(6);
    check(drawn > 5 && asked >= 1 && asked <= 2, [NSString stringWithFormat:@"looked for %d times in 6 s, at %.1f pictures a second", asked, drawn]);
    onMain(^{
        [NSUserDefaults.standardUserDefaults setInteger:SGLyricsPiPBlack forKey:SGKeyLyricsPiPBackground];
        SGLyricsPiPSettingsChanged();
        play(@"words");
    });
    asked = 0;
    drawn = perSecond(3);
    check(drawn > 5 && asked == 0, [NSString stringWithFormat:@"with the Black background %d times in 3 s, at %.1f pictures a second", asked, drawn]);
    onMain(^{ [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyLyricsPiPBackground]; });
    toggle(NO, @"the window goes");
}

static void pictures(void) {
    say(@"start, on a song timed by the word");
    toggle(YES, @"the window comes up");
    rate(@"timed by the word", 11, 17);

    // As many pixels as the screen has under the window, which is reported in points. Then one pulled large by hand.
    onMain(^{
        CGFloat scale = sg_window.traitCollection.displayScale;
        check(sg_picture.width >= sg_window_width * scale - 16, [NSString stringWithFormat:@"%.0f pixels for a window %.0f points wide", sg_picture.width, sg_window_width]);
        sg_widest = CGSizeZero;
        id window = [NSClassFromString(@"SGLyricsPiP") valueForKey:@"shared"];
        [window pictureInPictureController:[window valueForKey:@"_pip"] didTransitionToRenderSize:(CMVideoDimensions){467, 263}];
    });
    [NSThread sleepForTimeInterval:0.5];
    onMain(^{ check(sg_widest.width >= 467 * sg_window.traitCollection.displayScale - 16, [NSString stringWithFormat:@"%.0f pixels for one 467 points wide", sg_widest.width]); });

    say(@"pause and resume");
    onMain(^{ [SGPlayer() pause:nil]; });
    rate(@"paused", 0, 0);
    onMain(^{ [SGPlayer() resume:nil]; });
    rate(@"going on", 11, 17);

    say(@"other songs");
    onMain(^{ play(@"nothing"); });
    rate(@"no lyrics", 0, 0);
    onMain(^{ play(@"lines"); });
    rate(@"timed by the line", 0.2, 0.6);
    onMain(^{ play(@"words"); });
    rate(@"timed by the word again", 11, 17);

    say(@"stop, and start again");
    toggle(NO, @"the window goes");
    rate(@"no window", 0, 0);
    toggle(YES, @"the window comes up again");
    rate(@"timed by the word", 11, 17);
    toggle(NO, @"the window goes again");

    // Paused, only a size brings a picture, and each picture brings a size: they have to come to rest.
    say(@"start while paused");
    onMain(^{ play(@"words"); [SGPlayer() pause:nil]; });
    __block NSInteger before = 0, after = 0;
    onMain(^{ before = sg_pictures; });
    toggle(YES, @"the window comes up");
    [NSThread sleepForTimeInterval:3];
    onMain(^{ after = sg_pictures; });
    check(after - before <= 6, [NSString stringWithFormat:@"%ld pictures until its size stands", (long)(after - before)]);
    rate(@"paused", 0, 0);
    toggle(NO, @"the window goes");
    // The size is the last picture's as it fits the window: followed to the pixel, the two chase each other.
    check(sg_sizes < 40, [NSString stringWithFormat:@"%ld sizes reported over three windows", (long)sg_sizes]);
}

static void buttons(void) {
    say(@"the close button");
    for (NSNumber *paused in @[@NO, @YES]) {
        onMain(^{ play(@"words"); if (paused.boolValue) [SGPlayer() pause:nil]; });
        toggle(YES, @"the window comes up");
        [NSThread sleepForTimeInterval:2];
        __block NSInteger told = 0;
        onMain(^{ told = sg_told; sg_asCloseButton = YES; });
        toggle(NO, @"the window goes");
        [NSThread sleepForTimeInterval:2];
        onMain(^{
            sg_asCloseButton = NO;
            check(sg_state.isPaused == paused.boolValue && sg_told == told, paused.boolValue ? @"a paused song stays paused" : @"the song plays on, the player told nothing");
        });
    }
    say(@"the pause button");
    onMain(^{ play(@"words"); });
    toggle(YES, @"the window comes up");
    for (NSNumber *plays in @[@NO, @YES]) {
        CFTimeInterval pressed = CACurrentMediaTime();
        onMain(^{
            id window = [NSClassFromString(@"SGLyricsPiP") valueForKey:@"shared"];
            [window pictureInPictureController:[window valueForKey:@"_pip"] setPlaying:plays.boolValue];
        });
        BOOL done = until(1, ^{ return (BOOL)(sg_state.isPaused != plays.boolValue); });
        check(done, [NSString stringWithFormat:@"%@ within %.0f ms", plays.boolValue ? @"plays" : @"pauses", (CACurrentMediaTime() - pressed) * 1000]);
        [NSThread sleepForTimeInterval:2];
    }
    toggle(NO, @"the window goes");
}

// SpringBoard's lock state, set by the harness: the simulator is not locked, so this is only what the window goes by.
static void lock(BOOL on) {
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID) notify_register_check("com.apple.springboard.lockstate", &token);
    notify_set_state(token, on);
    notify_post("com.apple.springboard.lockstate");
}

static UIApplicationState state(void) {
    __block UIApplicationState state;
    onMain(^{ state = UIApplication.sharedApplication.applicationState; });
    return state;
}

// build.sh opens Settings and this app again when it reads these.
static void leave(void) {
    say(@"  > leave");
    until(10, ^{ return (BOOL)(UIApplication.sharedApplication.applicationState == UIApplicationStateBackground); });
}
static void comeBack(void) {
    say(@"  > come back");
    until(10, ^{ return (BOOL)(UIApplication.sharedApplication.applicationState == UIApplicationStateActive); });
}

static void hold(void) {
    onMain(^{
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGKeyLyricsPiPAuto];
        SGLyricsPiPWatch(sg_window.rootViewController.view);
    });
}

// The landscape player: a window of the mod's over Spotify's, gone when the phone is turned back.
static void landscape(void) {
    say(@"started from the landscape player");
    __block UIWindow *over;
    onMain(^{
        over = [[UIWindow alloc] initWithWindowScene:sg_window.windowScene];
        over.windowLevel = UIWindowLevelNormal + 1;
        over.rootViewController = [UIViewController new];
        [over makeKeyAndVisible];
        SGLyricsPiPWatch(over.rootViewController.view);
    });
    toggle(YES, @"the window comes up");
    onMain(^{
        over.hidden = YES;
        over.rootViewController = nil;
        over = nil;
        [sg_window makeKeyWindow];
    });
    rate(@"turned back", 11, 17);
    onMain(^{
        UIView *host = [[NSClassFromString(@"SGLyricsPiP") valueForKey:@"shared"] valueForKey:@"_host"];
        check(host.window == sg_window, @"the layer is in the app's own window");
    });
    toggle(NO, @"the window goes");
}

static void leaving(void) {
    say(@"left with the window up");
    toggle(YES, @"the window comes up");
    leave();
    rate(@"in the background", 11, 17);
    comeBack();
    check(state() == UIApplicationStateActive && until(3, ^{ return (BOOL)!up(); }), @"back in front, the window goes");

    say(@"never left");
    toggle(YES, @"the window comes up");
    onMain(^{
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationWillResignActiveNotification object:UIApplication.sharedApplication];
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:UIApplication.sharedApplication];
    });
    check(!until(2, ^{ return (BOOL)!up(); }), @"the window stays after Notification Center");
    lock(YES);
    leave();
    // Unlocked to it, the app comes to the front as the phone unlocks.
    id unlocks = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil
                                                             usingBlock:^(NSNotification *note) { lock(NO); }];
    comeBack();
    [NSNotificationCenter.defaultCenter removeObserver:unlocks];
    check(!until(2, ^{ return (BOOL)!up(); }), @"and after a lock with the app in front");
    toggle(NO, @"the window goes");

    say(@"starting by itself");
    hold();
    [NSThread sleepForTimeInterval:1];
    check(perSecond(2) == 0, @"held ready, it draws nothing");
    leave();
    check(until(5, ^{ return up(); }), @"left, the window comes up");
    rate(@"in the background", 11, 17);
    comeBack();
    check(until(3, ^{ return (BOOL)!up(); }), @"back in front, it goes");
    onMain(^{ [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyLyricsPiPAuto]; SGLyricsPiPSettingsChanged(); });

    say(@"a locked phone");
    toggle(YES, @"the window comes up");
    lock(YES);
    rate(@"locked", 0, 0);
    lock(NO);
    rate(@"unlocked", 11, 17);
    toggle(NO, @"the window goes");
}

static void run(void) {
    until(20, ^{ return (BOOL)(UIApplication.sharedApplication.applicationState == UIApplicationStateActive); });
    NSString *part = NSProcessInfo.processInfo.arguments.lastObject;
    if ([part isEqualToString:@"stay"]) return toggle(YES, @"the window comes up and stays");
    if ([part isEqualToString:@"held"]) return hold();
    if ([part isEqualToString:@"buttons"]) buttons();
    else if ([part isEqualToString:@"leaving"]) leaving();
    else if ([part isEqualToString:@"landscape"]) landscape();
    else if ([part isEqualToString:@"covers"]) covers();
    else pictures();
    if (sg_ways.count) say([NSString stringWithFormat:@"ways back into the drawing:\n    %@", [sg_ways.array componentsJoinedByString:@"\n    "]]);
    say(failures ? [NSString stringWithFormat:@"%d failed", failures] : @"all passed");
    exit(failures ? 1 : 0);
}

@interface App : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation App {
    AVAudioPlayer *_silence;
}
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    sg_ways = [NSMutableOrderedSet orderedSet];
    self.window = sg_window = [UIWindow new];
    sg_window.rootViewController = [UIViewController new];
    sg_window.rootViewController.view.backgroundColor = UIColor.darkGrayColor;
    _silence = silence();
    check(AVPictureInPictureController.isPictureInPictureSupported, @"this simulator has Picture in Picture");
    check(_silence != nil, @"silence plays");
    // A run that is killed leaves them on.
    for (NSString *key in @[SGKeyLyricsPiPAuto, SGKeyLyricsPiPBackground]) [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
    watchPictures();
    watchCalls();
    watchReason();
    watchApp();
    for (NSString *name in @[@"sync", @"draw", @"end", @"settle"]) watch(name);
    play(@"words");
    [NSThread detachNewThreadWithBlock:^{ run(); }];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"App"); }
}
