#import "Core/SGCore.h"
#import "Core/SGViewTree.h"
#import "SGRWide.h"
#import "SGRHeaderInfo.h"
#import "SGRSideways.h"
#import <objc/runtime.h>

static const CGFloat kWidePage = 700;       // under this a page keeps its one column
static const CGFloat kRoomyPage = 900;      // from here the cover stands further in
static const CGFloat kSide = 20, kRoomySide = 40;
static const CGFloat kCover = 340, kLeastCover = 140, kLeastText = 280;
static const CGFloat kGap = 48, kRowInset = 16;   // from the cover to a song, which its row has in from its own edge
static const CGFloat kLeastSongs = 300;     // beside a fold
static const CGFloat kAbove = 8, kBetween = 20;
static const CGFloat kCornerTop = 16, kCorner = 44;   // the ⋯ on an iPhone Duo (SGRActionRow.m)

SGRWideSides SGRWideSidesFor(CGSize page, UIEdgeInsets safe, CGRect fold) {
    CGFloat room = page.width - safe.left - safe.right;
    if (room < kWidePage || room <= page.height) return (SGRWideSides){0, 0, 0};
    // The songs start past the fold and the cover ends before it.
    if (fold.size.width > 0 && CGRectGetMinX(fold) - safe.left >= kLeastSongs && page.width - safe.right - CGRectGetMaxX(fold) >= kLeastSongs) {
        CGFloat half = CGRectGetMinX(fold) - safe.left, cover = MIN(kCover, half - 2 * kSide);
        return (SGRWideSides){CGRectGetMaxX(fold), safe.left + round((half - cover) / 2), cover};
    }
    CGFloat leading = safe.left + (room < kRoomyPage ? kSide : kRoomySide);
    return (SGRWideSides){leading + kCover + kGap - kRowInset, leading, kCover};
}

static BOOL mirrored(UIView *view) {
    return view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

static CGRect foldIn(UIView *page) {
    CGRect fold = SGFoldIn(page);
    if (fold.size.width > 0 && mirrored(page)) fold.origin.x = page.bounds.size.width - CGRectGetMaxX(fold);
    return fold;
}

static SGRWideSides sidesOf(UIView *page) {
    CGSize size = page.bounds.size;
    // The size first: this is asked on every pass of a header, on every phone.
    if (size.width < kWidePage || size.width <= size.height || SGRSideways(page)) return (SGRWideSides){0, 0, 0};
    UIEdgeInsets safe = page.safeAreaInsets;
    if (mirrored(page)) safe = UIEdgeInsetsMake(safe.top, safe.right, safe.bottom, safe.left);
    return SGRWideSidesFor(size, safe, foldIn(page));
}

// An iPhone Duo's bar buttons are at its side, and nothing but the ⋯ is at the top.
static BOOL barAtSide(UIView *page) {
    UIEdgeInsets side = SGRSideInsets(page);
    return fabs(side.left - side.right) >= 1;
}

static CGFloat coverTop(UIView *page) {
    return (barAtSide(page) ? kCornerTop : page.safeAreaInsets.top) + kAbove;
}

static CGFloat songsTop(UIView *page) {
    return barAtSide(page) ? kCornerTop + kCorner + 4 : coverTop(page);
}

static char kPaneKey, kOneColumnKey;

BOOL SGRIsWide(UIView *page) {
    if (!page || objc_getAssociatedObject(page, &kOneColumnKey)) return NO;
    return page.window ? sidesOf(page).pane > 0 : [SGRWidePane on:page] != nil;
}

// What pins `view` to its superview's leading edge, found once.
static NSLayoutConstraint *leadingOf(UIView *view) {
    static char kLeadingKey;
    NSLayoutConstraint *leading = objc_getAssociatedObject(view, &kLeadingKey);
    if (leading.active) return leading;
    leading = nil;
    for (NSLayoutConstraint *c in view.superview.constraints) {
        if (c.firstItem == view && c.firstAttribute == NSLayoutAttributeLeading && c.secondItem == view.superview) leading = c;
    }
    objc_setAssociatedObject(view, &kLeadingKey, leading, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return leading;
}

static UINavigationItem *itemOf(UIView *page) {
    UIResponder *responder = page;
    while (responder && !([responder isKindOfClass:UIViewController.class]
                          && [((UIViewController *)responder).parentViewController isKindOfClass:UINavigationController.class]))
        responder = responder.nextResponder;
    return ((UIViewController *)responder).navigationItem;
}

@implementation SGRWidePane {
    __weak UIPanGestureRecognizer *_drag;
    __weak UIView *_dragged;   // the view that had it
    NSMapTable<NSLayoutConstraint *, NSNumber *> *_constants;   // as they were
    NSArray<NSLayoutConstraint *> *_songs;
    UIView *_noTitle, *_titleBefore;
    CGFloat _songsTop;
}

+ (instancetype)on:(UIView *)page {
    SGRWidePane *pane = page ? objc_getAssociatedObject(page, &kPaneKey) : nil;
    return pane.superview ? pane : nil;
}

+ (instancetype)fit:(UIView *)page songs:(NSArray<UIView *> *)songs list:(UIScrollView *)list {
    SGRWidePane *pane = [self on:page];
    if (!page.window) return pane;
    if (!SGRIsWide(page)) {
        [pane leave:page];
        return nil;
    }
    NSMutableArray<NSLayoutConstraint *> *edges = [NSMutableArray array];
    for (UIView *view in songs) {
        NSLayoutConstraint *edge = leadingOf(view);
        if (edge) [edges addObject:edge];
        else if (view == songs.firstObject) {
            SGLog(@"redesign: %@ is not pinned to its page's leading edge; the page keeps one column", view.accessibilityIdentifier);
            objc_setAssociatedObject(page, &kOneColumnKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [pane leave:page];
            return nil;
        }
    }
    if (!edges.count) return pane;   // the songs are not in yet
    if (!pane) {
        pane = objc_getAssociatedObject(page, &kPaneKey) ?: [SGRWidePane new];
        objc_setAssociatedObject(page, &kPaneKey, pane, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [page addSubview:pane];
    }
    pane->_songs = edges;
    UIPanGestureRecognizer *drag = list.panGestureRecognizer;
    if (drag && drag.view != page) {
        pane->_drag = drag;
        pane->_dragged = drag.view;
        [page addGestureRecognizer:drag];
    }
    // The page's first pass comes before it is in its navigation stack, so this is asked again on each.
    UINavigationItem *item = itemOf(page);
    if (item && item.titleView != pane->_noTitle) {
        pane->_titleBefore = item.titleView;
        item.titleView = pane->_noTitle;
    }
    return pane;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _constants = [NSMapTable weakToStrongObjectsMapTable];
        _noTitle = [UIView new];
    }
    return self;
}

- (void)set:(NSLayoutConstraint *)constraint to:(CGFloat)constant {
    if (!constraint) return;
    if (![_constants objectForKey:constraint]) [_constants setObject:@(constraint.constant) forKey:constraint];
    if (constraint.constant != constant) constraint.constant = constant;
}

- (void)leave:(UIView *)page {
    for (NSLayoutConstraint *constraint in _constants) constraint.constant = [_constants objectForKey:constraint].doubleValue;
    [_constants removeAllObjects];
    _songs = nil;
    if (_drag) [_dragged addGestureRecognizer:_drag];
    _drag = nil;
    UINavigationItem *item = itemOf(page);
    if (item.titleView == _noTitle) item.titleView = _titleBefore;
    _titleBefore = nil;
    [self removeFromSuperview];
}

- (void)layOut:(SGRHeaderInfo *)info {
    UIView *page = self.superview;
    if (!page.window) return;
    SGRWideSides sides = sidesOf(page);
    CGSize size = page.bounds.size;
    CGFloat top = coverTop(page), room = size.height - page.safeAreaInsets.bottom - top;
    // The text is as wide as the cover, and the narrower it is the more lines it has. Each step starts from the widest, so the
    // same page always comes to the same cover.
    CGFloat side = sides.cover, width = sides.cover, text = 0;
    for (int step = 0; step < 3; step++) {
        width = MIN(sides.cover, MAX(kLeastText, side));
        text = [info contentHeightForWidth:width] + SGRHeaderInfoBottom;
        side = MAX(kLeastCover, MIN(side, floor(room - kBetween - text)));
    }
    _width = foldIn(page).size.width > 0 ? sides.pane : sides.pane - (sides.cover - MAX(side, width));
    _songsTop = songsTop(page);
    BOOL rtl = mirrored(page);
    CGRect frame = CGRectMake(rtl ? size.width - _width : 0, 0, _width, size.height);
    if (!CGRectEqualToRect(self.frame, frame)) self.frame = frame;
    CGRect words = CGRectMake(rtl ? _width - sides.leading - width : sides.leading, top + side + kBetween, width, text);
    if (!CGRectEqualToRect(info.frame, words)) info.frame = words;
    _cover = CGRectMake(rtl ? _width - sides.leading - side : sides.leading, top, side, side);
    for (NSLayoutConstraint *edge in _songs) [self set:edge to:_width];
}

CGFloat SGRWideSongsTop(UIView *page) {
    SGRWidePane *pane = [SGRWidePane on:page];
    return page.window || !pane ? songsTop(page) : pane->_songsTop;
}

@end
