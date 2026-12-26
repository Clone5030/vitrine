// Playlist redesign: no Sort chip in the row over the songs, as the page's header has Sort already.
//
// The row is a Reprise_ActionsBarKit.ActionsBarChipCollectionView, one cell a chip, Sort's with a content view of the
// PlaylistSortToolbar plugin's. Its layout is left alone (a hook on ActionsBarFlowLayout left the row empty): Sort's
// cell is drawn clear and the ones after it are moved into its place. The row is made that much wider than the page,
// past its edge, so those cells are built as they come into view and the scroll ends where the last one does. Right to
// left, the row is left as it is, and so is the row of a page whose header has no Sort.
//
// Where the row is closed up (SGRPlaylistClosesCuration), nobody can scroll it, and it builds only the chips in its
// width: it is as wide as all of them, so the ⋯ sheet finds Mix and Select in any language. The tiles of Select mode are
// a row of the same class, which does scroll: it keeps the page's width.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Playlist.h"

static const CGFloat kGap = 8;
static char kSortKey;
static Class sRowClass;

static BOOL sorts(UIView *cell) {
    for (UIView *content in cell.subviews) {
        if (strstr(class_getName(content.class), "PlaylistSortToolbar")) return YES;
    }
    return NO;
}

static void widen(UICollectionView *row, CGFloat width) {
    CGRect frame = row.frame;
    if (fabs(frame.size.width - width) <= 0.5) return;
    frame.size.width = width;
    row.frame = frame;
}

static void leaveOutSort(UICollectionView *row) {
    UIView *page = row.window && row.superview ? SGRPlaylistPageOf(row) : nil;
    if (!page) return;
    if (SGRPlaylistClosesCuration() && !SGRPlaylistSelectHost(row)) {
        widen(row, MAX(row.superview.bounds.size.width, row.contentSize.width));
        return;
    }
    // Right to left the chips run the other way: Sort stays.
    if (row.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) return;
    // Where Sort starts and the room it takes with the gap after it, kept while it is out of sight, until the row's
    // chips change.
    NSArray<NSNumber *> *sort = objc_getAssociatedObject(row, &kSortKey);
    BOOL inHeader = SGRPlaylistHeaderHasSort(page);
    if (sort && (!inHeader || fabs(sort[2].doubleValue - row.contentSize.width) > 0.5)) sort = nil;
    for (UICollectionViewCell *cell in row.visibleCells) {
        if (inHeader && sorts(cell)) sort = @[@(cell.center.x - cell.bounds.size.width / 2), @(cell.bounds.size.width + kGap), @(row.contentSize.width)];
    }
    objc_setAssociatedObject(row, &kSortKey, sort, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat from = sort ? sort[0].doubleValue : CGFLOAT_MAX, room = sort ? sort[1].doubleValue : 0;
    for (UICollectionViewCell *cell in row.visibleCells) {
        CGFloat x = cell.center.x - cell.bounds.size.width / 2;
        BOOL itself = inHeader && sorts(cell);
        CGAffineTransform move = CGAffineTransformMakeTranslation(x > from + 0.5 ? -room : 0, 0);
        if (!CGAffineTransformEqualToTransform(cell.transform, move)) cell.transform = move;
        if (cell.alpha != (itself ? 0 : 1)) cell.alpha = itself ? 0 : 1;
        cell.userInteractionEnabled = !itself;
    }
    widen(row, row.superview.bounds.size.width + room);
}

void SGRPlaylistSortPlaced(UIView *curation) {
    SGForEachView(curation, ^(UIView *v) {
        if (sRowClass && [v isMemberOfClass:sRowClass]) [v setNeedsLayout];
    });
}

%ctor {
    if (!SGRedesignedUI()) return;
    sRowClass = SGRSwiftClass(@"Reprise_ActionsBarKit", @"ActionsBarChipCollectionView");
    SGRPassView(sRowClass, ^(UIView *row) { leaveOutSort((UICollectionView *)row); });
}
