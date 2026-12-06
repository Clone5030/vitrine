// Build 93: the hold is taken only for a natural end.
//
// A change of track is held back only when it looks like Spotify's own advance: the new track is the one the old
// track's last update advertised as next, and the old track was heard in the last seconds of its end (Spotify
// reports its own advance about 6.4 s early, with the old end still held in Sing's engine). Anything else - a pick
// in the list, a skip, a seek, a pause from this or another device - is passed on at once, and the track watcher's
// flush (Sing.x) drops the held sound, the same as a local skip. A command from another device calls none of the
// player's ObjC methods (build 92's telemetry: an other-device skip produced no skip or seek call, the change came
// as state updates alone), so this gate is where it is let through. The change line logs the gate's inputs and the
// new state's queue revision, play origin and signals, to look for a field that tells a remote skip in the last
// seconds of a track from a natural end.
//
// The hold itself is build 91's: the latest update of every player is kept (each of the ~110 SPTEsperantoPlayer
// objects has its own subscription and observers) and replayed through the original, in the order first held, when
// the held end has played. Passed on at once, with whatever was held replayed first and in order: another track, a
// pause or a play, a skip, a seek or any command of Sing's (SGSingStateReleaseHold, from flush in Sing.x), a flush
// of the held sound, the kHoldMost cap. Updates for the held track in between replace the held one (the latest has
// everything: position, speed, the queue and options as of then). Nothing is held when no song-end is held (Sing
// off, a flush, a command on its way), and not for a first track.
//
// Log lines ("probe:", through SGSingTelemetryEvent): one change line per track change (the gate's inputs and its
// decision), hold start and hold release (the reason).
#import <os/lock.h>
#import "Core/SGCore.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Sing/SGSingTelemetry.h"

extern double SGSingLeadOf(SPTPlayerState *state);
extern double SGSingSourcePosition(SPTPlayerState *state);
extern BOOL SGSingCommandPending(void);

@protocol SGStateSink <NSObject>
- (void)globalPlayerSubscription:(id)subscription gotStateUpdate:(id)update;
@end

// What started playback; SPTPlayOrigin is header-only, so it is read through this.
@protocol SGPlayOrigin <NSObject>
- (NSString *)featureIdentifier;
@end

static const double kHoldLeast = 1, kHoldMost = 15, kNearEnd = 12;

static os_unfair_lock sg_holdLock = OS_UNFAIR_LOCK_INIT;
static BOOL sg_holding;
static int sg_holdId, sg_holdCount;
static id sg_holdLatest;
static NSString *sg_holdTrack, *sg_holdTitle, *sg_shownTrack, *sg_shownTitle;
static NSString *sg_shownNext;                // the shown track's advertised next (a URI string), from its last update
static double sg_shownPos = -1, sg_shownDur;  // the shown track's last heard position and its length
static BOOL sg_holdPaused;
static CFAbsoluteTime sg_holdSince;
static __thread BOOL sg_bypass;

static NSMutableDictionary *sg_holdMap;   // address -> @{p: player, s: subscription, u: latest update}
static NSMutableArray *sg_holdOrder;      // addresses in the order first held

static NSString *addr(id obj) { return [NSString stringWithFormat:@"%p", (__bridge void *)obj]; }

static void probeLog(NSString *text) {
    SGSingTelemetryEvent([NSString stringWithFormat:@"probe: %@", text]);
}

// Seconds of the last track's end still held in what plays, for a state of the track after it.
static double heldEnd(SPTPlayerState *state) {
    double raw = SGSingSourcePosition(state);
    return raw < 0 ? 0 : SGSingLeadOf(state) - raw;
}

// The track the state says plays next, as a URI string, nil when there is none.
static NSString *nextOf(SPTPlayerState *state) {
    Class trackClass = NSClassFromString(@"SPTPlayerTrack");
    id first = state.future.firstObject;
    if (!trackClass || ![first isKindOfClass:trackClass]) return nil;
    return SGURIString([first URI]);
}

// Under sg_holdLock.
static void holdRecord(id player, id sub, id update) {
    if (!sg_holdMap) { sg_holdMap = [NSMutableDictionary dictionary]; sg_holdOrder = [NSMutableArray array]; }
    NSString *key = addr(player);
    NSMutableDictionary *e = sg_holdMap[key];
    if (!e) { e = [NSMutableDictionary dictionary]; sg_holdMap[key] = e; [sg_holdOrder addObject:key]; }
    e[@"p"] = player; e[@"s"] = sub ?: (id)NSNull.null; e[@"u"] = update;
}

// Under sg_holdLock: let go of the hold, replaying the held state through the original, in the order it was held.
// Returns the line to log (after the lock), nil with no hold.
static NSString *releaseLocked(NSString *why) {
    if (!sg_holding) return nil;
    sg_holding = NO;
    NSArray *order = [sg_holdOrder copy];
    NSDictionary *map = [sg_holdMap copy];
    NSString *title = sg_holdTitle;
    int count = sg_holdCount;
    double heldFor = CFAbsoluteTimeGetCurrent() - sg_holdSince;
    sg_shownTrack = sg_holdTrack;
    sg_shownTitle = sg_holdTitle;
    sg_shownNext = nil;
    sg_shownPos = -1;
    sg_holdTrack = sg_holdTitle = nil;
    sg_holdLatest = nil;
    [sg_holdMap removeAllObjects];
    [sg_holdOrder removeAllObjects];
    sg_holdCount = 0;
    sg_holdId++;
    int replayedTo = 0;
    sg_bypass = YES;
    for (NSString *key in order) {
        NSDictionary *e = map[key];
        id sub = e[@"s"] == NSNull.null ? nil : e[@"s"];
        [(id<SGStateSink>)e[@"p"] globalPlayerSubscription:sub gotStateUpdate:e[@"u"]];
        replayedTo++;
    }
    sg_bypass = NO;
    return [NSString stringWithFormat:@"hold release (%@): %@ replayed to %d players after %.2f s, %d updates collapsed into the latest per player", why, title, replayedTo, heldFor, count];
}

static void finish(NSString *line) {
    if (line) probeLog(line);
}

static void armCheck(int holdId, double delay);

static void check(int holdId) {
    os_unfair_lock_lock(&sg_holdLock);
    BOOL mine = sg_holding && sg_holdId == holdId;
    id latest = sg_holdLatest;
    CFAbsoluteTime since = sg_holdSince;
    os_unfair_lock_unlock(&sg_holdLock);
    if (!mine) return;
    double left = heldEnd(latest);
    BOOL capped = CFAbsoluteTimeGetCurrent() - since > kHoldMost;
    if (left > 0.02 && !capped) { armCheck(holdId, fmin(fmax(left, 0.05), 1)); return; }
    os_unfair_lock_lock(&sg_holdLock);
    NSString *line = nil;
    if (sg_holding && sg_holdId == holdId) line = releaseLocked(capped ? @"the 15 s cap" : @"the held end has played");
    os_unfair_lock_unlock(&sg_holdLock);
    finish(line);
}

static void armCheck(int holdId, double delay) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((delay + 0.02) * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ check(holdId); });
}

// Called by Sing.x on a flush, which every seek, skip, stop and lost output makes first.
void SGSingStateReleaseHold(NSString *why) {
    os_unfair_lock_lock(&sg_holdLock);
    NSString *line = releaseLocked([NSString stringWithFormat:@"Sing: %@", why]);
    os_unfair_lock_unlock(&sg_holdLock);
    finish(line);
}

// The update is not to be passed on now. Called on the player's queue, before the original.
static BOOL holdOrRelease(id player, id sub, id update) {
    Class stateClass = NSClassFromString(@"SPTPlayerState");
    if (!stateClass || ![update isKindOfClass:stateClass]) return NO;
    SPTPlayerState *state = update;
    NSString *track = SGURIString(state.track.URI);
    if (!track) return NO;
    BOOL paused = state.isPaused;
    NSString *title = state.track.trackTitle ?: @"?";
    double early = 0;
    NSString *gate = nil;
    os_unfair_lock_lock(&sg_holdLock);
    BOOL idle = !sg_holding;
    BOOL another = sg_shownTrack && ![track isEqualToString:sg_shownTrack];
    if (idle && !another) {
        sg_shownPos = state.position;
        sg_shownDur = state.duration;
        sg_shownNext = nextOf(state);
    }
    if (idle && another && !paused && !SGSingCommandPending()) {
        BOOL match = sg_shownNext && [track isEqualToString:sg_shownNext];
        BOOL near = sg_shownDur > 0 && sg_shownPos >= 0 && sg_shownDur - sg_shownPos <= kNearEnd;
        if (match && near) early = heldEnd(state);
        id origin = state.playOrigin;
        NSString *feature = [origin respondsToSelector:@selector(featureIdentifier)] ? [(id<SGPlayOrigin>)origin featureIdentifier] : nil;
        gate = [NSString stringWithFormat:@"change: %@ -> %@, the old track was heard at %.1f of %.1f s, its advertised next %@, rev %@, origin %@, signals %@",
                sg_shownTitle, title, sg_shownPos, sg_shownDur,
                match ? @"matches" : (sg_shownNext ? @"does not match" : @"was not set"),
                state.queueRevision ?: @"?", feature ?: @"?", state.signals ?: @"?"];
    }
    NSString *line = nil, *startLine = nil;
    BOOL swallowed = NO;
    if (sg_holding) {
        if (![track isEqualToString:sg_holdTrack] || paused != sg_holdPaused) {
            line = releaseLocked(![track isEqualToString:sg_holdTrack] ? @"another track" : @"pause or play");
            sg_shownTrack = track;
            sg_shownTitle = title;
            sg_shownNext = nil;
            sg_shownPos = -1;
        } else {
            sg_holdLatest = update;
            holdRecord(player, sub, update);
            sg_holdCount++;
            swallowed = YES;
        }
    } else if (!sg_shownTrack || [track isEqualToString:sg_shownTrack]) {
        sg_shownTrack = track;
        sg_shownTitle = title;
    } else if (early > kHoldLeast && early < kHoldMost) {
        sg_holding = YES;
        sg_holdLatest = update;
        [sg_holdMap removeAllObjects];
        [sg_holdOrder removeAllObjects];
        holdRecord(player, sub, update);
        sg_holdTrack = track;
        sg_holdTitle = title;
        sg_holdPaused = paused;
        sg_holdSince = CFAbsoluteTimeGetCurrent();
        sg_holdCount = 0;
        sg_holdId++;
        swallowed = YES;
        startLine = [NSString stringWithFormat:@"hold start: %@ held back, %@ still has %.2f s of its end held, until it has played", title, sg_shownTitle, early];
        armCheck(sg_holdId, early);
    } else {
        sg_shownTrack = track;
        sg_shownTitle = title;
        sg_shownNext = nil;
        sg_shownPos = -1;
    }
    os_unfair_lock_unlock(&sg_holdLock);
    if (gate) probeLog([NSString stringWithFormat:@"%@; %@", gate, swallowed ? @"held back" : @"passed on at once"]);
    if (startLine) probeLog(startLine);
    finish(line);
    return swallowed;
}

%hook SPTEsperantoPlayer
- (void)globalPlayerSubscription:(id)subscription gotStateUpdate:(id)update {
    if (sg_bypass) { %orig; return; }
    if (holdOrRelease(self, subscription, update)) return;
    %orig;
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"SPTEsperantoPlayer", @"SPTPlayerState"]);
}
