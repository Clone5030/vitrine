#import "ModSearchPage.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Settings/SGRestartBar.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Native/NowPlayingBar/NowPlayingBar.h"

static const CGFloat kBarHeight = 48, kBarGap = 8, kCloseGap = 10, kBarWidest = 480;
static char kCapsulePane, kCapsuleDim, kClosePane, kCloseDim;
static NSString *const kSettingsSearchHistory = @"spotifyglass.settingsSearch.visited";

// The field in a glass capsule. While a search is on, a round close button stands beside it.
@interface SGModSearchBar : UIView
@property (nonatomic, strong, readonly) UITextField *field;
@property (nonatomic, strong, readonly) UIButton *close;
@property (nonatomic) BOOL active;
@end

@implementation SGModSearchBar {
    UIView *_capsule;
    UIImageView *_icon;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    _capsule = [UIView new];
    [self addSubview:_capsule];
    _field = [UITextField new];
    _field.font = SGCappedFont(SGSearchFont(), 36);   // the bar is 48pt tall
    _field.textColor = UIColor.whiteColor;
    _field.tintColor = SGAccentMark();
    _field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:SGL(@"Search")
        attributes:@{NSForegroundColorAttributeName: SGGrey()}];
    _field.autocorrectionType = UITextAutocorrectionTypeNo;
    _field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _field.clearButtonMode = UITextFieldViewModeWhileEditing;
    _field.returnKeyType = UIReturnKeySearch;
    _field.accessibilityLabel = SGL(@"Search Vitrine settings");
    _field.accessibilityIdentifier = @"vitrine.settings.search.field";
    // Beside the field rather than its leftView, which stays on the left in a right-to-left layout.
    _icon = SGSymbolView(@"magnifyingglass", 17, UIImageSymbolWeightMedium, 20);
    _icon.tintColor = UIColor.whiteColor;
    [_capsule addSubview:_icon];
    [_capsule addSubview:_field];
    _close = [UIButton buttonWithType:UIButtonTypeSystem];
    [_close setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    _close.tintColor = UIColor.whiteColor;
    _close.accessibilityLabel = SGL(@"Close settings search");
    _close.accessibilityIdentifier = @"vitrine.settings.search.close";
    _close.alpha = 0;
    [self addSubview:_close];
    return self;
}

- (void)setActive:(BOOL)active {
    if (_active == active) return;
    _active = active;
    void (^change)(void) = ^{
        self->_close.alpha = active;
        [self setNeedsLayout];
        [self layoutIfNeeded];
    };
    BOOL still = UIAccessibilityIsReduceMotionEnabled();
    if (active && !still && _close.alpha == 0) _close.transform = CGAffineTransformMakeScale(0.6, 0.6);
    [UIView animateWithDuration:still ? 0.2 : 0.35 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self->_close.transform = active || still ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.6, 0.6);
        if (still) self->_close.alpha = active;
        else change();
    } completion:nil];
    if (still) [UIView performWithoutAnimation:^{ [self setNeedsLayout]; [self layoutIfNeeded]; }];
}

static void dress(UIView *host, const void *pane, const void *dim) {
    CGFloat radius = kBarHeight / 2;
    UIView *glass = SGGlassFor(host, pane);
    glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    glass.frame = host.bounds;
    SGShapeGlass(glass, radius, YES);
    // The approximated glass below iOS 26 is thinner than Search's own field, and does not go solid by itself.
    if (SGBelowiOS26()) {
        SGRDarkenGlass(glass, dim, radius, SGRBarDim);
        SGRGlassSetFilm(glass, YES, radius);
    }
    BOOL solid = UIAccessibilityIsReduceTransparencyEnabled();
    glass.hidden = solid;
    host.backgroundColor = solid ? UIColor.systemGray5Color : nil;
    host.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.2].CGColor;   // or it is one with the cards under it
    host.layer.borderWidth = solid ? 1 : 0;
    host.layer.cornerRadius = radius;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, close = kBarHeight + kCloseGap;
    BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _capsule.frame = CGRectMake(rtl && _active ? close : 0, 0, MAX(1, width - (_active ? close : 0)), kBarHeight);
    CGFloat inside = _capsule.bounds.size.width, icon = 24, text = 44, end = 12;
    _field.textAlignment = rtl ? NSTextAlignmentRight : NSTextAlignmentNatural;
    _icon.center = CGPointMake(rtl ? inside - icon : icon, kBarHeight / 2);
    _field.frame = CGRectMake(rtl ? end : text, 0, MAX(1, inside - text - end), kBarHeight);
    _close.bounds = CGRectMake(0, 0, kBarHeight, kBarHeight);   // its transform is the animation's
    _close.center = CGPointMake(rtl ? kBarHeight / 2 : width - kBarHeight / 2, kBarHeight / 2);
    dress(_capsule, &kCapsulePane, &kCapsuleDim);
    dress(_close, &kClosePane, &kCloseDim);
    SGGlassFor(_capsule, &kCapsulePane).accessibilityIdentifier = @"vitrine.settings.search.glass";
}

@end

// An index entry contains only descriptors, not live controllers or actions. Re-resolve the path
// against newly built pages at selection time so a stale result never invokes the wrong setting.
@interface SGModSearchStep : NSObject
@property (nonatomic) NSUInteger section, row;
@property (nonatomic, copy) NSString *title, *key, *sectionTitle;
@property (nonatomic, copy) NSArray<NSString *> *oldNames;   // SGFormerly's, among the row's other search words
@end
@implementation SGModSearchStep
@end

@interface SGModSearchEntry : NSObject
@property (nonatomic, copy) NSString *title, *breadcrumb, *text, *normalizedTitle, *normalizedEnglish;
@property (nonatomic, copy) NSArray<SGModSearchStep *> *steps;
@property (nonatomic, copy) NSString *symbol, *sectionSymbol;
@property (nonatomic, strong) UIColor *sectionTint;
@property (nonatomic, strong) UIColor *tint;
@property (nonatomic) BOOL openPage;
@property (nonatomic) NSInteger rank;
@end
@implementation SGModSearchEntry
@end

static NSString *normalized(NSString *text) {
    return [[(text ?: @"") stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:NSLocale.currentLocale] lowercaseString];
}

static NSArray<NSString *> *tokens(NSString *text) {
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *word in [normalized(text) componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet]) {
        if (word.length) [words addObject:word];
    }
    return words;
}

// "Page › Section". The main page is where every path starts, so only its own rows say it.
static NSString *joined(NSArray<NSString *> *parts) {
    NSMutableArray *shown = [NSMutableArray array];
    for (NSString *part in parts) [shown addObject:SGL(part)];
    if (shown.count > 1) [shown removeObjectAtIndex:0];
    return [shown componentsJoinedByString:@" › "];
}

static NSString *sectionName(SGModSection *section) { return section.searchTitle ?: section.title; }
static BOOL rowVisible(SGModRow *row) { return !row.visible || row.visible(); }

static void appendEntry(NSMutableArray<SGModSearchEntry *> *entries, SGModRow *row, NSString *title,
                        NSArray<NSString *> *parents, NSArray<SGModSearchStep *> *steps, NSString *symbol, UIColor *tint, BOOL alias) {
    if (!title.length) return;
    SGModSearchEntry *entry = [SGModSearchEntry new];
    entry.title = title;
    NSArray<NSString *> *path = alias && ![parents.lastObject isEqualToString:row.title] ? [parents arrayByAddingObject:row.title] : parents;
    entry.breadcrumb = joined(path);
    entry.normalizedTitle = normalized(SGL(title));
    entry.normalizedEnglish = normalized(title);
    NSMutableArray *words = [NSMutableArray arrayWithArray:@[title, row.subtitle ?: @"", row.info ?: @""]];
    [words addObjectsFromArray:path];
    if (!alias) {
        if (row.menu) [words addObjectsFromArray:row.menu];
        if (row.segments) [words addObjectsFromArray:row.segments];
        if (row.searchTerms) [words addObjectsFromArray:row.searchTerms];
    }
    // A search finds a row by its English text and by the text shown for it.
    for (NSString *word in words.copy) {
        NSString *shown = SGL(word);
        if (shown != word) [words addObject:shown];
    }
    entry.text = normalized([words componentsJoinedByString:@" "]);
    entry.steps = steps;
    entry.symbol = row.symbol ?: symbol;
    entry.tint = row.tint ?: tint;
    entry.sectionSymbol = symbol ?: row.symbol;
    entry.sectionTint = tint ?: row.tint;
    // A choice (unlike a page link) is a setting in its own right; show the original row first.
    entry.openPage = row.page != nil && (alias || !row.searchTerms.count);
    [entries addObject:entry];
}

static void collectEntries(NSArray<SGModSection *> *sections, NSArray<NSString *> *parents,
                           NSArray<SGModSearchStep *> *prefix, NSString *symbol, UIColor *tint,
                           NSMutableArray<SGModSearchEntry *> *entries) {
    // All current settings trees are much shallower. Bound the depth even if a future page links back.
    if (prefix.count >= 8) return;
    [sections enumerateObjectsUsingBlock:^(SGModSection *section, NSUInteger s, BOOL *stop) {
        [section.rows enumerateObjectsUsingBlock:^(SGModRow *row, NSUInteger r, BOOL *stopRow) {
            if (!row.title.length || !rowVisible(row)) return;
            SGModSearchStep *step = [SGModSearchStep new];
            step.section = s;
            step.row = r;
            step.title = row.title;
            step.key = row.key;
            step.oldNames = [row.searchAliases ?: @[] arrayByAddingObjectsFromArray:row.searchTerms ?: @[]];
            step.sectionTitle = sectionName(section);
            NSArray *path = [prefix arrayByAddingObject:step];
            NSArray *crumbs = parents;
            // The root's headings only group its rows: a result there reads "Vitrine", as its pages' settings read.
            NSString *heading = sectionName(section);
            if (prefix.count && heading.length && ![heading isEqualToString:parents.lastObject]) crumbs = [parents arrayByAddingObject:heading];
            appendEntry(entries, row, row.title, crumbs, path, symbol, tint, NO);
            for (NSString *alias in row.searchAliases) appendEntry(entries, row, alias, crumbs, path, symbol, tint, YES);
            if (!row.searchChildren || !row.page) return;
            // Only explicit descriptor factories are walked. No view loading, row action, value block,
            // preference setter, or network refresh is invoked by the search index.
            @autoreleasepool {
                UIViewController *child = row.page();
                if ([child isKindOfClass:SGModPage.class]) {
                    collectEntries(((SGModPage *)child).settingsSections, [parents arrayByAddingObject:row.title],
                                   path, row.symbol ?: symbol, row.tint ?: tint, entries);
                }
            }
        }];
    }];
}

static BOOL sameText(NSString *a, NSString *b) { return a == b || [a isEqualToString:b]; }
static BOOL matchesStep(SGModRow *row, SGModSearchStep *step) {
    return row && sameText(row.title, step.title) && sameText(row.key, step.key);
}

static SGModRow *resolveStep(NSArray<SGModSection *> *sections, SGModSearchStep *step) {
    if (step.section < sections.count) {
        SGModSection *section = sections[step.section];
        if (sameText(sectionName(section), step.sectionTitle) && step.row < section.rows.count) {
            SGModRow *row = section.rows[step.row];
            if (matchesStep(row, step) && rowVisible(row)) return row;
        }
    }
    // Sections can move when a feature becomes available. Recover only an unambiguous exact match.
    SGModRow *found = nil;
    for (SGModSection *section in sections) {
        if (!sameText(sectionName(section), step.sectionTitle)) continue;
        for (SGModRow *row in section.rows) {
            if (!matchesStep(row, step) || !rowVisible(row)) continue;
            if (found) return nil;
            found = row;
        }
    }
    return found;
}

static NSInteger titleScore(NSString *title, NSArray<NSString *> *words, NSString *phrase) {
    if ([title isEqualToString:phrase]) return 0;
    if ([title hasPrefix:phrase]) return 1;
    if ([title containsString:phrase]) return 2;
    for (NSString *word in words) {
        if (![title containsString:word]) return 4;
    }
    return 3;
}

// A row ranks by its title as it is shown or in English, whichever the search matches better.
static NSInteger score(SGModSearchEntry *entry, NSArray<NSString *> *words, NSString *phrase) {
    for (NSString *word in words) {
        if (![entry.text containsString:word]) return -1;
    }
    return MIN(titleScore(entry.normalizedTitle, words, phrase), titleScore(entry.normalizedEnglish, words, phrase));
}

@interface SGModSearchPage () <UITextFieldDelegate>
@end

@implementation SGModSearchPage {
    SGModSearchBar *_bar;
    NSArray<SGModSection *> *_original;
    NSArray<SGModSearchEntry *> *_catalog, *_results;
    NSArray<SGModSearchEntry *> *_historyRows;
    BOOL _filtering;
    BOOL _barShown;
    CGFloat _keyboardTop;   // how much of the bottom of the page the keyboard covers
    // What the tab bar and the player bar take, measured once a layout: it walks the whole window. The list keeps the
    // first, the field stands on the second, which is less while the player is in the minimized tab bar's row.
    CGFloat _barsRoom, _floatingRoom;
    CGFloat _playerWidth, _playerHost;   // the player's width as last told, and the width of the page then
    CGFloat _restOffset;    // where the settings were when the search began
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _original = self.settingsSections;
    self.tableView.accessibilityIdentifier = @"vitrine.settings.root";
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _bar = [SGModSearchBar new];
    _bar.field.delegate = self;
    [_bar.field addTarget:self action:@selector(queryChanged) forControlEvents:UIControlEventEditingChanged];
    [_bar.close addTarget:self action:@selector(closeSearch) forControlEvents:UIControlEventTouchUpInside];
    __weak typeof(self) weakSelf = self;
    self.tableView.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc] initWithName:SGL(@"Search settings") actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
        return [weakSelf accessibleSearch:action];
    }]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillHideNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(playerBarMoved) name:SGPlayerBarMovedNotification object:nil];
}

// Save identities, not search strings or localized titles. Prefer the actual
// preference key; for pages/actions without keys use the descriptor path.
static NSArray<NSString *> *historyIdentity(SGModSearchEntry *entry) {
    SGModSearchStep *last = entry.steps.lastObject;
    NSMutableArray *parts = [NSMutableArray array];
    if (last.key.length) [parts addObjectsFromArray:@[@"key", last.key]];
    else {
        [parts addObject:@"path"];
        for (SGModSearchStep *step in entry.steps) {
            // The root's rows were stored before its sections had headings, and may move from one to another.
            [parts addObject:step == entry.steps.firstObject ? @"" : step.sectionTitle ?: @""];
            [parts addObject:step.key.length ? step.key : step.title ?: @""];
        }
    }
    // Aliases such as Equalizer are authored settings descriptors, not
    // raw queries. Preserve the selected destination and its display title.
    if (![entry.title isEqualToString:last.title]) [parts addObjectsFromArray:@[@"alias", entry.title]];
    return parts;
}

static BOOL wasNamed(SGModSearchStep *step, NSString *name) {
    return [step.title isEqualToString:name] || [step.oldNames containsObject:name];
}

// A row without a key is remembered by its path, which an update can change by renaming a page or moving a row. Such a
// path is read by the row's own name, now or before: the one row that had it, or of several the one still on its page.
static SGModSearchEntry *renamedEntry(NSArray<SGModSearchEntry *> *catalog, NSArray *identity) {
    if (identity.count < 3 || ![identity.firstObject isEqual:@"path"] || [identity containsObject:@"alias"]) return nil;
    NSString *name = identity.lastObject, *page = identity[2];
    if (![name isKindOfClass:NSString.class] || ![page isKindOfClass:NSString.class]) return nil;
    SGModSearchEntry *found = nil, *onPage = nil, *keyed = nil;
    NSUInteger count = 0, countOnPage = 0, countKeyed = 0;
    for (SGModSearchEntry *entry in catalog) {
        SGModSearchStep *last = entry.steps.lastObject;
        if (![entry.title isEqualToString:last.title] || !wasNamed(last, name)) continue;
        // A page whose rows moved onto the page above it lives on as the switch of its name there (Gradient on Home).
        if (last.key.length) {
            if (!wasNamed(entry.steps.firstObject, page)) continue;
            keyed = entry;
            countKeyed++;
            continue;
        }
        found = entry;
        count++;
        if (!wasNamed(entry.steps.firstObject, page)) continue;
        onPage = entry;
        countOnPage++;
    }
    return countOnPage == 1 ? onPage : count == 1 ? found : !count && countKeyed == 1 ? keyed : nil;
}

- (void)ensureSearchCatalog {
    if (_catalog) return;
    NSMutableArray *catalog = [NSMutableArray array];
    collectEntries(_original, @[@"Vitrine"], @[], nil, nil, catalog);
    _catalog = [catalog copy];
}

- (void)rememberSetting:(SGModSearchEntry *)entry {
    if (!entry.steps.count) return;
    NSArray *identity = historyIdentity(entry);
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableArray *history = [[defaults arrayForKey:kSettingsSearchHistory] mutableCopy] ?: [NSMutableArray new];
    [history removeObject:identity];
    [history insertObject:identity atIndex:0];
    if (history.count > 12) [history removeObjectsInRange:NSMakeRange(12, history.count-12)];
    [defaults setObject:history forKey:kSettingsSearchHistory];
}

- (void)showSearchHistory {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [self ensureSearchCatalog];
    NSMutableArray<SGModSearchEntry *> *entries = [NSMutableArray new];
    NSMutableArray *rows = [NSMutableArray new];
    for (id identity in [defaults arrayForKey:kSettingsSearchHistory]) {
        if (![identity isKindOfClass:NSArray.class]) continue;
        SGModSearchEntry *entry = nil;
        for (SGModSearchEntry *candidate in _catalog) {
            if (![historyIdentity(candidate) isEqual:identity]) continue;
            entry = candidate;
            break;
        }
        entry = entry ?: renamedEntry(_catalog, identity);
        if (!entry || [entries containsObject:entry]) continue;
        [entries addObject:entry];
        SGModRow *row = SGWithStyle(SGActionRow(entry.title, entry.breadcrumb, ^{}), SGActionStylePlain);
        row.symbol = entry.sectionSymbol ?: @"gearshape";
        row.tint = entry.sectionTint;
        [rows addObject:row];
    }
    _historyRows = [entries copy];
    if (rows.count) [rows addObject:SGActionRow(@"Clear recently visited settings", nil, ^{})];
    [self replaceSettingsSections:rows.count ? @[SGSection(@"Recently visited settings", rows)] : @[]];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self placeSearch];
}

// From the foot of the page to the bottom of the field: the tab bar, the player bar and the restart bar, or the keyboard.
- (CGFloat)liftOver:(CGFloat)room {
    UITableView *table = self.tableView;
    CGFloat bars = room + table.safeAreaInsets.bottom + MAX(kBarGap, SGRestartBarRoom(table));
    return MAX(bars, _keyboardTop > 0 ? _keyboardTop + kBarGap : 0);
}

// Inside the player's animation, on its way into the minimized tab bar's row or back.
- (void)playerBarMoved {
    if (!_bar.window || !self.tableView.window) return;
    SGBarBottomInsetForView(self.tableView, &_floatingRoom);
    [self placeSearch];
    [_bar layoutIfNeeded];
}

// As wide as the player above the tab bar, Spotify's or the redesign's, or as the whole row while the minimized tab bar has
// it, or as the cards where there is no such player: nothing playing yet, a phone on its side. An iPad's and an open iPhone Duo's page places it itself.
// `x` is its left end.
- (CGFloat)searchWidthIn:(UIView *)host left:(CGFloat *)x {
    CGFloat span;
    if (SGPageBarSpan(host, self.tableView, kBarWidest, x, &span)) return span;
    span = [self phoneSearchWidthIn:host];
    *x = (host.bounds.size.width - span) / 2;
    return span;
}

- (CGFloat)phoneSearchWidthIn:(UIView *)host {
    CGFloat width = host.bounds.size.width;
    if (host.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassCompact
        && host.traitCollection.verticalSizeClass != UIUserInterfaceSizeClassCompact) {
        CGRect row = SGNativeUI() ? SGNowPlayingCardFrameIn(host) : SGRTabBarMinimizedRow(host);
        if (CGRectIsNull(row) && SGRedesignedUI()) row = SGRNowPlayingRowIn(host);
        if (!CGRectIsNull(row)) {
            _playerWidth = CGRectGetWidth(row);
            _playerHost = width;
        }
        if (_playerWidth > 0 && _playerHost == width) return _playerWidth;
    }
    UIEdgeInsets margins = self.tableView.layoutMargins;
    return MIN(width - 2 * MAX(16, MAX(margins.left, margins.right)), kBarWidest);
}

- (void)placeSearch {
    UIView *host = _bar.superview;
    if (!host) return;
    CGSize room = host.bounds.size;
    CGFloat x, width = [self searchWidthIn:host left:&x];
    if (width <= 0) return;
    CGRect frame = CGRectMake(x, room.height - [self liftOver:_floatingRoom] - kBarHeight, width, kBarHeight);
    if (!CGRectEqualToRect(_bar.frame, frame)) _bar.frame = frame;
}

// Over the page rather than in it, as the restart bar is: a table scrolls a focused field in it above the keyboard, and
// would take its rows along. It fades with the page's push or pop.
- (void)showBar:(BOOL)shown {
    UIView *host = self.navigationController.view;
    if (shown && _bar.superview != host) {
        _bar.alpha = 0;
        _barsRoom = SGBarBottomInsetForView(self.tableView, &_floatingRoom);
        [host addSubview:_bar];
        [UIView performWithoutAnimation:^{ [self placeSearch]; }];
    }
    SGModSearchBar *bar = _bar;
    void (^settled)(void) = ^{
        bar.alpha = self->_barShown;
        if (!self->_barShown) [bar removeFromSuperview];
    };
    _barShown = shown;
    if (![self.transitionCoordinator animateAlongsideTransition:^(id context) { bar.alpha = shown; }
                                                    completion:^(id context) { settled(); }]) settled();
}

// The rows and headings on screen fade in, so one list taking another's place is no hard cut.
- (void)fadeInRows {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    UITableView *table = self.tableView;
    [table layoutIfNeeded];
    NSMutableArray<UIView *> *content = [NSMutableArray arrayWithArray:table.visibleCells];
    for (NSInteger section = 0; section < table.numberOfSections; section++) {
        UIView *header = [table headerViewForSection:section], *footer = [table footerViewForSection:section];
        if (header) [content addObject:header];
        if (footer) [content addObject:footer];
    }
    for (UIView *view in content) view.alpha = 0;
    [UIView animateWithDuration:0.23 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut animations:^{
        for (UIView *view in content) view.alpha = 1;
    } completion:nil];
}

- (void)scrollToTop {
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
}

- (BOOL)accessibleSearch:(UIAccessibilityCustomAction *)action {
    return [_bar.field becomeFirstResponder];
}

- (BOOL)textFieldShouldBeginEditing:(UITextField *)field {
    if (_filtering) return YES;
    // A focused, empty field is a real search state, not the normal settings page.
    _restOffset = self.tableView.contentOffset.y;
    _filtering = YES;
    _results = nil;
    _bar.active = YES;
    [self showSearchHistory];
    [self updateSettingsInsets];
    [self scrollToTop];
    [self fadeInRows];
    return YES;
}

- (void)closeSearch {
    if (!_filtering) return;
    _filtering = NO;
    _catalog = _results = _historyRows = nil;
    _bar.field.text = @"";
    [_bar.field resignFirstResponder];
    _bar.active = NO;
    [self replaceSettingsSections:_original];
    [self updateSettingsInsets];
    UITableView *table = self.tableView;
    [table layoutIfNeeded];
    CGFloat top = -table.adjustedContentInset.top;
    CGFloat most = table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.size.height;
    [table setContentOffset:CGPointMake(0, MAX(top, MIN(_restOffset, most))) animated:NO];
    [self fadeInRows];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // A child page may have changed a setting's visibility or the stored look. Rebuild only when searching.
    _catalog = nil;
    if (_filtering) [self showResults];
    [self showBar:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [_bar.field resignFirstResponder];
    [super viewWillDisappear:animated];
    [self showBar:NO];
}

- (void)keyboardChanged:(NSNotification *)note {
    if (!self.isViewLoaded || !self.view.window) return;
    BOOL hiding = [note.name isEqualToString:UIKeyboardWillHideNotification];
    if (!hiding && !_bar.field.isFirstResponder) return;
    UIWindow *window = self.view.window;
    CGRect screenFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect frame = [self.tableView convertRect:[window convertRect:screenFrame fromWindow:nil] fromView:window];
    CGRect visible = self.tableView.bounds;
    // Floating keyboards do not cover the bottom edge; do not throw away the rest of the table.
    CGFloat covered = !hiding && CGRectGetMaxY(frame) >= CGRectGetMaxY(visible) - 1 ? MAX(0, CGRectGetMaxY(visible) - CGRectGetMinY(frame)) : 0;
    if (covered == _keyboardTop) return;
    _keyboardTop = covered;
    UIViewAnimationOptions curve = [note.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16;
    [UIView animateWithDuration:[note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] delay:0
                        options:curve | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ [self placeSearch]; } completion:nil];
    [self updateSettingsInsets];
}

- (void)updateSettingsInsets {
    SGHideRestartBar(self, _filtering);   // the search field and the keyboard take its place
    UITableView *table = self.tableView;
    _barsRoom = SGBarBottomInsetForView(table, &_floatingRoom);
    SGPlaceRestartBar(table, _floatingRoom);
    UIEdgeInsets inset = table.contentInset;
    // Less what the system adds: the safe area, and the keyboard while it is up.
    CGFloat bottom = MAX(0, [self liftOver:_barsRoom] + kBarHeight + kBarGap - (table.adjustedContentInset.bottom - inset.bottom));
    if (inset.bottom == bottom) return;
    inset.bottom = bottom;
    table.contentInset = inset;
    table.verticalScrollIndicatorInsets = inset;
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [field resignFirstResponder];
    return YES;
}

- (void)queryChanged {
    if (!_filtering) return;
    [self showResults];
    [self scrollToTop];
}

- (void)showResults {
    NSString *query = [_bar.field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSArray<NSString *> *words = tokens(query);
    if (!words.count) {
        _results = nil;
        [self showSearchHistory];
        return;
    }
    _historyRows = nil;
    [self ensureSearchCatalog];
    NSString *phrase = normalized(query);
    NSMutableArray<SGModSearchEntry *> *matches = [NSMutableArray array];
    for (SGModSearchEntry *entry in _catalog) {
        entry.rank = score(entry, words, phrase);
        if (entry.rank >= 0) [matches addObject:entry];
    }
    [matches sortUsingComparator:^NSComparisonResult(SGModSearchEntry *a, SGModSearchEntry *b) {
        if (a.rank != b.rank) return a.rank < b.rank ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult titleOrder = [a.title localizedCaseInsensitiveCompare:b.title];
        return titleOrder == NSOrderedSame ? [a.breadcrumb localizedCaseInsensitiveCompare:b.breadcrumb] : titleOrder;
    }];
    _results = [matches copy];
    NSMutableArray *rows = [NSMutableArray array];
    for (SGModSearchEntry *entry in _results) {
        // Display-only result rows. No copies of switch/action/value blocks.
        SGModRow *row = SGWithStyle(SGActionRow(entry.title, entry.breadcrumb, ^{}), SGActionStylePlain);
        row.symbol = entry.symbol ?: @"gearshape";
        row.tint = entry.tint;
        [rows addObject:row];
    }
    if (!rows.count) {
        SGModRow *none = SGStatRow(@"No settings found", ^NSString *{ return @""; });
        none.subtitle = @"Check the spelling or try another word.";
        [rows addObject:none];
    }
    [self replaceSettingsSections:@[SGSection(nil, rows)]];
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [super tableView:table cellForRowAtIndexPath:path];
    if (_filtering && path.section == 0 && path.row < (NSInteger)(_historyRows ?: _results).count) cell.accessoryView = SGChevronView();
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    if (!_filtering) { [super tableView:table didSelectRowAtIndexPath:path]; return; }
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section != 0) return;
    if (_historyRows && path.row == (NSInteger)_historyRows.count) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:kSettingsSearchHistory];
        [self showSearchHistory];
        return;
    }
    NSArray<SGModSearchEntry *> *entries = _historyRows ?: _results;
    if (path.row >= (NSInteger)entries.count) return;
    SGModSearchEntry *entry = entries[(NSUInteger)path.row];
    SGModPage *owner = self;
    SGModRow *row = nil;
    BOOL waiting = NO;
    // The main-page row whose page the steps go through, so its "New" goes as a tap on it would take it.
    void (^entered)(void) = nil;
    for (NSUInteger i = 0; i < entry.steps.count; i++) {
        NSArray<SGModSection *> *sections = owner == self ? _original : owner.settingsSections;
        row = resolveStep(sections, entry.steps[i]);
        if (!row) break;
        waiting = SGModRowIsWaiting(row, sections);
        if (waiting || i + 1 == entry.steps.count) break;
        UIViewController *child = row.searchChildren && row.page ? row.page() : nil;
        if (![child isKindOfClass:SGModPage.class]) { row = nil; break; }
        if (owner == self) entered = row.opened;
        owner = (SGModPage *)child;
    }
    if (!row) { _catalog = nil; [self showResults]; return; }
    if (!waiting) [self rememberSetting:entry];
    [_bar.field resignFirstResponder];
    if (entered) entered();
    if (!waiting && entry.openPage && row.page) {
        if (row.opened) row.opened();
        UIViewController *destination = row.page();
        if (destination) SGShowPage(self, destination);
    } else if (owner == self) {
        [self closeSearch];
        [self revealSettingRow:row];
    } else {
        [owner revealSettingRow:row];
        SGShowPage(self, owner);
    }
}
@end
