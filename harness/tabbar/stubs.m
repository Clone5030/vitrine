// What the harness does not compile: the accent hook (SGRAccent.x), the repaint hook (SGRRepaint.x), the
// tab bar's composition (Navbar.x) and Mod Settings. Spotify's order of tabs stays as the mock has it.
#import <UIKit/UIKit.h>
#import "Core/SGLog.h"
#import "Redesigned/Kit/SGRRepaint.h"
#import "Redesigned/Kit/SGRRestyle.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/Pages/Pages.h"
#import "Redesigned/Player/Player.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/PlayerState.h"

UIColor *SGRAccentColor(void) { return nil; }
NSInteger SGRAccentRGB(void) { return 0x37F200; }
// Settings/SGModPage.m's.
UIColor *SGColorRGB(NSInteger rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0 blue:(rgb & 0xFF) / 255.0 alpha:1];
}
__weak UIView *sgr_nowPlayingRoot = nil;
NSHashTable<UIView *> *sgr_nowPlayingPainted = nil;
__weak UIView *sgr_lyricsPageRoot = nil;
__weak UIView *sgr_playlistRoot = nil;
__weak UIView *sgr_albumRoot = nil;
__weak UIView *sgr_artistRoot = nil;

void SGRComposeTabBar(UIView *tabBar) {}

// With `split` among the launch words, Search is a split tab, which TabBar.x stands on a bar of its own;
// with `split2`, Create is one too.
BOOL SGRTabIsApart(UIView *item) {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    BOOL two = [args containsObject:@"split2"];
    if (![args containsObject:@"split"] && !two) return NO;
    for (UIView *sub in item.subviews) {
        if (![sub isKindOfClass:UILabel.class]) continue;
        NSString *text = ((UILabel *)sub).text;
        if ([text isEqualToString:@"Search"] || (two && [text isEqualToString:@"Create"])) return YES;
    }
    return NO;
}
void SGRLogTabBarRow(UIView *tabBar) {}
// The tab of the mod's own whose page is up (Navbar.x), which the `lit` launch word sets by hand.
__weak UIView *sgHarnessLitTab = nil;
UIView *SGRNavbarLitTab(void) { return sgHarnessLitTab; }
void SGRNavbarForgetTab(void) {
    if (sgHarnessLitTab) NSLog(@"[harness] the lit tab forgotten");
    sgHarnessLitTab = nil;
}
void SGOpenModSettings(UIView *source) {}
// Shared/Player/PlayerEvents.x, which TabBarMinimize.x listens to.
NSString *const SGPlayerTransitionNotification = @"spotifyglass.playerTransition";
NSString *const SGPlayerTransitionEndedNotification = @"spotifyglass.playerTransitionEnded";
// Navbar.x refreshes the bar once its settings change; the harness changes none.
void SGRRefreshTabBar(void) {}
// TabBarLegacy.x, the bar below iOS 26 with Legacy Liquid Glass: the harness drives the bar main has, so it is off.
BOOL SGRLegacyTabBarOn(void) { return NO; }
BOOL SGRSystemTabBarOn(void) { return NO; }   // only an iPhone Duo has that bar
// TabBarUIKit.x, Apple's tab bar as an option: off here.
CGRect SGRUIKitAccessoryFrame(UIView *host) { return CGRectNull; }
CGRect SGRUIKitMinimizedRow(UIView *host) { return CGRectNull; }
BOOL SGRUIKitTabBarMinimized(void) { return NO; }
BOOL SGRUIKitTabBarOn(void) { return NO; }
UIImage *SGRSystemTabGlyph(NSString *ident, BOOL active) { return nil; }
BOOL SGRLegacyTabBarMinimized(void) { return NO; }
void SGRLegacyApplyTabBarMinimized(BOOL minimized, BOOL animated) {}
CGRect SGRLegacyTabBarInlineSlot(UIView *host, CGFloat height) { return CGRectNull; }
// SGRRepaint.x, the layer hooks that keep a glassed sheet clear of Spotify's grey: the harness has no Spotify sheet.
__weak UIView *sgr_sheetChromeRoot = nil;
void SGRWatchSheetPaint(UIView *root) {}
// The toast and the tooltip (SGRSnackbar.x, SGRTooltip.x), which follow the now playing bar: the harness shows neither.
void SGRSnackbarFollowNowPlayingBar(void) {}
void SGRTooltipFollowNowPlayingBar(void) {}
// SGRRestyle.m's lookup, as it is there.
Class SGRSwiftClass(NSString *module, NSString *name) {
    NSString *mangled = [NSString stringWithFormat:@"_TtC%lu%@%lu%@", (unsigned long)module.length, module, (unsigned long)name.length, name];
    return NSClassFromString(mangled) ?: NSClassFromString([NSString stringWithFormat:@"%@.%@", module, name]);
}
// Player state (PlayerState.x, PlayerEvents.x): the player is shut, and nothing plays but in `marquee`, which plays and pauses.
@interface SGHarnessState : NSObject
@property (nonatomic) BOOL isPaused;
@property (nonatomic, strong) SGHarnessState *track;
@property (nonatomic, copy) NSString *URI;
@end
@implementation SGHarnessState
@end
static SGHarnessState *sgHarnessState;
static NSHashTable *sgHarnessObservers;
static NSString *sgHarnessSong = @"spotify:track:first";
void SGHarnessSetPaused(BOOL paused) {
    sgHarnessState = [SGHarnessState new];
    sgHarnessState.isPaused = paused;
    sgHarnessState.track = [SGHarnessState new];
    sgHarnessState.track.URI = sgHarnessSong;
    for (id<SGPlayerStateObserver> observer in sgHarnessObservers.allObjects) [observer playerStateDidChange:(id)sgHarnessState];
}
void SGHarnessSetSong(NSString *uri) {
    sgHarnessSong = uri;
    SGHarnessSetPaused(sgHarnessState.isPaused);
}
NSString *SGURIString(id uri) { return uri; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {
    if (!sgHarnessObservers) sgHarnessObservers = [NSHashTable weakObjectsHashTable];
    [sgHarnessObservers addObject:observer];
}
SPTPlayerState *SGPlayerState(void) { return (id)sgHarnessState; }
// The cover that moves on the bar (BarMotion.m) needs a song.
void SGRBarMotionStart(void) {}
void SGRBarMotionBarStyled(void) {}
id SGPlayer(void) { return nil; }
CFTimeInterval SGPlayerTransitionEnds(void) { return 0; }
BOOL SGPlayerIsOpen(void) { return NO; }
// The open player over the page, in `under`.
static BOOL sgHarnessCovered;
static void (^sgHarnessTransitionEnded)(id owner);
BOOL SGPlayerCovers(UIWindow *window) { return sgHarnessCovered; }
void SGRObservePlayerTransition(id owner, void (^began)(id owner), void (^ended)(id owner)) { sgHarnessTransitionEnded = ended; }
void SGHarnessSetCovered(BOOL covered) {
    sgHarnessCovered = covered;
    if (sgHarnessTransitionEnded) sgHarnessTransitionEnded(nil);
}
// Search, the chat composer and the mini player's Connect button, which the harness does not mock.
@implementation SGRBrowseSearchPill
- (void)updateSource:(UIView *)source frame:(CGRect)frame from:(CGRect)collapsed {}
- (void)showPrompt:(BOOL)show {}
- (void)showGlyph:(BOOL)show {}
@end
BOOL SGRIsSearchTab(UIView *source) { return NO; }
void SGRChatComposerFollowTabBar(void) {}
void SGRSetSheetPaintRoot(UIView *root) {}
void SGRHoldClear(UIView *view) {}
BOOL SGRSetTemporaryAlphaGuard(UIView *view, BOOL (^guard)(void)) { return NO; }
BOOL SGRWatchLayout(UIView *view, void (^laidOut)(UIView *view)) { return NO; }
// The rest of the legacy bar, reached only behind SGRLegacyTabBarOn().
BOOL SGRLegacyNowPlayingHeld(void) { return NO; }
CGRect SGRLegacyTabBarGlassRow(UIView *host) { return CGRectNull; }
CGRect SGRLegacyTabBarMinimizedRow(UIView *host) { return CGRectNull; }
CGRect SGRLegacyTabBarExpandedGlassRow(UIView *host) { return CGRectNull; }
BOOL SGRLegacyTabBarSearchMode(void) { return NO; }
UIView *SGRLegacyBrowseSearchField(void) { return nil; }
void SGRLegacySetBrowseSearchHosted(UIView *field) {}
void SGRLegacyRefreshSearchPresentation(void) {}
BOOL SGRLegacySearchInputActive(void) { return NO; }
BOOL SGRLegacySearchTabBarCanHost(UIView *view) { return NO; }
CGRect SGRLegacySearchTabBarSlot(UIView *view) { return CGRectNull; }
void SGRLegacyMainSearchTabBarDidLayout(BOOL selected) {}
BOOL SGRLegacySearchTransitionBlocksMinimize(void) { return NO; }
CGFloat SGRLegacyTabBarMinimumHeight(UIView *stockBar) { return 0; }

// Theme/: the Standard app look.
@class SGRLook;
SGRLook *SGRLookNow(void) { return nil; }
NSInteger SGRGlassStyle(void) { return 0; }
void SGRLookDressTabBar(UITabBar *bar, UIView *platter, UITabBarItem *chosen) {}
void SGRLookDressCard(UIView *glass, UIView *bar, CGFloat radius) {}
UIFont *SGRLookFont(UIFont *font) { return font; }

#pragma mark - the double taps and holds: only that they were performed

void SGTapPerform(NSString *place, SGTapKind kind) { SGLog(@"taps: %@ on %@", kind == SGTapDouble ? @"double tap" : @"hold", place); }
void SGTapHeld(NSString *place) { SGTapPerform(place, SGTapHold); }
void SGTapSpeak(UIView *view, NSString *place) {}
BOOL SGVitrineDJOn(void) { return YES; }

// Settings/SGPageStyle.m: the mod's pages follow the now playing bar, and the harness shows none.
CGFloat (^SGPlayerBarDrop)(void) = nil;
void SGPlayerBarMoved(void) {}

// Kit/SGRSideways.m: the app does not turn on its side, as by default.
BOOL SGRSideways(UIView *view) { return NO; }
BOOL SGRWideBothWays(CGSize size) { return MIN(size.width, size.height) > 500; }

// The Taptic Engine: how often a tab's tap was played (the `feel` launch word). TabHaptics.m and NavbarTap.m are the tweak's.
NSInteger sgHarnessTabTaps = 0;
void SGPlayFeedback(SGFeedback feedback) { if (feedback == SGFeedbackTab) sgHarnessTabTaps++; }
// A tab of the mod's own (Navbar.x), only as far as its class name.
@interface SGRTabItemView : UIControl
@end
@implementation SGRTabItemView
@end

// NowPlayingBar/BarConnect.x: the mock card has no device or Like button to hide.
void SGRBarHideButtons(UIView *bar) {}
BOOL SGRBarHidesButton(UIView *item) { return NO; }
