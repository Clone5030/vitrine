// The saved composition of the bar, as NSUserDefaults property lists.
#import "Core/SGPrefs.h"
#import "Navbar.h"
#import "Shared/Navigation/StockTabs.h"

NSString *const SGNavbarID = @"id";
NSString *const SGNavbarTitle = @"title";
NSString *const SGNavbarURI = @"uri";
NSString *const SGNavbarIcon = @"icon";
NSString *const SGNavbarIconSet = @"iconSet";
NSString *const SGNavbarHidden = @"hidden";

static NSString *const kNavbarLayout = @"spotifyglass.navbar.layout";
static NSString *const kNavbarStock = @"spotifyglass.navbar.stock";
static NSString *const kNavbarSplit = @"spotifyglass.navbar.split";

// A stored list can come from a settings file made by hand, so what it holds is checked here.
static NSArray *listOfKind(NSString *key, Class kind) {
    NSArray *list = SGArray(key);
    for (id item in list) if (![item isKindOfClass:kind]) return @[];
    return list ?: @[];
}

// The entries of a list, without those that hold a value of another kind than Navbar.h gives.
static NSArray<NSDictionary *> *entriesIn(NSString *key) {
    NSArray<NSString *> *strings = @[SGNavbarID, SGNavbarTitle, SGNavbarURI, SGNavbarIcon, SGNavbarIconSet];
    return [listOfKind(key, NSDictionary.class) filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *entry, NSDictionary *bindings) {
        for (NSString *name in strings) if (entry[name] && ![entry[name] isKindOfClass:NSString.class]) return NO;
        return entry[SGNavbarID] && (!entry[SGNavbarHidden] || [entry[SGNavbarHidden] isKindOfClass:NSNumber.class]);
    }]];
}

NSArray<NSDictionary *> *SGNavbarLayout(void) {
    return entriesIn(kNavbarLayout);
}

void SGSetNavbarLayout(NSArray<NSDictionary *> *layout) {
    [NSUserDefaults.standardUserDefaults setObject:layout ?: @[] forKey:kNavbarLayout];
    SGPrefsChanged();
}

NSArray<NSString *> *SGNavbarSplit(void) {
    return listOfKind(kNavbarSplit, NSString.class);
}

void SGSetNavbarSplit(NSArray<NSString *> *split) {
    [NSUserDefaults.standardUserDefaults setObject:split ?: @[] forKey:kNavbarSplit];
    SGPrefsChanged();
}

void SGMigrateNavbarNames(void) {
    NSArray *layout = SGStockTabsByID(SGNavbarLayout()), *split = SGStockTabsByID(SGNavbarSplit());
    if (![layout isEqualToArray:SGNavbarLayout()]) SGSetNavbarLayout(layout);
    if (![split isEqualToArray:SGNavbarSplit()]) SGSetNavbarSplit(split);
}

NSArray<NSString *> *SGNavbarStock(void) {
    return listOfKind(kNavbarStock, NSString.class);
}

void SGSetNavbarStock(NSArray<NSString *> *stock) {
    [NSUserDefaults.standardUserDefaults setObject:stock ?: @[] forKey:kNavbarStock];
    SGPrefsChanged();
}
