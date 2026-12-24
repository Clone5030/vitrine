// The redesign's now playing bar: the glass card it becomes (NowPlayingBar.x), Spotify's device button
// on that card hidden on request (BarConnect.x), glass behind the bar's and the tab bar's stand-ins while
// the player opens and closes (BarTransition.x), and the bar's rows in Mod Settings
// (NowPlayingBarSettings.m). The redesign keeps its own copy of the hide switch and its own key; the
// native look's lives in Native/NowPlayingBar/.
#import <UIKit/UIKit.h>

@class SGModRow;

#define SGRHideBarConnect @"spotifyglass.redesign.hide.barConnect"   // the device button on the card
// The device button kept on the card in the minimized tab bar's row (NowPlayingBar.x), off unless set: by
// default the row has the cover, the title and play alone, as the Music app's. Read each time the card goes
// into the row, so a change shows the next time the bar minimizes.
#define SGRKeyBarInlineConnect @"spotifyglass.redesign.nowPlayingBar.inlineConnect"
// 48 pt card height with 32 pt rounded-square artwork, matching the compact proportions of the Music app.
#define SGRKeyBarCompact @"spotifyglass.redesign.nowPlayingBar.compact"
// Playback progress line along the bottom edge of the mini player (on by default, SGEnabled).
#define SGRKeyBarProgress @"spotifyglass.redesign.nowPlayingBar.progress"
BOOL SGRIsBarProgressEnabled(void);
// Next track button on the mini player next to play/pause (off by default, SGHidden).
#define SGRKeyBarNextButton @"spotifyglass.redesign.nowPlayingBar.nextButton"
BOOL SGRIsBarNextButtonEnabled(void);
// The artwork shape on the now playing card: rounded square (Apple Music) or circle (upstream).
typedef NS_ENUM(NSInteger, SGRBarArtworkShape) {
    SGRBarArtworkShapeRoundedSquare = 0,
    SGRBarArtworkShapeCircle = 1,
};
#define SGRKeyBarArtworkShape @"spotifyglass.redesign.nowPlayingBar.artworkShape"

// The cover moves once as another album starts (BarMotion.m), on until switched off.
#define SGRKeyBarMotion @"spotifyglass.redesign.nowPlayingBar.motion"
void SGRBarMotionStart(void);
void SGRBarMotionBarStyled(void);   // the bar goes into the minimized tab bar's row, or comes back

// The bar's rows, the Mini player section of the Player page (Redesigned/Player/PlayerSettings.m):
// Apple Music style (Redesigned/Navbar/Navbar.h), the device button in that
// row, and the device button hidden on the full card.
NSArray<SGModRow *> *SGRNowPlayingBarRows(void);

// The bar's glass card in `host`'s coordinates, with its corner radius; CGRectNull before the bar has
// been styled or while it is out of a window (NowPlayingBar.x). The bar keeps its geometry while
// Spotify hides it for the player's open and close.
CGRect SGRNowPlayingCardFrameIn(UIView *host, CGFloat *radius);
// The row the card stands in above the expanded tab bar, in `host`'s coordinates; its x edges are meant. CGRectNull in a
// regular width, and while neither the tab bar nor the card tells it.
CGRect SGRNowPlayingRowIn(UIView *host);
// Live glass pane owned by the real mini-card. Never reparent it during Spotify's interactive transition.
UIView *SGRNowPlayingBarGlassPane(void);
// Whether the player now opens from, or closes into, the minimized glass bar as it stands (SGRTabBarKeepsMinimized).
BOOL SGRPlayerMeetsMinimizedBar(void);
// The round artwork on that card in `host`'s coordinates; CGRectNull when none was found.
CGRect SGRNowPlayingArtworkFrameIn(UIView *host);
// That artwork's own view, which cuts what is in it to the cover's shape; nil when none was found.
UIView *SGRNowPlayingArtworkView(void);
// Corner radius for card artwork of `width`, matching the mini player's selected artwork shape.
CGFloat SGRNowPlayingArtworkCornerRadius(CGFloat width);
void SGRNowPlayingBarSetScrollSquish(CGFloat progress);
// Lays the bar out again at once, into the minimized tab bar's slot or back above the bar
// (Navbar.h's SGRTabBarInlineSlot); TabBar.x calls it inside its own animation.
void SGRNowPlayingBarFollowTabBar(void);
// Lays out and restyles the bar immediately after a mini-player setting changes.
void SGRRefreshNowPlayingBar(void);
// Restyle the real mini card after an interactive player open is cancelled.
void SGRNowPlayingBarRestoreLegacyCard(void);
// The player's morph keeps the real tab bar and now playing bar where they are and drops stand-ins (BarTransition.x).
void SGRTabBarStandInDropped(UIView *standIn);
// How far the bar stands below where Spotify puts it, in the minimized tab bar's row; 0 with the tab bar expanded. The
// toast over the bar (Kit/SGRSnackbar.x) is moved by the same, which follows the bar from the call above.
CGFloat SGRNowPlayingBarInlineShift(void);
// That shift for a toast or tooltip at `frame` (in `window`), if it stands over the bar: its lowest edge is no more than
// 24pt below where the bar's top would be unshifted (Spotify puts a toast 8pt above the bar). 0 for one laid out lower
// (the toast a popup raises, at the bottom of the screen with no bar under it), which the shift would take off the screen.
CGFloat SGRNowPlayingBarShiftOver(CGRect frame, UIWindow *window);
void SGRSnackbarFollowNowPlayingBar(void);
// The same for the tooltips over the bar (Kit/SGRTooltip.x).
void SGRTooltipFollowNowPlayingBar(void);
// TabBar.x brackets its animated minimize and expand with YES and NO. Meanwhile the bar's own relayout after the Jam
// strip moves waits for the end, so it cannot snap the bar mid-spring.
void SGRNowPlayingBarMoving(BOOL moving);
// The height of Spotify's Jam strip on the bar, 0 outside a Jam (NowPlayingBar.x): the fade under the bars
// (TabBar.x) reaches that much higher, so the strip's text has it behind it too. The tab bar is laid out
// again when it changes.
CGFloat SGRNowPlayingStripHeight(void);
// The Jam strip in `host`'s coordinates, through any transform between them (the minimized tab bar's row moves the
// bar by one); CGRectNull outside a Jam or when the strip is not inside `host`.
CGRect SGRNowPlayingStripFrameIn(UIView *host);
