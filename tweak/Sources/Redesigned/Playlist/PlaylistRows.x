// Playlist redesign: the track rows on the field, the way the Music app has them -- no surface of their own,
// artwork with rounded corners, and a hairline from the text's edge between one row and the next.
//
// Tree (trees/clean/playlist/02.txt:164-247): a cell id=Playlist.ItemCell holds an Encore.ListRow painted the
// base surface, and in it Encore.ImageView 48x48 (the artwork), Track.Row.Content.Title,
// Track.Row.Content.Subtitle and, at the trailing edge, Components.UI.ContextMenuButton. The row's own paint
// is cleared here rather than left to the Kit's repaint hook, which only hears about a color when Spotify
// sets it and not when a reused cell already carries one.
//
// The row's text is San Francisco at 17 and 13 from where Spotify makes its fonts (Shared/Fonts/Fonts.x), so the element
// framework measures its boxes for it. The room around the 48pt cover is 4 above and below in place of 8, set before
// Spotify measures the cell: a row of 56.
//
// The playlist action row keeps its measured height below iOS 26 so its glass chips can draw and respond
// to taps. On iOS 26 and later it collapses, with the actions available from the playlist's ⋯ menu, unless Glass
// playlist chips is on, which shows the row on glass (PlaylistChipsGlass.x).
// The menu uses Spotify's own controls on both paths.
//
// Not every cell of the list is a track row. Under the tracks Spotify puts the extender -- Recommended
// songs, its rows and Refresh (ListUXPlatformConsumers_PlaylistExtenderImpl) -- and its heading and its
// Refresh cell paint the base surface over the field, where the black made bands of them (device,
// trees/continuous/2.txt 2026-09-20). So the paint comes off every cell of the page, the Kit's way, and
// only the row below is a row.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Playlist.h"
#import "Redesigned/Album/Album.h"

// Under the text rather than the whole row, as the Music app draws it, one pixel thick; the trailing end clears the
// page margin.
static const CGFloat kHairlineGap = 12;

static const CGFloat kRowPadding = 4;
static const CGFloat kRowHeight = 56;   // a track row with that padding

static char kRowKey, kTrackRowKey, kArtKey, kArtHolderKey, kTitleKey, kSubtitleKey, kPlayingKey, kLineKey;
// Whether the action row closes up, as of launch.
static BOOL sCollapsesActions;

@interface SGRRowArtHolder : NSObject
@property (nonatomic, weak) UIView *view;
@end

@implementation SGRRowArtHolder
@end

// What a cell's row measured, kept on the cell.
@interface SGRMeasuredRow : NSObject
@property (nonatomic, weak) UIView *row;
@property (nonatomic) CGFloat width;
@property (nonatomic, copy) UIContentSizeCategory textSize;
@end

@implementation SGRMeasuredRow
@end

static char kMeasuredKey;

static UIView *identified(UIView *root, NSString *identifier, const void *cacheKey) {
    return SGRFindByIdentifier(root, identifier, cacheKey);
}

static void clearSurface(UIView *view) {
    UIColor *color = view.backgroundColor;
    if (color && SGIsBaseSurface(color.CGColor)) view.backgroundColor = UIColor.clearColor;
}

static BOOL readsRightToLeft(UIView *row) {
    return row.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

// As long as the cell is wide: the row in it takes a new width only after this pass. `leading` is measured from the
// row's leading edge.
static void applyHairline(UIView *row, UIView *cell, CGFloat leading) {
    SGRLayoutHairline(row, &kLineKey, readsRightToLeft(row) ? SGRSideMargin : leading, MAX(0, cell.bounds.size.width - leading - SGRSideMargin));
}

static void roundThumb(UIView *view) {
    if (view.layer.cornerRadius == SGRRadiusThumb) return;
    view.layer.cornerRadius = SGRRadiusThumb;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    view.clipsToBounds = YES;
}

// Where the artwork has no Encore.ImageView of its own (Track.Row): the holder the picture is drawn in, a private
// class of the row kit that is told by its name. Kept on the row, as the lookups by identifier are.
static UIView *artHolderIn(UIView *row) {
    SGRRowArtHolder *box = objc_getAssociatedObject(row, &kArtHolderKey);
    UIView *cached = box.view;
    if (cached && [cached isDescendantOfView:row]) return cached;
    UIView *found = SGFirstView(row, ^BOOL(UIView *v) {
        return SGClassEndsWith(v.class, @"ImageViewHolder");
    });
    if (found) {
        if (!box) {
            box = [SGRRowArtHolder new];
            objc_setAssociatedObject(row, &kArtHolderKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        box.view = found;
    }
    return found;
}

// A playlist's row is an Encore.ListRow; the songs liked by one artist have a Track.Row of the same kit.
static UIView *rowIn(UIView *cell) {
    return identified(cell, @"Encore.ListRow", &kRowKey) ?: identified(cell, @"Track.Row", &kTrackRowKey);
}

// YES when the cell holds a track row.
static BOOL applyRow(UIView *cell) {
    clearSurface(cell);
    UIView *row = rowIn(cell);
    if (!row) return NO;
    clearSurface(row);

    CGFloat leading = SGRSideMargin + 48 + kHairlineGap;
    UIView *cover = identified(row, @"Encore.ImageView", &kArtKey), *art = cover ?: artHolderIn(row);
    if (art) {
        // Encore's holds the picture and the placeholder, which is transparent once the picture is in. Each is rounded by
        // itself: a holder that clips the two is drawn aside first, for every row on every frame of a scroll.
        if (cover) {
            for (UIView *part in cover.subviews) roundThumb(part);
        } else {
            roundThumb(art);
        }
        CGRect frame = [row convertRect:art.bounds fromView:art];
        CGFloat end = readsRightToLeft(row) ? row.bounds.size.width - CGRectGetMinX(frame) : CGRectGetMaxX(frame);
        if (frame.size.width > 0) leading = end + kHairlineGap;
    }

    UIView *subtitle = identified(row, @"Track.Row.Content.Subtitle", &kSubtitleKey);
    SGForEachView(subtitle, ^(UIView *v) {
        if (![v isKindOfClass:UILabel.class]) return;
        UILabel *label = (UILabel *)v;
        if (![label.textColor isEqual:SGRPageSecondary()]) label.textColor = SGRPageSecondary();
    });

    // A new row has no size in its views before the pass.
    if (UIContentSizeCategoryIsAccessibilityCategory(cell.traitCollection.preferredContentSizeCategory)) [SGCellContent(cell) layoutIfNeeded];
    UIView *title = identified(row, @"Track.Row.Content.Title", &kTitleKey);
    SGRRowPlaceMore(row, title);

    SGRTintPlayingSong(row, title, identified(row, @"Components.UI.PlayIndicator", &kPlayingKey), SGRPlaylistFieldColor(cell));
    applyHairline(row, cell, leading);
    return YES;
}

%hook _TtC35ListUXPlatform_FreeTierPlaylistImpl25ElementCollectionViewCell
// The cell takes another row, which is measured afresh.
- (void)prepareForReuse {
    objc_setAssociatedObject(self, &kMeasuredKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}

- (void)layoutSubviews {
    %orig;
    UIView *cell = (UIView *)self;
    if (!SGRPlaylistHeaderOf(cell)) return;
    SGRClearCellPaint(cell);
    // A track row is not the curation row, so only the other cells are searched for its toolbar.
    if (applyRow(cell)) return;
    SGRPlaylistTakeCuration(cell);
    SGRLiftGrays(cell);
}

- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UIView *row = SGRListRowIn((UIView *)self);
    BOOL padded = row && SGRSetRowPadding(row, kRowPadding);
    // Each time Spotify applies its track list again, which it does over and over while a long one scrolls, every row on
    // screen is asked for its height. One that has said kRowHeight at this width and text size says so without a layout
    // pass.
    UIContentSizeCategory textSize = ((UIView *)self).traitCollection.preferredContentSizeCategory;
    BOOL offered = !padded && fabs(attributes.size.height - kRowHeight) < 0.5 && !UIContentSizeCategoryIsAccessibilityCategory(textSize);
    SGRMeasuredRow *measured = objc_getAssociatedObject(self, &kMeasuredKey);
    if (offered && row && measured.row == row && fabs(measured.width - attributes.size.width) < 0.5
        && [measured.textSize isEqualToString:textSize]) return attributes;
    UICollectionViewLayoutAttributes *result = %orig;
    SGRMeasuredRow *now = nil;
    if (row && rowIn((UIView *)self) && fabs(result.size.height - kRowHeight) < 0.5) {
        now = [SGRMeasuredRow new];
        now.row = row;
        now.width = result.size.width;
        now.textSize = textSize;
    }
    objc_setAssociatedObject(self, &kMeasuredKey, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // A track row, remembered on its cell, is not searched for the action row.
    if (!sCollapsesActions || rowIn((UIView *)self) || !SGRPlaylistCurationIn((UIView *)self)) return result;
    result.size = CGSizeMake(result.size.width, 0);
    // Drawn outside the cell, the row is not cut off with it, and Spotify 9.1.90 leaves it on screen once the closed
    // cell is hidden (simulator, 2026-12-22). The cell itself is reused for other rows, so it is only clipped.
    UIView *content = SGCellContent((UIView *)self);
    if (content == (UIView *)self) content.clipsToBounds = YES;
    else SGRConceal(content);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"redesign playlist: curation pills asked for a height, answered 0"); });
    return result;
}
%end

// The rows of the songs liked by one artist are another cell (a UITableView's, Track.Row painted the base surface)
// with the same row kit in it, so they get the playlist's row: no paint, rounded artwork, the hairline.
%hook SPTEncoreSwipeableTableViewCell
- (void)layoutSubviews {
    %orig;
    UIView *cell = (UIView *)self;
    if (!sgr_playlistRoot || !SGIsInside(cell, sgr_playlistRoot)) return;
    SGRClearCellPaint(cell);
    applyRow(cell);
}
%end

// The list estimates a row at Spotify's 64 while ours measures 56, and each row that comes in then has the whole list's
// rows measured again. So the estimate is 56 too, asked for only while a ListLayout resolves its sections.
static const CGFloat kSpotifyRowEstimate = 64;
static NSInteger sResolvingList;

%group SGRListEstimate
%hook _TtC24ListUXPlatform_LayoutKit10ListLayout
- (void)prepareLayout {
    UIView *list = ((UICollectionViewLayout *)self).collectionView;
    BOOL playlist = list && SGRPlaylistHeaderOf(list);
    sResolvingList += playlist;
    %orig;
    sResolvingList -= playlist;
}
- (void)invalidateLayoutWithContext:(UICollectionViewLayoutInvalidationContext *)context {
    UIView *list = ((UICollectionViewLayout *)self).collectionView;
    BOOL playlist = list && SGRPlaylistHeaderOf(list);
    sResolvingList += playlist;
    %orig;
    sResolvingList -= playlist;
}
%end

%hook NSCollectionLayoutDimension
+ (instancetype)estimatedDimension:(CGFloat)dimension {
    // At the accessibility text sizes the rows keep Spotify's padding.
    if (sResolvingList && NSThread.isMainThread && dimension == kSpotifyRowEstimate
        && !UIContentSizeCategoryIsAccessibilityCategory(UIApplication.sharedApplication.preferredContentSizeCategory)) return %orig(kRowHeight);
    return %orig;
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    if (NSClassFromString(@"_TtC24ListUXPlatform_LayoutKit10ListLayout")) %init(SGRListEstimate);
    sCollapsesActions = !SGBelowiOS26() && !SGHidden(SGRKeyPlaylistGlassChips);
    %init;
    SGRequireClasses(@[@"_TtC35ListUXPlatform_FreeTierPlaylistImpl25ElementCollectionViewCell", @"SPTEncoreSwipeableTableViewCell"]);
}
