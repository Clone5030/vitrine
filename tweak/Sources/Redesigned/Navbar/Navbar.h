// The redesign's navbar: the glass tab bar (TabBar.x) over Spotify's own, composed from its own list
// (Navbar.x, NavbarLayout.m), which the redesign keeps apart from the native look's: an ordered list of
// entries, each a dictionary. An entry with a URI is a tab of the mod's own; one without names
// one of Spotify's, by its identity (Shared/Navigation/StockTabs.h). No list at all is Spotify's order, all shown.
#import <UIKit/UIKit.h>

#define SGRKeyNavbar @"spotifyglass.redesign.navbar"
// Icons only on the glass bar. Off unless set; applies as soon as the bar lays out again.
#define SGRKeyNavbarHideLabels @"spotifyglass.redesign.navbar.hideLabels"
// 48 pt circles and scaled glyph proportions on the glass tab bar. Off unless set.
#define SGRKeyNavbarCompact @"spotifyglass.redesign.navbar.compact"
// Auto-split trailing tab (Search) on minimize to sandwich the mini player card. Off unless set.
#define SGRKeyNavbarAutoSplit @"spotifyglass.redesign.navbar.autoSplit"
// The pages fade to black under the glass bar (TabBar.x, SGRBarFade). On until switched off; applies as soon as the bar
// lays out again. Off, Spotify's own fade stays hidden too: no fade at all.
#define SGRKeyTabBarFade @"spotifyglass.redesign.tabbar.fade"
// Spotify's glyphs on the glass bar drawn as SF Symbols (TabBar.x, appleSymbols). Off until switched on; applies as soon as
// the bar is refreshed. The capsule bar below iOS 26 keeps Spotify's glyphs: it learns its images from the live icon views.
#define SGRKeyTabBarAppleIcons @"spotifyglass.redesign.tabbar.appleIcons"

extern NSString *const SGRNavbarID;      // NSString, the entry's identity
extern NSString *const SGRNavbarTitle;   // NSString, the name in the settings list and under the icon
extern NSString *const SGRNavbarURI;     // NSString, the mod's own tabs only: what a tap opens
extern NSString *const SGRNavbarIcon;    // NSString, an SPTEncoreIcon class method such as "podcasts", or an SF Symbol;
                                         // on one of Spotify's tabs, the icon that replaces its glyph
extern NSString *const SGRNavbarIconSet; // NSString, SGTabIconSetSymbols when the icon is an SF Symbol; none is Encore
extern NSString *const SGRNavbarCustomTitle; // NSString, one of Spotify's tabs only: the name that replaces its label
// The name under a tab: SGRNavbarTitle, or on one of Spotify's tabs the custom one, else the one Spotify has now.
NSString *SGRNavbarShownTitle(NSDictionary *entry);
// The entry of the bar's list that carries the rename and icon of one of Spotify's tabs, found by its
// identity. Nil with the custom bar off, or when the list does not name the tab.
NSDictionary *SGRNavbarStockEntry(NSString *ident);
extern NSString *const SGRNavbarHidden;  // NSNumber
NSArray<NSDictionary *> *SGRNavbarLayout(void);
void SGRSetNavbarLayout(NSArray<NSDictionary *> *layout);
// The entries of the bar's list for Spotify's tabs that the user renamed or gave an icon. Cached until
// SGRSetNavbarLayout; main thread only.
NSArray<NSDictionary *> *SGRNavbarOwnedStock(void);
// The tabs set apart at the trailing end of the bar (Split tabs): a list of entries of their own, apart from
// SGRNavbarLayout's. A tab of the mod's own here is independent of the bar's; one of Spotify's can stand in one
// place only, so it leaves the bar's list while it is here.
NSArray<NSDictionary *> *SGRNavbarSplit(void);
// The split tabs the bar shows: the list, or its last one alone where the bar has room for one (SGRNavbarSplitsOne).
NSArray<NSDictionary *> *SGRNavbarSplitShown(void);
void SGRSetNavbarSplit(NSArray<NSDictionary *> *split);
// The split tabs as they were stored before they had a list of their own (.split, the identities of entries of the
// bar's list) moved over to that list, once: when .split is there and the list is not. Run at launch, so a settings
// backup from before, which an import writes back before it restarts, is moved over too.
void SGRMigrateNavbarSplit(void);
// Spotify's own tabs in Spotify's order, as Navbar.x last saw them on the bar.
NSArray<NSString *> *SGRNavbarStock(void);
void SGRSetNavbarStock(NSArray<NSString *> *stock);
// The lists from when Spotify's tabs were named by their label moved over to their identities. Run before the bar is
// first composed.
void SGRMigrateNavbarNames(void);
// What a tab of the mod's own opens: its URI as typed or pasted, share links made spotify: URIs, and
// the URIs of presets that never opened (spotify:collection:playlists, up to 0.20) moved to the ones
// that replaced them, so a tab saved back then works without being added again.
NSURL *SGRNavbarTabURL(NSString *uri);

// Navbar.x, called from the tab bar's layout passes in TabBar.x.
void SGRComposeTabBar(UIView *tabBar);
void SGRLogTabBarRow(UIView *tabBar);
// Lays the bar out again after the Navbar page changes something, so it does not wait for a touch.
void SGRRefreshTabBar(void);
// TabBarSystem.x: the bar Spotify 9.2.10 has on an iPhone Duo, UIKit's own. Whether it is the one in place, its tabs made
// again from the lists, and the glyph Spotify gave the tab `ident` on it (nil without that bar).
BOOL SGRSystemTabBarOn(void);
// TabBarUIKit.x: that bar on any iPhone. Off unless set, read at launch. Available where Spotify has the container and iOS
// is 27 or later, which its maker asks for.
#define SGRKeySystemTabBar @"spotifyglass.redesign.tabbar.system"
BOOL SGRSystemTabBarAvailable(void);
// Whether this launch has it. UIKit then minimizes the bar and places the mini player: whether it stands in the bar's row, and
// its place in `host`'s coordinates (CGRectNull while there is none).
BOOL SGRUIKitTabBarOn(void);
BOOL SGRUIKitTabBarMinimized(void);
CGRect SGRUIKitAccessoryFrame(UIView *host);
CGRect SGRUIKitMinimizedRow(UIView *host);   // SGRTabBarMinimizedRow's answer for UIKit's bar
void SGRUIKitTabBarLaidOut(void);            // the container was laid out
@class UITabBarController;   // harness/stock-tabs has no UIKit
void SGRUIKitTabBarLoaded(UITabBarController *container);
void SGRUIKitTabBarMinimizeChanged(void);   // Minimize on scroll was switched
void SGRRefreshSystemTabBar(void);
UIImage *SGRSystemTabGlyph(NSString *ident, BOOL active);
// The Apple-style icon of one of Spotify's tabs, nil while those are off (TabBar.x).
UIImage *SGRAppleTabGlyph(NSString *ident, BOOL active);
// A tap on a tab of the mod's own on that bar (Navbar.x): its link, or back to its page while that is open.
void SGRNavbarOpenEntry(NSDictionary *entry);
// Whether the bar has room for one split tab only: the capsule bar and the system's.
BOOL SGRNavbarSplitsOne(void);
// The tabs the bar shows, as the shared pages list them (Shared/Navigation/BarTabs.h).
NSArray<NSDictionary *> *SGRNavbarShownTabs(void);
// After the app has turned: UIKit cut the tabs' names to the room they had while the bar grew out of its circle, and
// measures one again only when it is set.
void SGRTabBarTurned(void);

// YES below iOS 26 when the redesign is on: the tab bar is then TabBarLegacy.x's capsule, drawn on a plain blur or on
// legacy glass by the Legacy Liquid Glass switch, not TabBar.x's system bar. Decided once, at launch.
BOOL SGRLegacyTabBarOn(void);
// On that bar the split tab joins the capsule while the bar is expanded when the bar has this many tabs or fewer
// (the split one counted), and stands on its round button only while it is minimized.
#define SGRLegacyFoldLimit 3
#define SGRKeyNavbarKeepShortTabsSplit @"spotifyglass.redesign.navbar.keepShortTabsSplit"
BOOL SGRLegacyGroupsShortTabs(NSUInteger count);
#define SGRKeyBottomSearch @"spotifyglass.redesign.navbar.bottomSearch"
#define SGRLegacySearchGap 8.0
// TabBarLegacy.x's own minimized bar, the same three as below for the capsule bar: TabBar.x's functions hand over
// to them where SGRLegacyTabBarOn() says that bar is the one in place. SGRLegacyApplyTabBarMinimized makes the change
// at once; SGRSetTabBarMinimized decides when it is made, for both bars.
BOOL SGRLegacyTabBarMinimized(void);
BOOL SGRLegacyNowPlayingHeld(void);
void SGRLegacyApplyTabBarMinimized(BOOL minimized, BOOL animated);
CGRect SGRLegacyTabBarInlineSlot(UIView *host, CGFloat height);
CGRect SGRLegacyTabBarMinimizedRow(UIView *host);
CGRect SGRLegacyTabBarGlassRow(UIView *host);
CGRect SGRLegacyTabBarExpandedGlassRow(UIView *host);
BOOL SGRTabBarSearchMode(void);
BOOL SGRLegacyTabBarSearchMode(void);
// SearchField.x owns the original Browse button. The navbar may present a
// bottom proxy only while that exact button is live; taps still go to Spotify.
UIView *SGRLegacyBrowseSearchField(void);
void SGRLegacySetBrowseSearchHosted(UIView *field);
BOOL SGRLegacyBrowseSearchIsHosted(UIView *field);
// Browse visibility can change without changing its UIView or the selected tab.
void SGRRefreshSearchPresentation(void);
void SGRLegacyRefreshSearchPresentation(void);
BOOL SGRIsSearchTab(UIView *source);
@interface SGRBrowseSearchPill : UIControl
@property (nonatomic, weak) UIView *source;
- (void)updateSource:(UIView *)source frame:(CGRect)frame from:(CGRect)collapsed;
- (void)showPrompt:(BOOL)show;
- (void)showGlyph:(BOOL)show;
@end

// Local search features register their dock when present.
void SGRRegisterLocalSearchDock(BOOL (*active)(void), void (*layout)(void));
BOOL SGRLocalSearchDockActive(void);
void SGRLocalSearchDockDidLayout(void);

BOOL SGRLegacySearchInputActive(void);
// The real trailing search slot, in the requested view coordinate space.
BOOL SGRSearchTabBarCanHost(UIView *view);
BOOL SGRLegacySearchTabBarCanHost(UIView *view);
CGRect SGRSearchTabBarSlot(UIView *view);
CGRect SGRLegacySearchTabBarSlot(UIView *view);
void SGRLegacyMainSearchTabBarDidLayout(BOOL selected);
BOOL SGRLegacySearchTransitionBlocksMinimize(void);
void SGRLegacyBeginSearchInputTransition(UIView *source);
BOOL SGRLegacySearchTransitionOwnsPill(UIView *pill);
void SGRLegacySearchPillShowsPrompt(UIView *pill, BOOL show);
void SGRLegacySearchPillShowsGlyph(UIView *pill, BOOL show);

// TabBarRoom.m, the same for both bars. The hold on Spotify's Home that opens Mod Settings, added once.
void SGRHoldHomeForModSettings(UIView *stockBar);
// The room made under Spotify's bar for the taller bar of the mod's (see "room for the glass bar" there): the bottom
// safe area `container` (TabBarContainerImpl) is given, and what UIKit's `bar` asks for with no room made.
CGFloat SGRTabBarRoom(void);
CGFloat SGRLegacyTabBarMinimumHeight(UIView *stockBar);
CGFloat SGRTabBarGlassHeight(UITabBar *bar, UIView *stockBar);
void SGRMakeTabBarRoom(UIViewController *container, UIView *stockBar, UITabBar *bar);
// Whether Create's menu is on screen in the window `view` is in.
BOOL SGRCreateMenuUp(UIView *view);
// Whether a tab of the composed row is one of the split tabs at its trailing end, for TabBar.x's second bar.
BOOL SGRTabIsApart(UIView *item);
// The tab of the mod's own whose page is on screen, which the glass bar shows selected; nil when none is.
UIView *SGRNavbarLitTab(void);
// A finger's tap on `source` given to Spotify's hidden bar, with the tap of Vibrations > Controls when it opens another
// tab. `was` is what SGRNavbarLitTab said before the tap: Spotify counts a tab of the mod's own as the tab under it.
void SGRNavbarPassTap(UIView *source, UIView *stockBar, UIView *was);
// A tap on one of Spotify's tabs: no tab of the mod's own is lit any more.
void SGRNavbarForgetTab(void);
// Only the wait for the page of the last tap on a tab of the mod's own: a page already up keeps its tab.
void SGRNavbarForgetTap(void);

// The glass bar minimizes as a page scrolls down (TabBarMinimize.x): it shrinks to two of its tabs, the
// now playing card coming down between them. On unless switched off; read as each scroll goes.
#define SGRKeyNavbarMinimize @"spotifyglass.redesign.navbar.minimize"
// The capsule bar (iOS < 26) comes back as the page is scrolled up when this is on; off until asked for, it
// comes back only at the top of the page or on a tap on its tab (TabBarMinimize.x). The glass bar always does.
#define SGRKeyNavbarExpandOnScrollUp @"spotifyglass.redesign.navbar.minimize.expandOnScrollUp"
// Compresses the bar proportionally on downward scroll before reaching the minimize threshold (TabBarMinimize.x). Off unless set.
#define SGRKeyNavbarScrollSquish @"spotifyglass.redesign.navbar.minimize.scrollSquish"
// Keeps the iOS 26 glass bar minimized when opening/closing the full screen player (unless Reduce Motion is on), expanding only on
// scroll or tab/circle transitions (TabBarMinimize.x). On unless switched off.
#define SGRKeyNavbarKeepMinimized @"spotifyglass.redesign.navbar.minimize.keepMinimized"
// That setting, on the iOS 26 glass bar, without Reduce Motion and not at an iPad's width.
BOOL SGRTabBarKeepsMinimized(void);
BOOL SGRTabBarMinimized(void);
// Called in the bar's own pass: a bar minimized in a narrow iPad window comes back when the window is widened.
void SGRExpandInWideWindow(UIView *stockBar);
// What the last SGRSetTabBarMinimized call asked for, updated immediately even when the animated layout is
// deferred to the next run loop turn, so TabBarRoom.m treats a pending minimize as a minimized bar.
BOOL SGRTabBarMinimizedTarget(void);
// YES while TabBar.x is laying out the bars, so TabBarRoom.m leaves the room under Spotify's bar alone
// and a change of room does not feed back into -[UIScrollView setContentOffset:].
BOOL SGRTabBarIsTransitioning(void);
// TabBar.x lays both bars out for it, the now playing bar in the same animation, at once; asked for inside an
// animation, on the main queue's next turn (SGRTabBarMinimized changes then too). `animated` NO is a cut, made
// at once.
void SGRSetTabBarMinimized(BOOL minimized, BOOL animated);
void SGRSetTabBarScrollSquish(CGFloat progress, BOOL animated);
void SGRSetPlayerMorphActive(BOOL active);
// Shared scroll-squish curve and vertical drop so the card and tab bar compress together.
static inline CGAffineTransform SGRTabBarSquishTransform(CGFloat progress, CGFloat baseDy) {
    CGFloat r = progress > 0 ? progress / (1.0 + 0.45 * progress) : 0;
    CGFloat totalDy = baseDy + 2.5 * r;
    CGAffineTransform t = fabs(totalDy) > 0.01 ? CGAffineTransformMakeTranslation(0, totalDy) : CGAffineTransformIdentity;
    if (r > 0.0005) {
        CGFloat scale = 1.0 - 0.036 * r;
        t = CGAffineTransformConcat(CGAffineTransformMakeScale(scale, scale), t);
    }
    return t;
}
// The room between the minimized bar's two tabs, `height` high and centered on them, in `host`'s
// coordinates: where the now playing card goes. CGRectNull while the bar is not minimized or not on screen.
CGRect SGRTabBarInlineSlot(UIView *host, CGFloat height);
// The expanded bar's glass from the leading edge of its first platter to the trailing edge of its last, in `host`'s
// coordinates (x only counts): the now playing card above the bar takes these edges, as the Music app's mini
// player stands as wide as its tab bar. CGRectNull out of a window or in a regular width, where Spotify's bar is not
// the glass row.
CGRect SGRTabBarGlassRow(UIView *host);
// The same of the minimized bar: from its first circle to the trailing edge of its last, or of the now playing card where
// that ends the row. Narrower than the expanded row with the compact buttons. CGRectNull while the bar is not minimized.
CGRect SGRTabBarMinimizedRow(UIView *host);
// The glass of the bar's tabs as it is in a regular width, where Spotify's bar is wider than it, in `host`'s coordinates:
// the now playing card beside it grows up to there and stands level with it. CGRectNull out of a window and in a compact width.
CGRect SGRTabBarGlassBeside(UIView *host);

// A tab's glyph as the glass bar draws it, white, filled when `active` (TabBar.x), for the Tab bar page.
UIImage *SGRNavbarGlyph(NSDictionary *entry, BOOL active);
// Render a source directly, without changing its on-screen active state.
UIImage *SGRNavbarSourceGlyph(UIView *source, BOOL active);
// Lets a laid out bar's titles shrink a little before UIKit cuts them short (TabBar.x), for the page's preview too.
void SGRShrinkTabTitles(UIView *bar);

UIViewController *SGRNavbarSettingsPage(void);   // the tab editor, in Mod Settings

NSArray<NSString *> *SGRNavbarSearchTerms(void);
