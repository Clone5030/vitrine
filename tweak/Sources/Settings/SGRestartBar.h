// The glass bar that floats over the bottom of every settings page while a setting differs from the one Spotify runs
// with: how many (SGRestartCount), and a button that offers the restart. One bar for each navigation controller, over its
// pages, so it stays put while they are pushed and popped. A sheet with a stack of its own has none.
#import <UIKit/UIKit.h>

// A settings page appears, or leaves for a page that is not one.
void SGShowRestartBar(UIViewController *page, BOOL shown);
// Whether `page` keeps the bar away, as the main page does while its search field is in the bar's place.
void SGHideRestartBar(UIViewController *page, BOOL hidden);
// How much of `table` the bar takes above the player and tab bars, 0 while it is not over it.
CGFloat SGRestartBarRoom(UITableView *table);
// Puts the bar above those bars, which take `bottom` of `table` over its safe area, at once.
void SGPlaceRestartBar(UITableView *table, CGFloat bottom);
// The same as the player moves, inside the player's animation (SGPlayerBarMoved).
void SGRestartBarFollowPlayer(void);
