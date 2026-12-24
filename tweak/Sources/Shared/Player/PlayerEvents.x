// The player's open and close, told from the appearance callbacks of a controller inside the player,
// which UIKit sends as the presentation or the dismissal begins, whatever animates it; the transition
// coordinator says when it is over, a canceled swipe included. Spotify 9.1.78 presents the player
// through SPTBarInteractivePresentationController, never through NowPlaying_ViewPageImpl's
// Show/CloseFullscreenAnimatedTransitioning animators, whose hooks never once fired.
#import "Core/SGCore.h"
#import "PlayerEvents.h"

NSString *const SGPlayerTransitionNotification = @"spotifyglass.playerTransition";
NSString *const SGPlayerTransitionEndedNotification = @"spotifyglass.playerTransitionEnded";
static CFTimeInterval sg_transitionEnds;
static NSUInteger sg_transitionGeneration;
static BOOL sg_open;
// The transition last announced, and whether the player was open before it.
static __weak id sg_transition;
static BOOL sg_openBefore;

BOOL SGPlayerIsOpen(void) {
    return sg_open;
}

CFTimeInterval SGPlayerTransitionEnds(void) {
    return sg_transitionEnds > CACurrentMediaTime() ? sg_transitionEnds : 0;
}

static void settle(BOOL open) {
    BOOL changed = sg_open != open || sg_transitionEnds > 0;
    sg_open = open;
    sg_transitionEnds = 0;
    if (changed) [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerTransitionEndedNotification object:nil];
}

static BOOL isOnScreen(UIView *view) {
    UIWindow *window = view.window;
    return window && CGRectGetMinY([view convertRect:view.bounds toView:nil]) < CGRectGetMaxY(window.bounds);
}

static void announceTransition(UIViewController *unit, BOOL animated, BOOL opens) {
    NSUInteger generation = ++sg_transitionGeneration;
    id<UIViewControllerTransitionCoordinator> coordinator = unit.transitionCoordinator;
    // In a wide window (an iPad's) the player is part of the page, not presented, and stays in it closed, below the screen.
    // Only its own opening is animated by itself. Any other appearance is the page's: made at launch, back from under a full
    // screen page, or given the player that was full screen, at its side. Whether the player is open is told by its place then.
    if (opens && !unit.presentingViewController && (!animated || coordinator)) {
        __weak UIViewController *weakUnit = unit;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIView *view = weakUnit.viewIfLoaded;
            [view.window layoutIfNeeded];
            if (generation == sg_transitionGeneration) settle(isOnScreen(view));
        });
        return;
    }
    if (!animated || !coordinator) {
        settle(opens);
        return;
    }
    BOOL wasOpen = sg_open;
    sg_open = opens;
    // A swipe let go of is told twice in its one transition: the player disappears, then appears again. The state to go
    // back to is the one before the first of the two, or the open player counts as closed from then on.
    if (coordinator != sg_transition) {
        sg_transition = coordinator;
        sg_openBefore = wasOpen;
    }
    NSTimeInterval duration = MAX(0.1, coordinator.transitionDuration);
    sg_transitionEnds = CACurrentMediaTime() + duration;
    [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerTransitionNotification object:nil];
    [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        if (generation != sg_transitionGeneration) return;
        if (context.isCancelled) sg_open = sg_openBefore;
        sg_transitionEnds = 0;
        [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerTransitionEndedNotification object:nil];
    }];
    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"player %@ over %.2fs, by its appearance callbacks", opens ? @"opens" : @"closes", duration); });
}

%hook _TtC21NowPlaying_ScrollImpl27NPVBackgroundViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    announceTransition((UIViewController *)self, animated, YES);
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    announceTransition((UIViewController *)self, animated, NO);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC21NowPlaying_ScrollImpl27NPVBackgroundViewController"]);
}
