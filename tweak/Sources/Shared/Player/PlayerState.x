// PlayerState.h names the hooks and why they are the ones.
#import "Core/SGCore.h"
#import "PlayerState.h"

NSString *SGURIString(id uri) {
    if ([uri isKindOfClass:NSString.class]) return uri;
    if ([uri isKindOfClass:NSURL.class]) return ((NSURL *)uri).absoluteString;
    return nil;
}

static NSHashTable<id<SGPlayerStateObserver>> *sg_stateObservers;
static SPTPlayerState *sg_playerState, *sg_realState;
// What the last change was told from, so a report that moved none of them tells observers nothing: for the state as
// shown and for the one as Spotify reported it.
typedef struct { BOOL seen; __unsafe_unretained NSString *track, *context; int bits; } SeenState;
static SeenState sg_seenShown, sg_seenReal;
static NSString *sg_seenKeep[4];
static SPTPlayerState *(*sg_hold)(SPTPlayerState *);

void SGSetPlayerStateHold(SPTPlayerState *(*hold)(SPTPlayerState *state)) {
    sg_hold = hold;
}

SPTPlayerState *SGPlayerStateReal(void) {
    return sg_realState ?: sg_playerState;
}

static SPTPlayerState *shownOf(SPTPlayerState *state) {
    SPTPlayerState *(*hold)(SPTPlayerState *) = sg_hold;
    SPTPlayerState *shown = hold && [state isKindOfClass:objc_getClass("SPTPlayerState")] ? hold(state) : state;
    return shown ?: state;
}
// Set once the now playing platform has reported; the mod's own observer on the player stands down.
static BOOL sg_platformReported = NO;
static SPTPlayerState *(*sg_lens)(SPTPlayerState *);

void SGSetPlayerStateLens(SPTPlayerState *(*lens)(SPTPlayerState *state)) {
    sg_lens = lens;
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

SPTPlayerState *SGPlayerState(void) {
    return sg_playerState;
}

static BOOL sameURI(NSString *a, NSString *b) {
    return a == b || [a isEqualToString:b];
}

// Whether `state` moved what observers are told about, against what `seen` holds.
static BOOL moved(SPTPlayerState *state, SeenState *seen, NSString *__strong *keep) {
    NSString *track = SGURIString(state.track.URI), *context = SGURIString(state.contextURI);
    SPTPlayerOptions *options = [state respondsToSelector:@selector(options)] ? state.options : nil;
    BOOL paused = state.isPaused, playing = state.isPlaying;
    BOOL loading = [state respondsToSelector:@selector(isLoading)] && state.isLoading;
    BOOL shuffling = [options respondsToSelector:@selector(shufflingContext)] && options.shufflingContext;
    int bits = paused | playing << 1 | loading << 2 | shuffling << 3;
    if (seen->seen && bits == seen->bits && sameURI(track, seen->track) && sameURI(context, seen->context)) return NO;
    seen->seen = YES;
    keep[0] = track;
    keep[1] = context;
    seen->track = track;
    seen->context = context;
    seen->bits = bits;
    return YES;
}

static BOOL wantsReal(id<SGPlayerStateObserver> observer) {
    return [observer respondsToSelector:@selector(wantsRealPlayerState)] && [observer wantsRealPlayerState];
}

// What an observer is told about; the state object itself is new with every position report.
static void publish(SPTPlayerState *real) {
    sg_realState = real;
    SPTPlayerState *state = shownOf(real);
    sg_playerState = state;
    NSArray<id<SGPlayerStateObserver>> *observers = sg_stateObservers.allObjects;
    for (id<SGPlayerStateObserver> observer in observers) {
        if ([observer respondsToSelector:@selector(playerStateDidReport:)]) [observer playerStateDidReport:wantsReal(observer) ? real : state];
    }
    BOOL shownMoved = moved(state, &sg_seenShown, sg_seenKeep), realMoved = state == real ? shownMoved : moved(real, &sg_seenReal, sg_seenKeep + 2);
    if (state == real) {
        sg_seenReal = sg_seenShown;
        sg_seenKeep[2] = sg_seenKeep[0];
        sg_seenKeep[3] = sg_seenKeep[1];
        sg_seenReal.track = sg_seenKeep[2];
        sg_seenReal.context = sg_seenKeep[3];
    }
    if (!shownMoved && !realMoved) return;
    for (id<SGPlayerStateObserver> observer in observers) {
        if (wantsReal(observer) ? realMoved : shownMoved) [observer playerStateDidChange:wantsReal(observer) ? real : state];
    }
}

void SGPlayerStateHoldChanged(void) {
    SPTPlayerState *real = sg_realState;
    if (!real) return;
    publish(real);
    SGRetellPlayerState();
}

static void report(id state, BOOL platform) {
    if (![state isKindOfClass:objc_getClass("SPTPlayerState")]) return;
    dispatch_block_t apply = ^{
        if (platform) sg_platformReported = YES;
        else if (sg_platformReported) return;
        publish(state);
    };
    if (NSThread.isMainThread) apply();
    else dispatch_async(dispatch_get_main_queue(), apply);
}

@interface SGPlayerObserver : NSObject
@end

@implementation SGPlayerObserver
- (void)player:(id)player stateDidChange:(id)state {
    report(state, NO);
}
@end

static SGPlayerObserver *sg_ownObserver;
static __weak id sg_player;

id SGPlayer(void) {
    return sg_player;
}

%hook _TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation
- (void)player:(id)player stateDidChange:(id)state {
    if (NSThread.isMainThread && [state isKindOfClass:objc_getClass("SPTPlayerState")]) {
        sg_platform = self;
        sg_platformPlayer = player;
        sg_platformState = state;
    }
    id held = [state isKindOfClass:objc_getClass("SPTPlayerState")] ? shownOf(state) : state;
    id shown = sg_lens && [held isKindOfClass:objc_getClass("SPTPlayerState")] ? sg_lens(held) : held;
    %orig(player, shown ?: state);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SGLog(@"player state: from %@, a %@, on the main thread %d", [player class], [state class], NSThread.isMainThread);
    });
    report(state, YES);
}
%end

// Observers are added from several threads as the app starts; the first player seen is the one
// watched, the way KaraokeSource.x takes the first player the app asks.
%hook SPTEsperantoPlayer
// What the player's state is read for to be shown (the lyrics, the Live Activity, the lock screen) is the one shown.
- (id)state {
    id state = %orig;
    return [state isKindOfClass:objc_getClass("SPTPlayerState")] ? shownOf(state) : state;
}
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
            if (state) report(state, NO);
        });
    });
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation", @"SPTEsperantoPlayer", @"SPTPlayerState"]);
}
