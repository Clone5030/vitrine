// A playlist's header where the page has two columns (Kit/SGRWide.h): what it showed is in the pane beside the songs, so it is
// only as high as the pinned circles need. Spotify counts it by its content, whose cover is as wide as the page, and the list's
// inset follows that one number. Pages/AppLandscape.x does the same for a phone on its side.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Playlist.h"

// On a playlist's header controller and its `headerController`: the height the header has for two columns.
static char kWideKey;

// The height for two columns, or 0 on one. It can be less than Spotify's least, which has its bar in it.
static CGFloat wideHeight(UIViewController<SGPlaylistHeaderHeights> *header) {
    static const CGFloat kAboveFirst = 16;   // from the header to the first cover in the list
    UIView *page = header.viewIfLoaded ? SGRPlaylistPageOf(header.view) : nil;
    if (!SGRIsWide(page)) return 0;
    // The find bar of Liked Songs is part of its header.
    return MAX(1, SGRWideSongsTop(page) - kAboveFirst + header.topAccessoryViewHeight);
}

%hook SPTFreeTierPlaylistEncoreHeaderViewController
- (void)update {
    UIViewController<SGPlaylistHeaderHeights> *header = (UIViewController<SGPlaylistHeaderHeights> *)self;
    CGFloat height = wideHeight(header);
    BOOL had = objc_getAssociatedObject(header, &kWideKey) != nil;
    objc_setAssociatedObject(header, &kWideKey, height > 0 ? @(height) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(header.headerController, &kWideKey, height > 0 ? @(height) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Where the bar's title fades in is counted once, from the least height, which a turn changes.
    if (height > 0 || had)
        [header.headerController headerHeightDidChange:header.headerController.minimumHeaderHeight];
    %orig;
    if (height <= 0) return;
    header.fullHeaderHeight = height;
    header.layoutGuideHeightConstraint.constant = height;
}

// Spotify does not count again for a page that has another width, and the page has its safe area only at the end of a turn.
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController<SGPlaylistHeaderHeights> *header = (UIViewController<SGPlaylistHeaderHeights> *)self;
    if (fabs(wideHeight(header) - [objc_getAssociatedObject(header, &kWideKey) doubleValue]) <= 0.5) return;
    [header update];
    // Turned under another page, the list has a first guess of 64pt again for the row of chips, which has no height, until it is
    // laid out in front.
    dispatch_async(dispatch_get_main_queue(), ^{
        UIScrollView *list = header.parentScrollView;
        if ([list isKindOfClass:UICollectionView.class]) [((UICollectionView *)list).collectionViewLayout invalidateLayout];
    });
}
%end

// Spotify's least height has its bar in it, which is more than the header has here. A list whose header is lower than that counts
// as scrolled: its first song is in the blur under the bar, and the row of chips, which the redesign closes, is pinned open.
%hook SPTFreeTierPlaylistEncoreBaseHeaderControllerImplementation
- (double)minimumHeaderHeight {
    double least = %orig;
    NSNumber *wide = objc_getAssociatedObject(self, &kWideKey);
    return wide ? MIN(least, wide.doubleValue - 8) : least;
}
%end

// Spotify's margins center a column in the page, not in what is left beside the pane. Beside it the songs take all there is, up
// to the page's safe area, and Spotify's own margins are kept for the page to have back.
static char kMarginsKey, kFromSafeAreaKey;
static BOOL sWriting;

static NSDirectionalEdgeInsets taken(UIView *list, NSDirectionalEdgeInsets margins) {
    UIView *page = SGRPlaylistPageOf(list);
    if (!SGRIsWide(page)) {
        objc_setAssociatedObject(list, &kMarginsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return margins;
    }
    objc_setAssociatedObject(list, &kMarginsKey, [NSValue valueWithDirectionalEdgeInsets:margins], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL rtl = list.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    return NSDirectionalEdgeInsetsMake(0, 0, 0, rtl ? page.safeAreaInsets.left : page.safeAreaInsets.right);
}

void SGRPlaylistWideMargins(UIScrollView *list) {
    if (!list.window) return;
    NSValue *before = objc_getAssociatedObject(list, &kMarginsKey);
    NSNumber *fromSafeArea = objc_getAssociatedObject(list, &kFromSafeAreaKey);
    if (SGRIsWide(SGRPlaylistPageOf(list))) {
        // 9.1.x has the safe area added to them, which these have in them.
        if (!fromSafeArea) objc_setAssociatedObject(list, &kFromSafeAreaKey, @(list.insetsLayoutMarginsFromSafeArea), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (list.insetsLayoutMarginsFromSafeArea) list.insetsLayoutMarginsFromSafeArea = NO;
        NSDirectionalEdgeInsets own = before ? before.directionalEdgeInsetsValue : list.directionalLayoutMargins, wide = taken(list, own);
        if (NSDirectionalEdgeInsetsEqualToDirectionalEdgeInsets(list.directionalLayoutMargins, wide)) return;
        sWriting = YES;
        list.directionalLayoutMargins = wide;
        sWriting = NO;
        return;
    }
    if (fromSafeArea.boolValue) list.insetsLayoutMarginsFromSafeArea = YES;
    objc_setAssociatedObject(list, &kFromSafeAreaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (before) list.directionalLayoutMargins = before.directionalEdgeInsetsValue;
}

%group SGRPlaylistWideList
%hook SGRPlaylistList
- (void)setDirectionalLayoutMargins:(NSDirectionalEdgeInsets)margins {
    BOOL writing = sWriting;
    if (!writing) margins = taken((UIView *)self, margins);
    sWriting = YES;
    %orig(margins);
    sWriting = writing;
}

- (void)setLayoutMargins:(UIEdgeInsets)margins {
    BOOL writing = sWriting;
    if (!writing) {
        BOOL rtl = ((UIView *)self).effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        NSDirectionalEdgeInsets own = NSDirectionalEdgeInsetsMake(margins.top, rtl ? margins.right : margins.left, margins.bottom, rtl ? margins.left : margins.right);
        own = taken((UIView *)self, own);
        margins = UIEdgeInsetsMake(own.top, rtl ? own.trailing : own.leading, own.bottom, rtl ? own.leading : own.trailing);
    }
    sWriting = YES;
    %orig(margins);
    sWriting = writing;
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    // Its name before 9.2 is the second (PlaylistField.x).
    Class list = NSClassFromString(@"_TtC35ListUXPlatform_FreeTierPlaylistImpl25FTPPlaylistCollectionView")
        ?: NSClassFromString(@"_TtC35ListUXPlatform_FreeTierPlaylistImpl32FTPTouchCancellingCollectionView");
    if (list) %init(SGRPlaylistWideList, SGRPlaylistList = list);
}
