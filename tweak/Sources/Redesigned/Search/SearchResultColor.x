// Search redesign: the results page takes the color of its top result. A wash the height Home's is (480pt), the
// color the top result's cover gives (SGRHomeTintForCover: the palette call and strength of Home's wash, so white text
// keeps its contrast), at the top of the list fading to clear, behind the rows. Off with the switch (read at launch).
//
// Tree (9.1.78 and 9.2.4, serp.txt:15-41, serp924.txt:15-41): the results page's list is a
// Search_FeatureImpl.TouchCancellingCollectionView id=search.results, bg=#000000, full screen, with no backgroundView, so
// the wash is that: a collection view keeps its backgroundView at its bounds while the rows scroll, as Home's wash stays
// put. The list typed into (AutocompleteSERPViewController) is the same class without the identifier, and its top rows
// are suggestions, so it is left alone. The first row's cover is a UIImageView 48x48 deep in the cell
// (Element_List.CollectionViewCell). A row whose cover has not loaded shows a grey 48x48 UIView instead, which says
// nothing about the color: no image yet means wait, and the wash keeps what it had until the last look (kLooksAgain).
//
// The list's layout pass finds item 0's cell and its cover (the cell for the index path, so a reused cell showing
// another row is never mistaken for it) and asks the cover for its picture whenever that changes, which setting an image
// does not lay anything out for. The palette is read once per image, by pointer. Item 0 scrolled off screen keeps the
// color; a list with no items takes the wash away.
// The page typed into has no first row of its own to read, so the card there hands over its color (SearchTopCard.x).
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Home/Home.h"
#import "Settings/SGModPage.h"
#import "Search.h"

// Home's wash is 480pt tall (HomeHeader.x).
static const CGFloat kWashHeight = 480;

@interface SGRSearchWash : UIView
@property (nonatomic, readonly) CAGradientLayer *gradient;
@end
@implementation SGRSearchWash
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _gradient = [CAGradientLayer layer];
        [self.layer addSublayer:_gradient];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect frame = self.bounds;
    CGFloat height = frame.size.height;
    // On a phone on its side Spotify's results start beside the notch, and the color goes on to the edge of the screen.
    if (SGRAppTurns()) {
        BOOL sideways = SGRSideways(self.window);
        CGRect screen = [self convertRect:self.window.bounds fromView:nil];
        if (sideways) frame = CGRectMake(CGRectGetMinX(screen), 0, screen.size.width, height);
        self.superview.clipsToBounds = !sideways;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _gradient.frame = frame;
    _gradient.endPoint = CGPointMake(0.5, height > 0 ? MIN(1, kWashHeight / height) : 1);
    [CATransaction commit];
}
@end

static char kWashKey, kShownKey, kRetryKey, kCellKey;
static BOOL sWashes;   // the switch, as it was at launch

static void paint(UICollectionView *list, UIColor *color) {
    SGRSearchWash *wash = objc_getAssociatedObject(list, &kWashKey);
    if (!wash) {
        if (!color) return;
        wash = [SGRSearchWash new];
        wash.userInteractionEnabled = NO;
        wash.gradient.startPoint = CGPointMake(0.5, 0);
        objc_setAssociatedObject(list, &kWashKey, wash, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        list.backgroundView = wash;
    }
    CAGradientLayer *layer = wash.gradient;
    UIColor *top = color ?: UIColor.blackColor;
    NSArray *colors = @[(id)top.CGColor, (id)[top colorWithAlphaComponent:0].CGColor];
    if ([layer.colors isEqualToArray:colors]) return;
    if (wash.window) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"colors"];
        fade.fromValue = layer.colors;
        fade.duration = SGRCrossfade;
        [layer addAnimation:fade forKey:@"colors"];
    }
    // Without its own quarter second, which would take the fade's place.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.colors = colors;
    [CATransaction commit];
}

void SGRSearchWashTyped(UICollectionView *list, UIColor *color) {
    if (sWashes) paint(list, color);
}

// The cover in the cell: the picture of 40pt or more (the row draws it at 48pt; its other image views are small
// glyphs). Asked of the image, not of the view's bounds, which are zero until the row has laid itself out.
static UIImage *coverIn(UIView *cell, void (^changed)(UIImageView *view)) {
    __block UIImage *found = nil;
    SGForEachView(cell, ^(UIView *v) {
        if (![v isKindOfClass:UIImageView.class]) return;
        // A picture that lands later lays nothing out, so each image view tells of it.
        SGRObserveImage((UIImageView *)v, &kCellKey, changed);
        UIImage *image = ((UIImageView *)v).image;
        if (!found && image.size.width >= 40 && image.size.height >= 40) found = image;
    });
    return found;
}

// A row builds its content after the list's pass and its cover can land in an image view that did not exist at the
// last look, so a cell that gave no cover is looked at again a few times, further apart each time, then left alone.
static const NSInteger kLooksAgain = 4;

// `pass` is the list's own layout pass, which runs on every frame of a scroll: once item 0's cell has been looked at,
// whether it gave the cover shown or none, a pass with the same cell has nothing to look for. A picture that changes
// in that cell tells of it itself, and the looks again below catch one that lands in a new image view.
static void refresh(UICollectionView *list, BOOL pass) {
    UIImage *shown = objc_getAssociatedObject(list, &kShownKey);
    UICollectionViewCell *cell = [list cellForItemAtIndexPath:[NSIndexPath indexPathForItem:0 inSection:0]];
    if (!cell) {
        if (shown && (list.numberOfSections == 0 || [list numberOfItemsInSection:0] == 0)) {
            objc_setAssociatedObject(list, &kShownKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            paint(list, nil);
        }
        return;
    }
    id gave = objc_getAssociatedObject(cell, &kCellKey);
    if (pass && gave && (gave == NSNull.null || gave == shown)) return;
    __weak UICollectionView *weakList = list;
    __weak UICollectionViewCell *weakCell = cell;
    UIImage *image = coverIn(cell, ^(UIImageView *view) {
        UICollectionView *strongList = weakList;
        UICollectionViewCell *strongCell = weakCell;
        // A picture set in the cell is new content (a new query in a reused cell): it gets its looks again.
        if (strongCell) objc_setAssociatedObject(strongCell, &kRetryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (strongList) refresh(strongList, NO);
    });
    // On the cell, the cover it gave or NSNull for none: a cell reused for another row and back no longer matches
    // what is shown.
    objc_setAssociatedObject(cell, &kCellKey, image ?: NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSInteger looks = [objc_getAssociatedObject(cell, &kRetryKey) integerValue];
    if (image) {
        objc_setAssociatedObject(cell, &kRetryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (looks < kLooksAgain) {
        // 0.3, 0.6, 1.2 and 2.4 s, then no more: a top result with no cover does not keep a timer going.
        objc_setAssociatedObject(cell, &kRetryKey, @(looks + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * (1 << looks) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UICollectionView *strongList = weakList;
            if (strongList) refresh(strongList, NO);
        });
    } else if (shown) {
        // A top result with no picture: the color was the one's before it.
        objc_setAssociatedObject(list, &kShownKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        paint(list, nil);
    }
    if (!image || image == shown) return;
    objc_setAssociatedObject(list, &kShownKey, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGRHomeTintForCover(image, ^(UIColor *color) {
        UICollectionView *strongList = weakList;
        // A newer cover has been asked for in the meantime.
        if (!strongList || objc_getAssociatedObject(strongList, &kShownKey) != image) return;
        paint(strongList, color);
    });
}

// The row cell (Element_List.CollectionViewCell, serp.txt) reused for a new row, as for a new query: the pass looks at
// it again and it gets its looks again, whatever its last row gave.
%group SGRSearchCellReuse
%hook SGRSearchRowCell
- (void)prepareForReuse {
    %orig;
    objc_setAssociatedObject(self, &kCellKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kRetryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
%end
%end

SGModRow *SGRSearchResultColorRow(void) {
    return SGSwitchRow(@"Top result's color", @"Search results take the color of the first result", SGRKeySearchResultColor);
}

%ctor {
    if (!SGRedesignedUI() || !SGEnabled(SGRKeySearchResultColor)) return;
    sWashes = YES;
    Class list = SGRSwiftClass(@"Search_FeatureImpl", @"TouchCancellingCollectionView");
    if (!list) {
        SGLog(@"class Search_FeatureImpl TouchCancellingCollectionView not found, the results page keeps its black");
        return;
    }
    SGRPassView(list, ^(UIView *view) {
        // The page a filter chip shows (FilterSERPViewController) has the same list with no identifier of its own;
        // its page's view carries the name.
        if ([view.accessibilityIdentifier isEqualToString:SGRSearchResultsIdentifier] ||
            [view.superview.accessibilityIdentifier isEqualToString:@"FilterSERPViewController"]) refresh((UICollectionView *)view, YES);
    });
    Class cell = SGRSwiftClass(@"Element_List", @"CollectionViewCell");
    if (cell) %init(SGRSearchCellReuse, SGRSearchRowCell = cell);
    else SGLog(@"class Element_List CollectionViewCell not found, a reused top row is looked at only when a picture changes");
}
