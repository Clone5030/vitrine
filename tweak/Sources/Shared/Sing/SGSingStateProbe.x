// A probe for the song-end question (build 86): what -[SPTEsperantoPlayer globalPlayerSubscription:gotStateUpdate:]
// receives and when, with no change to what it does. It only reads, then calls the original, and reports through
// SGSingTelemetryEvent (so the lines ride the telemetry post). Delete this file to take it out.
//
// Lines: "probe:" then
//   track  - an update whose track differs from the last one: the thread and queue, the arg's class, the track, the
//            last update's position of its duration, the updates since the last track change, whether the player's
//            state is the arg once the original has returned, and again 50 ms and 400 ms later.
//   near   - an update within 12 s of the end of the track (at most 24 per track): position, speed, paused.
//   other  - a pause, a play or a loading change, or a position that jumped (a seek).
#import <MediaPlayer/MediaPlayer.h>
#import <os/lock.h>
#import <mach/mach_time.h>
#import "Core/SGCore.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Sing/SGSingTelemetry.h"

static os_unfair_lock sg_probeLock = OS_UNFAIR_LOCK_INIT;
static NSString *sg_probeTrack;
static double sg_probePos = -1, sg_probeDur;
static BOOL sg_probePaused, sg_probeLoading, sg_probeSeen;
static int sg_probeSince, sg_probeNear;
static uint64_t sg_probeLastTrackAt;

static double probeSeconds(void) {
    static mach_timebase_info_data_t base;
    if (!base.denom) mach_timebase_info(&base);
    return (double)mach_absolute_time() * base.numer / base.denom / 1e9;
}

static NSString *where(void) {
    const char *label = dispatch_queue_get_label(DISPATCH_CURRENT_QUEUE_LABEL);
    return [NSString stringWithFormat:@"%@ queue %s", NSThread.isMainThread ? @"main" : @"bg", label && *label ? label : "-"];
}

static void probeLog(NSString *text) {
    SGSingTelemetryEvent([NSString stringWithFormat:@"probe: t %.3f %@", probeSeconds(), text]);
}

static void probe(id player, id update) {
    NSString *cls = NSStringFromClass([update class]);
    Class stateClass = NSClassFromString(@"SPTPlayerState");
    if (!stateClass || ![update isKindOfClass:stateClass]) {
        os_unfair_lock_lock(&sg_probeLock);
        BOOL first = !sg_probeSeen;
        sg_probeSeen = YES;
        os_unfair_lock_unlock(&sg_probeLock);
        if (first) probeLog([NSString stringWithFormat:@"arg is %@, not an SPTPlayerState, on %@", cls, where()]);
        return;
    }
    SPTPlayerState *state = update;
    NSString *track = [NSString stringWithFormat:@"%@", state.track.trackTitle ?: @"?"];
    double pos = state.position, dur = state.duration;
    BOOL paused = state.isPaused, loading = state.isLoading;
    NSString *next = @"-";
    id first = state.future.firstObject;
    if ([first isKindOfClass:SPTPlayerTrack.class]) next = ((SPTPlayerTrack *)first).trackTitle ?: @"?";

    os_unfair_lock_lock(&sg_probeLock);
    BOOL changed = ![track isEqualToString:sg_probeTrack];
    NSString *lastTrack = sg_probeTrack;
    double lastPos = sg_probePos, lastDur = sg_probeDur;
    int since = sg_probeSince;
    BOOL flags = sg_probeSeen && (paused != sg_probePaused || loading != sg_probeLoading);
    BOOL jumped = !changed && lastPos >= 0 && fabs(pos - lastPos) > 3.0 && !paused;
    BOOL isNear = !changed && dur > 0 && dur - pos <= 12 && sg_probeNear < 24;
    if (changed) { sg_probeSince = 0; sg_probeNear = 0; sg_probeLastTrackAt = mach_absolute_time(); }
    else sg_probeSince++;
    if (isNear) sg_probeNear++;
    sg_probeTrack = track; sg_probePos = pos; sg_probeDur = dur;
    sg_probePaused = paused; sg_probeLoading = loading; sg_probeSeen = YES;
    os_unfair_lock_unlock(&sg_probeLock);

    NSString *stateLine = [NSString stringWithFormat:@"%.1f of %.1f s, speed %.2f, %@%@, next %@", pos, dur, state.playbackSpeed,
                           paused ? @"paused" : @"playing", loading ? @", loading" : @"", next];
    if (changed) {
        // The original runs after this reading; its store of the state is read right after it, in the hook.
        probeLog([NSString stringWithFormat:@"track: %@ -> %@ on %@, arg %@ at %@, last update %.1f of %.1f s, %d updates since the last change", lastTrack ?: @"(none)", track, where(), cls, stateLine, lastPos, lastDur, since]);
    } else if (flags) {
        probeLog([NSString stringWithFormat:@"other: %@ flags change, %@, on %@", track, stateLine, where()]);
    } else if (jumped) {
        probeLog([NSString stringWithFormat:@"other: %@ position jump from %.1f, %@", track, lastPos, stateLine]);
    } else if (isNear) {
        probeLog([NSString stringWithFormat:@"near: %@ %@", track, stateLine]);
    }
}

%hook SPTEsperantoPlayer
- (void)globalPlayerSubscription:(id)subscription gotStateUpdate:(id)update {
    probe(self, update);
    NSString *before = nil;
    {
        os_unfair_lock_lock(&sg_probeLock);
        before = sg_probeSince == 0 ? sg_probeTrack : nil;   // set only on a track change
        os_unfair_lock_unlock(&sg_probeLock);
    }
    double called = probeSeconds();
    %orig;
    if (!before) return;
    id<SPTPlayer> player = (id<SPTPlayer>)self;
    double took = probeSeconds() - called;
    BOOL same = player.state == update;
    probeLog([NSString stringWithFormat:@"stored: %@ original returned, player.state is the arg: %@ (%@, call about %.0f ms)", before, same ? @"yes" : @"no", where(), took * 1000]);
    __weak id weakPlayer = self;
    for (NSNumber *ms in @[@50, @400]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ms.intValue * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            id<SPTPlayer> p = (id<SPTPlayer>)weakPlayer;
            if (!p) return;
            probeLog([NSString stringWithFormat:@"stored+%@ ms: %@ player.state is the arg: %@", ms, before, p.state == update ? @"yes" : @"no"]);
        });
    }
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"SPTEsperantoPlayer", @"SPTPlayerState"]);
}
