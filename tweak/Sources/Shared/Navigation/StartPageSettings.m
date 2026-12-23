// The Start page list on the Tab bar page: the tabs the bar shows, a checkmark against the one Spotify starts on.
#import "Core/SGCore.h"
#import "BarTabs.h"
#import "Settings/SGModPage.h"
#import "StartPage.h"

static NSString *const kHome = @"tab:home";

// Home when nothing is picked, and when the tab picked is not among them any more: that is where Spotify then starts.
static NSString *pickedAmong(NSArray<NSDictionary *> *tabs) {
    NSString *picked = SGString(SGKeyStartPage);
    for (NSDictionary *tab in tabs) if ([tab[SGBarTabKeyID] isEqual:picked]) return picked;
    return kHome;
}

NSString *SGStartPageName(NSArray<NSDictionary *> *shown) {
    NSArray<NSDictionary *> *tabs = SGBarTabsWithPage(shown);
    NSString *picked = pickedAmong(tabs);
    for (NSDictionary *tab in tabs) if ([tab[SGBarTabKeyID] isEqual:picked]) return tab[SGBarTabKeyTitle];
    return SGL(@"Home");   // hidden on the bar, and still Spotify's start
}

UIViewController *SGStartPageSettingsPage(NSArray<NSDictionary *> *shown) {
    NSMutableArray<NSDictionary *> *tabs = [SGBarTabsWithPage(shown) mutableCopy];
    if (![[tabs valueForKey:SGBarTabKeyID] containsObject:kHome]) {
        [tabs insertObject:@{SGBarTabKeyID: kHome, SGBarTabKeyTitle: SGL(@"Home")} atIndex:0];
    }
    __block __weak SGModPage *page;
    NSMutableArray<SGModRow *> *rows = [NSMutableArray array];
    for (NSDictionary *tab in tabs) {
        NSString *ident = tab[SGBarTabKeyID];
        SGModRow *row = SGActionRow(tab[SGBarTabKeyTitle], nil, ^{
            [NSUserDefaults.standardUserDefaults setObject:[ident isEqualToString:kHome] ? nil : ident forKey:SGKeyStartPage];
            SGPrefsChanged();
            [page.tableView reloadData];
        });
        row.checked = ^BOOL { return [pickedAmong(tabs) isEqualToString:ident]; };
        [rows addObject:row];
    }
    SGModPage *made = [[SGModPage alloc] initWithTitle:@"Start page" intro:nil sections:@[
        SGNotedSection(nil, rows, @"The tab Spotify opens on the next time it starts. A link, a notification, a widget or a shortcut still opens its own page. If you hide or remove the tab, Spotify starts on Home."),
    ] footer:nil];
    page = made;
    return made;
}
