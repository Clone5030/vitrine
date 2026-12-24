// The double tap and the hold on the tabs and the now playing bar: the recognizers, what an action does, and the now
// playing bar's own hookup, the same under both looks. The tabs' are each look's (Native/Navbar/TabBarHooks.x,
// Redesigned/Navbar/TabBar.x and TabBarLegacy.x).
//
// The now playing bar answers a tap and a hold of its own, both on its controller: -didPerformTap opens the player and
// -didPerformLongPress: drags the bar to another size (9.1.78, 9.1.88, 9.1.90). The tap is held back there while it
// may be the first of two, and Spotify's hold waits for ours to fail, so ours wins while it is set.
#import "Core/SGCore.h"
#import "Gestures.h"
#import "TapActions.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Navigation/BarTabs.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Navigation/TabItems.h"
#import "Shared/VitrineDJ/VitrineDJ.h"

static void (^sg_openLyrics)(void);

void SGTapSetLyricsOpener(void (^open)(void)) {
    sg_openLyrics = [open copy];
}

#pragma mark - what an action does

// Browse's search button, which opens the search page with the keyboard up (trees/search.txt).
static UIView *searchField(UIWindow *window) {
    return SGFirstView(window, ^BOOL(UIView *view) {
        return [view.accessibilityIdentifier isEqualToString:@"SearchHeaderFind.SearchBar"];
    });
}

// The first visit to Search builds its page after the tap, so the button is looked for ten times a second, for two seconds.
static void tapSearchField(__weak UIWindow *window, NSUInteger tries) {
    UIView *field = searchField(window);
    if (field) forwardTap(field);
    else if (tries) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        tapSearchField(window, tries - 1);
    });
}

static void openSearch(void) {
    if (SGBarTabOpen) {
        UIWindow *window = SGTopController().view.window;
        if (searchField(window) || SGBarTabOpen(@"tab:search")) tapSearchField(window, 20);
        else SGOpenSpotifyURI([NSURL URLWithString:@"spotify:search"]);   // hidden on the bar: its page alone
        return;
    }
    UIView *tab = SGBarTab(@"tab:search");
    if (!tab) return;
    if (!isActive(tab) || !searchField(tab.window)) forwardTap(tab);
    tapSearchField(tab.window, 20);
}

void SGTapPerform(NSString *place, SGTapKind kind) {
    NSInteger action = SGTapActionOf(place, kind);
    SGLog(@"taps: %@ on %@: %@", kind == SGTapDouble ? @"double tap" : @"hold", place, SGTapActionName(action));
    switch (action) {
        case SGTapSearch: openSearch(); break;
        case SGTapQueue: SGOpenSpotifyURI([NSURL URLWithString:@"spotify:now-playing:queue"]); break;
        case SGTapDJ: SGVitrineDJStart(nil); break;
        case SGTapLyrics: if (sg_openLyrics) sg_openLyrics(); break;
        // A hold has had its own tap of the Taptic Engine.
        default: SGGesturePerform((SGGestureAction)action, kind == SGTapDouble); break;
    }
}

void SGTapHeld(NSString *place) {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    SGTapPerform(place, SGTapHold);
}

#pragma mark - the recognizers

static char kPlaceKey, kHoldKey, kDoubleKey, kYieldsKey, kSpokenKey, kElementKey;

@interface SGTapTarget : NSObject <UIGestureRecognizerDelegate>
@end

@implementation SGTapTarget

// The recognizers stay on once attached. Given no touch while nothing is set, they hold no tap back. The now playing
// bar's buttons keep their holds.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    NSString *place = objc_getAssociatedObject(recognizer.view, &kPlaceKey);
    if ([place isEqualToString:SGTapNowPlayingBar] && [touch.view isKindOfClass:UIControl.class]) return NO;
    SGTapKind kind = [recognizer isKindOfClass:UITapGestureRecognizer.class] ? SGTapDouble : SGTapHold;
    return SGTapActionOf(place, kind) != SGGestureNothing;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return [recognizer isKindOfClass:UILongPressGestureRecognizer.class] && [other isKindOfClass:UILongPressGestureRecognizer.class]
        && SGTapActionOf(objc_getAssociatedObject(recognizer.view, &kPlaceKey), SGTapHold) != SGGestureNothing;
}

- (void)held:(UILongPressGestureRecognizer *)hold {
    if (hold.state == UIGestureRecognizerStateBegan) SGTapHeld(objc_getAssociatedObject(hold.view, &kPlaceKey));
}

- (void)tappedTwice:(UITapGestureRecognizer *)tap {
    SGTapPerform(objc_getAssociatedObject(tap.view, &kPlaceKey), SGTapDouble);
}

@end

static SGTapTarget *target(void) {
    static SGTapTarget *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [SGTapTarget new]; });
    return shared;
}

static void attach(UIView *view, UIGestureRecognizer *recognizer, const void *key) {
    recognizer.delegate = target();
    [view addGestureRecognizer:recognizer];
    objc_setAssociatedObject(view, key, recognizer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Spotify's own tap on the item fires on the first of a pair as well, so it waits for the double tap to fail.
static void yieldSingleTaps(UIView *item, UITapGestureRecognizer *twice) {
    SGForEachView(item, ^(UIView *view) {
        for (UIGestureRecognizer *tap in view.gestureRecognizers) {
            if (tap == twice || ![tap isKindOfClass:UITapGestureRecognizer.class] || objc_getAssociatedObject(tap, &kYieldsKey)) continue;
            [tap requireGestureRecognizerToFail:twice];
            objc_setAssociatedObject(tap, &kYieldsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    });
}

void SGTapForgetIn(UIView *view) {
    SGTapForget(objc_getAssociatedObject(view, &kPlaceKey));
    SGForEachView(view, ^(UIView *inside) {
        for (UIGestureRecognizer *tap in inside.gestureRecognizers) {
            if (!tap.enabled || !objc_getAssociatedObject(tap, &kYieldsKey)) continue;
            tap.enabled = NO;   // which ends the wait
            tap.enabled = YES;
        }
    });
}

static void attachHold(UIView *view, NSString *place) {
    if (!SGTapActionOf(place, SGTapHold) || objc_getAssociatedObject(view, &kHoldKey)) return;
    attach(view, [[UILongPressGestureRecognizer alloc] initWithTarget:target() action:@selector(held:)], &kHoldKey);
}

void SGTapAttach(UIView *view, NSString *place) {
    objc_setAssociatedObject(view, &kPlaceKey, place, OBJC_ASSOCIATION_COPY_NONATOMIC);
    attachHold(view, place);
    if (SGTapActionOf(place, SGTapDouble) && ![view isKindOfClass:UIControl.class]) {
        if (!objc_getAssociatedObject(view, &kDoubleKey)) {
            UITapGestureRecognizer *twice = [[UITapGestureRecognizer alloc] initWithTarget:target() action:@selector(tappedTwice:)];
            twice.numberOfTapsRequired = 2;
            attach(view, twice, &kDoubleKey);
        }
        yieldSingleTaps(view, objc_getAssociatedObject(view, &kDoubleKey));
    }
}

#pragma mark - VoiceOver

@interface SGTapVoiceAction : UIAccessibilityCustomAction
@end
@implementation SGTapVoiceAction
@end

// VoiceOver keeps the double tap and the hold for itself, so what they do is on the element's list of actions.
void SGTapSpeak(UIView *view, NSString *place) {
    NSMutableArray<NSNumber *> *kinds = [NSMutableArray array];
    for (NSNumber *kind in @[@(SGTapDouble), @(SGTapHold)]) {
        if (SGTapActionOf(place, (SGTapKind)kind.integerValue)) [kinds addObject:kind];
    }
    if (kinds.count == 2 && SGTapActionOf(place, SGTapDouble) == SGTapActionOf(place, SGTapHold)) [kinds removeLastObject];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSNumber *kind in kinds) [names addObject:SGL(SGTapActionName(SGTapActionOf(place, (SGTapKind)kind.integerValue)))];
    NSString *spoken = names.count ? [NSString stringWithFormat:@"%@ %@ %@", place, [kinds componentsJoinedByString:@" "], [names componentsJoinedByString:@", "]] : nil;
    NSString *before = objc_getAssociatedObject(view, &kSpokenKey);
    if (before == spoken || [before isEqualToString:spoken]) return;
    objc_setAssociatedObject(view, &kSpokenKey, spoken, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSMutableArray<UIAccessibilityCustomAction *> *actions = [NSMutableArray array];
    for (UIAccessibilityCustomAction *action in view.accessibilityCustomActions) {
        if (![action isKindOfClass:SGTapVoiceAction.class]) [actions addObject:action];
    }
    [kinds enumerateObjectsUsingBlock:^(NSNumber *kind, NSUInteger i, BOOL *stop) {
        [actions addObject:[[SGTapVoiceAction alloc] initWithName:names[i] actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
            SGTapPerform(place, (SGTapKind)kind.integerValue);
            return YES;
        }]];
    }];
    view.accessibilityCustomActions = actions;
}

void SGTapSpeakIn(UIView *view, NSString *place) {
    UIView *element = objc_getAssociatedObject(view, &kElementKey);
    if (!element && !objc_getAssociatedObject(view, &kSpokenKey) && !SGTapActionOf(place, SGTapDouble) && !SGTapActionOf(place, SGTapHold)) return;
    if (![element isDescendantOfView:view]) {
        element = SGFirstView(view, ^BOOL(UIView *v) {
            return v.isAccessibilityElement && (v == view || ![v isKindOfClass:UIControl.class]);
        }) ?: view;
        if (element != view) objc_setAssociatedObject(view, &kElementKey, element, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SGTapSpeak(element, place);
}

#pragma mark - the now playing bar

static __weak UIView *sg_nowPlayingBar;

void SGTapActionsChanged(void) {
    [sg_nowPlayingBar setNeedsLayout];
}

%hook _TtC18NowPlaying_BarImpl27NowPlayingBarViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *view = ((UIViewController *)self).view;
    sg_nowPlayingBar = view;
    objc_setAssociatedObject(view, &kPlaceKey, SGTapNowPlayingBar, OBJC_ASSOCIATION_COPY_NONATOMIC);
    attachHold(view, SGTapNowPlayingBar);
    SGTapSpeakIn(view, SGTapNowPlayingBar);
}

- (void)didPerformTap {
    if (SGTapWaits(SGTapNowPlayingBar, ^{ %orig; }, nil)) return;
    %orig;
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC18NowPlaying_BarImpl27NowPlayingBarViewController"]);
}
