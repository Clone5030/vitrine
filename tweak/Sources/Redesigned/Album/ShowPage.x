// A podcast's page, which Spotify builds from the album's template (Album.h): its tabs and its episodes' rows. The
// header's part, the square cover and the publisher's name, is AlbumHeader.x's.
//
// Tree (Spotify 9.1.78, 2026-12-21): under the header, PCFFTabLayoutViewController.tabsViewAccessibilityID holds
// Components.UI.TabsSectionHeading 402x44, with ten TabButtons of which the page's tabs show, each a button over a 2pt
// line in the accent, alpha 1 on the tab in front. Under it a pager with one list per tab.
//
// **The tabs** are drawn by a system segmented control over Spotify's, which are concealed and fired.
//
// **An episode's row** is the album's Encore.ListRow, 206pt: the artwork 114x64 with the title beside it, the
// description, a line "2M+ plays • Nov 19 • 2h 44m" with the explicit badge before it and a progress bar after it, then
// a strip of buttons (⋯, share, download, add, play). Here the length is on the play button, at the strip's leading
// edge; the rest of the line stands over the title, beside the artwork; the strip comes up into the line's place, its
// other buttons moved to the trailing edge; and the row is that much shorter. Everything is moved by a transform and put
// back before the cell is another row's. Text taller than the artwork, as two lines beside a small square, moves the
// description down. Where the title is not beside the artwork (a large text size, a show with no artwork in its rows)
// the line stays where Spotify has it and only the buttons move.
//
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/PlayerState.h"
#import "Album.h"

#pragma mark - the tabs

static void *kLineContext = &kLineContext;

@interface SGRShowTabs : UISegmentedControl
@end

@implementation SGRShowTabs {
    NSArray<UIView *> *_tabs, *_lines;   // Spotify's, those that show, and the line under each
    NSArray<NSString *> *_names;
}

// Spotify's line under a tab: its last child, 2pt tall, whichever tab is in front.
static UIView *lineOf(UIView *tab) {
    return SGFirstView(tab, ^BOOL(UIView *v) { return v.bounds.size.height == 2 && !v.subviews.count; });
}

static UIView *buttonOf(UIView *tab) {
    return SGFirstView(tab, ^BOOL(UIView *v) { return [v isKindOfClass:UIButton.class] && v.accessibilityLabel.length; });
}

- (void)take:(NSArray<UIView *> *)tabs {
    NSMutableArray<UIView *> *lines = [NSMutableArray array];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (UIView *tab in tabs) {
        [lines addObject:lineOf(tab)];
        [names addObject:buttonOf(tab).accessibilityLabel];
    }
    if (![lines isEqualToArray:_lines] || ![names isEqualToArray:_names]) {
        [self stopWatching];
        [self removeAllSegments];
        for (NSUInteger i = 0; i < names.count; i++) [self insertSegmentWithTitle:names[i] atIndex:i animated:NO];
        _tabs = [tabs copy];
        _lines = lines;
        _names = names;
        for (UIView *line in lines) [line addObserver:self forKeyPath:@"alpha" options:0 context:kLineContext];
    }
    [self follow];
}

- (void)follow {
    NSUInteger front = [_lines indexOfObjectPassingTest:^BOOL(UIView *line, NSUInteger i, BOOL *stop) { return line.alpha > 0.5; }];
    if (front != NSNotFound && self.selectedSegmentIndex != (NSInteger)front) self.selectedSegmentIndex = front;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context == kLineContext) [self follow];
    else [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)stopWatching {
    for (UIView *line in _lines) [line removeObserver:self forKeyPath:@"alpha" context:kLineContext];
    _lines = nil;
}

- (void)dealloc { [self stopWatching]; }

- (void)picked {
    if (self.selectedSegmentIndex < (NSInteger)_tabs.count) SGRActivate(buttonOf(_tabs[self.selectedSegmentIndex]));
}

@end

static char kHeadingKey, kTabsKey, kOverlayKey;
// Low in Spotify's 44pt, which are pinned 6pt under the round buttons' foot.
static const CGFloat kTabsHeight = 32, kTabsBelow = 2;

static void layTabs(UIView *heading) {
    NSMutableArray<UIView *> *tabs = [NSMutableArray array];
    SGForEachView(heading, ^(UIView *v) {
        if (SGClassEndsWith(v.class, @"TabButton") && !v.hidden && lineOf(v) && buttonOf(v)) [tabs addObject:v];
    });
    SGRShowTabs *control = objc_getAssociatedObject(heading, &kTabsKey);
    if (tabs.count < 2) {
        control.hidden = YES;
        return;
    }
    if (!control) {
        control = [[SGRShowTabs alloc] initWithFrame:CGRectZero];
        control.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        control.apportionsSegmentWidthsByContent = YES;
        [control addTarget:control action:@selector(picked) forControlEvents:UIControlEventValueChanged];
        objc_setAssociatedObject(heading, &kTabsKey, control, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [heading addSubview:control];
        SGLog(@"redesign show: %lu tabs in a segmented control", (unsigned long)tabs.count);
    }
    control.hidden = NO;
    [control take:tabs];
    for (UIView *sub in heading.subviews) {
        if (sub != control) SGRConceal(sub);
    }
    CGSize size = heading.bounds.size;
    CGRect frame = CGRectMake(SGRSideMargin, size.height - kTabsHeight - kTabsBelow, size.width - 2 * SGRSideMargin, kTabsHeight);
    if (!CGRectEqualToRect(control.frame, frame)) control.frame = frame;
}

#pragma mark - the trailer

static char kTrailerKey, kTrailerScrollKey, kTrailerCardKey;
static const CGFloat kTrailerFade = 48;

// Some shows have a card between the header and the tabs, #282828. It takes the page's color, and is gone by the time it
// would lie behind the name in the bar, whose shade ends right under it. Looked for beside the tabs' part of the
// page and not in it: a show without one is searched on every pass, and that part has the episodes.
static void dressTrailer(UIView *tabs, UIScrollView *scroll) {
    UIView *section = nil;
    for (UIView *part in tabs.superview.subviews) {
        if (part != tabs && (section = SGRFindByIdentifier(part, @"creative-work-trailer-section", &kTrailerKey))) break;
    }
    if (!section) return;
    SGForEachView(section, ^(UIView *v) {
        if (v.bounds.size.width > section.bounds.size.width / 2 && SGRIsSheetSurface(v.layer.backgroundColor)) v.backgroundColor = SGRSolidGlassFill();
    });
    // The scroll view is followed once, and the card can be another by then.
    NSHashTable<UIView *> *current = objc_getAssociatedObject(scroll, &kTrailerCardKey);
    if (!current) {
        current = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(scroll, &kTrailerCardKey, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (![current containsObject:section]) {
        [current removeAllObjects];
        [current addObject:section];
    }
    void (^fade)(UIScrollView *) = ^(UIScrollView *view) {
        UIView *card = current.anyObject;
        if (!card.window) return;
        CGFloat top = [view convertRect:card.bounds fromView:card].origin.y - view.contentOffset.y;
        CGFloat alpha = MAX(0, MIN(1, (top - view.safeAreaInsets.top) / kTrailerFade));
        if (card.alpha != alpha) card.alpha = alpha;
    };
    SGRFollowOffset(scroll, &kTrailerScrollKey, fade);
    fade(scroll);
}

void SGRShowDressPage(UIView *page) {
    UIView *heading = SGRFindByIdentifier(page, @"Components.UI.TabsSectionHeading", &kHeadingKey);
    UIView *container = heading.superview;
    while (container && ![container isKindOfClass:UIScrollView.class]) container = container.superview;
    if (!container) return;
    dressTrailer(heading.superview, (UIScrollView *)container);
    // The scroll view the header and the pinned tabs are in, and the one over the page that takes the finger: their soft
    // edges blurred the cover and the tabs (9.1.90, 2026-12-22). Nothing else goes by under the bar, as the rows end under
    // the tabs.
    SGRHideTopEdge(container);
    SGRHideTopEdge(SGRFindByIdentifier(page, @"PCFFTabLayoutViewController.overlayScrollView", &kOverlayKey));
    // The tabs come after the page's pass, each with a layout of the heading.
    SGRWatchLayout(heading, ^(UIView *view) { layTabs(view); });
    layTabs(heading);
}

#pragma mark - an episode's play button

@interface SGREpisodePlay : UIButton <SGPlayerStateObserver>
@property (nonatomic, weak) UIView *source;      // Spotify's play button, fired
@property (nonatomic, copy) NSString *episode;   // the episode's id
@property (nonatomic, copy) NSString *length;
@end

static BOOL isPlaying(NSString *episode, SPTPlayerState *state) {
    return episode && !state.isPaused && [SGURIString(state.track.URI) isEqualToString:[@"spotify:episode:" stringByAppendingString:episode]];
}

@implementation SGREpisodePlay {
    BOOL _playing, _drawn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    UIButtonConfiguration *look = [UIButtonConfiguration plainButtonConfiguration];
    look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    look.baseForegroundColor = SGRPrimary();
    look.background.backgroundColor = SGRSolidGlassFill();
    // The capsule is 30pt; the button takes touches over the whole strip.
    look.background.backgroundInsets = NSDirectionalEdgeInsetsMake(9, 0, 9, 0);
    look.contentInsets = NSDirectionalEdgeInsetsMake(0, 12, 0, 12);
    look.imagePadding = 5;
    look.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold];
    look.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attributes) {
        NSMutableDictionary *own = [attributes mutableCopy];
        own[NSFontAttributeName] = SGRMonospacedDigitsFont(SGRFont(UIFontTextStyleFootnote, UIFontWeightSemibold, UIContentSizeCategoryExtraExtraLarge));
        return own;
    };
    self.configuration = look;
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    SGAddPlayerStateObserver(self);
    return self;
}

- (void)tapped { SGRActivate(self.source); }

- (void)showEpisode:(NSString *)episode length:(NSString *)length {
    BOOL playing = isPlaying(episode, SGPlayerState());
    self.episode = episode;
    if (_drawn && playing == _playing && (length == _length || [length isEqualToString:_length])) return;
    _playing = playing;
    _drawn = YES;
    self.length = length;
    UIButtonConfiguration *look = self.configuration;
    look.image = [UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill"];
    look.title = length;
    self.configuration = look;
}

- (void)playerStateDidChange:(SPTPlayerState *)state { [self showEpisode:self.episode length:self.length]; }

// Spotify's own word, Play or Pause in the app's language, then the length.
- (NSString *)accessibilityLabel {
    NSString *word = self.source.accessibilityLabel ?: @"";
    return self.length ? [NSString stringWithFormat:@"%@, %@", word, self.length] : word;
}

@end

#pragma mark - an episode's row

// What a dressed row changed, to be put back.
@interface SGREpisodeRow : NSObject
@property (nonatomic, strong) NSHashTable<UIView *> *moved;
@property (nonatomic, weak) UIView *play;
@property (nonatomic, weak) UILabel *label;
@property (nonatomic, strong) NSAttributedString *full;   // the line as Spotify wrote it
@property (nonatomic, copy) NSString *shown;              // and its text without the length
@property (nonatomic, strong) UIColor *color;
@property (nonatomic, weak) NSLayoutConstraint *foot;     // the row's foot on its cell's
@property (nonatomic) CGFloat cut;                        // how much shorter the row is than Spotify's
@end

@implementation SGREpisodeRow
@end

static char kDressKey, kPlayPillKey, kArtKey, kNameKey, kLabelKey, kMoreKey, kPlayKey, kDescriptionKey, kDividerKey, kRowKey;
// Between the line and the title under it.
static const CGFloat kLineGap = 2;

static NSString *const kBullet = @" • ";

// Moved by a transform, which a layout leaves alone, and noted to be put back.
static void move(SGREpisodeRow *dress, UIView *view, CGFloat x, CGFloat y) {
    if (!view) return;
    [dress.moved addObject:view];
    SGRAlbumMove(view, x, y);
}

// Where Spotify laid `view`, in the row: its place less what this moved it by.
static CGRect laid(UIView *view, UIView *row) {
    return CGRectOffset(SGFrameIn(view, row), -view.transform.tx, -view.transform.ty);
}

static void undress(UICollectionViewCell *cell) {
    SGREpisodeRow *dress = objc_getAssociatedObject(cell, &kDressKey);
    if (!dress) return;
    objc_setAssociatedObject(cell, &kDressKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *view in dress.moved) SGRAlbumMove(view, 0, 0);
    // Only where it is still this row's text: Spotify may have written the next one already.
    UILabel *label = dress.label;
    if ([label.text isEqualToString:dress.shown]) label.attributedText = dress.full;
    label.textColor = dress.color;
    dress.play.alpha = 1;
    [(UIView *)objc_getAssociatedObject(cell, &kPlayPillKey) removeFromSuperview];
    dress.foot.constant = 0;
}

// The line without its last part, the length, which is `length`. A line of one part is the whole of it.
static NSAttributedString *withoutLength(NSAttributedString *line, NSString **length) {
    NSRange bullet = [line.string rangeOfString:kBullet options:NSBackwardsSearch];
    if (bullet.location == NSNotFound) return line;
    *length = [line.string substringFromIndex:NSMaxRange(bullet)];
    return [line attributedSubstringFromRange:NSMakeRange(0, bullet.location)];
}

BOOL SGRShowDressRow(UICollectionViewCell *cell, UIView *row) {
    UILabel *label = (UILabel *)SGRFindByIdentifier(row, @"EncoreConsumerMobile.View.Granular.Metadata-internal", &kLabelKey);
    UIView *more = SGRFindByIdentifier(row, @"Components.UI.ContextMenuButton*", &kMoreKey);
    UIView *play = SGRFindByIdentifier(row, @"header-play-button", &kPlayKey);
    UIView *name = SGRFindByIdentifier(row, @"EncoreConsumerMobile.View.Granular.Title", &kNameKey).superview;
    if (![label isKindOfClass:UILabel.class] || !label.text.length || !more || !play || !name) return NO;
    UIView *line = label, *buttons = play, *strip;
    while (line && line != row && !SGClassEndsWith(line.class, @"ContentSizeCategoryDynamicLayout")) line = line.superview;
    // Both ⋯ and play are in the row of buttons, and that is in the strip.
    while (buttons && ![more isDescendantOfView:buttons]) buttons = buttons.superview;
    strip = buttons.superview;
    if (!line || line == row || !strip || ![strip isDescendantOfView:row]) return NO;

    SGREpisodeRow *dress = objc_getAssociatedObject(cell, &kDressKey);
    if (!dress) {
        dress = [SGREpisodeRow new];
        dress.moved = [NSHashTable weakObjectsHashTable];
        dress.color = label.textColor;
        objc_setAssociatedObject(cell, &kDressKey, dress, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    dress.play = play;
    dress.label = label;
    // By its text: the color below is in the attributes, and a line written on every pass lays the cell out again.
    if (![label.text isEqualToString:dress.shown]) dress.full = label.attributedText;
    NSString *length = nil;
    NSAttributedString *shown = withoutLength(dress.full, &length);
    dress.shown = shown.string;
    if (![label.text isEqualToString:shown.string]) label.attributedText = shown;
    if (![label.textColor isEqual:SGRPageSecondary()]) label.textColor = SGRPageSecondary();

    BOOL rtl = row.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    UIView *art = SGRFindByIdentifier(row, @"Encore.ImageView", &kArtKey);
    CGRect artwork = art ? laid(art, row) : CGRectZero, title = laid(name, row), text = laid(line, row);
    CGFloat height = text.size.height + kLineGap + title.size.height;
    CGFloat wide = ceil(shown.size.width) + (rtl ? line.bounds.size.width - CGRectGetMaxX([line convertRect:label.bounds fromView:label])
                                                 : [line convertRect:label.bounds fromView:label].origin.x);
    BOOL beside = art && title.size.width >= wide
               && (rtl ? CGRectGetMaxX(title) <= artwork.origin.x + 1 : title.origin.x >= CGRectGetMaxX(artwork) - 1);
    UIView *about = SGRFindByIdentifier(row, @"EncoreConsumerMobile.View.Granular.Description", &kDescriptionKey);
    if (about.hidden) about = nil;
    CGFloat cut = 0, spill = MAX(0, ceil(height - artwork.size.height));
    if (beside) {
        CGFloat top = round(artwork.origin.y + (artwork.size.height + spill - height) / 2);
        move(dress, line, rtl ? CGRectGetMaxX(title) - CGRectGetMaxX(text) : title.origin.x - text.origin.x, top - text.origin.y);
        move(dress, name, 0, top + text.size.height + kLineGap - title.origin.y);
        move(dress, about, 0, spill);
        // The line's own height and the gap over it.
        cut = CGRectGetMaxY(text) - spill - CGRectGetMaxY(about ? laid(about, row) : artwork);
    } else {
        move(dress, line, 0, 0);
        move(dress, name, 0, 0);
        move(dress, about, 0, 0);
    }
    dress.cut = MAX(0, round(cut));

    // Spotify's play button is the last of them: the others move into its place.
    dress.play.alpha = 0;
    CGRect played = [buttons convertRect:play.bounds fromView:play];
    CGFloat last = rtl ? buttons.bounds.size.width : 0;
    for (UIView *sub in buttons.subviews) {
        if ([play isDescendantOfView:sub] || sub.bounds.size.width < 1) continue;
        last = rtl ? MIN(last, CGRectGetMinX(sub.frame)) : MAX(last, CGRectGetMaxX(sub.frame));
    }
    move(dress, buttons, rtl ? CGRectGetMinX(played) - last : CGRectGetMaxX(played) - last, 0);
    move(dress, strip, 0, -dress.cut);
    UIView *divider = SGFindRemembered(row, &kDividerKey, ^BOOL(UIView *v) { return SGClassEndsWith(v.class, @"ListRow7Divider"); });
    move(dress, divider, 0, -dress.cut);

    SGREpisodePlay *pill = objc_getAssociatedObject(cell, &kPlayPillKey);
    if (!pill) {
        pill = [[SGREpisodePlay alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(cell, &kPlayPillKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    pill.source = play;
    NSRange dash = [more.accessibilityIdentifier rangeOfString:@"-"];
    [pill showEpisode:dash.location == NSNotFound ? nil : [more.accessibilityIdentifier substringFromIndex:NSMaxRange(dash)] length:length];
    // In the strip, whose stack asks its own views for a touch first: the empty one before the buttons lies over most of
    // the pill and took it.
    for (UIView *sub in strip.subviews) {
        if ([sub isMemberOfClass:UIView.class] && sub.userInteractionEnabled) sub.userInteractionEnabled = NO;
    }
    CGSize room = strip.bounds.size;
    CGFloat width = ceil([pill sizeThatFits:CGSizeMake(CGFLOAT_MAX, room.height)].width);
    CGRect frame = CGRectMake(rtl ? room.width - width : 0, 0, width, room.height);
    if (!CGRectEqualToRect(pill.frame, frame)) pill.frame = frame;
    if (pill.superview != strip) [strip addSubview:pill];
    return YES;
}

// What pins the row's foot to its cell's.
static NSLayoutConstraint *footOf(UIView *content) {
    for (NSLayoutConstraint *pin in content.constraints) {
        if (pin.firstItem == content.subviews.firstObject && pin.firstAttribute == NSLayoutAttributeBottom && pin.secondItem == content) return pin;
    }
    return nil;
}

%hook _TtC12Element_List18CollectionViewCell
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewLayoutAttributes *result = %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (!SGClassNamed(object_getClass(cell.contentView.subviews.firstObject), @"RetrievalListStructuredData")) return result;
    UIView *page = SGRAlbumPageOf(cell);
    if (!page || !SGRAlbumIsShow(page)) return result;
    // Dressed at its size, which it does not have before its first pass.
    [cell.contentView layoutIfNeeded];
    // By class: the row has its identifier only after Spotify has measured it.
    UIView *row = SGFindRemembered(cell.contentView, &kRowKey, ^BOOL(UIView *v) { return SGClassEndsWith(v.class, @"Encore7ListRow"); });
    CGFloat before = ((SGREpisodeRow *)objc_getAssociatedObject(cell, &kDressKey)).foot.constant;
    if (!row || !SGRShowDressRow(cell, row)) undress(cell);
    // The row keeps Spotify's height and hangs out under its shorter cell, by the constraint that pins it there. Holding
    // the content's frame instead fought the cell's own layout, which never ended in a sheet's animation (2026-12-22).
    SGREpisodeRow *dress = objc_getAssociatedObject(cell, &kDressKey);
    dress.foot = footOf(cell.contentView);
    CGFloat foot = dress.foot ? dress.cut : 0;
    if (dress && dress.foot.constant != foot) dress.foot.constant = foot;
    result.size = CGSizeMake(result.size.width, result.size.height + before - foot);
    static BOOL logged;
    if (dress && !logged) {
        logged = YES;
        SGLog(@"redesign show: an episode's row %.0fpt, %.0f less than Spotify's", result.size.height, foot);
    }
    return result;
}

- (void)prepareForReuse {
    %orig;
    undress((UICollectionViewCell *)self);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC12Element_List18CollectionViewCell"]);
}
