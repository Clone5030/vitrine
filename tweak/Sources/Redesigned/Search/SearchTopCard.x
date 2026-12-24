// Search redesign: the first result as a card, on the page typed into and on the results page. Spotify's own row stays and
// does the work (its tap, long press, Follow, add and ⋯ buttons, VoiceOver): its cell grows, a filled card goes behind it,
// its cover is scaled up, and its two lines of text are drawn larger in the place of its own. Off with the switch (read
// at launch).
//
// Tree (9.1.78, typing and results recorded 2026-12-21): both pages list in a Search_FeatureImpl.TouchCancellingCollectionView,
// the results page's with id=search.results, the typed page's under a view with id=AutocompleteSERPViewController. A row is
// an Element_List.CollectionViewCell {402, 64} whose content view's class names EntityElementProps on the typed page, with
// AutocompleteQuery in it for a suggestion, and MainSERPListContentStructure on the results page, whose headers and
// carousels have it too. A result has an id=...RowSearch view, and in it one stack holds the 48x48 cover, the text's
// column and the buttons.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRRestingCovers.h"
#import "Redesigned/Home/Home.h"
#import "Settings/SGModPage.h"
#import "Search.h"

static const CGFloat kCover = 48, kCardCover = 64;   // Spotify's cover, and the card's
static const CGFloat kCardHeight = 96;
static const CGFloat kCardInset = 12;                // the card's edge to its cover, and to the last button
static const CGFloat kCardGap = 4;                   // over and under the card in its cell
static const CGFloat kTallestRow = 70;               // Spotify's row is 64
static const CGFloat kRowMargin = 16;                // Spotify's margin inside the row
// Spotify lists five suggestions at most over the results (9.1.78); no row after this one is looked at.
static const NSInteger kLastRowLookedAt = 10;

static char kCardKey, kTopKey, kSuggestionsKey;

@interface SGRSearchResultAlbum : NSObject
+ (NSArray<NSString *> *)albumIn:(UIView *)element;
@end

static BOOL isResultRow(UICollectionViewCell *cell) {
    Class content = object_getClass(cell.contentView);
    return (SGClassNamed(content, @"EntityElementProps") || SGClassNamed(content, @"MainSERPListContentStructure")) && !SGRSearchIsSuggestionRow(cell);
}

BOOL SGRSearchIsSuggestionRow(UICollectionViewCell *cell) {
    return SGClassNamed(object_getClass(cell.contentView), @"AutocompleteQuery");
}

BOOL SGRSearchIsTypedList(UIView *list) {
    return [list.superview.accessibilityIdentifier isEqualToString:@"AutocompleteSERPViewController"];
}

// A cell that shows a result, by the identifier of Spotify's row in it, and not a header or a carousel.
static BOOL showsResult(UICollectionViewCell *cell) {
    return SGFirstView(cell.contentView, ^BOOL(UIView *v) { return [v.accessibilityIdentifier hasSuffix:@"RowSearch"]; }) != nil;
}

// Which rows of a typed page's list are suggestions, as their cells were last placed: they are in one section with the
// results, and a row's own cell does not say what the row before it is, which may be scrolled off.
static NSMutableIndexSet *suggestionsOf(UICollectionView *list) {
    NSMutableIndexSet *rows = objc_getAssociatedObject(list, &kSuggestionsKey);
    if (rows) return rows;
    rows = [NSMutableIndexSet indexSet];
    objc_setAssociatedObject(list, &kSuggestionsKey, rows, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return rows;
}

// The first result: the first row of the results page, and on the typed page the first after the suggestions.
static BOOL isTopResult(UICollectionViewCell *cell, NSIndexPath *path) {
    UICollectionView *list = (UICollectionView *)cell.superview;
    if (!path || path.section != 0 || path.item > kLastRowLookedAt || ![list isKindOfClass:UICollectionView.class]) return NO;
    if ([list.accessibilityIdentifier isEqualToString:SGRSearchResultsIdentifier]) return path.item == 0;
    if (!SGRSearchIsTypedList(list)) return NO;
    return path.item == 0 || [suggestionsOf(list) containsIndex:path.item - 1];
}

// A new query can keep a result and move it to or from the top, and the list then keeps the height it had for it.
static void checkTop(UICollectionViewCell *cell, NSIndexPath *path) {
    BOOL top = isTopResult(cell, path), was = objc_getAssociatedObject(cell, &kTopKey) != nil;
    if (top == was) return;
    objc_setAssociatedObject(cell, &kTopKey, top ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (top != (objc_getAssociatedObject(cell, &kCardKey) != nil)) [cell invalidateIntrinsicContentSize];
}

// Notes what the row at `path` is, for the row after it, which is asked again when that changed.
static void noteRow(UICollectionViewCell *cell, NSIndexPath *path, BOOL suggestion) {
    UICollectionView *list = (UICollectionView *)cell.superview;
    if (!path || path.section != 0 || path.item > kLastRowLookedAt || ![list isKindOfClass:UICollectionView.class]) return;
    NSMutableIndexSet *rows = suggestionsOf(list);
    if ([rows containsIndex:path.item] == suggestion) return;
    if (suggestion) [rows addIndex:path.item];
    else [rows removeIndex:path.item];
    NSIndexPath *next = [NSIndexPath indexPathForItem:path.item + 1 inSection:0];
    UICollectionViewCell *after = [list cellForItemAtIndexPath:next];
    if (after && isResultRow(after)) checkTop(after, next);
}

// The card of one cell: the fill behind the row, and the two lines over it. Kept on the cell while it is the first result.
@interface SGRSearchTopCard : NSObject
@property (nonatomic, strong) UIView *fill;
@property (nonatomic, strong) UILabel *title, *subtitle;
@property (nonatomic, weak) UIView *cover, *column;   // Spotify's own
@property (nonatomic, weak) UIImageView *picture;     // the one in the cover
@property (nonatomic, copy) NSArray *read;            // what the two lines were made from
@property (nonatomic, weak) UIImage *tinted;          // the cover the fill took its color from
@property (nonatomic) BOOL looksAgain;                // the row had no cover or column yet, and is laid out again
@property (nonatomic) CGFloat natural;                // the row's own height
@end

@implementation SGRSearchTopCard {
    __weak UICollectionViewCell *_cell;
}

- (instancetype)initWithCell:(UICollectionViewCell *)cell {
    if (!(self = [super init])) return nil;
    _cell = cell;
    _fill = [UIView new];
    _fill.backgroundColor = SGRElevated(SGRNeutralField());
    _fill.layer.cornerRadius = SGRRadiusCard;
    _fill.layer.cornerCurve = kCACornerCurveContinuous;
    // The row is shorter than the card: a tap above or below it is a tap on it.
    [_fill addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
    _title = [UILabel new];
    _title.textColor = SGRPrimary();
    _subtitle = [UILabel new];
    _subtitle.textColor = SGRSecondary();
    // The row says both, and takes the touches.
    for (UILabel *label in @[_title, _subtitle]) label.isAccessibilityElement = NO;
    return self;
}

- (void)tapped {
    UICollectionViewCell *cell = _cell;
    if (cell) SGRActivate(cell.contentView);
}

@end

// The text one of Spotify's labels shows, for a label of a result's text; nil for a badge's, and with nothing in it.
static NSString *textOf(UIView *view) {
    if (!SGClassIs(view.class, @"SPTEncoreLabel") || ![view.accessibilityIdentifier isEqualToString:@"Encore.Label"]) return nil;
    for (UIView *sub in view.subviews) if ([sub isKindOfClass:UILabel.class] && ((UILabel *)sub).text.length) return ((UILabel *)sub).text;
    return nil;
}

// The row's cover and the column its text is in; NO before the row is laid out, and for one with neither, which the card
// leaves as it is.
static BOOL findParts(SGRSearchTopCard *card, UIView *content) {
    if (card.cover && card.column && [card.cover isDescendantOfView:content] && [card.column isDescendantOfView:content]) return YES;
    UIView *cover = SGFirstView(content, ^BOOL(UIView *v) {
        return v.clipsToBounds && fabs(v.bounds.size.width - kCover) < 0.5 && fabs(v.bounds.size.height - kCover) < 0.5;
    });
    UIView *column = cover ? SGFirstView(content, ^BOOL(UIView *v) { return textOf(v) != nil; }) : nil;
    while (column && ![cover isDescendantOfView:column.superview]) column = column.superview;
    if (!column) return NO;
    card.cover = cover;
    card.column = column;
    return YES;
}

// The column's lines: Spotify's first text is the title, the next the line under it, with its mark for explicit content.
static void readText(SGRSearchTopCard *card) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    __block BOOL explicitMark = NO;
    SGForEachView(card.column, ^(UIView *v) {
        NSString *text = textOf(v);
        BOOL mark = !text && [v.accessibilityIdentifier isEqualToString:@"Components.UI.ExplicitIcon"];
        if ((!text && !mark) || !SGShownUnder(v, card.column)) return;
        if (mark) explicitMark = YES;
        else [lines addObject:text];
    });
    NSString *title = lines.firstObject, *under = lines.count > 1 ? lines[1] : @"";
    NSArray *read = @[title ?: @"", under, @(explicitMark)];
    if ([read isEqualToArray:card.read]) return;
    SGRRestingCoversMoved();
    card.read = read;
    card.title.text = title;
    NSMutableAttributedString *subtitle = [[NSMutableAttributedString alloc] initWithString:under];
    if (explicitMark) {
        NSTextAttachment *e = [NSTextAttachment textAttachmentWithImage:[[UIImage systemImageNamed:@"e.square.fill"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
        [subtitle insertAttributedString:[[NSAttributedString alloc] initWithString:@" "] atIndex:0];
        [subtitle insertAttributedString:[NSAttributedString attributedStringWithAttachment:e] atIndex:0];
    }
    card.subtitle.attributedText = subtitle;
}

// The fill takes its color from the cover, which often lands after the row is laid out.
static void tint(SGRSearchTopCard *card, UIImage *image) {
    if (!image || image == card.tinted) return;
    card.tinted = image;
    __weak SGRSearchTopCard *weakCard = card;
    SGRHomeTintForCover(image, ^(UIColor *color) {
        SGRSearchTopCard *strongCard = weakCard;
        if (!strongCard || strongCard.tinted != image || !color) return;
        SGRAnimate(SGRMotionFade, ^{ strongCard.fill.backgroundColor = SGRElevated(color); }, nil);
    });
}

static void followCover(SGRSearchTopCard *card) {
    if (card.picture && [card.picture isDescendantOfView:card.cover]) return;
    UIImageView *picture = (UIImageView *)SGFirstView(card.cover, ^BOOL(UIView *v) {
        return [v isKindOfClass:UIImageView.class] && v.bounds.size.width >= 40;
    });
    if (!picture) return;
    card.picture = picture;
    __weak SGRSearchTopCard *weakCard = card;
    SGRObserveImage(picture, &kCardKey, ^(UIImageView *view) {
        SGRSearchTopCard *strongCard = weakCard;
        if (strongCard) tint(strongCard, view.image);
    });
    tint(card, picture.image);
}

// The album in the card, or the album of the song in it.
static SGRRestingCover *albumOf(UICollectionViewCell *cell) {
    UIView *element = SGFirstView(cell.contentView, ^BOOL(UIView *v) { return SGClassNamed(v.class, @"11ElementView"); });
    NSArray<NSString *> *album = element ? [SGRSearchResultAlbum albumIn:element] : nil;
    if (!album) return nil;
    SGRRestingCover *cover = [SGRRestingCover new];
    // The results page shows the same card as the page typed into.
    cover.movesOnNextPage = YES;
    cover.link = album[0];
    cover.title = album[1];
    cover.artist = album[2];
    return cover;
}

static void layoutCard(UICollectionViewCell *cell, SGRSearchTopCard *card) {
    UIView *content = cell.contentView;
    CGSize size = cell.bounds.size;
    // Spotify keeps its rows to a column in the middle of a wide page, and the card's edges are where their covers start.
    CGFloat wide = MIN(size.width, SGRHeaderColumn), start = round((size.width - wide) / 2);
    CGRect fill = CGRectMake(start + kRowMargin, kCardGap, wide - 2 * kRowMargin, size.height - 2 * kCardGap);
    if (!CGRectEqualToRect(card.fill.frame, fill)) card.fill.frame = fill;
    if (card.fill.superview != cell) [cell insertSubview:card.fill atIndex:0];

    // Spotify's row at its own height in the middle of the card, its margins inside the card's.
    if (SGRHoldContent(cell, CGRectMake(start + kCardInset, round((size.height - card.natural) / 2), wide - 2 * kCardInset, card.natural))) [content layoutIfNeeded];
    if (!findParts(card, content)) {
        // Spotify's stacks size what is in them after the cell's first pass, and lay the cell out no more.
        if (card.looksAgain) return;
        card.looksAgain = YES;
        SGRRepeatViewPass(cell, SGRSettleDelays, ^(UIView *view) { [view setNeedsLayout]; });
        return;
    }

    BOOL rightToLeft = cell.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat grow = (kCardCover - kCover) / 2;
    CGAffineTransform larger = CGAffineTransformConcat(CGAffineTransformMakeScale(kCardCover / kCover, kCardCover / kCover),
                                                       CGAffineTransformMakeTranslation(rightToLeft ? -grow : grow, 0));
    if (!CGAffineTransformEqualToTransform(card.cover.transform, larger)) card.cover.transform = larger;
    if (card.column.alpha != 0) card.column.alpha = 0;
    readText(card);
    followCover(card);

    UIFont *titleFont = SGRFont(UIFontTextStyleTitle3, UIFontWeightSemibold, UIContentSizeCategoryExtraExtraLarge);
    UIFont *subtitleFont = SGRFont(UIFontTextStyleSubheadline, UIFontWeightRegular, UIContentSizeCategoryExtraExtraLarge);
    if (![card.title.font isEqual:titleFont]) card.title.font = titleFont;
    if (![card.subtitle.font isEqual:subtitleFont]) card.subtitle.font = subtitleFont;
    // Beside Spotify's own text, so they move with the row when it is swiped to the queue. From the cover to where that text
    // ended, short of the buttons.
    UIView *host = card.column.superview;
    for (UILabel *label in @[card.title, card.subtitle]) if (label.superview != host) [host addSubview:label];
    CGRect column = card.column.frame, cover = [card.cover.superview convertRect:card.cover.frame toView:host];
    CGFloat left = rightToLeft ? CGRectGetMinX(column) : CGRectGetMaxX(cover) + kCardInset;
    CGFloat right = rightToLeft ? CGRectGetMinX(cover) - kCardInset : CGRectGetMaxX(column);
    CGFloat titleHeight = ceil(titleFont.lineHeight), subtitleHeight = card.subtitle.text.length ? ceil(subtitleFont.lineHeight) : 0;
    CGFloat top = round((host.bounds.size.height - titleHeight - subtitleHeight) / 2), textWidth = MAX(0, right - left);
    CGRect title = CGRectMake(left, top, textWidth, titleHeight), subtitle = CGRectMake(left, top + titleHeight, textWidth, subtitleHeight);
    if (!CGRectEqualToRect(card.title.frame, title)) card.title.frame = title;
    if (!CGRectEqualToRect(card.subtitle.frame, subtitle)) card.subtitle.frame = subtitle;
    SGRRestingCoverNote(cell, NO, ^UIImageView *(UIView *view) {
        SGRSearchTopCard *top = objc_getAssociatedObject(view, &kCardKey);
        return top.picture;
    }, ^(UIView *view) { return albumOf((UICollectionViewCell *)view); });
}

// The cell as Spotify made it.
static void takeOff(UICollectionViewCell *cell) {
    SGRSearchTopCard *card = objc_getAssociatedObject(cell, &kCardKey);
    if (!card) return;
    SGRRestingCoversMoved();
    objc_setAssociatedObject(cell, &kCardKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [card.fill removeFromSuperview];
    [card.title removeFromSuperview];
    [card.subtitle removeFromSuperview];
    card.cover.transform = CGAffineTransformIdentity;
    card.column.alpha = 1;
    SGRReleaseContent(cell);
}

%hook SGRSearchTopRowCell
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    BOOL suggestion = SGRSearchIsSuggestionRow(cell);
    if (!suggestion && !isResultRow(cell)) return %orig;
    noteRow(cell, attributes.indexPath, suggestion);
    if (suggestion) return %orig;
    UICollectionViewLayoutAttributes *result = %orig;
    // A taller row (an episode, a playlist with its genres) says more than a card has room for.
    if (result.size.height > kTallestRow || !isTopResult(cell, attributes.indexPath) || !showsResult(cell)) {
        takeOff(cell);
        return result;
    }
    SGRSearchTopCard *card = objc_getAssociatedObject(cell, &kCardKey) ?: [[SGRSearchTopCard alloc] initWithCell:cell];
    card.natural = result.size.height;
    card.looksAgain = NO;
    [cell setNeedsLayout];
    objc_setAssociatedObject(cell, &kCardKey, card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    result.size = CGSizeMake(result.size.width, kCardHeight + 2 * kCardGap);
    return result;
}

- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)attributes {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    BOOL suggestion = SGRSearchIsSuggestionRow(cell);
    if (!suggestion && !isResultRow(cell)) return;
    noteRow(cell, attributes.indexPath, suggestion);
    if (!suggestion) checkTop(cell, attributes.indexPath);
}

- (void)layoutSubviews {
    SGRSearchTopCard *card = objc_getAssociatedObject(self, &kCardKey);
    if (!card || !SGRContentHeld((UICollectionViewCell *)self)) %orig;
    if (card) layoutCard((UICollectionViewCell *)self, card);
}

- (void)prepareForReuse {
    %orig;
    objc_setAssociatedObject(self, &kTopKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    takeOff((UICollectionViewCell *)self);
}
%end

SGModRow *SGRSearchTopCardRow(void) {
    return SGSwitchRow(@"Top result card", @"The first search result stands out as a card", SGRKeySearchTopCard);
}

%ctor {
    if (!SGRedesignedUI()) return;
    if (!SGEnabled(SGRKeySearchTopCard)) return;
    Class cell = SGRSwiftClass(@"Element_List", @"CollectionViewCell");
    if (cell) %init(SGRSearchTopRowCell = cell);
    else SGLog(@"class Element_List CollectionViewCell not found, the first search result stays a row");
}
