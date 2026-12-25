// The Start page menu on the Tab bar page: the tabs the bar shows, a checkmark against the one Spotify starts on.
#import "Core/SGCore.h"
#import "BarTabs.h"
#import "Settings/SGPageStyle.h"
#import "StartPage.h"

static NSString *const kHome = @"tab:home";

// Home when nothing is picked, and when the tab picked is not among them any more: that is where Spotify then starts.
static NSString *pickedAmong(NSArray<NSDictionary *> *tabs) {
    NSString *picked = SGString(SGKeyStartPage);
    for (NSDictionary *tab in tabs) if ([tab[SGBarTabKeyID] isEqual:picked]) return picked;
    return kHome;
}

void SGEndWithStartPageMenu(UITableViewCell *cell, NSArray<NSDictionary *> *shown, void (^picked)(void)) {
    NSMutableArray<NSDictionary *> *tabs = [SGBarTabsWithPage(shown) mutableCopy];
    // Hidden on the bar, and still Spotify's start.
    if (![[tabs valueForKey:SGBarTabKeyID] containsObject:kHome]) {
        [tabs insertObject:@{SGBarTabKeyID: kHome, SGBarTabKeyTitle: SGL(@"Home")} atIndex:0];
    }
    NSString *current = pickedAmong(tabs), *name = nil;
    NSMutableArray<UIAction *> *items = [NSMutableArray array];
    for (NSDictionary *tab in tabs) {
        NSString *ident = tab[SGBarTabKeyID];
        UIAction *item = [UIAction actionWithTitle:tab[SGBarTabKeyTitle] image:nil identifier:nil handler:^(UIAction *action) {
            [NSUserDefaults.standardUserDefaults setObject:[ident isEqualToString:kHome] ? nil : ident forKey:SGKeyStartPage];
            SGPrefsChanged();
            picked();
        }];
        if ([ident isEqualToString:current]) {
            item.state = UIMenuElementStateOn;
            name = tab[SGBarTabKeyTitle];
        }
        [items addObject:item];
    }
    UIButton *menu = SGMenuButton(SGL(@"Start page"), name, YES, items);
    SGEndWithMenu(cell, SGWithInfo(menu, ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Start page")
            message:SGL(@"The tab Spotify opens on the next time it starts. A link, a notification, a widget or a shortcut still opens its own page. If you hide or remove the tab, Spotify starts on Home.")
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    }), name);
}
