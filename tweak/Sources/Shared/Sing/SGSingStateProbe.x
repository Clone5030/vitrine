// Build 87: the song-end flip taken at Spotify's own report, plus the probe of build 86.
//
// Spotify's player reports a track change about 6.4 s before the old song ends, with the old song's end still held in
// Sing's engine. -[SPTEsperantoPlayer globalPlayerSubscription:gotStateUpdate:] is where that report comes in: it
// queues the store of the new state (_lastState) and the call of every observer (the now playing bar, lock screen,
// lyrics, this mod's own). Here the update of a track change that arrives with the old end still held (more than
// kHoldLeast, less than kHoldMost) is not passed on. The latest state of the new track is kept; when the held end has
// played (heldEnd of that state, as in build 84, reads 0) the original is called with it, so Spotify stores it and tells
// every observer itself, on its own queue. Nothing else is touched: no state is made up and none is changed.
//
// Passed on at once, with whatever was held replayed first and in order (the held track's latest state, then this
// one): another track, a pause or a play, a skip, a seek or any command of Sing's (SGSingStateReleaseHold, from flush
// in Sing.x), a flush of the held sound, the kHoldMost cap. Updates for the held track in between replace the held
// one (the latest has everything: position, speed, the queue and options as of then). Nothing is held when no
// song-end is held (Sing off, a flush, a command on its way), and not for a first track.
//
// Log lines ("probe:", through SGSingTelemetryEvent): track, stored, stored+50/400 ms, near, other (the probe of build
// 86), and hold start, release (the reason), replay.
//
// Build 88 adds logging only, to find why the screens stayed on the old song after a replay (build 87): "held first"
// (the first update held: its raw position, duration, speed, whether playing and how old its stamp is), the replayed
// update in the release line, "next live" (the first update passed on after a release), and "emit" (every observer the
// player tells, with its class, queue, and the new and old titles, for a change of title and for 2 s after a release).
// Build 91: the hold keeps and replays the latest update of every player, not just the first (each of the ~60
// SPTEsperantoPlayer objects has its own subscription and observers; build 90 showed the replay reached one with 2).
// Build 90 adds logging only: every SPTEsperantoPlayer seen (address, observer list counts read from its ivars, queue,
// what it last stored), the player the replay goes to, the player each emit and the next live update arrive on, and
// observers added or removed during a hold or within 2 s of a release.
// Build 89 adds logging only: "observers" lines (count and class names in _observers and _observersWithoutInitialState,
// and the player queue) at hold start, before the replay, 0.3 s after it and at the next live update; emit lines are
// capped at 6 per change, with a count of every emit within 2 s after a release.
#import <MediaPlayer/MediaPlayer.h>
#import <os/lock.h>
#import <objc/runtime.h>
#import <mach/mach_time.h>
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

static const double kHoldLeast = 1, kHoldMost = 15;

static os_unfair_lock sg_probeLock = OS_UNFAIR_LOCK_INIT;
static NSString *sg_probeTrack;
static double sg_probePos = -1, sg_probeDur;
static BOOL sg_probePaused, sg_probeLoading, sg_probeSeen;
static int sg_probeSince, sg_probeNear;

static os_unfair_lock sg_holdLock = OS_UNFAIR_LOCK_INIT;
static BOOL sg_holding;
static int sg_holdId, sg_holdCount;
static id sg_holdPlayer, sg_holdSub, sg_holdLatest;
static NSString *sg_holdTrack, *sg_holdTitle, *sg_shownTrack, *sg_shownTitle;
static BOOL sg_holdPaused;
static CFAbsoluteTime sg_holdSince;
static __thread BOOL sg_bypass;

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

// Seconds of the last track's end still held in what plays, for a state of the track after it.
static double heldEnd(SPTPlayerState *state) {
    double raw = SGSingSourcePosition(state);
    return raw < 0 ? 0 : SGSingLeadOf(state) - raw;
}

static NSString *describe(id update) {
    Class stateClass = NSClassFromString(@"SPTPlayerState");
    if (!stateClass || ![update isKindOfClass:stateClass]) return @"(not a state)";
    SPTPlayerState *s = update;
    NSDate *at = s.timestamp;
    double age = [at isKindOfClass:NSDate.class] ? -at.timeIntervalSinceNow : -1;
    return [NSString stringWithFormat:@"%@, raw position %.2f of %.1f s, speed %.2f, %@, stamped %.2f s ago", s.track.trackTitle ?: @"?", SGSingSourcePosition(s), s.duration, s.playbackSpeed, s.isPaused ? @"paused" : (s.isPlaying ? @"playing" : @"not playing"), age];
}

static BOOL sg_logNext;
static int sg_emitLogged;
static double sg_releaseAt;
static NSMutableSet *sg_emitSelves;      // addresses of the emit self already logged in this window
static int sg_obsEvents;

static void probe(id update) {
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
    if ([first respondsToSelector:@selector(trackTitle)]) next = [first trackTitle] ?: @"?";

    os_unfair_lock_lock(&sg_probeLock);
    BOOL changed = ![track isEqualToString:sg_probeTrack];
    NSString *lastTrack = sg_probeTrack;
    double lastPos = sg_probePos, lastDur = sg_probeDur;
    int since = sg_probeSince;
    BOOL flags = sg_probeSeen && (paused != sg_probePaused || loading != sg_probeLoading);
    BOOL jumped = !changed && lastPos >= 0 && fabs(pos - lastPos) > 3.0 && !paused;
    BOOL isNear = !changed && dur > 0 && dur - pos <= 12 && sg_probeNear < 6;
    if (changed) { sg_probeSince = 0; sg_probeNear = 0; sg_emitLogged = 0; sg_obsEvents = 0; [sg_emitSelves removeAllObjects]; }
    else sg_probeSince++;
    if (isNear) sg_probeNear++;
    sg_probeTrack = track; sg_probePos = pos; sg_probeDur = dur;
    sg_probePaused = paused; sg_probeLoading = loading; sg_probeSeen = YES;
    os_unfair_lock_unlock(&sg_probeLock);

    NSString *stateLine = [NSString stringWithFormat:@"%.1f of %.1f s, speed %.2f, %@%@, next %@", pos, dur, state.playbackSpeed,
                           paused ? @"paused" : @"playing", loading ? @", loading" : @"", next];
    if (changed) {
        probeLog([NSString stringWithFormat:@"track: %@ -> %@ on %@, arg %@ at %@, last update %.1f of %.1f s, %d updates since the last change", lastTrack ?: @"(none)", track, where(), cls, stateLine, lastPos, lastDur, since]);
    } else if (flags) {
        probeLog([NSString stringWithFormat:@"other: %@ flags change, %@, on %@", track, stateLine, where()]);
    } else if (jumped) {
        probeLog([NSString stringWithFormat:@"other: %@ position jump from %.1f, %@", track, lastPos, stateLine]);
    } else if (isNear) {
        probeLog([NSString stringWithFormat:@"near: %@ %@", track, stateLine]);
    }
}

// Whether the player holds the state it was given, right after, 50 ms and 400 ms later.
static void checkStored(id player, id update, NSString *title) {
    id<SPTPlayer> p = (id<SPTPlayer>)player;
    probeLog([NSString stringWithFormat:@"stored: %@ original returned, player.state is the arg: %@ (%@)", title, p.state == update ? @"yes" : @"no", where()]);
    __weak id weakPlayer = player;
    for (NSNumber *ms in @[@50, @400]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ms.intValue * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            id<SPTPlayer> q = (id<SPTPlayer>)weakPlayer;
            if (!q) return;
            probeLog([NSString stringWithFormat:@"stored+%@ ms: %@ player.state is the arg: %@", ms, title, q.state == update ? @"yes" : @"no"]);
        });
    }
}

static int sg_emitTotal;
static NSHashTable *sg_players;          // every SPTEsperantoPlayer seen by a hook (weak)
static NSMutableDictionary *sg_addCount; // address -> adds seen by our hook
static NSMutableDictionary *sg_remCount; // address -> removes seen by our hook

static id ivarOf(id obj, const char *name) {
    if (!obj) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), name);
    return iv ? object_getIvar(obj, iv) : nil;
}

static NSString *addr(id obj) { return [NSString stringWithFormat:@"%p", (__bridge void *)obj]; }

static void notePlayer(id p) {
    if (!p) return;
    @synchronized([NSProcessInfo processInfo]) {
        if (!sg_players) sg_players = [NSHashTable weakObjectsHashTable];
        [sg_players addObject:p];
    }
}

static NSUInteger tableCount(id table) {
    return [table respondsToSelector:@selector(count)] ? [(NSHashTable *)table count] : 0;
}

// One short line: every player seen grouped by the title of the state it last stored, with the observers each group holds.
static void compactDump(NSString *label) {
    NSArray *all;
    @synchronized([NSProcessInfo processInfo]) { all = [sg_players allObjects]; }
    NSMutableDictionary *players = [NSMutableDictionary dictionary], *observers = [NSMutableDictionary dictionary];
    for (id p in all) {
        id last = ivarOf(p, "_lastState");
        Class stateClass = NSClassFromString(@"SPTPlayerState");
        NSString *t = last && [last isKindOfClass:stateClass] ? (((SPTPlayerState *)last).track.trackTitle ?: @"?") : @"none";
        players[t] = @([players[t] intValue] + 1);
        observers[t] = @([observers[t] intValue] + (int)tableCount(ivarOf(p, "_observers")));
    }
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *t in [players allKeys]) [parts addObject:[NSString stringWithFormat:@"%@: %@ players, %@ observers", t, players[t], observers[t]]];
    probeLog([NSString stringWithFormat:@"players %@: %lu seen, last stored by title: %@; emits since release %d", label, (unsigned long)all.count, [parts componentsJoinedByString:@" | "], sg_emitTotal]);
}

// Build 91: the hold keeps the latest update of EVERY player (each has its own subscription and observers), in the
// order the players first reported, and the release replays each one once.
static NSMutableDictionary *sg_holdMap;   // address -> @{p: player, s: subscription, u: latest update}
static NSMutableArray *sg_holdOrder;      // addresses in the order first held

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
    id latest = sg_holdLatest;
    NSArray *order = [sg_holdOrder copy];
    NSDictionary *map = [sg_holdMap copy];
    NSString *title = sg_holdTitle;
    int count = sg_holdCount;
    double heldFor = CFAbsoluteTimeGetCurrent() - sg_holdSince;
    sg_shownTrack = sg_holdTrack;
    sg_shownTitle = sg_holdTitle;
    sg_holdPlayer = sg_holdSub = sg_holdLatest = nil;
    [sg_holdMap removeAllObjects];
    [sg_holdOrder removeAllObjects];
    sg_holdCount = 0;
    sg_holdId++;
    compactDump(@"before replay");
    int replayedTo = 0;
    sg_bypass = YES;
    for (NSString *key in order) {
        NSDictionary *e = map[key];
        id sub = e[@"s"] == NSNull.null ? nil : e[@"s"];
        [(id<SGStateSink>)e[@"p"] globalPlayerSubscription:sub gotStateUpdate:e[@"u"]];
        replayedTo++;
    }
    sg_bypass = NO;
    os_unfair_lock_lock(&sg_probeLock);
    sg_logNext = YES;
    sg_releaseAt = probeSeconds();
    sg_emitLogged = 0;
    sg_emitTotal = 0;
    sg_obsEvents = 0;
    [sg_emitSelves removeAllObjects];
    os_unfair_lock_unlock(&sg_probeLock);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ compactDump(@"0.3 s after replay"); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ compactDump(@"1.5 s after replay"); });
    return [NSString stringWithFormat:@"hold release (%@): %@ replayed to %d players after %.2f s, %d updates collapsed into the latest per player, on %@; the replayed update: %@", why, title, replayedTo, heldFor, count, where(), describe(latest)];
}

static void finish(NSString *line, id player, id replayed) {
    if (!line) return;
    probeLog(line);
    if (replayed) checkStored(player, replayed, @"replayed");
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
    id player = nil, replayed = nil;
    NSString *line = nil;
    if (sg_holding && sg_holdId == holdId) {
        player = sg_holdPlayer;
        replayed = sg_holdLatest;
        line = releaseLocked(capped ? @"the 15 s cap" : @"the held end has played");
    }
    os_unfair_lock_unlock(&sg_holdLock);
    finish(line, player, replayed);
}

static void armCheck(int holdId, double delay) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((delay + 0.02) * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ check(holdId); });
}

// Called by Sing.x on a flush, which every seek, skip, stop and lost output makes first.
void SGSingStateReleaseHold(NSString *why) {
    os_unfair_lock_lock(&sg_holdLock);
    id player = sg_holdPlayer, replayed = sg_holdLatest;
    NSString *line = releaseLocked([NSString stringWithFormat:@"Sing: %@", why]);
    os_unfair_lock_unlock(&sg_holdLock);
    finish(line, player, replayed);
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
    BOOL idle;
    os_unfair_lock_lock(&sg_holdLock);
    idle = !sg_holding;
    os_unfair_lock_unlock(&sg_holdLock);
    if (idle) {
        // Only a change of track with the old end held is worth reading the lead for.
        os_unfair_lock_lock(&sg_holdLock);
        BOOL another = sg_shownTrack && ![track isEqualToString:sg_shownTrack];
        os_unfair_lock_unlock(&sg_holdLock);
        if (another && !paused && !SGSingCommandPending()) early = heldEnd(state);
    }
    os_unfair_lock_lock(&sg_holdLock);
    id releasedPlayer = nil, releasedLatest = nil;
    NSString *line = nil, *startLine = nil;
    BOOL swallowed = NO;
    if (sg_holding) {
        if (![track isEqualToString:sg_holdTrack] || paused != sg_holdPaused) {
            releasedPlayer = sg_holdPlayer;
            releasedLatest = sg_holdLatest;
            line = releaseLocked(![track isEqualToString:sg_holdTrack] ? @"another track" : @"pause or play");
            sg_shownTrack = track;
            sg_shownTitle = title;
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
        sg_holdPlayer = player;
        sg_holdSub = sub;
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
    }
    os_unfair_lock_unlock(&sg_holdLock);
    if (startLine) {
        probeLog(startLine);
        probeLog([NSString stringWithFormat:@"held first: %@", describe(update)]);
        compactDump(@"at hold start");
    }
    finish(line, releasedPlayer, releasedLatest);
    return swallowed;
}

%hook SPTEsperantoPlayer
- (void)addPlayerObserver:(id)observer {
    notePlayer(self);
    NSString *key = addr(self);
    @synchronized([NSProcessInfo processInfo]) {
        if (!sg_addCount) sg_addCount = [NSMutableDictionary dictionary];
        sg_addCount[key] = @([sg_addCount[key] intValue] + 1);
    }
    BOOL inWindow = sg_holding || (sg_releaseAt > 0 && probeSeconds() - sg_releaseAt < 2);
    if (inWindow && sg_obsEvents < 10) { sg_obsEvents++; probeLog([NSString stringWithFormat:@"observer added to player %@: %@", key, NSStringFromClass([observer class])]); }
    %orig;
}
- (void)removePlayerObserver:(id)observer {
    notePlayer(self);
    NSString *key = addr(self);
    @synchronized([NSProcessInfo processInfo]) {
        if (!sg_remCount) sg_remCount = [NSMutableDictionary dictionary];
        sg_remCount[key] = @([sg_remCount[key] intValue] + 1);
    }
    BOOL inWindow = sg_holding || (sg_releaseAt > 0 && probeSeconds() - sg_releaseAt < 2);
    if (inWindow && sg_obsEvents < 10) { sg_obsEvents++; probeLog([NSString stringWithFormat:@"observer removed from player %@: %@", key, NSStringFromClass([observer class])]); }
    %orig;
}
- (void)globalPlayerSubscription:(id)subscription gotStateUpdate:(id)update {
    notePlayer(self);
    if (sg_bypass) { %orig; return; }
    probe(update);
    BOOL logNext;
    os_unfair_lock_lock(&sg_probeLock);
    logNext = sg_logNext;
    sg_logNext = NO;
    os_unfair_lock_unlock(&sg_probeLock);
    if (logNext) probeLog([NSString stringWithFormat:@"next live after the release: %@, on %@", describe(update), where()]);
    if (logNext) { compactDump(@"at next live"); }
    if (holdOrRelease(self, subscription, update)) return;
    BOOL changed;
    {
        os_unfair_lock_lock(&sg_probeLock);
        changed = sg_probeSince == 0;   // set only by a change of track
        os_unfair_lock_unlock(&sg_probeLock);
    }
    %orig;
    if (changed) checkStored(self, update, @"passed on");
}
- (void)emitStateUpdate:(id)state oldState:(id)oldState observer:(id)observer {
    Class stateClass = NSClassFromString(@"SPTPlayerState");
    BOOL real = stateClass && [state isKindOfClass:stateClass];
    NSString *now = real ? ((SPTPlayerState *)state).track.trackTitle : nil;
    NSString *was = stateClass && [oldState isKindOfClass:stateClass] ? ((SPTPlayerState *)oldState).track.trackTitle : nil;
    os_unfair_lock_lock(&sg_probeLock);
    BOOL after = sg_releaseAt > 0 && probeSeconds() - sg_releaseAt < 2;
    BOOL show = real && (after || (now && ![now isEqualToString:was])) && sg_emitLogged < 3;
    BOOL any = real && (after || (now && ![now isEqualToString:was]));
    if (show) sg_emitLogged++;
    if (after) sg_emitTotal++;
    os_unfair_lock_unlock(&sg_probeLock);
    if (any) notePlayer(self);
    if (show) probeLog([NSString stringWithFormat:@"emit: %@ told %@ (was %@) on %@%@", NSStringFromClass([observer class]), now ?: @"?", was ?: @"-", where(), after ? @", within 2 s after the release" : @""]);
    %orig;
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"SPTEsperantoPlayer", @"SPTPlayerState"]);
}
