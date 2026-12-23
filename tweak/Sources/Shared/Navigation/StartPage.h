// The tab Spotify starts on, in place of Home. It is read once at launch, and counts only for the first page of a
// launch: Spotify coming back from the background stays where it was, and a launch with a page of its own (a link, a
// notification, a widget, a Siri or Home Screen shortcut, Handoff) keeps that page.
#import <UIKit/UIKit.h>

// The identity of the tab (BarTabs.h). Unset is Home, which is Spotify's own start.
#define SGKeyStartPage @"spotifyglass.startPage"

// Whether this launch still has a tab to open: NO from the start with Home picked, and for good once it was opened or
// the launch turned out to have a page of its own.
extern BOOL SGStartPagePending;
// While it is pending, asked by each look's Navbar.x after it placed its tabs.
void SGStartPageTabsPlaced(void);
// Run right after the tab was tapped, for a bar that knows the open tab from its own taps only (TabBarLegacy.x).
extern void (^SGStartPageOpened)(void);

// The name of the tab picked among those the bar shows, Home's when that tab is not there any more, and the page to
// pick it on.
NSString *SGStartPageName(NSArray<NSDictionary *> *shown);
UIViewController *SGStartPageSettingsPage(NSArray<NSDictionary *> *shown);
