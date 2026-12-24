#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Navbar.h"
#import "Native/NowPlayingBar/NowPlayingBar.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Navigation/AddTabSheet.h"
#import "Shared/Navigation/BarTabs.h"
#import "Shared/Navigation/StartPage.h"
#import "Shared/Navigation/StockTabs.h"

// What "Add a tab" offers: URIs Spotify's own router resolves to a page of its own, each with the
// name of the SPTEncoreIcon class method that draws its glyph.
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
    NSArray<NSString *> *stock = SGNavbarStock();
    NSMutableArray<NSMutableDictionary *> *entries = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSDictionary *entry in SGNavbarLayout()) {
        NSString *ident = entry[SGNavbarID];
        if (![ident isKindOfClass:NSString.class] || [seen containsObject:ident]) continue;
        if (!entry[SGNavbarURI] && ![stock containsObject:ident]) continue;
        [seen addObject:ident];
        NSMutableDictionary *shown = [entry mutableCopy];
        if (!entry[SGNavbarURI]) shown[SGNavbarTitle] = SGStockTabTitle(ident);   // in the language of now
        [entries addObject:shown];
    }
    for (NSString *ident in stock) {
        if ([seen containsObject:ident]) continue;
        [entries addObject:[@{SGNavbarID: ident, SGNavbarTitle: SGStockTabTitle(ident)} mutableCopy]];
    }
    return entries;
}

// The tabs the bar shows, as the shared pages list them (BarTabs.h). With Custom navbar off those are Spotify's.
NSArray<NSDictionary *> *SGNavbarShownTabs(void) {
    NSMutableArray<NSDictionary *> *tabs = [NSMutableArray array];
    BOOL custom = SGEnabled(SGKeyNavbar);
    for (NSDictionary *entry in navbarEntries()) {
        if (custom ? ![entry[SGNavbarHidden] boolValue] : !entry[SGNavbarURI]) [tabs addObject:entry];
    }
    return tabs;
}

// A tab of the mod's own carries an identity of its own, so the same page can sit on the bar twice
// and renaming one does not shuffle the order.
static void appendTab(NSDictionary *tab) {
    NSMutableDictionary *entry = [@{SGNavbarID: NSUUID.UUID.UUIDString, SGNavbarTitle: tab[SGTabTitle],
                                    SGNavbarURI: tab[SGTabURI], SGNavbarIcon: tab[SGTabIcon]} mutableCopy];
    entry[SGNavbarIconSet] = tab[SGTabIconSet];
    SGSetNavbarLayout([navbarEntries() arrayByAddingObject:entry]);
    SGRefreshTabBar();
}

@interface SGSplitTabsPage : SGPage
@end

@implementation SGSplitTabsPage {
    NSArray<NSDictionary *> *_entries;
    NSMutableSet<NSString *> *_split;
    UIView *_intro;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Split tabs");
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _intro = SGNote(@"Tabs switched on here sit apart from the others at the right end of the bar, the way the Music "
                    "app sets Search apart. Hidden tabs stay hidden.");
    self.tableView.tableHeaderView = _intro;
    _entries = navbarEntries();
    _split = [NSMutableSet setWithArray:SGNavbarSplit()];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    SGFitNote(self.tableView, _intro, 24, 0);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_entries.count;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    return SGSectionHeader(table, @"Tabs");
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return SGSectionHeaderHeight();
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    return CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = SGDequeueCell(table, @"split");
    NSDictionary *entry = _entries[(NSUInteger)path.row];
    BOOL apart = [_split containsObject:entry[SGNavbarID]];
    NSString *where = SGL([entry[SGNavbarHidden] boolValue] ? @"Hidden" : apart ? @"Apart, on the right" : @"With the others");
    SGFillCell(cell, entry[SGNavbarTitle], where, nil, nil);
    UISwitch *toggle = [UISwitch new];
    toggle.onTintColor = SGAccentFill();
    toggle.on = apart;
    toggle.tag = path.row;
    [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)toggled:(UISwitch *)toggle {
    NSString *ident = _entries[(NSUInteger)toggle.tag][SGNavbarID];
    if (toggle.on) [_split addObject:ident];
    else [_split removeObject:ident];
    SGSetNavbarSplit(_split.allObjects);
    SGRefreshTabBar();
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:toggle.tag inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

@end

typedef NS_ENUM(NSInteger, SGNavbarSection) {
    SGNavbarSectionSwitch,
    SGNavbarSectionMiniPlayer,   // the link to the now playing bar's page, drawn by SGModPage
    SGNavbarSectionTabs,
    SGNavbarSectionAdd,
    SGNavbarSectionSplit,   // Split tabs, Start page, Double tap and hold
    SGNavbarSectionReset,
    SGNavbarSectionCount,
};

// The tabs, in the order the bar shows them: drag to reorder, tap to show or hide, swipe a tab of
// your own away. Spotify's own tabs can only be hidden, never removed. Mod Settings and the welcome
// tour show the same editor.
@interface SGNavbarPage : SGModPage
@end

@implementation SGNavbarPage {
    NSMutableArray<NSMutableDictionary *> *_entries;
}

// SGModPage keeps the Mini player row, and an empty section for each one this page draws itself.
- (instancetype)init {
    SGModSection *miniPlayer = SGSection(nil, @[
        SGFormerly(SGIndexedPageRow(@"Mini player", ^UIViewController *{ return SGNowPlayingBarSettingsPage(); }), @"Now playing bar"),
    ]);
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];
    for (NSInteger i = 0; i < SGNavbarSectionCount; i++)
        [sections addObject:i == SGNavbarSectionMiniPlayer ? miniPlayer : SGSection(nil, @[])];
    return [super initWithTitle:@"Tab bar & mini player" intro:nil sections:sections footer:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.allowsSelectionDuringEditing = YES;
    self.tableView.editing = YES;
    _entries = navbarEntries();
}

- (void)reload {
    _entries = navbarEntries();
    [self.tableView reloadData];
}

// Start page, pushed from here, changes what its row says.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    if (section == SGNavbarSectionMiniPlayer) return [super tableView:table viewForFooterInSection:section];
    return section == SGNavbarSectionTabs ? SGSectionFooter(table, SGL(@"Drag to reorder, tap to show or hide.")) : nil;
}

- (void)save {
    SGSetNavbarLayout(_entries);
    // A split tab swiped away leaves the split list with it.
    NSArray *idents = [_entries valueForKey:SGNavbarID];
    SGSetNavbarSplit([SGNavbarSplit() filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", idents]]);
    SGRefreshTabBar();
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (section == SGNavbarSectionMiniPlayer) return [super tableView:table numberOfRowsInSection:section];
    if (section == SGNavbarSectionSplit) return 3;
    return section == SGNavbarSectionTabs ? (NSInteger)_entries.count : 1;
}

- (NSString *)headerFor:(NSInteger)section {
    return section == SGNavbarSectionTabs ? @"Tabs" : nil;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    if (section == SGNavbarSectionMiniPlayer) return [super tableView:table viewForHeaderInSection:section];
    NSString *title = [self headerFor:section];
    return title ? SGSectionHeader(table, title) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    if (section == SGNavbarSectionMiniPlayer) return [super tableView:table heightForHeaderInSection:section];
    if ([self headerFor:section]) return SGSectionHeaderHeight();
    return [self tableView:table numberOfRowsInSection:section] ? SGSectionGap : CGFLOAT_MIN;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    if (section == SGNavbarSectionMiniPlayer) return [super tableView:table heightForFooterInSection:section];
    return section == SGNavbarSectionTabs ? SGSectionFooterHeight(table, SGL(@"Drag to reorder, tap to show or hide.")) : CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == SGNavbarSectionMiniPlayer) return [super tableView:table cellForRowAtIndexPath:path];
    UITableViewCell *cell = SGDequeueCell(table, @"navbar");
    switch (path.section) {
        case SGNavbarSectionSwitch: {
            SGFillCell(cell, SGL(@"Custom tab bar"), nil, nil, nil);
            UISwitch *toggle = [UISwitch new];
            toggle.onTintColor = SGAccentFill();
            toggle.on = SGEnabled(SGKeyNavbar);
            [toggle addTarget:self action:@selector(customToggled:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            break;
        }
        case SGNavbarSectionTabs: {
            NSDictionary *entry = _entries[(NSUInteger)path.row];
            BOOL hidden = [entry[SGNavbarHidden] boolValue];
            NSString *uri = entry[SGNavbarURI];
            SGFillCell(cell, entry[SGNavbarTitle], hidden ? SGL(@"Hidden") : (uri ?: SGL(@"Spotify's own tab")),
                     hidden ? SGGrey() : nil, hidden ? @"eye.slash" : @"eye");
            // The eye is wider than the other rows' symbols.
            UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
            content.imageProperties.reservedLayoutSize = CGSizeMake(26, 0);
            content.imageToTextPadding = 12;
            cell.contentConfiguration = content;
            SGSeparatorFrom(cell, 16 + 26 + 12);
            break;
        }
        case SGNavbarSectionAdd:
            SGFillCell(cell, SGL(@"Add a tab"), nil, SGAccentMark(), nil);
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            break;
        case SGNavbarSectionSplit:
            if (path.row == 1) SGFillCell(cell, SGL(@"Start page"), nil, nil, nil);
            else if (path.row == 2) SGFillCell(cell, SGL(@"Double tap and hold"), SGL(@"On the tabs and the mini player"), nil, nil);
            else SGFillCell(cell, SGL(@"Split tabs"), SGL(@"Place chosen tabs apart on the right"), nil, nil);
            if (path.row == 1) {
                __weak typeof(self) weakSelf = self;
                SGEndWithStartPageMenu(cell, SGNavbarShownTabs(), ^{ [weakSelf.tableView reloadData]; });
                break;
            }
            cell.accessoryView = SGChevronView();
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            break;
        default:
            SGFillCell(cell, SGL(@"Use Spotify's tabs"), nil, SGRed(), nil);
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            break;
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path {
    return path.section == SGNavbarSectionTabs;
}

- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    return path.section == SGNavbarSectionTabs;
}

// Spotify's own tabs stay on the list to be switched back on; only the mod's own can go.
- (UITableViewCellEditingStyle)tableView:(UITableView *)table editingStyleForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section != SGNavbarSectionTabs) return UITableViewCellEditingStyleNone;
    return _entries[(NSUInteger)path.row][SGNavbarURI] ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}

// Room at the left only for the minus of a tab that can go.
- (BOOL)tableView:(UITableView *)table shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)path {
    return [self tableView:table editingStyleForRowAtIndexPath:path] == UITableViewCellEditingStyleDelete;
}

- (NSIndexPath *)tableView:(UITableView *)table targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    return to.section == SGNavbarSectionTabs ? to : from;
}

- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSMutableDictionary *entry = _entries[(NSUInteger)from.row];
    [_entries removeObjectAtIndex:(NSUInteger)from.row];
    [_entries insertObject:entry atIndex:(NSUInteger)to.row];
    [self save];
}

- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (style != UITableViewCellEditingStyleDelete) return;
    [_entries removeObjectAtIndex:(NSUInteger)path.row];
    [self save];
    [table deleteRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == SGNavbarSectionMiniPlayer) {
        [super tableView:table didSelectRowAtIndexPath:path];
        return;
    }
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section == SGNavbarSectionTabs) {
        NSMutableDictionary *entry = _entries[(NSUInteger)path.row];
        entry[SGNavbarHidden] = [entry[SGNavbarHidden] boolValue] ? nil : @YES;
        [self save];
        [table reloadRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationNone];
    } else if (path.section == SGNavbarSectionAdd) {
        __weak typeof(self) weakSelf = self;
        SGPresentAddTabSheet(self, tabPresets(), ^(NSDictionary *tab) {
            appendTab(tab);
            [weakSelf reload];
        });
    } else if (path.section == SGNavbarSectionSplit) {
        if (path.row == 1) return;
        [self.navigationController pushViewController:path.row == 0 ? [SGSplitTabsPage new]
                : SGTapActionsSettingsPage(SGNavbarShownTabs(), ^{ SGRefreshTabBar(); }) animated:YES];
    } else if (path.section == SGNavbarSectionReset) {
        [self reset];
    }
}

- (void)customToggled:(UISwitch *)toggle {
    SGSetEnabled(SGKeyNavbar, toggle.on);
    SGRefreshTabBar();
}

- (void)reset {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Use Spotify's tabs")
                                                                  message:SGL(@"Every tab of Spotify's comes back where Spotify put it, the tabs you added go, and no tab is split apart.")
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Reset") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        SGSetNavbarLayout(@[]);
        SGSetNavbarSplit(@[]);
        SGRefreshTabBar();
        self->_entries = navbarEntries();
        [self.tableView reloadData];
    }]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

@end

UIViewController *SGNavbarSettingsPage(void) {
    return [SGNavbarPage new];
}
