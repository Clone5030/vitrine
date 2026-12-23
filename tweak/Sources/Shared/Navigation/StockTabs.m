// The tables are SPTStrings.bundle's data assets: _i18n.KEYS, every string's key, _i18n.INDEX, the languages, and
// _i18n.<language>, that language's strings in the order of the keys. Read on 9.1.78, 9.1.88, 9.1.90, 9.2.2, 9.2.4,
// 9.2.6 and 9.2.10: 74 languages, and no name that is one tab in one language and another tab in the next.
#import <UIKit/UIKit.h>
#import "Core/SGLog.h"
#import "StockTabs.h"

static NSString *const kNames = @"spotifyglass.tabNames";   // name -> identity, so the tables are read once per language
static NSString *const kPrefix = @"tab:";

id SGSpotifyStrings(NSString *name) {
    static NSBundle *bundle;
    if (!bundle) bundle = [NSBundle bundleWithURL:[NSBundle.mainBundle URLForResource:@"SPTStrings" withExtension:@"bundle"] ?: [NSURL fileURLWithPath:@"/"]];
    NSData *data = [[NSDataAsset alloc] initWithName:[@"_i18n." stringByAppendingString:name] bundle:bundle].data;
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

// Where the tabs' names stand in a table: "NavigationUI_TabBarItemsImpl:sNavTitleHome" and its like.
static NSDictionary<NSNumber *, NSString *> *tabPlaces(void) {
    NSArray<NSString *> *keys = SGSpotifyStrings(@"KEYS");
    if (![keys isKindOfClass:NSArray.class]) return nil;
    NSMutableDictionary *places = [NSMutableDictionary dictionary];
    [keys enumerateObjectsUsingBlock:^(NSString *key, NSUInteger i, BOOL *stop) {
        NSRange title = [key rangeOfString:@":sNavTitle"];
        if (!title.length || ![key containsString:@"_TabBarItem"]) return;
        NSString *tab = [key substringFromIndex:NSMaxRange(title)].lowercaseString;
        if ([tab hasPrefix:@"upsell"]) tab = @"upsell";          // one tab, with a name per offer
        if ([tab isEqualToString:@"library"]) tab = @"collection"; // 9.2's second name for Your Library
        places[@(i)] = [kPrefix stringByAppendingString:tab];
    }];
    return places.count ? places : nil;
}

static NSMutableDictionary<NSString *, NSString *> *sg_titles;

static NSMutableDictionary<NSString *, NSString *> *names(void) {
    static NSMutableDictionary *names;
    if (!names) names = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kNames] mutableCopy] ?: [NSMutableDictionary dictionary];
    return names;
}

// All the tabs' names in a language that has this one: the bar asks for the rest of them next.
static BOOL learn(NSString *language, NSString *name, NSDictionary<NSNumber *, NSString *> *places) {
    NSArray *strings = SGSpotifyStrings(language);
    if (![strings isKindOfClass:NSArray.class]) return NO;
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    for (NSNumber *place in places) {
        NSUInteger i = place.unsignedIntegerValue;
        if (i < strings.count && [strings[i] isKindOfClass:NSString.class]) found[strings[i]] = places[place];
    }
    if (!found[name]) return NO;
    [names() addEntriesFromDictionary:found];
    return YES;
}

NSString *SGStockTabID(NSString *name) {
    if (!name.length || [name hasPrefix:kPrefix]) return name;
    NSString *known = names()[name];
    if (known) return known;
    CFTimeInterval start = CACurrentMediaTime();
    NSDictionary *places = tabPlaces(), *index = places ? SGSpotifyStrings(@"INDEX") : nil;
    // Spotify's language first: the others are read only for a name stored under another one.
    BOOL found = places && learn(NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en", name, places);
    if (!found && [index isKindOfClass:NSDictionary.class]) for (NSString *language in index) {
        @autoreleasepool { found = learn(language, name, places); }
        if (found) break;
    }
    if (!found) names()[name] = name;
    // shortcut: a name the tables do not have stays its own identity for good, forget the unfound ones when Spotify's
    // version changes if it ever ships a tab outside its tables.
    if (places) [NSUserDefaults.standardUserDefaults setObject:names() forKey:kNames];
    SGLog(@"navbar: %@ is %@, %.0f ms", name, found ? names()[name] : places ? @"no tab's name" : @"not looked up, no string tables", (CACurrentMediaTime() - start) * 1000);
    return names()[name];
}

NSString *SGStockTabOnBar(NSString *name) {
    NSString *ident = SGStockTabID(name);
    if (!sg_titles) sg_titles = [NSMutableDictionary dictionary];
    if (ident) sg_titles[ident] = name;
    return ident;
}

NSString *SGStockTabTitle(NSString *ident) {
    return sg_titles[ident] ?: [names() allKeysForObject:ident].firstObject ?: ident;
}

NSArray *SGStockTabsByID(NSArray *list) {
    NSMutableArray *now = [NSMutableArray array];
    for (id item in list) {
        if ([item isKindOfClass:NSString.class]) {
            // A UUID is a tab of the mod's own.
            [now addObject:[[NSUUID alloc] initWithUUIDString:item] ? item : SGStockTabID(item)];
        } else if ([item isKindOfClass:NSDictionary.class] && !item[@"uri"] && [item[@"id"] isKindOfClass:NSString.class]) {
            NSMutableDictionary *entry = [item mutableCopy];
            entry[@"id"] = SGStockTabID(item[@"id"]);
            [now addObject:entry];
        } else [now addObject:item];
    }
    return now;
}
