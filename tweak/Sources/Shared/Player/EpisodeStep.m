#import "Core/SGLog.h"
#import "Core/SGPrefs.h"
#import "Shared/SponsorBlock/SGSponsorBlock.h"
#import "EpisodeStep.h"
#import "SGAccount.h"
#import "SGPlace.h"
#import "SleepTimer.h"

// An episode that starts further on than this from where it stopped was put there by the listener.
static const double kMoved = 10;
// The timer's end and the pause it brings are told apart by no more than this.
static const double kTimerPause = 10;
// A timer set this close to where the episode starts again is no way back worth offering.
static const double kNear = 60;
// Another episode than the one the timer ended offers the way back the next morning, not days later.
static const double kNight = 12 * 3600;
// Spotify reports a paused video episode as playing for 40 to 80 ms when it loads at launch and at a seek (9.1.90).
static const double kPlays = 0.5;

static NSDictionary *sPause;       // as stored under SGKeyEpisodePause
static NSDictionary *sTimerPlace;  // where the last timer was set, nil for no episode
static double sTimerEnded;
static NSString *sPlaying;         // the episode playing at the last report, nil for a song or a pause
static BOOL sPlays;                // and it has for kPlays
static SPTPlayerState *sLast;
static BOOL sStepping;

double SGEpisodeStep(double pause) {
    return pause < 5 * 60 ? 0 : pause < 3600 ? 5 : pause < 6 * 3600 ? 10 : 15;
}

static double now(void) { return NSDate.date.timeIntervalSince1970; }

static void keep(NSDictionary *pause) {
    if (pause && !pause[@"account"] && SGAccount()) {
        NSMutableDictionary *owned = [pause mutableCopy];
        owned[@"account"] = SGAccount();
        pause = owned;
    }
    sPause = pause;
    SGPrefsWriteUnmemoized(^{ [NSUserDefaults.standardUserDefaults setObject:pause forKey:SGKeyEpisodePause]; });
}

static NSString *episodeIn(SPTPlayerState *state) {
    NSString *uri = SGURIString(state.track.URI);
    return [uri hasPrefix:@"spotify:episode:"] ? uri : nil;
}

// Not -position: that runs Speed and pitch's clock, which a state already replaced would set back (SpeedPitch.x). So the
// place where a song cut an episode off can be wrong after a change of speed, and past kMoved there is no step then.
static double secondsIn(SPTPlayerState *state) {
    double since = state.isPaused || !state.isPlaying ? 0 : -state.timestamp.timeIntervalSinceNow * state.playbackSpeed;
    double seconds = MAX(0, state.positionAsOfTimestamp + since);
    return state.duration > 0 ? MIN(seconds, state.duration) : seconds;
}

#pragma mark - the sleep timer

void SGEpisodeTimerSet(SPTPlayerState *state) {
    NSString *episode = episodeIn(state);
    // An episode Spotify plays from no page starts again by itself.
    sTimerPlace = episode ? @{@"episode": episode, @"seconds": @(state.isPaused ? state.positionAsOfTimestamp : state.position), @"context": [SGPlace placeIn:state].context ?: episode} : nil;
}

static BOOL justStopped(void) { return sPause && now() - [sPause[@"at"] doubleValue] < kTimerPause; }

static void endedBy(NSDictionary *place) {
    NSMutableDictionary *pause = [sPause mutableCopy];
    pause[@"timer"] = place;
    keep(pause);
    sTimerPlace = nil;
    sTimerEnded = 0;
}

void SGEpisodeTimerEnded(void) {
    if (!episodeIn(sLast)) sTimerPlace = nil;   // it ended a song
    if (!sTimerPlace) return;
    if (justStopped()) endedBy(sTimerPlace);
    else sTimerEnded = now();
}

void SGEpisodeTimerKept(NSDictionary *place) {
    if (sPause[@"timer"]) return;   // a later one's
    if (!sPause) keep(@{@"episode": place[@"episode"], @"at": @(now())});
    endedBy(place);
}

#pragma mark - pause and play

void SGEpisodeSeeked(void) {
    if (sStepping || sPlays || ![sPause[@"episode"] isEqualToString:episodeIn(sLast)]) return;
    NSMutableDictionary *pause = [sPause mutableCopy];
    pause[@"seconds"] = nil;
    keep(pause);
}

static void stopped(NSString *episode, SPTPlayerState *at) {
    // Still there when it was not offered: at the end of an episode Spotify's timer can let the next one begin before it pauses.
    NSDictionary *timer = sPause[@"timer"];
    keep(@{@"episode": episode, @"seconds": @(secondsIn(at)), @"at": @(now())});
    if (sTimerPlace && now() - sTimerEnded < kTimerPause) timer = sTimerPlace;
    if (timer) endedBy(timer);
}

// Where to start instead of `seconds`, -1 to leave it. Spotify can step back by itself (its core has a rule for
// audiobooks that the server turns on), which counts.
static double startIn(NSDictionary *pause, double seconds) {
    double step = pause[@"seconds"] ? SGEpisodeStep(now() - [pause[@"at"] doubleValue]) : 0, stoppedAt = [pause[@"seconds"] doubleValue];
    double to = MAX(0, stoppedAt - step);
    return step > 0 && seconds > to + 1 && seconds < stoppedAt + kMoved ? to : -1;
}

static void started(NSString *episode, SPTPlayerState *state) {
    NSDictionary *pause = sPause, *timer = pause[@"timer"];
    BOOL same = [pause[@"episode"] isEqualToString:episode];
    if (!pause || (!same && (!timer || justStopped()))) return;
    if (same) keep(nil);
    else {
        NSMutableDictionary *left = [pause mutableCopy];
        left[@"timer"] = nil;
        keep(left);
    }
    if (SGPlaysElsewhere()) return;
    double seconds = secondsIn(state), to = same && SGEnabled(SGKeyEpisodeStep) ? startIn(pause, seconds) : -1;
    if (to >= 0) to = SGSponsorBlockStepBack(seconds, to);
    if (to >= 0 && to < seconds) {
        SGLog(@"episode: %.0f s back after a pause of %.0f min", seconds - to, (now() - [pause[@"at"] doubleValue]) / 60);
        SGSleepTimerNoteStepBack(to);
        sStepping = YES;
        [(id<SPTPlayer>)SGPlayer() seekTo:to];
        sStepping = NO;
    }
    if (!timer) return;
    if ([timer[@"episode"] isEqualToString:episode] ? fabs(seconds - [timer[@"seconds"] doubleValue]) > kNear
                                                    : now() - [pause[@"at"] doubleValue] < kNight) SGOfferTimerPlace(timer);
}

@interface SGEpisodeWatch : NSObject <SGPlayerStateObserver>
@end

@implementation SGEpisodeWatch
// What one account paused and where it set a timer is not the next one's.
- (void)accountChanged {
    static NSString *whose;
    NSString *account = SGAccount();
    if (whose) sTimerPlace = nil;
    whose = account ?: whose;
    if (account && sPause[@"account"] && ![sPause[@"account"] isEqualToString:account]) keep(nil);
}
- (void)playerStateDidChange:(SPTPlayerState *)state {
}
- (void)playerStateDidReport:(SPTPlayerState *)state {
    NSString *episode = episodeIn(state), *playing = state.isPlaying && !state.isPaused ? episode : nil, *before = sPlaying;
    SPTPlayerState *last = sLast;
    // Not known where it starts yet.
    if (state.isLoading && ![playing isEqualToString:before]) playing = nil;
    sLast = state;
    sPlaying = playing;
    if (before == playing || [before isEqualToString:playing]) return;
    if (sPlays || (before && sTimerPlace && now() - sTimerEnded < kTimerPause)) stopped(before, [before isEqualToString:episode] ? state : last);
    sPlays = NO;
    static NSUInteger plays;
    NSUInteger play = ++plays;
    if (playing) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kPlays * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (play != plays) return;
        sPlays = YES;
        started(playing, sLast);
    });
}
@end

__attribute__((constructor)) static void sg_watchEpisodes(void) {
    static SGEpisodeWatch *watch;   // the observers are held weakly
    watch = [SGEpisodeWatch new];
    sPause = [NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyEpisodePause];
    SGAddPlayerStateObserver(watch);
    [NSNotificationCenter.defaultCenter addObserver:watch selector:@selector(accountChanged) name:SGAccountChanged object:nil];
}
