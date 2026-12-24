// The tabs on the bar by their identity, whichever look composes it: one of Spotify's (StockTabs.h) or the id of a tab
// the user added. Main thread only.
#import <UIKit/UIKit.h>

// Said by each look's Navbar.x for every item of the row on each of its passes.
void SGBarTabPlaced(NSString *ident, UIView *item);
UIView *SGBarTab(NSString *ident);      // nil when it is not on the row; it can be hidden
NSString *SGBarTabID(UIView *item);     // nil for a view that is no item of the row
// Set by a look whose bar is the system's own (an iPhone Duo's), which has no items to find or tap: opens the tab as a tap
// does. NO when it is not on the bar.
extern BOOL (^SGBarTabOpen)(NSString *ident);

// A tab as a settings page lists it, with the name and the link: what a look gives for the tabs its bar shows. The
// keys are those of both looks' saved lists.
extern NSString *const SGBarTabKeyID;
extern NSString *const SGBarTabKeyTitle;
extern NSString *const SGBarTabKeyURI;   // a tab the user added only
// The tabs of `shown` that have a page: neither Create, Premium nor a link that opens over the page.
NSArray<NSDictionary *> *SGBarTabsWithPage(NSArray<NSDictionary *> *shown);
