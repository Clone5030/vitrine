// The whole app turns with the phone (SGRKeyAppLandscape, off until switched on; an iPad's does by itself).
//
// Spotify's phone app is upright by two answers: the Info.plist's list, which the app delegate's answer for a window
// replaces (Kit/SGROrientation.h), and its root controller's own. With both open every page turns, as Spotify lays them
// all out at an iPad's width too. What stands in its own way sideways is put right where it is drawn: the headers of the
// album, artist and playlist (Kit/SGRSideways.h), Home's and the Library's titles, and the tab bar, which keeps to one row
// with the now playing card (Navbar/TabBar.x).
//
// Upright whatever the switch says: signing in, the open player (its own screen on a side is Player/PlayerLandscape.x), and
// whatever is presented over the app, apart from the kinds in turns(), which were seen to turn right. So a camera, a code
// scanner, a video, a web page and the system's own sheets keep to what they were made for.
//
// Nothing here is hooked while it is off.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGROrientation.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/Playlist/Playlist.h"
#import "Shared/Player/PlayerEvents.h"

static __weak UIViewController *sg_root;
// What puts the lists back that were on screen when the player opened. The app can turn twice under it, and behind it Spotify
// sends a scrolled playlist to its top.
static void (^sg_underPlayer)(void);
static BOOL sg_playerClosed = YES;
// Whether it has turned since. A list left gliding under the player otherwise stays where it came to rest.
static BOOL sg_turnedSince;

void SGRAppPlaceUnderPlayer(void) {
    if (sg_underPlayer && sg_turnedSince) sg_underPlayer();
}

// Of what is presented over the app: Spotify's own sheets (a menu, a picker), the system's menus, which close when the app
// turns, the system's alerts and share sheet, and the mod's pages with their popovers. Not the alert of the redesign's own
// below iOS 26 (SGRAlertScreen), which nobody has seen on its side.
static BOOL turns(UIViewController *presented) {
    if (SGClassNamed(presented.class, @"NavigationUI_SheetImpl") || SGClassNamed(presented.class, @"_UIContextMenu")) return YES;
    if ([presented isKindOfClass:UIAlertController.class] || [presented isKindOfClass:UIActivityViewController.class]) return YES;
    if (presented.modalPresentationStyle == UIModalPresentationPopover) return YES;
    return [presented isKindOfClass:UINavigationController.class] && [((UINavigationController *)presented).topViewController isKindOfClass:SGPage.class];
}

static BOOL signedIn(UIViewController *root) {
    for (UIViewController *child in root.childViewControllers) if (SGClassNamed(child.class, @"ClientChromeViewController")) return YES;
    return NO;
}

static UIInterfaceOrientationMask orientations(UIViewController *root) {
    if (SGPlayerIsOpen() || !signedIn(root)) return UIInterfaceOrientationMaskPortrait;
    for (UIViewController *over = root.presentedViewController; over; over = over.presentedViewController) {
        if (!over.isBeingDismissed && !turns(over)) return UIInterfaceOrientationMaskPortrait;
    }
    return UIInterfaceOrientationMaskAllButUpsideDown;
}

// How far a list is from its top. At rest that is not always 0: a find bar can be hidden above it (72pt on Liked Songs).
static CGFloat fromTop(UIScrollView *list) {
    return list.contentOffset.y + list.adjustedContentInset.top;
}

static const CGFloat kNearTop = 80;

static void moveTo(UIScrollView *list, CGFloat y) {
    if (!list.isDragging && !list.isDecelerating) list.contentOffset = CGPointMake(list.contentOffset.x, y);
}

static void placeFromTop(NSMapTable<UIScrollView *, NSNumber *> *lists) {
    for (UIScrollView *list in lists) moveTo(list, [lists objectForKey:list].doubleValue - list.adjustedContentInset.top);
}

// Keeps every list of the page where it was, and answers what puts it back once the app has turned. A list near its top would
// be left a little way off, since the inset there changes more than once in a turn (the safe area, then the header the
// redesign measures). A playlist that was scrolled is sent to its top by Spotify: it goes back to the song that was in the middle,
// and on a page as wide as it was, turned twice under the player, to the point of it that was there.
static void (^placeOfLists(UIView *root))(void) {
    NSMapTable<UIScrollView *, NSNumber *> *near = [NSMapTable weakToStrongObjectsMapTable], *plain = [NSMapTable weakToStrongObjectsMapTable];
    NSMapTable<UICollectionView *, NSIndexPath *> *middle = [NSMapTable weakToStrongObjectsMapTable];
    NSMapTable<UICollectionView *, NSNumber *> *into = [NSMapTable weakToStrongObjectsMapTable];
    CGFloat width = root.bounds.size.width;
    SGForEachView(root, ^(UIView *view) {
        if (![view isKindOfClass:UIScrollView.class] || view.bounds.size.height < root.bounds.size.height / 2) return;
        UIScrollView *list = (UIScrollView *)view;
        if (fromTop(list) <= kNearTop && list.contentOffset.y < 0) {
            [near setObject:@(MAX(0, fromTop(list))) forKey:list];
        } else if (fromTop(list) > kNearTop && [list isKindOfClass:UICollectionView.class]) {
            NSIndexPath *path = [(UICollectionView *)list indexPathForItemAtPoint:CGPointMake(CGRectGetMidX(list.bounds), CGRectGetMidY(list.bounds))];
            if (!path) return;
            [middle setObject:path forKey:(UICollectionView *)list];
            [into setObject:@(list.contentOffset.y - CGRectGetMinY([(UICollectionView *)list layoutAttributesForItemAtIndexPath:path].frame)) forKey:(UICollectionView *)list];
        } else {
            // An album and an artist rest at 0, under the bar.
            [plain setObject:@(list.contentOffset.y) forKey:list];
        }
    });
    return ^{
        BOOL sameWidth = root.bounds.size.width == width;
        placeFromTop(near);
        // The Library takes its new inset only from a list at its top (reconcileLibraryHeaderInset in LibraryHeader.x).
        for (UIScrollView *list in near) for (UIView *up = list.superview; up; up = up.superview) [up setNeedsLayout];
        [root layoutIfNeeded];
        placeFromTop(near);
        // Scrolled, and turned, an album's header is another height above the songs, so it stays where UIKit has it.
        for (UIScrollView *list in plain) {
            CGFloat y = [plain objectForKey:list].doubleValue;
            if (sameWidth || y < 1) moveTo(list, y);
        }
        for (UICollectionView *list in middle) {
            NSIndexPath *path = [middle objectForKey:list];
            if (path.section >= list.numberOfSections || path.item >= [list numberOfItemsInSection:path.section]) continue;
            if (fromTop(list) <= kNearTop) [list scrollToItemAtIndexPath:path atScrollPosition:UICollectionViewScrollPositionCenteredVertically animated:NO];
            if (!sameWidth) continue;
            [list layoutIfNeeded];
            moveTo(list, CGRectGetMinY([list layoutAttributesForItemAtIndexPath:path].frame) + [into objectForKey:list].doubleValue);
        }
        // An album's lines between songs are drawn in the row's own pass, and the last one can be from the width before.
        SGForEachView(root, ^(UIView *view) {
            if ([view isKindOfClass:UICollectionViewCell.class]) [view setNeedsLayout];
        });
    };
}

static void keepUnderPlayer(void) {
    sg_underPlayer = placeOfLists(sg_root.view);
    sg_turnedSince = NO;
}

// The find bar of Liked Songs is part of its header.
static CGFloat sidewaysHeight(id<SGPlaylistHeaderHeights> header) {
    return SGRSidewaysHeaderHeight() + header.topAccessoryViewHeight;
}

%group SGRAppLandscape

%hook SGRootController
- (void)viewDidLoad {
    %orig;
    sg_root = (UIViewController *)self;
    // The largest phones are as wide as an iPad to UIKit on their side, and the tab bar is built for a phone's width.
    if (@available(iOS 17.0, *)) sg_root.traitOverrides.horizontalSizeClass = UIUserInterfaceSizeClassCompact;
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    void (^place)(void) = placeOfLists(((UIViewController *)self).view);
    sg_turnedSince = YES;
    %orig;
    [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        place();
        SGRTabBarTurned();
    }];
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return orientations((UIViewController *)self);
}
%end

// Home lays its header out before the safe area has its sides, when it turned under the player.
%hook SGHomePage
- (void)viewSafeAreaInsetsDidChange {
    %orig;
    [((UIViewController *)self).view setNeedsLayout];
}
%end

// On a playlist's header controller while its header has the height for a phone on its side.
static char kSidewaysHeightKey;

// Spotify counts a playlist's header by its content, whose cover is as wide as the page: on a phone on its side, almost two
// screens tall. The header and the list's inset follow that one number.
%hook SGPlaylistHeader
- (void)update {
    UIViewController<SGPlaylistHeaderHeights> *header = (UIViewController<SGPlaylistHeaderHeights> *)self;
    // Where the bar's title fades in is counted once, from the least height. A page that turned under another is told the new
    // one only after that count.
    [header.headerController headerHeightDidChange:header.headerController.minimumHeaderHeight];
    %orig;
    BOOL sideways = SGRSideways(header.view);
    objc_setAssociatedObject(header, &kSidewaysHeightKey, sideways ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!sideways) return;
    header.fullHeaderHeight = sidewaysHeight(header);
    header.layoutGuideHeightConstraint.constant = sidewaysHeight(header);
}

// A playlist under another page is not counted again when the phone turns, only laid out once it is back in front.
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController<SGPlaylistHeaderHeights> *header = (UIViewController<SGPlaylistHeaderHeights> *)self;
    if (SGRSideways(header.view) == (objc_getAssociatedObject(header, &kSidewaysHeightKey) != nil)) return;
    [header update];
    // Its list keeps a first guess of 64pt for the row of the Notes chip, which has no height, until it is laid out in front.
    dispatch_async(dispatch_get_main_queue(), ^{
        UIScrollView *list = header.parentScrollView;
        if ([list isKindOfClass:UICollectionView.class]) [((UICollectionView *)list).collectionViewLayout invalidateLayout];
        // The bar's title was faded for the height the header had before.
        [header.entityHeaderViewController forceLayoutUpdate];
    });
}
%end

%end

%ctor {
    if (!SGRedesignedUI()) return;
    if (!SGRAppTurns()) return;
    Class root = NSClassFromString(@"ContainerUI_RootUIInternalImpl.RootViewController"), home = NSClassFromString(@"Home_FunkisPageImpl.FunkisViewController"), header = NSClassFromString(@"SPTFreeTierPlaylistEncoreHeaderViewController");
    SGRequireClasses(@[@"ContainerUI_RootUIInternalImpl.RootViewController", @"Home_FunkisPageImpl.FunkisViewController", @"SPTFreeTierPlaylistEncoreHeaderViewController"]);
    if (!root) return;
    %init(SGRAppLandscape, SGRootController = root, SGHomePage = home, SGPlaylistHeader = header);
    // The player answers for itself while it is open; the app is asked again once it has gone.
    [NSNotificationCenter.defaultCenter addObserverForName:SGPlayerTransitionEndedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        // One that opened with no animation posts this notice alone.
        if (SGPlayerIsOpen() && sg_playerClosed) keepUnderPlayer();
        sg_playerClosed = !SGPlayerIsOpen();
        [sg_root setNeedsUpdateOfSupportedInterfaceOrientations];
    }];
    // Posted before the app turns for the player.
    [NSNotificationCenter.defaultCenter addObserverForName:SGPlayerTransitionNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (!SGPlayerIsOpen()) SGRAppPlaceUnderPlayer();
        else if (sg_playerClosed) keepUnderPlayer();
        sg_playerClosed = NO;
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        // The delegate is there by now. Spotify's window and the sideways player's ask their own root controllers after this. Any
        // other (a menu's, a banner's) has a plain one, which would turn an app that is to stay upright.
        SGRAnswerOrientations(^UIInterfaceOrientationMask(UIWindow *window) {
            if (window == sg_root.viewIfLoaded.window || SGRIsLandscapePlayer(window)) return UIInterfaceOrientationMaskAllButUpsideDown;
            return orientations(sg_root);
        });
    }];
}
