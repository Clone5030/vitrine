// The name of a playlist, album or artist in the bar over its page, once the page's own title is under that bar:
//
//   [Back]        name        [ ⋯ ]    level with the pinned buttons, between them
//   the page's color, clear from 44pt under them, so the songs go away beneath the name
//
// Both follow the place of the page's title and nothing else, so they come and go with the finger, however slow it is
// or how often it turns back. The page's title itself is never faded for it. Spotify's own bar shows its name by a
// clock of its own, from a fixed height; its label is masked while this one stands in.
//
// iOS 26 on. Below it the pages have their own glass bar (Playlist/PlaylistBar.x) and nothing here runs.
//
// Ownership: the page's. Threading: main thread only.
#import <UIKit/UIKit.h>
@class SGRHeaderInfo;

// Puts the bar's name on `page`, or places it again, and sets it by where the title of `info` is now. Called on the
// header's passes. `list`, for a page whose header has no pass on every step of a scroll, is the scroll view that
// moves it. `tabs`: the page pins tabs or chips of Spotify's right under the buttons, so the shade ends above them.
void SGRBarTitleFollow(UIView *page, SGRHeaderInfo *info, UIScrollView *list, BOOL tabs);

// Masks the name in Spotify's HeaderNavigationBar `bar`, if its page has the one above.
void SGRBarTitleReplace(UIView *bar);

// The empty title view a page's navigation item has instead of its name, nil for any other item (SGRBarTitleItem.x).
UIView *SGRBarTitleStandIn(UINavigationItem *item);

// How much of the shade and of the name shows with the page title's lower edge at `bottom` and the pinned buttons'
// at `bar`. The shade is in before the name begins, which takes 24pt, all of them with the title under the bar.
CGFloat SGRBarShadeAlpha(CGFloat bottom, CGFloat bar);
CGFloat SGRBarTitleAlpha(CGFloat bottom, CGFloat bar);
