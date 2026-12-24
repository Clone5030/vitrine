// Spotify's own sleep timer, the one set from the player's ⋯ menu (its sheet of times and End of track),
// faded out the way the mod's own is (SleepTimer.h): the same Fade out choice, curve and gain. Spotify's
// player core keeps that timer and pauses at its end; this only reads it off the player's state
// (SPTPlayerState's sleepTimer, Headers/SPTPlayer.h) and never pauses or changes anything of Spotify's.
//
// A check runs while Spotify has a timer set, or while one is followed or has just gone off, four times a
// second once the fade is near; a player state observer, told of every state Spotify reports, starts and stops it. Over the last
// seconds before the time, or before the end of the track, the gain comes down. Once the timer is up (its
// time came, the track it ended changed, Spotify paused or dropped the timer within a couple of seconds of
// its end) the gain stays down until Spotify's pause has landed and comes back a second later, or 5 s on
// without a pause. A timer canceled or moved later brings the gain back at once. The core may keep a timer that went off in its state for a while,
// so one that went off is not followed again.
//
// It stands aside while the mod's own timer runs, which has the gain then, and while Spotify's own fade is
// forced on (ios-feature-sleeptimer.enable_fade_out, the Labs page's Fade out): with it, Spotify's
// DuckHandlerImpl ducks the core's volume itself (a DuckRequest of a volume and a fade_duration_ms). Off in
// the flag table 9.1.78 ships; a fade that sounds twice as deep means the server turned it on.
//
// Threading: main thread only.
#import "Core/SGFlagForce.h"
#import "Core/SGLog.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/EpisodeStep.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SleepTimer.h"
#import "Shared/Player/SpeedPitch.h"

static NSString *const kSpotifyFadeFlag = @"ios-feature-sleeptimer.enable_fade_out";
// SPTSleepTimer's types.
static const NSUInteger kAtTime = 1, kEndOfTrack = 2;
static const NSTimeInterval kCheckEvery = 0.25;
// A timer that goes away, or a track that changes, this close to the end means the timer went off.
static const NSTimeInterval kUpWithin = 2;
static const NSTimeInterval kRestoreAfter = 1;
static const NSTimeInterval kPauseWait = 5;

static dispatch_source_t sg_check;
// A timer of Spotify's: its type, 0 for none, and for a time its end in ms since 1970.
typedef struct {
    NSUInteger type;
    long long atMs;
} SGSpotifyTimer;
static SGSpotifyTimer sg_following, sg_wentOff;

static BOOL sameTimer(SGSpotifyTimer a, SGSpotifyTimer b) {
    return a.type == b.type && a.atMs == b.atMs;
}
// For End of track, the track whose end it is.
static NSString *sg_track;
// Seconds to its end at the last check, -1 for not known.
static NSTimeInterval sg_left = -1;
// The gain is below 1 for Spotify's timer.
static BOOL sg_lowered;
// Set once it went off: the gain stays down until Spotify pauses, or until then.
static NSDate *sg_holdUntil;
static BOOL sg_stoodAside;

static void restoreGain(BOOL now) {
    sg_lowered = NO;
    if (SGSleepTimerCurrentMode() != SGSleepTimerOff) return;
    if (now) {
        SGPlayerSetGain(1);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRestoreAfter * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!sg_lowered && !sg_holdUntil && SGSleepTimerCurrentMode() == SGSleepTimerOff) SGPlayerSetGain(1);
    });
}

static void wentOff(NSString *why) {
    SGLog(@"sleep timer: Spotify's up (%@, %.1f s left), gain held until its pause", why, sg_left);
    SGEpisodeTimerEnded();
    sg_wentOff = sg_following;
    sg_following = (SGSpotifyTimer){0};
    sg_left = -1;
    sg_holdUntil = [NSDate dateWithTimeIntervalSinceNow:kPauseWait];
}

// Fades for `timer` (ending at `at` for a time), or finds it went off.
static void follow(SPTPlayerState *state, SGSpotifyTimer timer, NSDate *at) {
    NSUInteger type = timer.type;
    NSString *track = SGURIString(state.track.URI);
    if (!sameTimer(timer, sg_following)) {
        sg_following = timer;
        sg_track = track;
        sg_stoodAside = NO;
        SGEpisodeTimerSet(state);
        SGLog(@"sleep timer: Spotify's set (type %lu, %@), fade %.0f s", (unsigned long)type,
              type == kAtTime ? [NSString stringWithFormat:@"ends in %.0f s", at.timeIntervalSinceNow] : @"end of track",
              SGSleepTimerFade());
    }
    if (type == kEndOfTrack && !track) return;   // lost for a moment, which is no other track
    if (type == kEndOfTrack && !(track == sg_track || [track isEqualToString:sg_track])) {
        if (sg_left >= 0 && sg_left < kUpWithin) {
            wentOff(@"the track ended");
            return;
        }
        sg_track = track;   // skipped to another track, whose end it is now
    }
    NSTimeInterval left = type == kAtTime ? MAX(0, at.timeIntervalSinceNow) : SGSleepTimerTrackLeft(state);
    sg_left = left;
    if (type == kAtTime && left <= 0) {
        wentOff(@"its time came");
        return;
    }
    if (state.isPaused && sg_lowered && left >= 0 && left < kUpWithin) {
        wentOff(@"Spotify paused");
        return;
    }
    if ([SGForcedFlagValue(kSpotifyFadeFlag) boolValue]) {
        if (!sg_stoodAside) SGLog(@"sleep timer: Spotify's own Fade out is forced on, its fade is left to it");
        sg_stoodAside = YES;
        if (sg_lowered) restoreGain(YES);
        return;
    }
    NSTimeInterval fade = SGSleepTimerFade();
    double duration = [state respondsToSelector:@selector(duration)] ? state.duration : 0;
    if (type == kEndOfTrack && duration > 0) fade = MIN(fade, duration);
    float gain = left >= 0 ? SGSleepTimerGain(left, fade) : 1;
    if (gain < 1 && !sg_lowered) SGLog(@"sleep timer: Spotify's, fading over %.0f s, %.1f s left", fade, left);
    if (gain < 1 || sg_lowered) SGPlayerSetGain(gain);
    sg_lowered = gain < 1;
    if (!sg_lowered && left >= 0) SGSleepTimerCheckIn(sg_check, SGSleepTimerWait(left, fade, type == kEndOfTrack));
}

static void check(void);

// Spotify's timer in `state`, its end as a date to `at` unless NULL. With none, the one that went off is
// forgotten: a timer set after it is a new one.
static SGSpotifyTimer timerIn(SPTPlayerState *state, NSDate **at) {
    SPTSleepTimer *timer = [state respondsToSelector:@selector(sleepTimer)] ? state.sleepTimer : nil;
    NSUInteger type = [timer respondsToSelector:@selector(type)] ? timer.type : 0;
    NSDate *end = type == kAtTime && [timer respondsToSelector:@selector(timestamp)] ? timer.timestamp : nil;
    if (type != kEndOfTrack && !(type == kAtTime && [end isKindOfClass:NSDate.class])) type = 0;
    if (!type) sg_wentOff = (SGSpotifyTimer){0};
    if (at) *at = end;
    return (SGSpotifyTimer){type, type == kAtTime ? llround(end.timeIntervalSince1970 * 1000) : 0};
}

// Runs the check while Spotify has a timer not yet gone off, or one of its needs it.
static void watch(SPTPlayerState *state) {
    SGSpotifyTimer timer = timerIn(state, NULL);
    BOOL needed = (timer.type && !sameTimer(timer, sg_wentOff)) || sg_following.type || sg_holdUntil || sg_lowered;
    if (needed == (sg_check != nil)) return;
    if (!needed) {
        dispatch_source_cancel(sg_check);
        sg_check = nil;
        return;
    }
    sg_check = SGSleepTimerMake(^{ check(); });
    SGSleepTimerCheckIn(sg_check, kCheckEvery);
}

static void check(void) {
    SGSleepTimerCheckIn(sg_check, kCheckEvery);   // unless the fade is found to be far off
    SPTPlayerState *state = [(id<SPTPlayer>)SGKaraokePlayer() state];
    if (!state) return;   // the player not reached yet: keep checking until it is
    NSDate *at;
    SGSpotifyTimer timer = timerIn(state, &at);

    if (sg_holdUntil) {
        if (state.isPaused || sg_holdUntil.timeIntervalSinceNow <= 0) {
            SGLog(@"sleep timer: Spotify's %@, gain back in %.0f s", state.isPaused ? @"paused" : @"did not pause", kRestoreAfter);
            sg_holdUntil = nil;
            restoreGain(NO);
        }
    } else if (SGSleepTimerCurrentMode() != SGSleepTimerOff) {
        sg_lowered = NO;   // the mod's own timer has the gain
        sg_following = (SGSpotifyTimer){0};
    } else if (timer.type && !sameTimer(timer, sg_wentOff)) {
        follow(state, timer, at);
    } else if (sg_following.type) {
        if (!timer.type && sg_left >= 0 && sg_left < kUpWithin) wentOff(@"timer cleared at its end");
        else {
            SGLog(@"sleep timer: Spotify's canceled%@", sg_lowered ? @", gain back" : @"");
            sg_following = (SGSpotifyTimer){0};
            sg_left = -1;
            if (sg_lowered) restoreGain(YES);
        }
    }
    watch(state);
}

@interface SGSpotifySleepTimerWatch : NSObject <SGPlayerStateObserver>
@end

@implementation SGSpotifySleepTimerWatch
- (void)playerStateDidChange:(SPTPlayerState *)state {
}
// A timer set or canceled changes none of what playerStateDidChange: is told about.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    watch(state);
    // A seek, a skip or a timer moved: a check put off for later comes now.
    if (sg_check) SGSleepTimerCheckIn(sg_check, 0);
}
@end

__attribute__((constructor)) static void sg_watchSpotifySleepTimer(void) {
    static SGSpotifySleepTimerWatch *watcher;   // the observers are held weakly
    watcher = [SGSpotifySleepTimerWatch new];
    SGAddPlayerStateObserver(watcher);
}
