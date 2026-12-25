// Album redesign: the track rows on the field, the way the Music app has them -- no surface of their own
// and a hairline from the text's edge between one row and the next.
//
// Tree (trees/clean/album/03.txt:524-575): every row of the page is an Element_List.CollectionViewCell
// holding an Encore.ListRow, id=Components.UI.RetrievalRowElementUI, with the title
// (EncoreConsumerMobile.View.Granular.Title), the artists under it (…Granular.Subtitle) and, at the
// trailing edge, Components.UI.ContextMenuButton. An album row carries no artwork -- every track on the
// page shares the cover the header is already showing -- so the hairline runs from the page's own margin,
// where the text starts.
//
// The row's paint is cleared here rather than left to the Kit's repaint hook, which only hears about a
// color when Spotify sets it and not when a reused cell already carries one.
//
// The row's text is San Francisco at 17 and 13 from where Spotify makes its fonts (Shared/Fonts/Fonts.x), so the element
// framework measures its boxes for it. **The height** is Spotify's own measure too, with other room above and below
// what the row holds (its buttons are 48, which is the least): 52 for a title alone, 61 with a line under it, more as
// the text grows. At the accessibility sizes, where the text is what fills the row, the room is Spotify's.
//
// **The artist line, where it only repeats the album's.** The Music app shows a track's title alone on a
// standard album, so the line goes where AlbumCredits.m finds it says nothing the header does not. It goes by
// alpha on the Subtitle wrapper: Encore sets its inner label's alpha again later, `hidden` inside its stacks
// crashes, and the row keeps the height Spotify measured for it. The title is moved down to the middle of the
// row by a translation, and the playing song's dots before it with it. The explicit badge is a sibling of the line, not inside it, so it is drawn again as a
// picture after the title's text, 4pt on, and the badge itself goes by alpha. After a title too long for that the
// badge stays on the second line, and the title where it is. Right to left, all of it the other way round.
// The row's own accessibility label still names the artists and says explicit; the picture is not an element.
//
// **The play count**, when it is on, takes the second line with the artists (AlbumCounts.m).
//
// **The track number.** The Music app puts one at the leading edge of each row. Spotify's row has none, and its
// element model is Swift, so the number is the row's place in its section of the list (the cell's index path),
// counted from the last cell above it that is no track: the album's first track is item 0, and a disc's first
// comes after its "Disc 2" heading. It is a label
// of the mod's on the row, in a column as wide as "88" in the title's size, right-aligned so that 1 and 2 digits
// end at the same x, and the row's text (title, artists) is moved over by the column and a gap. The number
// fills the row's height, so it is centred whichever of the two layouts above the title has. It is no
// accessibility element: the row's own label stands. At the accessibility text sizes there is no number: Spotify
// stacks the row there, and the title gets the full width.
//
// **Local Files**, on the accounts that have it on this template, gets a playlist's row instead (AlbumLocalRows.m).
//
// Everything changed is put back at the start of the cell's next pass and when the cell is prepared for reuse,
// which also asks for a pass: Spotify can show a cached row again at the same size without one, and the last
// row's state would stay on it.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Album.h"

// Above and below what the row holds: for a title alone, with a line under it, and as in a playlist (Local Files).
static const CGFloat kLonePadding = 2, kLinePadding = 6.5, kCoverPadding = 4;
// Between the end of the title's text and the badge drawn after it.
static const CGFloat kBadgeGap = 4;
// From the end of a hairline to the page's edge, the Music app's; Local Files' end where a playlist's do.
static const CGFloat kHairlineEnd = 20;
// Between the number's column and the text.
static const CGFloat kNumberGap = 12;
// The room of a download mark and an explicit badge before the second line.
static const CGFloat kLateBadges = 34;

static char kMeasuredKey;
static char kPlayingKey, kRowKey, kSubtitleKey, kLineKey, kTitleKey, kBadgeKey, kArtistKey, kChangeKey, kRowSizeKey;
static char kMoreKey, kNumberKey, kTextKey, kTitleViewKey, kBreaksKey, kHeadingKey, kImportRowKey;

static void clearSurface(UIView *view) {
    UIColor *color = view.backgroundColor;
    if (color && SGIsBaseSurface(color.CGColor)) view.backgroundColor = UIColor.clearColor;
}

// Under the text rather than the whole row, as the Music app draws it, one pixel thick; `end` is the room after it. As
// long as the cell is wide: the row in it takes a new width only after this pass. `inset` is the room the track number
// takes at the leading edge, 0 without one.
static void applyHairline(UIView *row, UIView *cell, CGFloat inset, CGFloat end) {
    BOOL rtl = row.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    SGRLayoutHairline(row, &kLineKey, rtl ? end : SGRSideMargin + inset, MAX(0, cell.bounds.size.width - SGRSideMargin - end - inset));
}

#pragma mark - the artist line

// What a row's credit change touched, and what each was before, to be put back.
@interface SGRCreditChange : NSObject
@property (nonatomic, weak) UIView *subtitle, *badge, *count, *playing;
@property (nonatomic, weak) UILabel *title;
@property (nonatomic) CGFloat subtitleAlpha, badgeAlpha;
@property (nonatomic) CGAffineTransform shift;
@property (nonatomic, strong) UIImageView *drawnBadge;
@end

@implementation SGRCreditChange
@end

static BOOL hidesCredits(void) {
    static NSInteger on = -1;
    if (on < 0) on = SGEnabled(SGRKeyAlbumHideTrackArtists);
    return on;
}

static BOOL numbersOn(void) { return SGEnabled(SGRKeyAlbumTrackNumbers); }

// The one label under `view`, itself included, with text in it; nil for none or for more than one.
static UILabel *onlyLabel(UIView *view) {
    __block UILabel *found = nil;
    __block NSUInteger count = 0;
    SGForEachView(view, ^(UIView *v) {
        if (![v isKindOfClass:UILabel.class]) return;
        NSString *text = [((UILabel *)v).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!text.length) return;
        found = (UILabel *)v;
        count++;
    });
    return count == 1 ? found : nil;
}

// The badge as it draws, in a view of its own, kept on the badge with what it looked like: an unplayable row's is grayed.
@interface SGRDrawnBadge : NSObject
@property (nonatomic, copy) NSArray *look;
@property (nonatomic, strong) UIImageView *view;
@end

@implementation SGRDrawnBadge
@end

// All that the picture of the badge depends on.
static NSArray *lookOf(UIView *badge) {
    NSMutableArray *look = [NSMutableArray arrayWithObject:@(badge.traitCollection.displayScale)];
    SGForEachView(badge, ^(UIView *v) {
        UILabel *label = [v isKindOfClass:UILabel.class] ? (UILabel *)v : nil;
        // The badge's own place is not in its picture.
        [look addObject:[NSValue valueWithCGRect:v == badge ? v.bounds : v.frame]];
        [look addObject:@(v.hidden ? 0 : v.alpha)];
        [look addObject:v.backgroundColor ?: NSNull.null];
        [look addObject:(label ? label.textColor : v.tintColor) ?: NSNull.null];
        [look addObject:label.font ?: NSNull.null];
        [look addObject:(label ? label.text : v.layer.contents) ?: NSNull.null];
    });
    return look;
}

static UIImageView *drawnBadgeOf(UIView *badge) {
    static char kDrawnKey;
    SGRDrawnBadge *drawn = objc_getAssociatedObject(badge, &kDrawnKey);
    NSArray *look = lookOf(badge);
    if ([drawn.look isEqualToArray:look]) return drawn.view;
    if (!drawn) {
        drawn = [SGRDrawnBadge new];
        drawn.view = [UIImageView new];
        drawn.view.isAccessibilityElement = NO;
        objc_setAssociatedObject(badge, &kDrawnKey, drawn, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat formatForTraitCollection:badge.traitCollection];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:badge.bounds.size format:format];
    drawn.view.image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [badge.layer renderInContext:context.CGContext];
    }];
    drawn.look = look;
    return drawn.view;
}

// Puts back what the last change took. YES when there was one.
static BOOL restoreCredit(UIView *cell) {
    SGRCreditChange *change = objc_getAssociatedObject(cell, &kChangeKey);
    if (!change) return NO;
    objc_setAssociatedObject(cell, &kChangeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [change.drawnBadge removeFromSuperview];
    change.count.hidden = YES;
    // Each only where it is still this change's: a pass of Spotify's since may have put its own there.
    UILabel *title = change.title;
    if (title && CGAffineTransformEqualToTransform(title.transform, change.shift)) title.transform = CGAffineTransformIdentity;
    if (change.playing && CGAffineTransformEqualToTransform(change.playing.transform, change.shift)) change.playing.transform = CGAffineTransformIdentity;
    if (change.subtitle.alpha == 0) change.subtitle.alpha = change.subtitleAlpha;
    if (change.badge.alpha == 0) change.badge.alpha = change.badgeAlpha;
    return YES;
}

static UIView *titleViewByClass(UIView *row);

// The view that holds the row's title, and in `own` whether it is of the kind Spotify 9.1.90 and later draw
// (titleViewByClass). Asked of each row: the rows of a loading page are of the older kind on every version. The view
// kept by class comes first, as a miss by identifier walks the row on every pass.
static UIView *titleViewOf(UIView *row, BOOL *own) {
    UIView *view = objc_getAssociatedObject(row, &kTitleViewKey);
    *own = [view isDescendantOfView:row];
    if (*own) return view;
    view = SGRFindByIdentifier(row, @"EncoreConsumerMobile.View.Granular.Title", &kTitleKey);
    if (view) return view;
    view = titleViewByClass(row);
    *own = view != nil;
    return view;
}

// The view that holds the row's artists, `own` as titleViewOf gives it: on Spotify 9.1.90 and later the label
// RetrievalRowElementUI.Subtitle.Label. One lookup for the color and for the artist line, which keep the view under
// one key.
static UIView *subtitleViewOf(UIView *row, BOOL own) {
    return SGRFindByIdentifier(row, own ? @"RetrievalRowElementUI.Subtitle.Label" : @"EncoreConsumerMobile.View.Granular.Subtitle", &kSubtitleKey);
}

void SGRAlbumSetArtist(UIView *view, NSString *artist) {
    UIView *page = SGRAlbumPageOf(view);
    NSString *known = objc_getAssociatedObject(page, &kArtistKey);
    if (!page || known == artist || [known isEqualToString:artist]) return;
    objc_setAssociatedObject(page, &kArtistKey, artist, OBJC_ASSOCIATION_COPY_NONATOMIC);
    // The rows on screen were laid out against the artist before; the rest are laid out as they come.
    if (hidesCredits() || numbersOn()) SGRAlbumLayRows(page);
}

void SGRAlbumLayRows(UIView *page) {
    SGForEachView(page, ^(UIView *v) {
        if ([v isKindOfClass:%c(_TtC12Element_List18CollectionViewCell)]) [v setNeedsLayout];
    });
}

// The title alone in the middle of the row, with the badge drawn after its text. `inset` as applyCredit has it.
static void liftTitle(SGRCreditChange *change, UIView *row, UILabel *title, BOOL own, CGFloat inset) {
    // Tree of 9.1.90's album page: the badge is a view of the class …BadgesView.ExplicitBadge beside the artists.
    UIView *badge = own ? SGFindRemembered(row, &kBadgeKey, ^BOOL(UIView *v) { return SGClassNamed(v.class, @"ExplicitBadge"); })
                        : SGRFindByIdentifier(row, @"Components.UI.ExplicitIcon", &kBadgeKey);
    if (badge && (badge.hidden || badge.alpha < 0.01 || CGRectIsEmpty(badge.bounds))) badge = nil;
    CGSize size = badge.bounds.size;
    CGFloat width = title.bounds.size.width, text = 0;
    if (badge) {
        text = ceil([title textRectForBounds:CGRectMake(0, 0, CGFLOAT_MAX, CGFLOAT_MAX) limitedToNumberOfLines:1].size.width);
        // The drawn badge sits on the row, out of the text's mask, so it has to end where that does. One that does not
        // stays on the second line, and the title over it.
        if (title.textAlignment == NSTextAlignmentCenter || text + kBadgeGap + size.width + inset > width) return;
    }

    CGFloat scale = row.window.screen.scale ?: UIScreen.mainScreen.scale;
    CGPoint centre = [title.superview convertPoint:title.center toView:row];
    CGFloat dy = round((CGRectGetMidY(row.bounds) - centre.y) * scale) / scale;
    change.title = title;
    change.shift = CGAffineTransformMakeTranslation(0, dy);
    title.transform = change.shift;
    // The dots of the playing song stand before the title, and are there, hidden, in every row.
    change.playing = SGRFindByIdentifier(row, @"Components.UI.PlayIndicator", &kPlayingKey);
    change.playing.transform = change.shift;

    if (badge) {
        UIImageView *drawn = drawnBadgeOf(badge);
        BOOL rtl = title.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        BOOL textAtRight = title.textAlignment == NSTextAlignmentRight || (title.textAlignment == NSTextAlignmentNatural && rtl);
        CGFloat x = textAtRight ? width - text - kBadgeGap - size.width : text + kBadgeGap;
        CGRect inTitle = CGRectMake(x, (title.bounds.size.height - size.height) / 2, size.width, size.height);
        // Through the title, whose transform the conversion takes along.
        drawn.frame = [title convertRect:inTitle toView:row];
        [row addSubview:drawn];
        change.drawnBadge = drawn;
        change.badge = badge;
        change.badgeAlpha = badge.alpha;
        badge.alpha = 0;
    }

    static BOOL logged;
    if (!logged) {
        logged = YES;
        SGLog(@"redesign album: a track's artist line hidden as the album's, badge %@", badge ? @"moved up" : @"none");
    }
}

// One more pass for a row whose title was moving, once that is over: none of Spotify's follows a phone's turn.
static void layAgain(UIView *cell, CFTimeInterval after) {
    static char kAgainKey;
    if (objc_getAssociatedObject(cell, &kAgainKey)) return;
    objc_setAssociatedObject(cell, &kAgainKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weak = cell;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(after * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *row = weak;
        if (!row) return;
        // Before the pass, which asks for another should the title still be moving.
        objc_setAssociatedObject(row, &kAgainKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [row setNeedsLayout];
        [row layoutIfNeeded];
    });
}

// What the row's second line shows: Spotify's artists, the play count over them, or nothing where they only repeat the
// album's. `inset` is the room the track number took (applyNumber), which the row's text loses at its far end to a mask.
static void applyCredit(UIView *cell, UIView *row, UIView *page, CGFloat inset) {
    NSString *album = hidesCredits() ? objc_getAssociatedObject(page, &kArtistKey) : nil;
    BOOL coming;
    NSString *count = SGRAlbumCountOf(page, row, &coming);
    if (!album && !count) return;
    // The content's own pass first: a new row has no size in its text before it.
    [((UICollectionViewCell *)cell).contentView layoutIfNeeded];
    BOOL own;
    UILabel *title = onlyLabel(titleViewOf(row, &own));
    UIView *subtitle = subtitleViewOf(row, own);
    UILabel *artist = onlyLabel(subtitle);
    if (!title || !artist) return;
    BOOL repeats = SGRCreditRepeatsAlbum(album, artist.text, title.text);
    if (!repeats && !count) return;
    if (!CGAffineTransformIsIdentity(title.transform)) return;
    // Mid animation the title's frame is not where it is going.
    NSString *moving = title.layer.animationKeys.firstObject;
    if (moving) {
        // It starts only when this pass is over, so it ends a little later than its own time from now.
        layAgain(cell, [title.layer animationForKey:moving].duration + 0.1);
        return;
    }

    SGRCreditChange *change = [SGRCreditChange new];
    change.subtitle = subtitle;
    change.subtitleAlpha = subtitle.alpha;
    subtitle.alpha = 0;
    objc_setAssociatedObject(cell, &kChangeKey, change, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (count) {
        CGRect place = [title convertRect:title.bounds toView:row];
        BOOL rtl = title.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        // The count first, as a long list of artists is cut at its end.
        change.count = SGRAlbumLayCount(row, artist, repeats ? count : [NSString stringWithFormat:@"%@ • %@", count, artist.text],
                                        rtl ? place.origin.x + inset : CGRectGetMaxX(place) - inset);
    } else if (!coming) {   // the line kept for a count to come, or the title would move twice
        liftTitle(change, row, title, own, inset);
    }
}

// Sets the room above and below what the row holds, for one line or two. YES when it changed.
static BOOL padRow(UIView *cell, UIView *row, UIView *page) {
    UIView *list = SGRListRowIn(cell);
    if (!list) return NO;
    if (SGRAlbumIsLocalFiles(page)) return SGRSetRowPadding(list, kCoverPadding);
    // A loading row takes the height most of the page's songs will have, so the list stands still when they come.
    if ([row.accessibilityIdentifier hasSuffix:@"RetrievalRowLoadingElementUI"]) return SGRSetRowPadding(list, hidesCredits() ? kLonePadding : kLinePadding);
    BOOL own, coming;
    UILabel *title = onlyLabel(titleViewOf(row, &own)), *artist = onlyLabel(subtitleViewOf(row, own));
    BOOL lone = !SGRAlbumCountOf(page, row, &coming) && !coming && artist
        && SGRCreditRepeatsAlbum(hidesCredits() ? objc_getAssociatedObject(page, &kArtistKey) : nil, artist.text, title.text);
    return SGRSetRowPadding(list, lone ? kLonePadding : kLinePadding);
}

#pragma mark - the track number

static void restoreNumber(UIView *row) {
    UIView *text = objc_getAssociatedObject(row, &kTextKey);
    if (text) {
        text.transform = CGAffineTransformIdentity;
        text.layer.mask = nil;
        objc_setAssociatedObject(row, &kTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [(UIView *)objc_getAssociatedObject(row, &kNumberKey) removeFromSuperview];
}

// Spotify 9.1.90 and later draw the row with views of their own that carry no identifier
// (RetrievalRowElementUI.TitleView in the tree of their album page): the title's is found by its class, and kept on
// the row, where titleViewOf reads it first.
static UIView *titleViewByClass(UIView *row) {
    UIView *found = SGFirstView(row, ^BOOL(UIView *v) {
        return SGClassEndsWith(v.class, @"RetrievalRowElementUI9TitleView");
    });
    objc_setAssociatedObject(row, &kTitleViewKey, found, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return found;
}

// The list's headings, by section: a two-disc album has a "Disc 1" and a "Disc 2" heading among its tracks, in the
// same kind of cell and content as a track (The Wall: the headings are items 0 and 14, each a
// Components.UI.SectionHeadingHome), and each disc counts from 1. A heading is known once its cell has been laid
// out, which a list scrolled from its top has done before the tracks under it show; a list that lands under a
// heading it never laid out counts on from the disc before until the heading shows. Kept on the list, since the
// page has others.
static NSMutableIndexSet *breaks(UICollectionView *list, NSInteger section, BOOL make) {
    NSMutableDictionary<NSNumber *, NSMutableIndexSet *> *all = objc_getAssociatedObject(list, &kBreaksKey);
    if (!all && make) {
        all = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(list, &kBreaksKey, all, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!all[@(section)] && make) all[@(section)] = [NSMutableIndexSet indexSet];
    return all[@(section)];
}

// For a cell of the track list that holds no track row.
static void noteBreak(UICollectionViewCell *cell, BOOL again) {
    if (!numbersOn() || !SGRFindByIdentifier(cell, @"Components.UI.SectionHeadingHome", &kHeadingKey)) return;
    UICollectionView *list = (UICollectionView *)cell.superview;
    NSIndexPath *path = [list isKindOfClass:UICollectionView.class] ? [list indexPathForCell:cell] : nil;
    if (!path) {
        // A cell laid out as the list hands it out is not in the list yet, and a heading is not laid out again
        // ("Disc 2" came in unnoticed, and its first track was 15).
        if (again) return;
        __weak UICollectionViewCell *weak = cell;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weak) noteBreak(weak, YES);
        });
        return;
    }
    NSMutableIndexSet *known = breaks(list, path.section, YES);
    if ([known containsIndex:path.item]) return;
    [known addIndex:path.item];
    // The tracks under it that were numbered before it was known.
    for (UICollectionViewCell *other in list.visibleCells) {
        if (other != cell) [other setNeedsLayout];
    }
}

// Whether anything drawn under `view` may go on further than `limit` from the start of `text`. A label counts with the whole of
// its text: a row that is used again has its new text before its new layout.
static BOOL mayDrawPast(UIView *view, UIView *text, CGFloat limit, BOOL rtl) {
    CGFloat width = text.bounds.size.width;
    for (UIView *sub in view.subviews) {
        if (sub.hidden || sub.alpha == 0) continue;
        CGRect box = [text convertRect:sub.bounds fromView:sub];
        CGFloat start = rtl ? width - CGRectGetMaxX(box) : CGRectGetMinX(box), end = start + box.size.width;
        BOOL draws = sub.layer.contents || CGColorGetAlpha(sub.layer.backgroundColor) > 0 || sub.layer.class != CALayer.class;
        if ([sub isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)sub;
            // One set from its middle or its end, as a badge's letter is, stays in its box.
            draws = YES;
            if (label.textAlignment == NSTextAlignmentNatural || label.textAlignment == (rtl ? NSTextAlignmentRight : NSTextAlignmentLeft)) {
                CGRect all = CGRectMake(0, 0, CGFLOAT_MAX, CGFLOAT_MAX);
                end = start + [label textRectForBounds:all limitedToNumberOfLines:label.numberOfLines].size.width;
            }
        }
        if (draws && end > limit) return YES;
        if (mayDrawPast(sub, text, limit, rtl)) return YES;
    }
    return NO;
}

// Gives the row its number and makes room for it. Returns the room taken at the leading edge, 0 for none.
//
// Nothing of Spotify's layout is changed: a frame set inside its list row is put back by the row's next layout, and
// setting it again from there never settles (the app hung in a layout loop). The row's text, the title and the
// artists together, is moved over by a transform, which a layout leaves alone, and loses the same width at its far
// end to a mask, faded over the last of it, so that a title long enough to fill the row stops short of ⋯.
static CGFloat applyNumber(UICollectionViewCell *cell, UIView *row, UIView *page) {
    UILabel *title = nil;
    NSIndexPath *path = nil;
    UICollectionView *list = (UICollectionView *)cell.superview;
    // A podcast's episode page is the same template, and has no artist line for the header to have read.
    if (numbersOn() && !UIContentSizeCategoryIsAccessibilityCategory(row.traitCollection.preferredContentSizeCategory)
        && objc_getAssociatedObject(page, &kArtistKey)) {
        path = [list isKindOfClass:UICollectionView.class] ? [list indexPathForCell:cell] : nil;
        BOOL own;
        title = onlyLabel(titleViewOf(row, &own));
    }
    // The text's own stack: the widest box around the title that is still narrower than the row's content, which
    // holds ⋯ as well. Before the row's first layout there is none to tell.
    UIView *text = title;
    while (text.superview && text.superview != row && text.superview.bounds.size.width <= text.bounds.size.width + 0.5) text = text.superview;
    if (!path || !text || text.superview == row || text.bounds.size.width <= 0) {
        restoreNumber(row);
        return 0;
    }
    UIView *was = objc_getAssociatedObject(row, &kTextKey);
    if (was != text) {
        restoreNumber(row);
        objc_setAssociatedObject(row, &kTextKey, text, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UILabel *number = objc_getAssociatedObject(row, &kNumberKey);
    if (!number) {
        number = [UILabel new];
        number.isAccessibilityElement = NO;
        // The row can shrink with no pass of its cell after it (rowResized), and the number stays in its middle.
        number.autoresizingMask = UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(row, &kNumberKey, number, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // The font and the room a digit takes in it, measured again only for another font of the title.
    static CGFloat digit;
    static UIFont *font;
    UIFont *digitsFont = SGRMonospacedDigitsFont(title.font);
    if (![font isEqual:digitsFont]) {
        font = digitsFont;
        digit = [@"8" sizeWithAttributes:@{NSFontAttributeName: font}].width;
    }
    // One column for the whole album: room for its last track's number, and for two digits in a short one.
    CGFloat column = ceil(digit * MAX(2, @([list numberOfItemsInSection:path.section]).stringValue.length));
    number.font = font;
    number.textColor = SGRPageSecondary();
    NSMutableIndexSet *known = breaks(list, path.section, NO);
    // No headings is no set, and a message to nil answers 0, not NSNotFound.
    NSUInteger heading = known ? [known indexLessThanIndex:path.item] : NSNotFound;
    NSString *digits = @(heading == NSNotFound ? path.item + 1 : path.item - heading).stringValue;
    if (![number.text isEqualToString:digits]) number.text = digits;
    CGFloat inset = column + kNumberGap;
    BOOL rtl = row.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    number.textAlignment = rtl ? NSTextAlignmentLeft : NSTextAlignmentRight;

    // Where Spotify laid the text: where it is now, less what this moved it by.
    CGRect place = CGRectOffset([row convertRect:text.bounds fromView:text], -text.transform.tx, 0);
    CGFloat shift = rtl ? -inset : inset;
    if (text.transform.tx != shift) text.transform = CGAffineTransformMakeTranslation(shift, 0);
    CGRect frame = CGRectMake(rtl ? CGRectGetMaxX(place) - column : place.origin.x, 0, column, row.bounds.size.height);
    if (!CGRectEqualToRect(number.frame, frame)) number.frame = frame;
    if (number.superview != row) [row addSubview:number];

    CAGradientLayer *mask = (CAGradientLayer *)text.layer.mask;
    // A masked text is drawn aside first, for every row on every frame of a scroll, and most end before the fade. Two badges
    // that come before the second line later still fit.
    if (!mayDrawPast(text, text, text.bounds.size.width - inset - kLateBadges, rtl)) {
        if (mask) text.layer.mask = nil;
        return inset;
    }
    if (![mask isKindOfClass:CAGradientLayer.class]) {
        mask = [CAGradientLayer layer];
        mask.colors = @[(id)UIColor.blackColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.clearColor.CGColor];
        text.layer.mask = mask;
    }
    // The fade stands in the empty room before the ⋯, so a line that just fits is whole.
    CGFloat width = text.bounds.size.width, whole = (width - inset) / width, fade = kNumberGap / width;
    // Over and under the text too: a second line's letters reach past its box (SGRLabelRoom.x).
    CGRect shown = CGRectInset(text.bounds, 0, -SGRGrid);
    if (CGRectEqualToRect(mask.frame, shown) && mask.startPoint.x == (rtl ? 1 : 0) && [mask.locations[1] isEqual:@(MAX(0, whole))]) return inset;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.frame = shown;
    mask.startPoint = CGPointMake(rtl ? 1 : 0, 0.5);
    mask.endPoint = CGPointMake(rtl ? 0 : 1, 0.5);
    mask.locations = @[@0, @(MAX(0, whole)), @(MAX(0, whole + fade))];
    [CATransaction commit];
    return inset;
}

// At the accessibility text sizes Spotify stacks the row, and ⋯ stands under the start of the title. It goes to the
// trailing edge, where it is at every other size.
void SGRRowPlaceMore(UIView *row, UIView *title) {
    UIView *more = SGRFindByIdentifier(row, @"Components.UI.ContextMenuButton*", &kMoreKey);
    while (more.superview && ![title isDescendantOfView:more.superview]) more = more.superview;
    if (!more.superview || !title) return;
    CGFloat x = 0;
    if (UIContentSizeCategoryIsAccessibilityCategory(row.traitCollection.preferredContentSizeCategory)) {
        BOOL rtl = SGRRightToLeft(row);
        CGFloat half = more.bounds.size.width / 2;
        x = rtl ? half - more.center.x : more.superview.bounds.size.width - half - more.center.x;
    }
    if (more.transform.tx != x) more.transform = CGAffineTransformMakeTranslation(x, 0);
}

#pragma mark - the rows

// The size the row had at its pass, for rowResized.
static void noteSize(UIView *row) {
    NSValue *sized = objc_getAssociatedObject(row, &kRowSizeKey);
    if (sized && CGSizeEqualToSize(sized.CGSizeValue, row.bounds.size)) return;
    objc_setAssociatedObject(row, &kRowSizeKey, [NSValue valueWithCGSize:row.bounds.size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void applyRow(UIView *cell, UIView *page) {
    clearSurface(cell);
    UIView *row = SGRFindByIdentifier(cell, @"Components.UI.RetrievalRow*", &kRowKey);
    if (!row) {
        if (SGRAlbumIsLocalFiles(page) && SGRAlbumGlassImport((UICollectionViewCell *)cell)) {
            // Its cell has one pass, with the row still 0x0: the row's own brings the next.
            UIView *import = SGRFindByIdentifier(cell, @"Encore.ListRow", &kImportRowKey);
            if (import) noteSize(import);
        }
        noteBreak((UICollectionViewCell *)cell, NO);
        return;
    }
    for (UIView *v = row; v; v = v.superview) {
        clearSurface(v);
        if (v == cell) break;
    }

    if (SGRAlbumIsShow(page)) {
        SGRShowDressRow((UICollectionViewCell *)cell, row);
        SGRTintPlayingRow(row, SGRAlbumFieldColor(cell));
        return;
    }

    // Measured before the page knew its artist, or before a count came.
    if (padRow(cell, row, page)) {
        objc_setAssociatedObject(cell, &kMeasuredKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cell invalidateIntrinsicContentSize];
    }

    BOOL own;
    UIView *title = titleViewOf(row, &own);
    UIView *subtitle = subtitleViewOf(row, own);
    SGForEachView(subtitle, ^(UIView *v) {
        if (![v isKindOfClass:UILabel.class]) return;
        UILabel *label = (UILabel *)v;
        if (![label.textColor isEqual:SGRPageSecondary()]) label.textColor = SGRPageSecondary();
    });

    SGRTintPlayingSong(row, title, SGRFindByIdentifier(row, @"Components.UI.PlayIndicator", &kPlayingKey), SGRAlbumFieldColor(cell));
    // Before the artist line, which measures the title in the room that is left.
    CGFloat inset = applyNumber((UICollectionViewCell *)cell, row, page);
    if (!SGRAlbumIsLocalFiles(page)) SGRRowPlaceMore(row, title);
    if (own && SGRAlbumIsLocalFiles(page)) {
        // The content's own pass first: a new row has no size in its text before it.
        [((UICollectionViewCell *)cell).contentView layoutIfNeeded];
        inset = SGRAlbumPlaceLocalRow(row, title, subtitle);
    }
    applyHairline(row, cell, inset, SGRAlbumIsLocalFiles(page) ? SGRSideMargin : kHairlineEnd);
    applyCredit(cell, row, page, inset);
    noteSize(row);
}

static void layOutCellOf(UIView *view) {
    for (UIView *v = view.superview; v; v = v.superview) {
        if (![v isKindOfClass:%c(_TtC12Element_List18CollectionViewCell)]) continue;
        [v setNeedsLayout];
        return;
    }
}

// The row can change size with no layout of its cell: the first row of an album is laid out 150 pt tall while the page
// settles and then shrinks to 60, which left its hairline 90 pt down and the badge moved up beside its title 45 pt
// under it, over the next row (the line at y 149.5 in a row 60 tall). A row of ours that has changed size since its
// pass lays its cell out again.
static void rowResized(UIView *row) {
    NSValue *was = objc_getAssociatedObject(row, &kRowSizeKey);
    if (!was || CGSizeEqualToSize(was.CGSizeValue, row.bounds.size)) return;
    // The cell's pass does not always follow, as a disc's first rows come in: the line goes along at once.
    CALayer *line = objc_getAssociatedObject(row, &kLineKey);
    if (line) SGRLayoutHairline(row, &kLineKey, line.frame.origin.x, line.frame.size.width);
    layOutCellOf(row);
}

// A badge that comes or goes (a download that ends) lays out the row's second line alone.
static void subtitleLaidOut(UIView *view) {
    UIView *artists = SGRFindByIdentifier(view, @"RetrievalRowElementUI.Subtitle.Label", &kSubtitleKey);
    if (artists && SGRAlbumLocalLineChanged(artists)) layOutCellOf(view);
}

#pragma mark - the cells

// Which cells of Element_List belong to an album's track list, answered once per content class: the same
// cell class carries Home's sections and the album's footer too, and a walk up to the page on every pass of
// every cell is what the answer is cached to avoid.
static BOOL isTrackContent(UIView *content) {
    return SGClassNamed(object_getClass(content), @"RetrievalListStructuredData");
}

// What a song's cell measured, kept on the cell, and all of the row that its height comes from.
@interface SGRMeasuredSong : NSObject
@property (nonatomic, weak) UIView *row;
@property (nonatomic) CGSize size;
@property (nonatomic) NSUInteger mark;
@end

@implementation SGRMeasuredSong
@end

// The views under `view` that take part in its height: which there are, which are hidden, and each label's text and font.
static NSUInteger measureMark(UIView *view) {
    NSUInteger mark = (NSUInteger)(__bridge void *)view;
    if (view.hidden) return mark * 31 + 1;
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        mark = ((mark * 31 + label.text.hash) * 31 + label.font.hash) * 31 + (NSUInteger)label.numberOfLines;
    }
    for (UIView *sub in view.subviews) mark = mark * 31 + measureMark(sub);
    return mark;
}

// A row says it is 56 tall at the least, and Spotify's cell takes that over a lower measure.
%hook _TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow
- (CGSize)intrinsicContentSize {
    CGSize size = %orig;
    if (SGRRowPadded((UIView *)self)) size.height = UIViewNoIntrinsicMetric;
    return size;
}
%end

%hook _TtC12Element_List18CollectionViewCell
- (void)layoutSubviews {
    restoreCredit((UIView *)self);
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (!isTrackContent(cell.contentView.subviews.firstObject)) return;
    UIView *page = SGRAlbumPageOf(cell);
    if (page) applyRow(cell, page);
}

- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (isTrackContent(cell.contentView.subviews.firstObject)) {
        UIView *page = SGRAlbumPageOf(cell);
        UIView *row = page && !SGRAlbumIsShow(page) ? SGRFindByIdentifier(cell, @"Components.UI.RetrievalRow*", &kRowKey) : nil;
        if (row) {
            BOOL padded = padRow(cell, row, page);
            // Every row on screen is asked for its height each time one comes in or the header grows, some 25 times each
            // while an album opens (9.2.10, 2026-12-25). One offered the height it has said says it again without a layout.
            NSUInteger mark = measureMark(row);
            SGRMeasuredSong *known = objc_getAssociatedObject(cell, &kMeasuredKey);
            if (!padded && known.row == row && known.mark == mark && CGSizeEqualToSize(known.size, attributes.size)) return attributes;
            UICollectionViewLayoutAttributes *result = %orig;
            if (!known) objc_setAssociatedObject(cell, &kMeasuredKey, (known = [SGRMeasuredSong new]), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            known.row = row;
            known.size = result.size;
            known.mark = mark;
            return result;
        }
        // Import, among Local Files.
        if (page && SGRAlbumIsLocalFiles(page) && SGRListRowIn(cell)) SGRSetRowPadding(SGRListRowIn(cell), kCoverPadding);
    }
    return %orig;
}

- (void)prepareForReuse {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    objc_setAssociatedObject(cell, &kMeasuredKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL restored = restoreCredit(cell);
    if (isTrackContent(cell.contentView.subviews.firstObject)) {
        UIView *row = SGRFindByIdentifier(cell, @"Components.UI.RetrievalRow*", &kRowKey);
        if (row) restoreNumber(row);
        restored = YES;
    }
    if (restored) [cell setNeedsLayout];
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC12Element_List18CollectionViewCell", @"_TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow"]);
    SGRPassView(NSClassFromString(@"_TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow"), ^(UIView *v) { rowResized(v); });
    SGRPassView(NSClassFromString(@"_TtCC36CreativeWorkPlatform_RetrievalRowKit21RetrievalRowElementUI12SubtitleView"), ^(UIView *v) { subtitleLaidOut(v); });
}
