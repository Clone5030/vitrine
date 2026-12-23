// A double tap on the player, read against the grid Settings draws: the recognizer, what each cell does
// and the playback controller it does it with (the player itself where Spotify has no such controller).
// Which view of the player it goes on is each look's own hookup (Native/Player/PlayerGestures.x, Redesigned/Player/PlayerGestures.x), which call SGGestureAttach.
//
// The player already answers a sideways swipe with the next track and a vertical drag with the
// cards below, which leaves the double tap as the one gesture free to take.
#import "Core/SGCore.h"
#import "Gestures.h"
#import "Headers/SPTNowPlayingPlaybackController.h"
#import "Shared/HeadGestures/HeadGestures.h"
#import "Shared/Player/PlayerState.h"

static __weak SPTNowPlayingPlaybackControllerImplementation *sg_player;
static void (^sg_observer)(SGGestureAction action);

void SGGestureSetObserver(void (^observer)(SGGestureAction action)) {
    sg_observer = [observer copy];
}

#pragma mark - what a cell does

// 9.2.4 made the playback controller a Swift class with no Objective-C methods, so there the player itself is
// told, as the head gestures tell it. The core still refuses what the account may not do.
static void performOnPlayer(SGGestureAction action, id<SPTPlayer> player, SPTPlayerState *state) {
    switch (action) {
        case SGGestureNothing:
            break;
        case SGGestureSeekBack:
        case SGGestureSeekForward: {
            // A paused state's position would run on from when it was made; positionAsOfTimestamp holds still.
            double at = state.isPaused ? state.positionAsOfTimestamp : state.position;
            double to = at + (action == SGGestureSeekBack ? -SGGestureStep() : SGGestureStep());
            if (state.duration > 0) to = MIN(to, state.duration);
            [player seekTo:MAX(0, to)];
            break;
        }
        case SGGesturePlayPause:
            if (state.isPaused) [player resume:nil];
            else [player pause:nil];
            break;
        case SGGestureNextTrack:
            [player skipToNextTrackWithOptions:nil];
            break;
        case SGGesturePreviousTrack:
            [player skipToPreviousTrackWithOptions:nil];
            break;
        case SGGestureShuffle:
            [player setShufflingContext:!state.options.shufflingContext];
            break;
        case SGGestureRepeat:
            // Off, then the playlist or album, then the track, then off again, the way Spotify's button goes.
            if (state.options.repeatingTrack) {
                [player setRepeatingTrack:NO];
                [player setRepeatingContext:NO];
            } else if (state.options.repeatingContext) {
                [player setRepeatingTrack:YES];
            } else {
                [player setRepeatingContext:YES];
            }
            break;
        case SGGestureLike:   // perform's, before either player
            break;
    }
}

void SGGesturePerform(SGGestureAction action, BOOL tell) {
    // Needs no player, and is answered only when something was liked: an episode or an ad gets nothing.
    if (action == SGGestureLike) {
        if (SGLikePlayingTrack() && tell && sg_observer) sg_observer(action);
        return;
    }
    SPTNowPlayingPlaybackControllerImplementation *player = sg_player;
    id<SPTPlayer> core = player ? nil : SGPlayer();
    SPTPlayerState *state = core ? SGPlayerState() : nil;
    if (!player && !state) return;
    if (action != SGGestureNothing && tell && sg_observer) sg_observer(action);
    if (!player) {
        performOnPlayer(action, core, state);
        return;
    }
    switch (action) {
        case SGGestureNothing:
            break;
        case SGGestureSeekBack:
            if (player.seekingAllowed) [player seekBackwardBySeconds:SGGestureStep()];
            break;
        case SGGestureSeekForward:
            if (player.seekingAllowed) [player seekForwardBySeconds:SGGestureStep()];
            break;
        case SGGesturePlayPause:
            if (player.isPaused ? !player.disallowResuming : !player.disallowPausing) {
                [player setPaused:!player.isPaused];
            }
            break;
        case SGGestureNextTrack:
            if (player.canSkipNext) [player skipToNextWhileDragging:NO];
            break;
        case SGGesturePreviousTrack:
            [player skipToPreviousWhileDragging:NO];
            break;
        case SGGestureShuffle:
            [player setGlobalShuffleMode:!player.isShuffling];
            break;
        case SGGestureRepeat:
            [player toggleRepeatMode];
            break;
        case SGGestureLike:
            break;
    }
}

#pragma mark - the recognizer

@interface SGGestureTarget : NSObject <UIGestureRecognizerDelegate>
@end

@implementation SGGestureTarget

// The recognizer outlives the switch: it stays on the player once attached. Given no touch while the switch is
// off, it takes no double tap and holds no single tap back. Two quick taps on a button are the button's where the host
// has some: a player style (Redesigned/Theme/). Spotify's cover list has none, and the cover in it (CoverArtTiltView) is
// itself a UIControl.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)tap shouldReceiveTouch:(UITouch *)touch {
    return SGFlag(SGKeyGestures, NO) && ([tap.view isKindOfClass:UICollectionView.class] || ![touch.view isKindOfClass:UIControl.class]);
}

- (void)doubleTapped:(UITapGestureRecognizer *)tap {
    // The host is the queue scrolled sideways, so a tap lands in content coordinates a few million
    // points out; its bounds origin is that scroll, and taking it off gives the point on screen.
    UIView *host = tap.view;
    CGRect visible = host.bounds;
    CGPoint point = [tap locationInView:host];
    point.x -= visible.origin.x;
    point.y -= visible.origin.y;
    NSInteger cell = SGGestureCellAt(point, visible.size);
    NSArray<NSNumber *> *zones = SGGestureZones();
    if (cell < 0 || cell >= (NSInteger)zones.count) return;
    SGGesturePerform((SGGestureAction)zones[(NSUInteger)cell].integerValue, YES);
}

@end

static SGGestureTarget *target(void) {
    static SGGestureTarget *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SGGestureTarget new]; });
    return shared;
}

// Spotify's own single tap on the player scrolls it to the cards below, and would fire on the first
// of a pair as well; every one above the artwork is asked to wait for the double tap to miss.
static void yieldSingleTaps(UIView *host, UITapGestureRecognizer *tap) {
    for (UIView *view = host; view; view = view.superview) {
        for (UIGestureRecognizer *other in view.gestureRecognizers) {
            if (other == tap || ![other isKindOfClass:UITapGestureRecognizer.class]) continue;
            if (((UITapGestureRecognizer *)other).numberOfTapsRequired != 1) continue;
            [other requireGestureRecognizerToFail:tap];
        }
    }
}

static char kTapKey, kSeenKey;

// Spotify adds its own recognizers as the player's controllers load, which is not ordered against
// this hook: the count of what stands above the artwork is watched so a later one still yields.
static NSUInteger tapsAbove(UIView *host) {
    NSUInteger count = 0;
    for (UIView *view = host; view; view = view.superview) count += view.gestureRecognizers.count;
    return count;
}

void SGGestureAttach(UIView *host) {
    if (!host || !SGFlag(SGKeyGestures, NO)) return;
    UITapGestureRecognizer *tap = objc_getAssociatedObject(host, &kTapKey);
    if (!tap) {
        tap = [[UITapGestureRecognizer alloc] initWithTarget:target() action:@selector(doubleTapped:)];
        tap.numberOfTapsRequired = 2;
        tap.delegate = target();
        [host addGestureRecognizer:tap];
        objc_setAssociatedObject(host, &kTapKey, tap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSNumber *seen = objc_getAssociatedObject(host, &kSeenKey);
    NSUInteger now = tapsAbove(host);
    if (seen.unsignedIntegerValue == now) return;
    objc_setAssociatedObject(host, &kSeenKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    yieldSingleTaps(host, tap);
}

#pragma mark - hooks

%hook SPTNowPlayingPlaybackControllerImplementation
- (id)initWithPlayer:(id)player testManager:(id)manager inStreamClient:(id)client {
    id controller = %orig;
    sg_player = controller;
    return controller;
}
%end
