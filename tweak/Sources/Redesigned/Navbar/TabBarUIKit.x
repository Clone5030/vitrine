// Apple's tab bar on every iPhone (the Tab bar page's System tab bar, off unless set, read at launch): Spotify 9.2.10 has a
// tab bar container that is a UITabBarController, which it makes on an iPhone Duo with iOS 27 only. Here it is told to make
// it on any iPhone. TabBarSystem.x then puts the tabs of the page into it, and UIKit minimizes the bar.
//
// Read in 9.2.10's binary (sha256 f60fda16): the maker of the container (0x106066bf0) takes NativeTabBarContainer when its
// byte at 0x98 is set and iOS 27 is there. The byte is the answer of MusicApp_InfoKit's CurrentDevice.isNativeDuo, asked
// once as the maker itself is made (0x10606cbb0). Spotify asks the same in 19 other places (the player, the folded poses,
// the bar at the side), which all go on getting the true answer: only the call that stands right after the text
// "NavigationUI_TabBarImpl" in Spotify's code is told yes. Nothing of it reaches Spotify's server.
//
// UIKit also places the mini player: the controller's bottomAccessory is an empty view of the mod's, and Spotify's own bar,
// with the mod's card on it, takes that view's place. It follows from the view's layout pass, which UIKit runs inside its own
// animation, so the card moves with the bar and nothing here watches a scroll. TabBar.x's functions for the minimized bar
// (Navbar.h) hand over to the ones below.
// Threading: the %ctor and main.
#import <dlfcn.h>
#import <mach-o/getsect.h>
#import <mach-o/loader.h>
#import "Core/SGCore.h"
#import "Core/SGRebind.h"
#import "CallerText.h"
#import "Navbar.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Redesigned/Theme/AppLook.h"

#define kIsNativeDuo "$s16MusicApp_InfoKit22CurrentDeviceProvidingPAAE11isNativeDuoSbvg"

typedef __attribute__((swiftcall)) bool (*IsNativeDuo)(const void *type, const void *witness, __attribute__((swift_context)) const void *device);
static IsNativeDuo sg_isNativeDuo;
static BOOL sg_made;   // Spotify was told yes, so the container is the option's and not a Duo's own

static BOOL askedByTabBar(const void *returnAddress) {
    Dl_info image;
    unsigned long size = 0;
    if (!dladdr(returnAddress, &image)) return NO;
    const uint8_t *text = getsegmentdata(image.dli_fbase, "__TEXT", &size);
    return text && SGRCallerNames(returnAddress, text, size, "NavigationUI_TabBarImpl");
}

static __attribute__((swiftcall)) bool isNativeDuo(const void *type, const void *witness, __attribute__((swift_context)) const void *device) {
    if (sg_isNativeDuo(type, witness, device)) return true;
    if (!askedByTabBar(__builtin_return_address(0))) return false;
    SGLog(@"system tab bar: Spotify makes its UIKit container");
    sg_made = YES;
    return true;
}

BOOL SGRSystemTabBarAvailable(void) {
    // A Duo has this bar already. An app look draws the mod's own bar as something else, which it cannot do with UIKit's.
    if (@available(iOS 27.0, *)) return (sg_made || !SGRSystemTabBarOn()) && !SGRLookNow() && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone
        && NSClassFromString(@"_TtC23NavigationUI_TabBarImpl21NativeTabBarContainer") != nil;
    return NO;
}

BOOL SGRUIKitTabBarOn(void) {
    return sg_made;
}

#pragma mark - the mini player's place

static void follow(void);

API_AVAILABLE(ios(26.0))
@interface SGRAccessoryPlace : UIView
@end

static __weak UIView *sg_place;
static __weak UITabBarController *sg_uikitContainer;
static CGRect sg_placed;       // the place in its window as the card last followed it
static BOOL sg_wasMinimized;
static CGFloat sg_placeEdge;   // how far the place stands from the window's side above the bar

@implementation SGRAccessoryPlace

- (void)layoutSubviews {
    [super layoutSubviews];
    follow();
}

// The card brings its own glass, which leaves with it as the player opens. UIKit's would stay behind, empty.
- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    self.superview.alpha = 0;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) follow();
}

// The card is not in here: its touches are its own, wherever it stands.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return NO;
}

@end

static void follow(void) {
    UIView *place = sg_place;
    sg_placed = [place convertRect:place.bounds toView:nil];
    if (!SGRUIKitTabBarMinimized()) sg_placeEdge = CGRectGetMinX(sg_placed);
    SGRNowPlayingBarFollowTabBar();
    if (SGRUIKitTabBarMinimized() == sg_wasMinimized) return;
    sg_wasMinimized = !sg_wasMinimized;
    [sg_uikitContainer.view setNeedsLayout];   // UIKit gives the bar new glass, which has to get the color again
}

// UIKit does not lay the place out where only a view above it moves, as Spotify's Offline message comes in under the bar.
void SGRUIKitTabBarLaidOut(void) {
    UIView *place = sg_place;
    if (place.window && !CGRectEqualToRect([place convertRect:place.bounds toView:nil], sg_placed)) follow();
}

BOOL SGRUIKitTabBarMinimized(void) {
    if (@available(iOS 26.0, *)) return sg_place.window && sg_place.traitCollection.tabAccessoryEnvironment == UITabAccessoryEnvironmentInline;
    return NO;
}

CGRect SGRUIKitAccessoryFrame(UIView *host) {
    UIView *place = sg_place;
    return host && place.window && place.window == host.window && place.bounds.size.width > 0 ? [host convertRect:place.bounds fromView:place] : CGRectNull;
}

CGRect SGRUIKitMinimizedRow(UIView *host) {
    CGRect place = SGRUIKitTabBarMinimized() ? SGRUIKitAccessoryFrame(host) : CGRectNull;
    if (CGRectIsNull(place)) return place;
    CGRect window = [host convertRect:host.window.bounds fromView:nil];
    return CGRectMake(CGRectGetMinX(window) + sg_placeEdge, CGRectGetMinY(place), CGRectGetWidth(window) - 2 * sg_placeEdge, CGRectGetHeight(place));
}

void SGRUIKitTabBarMinimizeChanged(void) {
    if (@available(iOS 26.0, *)) sg_uikitContainer.tabBarMinimizeBehavior = SGEnabled(SGRKeyNavbarMinimize) ? UITabBarMinimizeBehaviorOnScrollDown : UITabBarMinimizeBehaviorNever;
}

void SGRUIKitTabBarLoaded(UITabBarController *container) {
    if (@available(iOS 26.0, *)) {
        if (!SGRUIKitTabBarOn()) return;
        SGRAccessoryPlace *place = [SGRAccessoryPlace new];
        sg_place = place;
        [place registerForTraitChanges:@[UITraitTabAccessoryEnvironment.class] withHandler:^(__unused id<UITraitEnvironment> view, __unused UITraitCollection *before) {
            follow();
        }];
        sg_uikitContainer = container;
        SGRUIKitTabBarMinimizeChanged();
        container.bottomAccessory = [[UITabAccessory alloc] initWithContentView:place];
    }
}

#pragma mark - the pages' room

@interface _TtC23NavigationUI_TabBarImpl21NativeTabBarContainer : UITabBarController
@end

// UIKit leaves the pages room for the bar and the accessory. Spotify leaves them room for its now playing bar too, and only
// while one is there, so the accessory's 56 pt would be there twice.
%hook _TtC23NavigationUI_TabBarImpl21NativeTabBarContainer
// As the phone turns, UIKit moves its place before Spotify moves the view the card stands in, so it is followed again after.
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    %orig;
    if (!sg_made) return;
    [coordinator animateAlongsideTransition:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) {
        [sg_place.window layoutIfNeeded];
        follow();
    } completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) { follow(); }];
}

- (UIEdgeInsets)_edgeInsetsForChildViewController:(UIViewController *)child insetsAreAbsolute:(BOOL *)absolute {
    UIEdgeInsets insets = %orig;
    if (!sg_made) return insets;
    CGFloat counted = absolute && *absolute ? 0 : self.view.safeAreaInsets.bottom;   // UIKit adds the home indicator's itself
    insets.bottom = MIN(insets.bottom, self.tabBar.bounds.size.height - counted);
    return insets;
}
%end

#pragma mark - the page's list

// UIKit minimizes the bar for the list it takes for the page's. None of Spotify's pages names one, and UIKit's guess is lost when
// a page above is closed (iOS 27.0: Home after Local Files kept the bar at its full size). So each page is told its list,
// as the list comes on the screen or gets its content.
static void nameList(UIScrollView *list) {
    UITabBarController *container = sg_uikitContainer;
    CGSize size = list.bounds.size;
    if (!list.window || size.height < 300 || list.contentSize.height <= size.height || ![list isDescendantOfView:container.viewIfLoaded]) return;
    UIViewController *page = nil;
    for (UIResponder *r = list.nextResponder; r && r != container; r = r.nextResponder) {
        if ([r isKindOfClass:UINavigationController.class]) break;
        if ([r isKindOfClass:UIViewController.class]) page = (UIViewController *)r;
    }
    UIScrollView *named = [page contentScrollViewForEdge:NSDirectionalRectEdgeBottom];
    if (!page || named == list || (named.window && named.bounds.size.height * named.bounds.size.width >= size.height * size.width)) return;
    [page setContentScrollView:list forEdge:NSDirectionalRectEdgeBottom];
}

%hook UIScrollView
- (void)didMoveToWindow {
    %orig;
    nameList(self);
}

- (void)setContentSize:(CGSize)size {
    %orig;
    nameList(self);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    // Search's field in the tab bar needs the mod's own bar, which makes room for it.
    if (!SGHidden(SGRKeySystemTabBar) || SGHidden(SGRKeyBottomSearch) || !SGRSystemTabBarAvailable()) return;
    %init;
    if (!SGRebindStrippedImport(kIsNativeDuo, (void *)isNativeDuo, (void **)&sg_isNativeDuo)) SGLog(@"system tab bar: Spotify does not ask for the Duo, its bar stays");
}
