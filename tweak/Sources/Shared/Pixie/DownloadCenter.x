// Pixie in Spotify's Download Center (9.2.10, the arrow in Your Library's header). The page lists only what Spotify is
// downloading or just downloaded, and says "You're not downloading anything" the rest of the time. Pixie's Downloaded
// tracks stands in that message's place, and a button in the page's bar opens Pixie Download Manager.
//
// Pixie's list goes inside the message's own view (id=DownloadCenter.EmptyState), so it is on screen only while that view
// is. Without Pixie in the IPA nothing is hooked.
#import <dlfcn.h>
#import "Core/SGCore.h"
#import "PixieDownloads.h"

static UIViewController *(*sg_createLibrary)(UINavigationController *);
static UIViewController *(*sg_createManager)(void);
static char kEmptyKey, kLibraryKey, kShownKey;

@interface SGDownloadCenterPage : UIViewController
@end

// Pixie's list is larger than the message it is inside, and UIKit asks a view for touches only within its superview. This
// clear view over the page passes them on, for the rows that show under the tab bar once it is minimized.
@interface SGDownloadCenterTouches : UIView
@property (nonatomic, weak) UIView *library;
@end

static BOOL shownIn(UIView *view, UIView *root) {
    for (UIView *v = view; v; v = v.superview) {
        if (v.hidden || v.alpha < 0.01) return NO;
        if (v == root) return YES;
    }
    return NO;
}

@implementation SGDownloadCenterTouches
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *library = self.library;
    return library && shownIn(library, self.superview) ? [library hitTest:[self convertPoint:point toView:library] withEvent:event] : nil;
}
@end

static UIBarButtonItem *managerButton(UIViewController *page) {
    __weak UIViewController *weakPage = page;
    UIAction *open = [UIAction actionWithTitle:@"" image:[UIImage systemImageNamed:@"gearshape"] identifier:nil handler:^(UIAction *action) {
        UIViewController *manager = sg_createManager();
        if (manager) [weakPage.navigationController pushViewController:manager animated:YES];
    }];
    UIBarButtonItem *button = [[UIBarButtonItem alloc] initWithPrimaryAction:open];
    button.accessibilityLabel = SGL(@"Pixie Download Manager");
    return button;
}

// Inside the message, which fills the space between the bars, but as large as the page, so the rows scroll behind them.
static void pinLibrary(UIView *library, UIView *empty, UIView *page) {
    [empty addSubview:library];
    [NSLayoutConstraint activateConstraints:@[
        [library.topAnchor constraintEqualToAnchor:page.topAnchor],
        [library.bottomAnchor constraintEqualToAnchor:page.bottomAnchor],
        [library.leadingAnchor constraintEqualToAnchor:page.leadingAnchor],
        [library.trailingAnchor constraintEqualToAnchor:page.trailingAnchor],
    ]];
}

static void placePixie(UIViewController *page) {
    UIView *empty = SGFindIdentifier(page.view, @"DownloadCenter.EmptyState", &kEmptyKey);
    UIViewController *library = objc_getAssociatedObject(page, &kLibraryKey);
    BOOL messageShown = empty && shownIn(empty, page.view), existed = library != nil;
    if (!library && messageShown && page.navigationController && (library = sg_createLibrary(page.navigationController))) {
        objc_setAssociatedObject(page, &kLibraryKey, library, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [page addChildViewController:library];
        // Over Spotify's message, which VoiceOver would still read.
        library.view.accessibilityViewIsModal = YES;
        library.view.translatesAutoresizingMaskIntoConstraints = NO;
        pinLibrary(library.view, empty, page.view);
        [library didMoveToParentViewController:page];
        SGDownloadCenterTouches *touches = [[SGDownloadCenterTouches alloc] initWithFrame:page.view.bounds];
        touches.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        touches.library = library.view;
        [page.view addSubview:touches];
    }
    if (library && empty && library.view.superview != empty) pinLibrary(library.view, empty, page.view);
    BOOL shown = library && messageShown;
    NSNumber *before = objc_getAssociatedObject(page, &kShownKey);
    if (before && before.boolValue == shown) return;
    objc_setAssociatedObject(page, &kShownKey, @(shown), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSArray *items = shown ? library.navigationItem.rightBarButtonItems : nil;
    page.navigationItem.rightBarButtonItems = [@[managerButton(page)] arrayByAddingObjectsFromArray:items ?: @[]];
    if (!existed) return;
    // Spotify hides only the message. Pixie's Delete and Export bar is outside it, and goes when its list disappears.
    [library beginAppearanceTransition:shown animated:NO];
    [library endAppearanceTransition];
}

%group DownloadCenter
%hook SGDownloadCenterPage
- (void)viewDidLayoutSubviews {
    %orig;
    placePixie(self);
}
%end
%end

%ctor {
    Class page = objc_getClass("_TtC29YourLibrary_DownloadCenterKit28DownloadCenterViewController");
    if (!page || !SGPixieLoaded()) return;
    sg_createLibrary = dlsym(RTLD_DEFAULT, "SAPCreateOfflineLibrary");
    sg_createManager = dlsym(RTLD_DEFAULT, "SAPCreateDownloadsSettings");
    if (sg_createLibrary && sg_createManager) %init(DownloadCenter, SGDownloadCenterPage = page);
}
