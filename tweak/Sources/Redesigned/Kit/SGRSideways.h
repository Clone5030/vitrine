// The app on its side on a phone (Pages/AppLandscape.x, off until switched on), and where a page's header goes then:
// upright, an album's cover is as tall as the page is wide, which sideways left its title and buttons under the screen.
//
//   +----------------------------------------------+
//   |  ( < )  +-------+  Title              ( ... ) |
//   |         | cover |  Artist                     |
//   |         |       |  shuffle  [ Play ]  add     |
//   |         +-------+                             |
//   |         1  First song                         |
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

// Turn the whole app with the phone. An iPad's Spotify does that by itself, so there it is never on.
#define SGRKeyAppLandscape @"spotifyglass.redesign.landscape"
BOOL SGRAppTurns(void);   // read once, at launch

// Whether `view` is a page, a bar or a window of the app on its side. By its own width, which is what its layout goes by:
// in the middle of a turn a view and its window do not agree.
BOOL SGRSideways(UIView *view);
BOOL SGRSidewaysWidth(CGFloat width);
// Whether a window of `size` is an iPad's or an open iPhone Duo's. By the shorter side, which a turn does not change; the main
// screen's bounds are not the open screen's (27.1 simulator, 2026-12-23).
BOOL SGRWideBothWays(CGSize size);
// The sides of its safe area sideways, the Dynamic Island's and the one opposite, and on an iPhone Duo, whose clock, back
// button and tabs are down one side and whose player can lie over the other; zero where nothing is kept free at the sides.
UIEdgeInsets SGRSideInsets(UIView *view);
// From the leading edge of a page's header to its content: the margin, after the page's own safe area where that is larger
// than the window's. A closed iPhone Duo has 6 pt of it at the edge without the clock (27.1 simulator, 2026-12-24).
CGFloat SGRContentStart(UIView *header);
// Where a cover as wide as `host` goes across it, as an x and a width: all of it, but beside the open player of an iPhone
// Duo in the middle of what the player leaves, on to the screen's far edge and as far under the player.
CGRect SGRCoverAcross(UIView *host);
// Lets such a cover's edge under the player fade out, as the page shows in a strip above the player.
// For after its frame is set; without a host the edge is whole again. `cover` has no mask of its own.
void SGRFadeUnderPlayer(UIView *cover, UIView *host);

// A pass of `page` on the next turn, for when its safe area has changed: an iPhone Duo's player over the page opens and
// closes with a pass in which the header still has its old sides, and Spotify's controls their old place.
void SGRLayOutAgain(UIView *page);

// A header sideways, in its own coordinates with its top at the top of the screen: the cover and, beside it, the block
// of text and buttons (SGRHeaderInfo with `leading`), both ending on the same line.
typedef struct { CGRect cover, text; } SGRSidewaysHeader;
SGRSidewaysHeader SGRSidewaysHeaderIn(UIView *header);
CGRect SGRSidewaysCoverIn(UIView *header);   // zero upright
// Where a header's text and buttons go: beside the cover sideways, else under it between SGRSideInsets.
CGRect SGRHeaderRoom(UIView *header);
// How tall such a header is, on this phone.
CGFloat SGRSidewaysHeaderHeight(void);

// What a header measured of itself is wrong at another width (a turn, a resized window, an iPhone Duo opened or closed). Its
// first pass after that can still find Spotify's views as they were. Called on every pass: at that first one `forget` drops
// what was measured, and once more on the next turn of the run loop and when the app has turned, each time before the page
// lays out again. Sideways on a phone the header goes by SGRSidewaysHeaderIn, and nothing is dropped.
void SGRForgetSideways(UIView *header, void (^forget)(void));

// How far a button pinned in a page's corner is from its side, and from the top of the screen (SGRActionRow.m), where
// UIKit puts the navigation bar's back button sideways.
CGFloat SGRSidewaysCornerSide(UIView *page);
extern const CGFloat SGRSidewaysCornerTop;
