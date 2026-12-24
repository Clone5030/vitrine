// What drives the native look's navbar: Spotify's tab bar composed on its layout passes (Navbar.x), and
// holding Home opens Mod Settings, and the double taps and holds the user set (TapActions.h).
//
// Tree (trees/home.txt): NavigationUI_TabBarImpl.TabBarView > TabBarCompactView > UIStackView of
//   ElementContentView<TabBarItemElement>, each with an SPTEncoreIconView and an SPTEncoreLabel.
#import "Core/SGCore.h"
#import "Navbar.h"
#import "Settings/SGPage.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Navigation/BarTabs.h"
#import "Shared/Navigation/TabItems.h"

@interface SGHomeHold : UILongPressGestureRecognizer
@end

@implementation SGHomeHold
+ (void)held:(SGHomeHold *)hold {
    if (hold.state == UIGestureRecognizerStateBegan) SGOpenModSettings(hold.view);
}
@end

// On Spotify's own bar a hold that begins fails the item's tap recognizer, so Home is not tapped too.
static void holdHome(UIView *stockBar) {
    UIView *home = SGRowIn(stockBar).arrangedSubviews.firstObject;
    if (!home) return;
    for (UIGestureRecognizer *recognizer in home.gestureRecognizers) {
        if ([recognizer isKindOfClass:SGHomeHold.class]) return;
    }
    [home addGestureRecognizer:[[SGHomeHold alloc] initWithTarget:SGHomeHold.class action:@selector(held:)]];
}

// Spotify's items answer a tap recognizer that nothing of the mod's stands before, so the tap of Vibrations > Controls
// looks at what is open as the finger comes down on the bar, and again as the item's recognizer ends, after Spotify's
// own target. A tap the mod sends (forwardTap) runs the same targets with the recognizer at rest, and gets none.
@interface SGTabTouch : UIGestureRecognizer <UIGestureRecognizerDelegate>
@end

@implementation SGTabTouch {
    SGTabTap *_tap;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    _tap = SGTabTapBegan(self.view);
    // A tap still waiting on another tab would open that one over this.
    UIView *touched = nil;
    NSArray<UIView *> *items = SGTapAnySet() ? SGRowIn(self.view).arrangedSubviews : nil;
    for (UIView *item in items) if ([touches.anyObject.view isDescendantOfView:item]) touched = item;
    if (touched) for (UIView *item in items) if (item != touched) SGTapForgetIn(item);
    self.state = UIGestureRecognizerStateFailed;
}
- (void)tapped:(UITapGestureRecognizer *)item {
    if (item.state != UIGestureRecognizerStateEnded) return;
    SGTabTapDone(_tap);
    _tap = nil;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)one shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
@end

static void feelTabs(UIView *stockBar) {
    static char kTouchKey, kFeltKey;
    SGTabTouch *touch = objc_getAssociatedObject(stockBar, &kTouchKey);
    if (!touch) {
        touch = [SGTabTouch new];
        touch.delegate = touch;
        touch.cancelsTouchesInView = touch.delaysTouchesEnded = NO;
        [stockBar addGestureRecognizer:touch];
        objc_setAssociatedObject(stockBar, &kTouchKey, touch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *item in SGRowIn(stockBar).arrangedSubviews) {
        SGForEachView(item, ^(UIView *v) {
            for (UIGestureRecognizer *tap in v.gestureRecognizers) {
                if (![tap isKindOfClass:UITapGestureRecognizer.class] || ((UITapGestureRecognizer *)tap).numberOfTapsRequired != 1
                    || objc_getAssociatedObject(tap, &kFeltKey)) continue;
                [tap addTarget:touch action:@selector(tapped:)];
                objc_setAssociatedObject(tap, &kFeltKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        });
    }
}

static void takeTaps(UIView *stockBar) {
    static BOOL took;
    if (!took && !SGTapAnySet()) return;
    took = YES;
    for (UIView *item in SGRowIn(stockBar).arrangedSubviews) {
        NSString *ident = SGBarTabID(item);
        if (!ident) continue;
        SGTapAttach(item, ident);
        SGTapSpeakIn(item, ident);
    }
}

%hook _TtC23NavigationUI_TabBarImpl10TabBarView
- (void)layoutSubviews {
    %orig;
    SGComposeTabBar((UIView *)self);
    holdHome((UIView *)self);
    takeTaps((UIView *)self);
    feelTabs((UIView *)self);
    SGLogTabBarRow((UIView *)self);
}
%end

// The bar's own pass runs before Spotify has filled the row; the items lay out as they arrive.
static void itemDidLayOut(UIView *item) {
    UIView *bar = tabBarOf(item);
    if (!bar) return;
    SGComposeTabBar(bar);
    // The stack around the icon and the label has only now moved to its place in the slot.
    SGCentreTab(item);
    holdHome(bar);
    takeTaps(bar);
    feelTabs(bar);
    SGLogTabBarRow(bar);
}

%hook _TtC23NavigationUI_TabBarImpl21TabBarItemElementView
- (void)layoutSubviews {
    %orig;
    itemDidLayOut((UIView *)self);
}
%end

%hook _TtC25CreateMenu_TabBarItemImpl24CreateMenuTabBarItemView
- (void)layoutSubviews {
    %orig;
    itemDidLayOut((UIView *)self);
}
%end

%ctor {
    if (!SGNativeUI()) return;
    %init;
    SGRequireClasses(@[
        @"_TtC23NavigationUI_TabBarImpl10TabBarView",
        @"_TtC23NavigationUI_TabBarImpl21TabBarItemElementView",
        @"_TtC25CreateMenu_TabBarItemImpl24CreateMenuTabBarItemView",
    ]);
}
