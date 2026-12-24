// Search redesign: the page typed into. Spotify lists up to five suggestions there, a row each, over the results. Here the
// first that goes on from the text typed completes it in the field, in gray after the caret, with an arrow that takes it;
// the others are one row of glass pills, so the results start a finger's width under the field. Off with the switch (read at
// launch).
//
// Tree (9.1.78, recorded 2026-12-21): a suggestion's row is an Element_List.CollectionViewCell {402, 42} holding a
// SwipeView id=Components.UI.AutocompleteRowSearch whose accessibility label is the suggestion. The field's text view
// (id=SearchBarSearch.TextField) and its clear button (id=SearchBarSearch.ClearButton) are in one plain UIView.
//
// The rows stay in the list, the first as tall as the pills and holding them, the others with no height, their content
// hidden: a pill's tap is its row's (SGRActivate), so Spotify's search, history and logging of it are its own. The arrow
// types the rest of the suggestion with -insertText:, which reaches Spotify as typing does.
//
// Work happens when a suggestion's cell is measured or placed, and when the field's text changes.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Core/SGLanguage.h"
#import "Shared/Lyrics/KaraokeLines.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Settings/SGModPage.h"
#import "Search.h"

static const CGFloat kPillHeight = 34, kPillsHeight = 50;
static const CGFloat kArrowSide = 24, kArrowGap = 8;
static const CGFloat kLeastRoom = 24;   // a completion with less room than this is not shown

static char kNaturalKey, kGhostKey, kRowKey, kPillGlassKey;
static __weak UICollectionView *sg_list;
static __weak UITextView *sg_field;
static NSArray<NSString *> *sg_suggestions;
static BOOL sg_queued;

#pragma mark - the completion in the field

@interface SGRSearchGhost : NSObject
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIButton *arrow;
@property (nonatomic, copy) NSString *rest;   // what the arrow types; nil while hidden
@end
@implementation SGRSearchGhost
@end

// The first suggestion that goes on from `typed`, whatever its case; nil when none does.
static NSString *completionOf(NSString *typed) {
    if (!typed.length) return nil;
    for (NSString *suggestion in sg_suggestions) {
        if (suggestion.length > typed.length &&
            [suggestion rangeOfString:typed options:NSCaseInsensitiveSearch | NSAnchoredSearch].length == typed.length) return suggestion;
    }
    return nil;
}

static BOOL accept(UITextView *field) {
    NSString *rest = ((SGRSearchGhost *)objc_getAssociatedObject(field, &kGhostKey)).rest;
    if (!rest.length) return NO;
    // The gray text goes on from the end, wherever the caret is.
    field.selectedTextRange = [field textRangeFromPosition:field.endOfDocument toPosition:field.endOfDocument];
    [field insertText:rest];
    return YES;
}

static SGRSearchGhost *ghostOf(UITextView *field) {
    SGRSearchGhost *ghost = objc_getAssociatedObject(field, &kGhostKey);
    if (ghost) return ghost;
    ghost = [SGRSearchGhost new];
    ghost.label = [UILabel new];
    ghost.label.textColor = SGRTertiary();
    ghost.label.isAccessibilityElement = NO;
    UIButtonConfiguration *look = UIButtonConfiguration.filledButtonConfiguration;
    look.image = [UIImage systemImageNamed:@"arrow.right"];
    look.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:9 weight:UIImageSymbolWeightSemibold];
    look.baseBackgroundColor = SGRSolidGlassFill();
    look.baseForegroundColor = SGRPrimary();
    look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    look.contentInsets = NSDirectionalEdgeInsetsZero;
    __weak UITextView *weakField = field;
    ghost.arrow = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction *action) { accept(weakField); }]];
    objc_setAssociatedObject(field, &kGhostKey, ghost, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return ghost;
}

// Returns the suggestion the field shows completed, nil for none.
static NSString *placeGhost(UITextView *field) {
    if (!field) return nil;
    NSString *typed = field.text ?: @"";
    // shortcut: left to right only, the app and the text both; upgrade when a right-to-left user asks for it.
    // The suggestions are the page's: with its list gone they are an old search's.
    BOOL shown = field.isFirstResponder && !field.markedTextRange && sg_list.window &&
        field.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionLeftToRight;
    NSString *whole = shown ? completionOf(typed) : nil;
    if (whole && SGKaraokeReadsRightToLeft(whole)) whole = nil;
    SGRSearchGhost *ghost = objc_getAssociatedObject(field, &kGhostKey);
    if (!whole) {
        if (!ghost.rest) return nil;
        ghost.label.hidden = ghost.arrow.hidden = YES;
        ghost.rest = nil;
        field.accessibilityCustomActions = nil;
        return nil;
    }
    ghost = ghostOf(field);
    NSString *rest = [whole substringFromIndex:typed.length];
    UIView *host = field.superview;
    if (ghost.label.superview != host) {
        [host addSubview:ghost.label];
        [host addSubview:ghost.arrow];
    }
    if (![rest isEqualToString:ghost.rest]) {
        ghost.rest = rest;
        ghost.label.text = rest;
        // Spotify's field hides what is in it from VoiceOver, the arrow too: there the field itself has the action.
        __weak UITextView *weakField = field;
        field.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc] initWithName:[NSString stringWithFormat:SGL(@"Complete to %@"), whole]
                                                                                 actionHandler:^BOOL(UIAccessibilityCustomAction *action) { return accept(weakField); }]];
    }
    if (![ghost.label.font isEqual:field.font]) ghost.label.font = field.font;
    CGRect caret = [field convertRect:[field caretRectForPosition:field.endOfDocument] toView:host];
    CGFloat end = CGRectGetMaxX(field.frame);
    CGFloat room = end - CGRectGetMaxX(caret) - kArrowGap - kArrowSide;
    BOOL fits = room >= kLeastRoom;
    ghost.label.hidden = ghost.arrow.hidden = !fits;
    if (!fits) return nil;
    CGFloat wide = MIN(room, ceil([ghost.label sizeThatFits:CGSizeMake(CGFLOAT_MAX, field.bounds.size.height)].width));
    ghost.label.frame = CGRectMake(CGRectGetMaxX(caret), CGRectGetMinY(field.frame), wide, field.frame.size.height);
    ghost.arrow.frame = CGRectMake(CGRectGetMaxX(ghost.label.frame) + kArrowGap, CGRectGetMidY(field.frame) - kArrowSide / 2, kArrowSide, kArrowSide);
    return whole;
}

#pragma mark - the pills

static UIView *suggestionRowIn(UICollectionViewCell *cell) {
    return SGRFindByIdentifier(cell.contentView, @"Components.UI.AutocompleteRowSearch", &kRowKey);
}

// A tap on Spotify's row for the suggestion.
static void openSuggestion(NSString *text) {
    for (UICollectionViewCell *cell in sg_list.visibleCells) {
        UIView *row = SGRSearchIsSuggestionRow(cell) ? suggestionRowIn(cell) : nil;
        if (![row.accessibilityLabel isEqualToString:text]) continue;
        SGRActivate(row);
        return;
    }
    SGLog(@"search completion: no row for the pill tapped");
}

@interface SGRSearchPills : UIScrollView
@end

@implementation SGRSearchPills {
    NSArray<UIButton *> *_pills;
    NSArray<NSString *> *_titles;
    NSString *_typed;
    CGSize _placedIn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.showsHorizontalScrollIndicator = NO;
    self.alwaysBounceHorizontal = YES;
    self.contentInset = UIEdgeInsetsMake(0, SGRSideMargin, 0, SGRSideMargin);
    self.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    return self;
}

// The part typed is dimmer, as in Spotify's row.
static NSAttributedString *pillTitle(NSString *text, NSString *typed) {
    UIFont *font = SGRFont(UIFontTextStyleSubheadline, UIFontWeightMedium, UIContentSizeCategoryExtraExtraLarge);
    NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: SGRPrimary()}];
    if (typed.length) {
        NSRange start = [text rangeOfString:typed options:NSCaseInsensitiveSearch | NSAnchoredSearch];
        if (start.location != NSNotFound) [title addAttribute:NSForegroundColorAttributeName value:SGRSecondary() range:start];
    }
    return title;
}

// The glass takes no touches, so a pill held down is lit by the Kit's film.
static void glassPill(UIButton *pill) {
    SGRGlassCapsuleInside(pill, &kPillGlassKey, pill.bounds.size, pill.highlighted);
}

- (void)showTitles:(NSArray<NSString *> *)titles typed:(NSString *)typed {
    BOOL same = [titles isEqualToArray:_titles];
    if (same && [typed isEqualToString:_typed]) return;
    _titles = [titles copy];
    _typed = [typed copy];
    NSMutableArray<UIButton *> *pills = [NSMutableArray arrayWithArray:_pills ?: @[]];
    while (pills.count > titles.count) {
        [pills.lastObject removeFromSuperview];
        [pills removeLastObject];
    }
    while (pills.count < titles.count) {
        // No fill of its own: -layoutSubviews lays the glass behind the title.
        UIButtonConfiguration *look = UIButtonConfiguration.plainButtonConfiguration;
        look.contentInsets = NSDirectionalEdgeInsetsMake(0, 16, 0, 16);
        look.titleLineBreakMode = NSLineBreakByTruncatingTail;
        UIButton *pill = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction *action) {
            openSuggestion(((UIButton *)action.sender).configuration.attributedTitle.string);
        }]];
        pill.configurationUpdateHandler = ^(UIButton *button) { glassPill(button); };
        [self addSubview:pill];
        [pills addObject:pill];
    }
    [pills enumerateObjectsUsingBlock:^(UIButton *pill, NSUInteger i, BOOL *stop) {
        UIButtonConfiguration *look = pill.configuration;
        look.attributedTitle = pillTitle(titles[i], typed);
        pill.configuration = look;
    }];
    _pills = pills;
    if (same) return;
    self.contentOffset = CGPointMake(-self.contentInset.left, 0);
    _placedIn = CGSizeZero;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // A scroll view lays out on every step of its scroll.
    if (CGSizeEqualToSize(_placedIn, self.bounds.size)) return;
    BOOL newTitles = CGSizeEqualToSize(_placedIn, CGSizeZero);
    _placedIn = self.bounds.size;
    CGFloat x = 0, y = round((self.bounds.size.height - kPillHeight) / 2);
    BOOL rightToLeft = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat room = self.bounds.size.width - 2 * SGRSideMargin;
    for (UIButton *pill in rightToLeft ? _pills.reverseObjectEnumerator.allObjects : _pills) {
        CGFloat wide = MIN(ceil([pill sizeThatFits:CGSizeMake(CGFLOAT_MAX, kPillHeight)].width), room);
        CGRect frame = CGRectMake(x, y, wide, kPillHeight);
        if (!CGRectEqualToRect(pill.frame, frame)) pill.frame = frame;
        glassPill(pill);
        x += wide + SGRGrid;
    }
    CGSize size = CGSizeMake(MAX(0, x - SGRGrid), self.bounds.size.height);
    // The first suggestion is at the right end then, and UIKit does not start a scroll view there.
    CGFloat spare = rightToLeft ? MAX(0, room - size.width) : 0;
    if (spare > 0) {
        for (UIButton *pill in _pills) pill.frame = CGRectOffset(pill.frame, spare, 0);
        size.width = room;
    }
    if (!CGSizeEqualToSize(self.contentSize, size)) self.contentSize = size;
    if (rightToLeft && newTitles) self.contentOffset = CGPointMake(size.width - room - self.contentInset.left, 0);
}

@end

#pragma mark - the suggestions' rows

static SGRSearchPills *sg_pills;   // in the first suggestion's cell

static void fold(UICollectionViewCell *cell) {
    UIView *content = cell.contentView;
    CGFloat natural = [objc_getAssociatedObject(cell, &kNaturalKey) doubleValue];
    SGRHoldContent(cell, CGRectMake(0, 0, cell.bounds.size.width, natural));
    if (!content.hidden) content.hidden = YES;
    if (!cell.clipsToBounds) cell.clipsToBounds = YES;
    if (sg_pills.superview == cell && !CGRectEqualToRect(sg_pills.frame, cell.bounds)) sg_pills.frame = cell.bounds;
}

static void unfold(UICollectionViewCell *cell) {
    if (!objc_getAssociatedObject(cell, &kNaturalKey)) return;
    objc_setAssociatedObject(cell, &kNaturalKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (sg_pills.superview == cell) [sg_pills removeFromSuperview];
    SGRReleaseContent(cell);
    cell.contentView.hidden = NO;
    cell.clipsToBounds = NO;
}

// The field's completion and the pills, from the suggestions last read.
static void showSuggestions(void) {
    NSString *shown = placeGhost(sg_field);
    if (!sg_pills.superview) return;
    NSMutableArray<NSString *> *rest = [sg_suggestions mutableCopy];
    if (shown) [rest removeObject:shown];
    [sg_pills showTitles:rest typed:sg_field.text ?: @""];
}

// Reads the suggestions on the page, in order. With the first row scrolled off, the last ones read hold.
static void refresh(void) {
    UICollectionView *list = sg_list.window ? sg_list : nil;
    NSArray<NSIndexPath *> *rows = [list.indexPathsForVisibleItems sortedArrayUsingSelector:@selector(compare:)];
    // Not -cellForItemAtIndexPath: alone, which still gives the first row's cell just after it left the visible ones.
    BOOL fromTop = rows.count && rows.firstObject.section == 0 && rows.firstObject.item == 0;
    UICollectionViewCell *first = fromTop ? [list cellForItemAtIndexPath:rows.firstObject] : nil;
    if (first || !list) {
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        for (NSIndexPath *path in rows) {
            UICollectionViewCell *cell = [list cellForItemAtIndexPath:path];
            if (!cell || !SGRSearchIsSuggestionRow(cell)) break;
            NSString *text = suggestionRowIn(cell).accessibilityLabel;
            if (text.length) [texts addObject:text];
        }
        sg_suggestions = texts;
    }
    if (first && SGRSearchIsSuggestionRow(first) && sg_pills.superview != first) {
        if (!sg_pills) sg_pills = [[SGRSearchPills alloc] initWithFrame:first.bounds];
        sg_pills.frame = first.bounds;
        [first addSubview:sg_pills];
    }
    showSuggestions();
}

static void refreshSoon(void) {
    if (sg_queued) return;
    sg_queued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        sg_queued = NO;
        refresh();
    });
}

// Spotify clearing the field or putting a search back in it, which no notification tells of.
%group SGRSearchInput
%hook SGRSearchInputView
- (void)setText:(NSString *)text {
    %orig;
    if ((UITextView *)self == sg_field) showSuggestions();
}
%end
%end

%hook SGRSearchSuggestionCell
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (!SGRSearchIsSuggestionRow(cell) || !SGRSearchIsTypedList(cell.superview)) return %orig;
    UICollectionViewLayoutAttributes *result = %orig;
    sg_list = (UICollectionView *)cell.superview;
    objc_setAssociatedObject(cell, &kNaturalKey, @(MAX(1, result.size.height)), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    result.size = CGSizeMake(result.size.width, attributes.indexPath.item == 0 ? kPillsHeight : 0);
    refreshSoon();
    return result;
}

// A suggestion a new query kept can move to or from the first row, which is the one with a height.
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)attributes {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (!objc_getAssociatedObject(cell, &kNaturalKey)) return;
    BOOL first = attributes.indexPath.item == 0;
    if (first != (attributes.frame.size.height > 1)) [cell invalidateIntrinsicContentSize];
    if (!first && sg_pills.superview == cell) [sg_pills removeFromSuperview];
    refreshSoon();
}

- (void)layoutSubviews {
    BOOL folded = objc_getAssociatedObject(self, &kNaturalKey) != nil;
    if (!folded || !SGRContentHeld((UICollectionViewCell *)self)) %orig;
    if (folded) fold((UICollectionViewCell *)self);
}

- (void)prepareForReuse {
    %orig;
    unfold((UICollectionViewCell *)self);
}
%end

SGModRow *SGRSearchCompletionRow(void) {
    return SGSwitchRow(@"Search completion", @"The likeliest search completes what you type, the others are a row of pills", SGRKeySearchCompletion);
}

%ctor {
    if (!SGRedesignedUI()) return;
    if (!SGEnabled(SGRKeySearchCompletion)) return;
    Class cell = SGRSwiftClass(@"Element_List", @"CollectionViewCell");
    if (!cell) {
        SGLog(@"class Element_List CollectionViewCell not found, search suggestions stay rows");
        return;
    }
    %init(SGRSearchSuggestionCell = cell);
    Class input = NSClassFromString(@"_TtC13Search_ECMKitP33_4AAD529A9116A2BD7185A1FC1B0C08458TextView");
    if (input) %init(SGRSearchInput, SGRSearchInputView = input);
    else SGLog(@"class Search_ECMKit TextView not found, a field Spotify clears keeps its completion until the next key");
    for (NSNotificationName name in @[UITextViewTextDidBeginEditingNotification, UITextViewTextDidChangeNotification, UITextViewTextDidEndEditingNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
            UITextView *field = note.object;
            if (![field.accessibilityIdentifier isEqualToString:@"SearchBarSearch.TextField"]) return;
            sg_field = field;
            // The field is still first responder while it tells that editing ends.
            if (name == UITextViewTextDidEndEditingNotification) refreshSoon();
            else showSuggestions();
        }];
    }
}
