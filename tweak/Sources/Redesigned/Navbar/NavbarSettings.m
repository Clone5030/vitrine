#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Navbar.h"
#import "TabBarColor.h"
#import "TabBarGeometry.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Kit/SGRAccentSwatches.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Navigation/AddTabSheet.h"
#import "Shared/Navigation/BarTabs.h"
#import "Shared/Navigation/StartPage.h"
#import "Shared/Navigation/StockTabs.h"
#import "Redesigned/Kit/SGRTokens.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Pages/Pages.h"
#import "Redesigned/Theme/AppLook.h"

// What "Add a tab" offers: URIs Spotify's own router resolves to a page of its own, each with the
// name of the SPTEncoreIcon class method that draws its glyph. Playlists was spotify:collection:playlists
// until 0.20, which 9.1.78 knows only from its old iPad sidebar table and has no handler for (#66);
// spotify:playlists is the form its collection URI parser lists, next to spotify:playlists:by-you.
// The picker still asks the dispatcher about each one and leaves out what it has nowhere to send.
static NSArray<NSDictionary *> *tabPresets(void) {
    return @[
        @{SGTabTitle: @"Home", SGTabURI: @"spotify:home", SGTabIcon: @"home"},
        @{SGTabTitle: @"Search", SGTabURI: @"spotify:search", SGTabIcon: @"search"},
        @{SGTabTitle: @"Your Library", SGTabURI: @"spotify:collection", SGTabIcon: @"collection"},
        @{SGTabTitle: @"Liked Songs", SGTabURI: @"spotify:collection:tracks", SGTabIcon: @"heart"},
        @{SGTabTitle: @"Playlists", SGTabURI: @"spotify:playlists", SGTabIcon: @"playlist"},
        @{SGTabTitle: @"Albums", SGTabURI: @"spotify:collection:albums", SGTabIcon: @"album"},
        @{SGTabTitle: @"Artists", SGTabURI: @"spotify:collection:artists", SGTabIcon: @"artist"},
        @{SGTabTitle: @"Podcasts", SGTabURI: @"spotify:collection:podcasts", SGTabIcon: @"podcasts"},
        @{SGTabTitle: @"Audiobooks", SGTabURI: @"spotify:collection:audiobooks", SGTabIcon: @"audiobook"},
        @{SGTabTitle: @"Downloads", SGTabURI: @"spotify:collection:downloads", SGTabIcon: @"downloaded"},
        @{SGTabTitle: @"Your Episodes", SGTabURI: @"spotify:collection:your-episodes", SGTabIcon: @"bookmark"},
        @{SGTabTitle: @"Browse", SGTabURI: @"spotify:browse", SGTabIcon: @"browse"},
        @{SGTabTitle: @"New Releases", SGTabURI: @"spotify:new-releases", SGTabIcon: @"star"},
        @{SGTabTitle: @"Made For You", SGTabURI: @"spotify:made-for-you", SGTabIcon: @"user"},
        @{SGTabTitle: @"Concerts", SGTabURI: @"spotify:concerts", SGTabIcon: @"events"},
        @{SGTabTitle: @"Queue", SGTabURI: @"spotify:now-playing:queue", SGTabIcon: @"queue"},
        @{SGTabTitle: @"Create", SGTabURI: @"spotify:create-menu", SGTabIcon: @"plus"},
    ];
}

// The list the Navbar page edits: the saved order first, then every tab of Spotify's it does not
// name, in Spotify's order. Entries for tabs Spotify no longer has drop out.
static NSMutableArray<NSMutableDictionary *> *navbarEntries(void) {
    NSArray<NSString *> *stock = SGRNavbarStock();
    NSMutableArray<NSMutableDictionary *> *entries = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSDictionary *entry in SGRNavbarLayout()) {
        NSString *ident = entry[SGRNavbarID];
        if (![ident isKindOfClass:NSString.class] || [seen containsObject:ident]) continue;
        if (!entry[SGRNavbarURI] && ![stock containsObject:ident]) continue;
        [seen addObject:ident];
        [entries addObject:[entry mutableCopy]];
    }
    for (NSString *ident in stock) {
        if ([seen containsObject:ident]) continue;
        [entries addObject:[@{SGRNavbarID: ident, SGRNavbarTitle: SGStockTabTitle(ident)} mutableCopy]];
    }
    return entries;
}

// A tab of the mod's own carries an identity of its own, so the same page can sit on the bar twice
// and renaming one does not shuffle the order.
static NSMutableDictionary *tabEntry(NSDictionary *tab) {
    NSMutableDictionary *entry = [@{SGRNavbarID: NSUUID.UUID.UUIDString, SGRNavbarTitle: tab[SGTabTitle],
                                    SGRNavbarURI: tab[SGTabURI], SGRNavbarIcon: tab[SGTabIcon]} mutableCopy];
    entry[SGRNavbarIconSet] = tab[SGTabIconSet];
    return entry;
}

static void appendTab(NSDictionary *tab) {
    SGRSetNavbarLayout([navbarEntries() arrayByAddingObject:tabEntry(tab)]);
    SGRRefreshTabBar();
}

static NSSet<NSString *> *stockIDsIn(NSArray<NSDictionary *> *split) {
    NSMutableSet<NSString *> *idents = [NSMutableSet set];
    for (NSDictionary *entry in split) if (!entry[SGRNavbarURI] && entry[SGRNavbarID]) [idents addObject:entry[SGRNavbarID]];
    return idents;
}

// The identities of Spotify's own tabs that stand in the split list.
static NSSet<NSString *> *splitStockIDs(void) {
    return stockIDsIn(SGRNavbarSplit());
}

// Those the bar sets apart, which leave its list: a bar with room for one leaves the others in the row.
static NSSet<NSString *> *apartStockIDs(void) {
    return stockIDsIn(SGRNavbarSplitShown());
}

// The tabs the bar shows, as the shared pages list them (BarTabs.h), with those only the split list has. With Custom tab
// bar off those are Spotify's.
NSArray<NSDictionary *> *SGRNavbarShownTabs(void) {
    BOOL custom = SGEnabled(SGRKeyNavbar);
    NSMutableArray<NSDictionary *> *shown = [NSMutableArray array];
    for (NSDictionary *entry in navbarEntries()) {
        if (custom ? ![entry[SGRNavbarHidden] boolValue] : !entry[SGRNavbarURI]) [shown addObject:entry];
    }
    if (custom) for (NSDictionary *entry in SGRNavbarSplitShown()) if (entry[SGRNavbarURI]) [shown addObject:entry];
    NSMutableArray<NSDictionary *> *tabs = [NSMutableArray array];
    for (NSDictionary *entry in shown) {
        NSMutableDictionary *tab = [entry mutableCopy];
        tab[SGBarTabKeyTitle] = SGRNavbarShownTitle(entry);
        [tabs addObject:tab];
    }
    return tabs;
}

// The Add a Tab sheet's tab for an entry of the mod's own, and the entry it gives back, keeping its identity and place.
static NSDictionary *sheetTab(NSDictionary *entry) {
    if (!entry[SGRNavbarURI]) {
        NSMutableDictionary *own = [@{SGTabTitle: SGRNavbarShownTitle(entry)} mutableCopy];
        own[SGTabIcon] = entry[SGRNavbarIcon];
        own[SGTabIconSet] = entry[SGRNavbarIconSet];
        return own;
    }
    NSMutableDictionary *tab = [@{SGTabTitle: entry[SGRNavbarTitle] ?: @"", SGTabURI: entry[SGRNavbarURI], SGTabIcon: entry[SGRNavbarIcon] ?: @"star"} mutableCopy];
    tab[SGTabIconSet] = entry[SGRNavbarIconSet];
    return tab;
}

static NSMutableDictionary *editedEntry(NSDictionary *entry, NSDictionary *edited) {
    NSMutableDictionary *now = [entry mutableCopy];
    if (!entry[SGRNavbarURI]) {
        BOOL renamed = [edited[SGTabTitle] length] && ![edited[SGTabTitle] isEqualToString:SGStockTabTitle(entry[SGRNavbarID])];
        now[SGRNavbarCustomTitle] = renamed ? edited[SGTabTitle] : nil;
        now[SGRNavbarIcon] = edited[SGTabIcon];
        now[SGRNavbarIconSet] = edited[SGTabIconSet];
        return now;
    }
    now[SGRNavbarTitle] = edited[SGTabTitle];
    now[SGRNavbarURI] = edited[SGTabURI];
    now[SGRNavbarIcon] = edited[SGTabIcon];
    now[SGRNavbarIconSet] = edited[SGTabIconSet];
    return now;
}

// A tap on a tab of the mod's own opens its editor; on one of Spotify's it does on the glass bar only, where the
// capsule bar keeps Spotify's names and glyphs, and a tap there shows or hides the tab.
static BOOL editable(NSDictionary *entry) {
    return entry[SGRNavbarURI] || !SGRLegacyTabBarOn();
}

static void hideFromSplit(NSString *ident) {
    if (![splitStockIDs() containsObject:ident]) return;
    NSMutableArray<NSDictionary *> *split = [NSMutableArray array];
    for (NSDictionary *entry in SGRNavbarSplit()) if (entry[SGRNavbarURI] || ![entry[SGRNavbarID] isEqual:ident]) [split addObject:entry];
    SGRSetNavbarSplit(split);
}

// A tab of Spotify's moved over to the split list is shown there, so it is not left hidden on the bar's list: the
// editor would have it both hidden and apart.
static void showStockTab(NSString *ident) {
    NSMutableArray<NSDictionary *> *layout = [SGRNavbarLayout() mutableCopy];
    for (NSUInteger i = 0; i < layout.count; i++) {
        if (![layout[i][SGRNavbarID] isEqual:ident] || ![layout[i][SGRNavbarHidden] boolValue]) continue;
        NSMutableDictionary *shown = [layout[i] mutableCopy];
        [shown removeObjectForKey:SGRNavbarHidden];
        layout[i] = shown;
        SGRSetNavbarLayout(layout);
        return;
    }
}

static UIImage *glyphFor(NSDictionary *entry, BOOL active);

// Split tabs: the tabs set apart at the trailing end of the bar, a list of their own, in the order they stand on the
// right, which the handles change. A tab is added the way one is added to the bar (the same Add a Tab sheet) and is
// not on the bar's list, so removing it from either leaves the other alone; a tap on one opens it in that sheet to
// rename it, change its icon or remove it, as on the bar's page. Spotify's own tabs can be moved over from the third
// section; a tab of Spotify's stands in one place only, so it leaves the bar while it is here and comes back when it
// is removed. It comes over shown: the split list shows whatever is on it.
typedef NS_ENUM(NSInteger, SGRSplitSection) {
    SGRSplitSectionApart,
    SGRSplitSectionAdd,
    SGRSplitSectionStock,
    SGRSplitSectionCount,
};

@interface SGRSplitTabsPage : SGPage
@end

@implementation SGRSplitTabsPage {
    NSMutableArray<NSDictionary *> *_split;
    NSArray<NSString *> *_stock;   // Spotify's tabs that are not in the split list
    UIView *_intro;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Split tabs");
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.editing = YES;
    self.tableView.allowsSelectionDuringEditing = YES;
    _intro = SGNote(SGRNavbarSplitsOne()
                    ? @"The tab here sits apart from the others at the right end of the bar, the way the Music "
                       "app sets Search apart. Only one can: adding another replaces it. It is not on the bar's own list."
                    : @"Tabs here sit apart from the others at the right end of the bar, the way the Music "
                       "app sets Search apart. They are not on the bar's own list.");
    self.tableView.tableHeaderView = _intro;
    [self load];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    SGFitNote(self.tableView, _intro, 24, 0);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (void)load {
    _split = [SGRNavbarSplit() mutableCopy];
    NSSet<NSString *> *taken = splitStockIDs();
    NSMutableArray<NSString *> *stock = [NSMutableArray array];
    for (NSString *ident in SGRNavbarStock()) if (![taken containsObject:ident]) [stock addObject:ident];
    _stock = stock;
}

- (void)save {
    SGRSetNavbarSplit(_split);
    SGRRefreshTabBar();
    [self load];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return SGRSplitSectionCount;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (section == SGRSplitSectionAdd) return 1;
    return (NSInteger)(section == SGRSplitSectionApart ? _split.count : _stock.count);
}

- (NSString *)headerFor:(NSInteger)section {
    if (section == SGRSplitSectionApart) return _split.count ? @"Apart, on the right" : nil;
    if (section == SGRSplitSectionStock) return _stock.count ? @"Spotify's tabs" : nil;
    return nil;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    NSString *title = [self headerFor:section];
    return title ? SGSectionHeader(table, title) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return [self headerFor:section] ? SGSectionHeaderHeight() : SGSectionGap;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    return CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = SGDequeueCell(table, @"split");
    if (path.section == SGRSplitSectionAdd) {
        SGFillCell(cell, SGL(@"Add a tab"), nil, SGAccentMark(), nil);
        cell.accessibilityTraits = UIAccessibilityTraitButton;
    } else if (path.section == SGRSplitSectionApart) {
        NSDictionary *listed = _split[(NSUInteger)path.row];
        // As on the bar (itemsFor): one of Spotify's tabs takes its rename and icon from the bar's list.
        NSDictionary *entry = listed[SGRNavbarURI] ? listed : SGRNavbarStockEntry(listed[SGRNavbarID]) ?: listed;
        SGFillCell(cell, SGRNavbarShownTitle(entry), nil, nil, nil);
        UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
        content.image = glyphFor(entry, NO);
        content.imageProperties.tintColor = UIColor.whiteColor;
        content.imageProperties.maximumSize = CGSizeMake(24, 24);
        content.imageProperties.reservedLayoutSize = CGSizeMake(28, 28);
        cell.contentConfiguration = content;
        cell.accessibilityHint = entry[SGRNavbarURI] ? SGL(@"Opens the tab to edit it") : nil;
    } else {
        SGFillCell(cell, SGStockTabTitle(_stock[(NSUInteger)path.row]), nil, nil, nil);
        cell.accessibilityHint = SGL(@"Moves the tab to the right end of the bar");
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    return path.section == SGRSplitSectionApart;
}

- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path {
    return path.section == SGRSplitSectionApart;
}

// Dragged past either end of the list, the tab stops at that end.
- (NSIndexPath *)tableView:(UITableView *)table targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    if (to.section == SGRSplitSectionApart) return to;
    return [NSIndexPath indexPathForRow:to.section < SGRSplitSectionApart ? 0 : (NSInteger)_split.count - 1 inSection:SGRSplitSectionApart];
}

- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSDictionary *entry = _split[(NSUInteger)from.row];
    [_split removeObjectAtIndex:(NSUInteger)from.row];
    [_split insertObject:entry atIndex:(NSUInteger)to.row];
    SGRSetNavbarSplit(_split);
    SGRRefreshTabBar();
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)table editingStyleForRowAtIndexPath:(NSIndexPath *)path {
    return path.section == SGRSplitSectionApart ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)table shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)path {
    return NO;
}

- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (style != UITableViewCellEditingStyleDelete || path.section != SGRSplitSectionApart) return;
    [_split removeObjectAtIndex:(NSUInteger)path.row];
    [self save];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section == SGRSplitSectionAdd) {
        __weak typeof(self) weakSelf = self;
        SGPresentAddTabSheet(self, tabPresets(), ^(NSDictionary *tab) {
            typeof(self) page = weakSelf;
            if (!page) return;
            // Room for one: a new split tab takes the place of the one there.
            if (SGRNavbarSplitsOne()) [page->_split removeAllObjects];
            [page->_split addObject:tabEntry(tab)];
            [page save];
        });
    } else if (path.section == SGRSplitSectionApart) {
        if (_split[(NSUInteger)path.row][SGRNavbarURI]) [self editRow:path.row];
    } else if (path.section == SGRSplitSectionStock) {
        NSString *ident = _stock[(NSUInteger)path.row];
        showStockTab(ident);
        if (SGRNavbarSplitsOne()) [_split removeAllObjects];
        [_split addObject:@{SGRNavbarID: ident, SGRNavbarTitle: SGStockTabTitle(ident)}];
        [self save];
    }
}

// The row of the list as it is now with this identity; the list is read again on every save.
- (NSUInteger)rowWithID:(NSString *)ident {
    for (NSUInteger row = 0; row < _split.count; row++) if ([_split[row][SGRNavbarID] isEqualToString:ident]) return row;
    return NSNotFound;
}

// The Add a Tab sheet over one of the mod's own tabs, as the bar's page opens it: Save keeps its place and identity.
- (void)editRow:(NSInteger)row {
    NSDictionary *entry = _split[(NSUInteger)row];
    NSString *ident = entry[SGRNavbarID];
    __weak typeof(self) weakSelf = self;
    SGPresentEditTabSheet(self, tabPresets(), sheetTab(entry), ^(NSDictionary *edited) {
        typeof(self) page = weakSelf;
        NSUInteger now = [page rowWithID:ident];
        if (!page || now == NSNotFound) return;
        page->_split[now] = editedEntry(page->_split[now], edited);
        [page save];
    }, ^{
        typeof(self) page = weakSelf;
        NSUInteger now = [page rowWithID:ident];
        if (!page || now == NSNotFound) return;
        [page->_split removeObjectAtIndex:now];
        [page save];
    });
}

@end

#pragma mark - the preview

// Spotify's own tabs in Spotify's order, as entries, all shown: what the bar has with Custom tab bar off.
static NSArray<NSDictionary *> *stockEntries(void) {
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    for (NSString *ident in SGRNavbarStock()) [entries addObject:@{SGRNavbarID: ident, SGRNavbarTitle: SGStockTabTitle(ident)}];
    return entries;
}

static UIImage *glyphFor(NSDictionary *entry, BOOL active) {
    UIImage *image = SGRNavbarGlyph(entry, active);
    if (image) return image;
    // Spotify has not built the tab's item yet: its glyph, else a symbol like it.
    NSDictionary<NSString *, NSArray<NSString *> *> *glyphs = @{
        @"tab:home": @[@"home", @"house.fill"], @"tab:search": @[@"search", @"magnifyingglass"],
        @"tab:collection": @[@"collection", @"books.vertical"], @"tab:create": @[@"plus", @"plus"]
    };
    NSArray<NSString *> *glyph = glyphs[entry[SGRNavbarID] ?: @""];
    image = glyph ? SGRNavbarGlyph(@{SGRNavbarURI: @"preview", SGRNavbarIcon: glyph[0]}, active) : nil;
    return image ?: [UIImage systemImageNamed:glyph[1] ?: @"music.note"];
}

static UITabBar *previewBar(void) {
    UITabBar *bar = [UITabBar new];
    // Dark whatever the system is, as TabBar.x's bars are.
    bar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    bar.userInteractionEnabled = NO;
    bar.tintColor = SGRAccent();
    if (SGHidden(SGRKeyNavbarCompact)) bar.itemPositioning = UITabBarItemPositioningFill;
    if (SGRLegacyTabBarOn()) {
        UITabBarAppearance *clear = [UITabBarAppearance new];
        [clear configureWithTransparentBackground];
        clear.backgroundColor = UIColor.clearColor;
        for (UITabBarItemAppearance *layout in @[clear.stackedLayoutAppearance, clear.inlineLayoutAppearance, clear.compactInlineLayoutAppearance]) {
            layout.normal.iconColor = UIColor.whiteColor;
            layout.normal.titleTextAttributes = @{NSForegroundColorAttributeName: UIColor.whiteColor};
            layout.selected.iconColor = SGRAccent();
            layout.selected.titleTextAttributes = @{NSForegroundColorAttributeName: SGRAccent()};
        }
        bar.standardAppearance = clear;
        bar.scrollEdgeAppearance = clear;
        bar.backgroundColor = UIColor.clearColor;
        bar.barTintColor = UIColor.clearColor;
        bar.translucent = YES;
    }
    return bar;
}

// TabBar.x's split bar: UIKit draws a bar's platter 21 pt in from its sides, a split tab takes a 62 pt circle,
// and the main bar runs under the split bar's leading inset to leave 12 pt between the two platters.
static const CGFloat kPlatterInset = 21, kApartItemWidth = 62, kPlatterGap = 12;

// The glass bar as it will look, drawn by the same system UITabBar TabBar.x puts over Spotify's bar, from the
// list as it stands on the page: the shown tabs in order, the first selected, the split tabs on a bar of
// their own, names under the glyphs unless Icons only is picked. It takes no touches.
@interface SGRTabBarPreview : UIView
- (void)showEntries:(NSArray<NSDictionary *> *)entries;
@end

static char kPreviewMainGlassKey, kPreviewApartGlassKey, kPreviewMainDimKey, kPreviewApartDimKey;

@implementation SGRTabBarPreview {
    UITabBar *_main, *_apart;
    UIView *_mainPlate, *_apartPlate;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _main = previewBar();
    _apart = previewBar();
    if (SGRLegacyTabBarOn()) {
        _mainPlate = SGGlassFor(self, &kPreviewMainGlassKey);
        _apartPlate = SGGlassFor(self, &kPreviewApartGlassKey);
        // The preview deliberately has no resting selection pill; the
        // selected glyph and caption show the accent by themselves.
    }
    [self addSubview:_main];
    [self addSubview:_apart];
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = SGL(@"Tab bar preview");
    return self;
}

// Pre-iOS 26 UITabBar uses 86 x 61pt buttons and pushes captions down to
// y=47.33. The running Legacy bar corrects those to Apple's measured 100.33
// x 54pt buttons, icon y=8 and title y=35. Keep this *preview* on the same
// visual metrics; don't let the stock UITabBar layout undo the comparison.
static void alignLegacyPreviewContents(UITabBar *bar) {
    NSUInteger count = bar.items.count;
    if (!count || count > 4) return;
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *view in bar.subviews) {
        if (SGClassIs(view.class, @"UITabBarButton")) [buttons addObject:view];
    }
    if (buttons.count != count) return;
    [buttons sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat dx = CGRectGetMinX(a.frame) - CGRectGetMinX(b.frame);
        return dx < 0 ? NSOrderedAscending : dx > 0 ? NSOrderedDescending : NSOrderedSame;
    }];
    CGFloat slotWidth = SGRTabNativeSlotWidth(bar.bounds.size.width, count);
    if (slotWidth <= 0) return;
    for (NSUInteger i = 0; i < count; i++) {
        UIView *button = buttons[i];
        CGFloat center = SGRTabNativeSlotCenter(bar.bounds.size.width, count, i);
        CGRect frame = CGRectMake(center - slotWidth / 2, 4, slotWidth, 54);
        if (!CGRectEqualToRect(button.frame, frame)) button.frame = frame;
        [button layoutIfNeeded];
        for (UIView *sub in button.subviews) {
            if ([sub isKindOfClass:UIImageView.class] && sub.bounds.size.width <= 36 && sub.bounds.size.height <= 36) {
                sub.center = CGPointMake(slotWidth / 2, [bar.items[i].title length] ? 20 : 27);
            } else if ([sub isKindOfClass:UILabel.class] && sub.bounds.size.height > 0) {
                sub.center = CGPointMake(slotWidth / 2, 35 + sub.bounds.size.height / 2);
            }
        }
    }
}

static NSArray<UITabBarItem *> *itemsFor(NSArray<NSDictionary *> *entries, BOOL names) {
    NSMutableArray<UITabBarItem *> *items = [NSMutableArray array];
    for (NSDictionary *listed in entries) {
        // The split list names a tab of Spotify's only; the rename and icon are on the bar's list.
        NSDictionary *entry = listed[SGRNavbarURI] ? listed : SGRNavbarStockEntry(listed[SGRNavbarID]) ?: listed;
        UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:names ? SGRNavbarShownTitle(entry) : nil image:glyphFor(entry, NO) tag:(NSInteger)items.count];
        item.selectedImage = glyphFor(entry, YES);
        [items addObject:item];
    }
    return items;
}

// What Navbar.x composes from the same list: with nothing left shown, Spotify's own tabs come back.
- (void)showEntries:(NSArray<NSDictionary *> *)entries {
    BOOL custom = SGEnabled(SGRKeyNavbar), names = !SGHidden(SGRKeyNavbarHideLabels);
    NSMutableArray<NSDictionary *> *shown = [NSMutableArray array];
    if (custom) for (NSDictionary *entry in entries) if (![entry[SGRNavbarHidden] boolValue]) [shown addObject:entry];
    if (!shown.count) [shown addObjectsFromArray:stockEntries()];
    NSSet<NSString *> *splitStock = custom ? apartStockIDs() : nil;
    NSMutableArray<NSDictionary *> *main = [NSMutableArray array], *apart = [NSMutableArray array];
    for (NSDictionary *entry in shown) if (![splitStock containsObject:entry[SGRNavbarID]]) [main addObject:entry];
    if (custom) [apart addObjectsFromArray:SGRNavbarSplitShown()];
    // The Duo's bar sets Create apart itself while no other tab is.
    if (SGRSystemTabBarOn() && !SGRUIKitTabBarOn() && !apart.count) for (NSDictionary *entry in shown) {
        if (![entry[SGRNavbarID] isEqual:@"tab:create"]) continue;
        [apart addObject:entry];
        [main removeObject:entry];
    }
    // The fallback bar folds the split tab into the capsule when the bar is this short (TabBarLegacy.x).
    // The split tab stands where the tab list puts it, as on the bar.
    if (SGRLegacyTabBarOn() && main.count && apart.count && SGRLegacyGroupsShortTabs(main.count + apart.count)) {
        NSSet<NSString *> *apartIDs = [NSSet setWithArray:[apart valueForKey:SGRNavbarID]];
        NSMutableArray<NSDictionary *> *merged = [NSMutableArray array];
        NSMutableSet<NSString *> *mergedIDs = [NSMutableSet set];
        for (NSDictionary *entry in shown) {
            NSString *ident = entry[SGRNavbarID];
            if ([splitStock containsObject:ident] && ![apartIDs containsObject:ident]) continue;
            [merged addObject:entry];
            if (ident) [mergedIDs addObject:ident];
        }
        for (NSDictionary *entry in apart) if (![mergedIDs containsObject:entry[SGRNavbarID]]) [merged addObject:entry];
        main = merged;
        [apart removeAllObjects];
    }
    if (!main.count) {
        main = shown;
        apart = [NSMutableArray array];
    }
    [_main setItems:itemsFor(main, names) animated:NO];
    _main.selectedItem = _main.items.firstObject;
    // The system's bar shows no name on the tab apart.
    [_apart setItems:itemsFor(apart, names && !SGRSystemTabBarOn()) animated:NO];
    _apart.selectedItem = nil;
    _apart.hidden = !apart.count;
    if (!SGRLegacyTabBarOn()) for (UITabBar *bar in @[_main, _apart]) SGRInkTabBar(bar);
    NSMutableArray<NSString *> *spoken = [NSMutableArray array];
    for (NSDictionary *entry in shown) [spoken addObject:SGRNavbarShownTitle(entry)];
    self.accessibilityValue = [spoken componentsJoinedByString:@", "];
    [self setNeedsLayout];
}

- (CGSize)sizeThatFits:(CGSize)size {
    return CGSizeMake(size.width, SGRLegacyTabBarOn() ? 62 :
                      [_main sizeThatFits:CGSizeMake(size.width, 49)].height);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds, main = bounds, apart = CGRectZero;
    if (SGRLegacyTabBarOn()) {
        CGFloat circle = 62;
        CGFloat apartRoom = _apart.hidden ? 0 : circle + kPlatterGap;
        CGFloat mainWidth = SGRTabPlatterWidth(bounds.size.width, apartRoom, _main.items.count);
        CGFloat left = floor((bounds.size.width - mainWidth - apartRoom) / 2);
        main = CGRectMake(left, 0, mainWidth, circle);
        if (!_apart.hidden) apart = CGRectMake(CGRectGetMaxX(main) + kPlatterGap, 0, circle, circle);
        _mainPlate.frame = main;
        SGShapeGlass(_mainPlate, circle / 2, YES);
        SGRDarkenGlass(_mainPlate, &kPreviewMainDimKey, circle / 2, 0.63);
        _apartPlate.hidden = _apart.hidden;
        if (!_apart.hidden) {
            _apartPlate.frame = apart;
            SGShapeGlass(_apartPlate, circle / 2, YES);
            SGRDarkenGlass(_apartPlate, &kPreviewApartDimKey, circle / 2, 0.63);
        }
    } else if (!_apart.hidden) {
        CGFloat width = MIN(bounds.size.width / 2, _apart.items.count * kApartItemWidth + 2 * kPlatterInset);
        CGRectDivide(bounds, &apart, &main, width, CGRectMaxXEdge);
        main.size.width += 2 * kPlatterInset - kPlatterGap;
    }
    _main.frame = main;
    _apart.frame = apart;
    for (UITabBar *bar in @[_main, _apart]) {
        [bar layoutIfNeeded];
        SGRShrinkTabTitles(bar);
        SGRTintTabBarPlatter(SGRTabBarPlatter(bar));
        if (SGRLegacyTabBarOn() && bar == _main) alignLegacyPreviewContents(bar);
    }
    // On a wide page the bars are wider than their glass: the two stand together in the middle, as on the screen.
    if (SGRLegacyTabBarOn() || _apart.hidden) return;
    CGRect mainGlass = SGFrameIn(SGRTabBarPlatter(_main), self), apartGlass = SGFrameIn(SGRTabBarPlatter(_apart), self);
    if (CGRectGetMinX(apartGlass) - CGRectGetMaxX(mainGlass) <= kPlatterGap) return;
    CGFloat left = floor((bounds.size.width - mainGlass.size.width - kPlatterGap - apartGlass.size.width) / 2);
    _main.frame = CGRectOffset(main, left - CGRectGetMinX(mainGlass), 0);
    _apart.frame = CGRectOffset(apart, left + mainGlass.size.width + kPlatterGap - CGRectGetMinX(apartGlass), 0);
}

@end

#pragma mark - the labels' cards

// One of the two ways the bar can label its tabs, as a picture of the bar's first three tabs with or without
// their names, the choice's name under it and a check circle under that.
@interface SGRLabelCard : UIControl
@property (nonatomic, readonly) BOOL names;
- (instancetype)initWithTitle:(NSString *)title names:(BOOL)names;
- (void)showEntries:(NSArray<NSDictionary *> *)entries;
@end

@implementation SGRLabelCard {
    UIView *_picture;
    NSMutableArray<UIImageView *> *_glyphs;
    NSMutableArray<UIView *> *_bars;   // a gray bar under each glyph stands for its name
    UILabel *_title;
    UIView *_ring;
}

static const CGFloat kPictureHeight = 76, kPictureRing = 5, kPictureNameGap = 4;

- (instancetype)initWithTitle:(NSString *)title names:(BOOL)names {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _names = names;
    _picture = [UIView new];
    _picture.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    _picture.layer.cornerRadius = 18;
    _picture.layer.cornerCurve = kCACornerCurveContinuous;
    _picture.userInteractionEnabled = NO;
    [self addSubview:_picture];
    _glyphs = [NSMutableArray array];
    _bars = [NSMutableArray array];
    for (NSUInteger i = 0; i < 3; i++) {
        UIImageView *glyph = [UIImageView new];
        glyph.contentMode = UIViewContentModeScaleAspectFit;
        glyph.tintColor = UIColor.whiteColor;
        [_picture addSubview:glyph];
        [_glyphs addObject:glyph];
        UIView *bar = [UIView new];
        bar.backgroundColor = SGGrey();
        bar.layer.cornerRadius = 2;
        bar.hidden = !names;
        [_picture addSubview:bar];
        [_bars addObject:bar];
    }
    _title = [UILabel new];
    _title.text = title;
    _title.textAlignment = NSTextAlignmentCenter;
    _title.adjustsFontSizeToFitWidth = YES;
    _title.minimumScaleFactor = 0.8;
    [self addSubview:_title];
    // The ring of the other picture rows (SGPictureCell).
    _ring = [UIView new];
    _ring.layer.borderWidth = 2.5;
    _ring.layer.cornerRadius = 18 + kPictureRing;
    _ring.layer.cornerCurve = kCACornerCurveContinuous;
    _ring.userInteractionEnabled = NO;
    [self addSubview:_ring];
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = title;
    return self;
}

- (void)showEntries:(NSArray<NSDictionary *> *)entries {
    for (NSUInteger i = 0; i < 3; i++) {
        NSDictionary *entry = i < entries.count ? entries[i] : nil;
        _glyphs[i].image = entry ? [glyphFor(entry, NO) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] : nil;
        _bars[i].alpha = entry ? 1 : 0;
    }
}

- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    _ring.layer.borderColor = SGAccentMark().CGColor;
    _ring.alpha = selected ? 1 : 0;
    _title.textColor = selected ? UIColor.whiteColor : SGGrey();
    self.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    _picture.alpha = highlighted ? 0.6 : 1;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    _picture.frame = CGRectMake(kPictureRing, kPictureRing, width - 2 * kPictureRing, kPictureHeight);
    _ring.frame = CGRectInset(_picture.frame, -kPictureRing, -kPictureRing);
    CGFloat slot = (_picture.bounds.size.width - 16) / 3, glyphTop = _names ? 18 : 26;
    for (NSUInteger i = 0; i < 3; i++) {
        CGFloat x = 8 + i * slot;
        _glyphs[i].frame = CGRectMake(x + (slot - 24) / 2, glyphTop, 24, 24);
        _bars[i].frame = CGRectMake(x + (slot - 20) / 2, glyphTop + 32, 20, 4);
    }
    _title.font = SGTitleFont();
    _title.numberOfLines = [SGRLabelCard titleLines];
    CGFloat titleHeight = _title.numberOfLines * ceil(_title.font.lineHeight);
    _title.frame = CGRectMake(0, CGRectGetMaxY(_ring.frame) + kPictureNameGap, width, titleHeight);
}

// The name takes a second line at the accessibility sizes, where half the row is too narrow for it.
+ (NSInteger)titleLines {
    return SGAccessibilityTextSize() ? 2 : 1;
}

+ (CGFloat)height {
    return kPictureHeight + 2 * kPictureRing + kPictureNameGap + [self titleLines] * ceil(SGTitleFont().lineHeight);
}

@end

#pragma mark - the page

typedef NS_ENUM(NSInteger, SGRNavbarSection) {
    SGRNavbarSectionSwitch,
    SGRNavbarSectionLabels,
    SGRNavbarSectionCompact,
    SGRNavbarSectionMiniPlayer,   // the now playing bar's rows, drawn by SGModPage
    SGRNavbarSectionTabs,
    SGRNavbarSectionLinks,   // Add a tab, Use Spotify's tabs
    SGRNavbarSectionSplit,   // Split tabs, Start page, Double tap and hold
    SGRNavbarSectionCount,
};

// A tab of the list: a check circle that shows or hides it, its glyph, its name, and the table's drag handle.
@interface SGRTabCell : UITableViewCell
@property (nonatomic, strong) UIButton *check;
@end

static const CGFloat kCheckCenter = 26;   // a 17pt symbol at a row's 16pt margin, as on Sources

@implementation SGRTabCell
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat height = self.contentView.bounds.size.height;
    self.check.frame = CGRectMake(kCheckCenter - 22, (height - 44) / 2, 44, 44);
}
@end

// The tab editor: a preview of the bar, how it labels its tabs, the tabs in the order the bar shows them
// (the circle shows or hides one, the handle drags it, a tap on one of the mod's own opens it in the Add a
// Tab sheet to edit or remove), then adding one, going back to Spotify's tabs and splitting tabs apart.
// Spotify's own tabs are named by their label and drawn by Spotify, so they can be hidden but not renamed,
// given another icon or removed. Mod Settings and the welcome tour show the same editor.
@interface SGRNavbarPage : SGModPage
@end

@implementation SGRNavbarPage {
    NSMutableArray<NSMutableDictionary *> *_entries;
    SGRTabBarPreview *_preview;
    UIView *_header;
    SGRLabelCard *_withNames, *_iconsOnly;
    SGModRow *_color;
    // The Mini player rows, and what they started out by: whether the bar is slim, and compact unless asked otherwise.
    SGModSection *_miniPlayer;
    BOOL _barSlim, _barCompact;
}

// SGModPage keeps the Mini player section, and an empty one for each section this page draws itself.
- (instancetype)init {
    SGModSection *miniPlayer = SGSection(@"Mini player", SGRNowPlayingBarRows());
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];
    for (NSInteger i = 0; i < SGRNavbarSectionCount; i++)
        [sections addObject:i == SGRNavbarSectionMiniPlayer ? miniPlayer : SGSection(nil, @[])];
    if (!(self = [super initWithTitle:@"Tab bar & mini player" intro:nil sections:sections footer:nil])) return nil;
    _miniPlayer = miniPlayer;
    _barSlim = SGRBarSlim(nil);
    _barCompact = SGRBarCompactByDefault(nil);
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.allowsSelectionDuringEditing = YES;
    self.tableView.editing = YES;
    _preview = [SGRTabBarPreview new];
    _header = [UIView new];
    [_header addSubview:_preview];
    self.tableView.tableHeaderView = _header;
    _withNames = [[SGRLabelCard alloc] initWithTitle:SGL(@"Icons and names") names:YES];
    _iconsOnly = [[SGRLabelCard alloc] initWithTitle:SGL(@"Icons only") names:NO];
    for (SGRLabelCard *card in @[_withNames, _iconsOnly]) [card addTarget:self action:@selector(labelsPicked:) forControlEvents:UIControlEventTouchUpInside];
    _entries = navbarEntries();
    __weak typeof(self) weakSelf = self;
    _color = SGRGlassColorRow(@"Glass color", SGRKeyTabBarColor, SGRKeyTabBarColorCustom, ^{
        SGRRefreshTabBar();
        [weakSelf showChoices];
    });
    [self showChoices];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Split tabs, a page pushed from here, changes what the preview shows.
    [self reload];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    UITableView *table = self.tableView;
    CGFloat width = table.bounds.size.width;
    UIEdgeInsets sides = SGPageColumnSides(table);
    CGFloat column = width - sides.left - sides.right;
    CGFloat height = [_preview sizeThatFits:CGSizeMake(column, CGFLOAT_MAX)].height;
    _preview.frame = CGRectMake(sides.left, 8, column, height);
    CGSize size = CGSizeMake(width, CGRectGetMaxY(_preview.frame) + 8);
    if (CGSizeEqualToSize(_header.bounds.size, size)) return;
    _header.frame = (CGRect){CGPointZero, size};
    table.tableHeaderView = _header;
}

// A fold of an iPhone Duo and a change of the text size move those two under the open page.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIWindow *window = self.view.window;
    if (!window) return;
    BOOL slim = SGRBarSlim(window), compact = SGRBarCompactByDefault(window);
    if (slim == _barSlim && compact == _barCompact) return;
    _barSlim = slim;
    _barCompact = compact;
    _miniPlayer.rows = SGRNowPlayingBarRows();
    [self replaceSettingsSections:self.settingsSections];
}

- (void)showChoices {
    [_preview showEntries:_entries];
    NSMutableArray<NSDictionary *> *shown = [NSMutableArray array];
    for (NSDictionary *entry in _entries) if (![entry[SGRNavbarHidden] boolValue]) [shown addObject:entry];
    BOOL names = !SGHidden(SGRKeyNavbarHideLabels);
    for (SGRLabelCard *card in @[_withNames, _iconsOnly]) {
        [card showEntries:shown.count ? shown : (NSArray *)_entries];
        card.selected = card.names == names;
    }
    [self.view setNeedsLayout];
}

- (void)reload {
    _entries = navbarEntries();
    [self.tableView reloadData];
    [self showChoices];
}

- (void)save {
    SGRSetNavbarLayout(_entries);
    SGRRefreshTabBar();
    [self showChoices];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (section == SGRNavbarSectionMiniPlayer) return [super tableView:table numberOfRowsInSection:section];
    // The system's bar has UIKit's own minimized size, on an iPhone Duo none at all, and no fade of the mod's.
    if (section == SGRNavbarSectionCompact) return SGRSystemTabBarOn() ? 0 : 2;
    if (section == SGRNavbarSectionTabs) return (NSInteger)_entries.count;
    // Under the switch: the fade under the glass bar on iOS 26, tabs in the accent on the capsule bar below (the iOS 26 bar is the system's).
    // Apple-style icons is the glass bar's only: the capsule bar learns its glyphs from Spotify's live icon views. So is
    // its color, which an app look's own plate would cover.
    if (section == SGRNavbarSectionSwitch) return (SGRLegacyTabBarOn() || SGRLookNow() ? 3 : 4) - (SGRSystemTabBarOn() ? 1 : 0);
    if (section == SGRNavbarSectionSplit) return 3;
    return section == SGRNavbarSectionLinks ? 2 : 1;
}

- (NSString *)headerFor:(NSInteger)section {
    if (section == SGRNavbarSectionCompact && !SGRSystemTabBarOn()) return SGL(@"Minimize");
    return section == SGRNavbarSectionTabs ? SGL(@"Tabs") : nil;
}

- (NSString *)footerFor:(NSInteger)section {
    if (section == SGRNavbarSectionSwitch && !SGEnabled(SGRKeyNavbar))
        return SGL(@"With Custom tab bar off, the bar shows Spotify's own tabs in Spotify's order. Your list is kept for when it is on again.");
    if (section == SGRNavbarSectionCompact && !SGRSystemTabBarOn())
        return SGL(@"Works together with Minimize on scroll and Compact mini player, below.");
    if (section == SGRNavbarSectionLabels && SGRSystemTabBarOn() && !SGRUIKitTabBarOn()) return SGL(@"Names show when the tab bar stands at the bottom of the screen.");
    if (section == SGRNavbarSectionTabs)
        return SGL(SGRLegacyTabBarOn() ? @"Drag a tab to move it. Tap one you added to rename it or change its icon, or one of Spotify's to hide it."
                                       : @"Drag a tab to move it. Tap a tab to rename it or change its icon. The check mark shows or hides it.");
    return nil;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    if (section == SGRNavbarSectionMiniPlayer) return [super tableView:table viewForHeaderInSection:section];
    NSString *title = [self headerFor:section];
    return title ? SGSectionHeader(table, title) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    if (section == SGRNavbarSectionMiniPlayer) return [super tableView:table heightForHeaderInSection:section];
    if (section == SGRNavbarSectionCompact && SGRSystemTabBarOn()) return CGFLOAT_MIN;
    return [self headerFor:section] ? SGSectionHeaderHeight() : SGSectionGap;
}

- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    if (section == SGRNavbarSectionMiniPlayer) return [super tableView:table viewForFooterInSection:section];
    NSString *text = [self footerFor:section];
    return text ? SGSectionFooter(table, text) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    if (section == SGRNavbarSectionMiniPlayer) return [super tableView:table heightForFooterInSection:section];
    NSString *text = [self footerFor:section];
    return text ? SGSectionFooterHeight(table, text) : CGFLOAT_MIN;
}

- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == SGRNavbarSectionMiniPlayer) return [super tableView:table heightForRowAtIndexPath:path];
    return path.section == SGRNavbarSectionLabels ? [SGRLabelCard height] + 2 * kLabelsEdge : UITableViewAutomaticDimension;
}

static const CGFloat kLabelsSide = 16 - kPictureRing, kLabelsEdge = 11;   // the pictures start at the rows' text

- (UITableViewCell *)labelsCell:(UITableView *)table {
    UITableViewCell *cell = SGDequeueCell(table, @"labels");
    cell.backgroundColor = SGCardBackground();
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (_withNames.superview.superview != cell.contentView) {
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_withNames, _iconsOnly]];
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = 12;
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:kLabelsSide],
            [row.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-kLabelsSide],
            [row.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:kLabelsEdge],
            [row.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-kLabelsEdge],
        ]];
    }
    return cell;
}

- (UITableViewCell *)tabCell:(UITableView *)table at:(NSIndexPath *)path {
    SGRTabCell *cell = [table dequeueReusableCellWithIdentifier:@"tab"] ?: [[SGRTabCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"tab"];
    NSDictionary *entry = _entries[(NSUInteger)path.row];
    BOOL hidden = [entry[SGRNavbarHidden] boolValue];
    SGFillCell(cell, SGRNavbarShownTitle(entry), [apartStockIDs() containsObject:entry[SGRNavbarID]] ? SGL(@"Apart, on the right") : nil, hidden ? SGGrey() : nil, nil);
    UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
    content.image = glyphFor(entry, NO);
    content.imageProperties.tintColor = hidden ? SGGrey() : UIColor.whiteColor;
    content.imageProperties.maximumSize = CGSizeMake(24, 24);
    content.imageProperties.reservedLayoutSize = CGSizeMake(28, 28);
    content.imageToTextPadding = 12;
    NSDirectionalEdgeInsets margins = content.directionalLayoutMargins;
    margins.leading = 48;
    content.directionalLayoutMargins = margins;
    cell.contentConfiguration = content;
    SGSeparatorFrom(cell, 48 + 28 + 12);   // the name
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.accessibilityValue = SGL(hidden ? @"Hidden" : @"Shown");
    cell.accessibilityHint = SGL(editable(entry) ? @"Opens the tab to edit it" : @"Shows or hides the tab");

    if (!cell.check) {
        cell.check = [UIButton buttonWithType:UIButtonTypeSystem];
        [cell.check addTarget:self action:@selector(checkTapped:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:cell.check];
    }
    UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular];
    [cell.check setImage:[UIImage systemImageNamed:hidden ? @"circle" : @"checkmark.circle.fill" withConfiguration:size] forState:UIControlStateNormal];
    cell.check.tintColor = hidden ? SGGrey() : SGAccentMark();
    cell.check.accessibilityLabel = [NSString stringWithFormat:SGL(@"Show %@ on the bar"), SGRNavbarShownTitle(entry)];
    cell.check.accessibilityValue = SGL(hidden ? @"Off" : @"On");
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == SGRNavbarSectionLabels) return [self labelsCell:table];
    if (path.section == SGRNavbarSectionTabs) return [self tabCell:table at:path];
    if (path.section == SGRNavbarSectionMiniPlayer) return [super tableView:table cellForRowAtIndexPath:path];
    // Without the fade's row the ones under it move up.
    if (path.section == SGRNavbarSectionSwitch && path.row && SGRSystemTabBarOn()) path = [NSIndexPath indexPathForRow:path.row + 1 inSection:path.section];
    if (path.section == SGRNavbarSectionSwitch && path.row == 3) return _color.cell(table);
    UITableViewCell *cell = SGDequeueCell(table, @"navbar");
    cell.accessibilityTraits = UIAccessibilityTraitNone;
    switch (path.section) {
        case SGRNavbarSectionSwitch: {
            if (path.row == 2 && SGRLegacyTabBarOn()) {
                NSString *title = SGL(@"Keep short tab bars split");
                NSString *subtitle = SGL(@"Keep the split tab separate with three tabs or fewer");
                SGFillCell(cell, title, subtitle, nil, nil);
                UISwitch *toggle = [UISwitch new];
                toggle.onTintColor = SGAccentFill();
                toggle.on = SGHidden(SGRKeyNavbarKeepShortTabsSplit);
                toggle.accessibilityLabel = title;
                toggle.accessibilityHint = subtitle;
                [toggle addTarget:self action:@selector(keepShortTabsSplitToggled:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = toggle;
                break;
            }
            if (path.row == 2) {
                SGFillCell(cell, SGL(@"Apple-style icons"), SGL(@"Apple's icons in place of Spotify's"), nil, nil);
                UISwitch *toggle = [UISwitch new];
                toggle.onTintColor = SGAccentFill();
                toggle.on = SGHidden(SGRKeyTabBarAppleIcons);
                [toggle addTarget:self action:@selector(appleIconsToggled:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = toggle;
                break;
            }
            if (path.row == 1 && !SGRLegacyTabBarOn()) {
                SGFillCell(cell, SGL(@"Fade under the bar"), SGL(@"Pages fade to black under the tab bar"), nil, nil);
                UISwitch *toggle = [UISwitch new];
                toggle.onTintColor = SGAccentFill();
                toggle.on = SGEnabled(SGRKeyTabBarFade);
                [toggle addTarget:self action:@selector(fadeToggled:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = toggle;
                break;
            }
            if (path.row == 1) {
                SGFillCell(cell, SGL(@"Tabs in the accent"), SGL(@"Icons and names glow only inside the tab lens; white outside"), nil, nil);
                UISwitch *toggle = [UISwitch new];
                toggle.onTintColor = SGAccentFill();
                toggle.on = SGFlag(SGRKeyTabAccent, NO);
                [toggle addTarget:self action:@selector(accentToggled:) forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = toggle;
                break;
            }
            SGFillCell(cell, SGL(@"Custom tab bar"), SGL(@"Your order, hidden tabs and tabs you add"), nil, nil);
            UISwitch *toggle = [UISwitch new];
            toggle.onTintColor = SGAccentFill();
            toggle.on = SGEnabled(SGRKeyNavbar);
            [toggle addTarget:self action:@selector(customToggled:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            break;
        }
        case SGRNavbarSectionCompact: {
            BOOL isCompactRow = path.row == 0;
            NSString *title = SGL(isCompactRow ? @"Compact tab bar" : @"Split Search when minimized");
            NSString *subtitle = SGL(isCompactRow
                ? @"Smaller buttons while minimized, as in Apple Music"
                : @"Search on the right, the mini player in between");
            SGFillCell(cell, title, subtitle, nil, nil);
            UISwitch *toggle = [UISwitch new];
            toggle.onTintColor = SGAccentFill();
            toggle.on = SGHidden(isCompactRow ? SGRKeyNavbarCompact : SGRKeyNavbarAutoSplit);
            toggle.accessibilityLabel = title;
            toggle.accessibilityHint = subtitle;
            [toggle addTarget:self action:(isCompactRow ? @selector(compactToggled:) : @selector(autoSplitToggled:)) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            break;
        }
        case SGRNavbarSectionLinks:
            // Adding in the accent color, as an action is; going back to Spotify's tabs drops the ones added.
            SGFillCell(cell, SGL(path.row == 0 ? @"Add a tab" : @"Use Spotify's tabs"), nil, path.row == 0 ? SGAccentMark() : SGRed(), nil);
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessibilityTraits = UIAccessibilityTraitButton;
            break;
        default:
            if (path.row == 1) SGFillCell(cell, SGL(@"Start page"), nil, nil, nil);
            else if (path.row == 2) SGFillCell(cell, SGL(@"Double tap and hold"), SGL(@"On the tabs and the mini player"), nil, nil);
            else SGFillCell(cell, SGL(@"Split tabs"), SGL(@"Place chosen tabs apart on the right"), nil, nil);
            if (path.row == 1) {
                __weak typeof(self) weakSelf = self;
                SGEndWithStartPageMenu(cell, SGRNavbarShownTabs(), ^{ [weakSelf.tableView reloadData]; });
                break;
            }
            cell.accessoryView = SGChevronView();
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            break;
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path {
    return path.section == SGRNavbarSectionTabs;
}

- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    return path.section == SGRNavbarSectionTabs;
}

// The circle stands where the delete control would; a tab of the mod's own is removed from its sheet.
- (UITableViewCellEditingStyle)tableView:(UITableView *)table editingStyleForRowAtIndexPath:(NSIndexPath *)path {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)table shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)path {
    return NO;
}

- (NSIndexPath *)tableView:(UITableView *)table targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    if (to.section == SGRNavbarSectionTabs) return to;
    return [NSIndexPath indexPathForRow:to.section < SGRNavbarSectionTabs ? 0 : (NSInteger)_entries.count - 1 inSection:SGRNavbarSectionTabs];
}

- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSMutableDictionary *entry = _entries[(NSUInteger)from.row];
    [_entries removeObjectAtIndex:(NSUInteger)from.row];
    [_entries insertObject:entry atIndex:(NSUInteger)to.row];
    [self save];
}

- (void)toggleRow:(NSInteger)row {
    NSMutableDictionary *entry = _entries[(NSUInteger)row];
    entry[SGRNavbarHidden] = [entry[SGRNavbarHidden] boolValue] ? nil : @YES;
    // A Spotify tab hidden here while it stands apart leaves the split list too: hidden is hidden everywhere, and the
    // editor would have it both hidden and apart while the bar still showed it on the right.
    if (entry[SGRNavbarHidden]) hideFromSplit(entry[SGRNavbarID]);
    [self save];
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:row inSection:SGRNavbarSectionTabs]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)checkTapped:(UIButton *)check {
    UIView *view = check;
    while (view && ![view isKindOfClass:UITableViewCell.class]) view = view.superview;
    NSIndexPath *path = view ? [self.tableView indexPathForCell:(UITableViewCell *)view] : nil;
    if (path.section == SGRNavbarSectionTabs) [self toggleRow:path.row];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == SGRNavbarSectionMiniPlayer) {
        [super tableView:table didSelectRowAtIndexPath:path];
        return;
    }
    [table deselectRowAtIndexPath:path animated:YES];
    __weak typeof(self) weakSelf = self;
    switch (path.section) {
        case SGRNavbarSectionTabs:
            if (editable(_entries[(NSUInteger)path.row])) [self editRow:path.row];
            else [self toggleRow:path.row];
            break;
        case SGRNavbarSectionLinks: {
            if (path.row == 1) {
                [self reset];
                break;
            }
            SGPresentAddTabSheet(self, tabPresets(), ^(NSDictionary *tab) {
                appendTab(tab);
                [weakSelf reload];
            });
            break;
        }
        case SGRNavbarSectionSplit:
            if (path.row == 1) return;
            [self.navigationController pushViewController:path.row == 0 ? [SGRSplitTabsPage new]
                : SGTapActionsSettingsPage(SGRNavbarShownTabs(), ^{ SGRRefreshTabBar(); }) animated:YES];
            break;
    }
}

// The entry of the list as it is now with this identity; the list is read again whenever the page appears.
- (NSMutableDictionary *)entryWithID:(NSString *)ident {
    for (NSMutableDictionary *entry in _entries) if ([entry[SGRNavbarID] isEqualToString:ident]) return entry;
    return nil;
}

// The Add a Tab sheet over the tab as it is; Save keeps its place on the bar and its identity.
- (void)editRow:(NSInteger)row {
    NSDictionary *entry = _entries[(NSUInteger)row];
    NSString *ident = entry[SGRNavbarID];
    __weak typeof(self) weakSelf = self;
    SGPresentEditTabSheet(self, tabPresets(), sheetTab(entry), ^(NSDictionary *edited) {
        NSMutableDictionary *now = [weakSelf entryWithID:ident];
        if (!now) return;
        [now setDictionary:editedEntry(now, edited)];
        [weakSelf save];
        [weakSelf.tableView reloadData];
    }, ^{
        typeof(self) page = weakSelf;
        NSMutableDictionary *now = [page entryWithID:ident];
        if (!now) return;
        // Reset on one of Spotify's tabs; Remove on one of the mod's own.
        if (now[SGRNavbarURI]) [page->_entries removeObjectIdenticalTo:now];
        else [now removeObjectsForKeys:@[SGRNavbarCustomTitle, SGRNavbarIcon, SGRNavbarIconSet]];
        [page save];
        [page.tableView reloadData];
    });
}

- (void)labelsPicked:(SGRLabelCard *)card {
    if (card.selected) return;
    SGSetEnabled(SGRKeyNavbarHideLabels, !card.names);
    [[UISelectionFeedbackGenerator new] selectionChanged];
    SGRRefreshTabBar();
    SGRAnimate(SGRMotionBar, ^{
        [self showChoices];
        [_preview layoutIfNeeded];
    }, nil);
}

- (void)compactToggled:(UISwitch *)toggle {
    SGSetEnabled(SGRKeyNavbarCompact, toggle.on);
    SGRRefreshTabBar();
    SGRNowPlayingBarFollowTabBar();
}

- (void)autoSplitToggled:(UISwitch *)toggle {
    SGSetEnabled(SGRKeyNavbarAutoSplit, toggle.on);
    SGRRefreshTabBar();
    SGRNowPlayingBarFollowTabBar();
}

- (void)keepShortTabsSplitToggled:(UISwitch *)toggle {
    SGSetEnabled(SGRKeyNavbarKeepShortTabsSplit, toggle.on);
    SGRRefreshTabBar();
    [self showChoices];
}

- (void)accentToggled:(UISwitch *)toggle {
    SGSetEnabled(SGRKeyTabAccent, toggle.on);
    SGRRefreshTabBar();
}

- (void)fadeToggled:(UISwitch *)toggle {
    SGSetEnabled(SGRKeyTabBarFade, toggle.on);
    SGRRefreshTabBar();
}

// The glyphs in the tab list and the preview are drawn from the switch too, so they are drawn again; the switch's own row stays.
- (void)appleIconsToggled:(UISwitch *)toggle {
    SGSetEnabled(SGRKeyTabBarAppleIcons, toggle.on);
    SGRRefreshTabBar();
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:SGRNavbarSectionTabs] withRowAnimation:UITableViewRowAnimationNone];
    [self showChoices];
}

- (void)customToggled:(UISwitch *)toggle {
    SGSetEnabled(SGRKeyNavbar, toggle.on);
    SGRRefreshTabBar();
    SGRAnimate(SGRMotionBar, ^{
        [self showChoices];
        [_preview layoutIfNeeded];
    }, nil);
    // After the glass switch's drop has settled (SGModPage.m): the reload puts a new switch in its place.
    NSTimeInterval wait = SGUseLegacyGlass() ? 0.95 : 0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [UIView performWithoutAnimation:^{
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:SGRNavbarSectionSwitch] withRowAnimation:UITableViewRowAnimationNone];
        }];
    });
}

- (void)reset {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Use Spotify's tabs")
                                                                  message:SGL(@"Every tab of Spotify's comes back where Spotify put it, the tabs you added go, and no tab is split apart.")
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Reset") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        SGRSetNavbarLayout(@[]);
        SGRSetNavbarSplit(@[]);
        SGRRefreshTabBar();
        [self reload];
    }]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

@end

UIViewController *SGRNavbarSettingsPage(void) {
    return [SGRNavbarPage new];
}

NSArray<NSString *> *SGRNavbarSearchTerms(void) {
    NSMutableArray<NSString *> *terms = [NSMutableArray arrayWithArray:@[
        @"Custom tab bar", @"Icons and names", @"Icons only", @"Add a tab", @"Split tabs", @"Start page", @"Double tap and hold", @"Use Spotify's tabs"
    ]];
    if (!SGRSystemTabBarOn()) {
        [terms addObjectsFromArray:@[@"Compact tab bar", @"Split Search when minimized"]];
        [terms addObject:SGRLegacyTabBarOn() ? @"Tabs in the accent" : @"Fade under the bar"];
    }
    [terms addObject:SGRLegacyTabBarOn() ? @"Keep short tab bars split" : @"Apple-style icons"];
    if (!SGRLegacyTabBarOn() && !SGRLookNow()) [terms addObject:@"Glass color"];
    return terms;
}
