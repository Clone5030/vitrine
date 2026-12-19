// Search redesign: of the cells the Browse page lists, only the category cards stay. Every other cell reports no
// height, so the list closes up around it: the watch feed carousels (Playlists you can watch, Explore episodes for
// you), and the promos, showcases and ad cards the page can also carry (BrowseStructure's other cases in the binary,
// swift-fields.txt 2026-09-17), and any kind the server adds later. An allow list, as for Home's sections
// (Redesigned/Home/HomeSections.x): the page is the server's, and a new kind should not turn up on a redesigned Search.
//
// Tree (trees/clean/search/01.txt): a cell of the list (id=BrowsePage.ContentScrollView) is an
// Element_List.CollectionViewCell whose content view is an ElementContentView over Browse_BrowsePageImpl.BrowseStructure,
// then an ElementView<BrowseStructure>, then the cell's own root:
//   Control<Box> id=Components.UI.CategoryCardBrowse   a category card 177x108 (:332)
//   UIView > UIView > UIStackView > ... WatchFeedCarouselEntryPointElement   a carousel 402x224 under its heading (:26-30)
//
// A collapsed cell keeps its content at the height it measured, hidden and cut off by the cell, the way Home's do: content
// squeezed to 0 with the cell breaks its constraints on every layout pass (Home.h, home perf 2026-09-17).
//
// The carousels are the page's first two sections, and the list keeps its spacing between sections whatever their
// height: collapsed, they still leave 16pt after the first and 24pt after the second (01.txt:30-31, :325), 40pt of black
// between the search field and the cards. So every cell of the list moves up by the spacing the collapsed cells above the
// first card leave, measured from the list's own layout attributes. The move is the cell's transform, set after UIKit
// applies the cell's attributes and on the cell's layout passes, so it holds through scrolling, reuse and reloads (a
// compositional list with the same shape on the iOS 27 simulator, 2026-09-17), and touches follow it. Spotify's content
// inset, which its collapsing header is worked out from, stays its own. Legacy Browse
// section headings share the same displacement as the cards, including the hosted search row.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Search.h"
#import "Redesigned/Navbar/Navbar.h"

NSString *const SGRSearchListIdentifier = @"BrowsePage.ContentScrollView";

typedef NS_ENUM(NSInteger, SGRSearchKind) {
    SGRSearchKindPending,   // the cell's root is not in yet: left as it is
    SGRSearchKindKeep,
    SGRSearchKindDrop,
};

// The items looked at from the top of the list for the first card before the gap is taken as none.
static const NSInteger kGapItems = 24;

static char kCollapsedKey, kHeadingBaseTransformKey, kHeadingAppliedTransformKey;

static CGFloat sg_gap, sg_headerGap;
// Collapses and expansions so far, so a layout pass of the page measures again after one.
static NSUInteger sg_changes;
static __weak UICollectionView *sg_list;
static BOOL sg_measureQueued;

static void logOnce(NSString *what) {
    static NSMutableSet<NSString *> *logged;
    if (!logged) logged = [NSMutableSet set];
    if ([logged containsObject:what]) return;
    [logged addObject:what];
    SGLog(@"redesign search: %@", what);
}

static BOOL isBrowseCell(UIView *content) {
    return SGClassNamed(object_getClass(content), @"Browse_BrowsePageImpl15BrowseStructure");
}

static SGRSearchKind kindOf(UIView *root) {
    if (!root) return SGRSearchKindPending;
    return [root.accessibilityIdentifier isEqualToString:@"Components.UI.CategoryCardBrowse"] ? SGRSearchKindKeep : SGRSearchKindDrop;
}

// What a dropped cell holds, for the log: the first identifier in it, else its root's class.
static NSString *describe(UIView *root) {
    __block NSString *identifier = nil;
    SGFirstView(root, ^BOOL(UIView *v) {
        if (v.accessibilityIdentifier.length) identifier = v.accessibilityIdentifier;
        return identifier != nil;
    });
    return identifier ?: NSStringFromClass(root.class);
}

static CGFloat browseShift(void) { return sg_gap + sg_headerGap; }

static void shift(UICollectionViewCell *cell) {
    CGAffineTransform moved = CGAffineTransformMakeTranslation(0, -browseShift());
    if (!CGAffineTransformEqualToTransform(cell.transform, moved)) cell.transform = moved;
}

// Section headings are supplementary views, not cells. UIKit positions them in
// the same collection coordinate space as the cards; give them the very same
// displacement, without moving the Browse toolbar or another page's headers.
// Track our transform separately so layout passes never accumulate translation
// and reused supplementary views recover their native transform.
static void restoreHeadingTransform(UIView *view) {
    NSValue *base = objc_getAssociatedObject(view, &kHeadingBaseTransformKey);
    NSValue *applied = objc_getAssociatedObject(view, &kHeadingAppliedTransformKey);
    if (base && applied && CGAffineTransformEqualToTransform(view.transform, applied.CGAffineTransformValue)) {
        view.transform = base.CGAffineTransformValue;
    }
    if (base) objc_setAssociatedObject(view, &kHeadingBaseTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (applied) objc_setAssociatedObject(view, &kHeadingAppliedTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void shiftHeading(UIView *view) {
    CGFloat gap = (SGHidden(SGRKeyBottomSearch) && sg_list && view.superview == sg_list &&
                   [sg_list.accessibilityIdentifier isEqualToString:SGRSearchListIdentifier]) ? browseShift() : 0;
    if (gap == 0) {
        restoreHeadingTransform(view);
        return;
    }
    NSValue *baseValue = objc_getAssociatedObject(view, &kHeadingBaseTransformKey);
    NSValue *appliedValue = objc_getAssociatedObject(view, &kHeadingAppliedTransformKey);
    CGAffineTransform base = view.transform;
    if (baseValue && appliedValue && CGAffineTransformEqualToTransform(base, appliedValue.CGAffineTransformValue)) {
        base = baseValue.CGAffineTransformValue;
    }
    CGAffineTransform moved = CGAffineTransformConcat(base, CGAffineTransformMakeTranslation(0, -gap));
    if (CGAffineTransformEqualToTransform(view.transform, moved)) return;
    objc_setAssociatedObject(view, &kHeadingBaseTransformKey, [NSValue valueWithCGAffineTransform:base], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kHeadingAppliedTransformKey, [NSValue valueWithCGAffineTransform:moved], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.transform = moved;
}

static void shiftVisibleItems(UICollectionView *list) {
    Class headingClass = SGHidden(SGRKeyBottomSearch) ? NSClassFromString(@"_TtC12Element_List21SupplementaryItemView") : Nil;
    for (UIView *sub in list.subviews) {
        if ([sub isKindOfClass:UICollectionViewCell.class] && isBrowseCell(((UICollectionViewCell *)sub).contentView)) {
            shift((UICollectionViewCell *)sub);
        } else if (headingClass && [sub isKindOfClass:headingClass]) {
            shiftHeading(sub);
        }
    }
}

static void collapse(UICollectionViewCell *cell, CGFloat natural) {
    UIView *content = cell.contentView;
    objc_setAssociatedObject(cell, &kCollapsedKey, @(natural), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (content.autoresizingMask & UIViewAutoresizingFlexibleHeight) content.autoresizingMask &= ~UIViewAutoresizingFlexibleHeight;
    CGRect frame = CGRectMake(0, 0, cell.bounds.size.width, natural);
    if (!CGRectEqualToRect(content.frame, frame)) content.frame = frame;
    if (!content.hidden) content.hidden = YES;
    if (!cell.clipsToBounds) cell.clipsToBounds = YES;
    cell.accessibilityElementsHidden = YES;
}

static void expand(UICollectionViewCell *cell) {
    UIView *content = cell.contentView;
    objc_setAssociatedObject(cell, &kCollapsedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    content.autoresizingMask |= UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    content.frame = cell.bounds;
    content.hidden = NO;
    cell.clipsToBounds = NO;
    cell.accessibilityElementsHidden = NO;
}

// Separate the collapsed sections from the hosted search row: the latter
// is not a collection cell and cannot be measured by measure(). Keep
// Spotify's contentInset (its header tracks it) and reuse the cell shift.
void SGRSearchSetHostedHeaderGap(UICollectionView *list, CGFloat height) {
    if (!list || list != sg_list || sg_headerGap == height) return;
    sg_headerGap = height;
    shiftVisibleItems(list);
}

// The top of the first item with a height, when every item above it has none; 0 when the list starts with one.
static CGFloat measure(UICollectionView *list) {
    BOOL collapsedAbove = NO;
    NSInteger seen = 0;
    NSInteger sections = list.numberOfSections;
    for (NSInteger section = 0; section < sections; section++) {
        NSInteger items = [list numberOfItemsInSection:section];
        for (NSInteger item = 0; item < items; item++) {
            if (++seen > kGapItems) return 0;
            UICollectionViewLayoutAttributes *attributes = [list layoutAttributesForItemAtIndexPath:[NSIndexPath indexPathForItem:item inSection:section]];
            if (!attributes) return 0;
            if (attributes.frame.size.height < 1) {
                collapsedAbove = YES;
                continue;
            }
            return collapsedAbove ? MAX(0, CGRectGetMinY(attributes.frame)) : 0;
        }
    }
    return 0;
}

void SGRSearchCloseGap(UICollectionView *list) {
    if (!list) return;
    static CGSize lastSize;
    static NSUInteger lastChanges = NSUIntegerMax;
    static __weak UICollectionView *lastList;
    CGSize size = list.contentSize;
    if (list == lastList && sg_changes == lastChanges && CGSizeEqualToSize(size, lastSize)) return;
    BOOL newList = list != lastList;
    if (newList) {
        // Do not carry the hidden field height into a newly created Browse list.
        sg_headerGap = 0;
    }
    sg_list = lastList = list;
    lastChanges = sg_changes;
    lastSize = size;

    CGFloat gap = measure(list);
    if (gap == sg_gap && (!newList || !SGHidden(SGRKeyBottomSearch))) return;
    sg_gap = gap;
    SGLog(@"redesign search: cards moved up %.0fpt, the spacing the collapsed sections above them leave", gap);
    shiftVisibleItems(list);
}

// After the pass that sized the cell: the list's attributes take the new height when that pass ends.
static void measureSoon(void) {
    if (sg_measureQueued) return;
    sg_measureQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        sg_measureQueued = NO;
        SGRSearchCloseGap(sg_list);
    });
}

%hook _TtC12Element_List18CollectionViewCell
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    UIView *content = cell.contentView;
    if (!isBrowseCell(content)) return %orig;
    UICollectionViewLayoutAttributes *result = %orig;

    UIView *root = content.subviews.firstObject.subviews.firstObject;
    SGRSearchKind kind = kindOf(root);
    BOOL collapsed = objc_getAssociatedObject(cell, &kCollapsedKey) != nil;
    if (kind == SGRSearchKindDrop) {
        collapse(cell, MAX(1, result.size.height));
        result.size = CGSizeMake(result.size.width, 0);
        if (!collapsed) {
            sg_changes++;
            measureSoon();
            // Described on the first drop only: a cell measured again while collapsed holds the same content.
            logOnce([@"dropped " stringByAppendingString:describe(root)]);
        }
    } else if (kind == SGRSearchKindKeep && collapsed) {
        // Cells are reused across kinds: one collapsed before holds a card now.
        expand(cell);
        sg_changes++;
        measureSoon();
    }
    return result;
}

- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)attributes {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if ((!SGHidden(SGRKeyBottomSearch) || browseShift() > 0) && isBrowseCell(cell.contentView)) shift(cell);
}

// The cell's own passes may size the content to the cell again, and a cell laid out before the gap was known takes it here.
- (void)layoutSubviews {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    NSNumber *natural = objc_getAssociatedObject(cell, &kCollapsedKey);
    if (natural) collapse(cell, natural.doubleValue);
    if (browseShift() > 0 && isBrowseCell(cell.contentView)) shift(cell);
}

- (void)prepareForReuse {
    %orig;
    if (objc_getAssociatedObject(self, &kCollapsedKey)) expand((UICollectionViewCell *)self);
}
%end

%group SGRLegacyBrowseHeadings
%hook _TtC12Element_List21SupplementaryItemView
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)attributes {
    if (SGHidden(SGRKeyBottomSearch)) restoreHeadingTransform((UIView *)self);
    %orig;
    if (SGHidden(SGRKeyBottomSearch)) shiftHeading((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    if (SGHidden(SGRKeyBottomSearch)) shiftHeading((UIView *)self);
}
- (void)didMoveToSuperview {
    %orig;
    if (SGHidden(SGRKeyBottomSearch)) shiftHeading((UIView *)self);
}
- (void)prepareForReuse {
    if (SGHidden(SGRKeyBottomSearch)) restoreHeadingTransform((UIView *)self);
    %orig;
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC12Element_List18CollectionViewCell"]);
    if (SGHidden(SGRKeyBottomSearch) && NSClassFromString(@"_TtC12Element_List21SupplementaryItemView")) {
        %init(SGRLegacyBrowseHeadings);
    }
}
