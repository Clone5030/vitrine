// PlayerState.h names the hooks and why they are the ones.
#import "Core/SGCore.h"
#import "PlayerState.h"

NSString *SGURIString(id uri) {
    if ([uri isKindOfClass:NSString.class]) return uri;
    if ([uri isKindOfClass:NSURL.class]) return ((NSURL *)uri).absoluteString;
    return nil;
}

// Two streams of the same reports. The real one is what the player is doing, for everything that decides (Sing, AutoMix,
// the DJ queue, lossless, speed, the sleep timer, SponsorBlock, listening stats). The shown one is what is heard: the same
// state, except that while Sing holds the last seconds of the old track it is the old track's state, so the screens (the
// player, lyrics, cover, lock screen, Live Activity) stay with the song that plays.
typedef struct {
    BOOL seen;
    int bits;
} SGStateSeen;
static NSHashTable<id<SGPlayerStateObserver>> *sg_stateObservers, *sg_shownObservers;
static SPTPlayerState *sg_playerState, *sg_shownState;
// What the last change was told from, so a report that moved none of them tells observers nothing.
static SGStateSeen sg_realSeen, sg_shownSeen;
static NSString *sg_realTrack, *sg_realContext, *sg_shownTrack, *sg_shownContext;
// Set once the now playing platform has reported; the mod's own observer on the player stands down.
static BOOL sg_platformReported = NO;
static SPTPlayerState *(*sg_lens)(SPTPlayerState *);
static SPTPlayerState *(*sg_holdLens)(SPTPlayerState *);

void SGSetPlayerStateLens(SPTPlayerState *(*lens)(SPTPlayerState *state)) {
    sg_lens = lens;
}

void SGSetPlayerStateHoldLens(SPTPlayerState *(*lens)(SPTPlayerState *state)) {
    sg_holdLens = lens;
}

@protocol SGPlatformPlayerObserver <NSObject>
- (void)player:(id)player stateDidChange:(id)state;
@end

// The platform's observer, the player it was told by and the last state, for SGRetellPlayerState.
static __weak id sg_platform, sg_platformPlayer;
static SPTPlayerState *sg_platformState;

void SGRetellPlayerState(void) {
    id platform = sg_platform, player = sg_platformPlayer;
    SPTPlayerState *state = sg_platformState;
    if (!platform || !player || !state) return;
    [(id<SGPlatformPlayerObserver>)platform player:player stateDidChange:state];
}

void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {
    if (!observer) return;
    if (!sg_stateObservers) sg_stateObservers = [NSHashTable weakObjectsHashTable];
    [sg_stateObservers addObject:observer];
}

void SGAddShownPlayerStateObserver(id<SGPlayerStateObserver> observer) {
    if (!observer) return;
    if (!sg_shownObservers) sg_shownObservers = [NSHashTable weakObjectsHashTable];
    [sg_shownObservers addObject:observer];
}

SPTPlayerState *SGPlayerState(void) {
    return sg_playerState;
}

SPTPlayerState *SGShownPlayerState(void) {
    return sg_shownState ?: sg_playerState;
}

static BOOL sameURI(NSString *a, NSString *b) {
    return a == b || [a isEqualToString:b];
}

// What an observer is told about; the state object itself is new with every position report. Each stream keeps its own
// record of what it last told, so the shown one tells again when the hold ends on the same real state.
static void deliver(SPTPlayerState *state, NSHashTable<id<SGPlayerStateObserver>> *observers, SGStateSeen *seen, NSString * __strong *track, NSString * __strong *context) {
    for (id<SGPlayerStateObserver> observer in observers.allObjects) {
        if ([observer respondsToSelector:@selector(playerStateDidReport:)]) [observer playerStateDidReport:state];
    }
    NSString *newTrack = SGURIString(state.track.URI), *newContext = SGURIString(state.contextURI);
    SPTPlayerOptions *options = [state respondsToSelector:@selector(options)] ? state.options : nil;
    BOOL paused = state.isPaused, playing = state.isPlaying;
    BOOL loading = [state respondsToSelector:@selector(isLoading)] && state.isLoading;
    BOOL shuffling = [options respondsToSelector:@selector(shufflingContext)] && options.shufflingContext;
    int bits = paused | playing << 1 | loading << 2 | shuffling << 3;
    if (seen->seen && bits == seen->bits && sameURI(newTrack, *track) && sameURI(newContext, *context)) return;
    seen->seen = YES;
    *track = newTrack;
    *context = newContext;
    seen->bits = bits;
    for (id<SGPlayerStateObserver> observer in observers.allObjects) [observer playerStateDidChange:state];
}

// `shown` is the state the screens are told in place of `state`, or nil when they are told `state`.
static void publish(SPTPlayerState *state, SPTPlayerState *shown) {
    sg_playerState = state;
    sg_shownState = shown ?: state;
    deliver(state, sg_stateObservers, &sg_realSeen, &sg_realTrack, &sg_realContext);
    deliver(sg_shownState, sg_shownObservers, &sg_shownSeen, &sg_shownTrack, &sg_shownContext);
}

static void report(id state, BOOL platform, SPTPlayerState *shown) {
    if (![state isKindOfClass:objc_getClass("SPTPlayerState")]) return;
    dispatch_block_t apply = ^{
        if (platform) sg_platformReported = YES;
        else if (sg_platformReported) return;
        publish(state, shown);
    };
    if (NSThread.isMainThread) apply();
    else dispatch_async(dispatch_get_main_queue(), apply);
}

@interface SGPlayerObserver : NSObject
@end

@implementation SGPlayerObserver
- (void)player:(id)player stateDidChange:(id)state {
    report(state, NO, nil);
}
@end

static SGPlayerObserver *sg_ownObserver;
static __weak id sg_player;

id SGPlayer(void) {
    return sg_player;
}

%hook _TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation
- (void)player:(id)player stateDidChange:(id)state {
    if ((sg_lens || sg_holdLens) && NSThread.isMainThread && [state isKindOfClass:objc_getClass("SPTPlayerState")]) {
        sg_platform = self;
        sg_platformPlayer = player;
        sg_platformState = state;
    }
    BOOL isState = [state isKindOfClass:objc_getClass("SPTPlayerState")];
    // The hold lens first: while it holds a state, the screens are told that one and the DJ order has nothing to add.
    SPTPlayerState *held = isState && sg_holdLens ? sg_holdLens(state) : nil;
    id shown = held;
    if (!shown) shown = isState && sg_lens ? sg_lens(state) : state;
    %orig(player, shown ?: state);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SGLog(@"player state: from %@, a %@, on the main thread %d", [player class], [state class], NSThread.isMainThread);
    });
    report(state, YES, held);
}
%end

// Observers are added from several threads as the app starts; the first player seen is the one
// watched, the way KaraokeSource.x takes the first player the app asks.
%hook SPTEsperantoPlayer
- (void)addPlayerObserver:(id)observer {
    %orig;
    id player = self;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            sg_player = player;
            sg_ownObserver = [SGPlayerObserver new];
            [(id<SPTPlayer>)player addPlayerObserver:sg_ownObserver];
            id state = [player respondsToSelector:@selector(state)] ? [(id<SPTPlayer>)player state] : nil;
            if (state) report(state, NO, nil);
        });
    });
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation", @"SPTEsperantoPlayer", @"SPTPlayerState"]);
}
