// The saved composition of the redesign's bar, as NSUserDefaults property lists, apart from the native look's.
#import "Core/SGPrefs.h"
#import "Navbar.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Navigation/StockTabs.h"

NSString *const SGRNavbarID = @"id";
NSString *const SGRNavbarTitle = @"title";
NSString *const SGRNavbarURI = @"uri";
NSString *const SGRNavbarIcon = @"icon";
NSString *const SGRNavbarIconSet = @"iconSet";
NSString *const SGRNavbarHidden = @"hidden";
NSString *const SGRNavbarCustomTitle = @"customTitle";

static NSString *const kNavbarLayout = @"spotifyglass.redesign.navbar.layout";
static NSString *const kNavbarStock = @"spotifyglass.redesign.navbar.stock";
static NSString *const kNavbarSplit = @"spotifyglass.redesign.navbar.apart";
static NSString *const kNavbarSplitWas = @"spotifyglass.redesign.navbar.split";

// A stored list can come from a settings file made by hand, so what it holds is checked here.
static NSArray *listOfKind(NSString *key, Class kind) {
    NSArray *list = [NSUserDefaults.standardUserDefaults arrayForKey:key];
    for (id item in list) if (![item isKindOfClass:kind]) return @[];
    return list ?: @[];
}

// The entries of a list, without those that hold a value of another kind than Navbar.h gives.
static NSArray<NSDictionary *> *entriesIn(NSString *key) {
    NSArray<NSString *> *strings = @[SGRNavbarID, SGRNavbarTitle, SGRNavbarURI, SGRNavbarIcon, SGRNavbarCustomTitle, SGRNavbarIconSet];
    return [listOfKind(key, NSDictionary.class) filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *entry, NSDictionary *bindings) {
        for (NSString *name in strings) if (entry[name] && ![entry[name] isKindOfClass:NSString.class]) return NO;
        return entry[SGRNavbarID] && (!entry[SGRNavbarHidden] || [entry[SGRNavbarHidden] isKindOfClass:NSNumber.class]);
    }]];
}

NSArray<NSDictionary *> *SGRNavbarLayout(void) {
    return entriesIn(kNavbarLayout);
}

// Kept between calls because the bar asks on every layout pass; main thread only. A reset or import restarts Spotify.
static NSArray<NSDictionary *> *ownedStock;

void SGRSetNavbarLayout(NSArray<NSDictionary *> *layout) {
    [NSUserDefaults.standardUserDefaults setObject:layout ?: @[] forKey:kNavbarLayout];
    ownedStock = nil;
}

NSArray<NSDictionary *> *SGRNavbarOwnedStock(void) {
    if (!ownedStock) {
        NSMutableArray<NSDictionary *> *owned = [NSMutableArray array];
        for (NSDictionary *entry in SGRNavbarLayout()) {
            if (!entry[SGRNavbarURI] && (entry[SGRNavbarCustomTitle] || entry[SGRNavbarIcon])) [owned addObject:entry];
        }
        ownedStock = owned;
    }
    return ownedStock;
}

// A tab of the mod's own leaves the bar's list with its entry; one of Spotify's is named by its identity. The bar's order
// is kept: it was the order on the right. A hidden tab was shown nowhere, set apart or not, and stays where it is,
// hidden: the split list shows whatever is on it, so the bar looks as it did.
void SGRMigrateNavbarSplit(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    if (![store objectForKey:kNavbarSplitWas]) return;
    if ([store objectForKey:kNavbarSplit]) {
        [store removeObjectForKey:kNavbarSplitWas];
        return;
    }
    NSMutableOrderedSet<NSString *> *split = [NSMutableOrderedSet orderedSetWithArray:listOfKind(kNavbarSplitWas, NSString.class)];
    NSMutableArray<NSDictionary *> *layout = [NSMutableArray array], *apart = [NSMutableArray array];
    for (NSDictionary *entry in SGRNavbarLayout()) {
        NSString *ident = entry[SGRNavbarID];
        BOOL listed = [ident isKindOfClass:NSString.class] && [split containsObject:ident];
        if (listed) [split removeObject:ident];
        if (!listed || [entry[SGRNavbarHidden] boolValue]) {
            [layout addObject:entry];
            continue;
        }
        if (entry[SGRNavbarURI]) [apart addObject:entry];
        else {
            [layout addObject:entry];
            [apart addObject:@{SGRNavbarID: ident, SGRNavbarTitle: entry[SGRNavbarTitle] ?: ident}];
        }
    }
    // Spotify's tabs the bar's list never named stood where Spotify put them: in Spotify's order, not the old list's,
    // which was saved from a set and so in none.
    NSArray<NSString *> *stock = SGRNavbarStock();
    NSArray<NSString *> *rest = [split.array sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSUInteger ia = [stock indexOfObject:a], ib = [stock indexOfObject:b];
        return ia < ib ? NSOrderedAscending : ia > ib ? NSOrderedDescending : NSOrderedSame;
    }];
    for (NSString *ident in rest) [apart addObject:@{SGRNavbarID: ident, SGRNavbarTitle: ident}];
    SGRSetNavbarLayout(layout);
    SGRSetNavbarSplit(apart);
    [store removeObjectForKey:kNavbarSplitWas];
}

void SGRMigrateNavbarNames(void) {
    NSArray *layout = SGStockTabsByID(SGRNavbarLayout()), *split = SGStockTabsByID(SGRNavbarSplit());
    if (![layout isEqualToArray:SGRNavbarLayout()]) SGRSetNavbarLayout(layout);
    if (![split isEqualToArray:SGRNavbarSplit()]) SGRSetNavbarSplit(split);
}

NSString *SGRNavbarShownTitle(NSDictionary *entry) {
    // The capsule bar keeps Spotify's names, so a name left from the glass bar is not shown for it.
    return (SGRLegacyTabBarOn() ? nil : entry[SGRNavbarCustomTitle])
        ?: (entry[SGRNavbarURI] ? entry[SGRNavbarTitle] : SGStockTabTitle(entry[SGRNavbarID]));
}

NSDictionary *SGRNavbarStockEntry(NSString *ident) {
    if (!SGEnabled(SGRKeyNavbar)) return nil;
    for (NSDictionary *entry in SGRNavbarLayout()) if (!entry[SGRNavbarURI] && [entry[SGRNavbarID] isEqual:ident]) return entry;
    return nil;
}

NSArray<NSDictionary *> *SGRNavbarSplit(void) {
    return entriesIn(kNavbarSplit);
}

BOOL SGRNavbarSplitsOne(void) {
    return SGRLegacyTabBarOn() || SGRSystemTabBarOn();
}

// Below iOS 26 the capsule bar has one round button for the split tab, so it shows the last one set apart, and so does
// the system's bar on an iPhone Duo. Only the bar reads it this way: the Split tabs page reads and writes the whole list,
// so an edit below iOS 26 keeps the rest for iOS 26.
NSArray<NSDictionary *> *SGRNavbarSplitShown(void) {
    NSArray<NSDictionary *> *split = SGRNavbarSplit();
    if (split.count > 1 && SGRNavbarSplitsOne()) return @[split.lastObject];
    return split;
}

void SGRSetNavbarSplit(NSArray<NSDictionary *> *split) {
    [NSUserDefaults.standardUserDefaults setObject:split ?: @[] forKey:kNavbarSplit];
}

NSArray<NSString *> *SGRNavbarStock(void) {
    return listOfKind(kNavbarStock, NSString.class);
}

void SGRSetNavbarStock(NSArray<NSString *> *stock) {
    [NSUserDefaults.standardUserDefaults setObject:stock ?: @[] forKey:kNavbarStock];
}

NSURL *SGRNavbarTabURL(NSString *uri) {
    NSURL *url = SGSpotifyURIFromText(uri);
    if ([url.absoluteString isEqualToString:@"spotify:collection:playlists"]) return [NSURL URLWithString:@"spotify:playlists"];
    return url;
}
