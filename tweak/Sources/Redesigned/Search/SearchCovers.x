// Search's covers at the redesign's corners, continuous: a row's thumbnail at SGRRadiusThumb on the recents, the page
// typed into and the results page, and a card of the results page's carousels ("Jump in: ...") at SGRRadiusCover, as
// Home's cards are. Spotify cuts them unevenly: a song's, an album's and a card's square, a playlist's and a recent's by
// 4 pt. An artist's circle is left alone.
//
// Tree (9.2.10): every row of those lists (Search_FeatureImpl.TouchCancellingCollectionView) keeps its cover as a
// clipping 48x48 view: a Search_ECMKit.MaskView in a song's, an artist's and a recent's row (r=0, 24 and 4), a plain
// UIView in an album's (r=0) and a playlist's (r=4). SearchTopCard.x may scale the first result's up and round it for
// that size, so a scaled one is left alone. A carousel is a list of its own in one of the results' cells, and each of its cells
// (RecommendationsCardElement) holds a clipping square as wide as itself, 113 pt.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"

static const CGFloat kRowCover = 48;
static char kCoverKey, kLookKey;
static Class sListClass;

// NO when the cell has no cover of that side, or none sized yet.
static BOOL roundCover(UIView *cell, CGFloat side, CGFloat radius) {
    UIView *cover = SGFindRemembered(cell, &kCoverKey, ^BOOL(UIView *v) {
        return v.clipsToBounds && fabs(v.bounds.size.width - side) < 0.5 && fabs(v.bounds.size.height - side) < 0.5;
    });
    if (!cover) return NO;
    if (!CGAffineTransformIsIdentity(cover.transform)) return YES;   // the first result's, drawn large
    CALayer *layer = cover.layer;
    if (layer.cornerRadius >= side / 2 - 0.5) return YES;
    if (layer.cornerRadius != radius) layer.cornerRadius = radius;
    if (layer.cornerCurve != kCACornerCurveContinuous) layer.cornerCurve = kCACornerCurveContinuous;
    return YES;
}

// A cell in which no cover was found, a heading's or an episode's (its picture is wider) or one not laid out yet: looked at
// again a few times, one look at a time. A layout pass of the same size and use looks once a second at most, since these
// passes come while the list scrolls.
static const CFTimeInterval kLookEvery = 1;
@interface SGRCoverLook : NSObject
@property (nonatomic) CGSize size;
@property (nonatomic) CFTimeInterval at;
@end
@implementation SGRCoverLook
@end

static void lookAgain(UIView *cell, SGRCoverLook *look, NSUInteger times, CGFloat side, CGFloat radius) {
    NSArray<NSNumber *> *waits = SGRSettleDelays;
    if (times >= waits.count) return;
    double wait = waits[times].doubleValue - (times ? waits[times - 1].doubleValue : 0);
    __weak UIView *weakCell = cell;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strongCell = weakCell;
        if (!strongCell || objc_getAssociatedObject(strongCell, &kLookKey) != look) return;
        if (strongCell.window && roundCover(strongCell, side, radius)) objc_setAssociatedObject(strongCell, &kLookKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        else lookAgain(strongCell, look, times + 1, side, radius);
    });
}

%hook SGRSearchCoverCell
- (void)layoutSubviews {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    // Every Element list of the app has this cell.
    BOOL card = SGClassNamed(object_getClass(cell.contentView), @"RecommendationsCardElement");
    if (!card && ![cell.superview isKindOfClass:sListClass]) return;
    CGFloat side = card ? cell.bounds.size.width : kRowCover, radius = card ? SGRRadiusCover : SGRRadiusThumb;
    SGRCoverLook *look = objc_getAssociatedObject(cell, &kLookKey);
    CFTimeInterval now = CACurrentMediaTime();
    BOOL same = look && CGSizeEqualToSize(look.size, cell.bounds.size);
    if (same && now - look.at < kLookEvery) return;
    if (roundCover(cell, side, radius)) {
        if (look) objc_setAssociatedObject(cell, &kLookKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!same) {
        look = [SGRCoverLook new];
        look.size = cell.bounds.size;
        objc_setAssociatedObject(cell, &kLookKey, look, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    look.at = now;
    // An album's row is sized after the cell's first pass, and the cell is laid out no more.
    if (!same) lookAgain(cell, look, 0, side, radius);
}

- (void)prepareForReuse {
    %orig;
    if (objc_getAssociatedObject(self, &kLookKey)) objc_setAssociatedObject(self, &kLookKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    Class cell = SGRSwiftClass(@"Element_List", @"CollectionViewCell");
    sListClass = SGRSwiftClass(@"Search_FeatureImpl", @"TouchCancellingCollectionView");
    if (cell && sListClass) %init(SGRSearchCoverCell = cell);
    else SGLog(@"class Element_List CollectionViewCell or Search's list not found, the covers of Search keep Spotify's corners");
}
