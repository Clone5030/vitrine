#import "ModSearchPage.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Settings/SGRestartBar.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Redesigned/Kit/SGRSearchDock.h"
#import "Redesigned/Navbar/Navbar.h"

static const CGFloat kSearchHeight = 38, kSearchHeaderHeight = 48, kRevealPull = 36;
static char kSearchPane, kSearchDim, kCancelPane, kPullHintPane, kPullHintDim;
static NSString *const kSettingsSearchHistory = @"spotifyglass.settingsSearch.visited";
static const CGFloat kSettingsPullLead = 50, kSettingsPullDistance = 42;

// Compact field with Search's glass material. Like playlist Find, the inactive field
// belongs to the scrolling content; the dismiss button belongs only to active search.
@interface SGModSearchHeader : UIView
@property (nonatomic, strong, readonly) UITextField *field;
@property (nonatomic, strong, readonly) UIButton *cancel;
@property (nonatomic) BOOL active;
@property (nonatomic) UIEdgeInsets cardInsets;
@end

@implementation SGModSearchHeader {
    UIView *_capsule;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.backgroundColor = UIColor.clearColor;
    _cardInsets = UIEdgeInsetsMake(0, 20, 0, 20);
    _capsule = [UIView new];
    _capsule.backgroundColor = UIColor.clearColor;
    [self addSubview:_capsule];
    _field = [UITextField new];
    _field.backgroundColor = UIColor.clearColor;
    _field.borderStyle = UITextBorderStyleNone;
    _field.font = [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
    _field.textColor = UIColor.whiteColor;
    _field.tintColor = SGGreen();
    _field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:SGL(@"Search settings")
        attributes:@{NSForegroundColorAttributeName:[UIColor colorWithWhite:1 alpha:0.66]}];
    _field.autocorrectionType = UITextAutocorrectionTypeNo;
    _field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _field.clearButtonMode = UITextFieldViewModeWhileEditing;
    _field.returnKeyType = UIReturnKeySearch;
    _field.accessibilityLabel = SGL(@"Search mod settings");
    _field.accessibilityIdentifier = @"vitrine.settings.search.field";
    UIView *iconBox = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 27, kSearchHeight)];
    UIImageView *icon = SGSymbolView(@"magnifyingglass", 16, UIImageSymbolWeightMedium, 19);
    icon.tintColor = UIColor.whiteColor;
    icon.center = CGPointMake(13.5, kSearchHeight / 2);
    [iconBox addSubview:icon];
    _field.leftView = iconBox;
    _field.leftViewMode = UITextFieldViewModeAlways;
    [_capsule addSubview:_field];
    _cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    [_cancel setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    _cancel.tintColor = UIColor.whiteColor;
    _cancel.accessibilityLabel = SGL(@"Close settings search");
    _cancel.accessibilityIdentifier = @"vitrine.settings.search.close";
    [self addSubview:_cancel];
    _cancel.hidden = YES;
    return self;
}

- (void)setActive:(BOOL)active {
    if (_active == active) return;
    _active = active;
    _cancel.hidden = !active;
    [self setNeedsLayout];
}

- (void)setCardInsets:(UIEdgeInsets)insets {
    if (UIEdgeInsetsEqualToEdgeInsets(_cardInsets, insets)) return;
    _cardInsets = insets;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    if (width < 110) return;
    CGFloat left = _cardInsets.left, right = _cardInsets.right, gap = 8, side = 36;
    CGFloat available = MAX(1, width - left - right);
    _capsule.frame = CGRectMake(left, 5, MAX(1, available - (_active ? gap + side : 0)), kSearchHeight);
    _field.frame = CGRectInset(_capsule.bounds, 6, 0);
    _cancel.frame = CGRectMake(width - right - side, 6, side, side);
    UIView *glass = SGGlassFor(_capsule, &kSearchPane);
    glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    glass.accessibilityIdentifier = @"vitrine.settings.search.glass";
    glass.frame = _capsule.bounds;
    SGShapeGlass(glass, kSearchHeight / 2, YES);
    // Search's pre-26 material, not the thin playlist Find pill. Respect the legacy-glass switch;
    // SGGlassFor uses UIGlassEffect itself on 26+, and its usual blur fallback if glass is unavailable.
    if (SGBelowiOS26()) {
        SGRDarkenGlass(glass, &kSearchDim, kSearchHeight / 2, SGRBarDim);
        SGRGlassSetFilm(glass, YES, kSearchHeight / 2);
    }
    if (!_active) return;
    UIView *cancelGlass = SGGlassFor(_cancel, &kCancelPane);
    cancelGlass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    cancelGlass.frame = _cancel.bounds;
    SGShapeGlass(cancelGlass, side / 2, YES);
    if (SGBelowiOS26()) SGRGlassSetFilm(cancelGlass, YES, side / 2);
}
@end

// An index entry contains only descriptors, not live controllers or actions. Re-resolve the path
// against newly built pages at selection time so a stale result never invokes the wrong setting.
@interface SGModSearchStep : NSObject
@property (nonatomic) NSUInteger section, row;
@property (nonatomic, copy) NSString *title, *key, *sectionTitle;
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

static NSString *joined(NSArray<NSString *> *parts) {
    NSMutableArray *shown = [NSMutableArray array];
    for (NSString *part in parts) [shown addObject:SGL(part)];
    return [shown componentsJoinedByString:@" › "];
}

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
            step.sectionTitle = section.title;
            NSArray *path = [prefix arrayByAddingObject:step];
            NSArray *crumbs = parents;
            // The root's headings only group its rows: a result there reads "Vitrine", as its pages' settings read.
            if (prefix.count && section.title.length && ![section.title isEqualToString:parents.lastObject]) crumbs = [parents arrayByAddingObject:section.title];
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
        if (sameText(section.title, step.sectionTitle) && step.row < section.rows.count) {
            SGModRow *row = section.rows[step.row];
            if (matchesStep(row, step) && rowVisible(row)) return row;
        }
    }
    // Sections can move when a feature becomes available. Recover only an unambiguous exact match.
    SGModRow *found = nil;
    for (SGModSection *section in sections) {
        if (!sameText(section.title, step.sectionTitle)) continue;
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
    SGModSearchHeader *_searchHeader;
    SGRSearchDock *_searchDock;
    NSArray<SGModSection *> *_original;
    NSArray<SGModSearchEntry *> *_catalog, *_results;
    BOOL _searchOpen, _pullArmed, _revealOnRelease, _filtering, _changingHeader, _hideScheduled;
    CGFloat _keyboardBottom, _baseSearchTop, _baseIndicatorTop;
    UIEdgeInsets _searchCardInsets;
    UIView *_pullHint;
    UIImageView *_pullGlyph;
    UILabel *_pullLabel;
    UIVisualEffectView *_pullBlur;
    UIViewPropertyAnimator *_pullBlurAnimator;
    BOOL _pullExpanded;
    CGFloat _pullOrigin;
    NSArray<SGModSearchEntry *> *_historyRows;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _original = self.settingsSections;
    self.tableView.accessibilityIdentifier = @"vitrine.settings.root";
    self.tableView.alwaysBounceVertical = YES;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    __weak typeof(self) weakSelf = self;
    self.tableView.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc] initWithName:SGL(@"Search settings") actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
        return [weakSelf accessibleSearch:action];
    }]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillHideNotification object:nil];
}

- (void)dealloc {
    if (_pullBlurAnimator.state == UIViewAnimatingStateActive) [_pullBlurAnimator stopAnimation:YES];
    [_pullHint removeFromSuperview];
    [_pullBlur removeFromSuperview];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)discardPullAnimated:(BOOL)animated {
    UIView *hint = _pullHint; UIVisualEffectView *blur = _pullBlur;
    UIViewPropertyAnimator *animator = _pullBlurAnimator;
    _pullHint = nil; _pullBlur = nil; _pullBlurAnimator = nil;
    _pullGlyph = nil; _pullLabel = nil; _pullExpanded = NO;
    if (!hint && !blur) return;
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        if (animator.state == UIViewAnimatingStateActive) [animator stopAnimation:YES];
        [hint removeFromSuperview]; [blur removeFromSuperview]; return;
    }
    if (animator.state == UIViewAnimatingStateActive && !animator.isRunning) {
        animator.reversed = YES;
        [animator continueAnimationWithTimingParameters:nil durationFactor:0.18];
    }
    [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        hint.alpha = 0;
    } completion:^(__unused BOOL finished) {
        if (animator.state == UIViewAnimatingStateActive) [animator stopAnimation:YES];
        [hint removeFromSuperview]; [blur removeFromSuperview];
    }];
}

- (CGFloat)pullProgress:(UIScrollView *)scroll {
    CGFloat travel = [scroll.panGestureRecognizer translationInView:scroll.window ?: scroll].y - _pullOrigin;
    return MIN(1, MAX(0, (travel-kSettingsPullLead)/kSettingsPullDistance));
}

- (void)updatePullHint:(CGFloat)progress {
    UIWindow *window = self.view.window;
    if (!window || (progress <= 0 && !_pullHint)) return;
    CGRect safe = UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets);
    CGFloat height = 48, small = MIN(82, CGRectGetWidth(safe)-16), wide = CGRectGetWidth(safe)-16;
    CGFloat center = CGRectGetMidX(safe), y = CGRectGetMaxY(safe)-8-height;
    BOOL created = !_pullHint;
    if (created) {
        _pullBlur = [[UIVisualEffectView alloc] initWithEffect:nil];
        _pullBlur.frame = window.bounds;
        _pullBlur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _pullBlur.userInteractionEnabled = NO; _pullBlur.accessibilityElementsHidden = YES;
        [window addSubview:_pullBlur];
        UIVisualEffectView *blur = _pullBlur;
        _pullBlurAnimator = [[UIViewPropertyAnimator alloc] initWithDuration:1 curve:UIViewAnimationCurveLinear animations:^{
            blur.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark];
        }];
        _pullBlurAnimator.pausesOnCompletion = YES;
        [_pullBlurAnimator startAnimation]; [_pullBlurAnimator pauseAnimation];
        _pullBlurAnimator.fractionComplete = 0;
        _pullHint = [[UIView alloc] initWithFrame:CGRectMake(center-small/2,y,small,height)];
        _pullHint.alpha = 0; _pullHint.userInteractionEnabled = NO; _pullHint.accessibilityElementsHidden = YES;
        _pullHint.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        _pullGlyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium]]];
        _pullGlyph.contentMode = UIViewContentModeCenter; _pullGlyph.tintColor = UIColor.whiteColor;
        _pullGlyph.frame = CGRectMake((small-48)/2,0,48,height);
        [_pullHint addSubview:_pullGlyph];
        _pullLabel = [UILabel new]; _pullLabel.font = [UIFont systemFontOfSize:16];
        _pullLabel.textColor = [UIColor colorWithWhite:1 alpha:0.72]; _pullLabel.text = SGL(@"Search settings");
        _pullLabel.alpha = 0; [_pullHint addSubview:_pullLabel];
        [window addSubview:_pullHint];
    }
    BOOL full = progress >= 1;
    _pullHint.alpha = SGRSearchPullHintAlpha(progress);
    _pullBlurAnimator.fractionComplete = full ? 1 : MIN(0.85,progress);
    if (!created && full == _pullExpanded) return;
    _pullExpanded = full;
    CGFloat width = full ? wide : small;
    UIView *hint = _pullHint; UIImageView *glyph = _pullGlyph; UILabel *label = _pullLabel;
    void (^layout)(void) = ^{
        CGRect frame = CGRectMake(center - width / 2, y, width, height);
        SGRLayoutSearchPullHint(hint, glyph, label, frame, full, &kPullHintPane, &kPullHintDim);
    };
    if ((created && !full) || UIAccessibilityIsReduceMotionEnabled()) layout();
    else [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:layout completion:nil];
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
        for (SGModSearchEntry *entry in _catalog) {
            if (![historyIdentity(entry) isEqual:identity]) continue;
            [entries addObject:entry];
            SGModRow *row = SGActionRow(entry.title, entry.breadcrumb, ^{});
            row.symbol = entry.sectionSymbol ?: @"gearshape";
            row.tint = entry.sectionTint;
            [rows addObject:row];
            break;
        }
    }
    _historyRows = [entries copy];
    if (rows.count) [rows addObject:SGActionRow(@"Clear recently visited settings", nil, ^{})];
    [self replaceSettingsSections:rows.count ? @[SGSection(@"Recently visited settings", rows)] : @[]];
}

// Use the card's real outer edges when available, not the text-field's own fixed margins.
// The cached geometry is also used for the empty black search page (which has no rows).
- (void)updateSearchMargins {
    // Runs on every layout of the table, which is every step of a scroll: nothing until the field has been pulled out.
    if (!_searchHeader) return;
    UITableView *table = self.tableView;
    CGFloat width = CGRectGetWidth(table.bounds);
    if (width <= 0) return;
    CGFloat left = MAX(16, table.layoutMargins.left), right = MAX(16, table.layoutMargins.right);
    if (_filtering && _searchCardInsets.left > 0) {
        left = _searchCardInsets.left;
        right = _searchCardInsets.right;
    }
    for (UITableViewCell *cell in table.visibleCells) {
        CGRect frame = [cell convertRect:cell.bounds toView:table];
        CGFloat l = CGRectGetMinX(frame) - CGRectGetMinX(table.bounds);
        CGFloat r = CGRectGetMaxX(table.bounds) - CGRectGetMaxX(frame);
        if (l > 0 && r > 0 && l + r < width / 2) { left = l; right = r; break; }
    }
    _searchCardInsets = UIEdgeInsetsMake(0, left, 0, right);
    _searchHeader.cardInsets = _searchCardInsets;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateSearchMargins];
    [self placeActiveSearch];
}

- (void)ensureSearchHeader {
    if (_searchHeader) {
        if (!_searchOpen && !_searchHeader.superview) [self.tableView addSubview:_searchHeader];
        return;
    }
    _searchHeader = [[SGModSearchHeader alloc] initWithFrame:CGRectMake(0, -kSearchHeaderHeight, self.tableView.bounds.size.width, kSearchHeaderHeight)];
    _searchHeader.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _searchHeader.field.delegate = self;
    [_searchHeader.field addTarget:self action:@selector(queryChanged) forControlEvents:UIControlEventEditingChanged];
    [_searchHeader.cancel addTarget:self action:@selector(closeSearch) forControlEvents:UIControlEventTouchUpInside];
    _searchHeader.hidden = YES;
    [self.tableView addSubview:_searchHeader];
    [self updateSearchMargins];
    [self placeActiveSearch];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [self discardPullAnimated:NO];
    _pullOrigin = 0;
    _revealOnRelease = NO;
    _pullArmed = !_searchOpen && scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top + 2;
}

- (void)hideScrolledSearch {
    if (!_searchOpen || _filtering || _changingHeader || self.tableView.dragging || self.tableView.decelerating) return;
    UITableView *table = self.tableView;
    CGFloat offset = table.contentOffset.y + table.adjustedContentInset.top;
    if (offset < kSearchHeaderHeight - 0.5) return;
    // The header has already left the screen. Remove its height from the content offset as
    // well, so the same settings row stays under the finger when scrolling finishes.
    CGPoint position = table.contentOffset;
    position.y -= kSearchHeaderHeight;
    _changingHeader = YES;
    _searchOpen = _pullArmed = _revealOnRelease = NO;
    [UIView performWithoutAnimation:^{
        table.tableHeaderView = nil;
        self->_searchHeader.hidden = YES;
        self->_searchHeader.alpha = 1;
        self->_searchHeader.frame = CGRectMake(0, -kSearchHeaderHeight, table.bounds.size.width, kSearchHeaderHeight);
        [table addSubview:self->_searchHeader];
        [table setContentOffset:position animated:NO];
    }];
    _changingHeader = NO;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    [super scrollViewDidScroll:scrollView];
    if (_filtering) { [self placeActiveSearch]; return; }
    if (_changingHeader) return;
    CGFloat offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top;
    if (_searchOpen) {
        // Unlike active search, the revealed field is just another piece of scroll content.
        // Fade as it leaves the top so it cannot remain visible through the floating page bar.
        _searchHeader.alpha = MAX(0, MIN(1, 1 - offset / kSearchHeaderHeight));
        _searchHeader.userInteractionEnabled = _searchHeader.alpha > 0.5;
        _searchHeader.accessibilityElementsHidden = !_searchHeader.userInteractionEnabled;
        if (offset >= kSearchHeaderHeight - 0.5 && !_hideScheduled && !scrollView.dragging && !scrollView.decelerating) {
            _hideScheduled = YES;
            __weak typeof(self) weak = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                SGModSearchPage *page = weak;
                if (!page) return;
                page->_hideScheduled = NO;
                [page hideScrolledSearch];
            });
        }
        return;
    }
    CGFloat pull = -offset;
    if ([self usesBottomSearch] && scrollView.dragging) {
        if (!_pullArmed && offset <= 2 && [scrollView.panGestureRecognizer velocityInView:scrollView].y > 0) {
            _pullArmed = YES;
            _pullOrigin = [scrollView.panGestureRecognizer translationInView:scrollView.window ?: scrollView].y;
        }
        if (_pullArmed) [self updatePullHint:[self pullProgress:scrollView]];
        return;
    }
    if (![self usesBottomSearch] && _pullArmed && pull > 0) {
        [self ensureSearchHeader];
        _searchHeader.hidden = NO;
        _searchHeader.alpha = MIN(1, pull / kRevealPull);
        _searchHeader.userInteractionEnabled = NO;
        _searchHeader.accessibilityElementsHidden = YES;
    } else if (pull <= 0) {
        _searchHeader.hidden = YES;
    }
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView withVelocity:(CGPoint)velocity targetContentOffset:(inout CGPoint *)target {
    CGFloat pull = -(scrollView.contentOffset.y + scrollView.adjustedContentInset.top);
    _revealOnRelease = _pullArmed && !_searchOpen && ([self usesBottomSearch] ? [self pullProgress:scrollView] >= 1 : pull >= kRevealPull);
    if (_revealOnRelease) target->y = -scrollView.adjustedContentInset.top;
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    BOOL reveal = _revealOnRelease;
    _pullArmed = _revealOnRelease = NO;
    if (reveal) {
        if ([self usesBottomSearch]) [self accessibleSearch:nil];
        else [self openSearch];
    }
    else if (!_searchOpen) { _searchHeader.hidden = YES; [self discardPullAnimated:YES]; }
    else if (!decelerate) [self hideScrolledSearch];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView { [self hideScrolledSearch]; }
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView { [self hideScrolledSearch]; }

- (void)openSearch {
    if (_searchOpen) return;
    [self ensureSearchHeader];
    UITableView *table = self.tableView;
    CGPoint previous = table.contentOffset;
    CGFloat pull = MAX(0, -(previous.y + table.adjustedContentInset.top));
    _searchOpen = _changingHeader = YES;
    [UIView performWithoutAnimation:^{
        [self->_searchHeader removeFromSuperview];
        self->_searchHeader.frame = CGRectMake(0, 0, table.bounds.size.width, kSearchHeaderHeight);
        self->_searchHeader.hidden = NO;
        self->_searchHeader.alpha = 1;
        self->_searchHeader.userInteractionEnabled = YES;
        self->_searchHeader.accessibilityElementsHidden = NO;
        table.tableHeaderView = self->_searchHeader;
        // Transfer the overscroll into an actual header without adding its height twice.
        [table setContentOffset:CGPointMake(previous.x, -table.adjustedContentInset.top + kSearchHeaderHeight - pull) animated:NO];
    }];
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.22 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        [table setContentOffset:CGPointMake(previous.x, -table.adjustedContentInset.top) animated:NO];
    } completion:^(BOOL finished) { self->_changingHeader = NO; [self hideScrolledSearch]; }];
}

- (BOOL)accessibleSearch:(UIAccessibilityCustomAction *)action {
    [self openSearch];
    [_searchHeader.field becomeFirstResponder];
    return YES;
}

- (BOOL)usesBottomSearch {
    return SGRedesignedUI() && SGHidden(SGRKeyBottomSearch) &&
        self.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassCompact;
}

- (void)showBottomSearchRestoring:(BOOL)restoring {
    if (_searchDock || ![self usesBottomSearch]) return;
    __weak typeof(self) weakSelf = self;
    UIView *hint = _pullHint;
    _searchDock = [SGRSearchDock showField:_searchHeader.field close:^{ [weakSelf closeSearch]; } fromPreview:hint handoff:^{
        SGModSearchPage *page = weakSelf;
        if (page && page->_pullHint == hint) [page discardPullAnimated:YES];
    }];
    if (_searchDock) [_searchDock enableSettingsKeyboardParkingForPage:self.view restoring:restoring];
    else [self discardPullAnimated:YES];
}

- (void)placeActiveSearch {
    if (!_filtering || _searchDock) return;
    UITableView *table = self.tableView;
    CGFloat y = CGRectGetMinY(table.bounds) + table.adjustedContentInset.top - kSearchHeaderHeight;
    _searchHeader.frame = CGRectMake(0, y, table.bounds.size.width, kSearchHeaderHeight);
    if (table.subviews.lastObject != _searchHeader) [table bringSubviewToFront:_searchHeader];
}

- (BOOL)textFieldShouldBeginEditing:(UITextField *)field {
    if (!_searchOpen) return NO;
    if (_filtering) return YES;
    // A focused, empty field is a real search state, not the normal settings page.
    _filtering = YES;
    _results = nil;
    _searchHeader.active = YES;
    UITableView *table = self.tableView;
    _baseSearchTop = table.contentInset.top;
    _baseIndicatorTop = table.verticalScrollIndicatorInsets.top;
    // A pull has a live window preview. Let UIKit finish its current
    // shouldBeginEditing call before the dock reparents/activates the field.
    BOOL deferredPull = _pullHint != nil && [self usesBottomSearch];
    if (!deferredPull) [self showBottomSearchRestoring:NO];
    table.tableHeaderView = nil;
    _searchHeader.backgroundColor = _searchDock ? UIColor.clearColor : UIColor.blackColor;
    if (!_searchDock) [table addSubview:_searchHeader];
    [self updateSettingsInsets];
    [self placeActiveSearch];
    [self showSearchHistory];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
    [self.tableView layoutIfNeeded];
    if (deferredPull) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            SGModSearchPage *page = weakSelf;
            if (!page || !page->_filtering || !page->_searchHeader.field.isFirstResponder) {
                [page discardPullAnimated:YES]; return;
            }
            [page showBottomSearchRestoring:NO];
            if (page->_searchDock) [page->_searchHeader removeFromSuperview];
            [page updateSettingsInsets];
        });
    }
    return YES;
}

- (void)closeSearch {
    if (!_searchOpen) return;
    [self discardPullAnimated:NO];
    [_searchDock restoreFieldVertically];
    [_searchHeader.field resignFirstResponder];
    _searchDock = nil;
    _searchHeader.field.text = @"";
    BOOL wasActive = _filtering;
    _catalog = _results = nil;
    _historyRows = nil;
    _filtering = _searchOpen = _pullArmed = _revealOnRelease = NO;
    _changingHeader = YES;
    _keyboardBottom = 0;
    [self updateSettingsInsets];
    UITableView *table = self.tableView;
    if (wasActive) {
        UIEdgeInsets inset = table.contentInset;
        UIEdgeInsets indicator = table.verticalScrollIndicatorInsets;
        inset.top = _baseSearchTop;
        indicator.top = _baseIndicatorTop;
        table.contentInset = inset;
        table.verticalScrollIndicatorInsets = indicator;
    }
    table.tableHeaderView = nil;
    _searchHeader.hidden = YES;
    _searchHeader.alpha = 1;
    _searchHeader.active = NO;
    _searchHeader.backgroundColor = UIColor.clearColor;
    _searchHeader.frame = CGRectMake(0, -kSearchHeaderHeight, table.bounds.size.width, kSearchHeaderHeight);
    if (_searchHeader.superview != table) [table addSubview:_searchHeader];
    if (wasActive) [self replaceSettingsSections:_original];
    [table setContentOffset:CGPointMake(0, -table.adjustedContentInset.top) animated:NO];
    [table layoutIfNeeded];
    _changingHeader = NO;
    // Only the restored settings rows fade in; the real glass/navigation stays live.
    if (wasActive && !UIAccessibilityIsReduceMotionEnabled()) {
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
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // A child page may have changed a setting's visibility or the stored look. Rebuild only when searching.
    _catalog = nil;
    if (_filtering) [self queryChanged];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_filtering && [self usesBottomSearch] && !_searchDock) {
        [self.tableView addSubview:_searchHeader];
        [self showBottomSearchRestoring:YES];
        if (_searchDock) [_searchHeader removeFromSuperview];
        [self updateSettingsInsets];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [self discardPullAnimated:NO];
    [_searchHeader.field resignFirstResponder];
    [_searchDock restoreField];
    _searchDock = nil;
    _keyboardBottom = 0;
    [super viewWillDisappear:animated];
}

- (void)keyboardChanged:(NSNotification *)note {
    if (!_searchOpen || !self.isViewLoaded || !self.view.window || self.navigationController.topViewController != self) return;
    BOOL hiding = [note.name isEqualToString:UIKeyboardWillHideNotification];
    if (!hiding && !_searchHeader.field.isFirstResponder) return;
    CGRect screenFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    UIWindow *window = self.view.window;
    CGRect frame = [self.tableView convertRect:[window convertRect:screenFrame fromWindow:nil] fromView:window];
    CGRect visible = self.tableView.bounds;
    // Floating keyboards do not cover the bottom edge; do not throw away the rest of the table.
    _keyboardBottom = !hiding && CGRectGetMaxY(frame) >= CGRectGetMaxY(visible) - 1
        ? MAX(0, CGRectGetMaxY(visible) - CGRectGetMinY(frame) - self.tableView.safeAreaInsets.bottom) : 0;
    [self updateSettingsInsets];
}

- (void)updateSettingsInsets {
    SGHideRestartBar(self, _filtering);   // the search field and the keyboard take its place
    if (!_filtering) { [super updateSettingsInsets]; return; }
    UITableView *table = self.tableView;
    UIEdgeInsets inset = table.contentInset;
    inset.bottom = SGBarBottomInsetForView(table);
    CGFloat headerRoom = _searchDock ? 0 : kSearchHeaderHeight;
    inset.top = _baseSearchTop + headerRoom;
    if (_searchDock) {
        CGFloat clearance = MAX(0, [_searchDock bottomClearanceForView:table] - table.safeAreaInsets.bottom);
        inset.bottom = MAX(inset.bottom, MAX(clearance, _keyboardBottom > 0 ? _keyboardBottom + 56 : 0));
    }
    else if (_keyboardBottom > 0) inset.bottom = _keyboardBottom;
    if (!UIEdgeInsetsEqualToEdgeInsets(table.contentInset, inset)) table.contentInset = inset;
    UIEdgeInsets indicator = table.verticalScrollIndicatorInsets;
    indicator.top = _baseIndicatorTop + headerRoom;
    indicator.bottom = inset.bottom;
    if (!UIEdgeInsetsEqualToEdgeInsets(table.verticalScrollIndicatorInsets, indicator))
        table.verticalScrollIndicatorInsets = indicator;
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [field resignFirstResponder];
    return YES;
}

- (void)queryChanged {
    NSString *query = [_searchHeader.field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSArray<NSString *> *words = tokens(query);
    if (!_filtering) return;
    if (!words.count) {
        _results = nil;
        [self showSearchHistory];
        [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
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
        SGModRow *row = SGActionRow(entry.title, entry.breadcrumb, ^{});
        row.symbol = entry.symbol ?: @"gearshape";
        row.tint = entry.tint;
        [rows addObject:row];
    }
    if (!rows.count) [rows addObject:SGStatRow(@"No settings found", ^NSString *{ return @""; })];
    _filtering = YES;
    [self replaceSettingsSections:@[SGSection(nil, rows)]];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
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
    if (!row) { _catalog = nil; [self queryChanged]; return; }
    if (!waiting) [self rememberSetting:entry];
    [_searchHeader.field resignFirstResponder];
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
