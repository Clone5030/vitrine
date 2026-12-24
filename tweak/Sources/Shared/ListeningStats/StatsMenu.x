// Your plays, at the foot of the ⋯ menu of a song, an album or an artist under either look: a sheet with all there is on record
// of it (SGOnePage.m). Off until it is switched on, so Spotify's menus are no longer than they were.
//
// The row stands in the foot of the menu's table (Core/SGMenuFooter.h). What the menu is for comes from its rows
// (Shared/ArtistBlock/SheetSong.swift), and the names, by which the log is searched, from its heading.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Core/SGMenuFooter.h"
#import "Shared/ArtistBlock/ArtistBlock.h"
#import "Shared/Player/SpeedPitch.h"
#import "ListeningStats.h"
#import "StatsPages.h"

static char kRowKey, kDecidedKey;

@interface SGStatsMenuRow : SGSheetMenuRow
@property (nonatomic) SGStatKind kind;
@property (nonatomic, copy) NSString *uri, *name, *artist;
@property (nonatomic, weak) UIViewController *menu;
@end

@implementation SGStatsMenuRow

- (void)picked {
    UIViewController *page = SGListeningOnePage(self.kind, self.uri, self.name, self.artist);
    // A sheet, as the menu can be the player's, which has no stack of pages.
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
    __weak UINavigationController *weakNav = nav;
    page.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
        primaryAction:[UIAction actionWithHandler:^(UIAction *action) { [weakNav dismissViewControllerAnimated:YES completion:nil]; }]];
    void (^open)(void) = ^{ SGPresentAfterMenu(nav); };
    UIViewController *menu = self.menu;
    if (menu.presentingViewController) [menu dismissViewControllerAnimated:YES completion:open];
    else open();
}

@end

static SGStatsMenuRow *rowFor(UIViewController *menu) {
    NSDictionary *song = SGMenuSong(menu);
    NSString *uri = song[SGArtistURI] ?: SGMenuCollection(menu);
    NSArray<NSString *> *heading = song ? nil : SGMenuHeading(menu);
    NSString *name = song ? song[SGArtistName] : heading.firstObject;
    if (!uri || !name.length) return nil;
    SGStatsMenuRow *row = [[SGStatsMenuRow alloc] initWithIdentifier:@"spotifyglass.statsMenu"];
    row.kind = song ? SGStatTrack : [uri hasPrefix:@"spotify:album:"] ? SGStatAlbum : SGStatArtist;
    row.uri = uri;
    row.name = name;
    if (row.kind != SGStatArtist) row.artist = song ? song[SGSongArtist] : heading.count > 1 ? heading[1] : @"";
    row.menu = menu;
    [row showTitle:SGL(@"Your plays") symbol:@"chart.bar"];
    [row addTarget:row action:@selector(picked) forControlEvents:UIControlEventTouchUpInside];
    return row;
}

void SGStatsMenuInstall(UIViewController *menu) {
    if (!SGHidden(SGKeyStatsMenu) || [objc_getAssociatedObject(menu, &kDecidedKey) isEqual:@NO]) return;
    UITableView *table = (UITableView *)SGFirstView(menu.viewIfLoaded, ^BOOL(UIView *view) { return [view isKindOfClass:UITableView.class]; });
    if (table.bounds.size.width <= 0) return;
    SGStatsMenuRow *row = objc_getAssociatedObject(menu, &kRowKey);
    if (row) {
        SGMenuFooterPlace(table, row);
        return;
    }
    // The rows say what the menu is for, and come in one go once Spotify's factories have answered.
    NSInteger rows = 0;
    for (NSInteger section = 0; section < table.numberOfSections; section++) rows += [table numberOfRowsInSection:section];
    if (!rows) return;
    // Speed and pitch takes the player's header, or the footer when Spotify has a header there: it goes first.
    if (SGPlayerMenuIsPlayers(menu) && !SGPlayerMenuReplaced(menu) && !SGClassStartsWith(table.tableHeaderView.class, @"SG")) return;
    row = rowFor(menu);
    // Kept first: placing it lays the menu out, which comes back here.
    objc_setAssociatedObject(menu, &kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL offered = row && SGMenuFooterPlace(table, row);
    objc_setAssociatedObject(menu, &kDecidedKey, @(offered), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGLog(@"stats menu: %@", offered ? @[@"a song", @"an artist", @"an album"][(NSUInteger)row.kind] : row ? @"the menu's footer is taken" : @"nothing in it to count");
}

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewDidLayoutSubviews {
    %orig;
    SGStatsMenuInstall((UIViewController *)self);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController"]);
}
