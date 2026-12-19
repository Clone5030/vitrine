// Redesign: "Find on this page" (Liked Songs and any other playlist). It is the plain system UISearchBar
// (id=PL.SearchViewController.SearchBar), not one of Spotify's Encore fields, and its field is a flat
// _UISearchBarSearchFieldBackgroundView, bg=#767680@0.24 r=10. It becomes a glass
// capsule like the redesign's other search fields (Navbar/SearchField.x). The bar's own backing (_UISearchBarBackground,
// the grey or black strip behind the field) is drawn by nothing and Cancel, once the field is focused, is a glass
// capsule too, so the field and Cancel float over the page.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRSearchDock.h"
#import "Playlist.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/Pages/Pages.h"

static char kBoxKey, kGlassKey, kGlassDimKey, kCancelGlassKey, kCancelDimKey;

// Room Cancel's capsule takes past its button on each side.
static const CGFloat kCancelPadding = 6;

// The search field's own background view: Apple's private class, found by name since its identifier is
// nothing and its class isn't exported to link against.
static UIView *searchFieldBoxIn(UIView *bar) {
    UIView *cached = objc_getAssociatedObject(bar, &kBoxKey);
    if (cached && cached.superview) return cached;
    UIView *found = SGFirstView(bar, ^BOOL(UIView *v) {
        return SGClassNamed(v.class, @"SearchBarSearchFieldBackgroundView");
    });
    if (found) objc_setAssociatedObject(bar, &kBoxKey, found, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return found;
}

// Cancel: the bar's button outside the field (the clear and bookmark buttons are inside it). UIKit builds it when the field
// is focused, as a private UIButton subclass, so it is told by being a button the field does not hold.
static UIView *cancelIn(UIView *bar, UIView *box) {
    // The field is the box's parent (the text field holding the background, the magnifier and the clear button).
    UIView *field = box.superview != bar ? box.superview : box;
    __block UIView *found = nil;
    SGFirstView(bar, ^BOOL(UIView *v) {
        if (![v isKindOfClass:UIButton.class] || v.bounds.size.width < 1 || v.bounds.size.width > 140) return NO;
        if (field && [v isDescendantOfView:field]) return NO;
        found = v;
        return found != nil;
    });
    return found;
}

// The strip UIKit draws behind a search bar: faded out rather than hidden, which UIKit sets back.
static void clearBackdrop(UIView *bar) {
    for (UIView *sub in bar.subviews) {
        if (SGClassNamed(sub.class, @"SearchBarBackground") && sub.alpha != 0) sub.alpha = 0;
    }
}

%group SGRLegacyPlaylistFindStyle
%hook SPTSearchBar
- (void)layoutSubviews {
    %orig;
    UIView *bar = (UIView *)self;
    if (![bar.accessibilityIdentifier isEqualToString:@"PL.SearchViewController.SearchBar"]) return;
    UIView *box = searchFieldBoxIn(bar);
    UIView *lens = SGRGlassFlatBox(box, &kGlassKey, NO);
    SGRDarkenGlass(lens, &kGlassDimKey, box.bounds.size.height / 2, SGRBarDim);
    clearBackdrop(bar);
    UIView *cancel = cancelIn(bar, box);
    if (cancel && box) {
        SGRUnclipUpTo(cancel, ^BOOL(UIView *v) { return v.superview == bar.superview; });
        UIView *cancelLens = SGRGlassCapsuleInside(cancel, &kCancelGlassKey,
                                  CGSizeMake(cancel.bounds.size.width + 2 * kCancelPadding, box.bounds.size.height), NO);
        SGRDarkenGlass(cancelLens, &kCancelDimKey, box.bounds.size.height / 2, SGRBarDim);
    }
    static BOOL logged;
    if (!logged && bar.window) {
        logged = YES;
        SGLog(@"redesign playlist: find-on-page search bar %@ in glass", NSStringFromCGRect(bar.bounds));
    }
}
%end
%end

static char kDockKey, kDockBuildingKey, kSearchLeavingKey, kNativeBarStateKey, kDockCloseRequestKey, kPullHandoffKey;
static Class sg_playlistFindController, sg_liquidPlaylistFindController;

static BOOL isPlaylistFindController(UIViewController *controller) {
    return [controller isKindOfClass:sg_playlistFindController] ||
        [controller isKindOfClass:sg_liquidPlaylistFindController];
}

// Spotify resets navigation.alpha while rebuilding the bar. Keep its rendering
// and hit targets suppressed for exactly the lifetime of the relocated field,
// without asking UIKit to resize the navigation controller or its safe area.
@interface SGRPlaylistNativeBarState : NSObject
@property(nonatomic, weak) UINavigationBar *bar;
@property(nonatomic) BOOL layerHidden, interaction, accessibilityHidden;
@property(nonatomic, weak) UIView *backdrop;
@property(nonatomic, strong) CALayer *backdropOriginalMask, *backdropSuppressionMask;
@property(nonatomic) BOOL backdropLayerHidden, backdropInteraction, backdropAccessibilityHidden;
@end
@implementation SGRPlaylistNativeBarState
@end

static void restoreSearchBackdrop(SGRPlaylistNativeBarState *state) {
    UIView *blur = state.backdrop;
    if (!blur) return;
    if (blur.layer.mask == state.backdropSuppressionMask) blur.layer.mask = state.backdropOriginalMask;
    blur.layer.hidden = state.backdropLayerHidden;
    blur.userInteractionEnabled = state.backdropInteraction;
    blur.accessibilityElementsHidden = state.backdropAccessibilityHidden;
    state.backdrop = nil;
    state.backdropOriginalMask = nil;
    state.backdropSuppressionMask = nil;
}

static void hideNativeBar(UIViewController *controller, UINavigationBar *bar) {
    if (!bar || !SGRPlaylistSearchDock(controller)) return;
    SGRPlaylistNativeBarState *state = objc_getAssociatedObject(controller, &kNativeBarStateKey);
    if (!state) {
        state = [SGRPlaylistNativeBarState new];
        state.bar = bar;
        state.layerHidden = bar.layer.hidden;
        state.interaction = bar.userInteractionEnabled;
        state.accessibilityHidden = bar.accessibilityElementsHidden;
        objc_setAssociatedObject(controller, &kNativeBarStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (state.bar != bar) return;
    if (!bar.layer.hidden) bar.layer.hidden = YES;
    if (bar.userInteractionEnabled) bar.userInteractionEnabled = NO;
    if (!bar.accessibilityElementsHidden) bar.accessibilityElementsHidden = YES;

    // Spotify's blur is a sibling of SPNavigationBar, not a descendant.
    // Keep its layout intact, but suppress drawing and hit testing while the
    // relocated field is active. The mask survives a native setHidden:NO.
    UIView *blur = SGRBarBlurOf(controller.navigationController);
    if (blur != state.backdrop) {
        restoreSearchBackdrop(state);
        if (blur) {
            state.backdrop = blur;
            state.backdropOriginalMask = blur.layer.mask;
            state.backdropSuppressionMask = [CALayer layer];
            state.backdropLayerHidden = blur.layer.hidden;
            state.backdropInteraction = blur.userInteractionEnabled;
            state.backdropAccessibilityHidden = blur.accessibilityElementsHidden;
        }
    }
    if (blur) {
        if (blur.layer.mask != state.backdropSuppressionMask) blur.layer.mask = state.backdropSuppressionMask;
        if (!blur.layer.hidden) blur.layer.hidden = YES;
        if (blur.userInteractionEnabled) blur.userInteractionEnabled = NO;
        if (!blur.accessibilityElementsHidden) blur.accessibilityElementsHidden = YES;
    }
}

static void restoreNativeBar(UIViewController *controller) {
    SGRPlaylistNativeBarState *state = objc_getAssociatedObject(controller, &kNativeBarStateKey);
    if (!state) return;
    objc_setAssociatedObject(controller, &kNativeBarStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UINavigationBar *bar = state.bar;
    bar.layer.hidden = state.layerHidden;
    bar.userInteractionEnabled = state.interaction;
    bar.accessibilityElementsHidden = state.accessibilityHidden;
    restoreSearchBackdrop(state);
    SGRSyncBarBlur(controller.navigationController);
}

SGRSearchDock *SGRPlaylistSearchDock(UIViewController *controller) {
    return objc_getAssociatedObject(controller, &kDockKey);
}

// Wait until the search collection has committed its first visible layout.
// A real empty playlist/result set is allowed to settle after a bounded wait.
// Do not fade the backdrop while the old playlist is still the presented page.
static void finishPullHandoff(UIViewController *controller, UIView *preview, NSUInteger attempt) {
    if (!controller || objc_getAssociatedObject(controller, &kPullHandoffKey) != preview) return;
    if ([objc_getAssociatedObject(controller, &kSearchLeavingKey) boolValue] || !controller.viewIfLoaded.window) {
        objc_setAssociatedObject(controller, &kPullHandoffKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGRPlaylistReleasePullBackdrop(preview, NO);
        return;
    }
    UIView *page = controller.viewIfLoaded;
    UIView *list = SGRFindByIdentifier(page, @"SPTFreeTierPlaylistSearchTableView", NULL);
    BOOL ready = [list isKindOfClass:UICollectionView.class] && list.window == page.window &&
        !list.hidden && list.alpha > 0.01 && CGRectGetHeight(list.bounds) > 0 &&
        ((UICollectionView *)list).visibleCells.count > 0;
    if (ready || attempt >= 12) {
        objc_setAssociatedObject(controller, &kPullHandoffKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGRPlaylistReleasePullBackdrop(preview, YES);
        return;
    }
    __weak UIViewController *weakController = controller;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *live = weakController;
        if (live) finishPullHandoff(live, preview, attempt+1);
        else SGRPlaylistReleasePullBackdrop(preview, NO);
    });
}

static void dockPlaylistField(UIViewController *controller) {
    if (!SGHidden(SGRKeyBottomSearch)) return;
    BOOL liquid = [controller isKindOfClass:sg_liquidPlaylistFindController];
    if ([objc_getAssociatedObject(controller, &kSearchLeavingKey) boolValue] ||
        objc_getAssociatedObject(controller, &kDockBuildingKey)) return;
    if (SGRPlaylistSearchDock(controller)) {
        hideNativeBar(controller, controller.navigationController.navigationBar);
        return;
    }
    UINavigationController *stack = controller.navigationController;
    UINavigationBar *navigation = stack.navigationBar;
    UIView *title = controller.navigationItem.titleView;
    UISearchController *search = liquid ? controller.navigationItem.searchController : nil;
    if (liquid && !search && [controller.presentedViewController isKindOfClass:UISearchController.class])
        search = (UISearchController *)controller.presentedViewController;
    UIView *source = SGRFindByIdentifier(title, @"PL.SearchViewController.SearchBar", NULL);
    if (!source) source = SGRFindByIdentifier(navigation, @"PL.SearchViewController.SearchBar", NULL);
    if (!source) source = search.searchBar;
    UISearchBar *bar = [source isKindOfClass:UISearchBar.class] ? (UISearchBar *)source : nil;
    UITextField *field = bar.searchTextField;
    if ([source isKindOfClass:UITextField.class]) field = (UITextField *)source;
    if (!field.window || field.window != controller.viewIfLoaded.window) return;
    UIBarButtonItem *cancel = controller.navigationItem.rightBarButtonItem ?: navigation.topItem.rightBarButtonItem;
    BOOL canCancelBar = [bar.delegate respondsToSelector:@selector(searchBarCancelButtonClicked:)];
    if (!cancel.action && !canCancelBar && stack.topViewController != controller) return;
    __weak UIViewController *weakController = controller;
    __weak UIBarButtonItem *nativeCancel = cancel;
    __weak UISearchBar *nativeBar = bar;
    __weak UISearchController *nativeSearch = search;
    UIWindow *window = field.window;
    UIView *preview = SGRPlaylistPendingPullPreview(window);
    if (preview) {
        SGRPlaylistHoldPullBackdrop(preview, YES);
        objc_setAssociatedObject(controller, &kPullHandoffKey, preview, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // UIKit can lay out the search page again while the field is being moved.
    objc_setAssociatedObject(controller, &kDockBuildingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGRSearchDock *dock = [SGRSearchDock showField:field close:^{
        UIViewController *page = weakController;
        // Only the explicit dock X requests our non-horizontal exit. Leave
        // interactive back and native navigation on the stock path.
        if (page) {
            objc_setAssociatedObject(page, &kDockCloseRequestKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIViewController *live = weakController;
                if (live) objc_setAssociatedObject(live, &kDockCloseRequestKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            });
        }
        if (liquid) {
            // UIKit's Cancel only dismisses the search overlay. Close also
            // returns from the playlist's dedicated search page.
            UIViewController *overlay = page.presentedViewController;
            if (![overlay isKindOfClass:UISearchController.class]) overlay = nativeSearch;
            dispatch_block_t pop = ^{
                UIViewController *live = weakController;
                UINavigationController *nav = live.navigationController;
                if (live && nav.topViewController == live) [nav popViewControllerAnimated:YES];
            };
            if (overlay.presentingViewController) [overlay dismissViewControllerAnimated:NO completion:pop];
            else pop();
            return;
        }
        UIBarButtonItem *item = nativeCancel;
        if (item.action && [UIApplication.sharedApplication sendAction:item.action to:item.target from:item forEvent:nil]) return;
        UISearchBar *searchBar = nativeBar;
        if ([searchBar.delegate respondsToSelector:@selector(searchBarCancelButtonClicked:)]) {
            [searchBar.delegate searchBarCancelButtonClicked:searchBar];
            return;
        }
        UINavigationController *nav = page.navigationController;
        if (page && nav.topViewController == page) [nav popViewControllerAnimated:YES];
    } fromPreview:preview handoff:^{
        UIViewController *live = weakController;
        if (live) finishPullHandoff(live, preview, 0);
        else SGRPlaylistReleasePullBackdrop(preview, NO);
    }];
    objc_setAssociatedObject(controller, &kDockBuildingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!dock) {
        if (preview) {
            SGRPlaylistHoldPullBackdrop(preview, NO);
            objc_setAssociatedObject(controller, &kPullHandoffKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    SGRPlaylistConsumePullPreview(window, preview);
    objc_setAssociatedObject(controller, &kDockKey, dock, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [dock enablePlaylistKeyboardParkingForPage:controller.viewIfLoaded];
    hideNativeBar(controller, navigation);
    [controller.viewIfLoaded setNeedsLayout];
}

// The pull preview already owns the visible transition. A second native
// horizontal push is redundant and moves the playlist sideways beneath it.
// On explicit X, fade the departing list while the dock travels vertically.
static void fadeFindPage(UIViewController *page, SGRSearchDock *dock) {
    UIWindow *window = dock.window;
    UIView *view = page.viewIfLoaded;
    if (!window || view.window != window || SGRReduceMotion()) return;
    UIView *snapshot = [view snapshotViewAfterScreenUpdates:NO];
    if (!snapshot) return;
    snapshot.frame = [view convertRect:view.bounds toView:window];
    snapshot.userInteractionEnabled = NO;
    snapshot.accessibilityElementsHidden = YES;
    [window insertSubview:snapshot belowSubview:dock];
    [UIView animateWithDuration:0.28 delay:0 options:UIViewAnimationOptionCurveEaseInOut |
        UIViewAnimationOptionAllowUserInteraction animations:^{ snapshot.alpha = 0; }
        completion:^(__unused BOOL finished) { [snapshot removeFromSuperview]; }];
}

%group SGRPlaylistFindNavigation
%hook SPNavigationController
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    UINavigationController *nav = (UINavigationController *)self;
    BOOL own = isPlaylistFindController(controller) &&
        SGRPlaylistPendingPullPreview(nav.viewIfLoaded.window) != nil;
    %orig(controller, own ? NO : animated);
}
- (UIViewController *)popViewControllerAnimated:(BOOL)animated {
    UIViewController *top = ((UINavigationController *)self).topViewController;
    SGRSearchDock *dock = isPlaylistFindController(top) ? SGRPlaylistSearchDock(top) : nil;
    BOOL own = dock.window && [objc_getAssociatedObject(top, &kDockCloseRequestKey) boolValue];
    if (own) fadeFindPage(top, dock);
    return %orig(own ? NO : animated);
}
%end
%end

static void playlistFindWillDisappear(UIViewController *controller) {
    objc_setAssociatedObject(controller, &kSearchLeavingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *pending = objc_getAssociatedObject(controller, &kPullHandoffKey);
    if (pending) {
        objc_setAssociatedObject(controller, &kPullHandoffKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGRPlaylistReleasePullBackdrop(pending, NO);
    }
    SGRSearchDock *dock = objc_getAssociatedObject(controller, &kDockKey);
    if (dock) {
        [dock restoreFieldVertically];
        objc_setAssociatedObject(controller, &kDockKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

%group SGRPlaylistFindDock
%hook _TtC35ListUXPlatform_FreeTierPlaylistImpl23FTPSearchViewController
- (void)viewWillAppear:(BOOL)animated {
    objc_setAssociatedObject(self, &kSearchLeavingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}
- (void)viewDidLayoutSubviews {
    %orig;
    dockPlaylistField((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    dockPlaylistField((UIViewController *)self);
}
- (void)viewWillDisappear:(BOOL)animated {
    playlistFindWillDisappear((UIViewController *)self);
    %orig;
    // Do not expose the old field during the outgoing transition. On a
    // cancelled interactive pop, viewWillAppear and layout can dock it again.
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    restoreNativeBar((UIViewController *)self);
}
%end
%end

%group SGRLiquidPlaylistFindLifecycle
%hook SGRLiquidPlaylistFindPage
- (void)viewWillAppear:(BOOL)animated {
    objc_setAssociatedObject(self, &kSearchLeavingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}
- (void)viewWillDisappear:(BOOL)animated {
    playlistFindWillDisappear((UIViewController *)self);
    %orig;
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    restoreNativeBar((UIViewController *)self);
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    if (SGBelowiOS26()) {
        %init(SGRLegacyPlaylistFindStyle);
        SGRequireClasses(@[@"SPTSearchBar"]);
    }
    sg_playlistFindController = SGRSwiftClass(@"ListUXPlatform_FreeTierPlaylistImpl", @"FTPSearchViewController");
    if (!SGBelowiOS26())
        sg_liquidPlaylistFindController = SGRSwiftClass(@"ListUXPlatform_FreeTierPlaylistImpl", @"FTPLiquidGlassSearchViewController");
    if (sg_playlistFindController) {
        %init(SGRPlaylistFindDock, _TtC35ListUXPlatform_FreeTierPlaylistImpl23FTPSearchViewController = sg_playlistFindController);
    }
    if (sg_liquidPlaylistFindController) {
        %init(SGRLiquidPlaylistFindLifecycle, SGRLiquidPlaylistFindPage = sg_liquidPlaylistFindController);
        SGRPassController(sg_liquidPlaylistFindController, ^(UIViewController *c) { dockPlaylistField(c); });
    }
    if (sg_playlistFindController || sg_liquidPlaylistFindController) {
        if (NSClassFromString(@"SPNavigationController")) { %init(SGRPlaylistFindNavigation); }
        SGRObserveBarPasses(^(UIView *view) {
            if (![view isKindOfClass:UINavigationBar.class]) return;
            UIViewController *top = SGRNavigationOf(view).topViewController;
            if (isPlaylistFindController(top)) hideNativeBar(top, (UINavigationBar *)view);
        });
    }
}
