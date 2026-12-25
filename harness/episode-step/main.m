// See README.md.
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGPrefs.h"
#import "EpisodeStep.h"
#import "SGAccount.h"
#import "SGPlace.h"
#import "Shared/Player/PodcastChapters.h"
#import "Shared/Player/SleepTimer.h"
#import "Shared/SponsorBlock/SGSponsorBlockAPI.h"
#import "Shared/SponsorBlock/SGSponsorBlockOverlay.h"
#import "Shared/SponsorBlock/SGSponsorBlockSkipper.h"
#import "Shared/SponsorBlock/SGSponsorBlockToast.h"

static int checks, failed;
static void check(BOOL holds, NSString *what) {
    checks++;
    if (holds) return;
    failed++;
    printf("FAILED: %s\n", what.UTF8String);
}

@interface SGSponsorBlockSkipper ()
- (void)undoSkipForSegment:(SGSponsorBlockSegment *)segment;
@end

#pragma mark - the clock

static double sAhead;   // of the real time, in seconds
@interface NSDate (Ahead)
@end
@implementation NSDate (Ahead)
+ (instancetype)ahead_date { return [[self ahead_date] dateByAddingTimeInterval:sAhead]; }
@end

#pragma mark - the player

@implementation SPTPlayerTrack { @public id _uri; }
- (id)URI { return _uri; }
@end
@implementation SPTPlayerOptions
@end
@implementation SPTSleepTimer { @public NSUInteger _kind; NSDate *_end; }
- (NSUInteger)type { return _kind; }
- (NSDate *)timestamp { return _end; }
@end
@implementation SPTPlayerState {
    @public SPTPlayerTrack *_playing; SPTSleepTimer *_native; BOOL _paused, _loads; double _at; NSDate *_when;
}
- (SPTPlayerTrack *)track { return _playing; }
- (SPTSleepTimer *)sleepTimer { return _native; }
- (id)contextURI { return @"spotify:show:s"; }
- (BOOL)isPaused { return _paused; }
- (BOOL)isPlaying { return YES; }   // Spotify's says so of a pause too
- (BOOL)isLoading { return _loads; }
- (double)playbackSpeed { return 1; }
- (double)duration { return 3600; }
- (NSDate *)timestamp { return _when; }
- (double)positionAsOfTimestamp { return _at; }
- (double)position { return _paused ? _at : _at - _when.timeIntervalSinceNow; }
@end

static NSMutableArray<id<SGPlayerStateObserver>> *sObservers;
static SPTPlayerState *sState;
static SPTSleepTimer *sNative;
static NSMutableArray<NSNumber *> *sSeeks;

static void report(NSString *uri, BOOL paused, double at, BOOL loads) {
    SPTPlayerState *state = [SPTPlayerState new];
    state->_playing = [SPTPlayerTrack new];
    state->_playing->_uri = [NSURL URLWithString:uri];
    state->_native = sNative;
    state->_paused = paused;
    state->_loads = loads;
    state->_at = at;
    state->_when = [NSDate dateWithTimeIntervalSinceNow:0];
    sState = state;
    for (id<SGPlayerStateObserver> observer in sObservers) [observer playerStateDidReport:state];
}
static void runFor(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static void play(NSString *uri, double at) { report(uri, NO, at, NO); runFor(0.55); }
static void pauseAt(NSString *uri, double at) { report(uri, YES, at, NO); }

@interface Player : NSObject
@end
@implementation Player
- (SPTPlayerState *)state { return sState; }
- (void)seekTo:(double)to {
    [sSeeks addObject:@(to)];
    SGEpisodeSeeked();
    report(SGURIString(sState.track.URI), sState.isPaused, to, NO);
}
- (id)pause:(id)options {
    report(SGURIString(sState.track.URI), YES, sState.position, NO);
    return nil;
}
@end
static Player *sPlayer;
id SGPlayer(void) { return sPlayer; }
id SGKaraokePlayer(void) { return sPlayer; }
SPTPlayerState *SGPlayerState(void) { return sState; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {
    if (!sObservers) sObservers = [NSMutableArray array];
    [sObservers addObject:observer];
}
NSString *const SGDJMark = @"spotify:internal:vitrine-dj:";
NSString *SGURIString(id uri) { return [uri isKindOfClass:NSURL.class] ? [uri absoluteString] : uri; }
void SGPlayerSetGain(float gain) {}
NSInteger SGKaraokePositionMs(void) { return -1; }
void SGKaraokeSeek(NSInteger ms) {}

@implementation SGPlace
+ (instancetype)placeInContext:(NSString *)context track:(NSString *)track title:(NSString *)title seconds:(double)seconds { return nil; }
+ (instancetype)placeIn:(SPTPlayerState *)state {
    SGPlace *place = [SGPlace new];
    place->_context = @"spotify:show:s";
    return place;
}
@end

static BOOL sElsewhere;
static NSDictionary *sOffer;
BOOL SGPlaysElsewhere(void) { return sElsewhere; }
NSNotificationName const SGAccountChanged = @"account";
static NSString *sAccount = @"one";
NSString *SGAccount(void) { return sAccount; }
static void signsIn(NSString *account) {
    sAccount = account;
    [NSNotificationCenter.defaultCenter postNotificationName:SGAccountChanged object:nil];
}
void SGOfferTimerPlace(NSDictionary *place) { sOffer = place; }

#pragma mark - settings, chapters, SponsorBlock's screens

static BOOL sStepOff, sSponsorBlock;
BOOL SGFlag(NSString *key, BOOL fallback) {
    if ([key isEqualToString:SGKeyEpisodeStep] && sStepOff) return NO;
    return [key isEqualToString:SGKeySponsorBlockEnabled] ? sSponsorBlock : fallback;
}
BOOL SGEnabled(NSString *key) { return SGFlag(key, YES); }
NSInteger SGInt(NSString *key, NSInteger fallback) { return fallback; }
NSString *SGString(NSString *key) { return nil; }
void SGPrefsChanged(void) {}
void SGPrefsWriteUnmemoized(void (^write)(void)) { write(); }
id SGForcedFlagValue(NSString *key) { return nil; }

NSNotificationName const SGPodcastChaptersDidLoadNotification = @"loaded";
@implementation SGPodcastChapter
@end
static NSArray<SGPodcastChapter *> *chapters(void) {   // 0 to 1000 s, 1000 to 2000 s
    NSMutableArray *all = [NSMutableArray array];
    for (int i = 0; i < 2; i++) {
        SGPodcastChapter *chapter = [SGPodcastChapter new];
        chapter.startMs = i * 1000000;
        chapter.endMs = (i + 1) * 1000000;
        [all addObject:chapter];
    }
    return all;
}
NSArray<SGPodcastChapter *> *SGPodcastChaptersForURI(NSString *uri) { return chapters(); }
BOOL SGPodcastChaptersFailedForURI(NSString *uri) { return NO; }
void SGPodcastChaptersPrefetch(NSString *uri) {}
SGPodcastChapter *SGPodcastChapterAt(SPTPlayerState *state, NSInteger ms) {
    for (SGPodcastChapter *chapter in chapters()) if (chapter.startMs <= ms && ms < chapter.endMs) return chapter;
    return nil;
}
void SGPodcastChapterTrace(NSString *format, ...) {}

NSNotificationName const UIApplicationDidBecomeActiveNotification = @"active";
@implementation UIApplication
+ (UIApplication *)sharedApplication { return nil; }
@end
@implementation UIImpactFeedbackGenerator
- (instancetype)initWithStyle:(UIImpactFeedbackStyle)style { return [super init]; }
- (void)impactOccurred {}
@end
@implementation SGSponsorBlockSegment
- (NSTimeInterval)duration { return self.end - self.start; }
@end
static int sPrompts;
@implementation SGSponsorBlockToast
+ (void)showWithCategory:(NSString *)c duration:(NSTimeInterval)d undoHandler:(void (^)(void))u voteHandler:(void (^)(void))v {}
+ (void)showPromptForSegment:(SGSponsorBlockSegment *)s remaining:(NSTimeInterval)r skipHandler:(void (^)(void))k voteHandler:(void (^)(void))v { sPrompts++; }
+ (BOOL)isPresentingPromptForSegment:(SGSponsorBlockSegment *)segment { return NO; }
+ (BOOL)isPresentingUndoToast { return NO; }
+ (void)updateActiveToastTimeout {}
+ (void)dismissIfPromptForSegment:(SGSponsorBlockSegment *)segment {}
+ (void)dismiss {}
+ (void)dismissImmediate:(BOOL)immediate {}
@end
@implementation SGSponsorBlockOverlay
+ (void)attachToSlider:(UIView *)slider {}
+ (void)sliderLaidOut:(UIView *)slider {}
+ (void)refreshAll {}
@end
@implementation SGSponsorBlockAPI
+ (void)forgetCachedSegments {}
+ (void)savedSegmentsForEpisode:(NSString *)e categories:(NSArray *)c completion:(void (^)(NSArray<SGSponsorBlockSegment *> *))done { done(@[]); }
+ (void)fetchSegmentsForEpisode:(NSString *)e categories:(NSArray *)c actionTypes:(NSArray *)a completion:(void (^)(NSArray<SGSponsorBlockSegment *> *, NSError *))done {
    SGSponsorBlockSegment *ad = [SGSponsorBlockSegment new];
    ad.start = 480;
    ad.end = 500;
    ad.category = @"sponsor";
    ad.actionType = @"skip";
    ad.uuid = @"ad";
    done(@[ad], nil);
}
@end
NSArray<NSString *> *SGSponsorBlockAllCategories(void) { return @[@"sponsor"]; }
SGSponsorBlockBehavior SGSponsorBlockCategoryBehavior(NSString *category) { return SGSponsorBlockBehaviorSkip; }
BOOL SGSponsorBlockSubSwitchEnabled(NSString *key) { return YES; }
static int sSkips;
void SGRecordSponsorBlockSkip(NSTimeInterval duration) { sSkips++; }
void SGUndoRecordSponsorBlockSkip(NSTimeInterval duration) {}
BOOL SGSponsorBlockContributeAvailable(void) { return NO; }
void SGSponsorBlockShowVote(SGSponsorBlockSegment *segment) {}

#pragma mark - the checks

static NSString *const kA = @"spotify:episode:a", *const kB = @"spotify:episode:b", *const kSong = @"spotify:track:t";

// What was sought while `block` ran, "" for nothing.
static NSString *seeksIn(void (^block)(void)) {
    [sSeeks removeAllObjects];
    sOffer = nil;
    block();
    NSMutableArray *all = [NSMutableArray array];
    for (NSNumber *seek in sSeeks) [all addObject:@(seek.integerValue).stringValue];
    return [all componentsJoinedByString:@" "];
}
static NSString *resumed(NSString *uri, double from, double pause, double at) {
    play(uri, from);
    pauseAt(uri, from);
    sAhead += pause;
    return seeksIn(^{ play(uri, at); });
}
static BOOL is(NSString *a, NSString *b) { return [a isEqualToString:b]; }

static void steps(void) {
    check(SGEpisodeStep(299) == 0 && SGEpisodeStep(300) == 5 && SGEpisodeStep(3599) == 5 && SGEpisodeStep(3600) == 10
          && SGEpisodeStep(21599) == 10 && SGEpisodeStep(21600) == 15 && SGEpisodeStep(1e7) == 15 && SGEpisodeStep(-9) == 0, @"the steps by the length");
    check(is(resumed(kA, 600, 60, 600), @""), @"a short pause: no step");
    check(is(resumed(kA, 600, 400, 600), @"595"), @"5 s after some minutes");
    check(is(resumed(kA, 600, 30000, 600), @"585"), @"15 s after a night");
    check(is(resumed(kA, 4, 30000, 4), @"0"), @"not before the start");
    check(is(resumed(kSong, 100, 30000, 100), @""), @"a song is never touched");

    resumed(kA, 600, 30000, 600);
    check(![NSUserDefaults.standardUserDefaults objectForKey:SGKeyEpisodePause], @"the pause is spent once it plays");
    check(is(seeksIn(^{ pauseAt(kA, 590); play(kA, 590); }), @""), @"one step for one pause");
    check(is(resumed(kA, 600, 30000, 900), @""), @"started further on: the listener chose the place");
    check(is(resumed(kA, 600, 30000, 0), @""), @"nor when started from the beginning");
    check(is(resumed(kA, 600, 30000, 580), @""), @"nor where Spotify stepped back further by itself");
    check(is(resumed(kA, 600, 30000, 592), @"585"), @"what Spotify stepped back by itself counts");

    play(kA, 600);
    pauseAt(kA, 600);
    sAhead += 30000;
    [sPlayer seekTo:595];
    check(is(seeksIn(^{ play(kA, 595); }), @""), @"no step after a seek in the pause");

    play(kA, 600);
    pauseAt(kA, 600);
    sAhead += 30000;
    check(is(seeksIn(^{ report(kA, NO, 600, NO); runFor(0.08); pauseAt(kA, 600); runFor(0.6); }), @""), @"no step in a pause that Spotify reports as playing for a moment");
    check(is(seeksIn(^{ play(kA, 600); }), @"585"), @"and the pause is as long as it was");

    check(is(resumed(kA, 600, 30000, 600), @"585"), @"another night");
    pauseAt(kA, 600);
    sAhead += 30000;
    check(is(seeksIn(^{ report(kA, NO, 600, NO); [sPlayer seekTo:605]; runFor(0.6); }), @"605"), @"no step after a seek just as it plays");

    sElsewhere = YES;
    check(is(resumed(kA, 600, 30000, 600), @""), @"another device plays: left alone");
    sElsewhere = NO;
    check(is(seeksIn(^{ play(kA, 600); }), @""), @"and not made up for later");
    sStepOff = YES;
    check(is(resumed(kA, 600, 30000, 600), @""), @"switched off");
    sStepOff = NO;

    play(kA, 600);
    play(kSong, 0);
    pauseAt(kSong, 50);
    sAhead += 30000;
    play(kSong, 50);
    check(is(seeksIn(^{ play(kA, 600); }), @"585"), @"songs in between");
    check(is(seeksIn(^{ pauseAt(kA, 600); sAhead += 400; report(kA, NO, 0, YES); runFor(0.55); play(kA, 600); }), @"595"), @"it waits for the episode to load");
}

static void chapter(void) {
    play(kA, 1005);
    pauseAt(kA, 1005);
    SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
    sAhead += 30000;
    check(is(seeksIn(^{ play(kA, 1005); }), @"990"), @"the step goes into the chapter before");
    runFor(0.4);
    play(kA, 999.8);
    runFor(0.4);
    check(SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter && !sState.isPaused, @"and End of chapter stays with its own");
    SGSetSleepTimer(SGSleepTimerOff, 0);
}

static void sponsorBlock(void) {
    play(kB, 1);
    sSponsorBlock = YES;
    [SGSponsorBlockSkipper.sharedSkipper start];
    play(kA, 505);
    pauseAt(kA, 505);
    sAhead += 30000;
    sPrompts = sSkips = 0;
    check(is(seeksIn(^{ play(kA, 505); }), @"500"), @"not back into a segment that was skipped");
    play(kA, 510);
    pauseAt(kA, 510);
    sAhead += 400;
    check(is(seeksIn(^{ play(kA, 510); }), @"505"), @"the whole step behind it");
    sSponsorBlock = NO;
    play(kA, 485);
    play(kSong, 0);
    sSponsorBlock = YES;
    sAhead += 400;
    check(is(seeksIn(^{ play(kA, 485); }), @"480") && sPrompts && !sSkips, @"stopped in a segment, SponsorBlock asks, and still does after the step");
    // Undo lets the segment play, which only a seek of the listener's takes back.
    [SGSponsorBlockSkipper.sharedSkipper undoSkipForSegment:SGSponsorBlockSkipper.sharedSkipper.currentSegments.firstObject];
    runFor(6);
    double at = sState.position;
    sSkips = sPrompts = 0;
    pauseAt(kA, at);
    sAhead += 400;
    check(is(seeksIn(^{ play(kA, at); }), @"480"), @"a segment left to play is stepped back into");
    runFor(1.5);
    check(!sSkips && !sPrompts, @"and is still left to play, as the step is not the listener's seek");
    // A segment the listener sought into plays to its end, so it was heard and is no segment to stay behind.
    play(kA, 470);
    [sPlayer seekTo:490];
    runFor(0.55);
    play(kA, 504);
    pauseAt(kA, 504);
    sAhead += 400;
    check(is(seeksIn(^{ play(kA, 504); }), @"499"), @"the step goes into a segment the listener sought into");
    sSponsorBlock = NO;
    play(kB, 1);
}

static void timers(void) {
    // The mod's own, while A plays.
    play(kA, 600);
    SGSetSleepTimer(SGSleepTimerAtTime, 0.3);
    play(kA, 1500);
    runFor(0.6);
    check(sState.isPaused, @"the timer paused");
    sAhead += 30000;
    check(is(seeksIn(^{ play(kA, 1500); }), @"1485"), @"the step after a timer");
    check(is(sOffer[@"episode"], kA) && [sOffer[@"seconds"] intValue] == 600 && is(sOffer[@"context"], @"spotify:show:s"), @"and the way back to where it was set");
    check(is(seeksIn(^{ [sPlayer seekTo:600]; }), @"600"), @"which adds no step");
    resumed(kA, 700, 30000, 700);
    check(!sOffer, @"offered once");

    play(kA, 600);
    SGSetSleepTimer(SGSleepTimerAtTime, 0.3);
    pauseAt(kA, 900);
    sAhead += 60;
    runFor(0.6);
    sAhead += 30000;
    seeksIn(^{ play(kA, 900); });
    check(!sOffer, @"no offer when the listener paused before the timer was up");

    play(kA, 600);
    SGSetSleepTimer(SGSleepTimerAtTime, 0.3);
    runFor(0.6);
    sAhead += 30000;
    seeksIn(^{ play(kA, 600); });
    check(!sOffer, @"none for a place that is as good as here");

    play(kA, 600);
    SGSetSleepTimer(SGSleepTimerAtTime, 0.2);
    pauseAt(kA, 1500);
    sAhead += 60;
    report(kA, NO, 1500, NO);
    runFor(0.45);
    check(sState.isPaused, @"a timer up just after a resume");
    sAhead += 30000;
    seeksIn(^{ play(kA, 1600); });
    check(sOffer != nil, @"has its way back too");

    play(kSong, 1);
    SGSetSleepTimer(SGSleepTimerAtTime, 0.3);
    runFor(0.6);
    seeksIn(^{ sAhead += 30000; play(kSong, 1); play(kA, 900); });
    check(!sOffer, @"none for a song");

    play(kA, 600);
    SGSetSleepTimer(SGSleepTimerAtTime, 1.3);
    play(kA, 1500);
    play(kSong, 1);
    runFor(0.9);
    sAhead += 30000;
    seeksIn(^{ play(kA, 1500); });
    check(!sOffer, @"none when it ended a song picked since");

    // Spotify's, at the end of the episode: the next one begins before the pause.
    play(kA, 600);
    sNative = [SPTSleepTimer new];
    sNative->_kind = 2;
    report(kA, NO, 600, NO);
    runFor(0.3);
    report(kA, NO, 3599, NO);
    runFor(0.3);
    seeksIn(^{ report(kB, NO, 0, NO); SGEpisodeTimerEnded(); runFor(0.3); });
    check(!sOffer, @"nothing is offered at night");
    sNative = nil;
    pauseAt(kB, 0.4);
    seeksIn(^{ play(kB, 0.4); });
    check(!sOffer, @"nor while the listener is still awake");
    sAhead += 60;
    pauseAt(kB, 0.4);
    runFor(0.3);
    sAhead += 30000;
    seeksIn(^{ play(kB, 0.4); });
    check(is(sOffer[@"episode"], kA) && [sOffer[@"seconds"] intValue] == 600, @"the way back from the next episode");
    runFor(1.2);
}

static void accounts(void) {
    play(kA, 600);
    pauseAt(kA, 600);
    signsIn(nil);
    signsIn(@"one");
    sAhead += 30000;
    check(is(seeksIn(^{ play(kA, 600); }), @"585"), @"the same account signed in again keeps its pause");
    SGSetSleepTimer(SGSleepTimerAtTime, 0.3);
    play(kA, 1500);
    runFor(0.6);
    signsIn(nil);
    signsIn(@"two");
    sAhead += 30000;
    check(is(seeksIn(^{ play(kA, 1500); }), @"") && !sOffer, @"another account gets neither the step nor the offer");
    signsIn(@"one");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        method_exchangeImplementations(class_getClassMethod(NSDate.class, @selector(date)), class_getClassMethod(NSDate.class, @selector(ahead_date)));
        sPlayer = [Player new];
        sSeeks = [NSMutableArray array];
        BOOL restarted = argc > 1;
        if (restarted) {
            sAhead = 30000;
            check(is(seeksIn(^{ pauseAt(kA, 2000); play(kA, 2000); }), @"1985"), @"the step after a restart");
            check([sOffer[@"seconds"] intValue] == 1200, @"and the offer");
            check(!NSUserDefaults.standardUserDefaults.dictionaryRepresentation[SGKeyEpisodePause], @"nothing is left of the pause");
        } else {
            steps();
            chapter();
            sponsorBlock();
            timers();
            accounts();
            play(kA, 1200);
            SGSetSleepTimer(SGSleepTimerAtTime, 0.3);
            play(kA, 2000);
            runFor(0.6);
            // The second run starts from the real time.
            NSMutableDictionary *left = [[NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyEpisodePause] mutableCopy];
            check(left[@"timer"] != nil, @"the pause is stored with the timer's place");
            left[@"at"] = @([left[@"at"] doubleValue] - sAhead);
            [NSUserDefaults.standardUserDefaults setObject:left forKey:SGKeyEpisodePause];
        }
        printf("%d checks, %d failed\n", checks, failed);
        return failed || checks != (restarted ? 3 : 47);
    }
}
