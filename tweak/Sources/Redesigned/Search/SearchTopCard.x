// Search redesign: the first result, on the page typed into and on the results page, large: its cover at 120pt, its
// title and the line under it beside it, under them a Play button with the row's ⋯ and add buttons on glass, or an
// artist's Follow, where Spotify's row has one, as the circle their page has, and a line across the page under it all.
// A tap on the cover or the text is a tap on Spotify's row: a song starts, anything else opens its page. A press held on
// a result with a ⋯ opens its menu. Spotify's own row stays and does the rest (its buttons, VoiceOver, and for Play its
// tap): its cell grows, its cover is scaled up and its buttons are moved, by transforms, and its two lines of text are
// drawn larger in the place of its own. Its swipe to the queue is off, and its ⋯ lights no card behind it. The page typed
// into takes the cover's color (SearchResultColor.x washes the results page itself). Off with the switch (read at launch).
//
// Tree (9.1.78, typing and results recorded 2026-12-21): both pages list in a Search_FeatureImpl.TouchCancellingCollectionView,
// the results page's with id=search.results, the typed page's under a view with id=AutocompleteSERPViewController. A row is
// an Element_List.CollectionViewCell {402, 64} whose content view's class names EntityElementProps on the typed page, with
// AutocompleteQuery in it for a suggestion, and MainSERPListContentStructure on the results page, whose headers and
// carousels have it too. A result has an id=...RowSearch view (a playlist's on the results page is
// Components.PlaylistRowSearchComplex, 9.1.90 and 9.2.10), and in it one stack holds the 48x48 cover, the text's column and
// the buttons.
// Tree (9.2.10, 2026-12-25): that stack is 48 tall, 16pt in from the row's edges. The cover is a 48pt picture at 3x, and
// the result it is drawn from names a larger one (SearchResultAlbum.swift). The buttons are a sibling of the cover and
// the text: ⋯ and add in one stack (Components.UI.ContextMenuButton, Components.UI.AddToButton), or Follow
// (Components.UI.FollowButton, its button Components.UI.StateButton). The row is Spotify's SwipeView
// (id=Components.UI.TrackRowSearch for a song), with a horizontal pan for the swipe and a UIControl in it that takes the
// tap. A search row has no long press menu of its own, so a hold let go is a tap on it. ⋯'s icon is a grey picture drawn
// as it is.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRRestingCovers.h"
#import "Redesigned/Home/Home.h"
#import "Redesigned/Artist/Artist.h"
#import "Settings/SGModPage.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SGPlace.h"
#import "Search.h"

static const CGFloat kCover = 48, kCardCover = 120;       // Spotify's cover, and the card's
static const CGFloat kCoverTop = 4, kCoverBottom = 16;    // over the cover in its cell, and from it to the line
static const CGFloat kAfterLine = 8;                      // from the line to what follows
static const CGFloat kCardHeight = kCoverTop + kCardCover + kCoverBottom + kAfterLine;
static const CGFloat kColumnGap = 12;                     // the cover to the text and buttons
static const CGFloat kButtonSide = 40, kButtonGap = 8;
static const CGFloat kDots = 18;                          // the ⋯ on glass, as large as the other circles' glyphs
static const CGFloat kPlayWidth = 112, kPlayInset = 14;   // Play's least width, and its own margins
static const CGFloat kTextGap = 8;                        // the line under the title to the buttons
static const CGFloat kTallestRow = 70;                    // Spotify's row is 64
static const NSTimeInterval kTypingRest = 0.4;            // the first result has stayed so long, and its sharp cover is fetched
static const CGFloat kRowMargin = 16;                     // Spotify's margin inside the row
// Spotify lists five suggestions at most over the results (9.1.78); no row after this one is looked at.
static const NSInteger kLastRowLookedAt = 10;

static char kCardKey, kTopKey, kSuggestionsKey, kPictureKey, kGlassKey, kLineKey;

@interface SGRSearchResultAlbum : NSObject
+ (NSArray<NSString *> *)albumIn:(UIView *)element;
+ (NSArray<NSString *> *)resultIn:(UIView *)element;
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

// Spotify's row in a cell that shows a result, by its identifier; nil in a header's or a carousel's.
static UIView *resultRow(UIView *content) {
    return SGFirstView(content, ^BOOL(UIView *v) { return [v.accessibilityIdentifier containsString:@"RowSearch"]; });
}

// The view Spotify draws the row in, which keeps the result it was drawn from.
static UIView *elementIn(UIView *content) {
    return SGFirstView(content, ^BOOL(UIView *v) { return SGClassNamed(v.class, @"11ElementView"); });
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

// A song or an episode is what plays itself; anything else plays as the context of what does.
static BOOL isSong(NSString *uri) {
    return [uri hasPrefix:@"spotify:track:"] || [uri hasPrefix:@"spotify:episode:"];
}

// The result's Play button: a white capsule, Pause while the result is what plays. Where its word has no room, the
// symbol alone on a circle.
@interface SGRSearchPlay : UIButton <SGPlayerStateObserver>
@property (nonatomic, copy) NSString *uri;   // the result's
@property (nonatomic) BOOL compact;
- (void)draw;
- (CGFloat)wordWidth;                        // with the word, in either state
- (BOOL)isCurrent:(SPTPlayerState *)state;
@end

static UIFont *playFont(void) {
    return SGRFont(UIFontTextStyleHeadline, UIFontWeightSemibold, UIContentSizeCategoryExtraExtraLarge);
}

@implementation SGRSearchPlay {
    BOOL _playing, _drawn, _drawnCompact;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    SGAddPlayerStateObserver(self);
    return self;
}

// A song is known by its own address, anything else by the context it started. An artist's is a list of Spotify's named
// after them (spotify:list:popular-release-segments-main-roles:artist_<id>, 9.2.10).
- (BOOL)isCurrent:(SPTPlayerState *)state {
    NSString *uri = self.uri, *artist = @"spotify:artist:";
    NSString *now = SGURIString(isSong(uri) ? state.track.URI : state.contextURI);
    if (!now || !uri) return NO;
    return [now isEqualToString:uri] || ([uri hasPrefix:artist] && [now hasSuffix:[@"artist_" stringByAppendingString:[uri substringFromIndex:artist.length]]]);
}

- (void)draw {
    SPTPlayerState *state = SGPlayerState();
    BOOL playing = !state.isPaused && [self isCurrent:state];
    if (_drawn && playing == _playing && _compact == _drawnCompact) return;
    _drawn = YES;
    _playing = playing;
    _drawnCompact = _compact;
    NSString *word = playing ? SGL(@"Pause") : SGL(@"Play");
    UIButtonConfiguration *look = [UIButtonConfiguration filledButtonConfiguration];
    look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    look.baseBackgroundColor = UIColor.whiteColor;
    look.baseForegroundColor = UIColor.blackColor;
    look.contentInsets = _compact ? NSDirectionalEdgeInsetsZero : NSDirectionalEdgeInsetsMake(0, kPlayInset, 0, kPlayInset);
    look.image = [UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill"];
    look.imagePadding = _compact ? 0 : 8;
    look.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightBold];
    look.title = _compact ? nil : word;
    UIFont *font = playFont();
    look.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attributes) {
        NSMutableDictionary *own = [attributes mutableCopy];
        own[NSFontAttributeName] = font;
        return own;
    };
    self.configuration = look;
    self.accessibilityLabel = word;
}

- (CGFloat)wordWidth {
    NSDictionary *font = @{NSFontAttributeName: playFont()};
    CGFloat word = MAX([SGL(@"Play") sizeWithAttributes:font].width, [SGL(@"Pause") sizeWithAttributes:font].width);
    return ceil(word) + 2 * kPlayInset + 8 + 18;   // the symbol and the space after it
}

- (void)playerStateDidChange:(SPTPlayerState *)state { [self draw]; }

@end

// Whether an address names something that plays: a profile's or an event's card has no Play button.
static BOOL canPlay(NSString *uri) {
    NSArray<NSString *> *parts = [uri componentsSeparatedByString:@":"];
    return parts.count > 2 && [@[@"track", @"album", @"artist", @"playlist", @"show", @"episode"] containsObject:parts[parts.count - 2]];
}

// The result as VoiceOver reads it: Spotify's row, which is one element and so hides the buttons in it, spoken as Spotify
// has it. Activated by itself: the middle of the row, where VoiceOver would tap it, is on the Play button.
@interface SGRSearchResultElement : UIAccessibilityElement
@property (nonatomic, weak) UIView *row;
@property (nonatomic, copy) void (^open)(void);
@end

@implementation SGRSearchResultElement
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return self.row.accessibilityLabel; }
- (NSString *)accessibilityValue { return self.row.accessibilityValue; }
- (NSString *)accessibilityHint { return self.row.accessibilityHint; }
- (UIAccessibilityTraits)accessibilityTraits { return self.row.accessibilityTraits; }
- (NSArray<UIAccessibilityCustomAction *> *)accessibilityCustomActions { return self.row.accessibilityCustomActions; }
- (BOOL)accessibilityActivate {
    self.open();
    return YES;
}
@end

// The card of one cell. Kept on the cell while it is the first result.
@interface SGRSearchTopCard : NSObject <UIGestureRecognizerDelegate>
// Behind the row, drawing nothing: it tells the row's ⋯ menu to light no card (ContextMenuNative26.x).
@property (nonatomic, strong) UIView *mark;
@property (nonatomic, strong) UITapGestureRecognizer *tap;   // on the cell, for what is not a button
@property (nonatomic, strong) UILongPressGestureRecognizer *hold;
@property (nonatomic, weak) UIView *more;                    // the row's ⋯
@property (nonatomic, weak) UIButton *add;                   // the row's add button, on glass; it takes its circle's touches
@property (nonatomic, copy) NSString *addName;               // the name VoiceOver has for it from the card
@property (nonatomic, weak) UIImageView *icon;               // ⋯'s own, hidden under the dots
@property (nonatomic, strong) UIImageView *dots;
@property (nonatomic, strong) NSHashTable<UIGestureRecognizer *> *stilled;   // the row's swipe
@property (nonatomic, strong) UIView *rule;           // everything over the line, which is drawn under it
@property (nonatomic, strong) UILabel *title, *subtitle;
@property (nonatomic, strong) SGRSearchPlay *play;
@property (nonatomic, strong) UIImageView *large;     // the sharp picture, inside Spotify's
@property (nonatomic, weak) UIView *cover, *column;   // Spotify's own
@property (nonatomic, weak) UIImageView *picture;     // the one in the cover
@property (nonatomic, strong) NSHashTable<UIView *> *moved, *glassed;
// An artist's Follow is the circle their page has (Kit/SGRActionRow.h), which fires Spotify's button: the circle, what
// draws it at the card's size, and Spotify's button under it.
@property (nonatomic, strong) SGRMirrorButton *followCircle;
@property (nonatomic, strong) UIView *followHolder;
@property (nonatomic, weak) UIView *follow;
@property (nonatomic, weak) UIView *plainFollow;      // Spotify's own button, where it stays (not an artist's)
@property (nonatomic, strong) SGRSearchResultElement *element;
@property (nonatomic, copy) NSString *followed;       // the artist whose circle it is
@property (nonatomic) CGFloat coverRadius;
@property (nonatomic, copy) NSString *coverCurve;
@property (nonatomic, copy) NSArray *read;            // what the two lines were made from
@property (nonatomic, copy) NSString *address;        // of the picture wanted in `large`
@property (nonatomic) NSUInteger wanted;              // counts the pictures wanted: a later one ends the wait of the one before
@property (nonatomic, weak) UIImage *tinted;          // the cover the page took its color from
@property (nonatomic, strong) UIColor *color;
@property (nonatomic) BOOL looksAgain;                // the row had no cover or column yet, and is laid out again
@property (nonatomic) CGFloat natural;                // the row's own height
@property (nonatomic) CGFloat rowY;                   // where the row is held in the cell, so its buttons line up
@end

@implementation SGRSearchTopCard {
    __weak UICollectionViewCell *_cell;
}

- (instancetype)initWithCell:(UICollectionViewCell *)cell {
    if (!(self = [super init])) return nil;
    _cell = cell;
    _rowY = -1;
    _mark = [UIView new];
    _mark.userInteractionEnabled = NO;
    _mark.accessibilityIdentifier = SGRUnlitRowIdentifier;
    _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
    _tap.delegate = self;
    _hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    _hold.minimumPressDuration = 0.45;
    _hold.delegate = self;
    _stilled = [NSHashTable weakObjectsHashTable];
    _rule = [UIView new];
    _rule.userInteractionEnabled = NO;
    _title = [UILabel new];
    _title.textColor = SGRPrimary();
    _title.numberOfLines = 2;
    _title.lineBreakMode = NSLineBreakByTruncatingTail;
    _subtitle = [UILabel new];
    _subtitle.textColor = SGRSecondary();
    // The row says both, and takes the touches.
    for (UILabel *label in @[_title, _subtitle]) label.isAccessibilityElement = NO;
    _play = [SGRSearchPlay new];
    [_play addTarget:self action:@selector(playTapped) forControlEvents:UIControlEventTouchUpInside];
    _large = [UIImageView new];
    _large.contentMode = UIViewContentModeScaleAspectFill;
    _large.clipsToBounds = YES;
    _large.accessibilityElementsHidden = YES;
    _moved = [NSHashTable weakObjectsHashTable];
    _glassed = [NSHashTable weakObjectsHashTable];
    return self;
}

// Most rows' add button has no name, since VoiceOver does not get to it in Spotify's row. A name of Spotify's stays.
- (void)nameAdd {
    UIButton *add = _add;
    if (!add || (add.accessibilityLabel && ![add.accessibilityLabel isEqualToString:_addName])) return;
    _addName = add.isSelected ? SGL(@"Saved") : SGL(@"Add");
    if (![add.accessibilityLabel isEqualToString:_addName]) add.accessibilityLabel = _addName;
}

- (void)unnameAdd {
    if (_addName && [_add.accessibilityLabel isEqualToString:_addName]) _add.accessibilityLabel = nil;
    _addName = nil;
}

// What VoiceOver goes through: the result, Play, Follow, add and ⋯. Nil before the card is laid out.
- (NSArray *)elements {
    UICollectionViewCell *cell = _cell;
    // A song's is the view that is swiped, an album's the control in the cell.
    UIView *row = SGFirstView(cell.contentView, ^BOOL(UIView *v) { return v.isAccessibilityElement; });
    if (!row || !_play.superview) return nil;
    if (!_element) {
        _element = [[SGRSearchResultElement alloc] initWithAccessibilityContainer:cell];
        __weak SGRSearchTopCard *weakSelf = self;
        _element.open = ^{ [weakSelf fireRow]; };
    }
    _element.row = row;
    // What is over the buttons, so that a finger on one of them finds the button.
    _element.accessibilityFrameInContainerSpace = CGRectMake(0, 0, cell.bounds.size.width, kCoverTop + kCardCover - kButtonSide - kTextGap / 2);
    [self nameAdd];
    NSMutableArray *elements = [NSMutableArray arrayWithObject:_element];
    UIView *follow = _followHolder.superview ? _followCircle : _plainFollow;
    for (UIView *button in @[_play, follow ?: NSNull.null, _add ?: NSNull.null, _more ?: NSNull.null]) {
        if ([button isKindOfClass:UIView.class] && SGShownUnder(button, cell)) [elements addObject:button];
    }
    return elements;
}

// Spotify's tap on the row: a song starts, anything else opens its page.
- (void)fireRow {
    UICollectionViewCell *cell = _cell;
    if (cell) SGRActivate(cell.contentView);
}

// The row's control. It takes a touch first and dims, and when a press held is taken from it it stays dimmed (9.2.10,
// simulator), so the card undims it.
- (UIControl *)row {
    return (UIControl *)SGFirstView(_cell.contentView, ^BOOL(UIView *v) { return [v isKindOfClass:UIControl.class]; });
}

// The row is shorter than the card: a tap over or under it is a tap on it.
- (void)tapped:(UITapGestureRecognizer *)tap {
    [self fireRow];
}

// A press held on the card opens the row's menu, as ⋯ does, and takes the touch from the row, which would play a song
// when it is let go.
- (void)held:(UILongPressGestureRecognizer *)hold {
    UIView *more = _more;
    if (hold.state != UIGestureRecognizerStateBegan) return;
    [self row].highlighted = NO;
    if (!more) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    // The redesign's button over ⋯ has the system menu; without it ⋯ is Spotify's own.
    UIButton *front = (UIButton *)SGFirstView(more, ^BOOL(UIView *v) {
        return v != more && [v isKindOfClass:UIButton.class] && ((UIButton *)v).showsMenuAsPrimaryAction;
    });
    if (@available(iOS 17.4, *)) {
        if (front) {
            [front performPrimaryAction];
            return;
        }
    }
    SGRActivate(more);
}

// The buttons' taps are theirs. What lands on the row is Spotify's, but for a press held on a song, which is for its menu.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    UICollectionViewCell *cell = _cell;
    UIView *content = cell.contentView, *row = [self row];
    for (UIView *v = touch.view; v && v != cell; v = v.superview) {
        if (v != row && [v isKindOfClass:UIControl.class]) return NO;
    }
    return ![touch.view isDescendantOfView:content] || (recognizer == _hold && isSong(_play.uri));
}

// A circle for each artist: one kept on would show the last artist's state until the new one's is in.
- (void)makeFollowFor:(NSString *)uri {
    if ([uri isEqualToString:_followed]) return;
    _followed = [uri copy];
    [_followHolder removeFromSuperview];
    // Scaled in a holder of its own: the button's press moves its own transform.
    _followHolder = [[UIView alloc] initWithFrame:CGRectMake(0, 0, SGRActionHeight, SGRActionHeight)];
    _followHolder.transform = CGAffineTransformMakeScale(kButtonSide / SGRActionHeight, kButtonSide / SGRActionHeight);
    _followCircle = [[SGRMirrorButton alloc] initWithFrame:_followHolder.bounds];
    _followCircle.flat = YES;
    _followCircle.stateOffSymbol = @"person.badge.plus";
    _followCircle.stateOnSymbol = @"person.fill.checkmark";
    __weak SGRSearchTopCard *weakSelf = self;
    _followCircle.readState = ^BOOL(BOOL *on) { return [weakSelf readFollowing:on]; };
    [_followHolder addSubview:_followCircle];
}

// Whether the user follows that artist, from Spotify's collection, as on the artist's page.
- (BOOL)readFollowing:(BOOL *)on {
    __weak SGRSearchTopCard *weakSelf = self;
    return SGRFollowingArtist(_followCircle, [NSURL URLWithString:_followed], on, ^{ [weakSelf feedFollow]; });
}

- (void)feedFollow {
    if (_followCircle.source) [_followCircle feedFrom:_followCircle.source];
}

// On the page typed into, where Spotify answers nearly every key.
- (BOOL)typedInto {
    return SGRSearchIsTypedList(_cell.superview);
}

// A cell put away for reuse keeps its card until it is used again.
- (BOOL)onScreen {
    return _cell.window && !_cell.hidden;
}

// The result's address and picture, read from the row as it is now.
- (NSArray<NSString *> *)result {
    UIView *element = elementIn(_cell.contentView);
    return element ? [SGRSearchResultAlbum resultIn:element] : nil;
}

// A song starts the way a tap on its row starts it; anything else, whose row opens its page, starts from its address.
- (void)playTapped {
    NSString *uri = [self result].firstObject ?: _play.uri;
    _play.uri = uri;
    SPTPlayerState *state = SGPlayerState();
    id<SPTPlayer> player = SGPlayer();
    if ([_play isCurrent:state]) {
        if (state.isPaused) [player resume:nil];
        else [player pause:nil];
    } else if (!uri || isSong(uri) || !SGPlayContext(uri)) {
        [self fireRow];
    }
}

@end

// The text one of Spotify's labels shows, for a label of a result's text; nil for a badge's, and with nothing in it.
// Without the mark a picture in the line leaves in its text (Spotify's own logo before "Spotify").
static NSString *textOf(UIView *view) {
    if (!SGClassIs(view.class, @"SPTEncoreLabel") || ![view.accessibilityIdentifier isEqualToString:@"Encore.Label"]) return nil;
    for (UIView *sub in view.subviews) {
        NSString *text = [sub isKindOfClass:UILabel.class] ? ((UILabel *)sub).text : nil;
        text = [[text stringByReplacingOccurrencesOfString:@"\uFFFC " withString:@""] stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""];
        if (text.length) return text;
    }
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
    card.coverRadius = cover.layer.cornerRadius;
    card.coverCurve = cover.layer.cornerCurve;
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
    card.address = nil;   // another result: its address and picture are read again
    card.play.uri = nil;
    card.title.text = title;
    NSMutableAttributedString *subtitle = [[NSMutableAttributedString alloc] initWithString:under];
    if (explicitMark) {
        NSTextAttachment *e = [NSTextAttachment textAttachmentWithImage:[[UIImage systemImageNamed:@"e.square.fill"] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
        [subtitle insertAttributedString:[[NSAttributedString alloc] initWithString:@" "] atIndex:0];
        [subtitle insertAttributedString:[NSAttributedString attributedStringWithAttachment:e] atIndex:0];
    }
    card.subtitle.attributedText = subtitle;
}

// Where Spotify's pictures are named at 64 or 160px, the same one at 640. Nil for what is not one picture (a mosaic of
// four covers), which keeps Spotify's.
static NSString *largeAddress(NSString *picture) {
    if ([picture hasPrefix:@"spotify:image:"]) picture = [@"https://i.scdn.co/image/" stringByAppendingString:[picture substringFromIndex:14]];
    if (![picture hasPrefix:@"https://"]) return nil;
    NSString *name = picture.lastPathComponent;
    // 40 characters: 16 that say what and how large, then the picture's own.
    NSString *size = name.length != 40 ? nil : [name hasPrefix:@"ab67616d"] ? @"ab67616d0000b273" : [name hasPrefix:@"ab676161"] ? @"ab6761610000e5eb" : nil;
    if (!size) return picture;
    return [NSString stringWithFormat:@"%@%@%@", [picture substringToIndex:picture.length - name.length], size, [name substringFromIndex:16]];
}

static NSCache<NSString *, UIImage *> *largePictures(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 8; });
    return cache;
}

static void fetchLarge(SGRSearchTopCard *card, NSString *address, NSURL *url) {
    __weak SGRSearchTopCard *weakCard = card;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:20];
    request.allowsConstrainedNetworkAccess = NO;   // Low Data Mode keeps Spotify's own picture
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        UIImage *image = data.length && status == 200 ? [UIImage imageWithData:data] : nil;
        image = image.imageByPreparingForDisplay ?: image;
        if (!image) {
            SGLog(@"search: the top result's large cover did not load (%ld, %@)", (long)status, SGErrorCode(error));
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [largePictures() setObject:image forKey:address];
            SGRSearchTopCard *strongCard = weakCard;
            if (strongCard && [strongCard.address isEqualToString:address]) strongCard.large.image = image;
        });
    }] resume];
}

// The result's address for Play, and its sharp picture: from memory, else fetched, once the typing rests, and dropped when
// the card has moved on to another by then. A fetch that failed is not kept, and Spotify's picture stays.
static void readResult(SGRSearchTopCard *card) {
    if (card.address) return;
    NSArray<NSString *> *result = [card result];
    if (!result) return;
    card.play.uri = result[0];
    [card.play draw];
    NSString *address = largeAddress(result[1]);
    card.address = address ?: @"";
    card.large.image = address ? [largePictures() objectForKey:address] : nil;
    NSURL *url = address && !card.large.image ? [NSURL URLWithString:address] : nil;
    if (!url) return;
    NSUInteger wanted = ++card.wanted;
    if (![card typedInto]) {
        fetchLarge(card, address, url);
        return;
    }
    __weak SGRSearchTopCard *weakCard = card;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kTypingRest * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRSearchTopCard *strongCard = weakCard;
        if (strongCard.wanted != wanted || ![strongCard.address isEqualToString:address]) return;
        if ([strongCard onScreen]) fetchLarge(strongCard, address, url);
        else strongCard.address = nil;   // read again when it comes back
    });
}

// The page typed into takes its color from the cover, which often lands after the row is laid out.
static void wash(SGRSearchTopCard *card, UICollectionViewCell *cell) {
    if (card.color && SGRSearchIsTypedList(cell.superview)) SGRSearchWashTyped((UICollectionView *)cell.superview, card.color);
}

static void tint(SGRSearchTopCard *card, UICollectionViewCell *cell, UIImage *image) {
    if (!image || image == card.tinted) return;
    card.tinted = image;
    __weak SGRSearchTopCard *weakCard = card;
    __weak UICollectionViewCell *weakCell = cell;
    SGRHomeTintForCover(image, ^(UIColor *color) {
        SGRSearchTopCard *strongCard = weakCard;
        UICollectionViewCell *strongCell = weakCell;
        if (!strongCard || !strongCell || strongCard.tinted != image || !color) return;
        strongCard.color = color;
        wash(strongCard, strongCell);
    });
}

static void followCover(SGRSearchTopCard *card, UICollectionViewCell *cell) {
    if (card.picture && [card.picture isDescendantOfView:card.cover]) return;
    UIImageView *picture = (UIImageView *)SGFirstView(card.cover, ^BOOL(UIView *v) {
        return [v isKindOfClass:UIImageView.class] && v.bounds.size.width >= 40;
    });
    if (!picture) return;
    card.picture = picture;
    __weak SGRSearchTopCard *weakCard = card;
    __weak UICollectionViewCell *weakCell = cell;
    SGRObserveImage(picture, &kPictureKey, ^(UIImageView *view) {
        SGRSearchTopCard *strongCard = weakCard;
        UICollectionViewCell *strongCell = weakCell;
        if (!strongCard || !strongCell || objc_getAssociatedObject(strongCell, &kCardKey) != strongCard) return;
        // A new picture may be a new result, and the sharp one over it the old result's.
        if (view.image != strongCard.tinted) {
            strongCard.address = nil;
            strongCard.large.image = nil;
            readResult(strongCard);
        }
        tint(strongCard, strongCell, view.image);
    });
    tint(card, cell, picture.image);
}

// The album in the card, or the album of the song in it.
static SGRRestingCover *albumOf(UICollectionViewCell *cell) {
    UIView *element = elementIn(cell.contentView);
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

#pragma mark - moving Spotify's views

// Where Spotify's layout puts a view's middle, in `root`, whatever transforms it or what holds it carry.
static CGPoint laidMiddle(UIView *view, UIView *root) {
    CGPoint p = view.center;
    for (UIView *s = view.superview; s && s != root; s = s.superview) {
        p.x += s.center.x - s.bounds.size.width / 2 - s.bounds.origin.x;
        p.y += s.center.y - s.bounds.size.height / 2 - s.bounds.origin.y;
    }
    return p;
}

static void place(SGRSearchTopCard *card, NSMutableSet<UIView *> *moving, UIView *view, CGAffineTransform to) {
    [moving addObject:view];
    [card.moved addObject:view];
    if (!CGAffineTransformEqualToTransform(view.transform, to)) view.transform = to;
}

// What holds a button beside the cover and the text: the last view over it that does not hold the text too.
static UIView *holderOf(UIView *button, UIView *column) {
    UIView *view = button;
    while (view.superview && ![column isDescendantOfView:view.superview]) view = view.superview;
    return view;
}

// The row's button of that identifier. An album's and a playlist's add is hidden until Spotify knows whether the thing
// is in the library, and comes with no layout pass, so it is placed while hidden; what holds it says whether the row has
// it (an artist's row keeps a hidden set of buttons besides its own).
static UIView *buttonIn(UIView *content, UIView *column, NSString *identifier) {
    return SGFirstView(content, ^BOOL(UIView *v) {
        return [v.accessibilityIdentifier isEqualToString:identifier] && SGShownUnder(holderOf(v, column), content);
    });
}

// Spotify's ⋯ is a grey picture it draws as it is; on glass it gets white dots, as bright as the other circles' glyphs.
static void whiteDots(SGRSearchTopCard *card, UIView *more) {
    UIImageView *icon = [more isKindOfClass:UIButton.class] ? ((UIButton *)more).imageView : nil;
    if (card.icon && card.icon != icon) card.icon.alpha = 1;
    card.icon = icon;
    if (!icon) {
        [card.dots removeFromSuperview];
        return;
    }
    if (!card.dots) {
        UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:kDots weight:UIImageSymbolWeightBold];
        card.dots = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis" withConfiguration:size]];
        card.dots.contentMode = UIViewContentModeCenter;
        card.dots.tintColor = SGRPrimary();
        card.dots.isAccessibilityElement = NO;
    }
    if (card.dots.superview != more) [more addSubview:card.dots];
    if (!CGRectEqualToRect(card.dots.frame, more.bounds)) card.dots.frame = more.bounds;
    if (icon.alpha != 0) icon.alpha = 0;
}

static void glassCircle(SGRSearchTopCard *card, UIView *button) {
    if (!button) return;
    SGRGlassInside(button, &kGlassKey, kButtonSide);
    button.clipsToBounds = NO;
    [card.glassed addObject:button];
}

#pragma mark - layout

static void layoutCard(UICollectionViewCell *cell, SGRSearchTopCard *card) {
    UIView *content = cell.contentView;
    CGSize size = cell.bounds.size;
    // Spotify keeps its rows to a column in the middle of a wide page, and the card keeps to it.
    CGFloat wide = MIN(size.width, SGRHeaderColumn), start = round((size.width - wide) / 2);
    if (card.mark.superview != cell) [cell insertSubview:card.mark atIndex:0];
    if (!CGRectEqualToRect(card.mark.frame, cell.bounds)) card.mark.frame = cell.bounds;
    if (card.tap.view != cell) [cell addGestureRecognizer:card.tap];
    if (card.hold.view != cell) [cell addGestureRecognizer:card.hold];
    // The line goes across the whole page.
    if (card.rule.superview != cell) [cell insertSubview:card.rule atIndex:0];
    CGRect over = CGRectMake(0, 0, size.width, size.height - kAfterLine);
    if (!CGRectEqualToRect(card.rule.frame, over)) card.rule.frame = over;
    SGRLayoutHairline(card.rule, &kLineKey, 0, size.width);

    // The row at its own height, as wide as the column, so its margins are the card's.
    CGFloat rowY = card.rowY >= 0 ? card.rowY : round((size.height - card.natural) / 2);
    if (SGRHoldContent(cell, CGRectMake(start, rowY, wide, card.natural))) [content layoutIfNeeded];
    if (!findParts(card, content)) {
        // Spotify's stacks size what is in them after the cell's first pass, and lay the cell out no more. The row is
        // not shown until it has been looked at again, or it would flash small in the middle of the card's room; one
        // that still has no cover then is shown as it is.
        content.alpha = card.looksAgain ? 1 : 0;
        if (card.looksAgain) return;
        card.looksAgain = YES;
        SGRRepeatViewPass(cell, SGRSettleDelays, ^(UIView *view) { [view setNeedsLayout]; });
        return;
    }
    if (content.alpha != 1) content.alpha = 1;
    // Spotify's swipe to the queue drags the row, which under the card is a strip across the cover: off while it is one.
    UIView *row = resultRow(content);
    for (UIGestureRecognizer *pan in row.gestureRecognizers) {
        if (!pan.enabled || ![pan isKindOfClass:UIPanGestureRecognizer.class]) continue;
        pan.enabled = NO;
        [card.stilled addObject:pan];
    }
    readText(card);
    readResult(card);
    followCover(card, cell);
    wash(card, cell);

    UIFont *titleFont = SGRFont(UIFontTextStyleTitle2, UIFontWeightBold, UIContentSizeCategoryExtraExtraLarge);
    UIFont *subtitleFont = SGRFont(UIFontTextStyleSubheadline, UIFontWeightRegular, UIContentSizeCategoryExtraExtraLarge);
    if (![card.title.font isEqual:titleFont]) card.title.font = titleFont;
    if (![card.subtitle.font isEqual:subtitleFont]) card.subtitle.font = subtitleFont;

    UIView *more = buttonIn(content, card.column, @"Components.UI.ContextMenuButton");
    UIView *add = buttonIn(content, card.column, @"Components.UI.AddToButton");
    UIView *follow = buttonIn(content, card.column, @"Components.UI.StateButton");
    // With no address read, Play is a tap on the row.
    BOOL playable = !card.play.uri || canPlay(card.play.uri);
    BOOL buttons = playable || more || add || follow;
    if (card.play.hidden == playable) card.play.hidden = !playable;

    // Down the cover: the title, the line under it, and the buttons. A second line of title only where all of it fits.
    CGFloat columnX = start + kRowMargin + kCardCover + kColumnGap;
    CGFloat columnWidth = MAX(0, start + wide - kRowMargin - columnX);
    CGFloat subtitleHeight = card.subtitle.text.length ? ceil(subtitleFont.lineHeight) : 0;
    CGFloat under = subtitleHeight + (buttons ? kTextGap + kButtonSide : 0);
    NSInteger lines = ceil(2 * titleFont.lineHeight) + under <= kCardCover + 6 ? 2 : 1;
    if (card.title.numberOfLines != lines) card.title.numberOfLines = lines;
    CGFloat titleHeight = ceil([card.title sizeThatFits:CGSizeMake(columnWidth, CGFLOAT_MAX)].height);
    // The buttons end where the cover does, and the title and its line are in the middle of the room over them.
    CGFloat above = kCardCover - (buttons ? kButtonSide + kTextGap : 0);
    CGFloat top = MAX(0, kCoverTop + round((above - titleHeight - subtitleHeight) / 2));
    CGFloat buttonsY = buttons ? kCoverTop + kCardCover - kButtonSide / 2 : kCoverTop + kCardCover / 2;   // their middle

    // Spotify's row is held where its buttons' middle is ours, so that they stay inside what takes their touches.
    CGFloat heldY = round(buttonsY - card.natural / 2);
    if (heldY != card.rowY) {
        card.rowY = heldY;
        SGRHoldContent(cell, CGRectMake(start, heldY, wide, card.natural));
    }

    BOOL rightToLeft = cell.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGPoint held = content.frame.origin;
    // A point worked out left to right in the cell, mirrored where the page is, in the content's own terms.
    CGPoint (^point)(CGFloat, CGFloat) = ^CGPoint(CGFloat x, CGFloat y) {
        return CGPointMake((rightToLeft ? size.width - x : x) - held.x, y - held.y);
    };
    NSMutableSet<UIView *> *moving = [NSMutableSet set];

    CGPoint coverTo = point(start + kRowMargin + kCardCover / 2, kCoverTop + kCardCover / 2);
    CGPoint coverAt = laidMiddle(card.cover, content);
    CGFloat scale = kCardCover / kCover;
    place(card, moving, card.cover, CGAffineTransformConcat(CGAffineTransformMakeScale(scale, scale),
                                                             CGAffineTransformMakeTranslation(coverTo.x - coverAt.x, coverTo.y - coverAt.y)));
    // An artist's circle stays one.
    CGFloat radius = card.coverRadius >= kCover / 2 - 0.5 ? card.coverRadius : SGRRadiusHeaderCover / scale;
    if (card.cover.layer.cornerRadius != radius) card.cover.layer.cornerRadius = radius;
    if (card.cover.layer.cornerCurve != kCACornerCurveContinuous) card.cover.layer.cornerCurve = kCACornerCurveContinuous;
    UIImageView *picture = card.picture;
    if (picture) {
        // First in it, under the cover that moves (Kit/SGRMovingCover.m).
        if (card.large.superview != picture) [picture insertSubview:card.large atIndex:0];
        if (!CGRectEqualToRect(card.large.frame, picture.bounds)) card.large.frame = picture.bounds;
    }
    if (card.column.alpha != 0) card.column.alpha = 0;

    // Beside Spotify's own text, in the widest view of its height, so they are inside what takes the row's touches.
    UIView *host = card.column.superview;
    for (UIView *v = host.superview; v && v != content && fabs(v.bounds.size.height - host.bounds.size.height) < 0.5; v = v.superview) {
        // Not one of Spotify's stacks: an Encore stack passes no touches to a view that is not its own.
        if (!SGClassNamed(v.class, @"StackView")) host = v;
    }
    for (UIView *own in @[card.title, card.subtitle, card.play]) if (own.superview != host) [host addSubview:own];
    CGPoint hostAt = laidMiddle(host, content);
    hostAt = CGPointMake(hostAt.x - host.bounds.size.width / 2, hostAt.y - host.bounds.size.height / 2);
    void (^lay)(UIView *, CGFloat, CGFloat, CGFloat, CGFloat) = ^(UIView *view, CGFloat x, CGFloat y, CGFloat width, CGFloat height) {
        CGPoint middle = point(x + width / 2, y + height / 2);
        CGRect frame = CGRectMake(middle.x - hostAt.x - width / 2, middle.y - hostAt.y - height / 2, width, height);
        if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
    };
    lay(card.title, columnX, top, columnWidth, titleHeight);
    lay(card.subtitle, columnX, top + titleHeight, columnWidth, subtitleHeight);

    BOOL followIcon = follow && [card.play.uri hasPrefix:@"spotify:artist:"];
    UIView *spotifyFollow = followIcon ? holderOf(follow, card.column) : nil;
    if (card.follow && card.follow != spotifyFollow) card.follow.alpha = 1;
    card.follow = spotifyFollow;
    card.plainFollow = followIcon ? nil : follow;
    CGFloat circle = kButtonSide + kButtonGap;
    CGFloat followWidth = followIcon ? kButtonSide : follow ? follow.bounds.size.width : 0;
    CGFloat room = columnWidth - (more ? circle : 0) - (add ? circle : 0) - (follow ? followWidth + kButtonGap : 0);
    CGFloat word = [card.play wordWidth];
    card.play.compact = word > room;
    [card.play draw];
    CGFloat playWidth = card.play.compact ? kButtonSide : MIN(MAX(kPlayWidth, word), room);
    lay(card.play, columnX, buttonsY - kButtonSide / 2, playWidth, kButtonSide);
    CGFloat x = columnX + (playable ? playWidth + kButtonGap : 0);

    if (followIcon) {
        if (spotifyFollow.alpha != 0) spotifyFollow.alpha = 0;
        [card makeFollowFor:card.play.uri];
        if (card.followHolder.superview != host) [host addSubview:card.followHolder];
        CGPoint middle = point(x + kButtonSide / 2, buttonsY), at = CGPointMake(middle.x - hostAt.x, middle.y - hostAt.y);
        if (!CGPointEqualToPoint(card.followHolder.center, at)) card.followHolder.center = at;
        [card.followCircle feedFrom:follow];
    } else {
        [card.followHolder removeFromSuperview];
        // Whatever else is followed keeps Spotify's button, moved.
        if (follow) {
            CGPoint to = point(x + followWidth / 2, buttonsY), at = laidMiddle(follow, content);
            place(card, moving, holderOf(follow, card.column), CGAffineTransformMakeTranslation(to.x - at.x, to.y - at.y));
        }
    }
    if (follow) x += followWidth + kButtonGap;
    // ⋯ and add stand in one stack, which is moved by the first of them; add then goes on from where that left it.
    UIView *first = more ?: add;
    if (first) {
        UIView *stack = holderOf(first, card.column);
        CGPoint to = point(x + kButtonSide / 2, buttonsY), at = laidMiddle(first, content);
        CGAffineTransform by = CGAffineTransformMakeTranslation(to.x - at.x, to.y - at.y);
        place(card, moving, stack, by);
        if (more && add && add.superview != stack) {
            CGPoint addTo = point(x + circle + kButtonSide / 2, buttonsY), addAt = laidMiddle(add, content);
            place(card, moving, add.superview, CGAffineTransformMakeTranslation(addTo.x - addAt.x - by.tx, addTo.y - addAt.y - by.ty));
        }
    }
    glassCircle(card, more);
    glassCircle(card, add);
    whiteDots(card, more);
    card.more = more;
    UIButton *plus = [add isKindOfClass:UIButton.class] ? (UIButton *)add : nil;
    if (card.add != plus) [card unnameAdd];
    if (card.add && card.add != plus) SGRPlainCheckOnGlass(card.add, NO);
    card.add = plus;
    if (plus) SGRPlainCheckOnGlass(plus, YES);
    [card nameAdd];
    for (UIView *view in card.moved.allObjects) if (![moving containsObject:view]) view.transform = CGAffineTransformIdentity;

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
    for (UIView *own in @[card.mark, card.rule, card.title, card.subtitle, card.play, card.large]) [own removeFromSuperview];
    [cell removeGestureRecognizer:card.tap];
    [cell removeGestureRecognizer:card.hold];
    for (UIGestureRecognizer *pan in card.stilled.allObjects) pan.enabled = YES;
    [card.dots removeFromSuperview];
    card.icon.alpha = 1;
    if (card.add) SGRPlainCheckOnGlass(card.add, NO);
    [card unnameAdd];
    [card.followHolder removeFromSuperview];
    card.follow.alpha = 1;
    for (UIView *view in card.moved.allObjects) view.transform = CGAffineTransformIdentity;
    for (UIView *view in card.glassed.allObjects) [(UIView *)objc_getAssociatedObject(view, &kGlassKey) removeFromSuperview];
    card.cover.layer.cornerRadius = card.coverRadius;
    if (card.coverCurve) card.cover.layer.cornerCurve = card.coverCurve;
    card.column.alpha = 1;
    cell.contentView.alpha = 1;
    SGRReleaseContent(cell);
}

%hook SGRSearchTopRowCell
// What holds the add button can be narrower than its circle (34 pt round a playlist's on the results page), and the rest
// of the circle would be a tap on the row.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    SGRSearchTopCard *card = objc_getAssociatedObject(self, &kCardKey);
    UIButton *add = card.add;
    if (!add || !SGShownUnder(add, (UIView *)self)) return %orig;
    CGPoint middle = [add convertPoint:CGPointMake(CGRectGetMidX(add.bounds), CGRectGetMidY(add.bounds)) toView:(UIView *)self];
    BOOL onCircle = hypot(point.x - middle.x, point.y - middle.y) <= kButtonSide / 2;
    return %orig(onCircle ? middle : point, event);
}

- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    BOOL suggestion = SGRSearchIsSuggestionRow(cell);
    if (!suggestion && !isResultRow(cell)) return %orig;
    noteRow(cell, attributes.indexPath, suggestion);
    if (suggestion) return %orig;
    UICollectionViewLayoutAttributes *result = %orig;
    BOOL top = isTopResult(cell, attributes.indexPath) && resultRow(cell.contentView);
    // A taller row (an episode, a playlist with its genres) says more than a card has room for.
    if (result.size.height > kTallestRow || !top) {
        // The page typed into keeps no color for a top result that stays a row.
        if (top && SGRSearchIsTypedList(cell.superview)) SGRSearchWashTyped((UICollectionView *)cell.superview, nil);
        takeOff(cell);
        return result;
    }
    SGRSearchTopCard *card = objc_getAssociatedObject(cell, &kCardKey) ?: [[SGRSearchTopCard alloc] initWithCell:cell];
    card.natural = result.size.height;
    card.looksAgain = NO;
    [cell setNeedsLayout];
    objc_setAssociatedObject(cell, &kCardKey, card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    result.size = CGSizeMake(result.size.width, kCardHeight);
    return result;
}

// Asked of the card each time, so nothing of it is left once the card is taken off or the cell is used again.
- (NSArray *)accessibilityElements {
    SGRSearchTopCard *card = objc_getAssociatedObject(self, &kCardKey);
    return [card elements] ?: %orig;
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
    return SGSwitchRow(@"Top result card", @"The first search result is shown large, with a Play button", SGRKeySearchTopCard);
}

%ctor {
    if (!SGRedesignedUI()) return;
    if (!SGEnabled(SGRKeySearchTopCard)) return;
    Class cell = SGRSwiftClass(@"Element_List", @"CollectionViewCell");
    if (cell) %init(SGRSearchTopRowCell = cell);
    else SGLog(@"class Element_List CollectionViewCell not found, the first search result stays a row");
}
