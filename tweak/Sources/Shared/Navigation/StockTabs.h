// Which of Spotify's own tabs a tab is, whatever language Spotify runs in. The item on the bar says it only by the
// name under its icon, and its accessibility identifier is built from that name too. So the name is looked up in
// Spotify's own string tables, where it stands under the same key in every language: "Start", "ホーム" and
// "Home" are all tab:home. Both looks keep their lists of tabs by this identity. Main thread only.
#import <Foundation/Foundation.h>

// The tab with this name in any language: tab:home, tab:search, tab:collection (Your Library), tab:create or
// tab:upsell (Premium), or the name itself when no table has it. An identity gives itself.
NSString *SGStockTabID(NSString *name);
// The same for the name on the bar now, which the settings then show for the tab.
NSString *SGStockTabOnBar(NSString *name);
// The name on the bar of the tab with this identity.
NSString *SGStockTabTitle(NSString *ident);
// A stored list of tabs from when Spotify's were kept by their name, with the identities in their place: entries
// (dictionaries with an id, and a uri for a tab of the mod's own) or the ids alone. A list with nothing to change
// comes back equal.
NSArray *SGStockTabsByID(NSArray *list);
// One of Spotify's string tables: "KEYS", "INDEX" or a language's, as StockTabs.m describes them.
id SGSpotifyStrings(NSString *name);
// What Spotify writes for one of its English texts in the language it runs in, the English one included: every string
// that is exactly `english` in its English table, as this language has it.
NSSet<NSString *> *SGSpotifyWords(NSString *english);
// Whether `shown` is one of those. For a control that nothing but its words tells apart.
BOOL SGSpotifySays(NSString *shown, NSString *english);
