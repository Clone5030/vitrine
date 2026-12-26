// The tab list, icons, names, color and taps of the Tab bar page on the bar Spotify 9.2.10 has on an iPhone Duo. There the
// container is a UITabBarController with UIKit's own bar, which stands at the side of the screen or at its foot, so nothing is
// drawn over it: the mod's choices go into the controller's tabs. Spotify answers a tap by the tab, not by its place, so the
// order is free. A tab of the mod's own is never selected: its tap opens the link, and Spotify's tab stays lit.
//
// Read on 9.2.10 (iOS 27.1 simulator, 2026-12-24): the tabs' identifiers are spotify:home, spotify:find, spotify:collection
// and spotify:internal:playlist-creation-container, and Create is the controller's prominent tab, which UIKit sets apart.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Navbar.h"
#import "Redesigned/Kit/SGRTokens.h"
#import "Settings/SGPage.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Navigation/BarTabs.h"
#import "Shared/Navigation/StartPage.h"
#import "Shared/Navigation/StockTabs.h"
#import "Shared/Haptics/Haptics.h"
#import "TabBarColor.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <objc/message.h>

// UITab is iOS 18's, and so is Spotify's container: nothing here runs without that class. What is newer is asked for.
#pragma clang diagnostic ignored "-Wunguarded-availability-new"

// UIKit from iOS 26.1 and 27.0 on, declared here because the iOS 26 SDK, which GitHub builds the mod with, has neither.
@interface UITab (SGRNewerUIKit)
@property (nonatomic, strong, nullable) UIImage *selectedImage;
@end

@interface UITabBarController (SGRNewerUIKit)
@property (nonatomic, copy, nullable) NSString *prominentTabIdentifier;
@end

@interface _TtC23NavigationUI_TabBarImpl21NativeTabBarContainer : UITabBarController <UITabBarControllerDelegate>
@end
typedef _TtC23NavigationUI_TabBarImpl21NativeTabBarContainer SGRNativeTabBarContainer;

static __weak SGRNativeTabBarContainer *sg_container;
static NSArray<UITab *> *sg_stockTabs;                       // Spotify's, in Spotify's order
static NSMutableDictionary<NSString *, UITab *> *sg_ownTabs; // the mod's own, by entry
static NSString *sg_stockProminent;
static BOOL sg_started, sg_applying, sg_leaving;

static char kIdentKey, kTitleKey, kImageKey, kSelectedImageKey, kEntryKey, kHoldKey, kGlassKey, kGlassTintKey;

BOOL SGRSystemTabBarOn(void) {
    return sg_container != nil;
}

// Spotify makes the bar again for another login: nothing of the last one's holds for it.
static void adopt(SGRNativeTabBarContainer *container) {
    if (container == sg_container) return;
    sg_container = container;
    sg_stockTabs = nil;
    sg_ownTabs = nil;
    sg_stockProminent = nil;
    sg_started = sg_leaving = NO;
}

#pragma mark - the tabs

// UIKit's button of a tab on the bar; nil while the bar has none for it.
static UIView *buttonOf(UITab *tab) {
    SEL linked = NSSelectorFromString(@"_linkedTabBarItem");
    if (![tab respondsToSelector:linked]) return nil;
    id button = [((id (*)(id, SEL))objc_msgSend)(tab, linked) valueForKey:@"view"];
    return [button isKindOfClass:UIView.class] ? button : nil;
}

static NSString *identOf(UITab *tab) {
    return objc_getAssociatedObject(tab, &kIdentKey);
}

// Whether the app can stand on the tab. The mod's own open a link, and Create a menu.
static BOOL hasPage(UITab *tab) {
    return [sg_stockTabs containsObject:tab] && ![identOf(tab) isEqualToString:@"tab:create"];
}

static UITab *firstPage(NSArray<UITab *> *tabs) {
    for (UITab *tab in tabs) if (hasPage(tab)) return tab;
    return nil;
}

static UITab *stockTab(NSString *ident) {
    for (UITab *tab in sg_stockTabs) if ([identOf(tab) isEqualToString:ident]) return tab;
    return nil;
}

// What Spotify gave its tabs, before any of it is replaced below.
static void rememberStock(NSArray<UITab *> *tabs) {
    sg_stockTabs = [tabs copy];
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    for (UITab *tab in tabs) {
        if (!identOf(tab)) {
            objc_setAssociatedObject(tab, &kIdentKey, SGStockTabOnBar(tab.title), OBJC_ASSOCIATION_COPY_NONATOMIC);
            objc_setAssociatedObject(tab, &kTitleKey, tab.title, OBJC_ASSOCIATION_COPY_NONATOMIC);
            objc_setAssociatedObject(tab, &kImageKey, [tab.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (@available(iOS 26.1, *))
                objc_setAssociatedObject(tab, &kSelectedImageKey, [tab.selectedImage imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [order addObject:identOf(tab)];
    }
    if (order.count && ![order isEqualToArray:SGRNavbarStock()]) SGRSetNavbarStock(order);
}

UIImage *SGRSystemTabGlyph(NSString *ident, BOOL active) {
    UITab *tab = stockTab(ident);
    if (!tab) return nil;
    return SGRAppleTabGlyph(ident, active) ?: (active ? objc_getAssociatedObject(tab, &kSelectedImageKey) : nil) ?: objc_getAssociatedObject(tab, &kImageKey);
}

static UIImage *colored(UIImage *glyph, UIColor *color) {
    return [glyph imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static void dress(UITab *tab, NSString *name, NSDictionary *entry) {
    BOOL bare = SGHidden(SGRKeyNavbarHideLabels);
    tab.title = bare ? @"" : name;
    tab.accessibilityLabel = bare ? name : nil;
    // In their colors already: at the side of the screen UIKit gives the open tab no tint.
    UIColor *ink = SGRTabBarInk();
    tab.image = colored(SGRNavbarGlyph(entry, NO), ink ?: UIColor.whiteColor);
    if (@available(iOS 26.1, *)) tab.selectedImage = colored(SGRNavbarGlyph(entry, YES), ink ?: SGRAccent());
}

static UITab *ownTab(NSDictionary *entry) {
    NSString *ident = entry[SGRNavbarID];
    if (!sg_ownTabs) sg_ownTabs = [NSMutableDictionary dictionary];
    UITab *tab = sg_ownTabs[ident];
    if (!tab) {
        tab = [[UITab alloc] initWithTitle:@"" image:nil identifier:ident viewControllerProvider:^UIViewController *(UITab *made) { return [UIViewController new]; }];
        objc_setAssociatedObject(tab, &kIdentKey, ident, OBJC_ASSOCIATION_COPY_NONATOMIC);
        sg_ownTabs[ident] = tab;
    }
    objc_setAssociatedObject(tab, &kEntryKey, entry, OBJC_ASSOCIATION_COPY_NONATOMIC);
    dress(tab, SGRNavbarShownTitle(entry), entry);
    return tab;
}

// The tabs of the page's lists, as Navbar.x composes the phone's row. A hidden tab is left out: UIKit shows one marked hidden
// all the same (iOS 27.1). `open` stays while it is the open tab, with the page the user hides it from: it goes when another
// is opened (sg_leaving). `prominent` is the split tab, UIKit's one place apart from the others.
static NSArray<UITab *> *composedTabs(UITab *open, NSString **prominent) {
    NSMutableOrderedSet<UITab *> *tabs = [NSMutableOrderedSet orderedSet];
    BOOL custom = SGEnabled(SGRKeyNavbar);
    NSDictionary *split = custom ? SGRNavbarSplitShown().lastObject : nil;
    NSMutableDictionary<NSString *, NSDictionary *> *entries = [NSMutableDictionary dictionary];
    if (custom) for (NSDictionary *entry in SGRNavbarLayout()) {
        NSString *ident = entry[SGRNavbarID];
        if (![ident isKindOfClass:NSString.class] || entries[ident]) continue;
        entries[ident] = entry;
        UITab *tab = entry[SGRNavbarURI] ? ([entry[SGRNavbarHidden] boolValue] ? nil : ownTab(entry)) : stockTab(ident);
        if (tab) [tabs addObject:tab];
    }
    [tabs addObjectsFromArray:sg_stockTabs];
    UITab *apart = split ? (split[SGRNavbarURI] ? ownTab(split) : stockTab(split[SGRNavbarID])) : nil;
    if (apart) {
        [tabs removeObject:apart];
        [tabs addObject:apart];
    }
    // Spotify sets Create apart for the Duo. On another iPhone only the page's split tab stands apart, as on the mod's own bar.
    *prominent = apart ? apart.identifier : SGRUIKitTabBarOn() ? nil : sg_stockProminent;
    // One of Spotify's pages stays, hidden or not: without it the app would have nothing to start on.
    UITab *kept = apart && hasPage(apart) ? apart : nil;
    if (!kept) for (UITab *tab in tabs) if (hasPage(tab) && ![entries[identOf(tab)][SGRNavbarHidden] boolValue]) kept = kept ?: tab;
    if (!kept) kept = firstPage(tabs.array);
    for (UITab *tab in sg_stockTabs) {
        NSDictionary *entry = entries[identOf(tab)] ?: @{SGRNavbarID: identOf(tab)};
        if (tab != kept && tab != apart && [entry[SGRNavbarHidden] boolValue]) {
            if (tab == open) sg_leaving = YES;
            else [tabs removeObject:tab];
        }
        dress(tab, entry[SGRNavbarCustomTitle] ?: objc_getAssociatedObject(tab, &kTitleKey), entry);
    }
    return tabs.array;
}

// At the side of the screen UIKit takes up a tab that comes or goes at once, but the same tabs in a new order only at the
// change after (iOS 27.1). So for a new order alone one tab goes first. The flush lays the bar out without it: with both
// changes in one pass two buttons ended up in one place.
static void putTabs(UITabBarController *container, NSArray<UITab *> *tabs) {
    NSArray<UITab *> *now = container.tabs;
    if ([now isEqualToArray:tabs]) return;
    if (container.viewIfLoaded.window && [[NSSet setWithArray:now] isEqualToSet:[NSSet setWithArray:tabs]]) {
        NSMutableArray<UITab *> *fewer = [tabs mutableCopy];
        [fewer removeObjectAtIndex:tabs.firstObject == container.selectedTab ? 1 : 0];
        container.tabs = fewer;
        [CATransaction flush];
    }
    container.tabs = tabs;
}

void SGRRefreshSystemTabBar(void) {
    SGRNativeTabBarContainer *container = sg_container;
    if (!container || !sg_stockTabs) return;
    NSString *prominent = nil;
    sg_leaving = NO;
    // Before the first of these the app has no page yet, and starts on the first page that is shown.
    NSArray<UITab *> *tabs = composedTabs(sg_started ? container.selectedTab : nil, &prominent);
    sg_started = YES;
    sg_applying = YES;
    putTabs(container, tabs);
    UITab *open = container.selectedTab;
    if (!open || !hasPage(open) || ![tabs containsObject:open]) container.selectedTab = firstPage(tabs);
    if (@available(iOS 27.0, *)) if (prominent != container.prominentTabIdentifier && ![prominent isEqualToString:container.prominentTabIdentifier]) container.prominentTabIdentifier = prominent;
    sg_applying = NO;
    [container.view setNeedsLayout];
}

#pragma mark - taps

// A tap UIKit was not let answer: Spotify is asked and told as for a finger's, and the open tab goes back to its first page.
static void openStockTab(SGRNativeTabBarContainer *container, UITab *tab) {
    UITab *was = container.selectedTab;
    if (tab == was) {
        UIViewController *root = tab.viewController;
        if ([root isKindOfClass:UINavigationController.class]) [(UINavigationController *)root popToRootViewControllerAnimated:YES];
        return;
    }
    sg_applying = YES;
    BOOL opens = [container tabBarController:container shouldSelectTab:tab];
    sg_applying = NO;
    if (!opens) return;
    container.selectedTab = tab;
    [container tabBarController:container didSelectTab:tab previousTab:was];
}

static void openTab(SGRNativeTabBarContainer *container, UITab *tab, BOOL tapped) {
    // Create opens a menu, not a tab.
    if (tapped && tab != container.selectedTab && ![identOf(tab) isEqualToString:@"tab:create"]) SGPlayTabFeedback();
    NSDictionary *entry = objc_getAssociatedObject(tab, &kEntryKey);
    if (entry) SGRNavbarOpenEntry(entry);
    else openStockTab(container, tab);
}

static UITab *tabAt(SGRNativeTabBarContainer *container, UIGestureRecognizer *touch) {
    for (UITab *tab in container.tabs) {
        UIView *button = buttonOf(tab);
        if (button.window && [button pointInside:[touch locationInView:button] withEvent:nil]) return tab;
    }
    return nil;
}

@interface SGRSystemTabHold : UILongPressGestureRecognizer <UIGestureRecognizerDelegate>
@end

// The finger of the last hold. The bar picks the tab under it as it lifts, which is not a tap. The finger is asked and not the
// recognizer: UIKit can drop the button, and the hold with it, as the page of the hold opens.
static UITouch *sg_finger;

static BOOL holding(void) {
    if (!sg_finger) return NO;
    BOOL lifted = sg_finger.phase == UITouchPhaseEnded || sg_finger.phase == UITouchPhaseCancelled;
    if (!lifted || NSProcessInfo.processInfo.systemUptime - sg_finger.timestamp < 0.3) return YES;
    sg_finger = nil;
    return NO;
}

@implementation SGRSystemTabHold {
    __weak UITouch *_finger;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    _finger = touches.anyObject;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    NSString *ident = sg_container ? identOf(tabAt(sg_container, recognizer)) : nil;
    return ident && ([ident isEqualToString:@"tab:home"] || SGTapActionOf(ident, SGTapHold));
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (void)held {
    if (self.state != UIGestureRecognizerStateBegan) return;
    sg_finger = _finger;
    NSString *ident = identOf(tabAt(sg_container, self));
    if ([ident isEqualToString:@"tab:home"]) SGOpenModSettings(sg_container.selectedViewController.view);
    else SGTapHeld(ident);
}

@end

static void addHold(UIView *button) {
    if (objc_getAssociatedObject(button, &kHoldKey)) return;
    SGRSystemTabHold *hold = [SGRSystemTabHold new];
    hold.delegate = hold;
    [hold addTarget:hold action:@selector(held)];
    [button addGestureRecognizer:hold];
    objc_setAssociatedObject(button, &kHoldKey, hold, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The glass a button stands on, the split tab's its own.
static UIView *platterOf(UIView *button) {
    UIView *platter = button.superview;
    while (platter && !SGClassNamed(platter.class, @"PlatterView")) platter = platter.superview;
    while (platter && SGClassNamed(platter.superview.class, @"PlatterView")) platter = platter.superview;
    return platter;
}

static void setStyle(UIView *view, UIUserInterfaceStyle style) {
    if (view && view.overrideUserInterfaceStyle != style) view.overrideUserInterfaceStyle = style;
}

// The color of the page on every glass of the bar. At the side of the screen the split tab's button is clear, over glass of the
// system's toolbar: it gets the glass of the other tabs there, or its icon would be black on black.
static void colorPlatters(UITabBarController *container) {
    SEL get = NSSelectorFromString(@"_background"), set = NSSelectorFromString(@"_setBackground:");
    NSMutableArray<UIView *> *clear = [NSMutableArray array];
    id glass = nil;
    for (UITab *tab in container.tabs) {
        UIView *button = buttonOf(tab), *platter = platterOf(button);
        if (![platter respondsToSelector:get] || ![platter respondsToSelector:set]) continue;
        setStyle(platter, SGRTabBarStyle());
        // The names take white or black from this view's style alone, which glass sets by what is behind it.
        setStyle(button.superview, SGRTabBarStyle());
        if ([button isDescendantOfView:container.tabBar]) objc_setAssociatedObject(platter, &kGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        id own = objc_getAssociatedObject(platter, &kGlassKey) ? nil : ((id (*)(id, SEL))objc_msgSend)(platter, get);
        if (!own) {
            [clear addObject:platter];
            continue;
        }
        SGRTintTabBarPlatter(platter);
        glass = ((id (*)(id, SEL))objc_msgSend)(platter, get);
    }
    // The minimized bar's circles stand on glass of their own, with buttons that are no tab's.
    if (SGRUIKitTabBarMinimized()) for (UIView *view in container.tabBar.subviews) {
        // The split tab's circle is inside a view of its own.
        for (UIView *platter in [@[view] arrayByAddingObjectsFromArray:view.subviews]) {
            if (platter.hidden || !SGClassNamed(platter.class, @"PlatterView")) continue;
            setStyle(platter, SGRTabBarStyle());
            SGRTintTabBarPlatter(platter);
        }
    }
    if (!SGRTabBarColor() && !SGRBarTint()) glass = nil;
    UIColor *tint = [glass respondsToSelector:@selector(tintColor)] ? ((UIColor *(*)(id, SEL))objc_msgSend)(glass, @selector(tintColor)) : nil;
    __weak UITabBarController *weakContainer = container;
    SGRPlatterTinted = clear.count && glass ? ^{ [weakContainer.view setNeedsLayout]; } : nil;
    for (UIView *platter in clear) {
        // The same glass with another tint has to be set again to show it.
        UIColor *was = objc_getAssociatedObject(platter, &kGlassTintKey);
        if (glass == objc_getAssociatedObject(platter, &kGlassKey) && (tint == was || [tint isEqual:was])) continue;
        ((void (*)(id, SEL, id))objc_msgSend)(platter, set, glass);
        objc_setAssociatedObject(platter, &kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(platter, &kGlassTintKey, tint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#pragma mark - hooks

%hook _TtC23NavigationUI_TabBarImpl21NativeTabBarContainer

- (void)setTabs:(NSArray<UITab *> *)tabs {
    if (!sg_applying) {
        adopt(self);
        rememberStock(tabs);
    }
    %orig;
    if (!sg_applying && self.isViewLoaded) SGRRefreshSystemTabBar();
}

- (void)setProminentTabIdentifier:(NSString *)ident {
    if (!sg_applying) {
        adopt(self);
        sg_stockProminent = [ident copy];
    }
    %orig;
}

- (void)viewDidLoad {
    %orig;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGRMigrateNavbarNames(); });
    adopt(self);
    if (!sg_stockTabs) rememberStock(self.tabs);
    if (@available(iOS 27.0, *)) if (!sg_stockProminent) sg_stockProminent = self.prominentTabIdentifier;
    __weak SGRNativeTabBarContainer *weakSelf = self;
    SGBarTabOpen = ^BOOL(NSString *ident) {
        SGRNativeTabBarContainer *container = weakSelf;
        for (UITab *tab in container.tabs) {
            if (![identOf(tab) isEqualToString:ident]) continue;
            openTab(container, tab, NO);
            return YES;
        }
        return NO;
    };
    SGRRefreshSystemTabBar();
    SGRUIKitTabBarLoaded(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    // On every pass: Spotify sets its white again as the bar moves between the side and the foot of the screen.
    SGRInkTabBar(self.tabBar);
    self.tabBar.unselectedItemTintColor = SGRTabBarInk() ?: UIColor.whiteColor;
    NSString *apart = nil;
    if (@available(iOS 27.0, *)) apart = self.prominentTabIdentifier;
    for (UITab *tab in self.tabs) {
        UIView *button = buttonOf(tab);
        if (!button) continue;
        SGTapSpeak(button, identOf(tab));
        // UIKit leaves a name clear that was empty before (Icons only, then names). None shows at the side, nor on the split tab.
        UIView *name = SGFirstView(button, ^BOOL(UIView *v) { return SGClassNamed(v.class, @"TitleWrapperView"); });
        if (name.alpha < 1 && tab.title.length && [button isDescendantOfView:self.tabBar] && ![tab.identifier isEqualToString:apart]) name.alpha = 1;
    }
    colorPlatters(self);
    if (SGStartPagePending) SGStartPageTabsPlaced();
    SGRUIKitTabBarLaidOut();
}

- (BOOL)tabBarController:(UITabBarController *)controller shouldSelectTab:(UITab *)tab {
    if (sg_applying) return %orig;
    if (holding()) return NO;
    __weak SGRNativeTabBarContainer *weakSelf = self;
    if (SGTapWaits(identOf(tab), ^{ if (weakSelf) openTab(weakSelf, tab, YES); }, nil)) return NO;
    if (objc_getAssociatedObject(tab, &kEntryKey)) {
        openTab(self, tab, YES);
        return NO;
    }
    SGRNavbarForgetTap();
    BOOL opens = %orig;
    if (opens && tab != self.selectedTab) SGPlayTabFeedback();
    return opens;
}

- (void)tabBarController:(UITabBarController *)controller didSelectTab:(UITab *)tab previousTab:(UITab *)previous {
    %orig;
    if (sg_leaving) dispatch_async(dispatch_get_main_queue(), ^{ SGRRefreshSystemTabBar(); });
}

%end

// At the side of the screen the buttons are in the system's toolbar, not in the bar, and UIKit makes them again as it moves them.
%hook _UITabButton
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window && sg_container) addHold((UIView *)self);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    if (!NSClassFromString(@"_TtC23NavigationUI_TabBarImpl21NativeTabBarContainer")) return;
    %init;
    SGRequireClasses(@[@"_UITabButton"]);
}
