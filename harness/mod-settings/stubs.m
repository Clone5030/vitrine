// What Mod Settings' main page links to and reads, stood in for: every page is an empty page of its own
// name, the values beside the chevrons are what a fresh install reads, and the update check does nothing.
#import "Shared/Fonts/Fonts.h"
#import "App/SGFontPreview.h"
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Lyrics/LyricsLook.h"
#import "App/ModSearchPage.h"
#import "App/Pages.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Library/Library.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Redesigned/Search/Search.h"
#import "Shared/AudioEffects/AudioEffectsPage.h"
#import "Shared/Flags/Flags.h"
#import "Shared/Haptics/SGHapticRelay.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerSettings.h"
#import "Shared/Player/SpeedPitch.h"

extern BOOL SGHarnessWarning;

static UIViewController *blank(NSString *title) {
    return [[SGModPage alloc] initWithTitle:title intro:nil sections:@[] footer:nil];
}

#define PAGE(name) UIViewController *name(void) { return blank(@#name); }
PAGE(SGAboutPage) PAGE(SGAdsSettingsPage) PAGE(SGAllFlagsPage) PAGE(SGArtistBlockSettingsPage) PAGE(SGDSPSettingsPage) PAGE(SGAutoMixSettingsPage)
PAGE(SGGesturesSettingsPage) PAGE(SGHeadGesturesSettingsPage) PAGE(SGHomeSettingsPage) PAGE(SGLabsPage)
PAGE(SGListeningStatsPage) PAGE(SGLiveActivitySettingsPage) PAGE(SGLockScreenWidgetPage) PAGE(SGNavbarSettingsPage)
PAGE(SGNowPlayingBarSettingsPage) PAGE(SGQueueSettingsPage) PAGE(SGRAlbumSettingsPage) PAGE(SGRArtistSettingsPage)
PAGE(SGRNavbarSettingsPage) PAGE(SGRHomeSettingsPage)
PAGE(SGPodcastsSettingsPage) PAGE(SGLibrarySettingsPage) PAGE(SGPlaylistSettingsPage) PAGE(SGAlbumSettingsPage) PAGE(SGArtistSettingsPage)
PAGE(SGSingSettingsPage) PAGE(SGVibrationsSettingsPage)
UIViewController *SGRPlayerSettingsPage(NSArray *beforeControls, id onPlayer, NSArray *more) { return blank(@"SGRPlayerSettingsPage"); }
UIViewController *SGRLyricsSettingsPage(NSString *title, NSArray<SGModSection *> *sections) { return blank(title); }

#define ROW(name) SGModRow *name(void) { return SGPageRow(@#name, ^UIViewController *{ return nil; }); }
NSArray<SGModRow *> *SGAITranslatorRows(void) { return @[SGPageRow(@"SGAITranslatorRows", ^UIViewController *{ return nil; })]; }
NSArray<SGModSection *> *SGAIKeySections(BOOL translators) { return @[SGSection(@"AI", @[SGPageRow(@"SGAIKeySections", ^UIViewController *{ return nil; })])]; }
SGModRow *SGAITimeoutRow(void) { return SGPageRow(@"SGAITimeoutRow", ^UIViewController *{ return nil; }); }
SGModRow *SGSpicyLyricsKeyRow(void) { return SGPageRow(@"SGSpicyLyricsKeyRow", ^UIViewController *{ return nil; }); }
ROW(SGAppIconRow) ROW(SGGlassLyricsRow) ROW(SGLockScreenLyricsRow) ROW(SGLyricsMeaningsRow)
ROW(SGLyricsTranslationLanguageRow) ROW(SGLyricsWordTimingRow) ROW(SGRLyricsTextSizesRow)
NSArray<SGModRow *> *SGLyricsDelayRows(void) { return @[SGPageRow(@"SGLyricsDelayRows", ^UIViewController *{ return nil; })]; }
ROW(SGSavedTranslationsRow) ROW(SGTranslateEverySongRow)
NSArray<SGModRow *> *SGOnDeviceTranslatorRows(void) { return @[SGPageRow(@"SGOnDeviceTranslatorRows", ^UIViewController *{ return nil; })]; }
SGModSection *SGAppFontSection(UIView<SGFontPreview> *preview) { return SGSection(nil, @[]); }
NSArray<SGModRow *> *SGNativeAppearanceRows(void) { return @[]; }
NSArray<SGModRow *> *SGRAppearanceRows(void) { return @[]; }
NSInteger SGRAccentRGB(void) { return 0x37F200; }
SGModSection *SGRGlassSection(void) { return nil; }
SGModSection *SGLyricsSourcesSection(BOOL namingSource) { return SGSection(nil, @[]); }
NSArray<SGModSection *> *SGNativePlayerScreenSections(NSArray<SGModRow *> *shared) { return @[]; }
NSArray<NSString *> *SGSleepTimerFadeNames(void) { return @[@"Off"]; }
NSInteger SGSleepTimerFadeChoice(void) { return 0; }
NSArray<NSDictionary *> *SGBlockedArtists(void) { return @[]; }
NSArray<NSDictionary *> *SGBlockedSongs(void) { return @[]; }

// How often the values beside the chevrons were asked for (main.m's `ticks`).
NSUInteger SGHarnessReads;
NSString *SGDSPSummary(void) { SGHarnessReads++; return @"Off"; }
NSString *SGAutoMixSummary(void) { SGHarnessReads++; return @"Off"; }
NSString *SGSingSummary(void) { SGHarnessReads++; return @"Off"; }
UIViewController *SGStageSettingsPage(BOOL linksToKaraoke) { return blank(@"SGStageSettingsPage"); }
BOOL SGSingOSSupported(void) { return YES; }
BOOL SGStageOn(void) { return NO; }
NSString *SGVibrationsSummary(void) { SGHarnessReads++; return @"Off"; }
SGRPlayerBackgroundKind SGRPlayerBackground(void) { return SGRPlayerBackgroundStill; }
NSArray<NSString *> *SGRPlayerBackgroundNames(void) { return @[@"Still"]; }
NSString *SGRLyricsLookSummary(void) { SGHarnessReads++; return @"Apple Music"; }

void SGCheckForUpdate(BOOL force) {}
NSString *SGUpdateVersion(void) { return nil; }
NSString *SGUpdateStatus(void) { return @"up to date"; }
NSString *const SGUpdateCheckedNotification = @"harness.update.checked";
void SGWatchForUpdates(void) {}
// Signing.m is the real one: its row stays away while the harness's own signature is sound, and its
// "Signed until" row shows once the .app holds an embedded.mobileprovision (README).
BOOL SGOnboardingShowing(void) { return NO; }
// Environment.m's red row, as a phone with EeveeSpotify injected too shows it.
NSArray<SGModRow *> *SGEnvironmentWarningRows(void) {
    if (!SGHarnessWarning) return @[];
    return @[SGWarningRow(@"EeveeSpotify is injected too", @"Tap to see what that changes", ^{})];
}
// The Lyrics page's Romanized lyrics row (Shared/Lyrics/Romanise.m).
SGModRow *SGLyricsRomanisedRow(void) { return SGOptionRow(@"Romanized lyrics", nil, @"spotifyglass.harness.romanised"); }
// The lock screen's source order row (MotionSources.m), for AnimatedArtworkSettings.m.
SGModRow *SGMotionSourcesRow(void) { return SGStatRow(@"Sources", ^NSString *{ return @"Canvas, Apple Music"; }); }

// Rows, sections, search words and pages added to Mod Settings since: the same stand-ins. The add-on is current
// and offers nothing for the lock screen.
ROW(SGAIBadgesRow) ROW(SGLockScreenArtistInTitleRow) ROW(SGLockScreenTranslationRow) ROW(SGLyricsRhymesRow)
ROW(SGLyricsRomanisedReplaceRow) ROW(SGLyricsFuriganaRow) ROW(SGRLyricsHideRow) ROW(SGRSearchCodesRow) ROW(SGRSearchCompletionRow)
ROW(SGRSearchResultColorRow) ROW(SGRSearchTopCardRow)
PAGE(SGLanguagePage) PAGE(SGRLibrarySettingsPage)
NSString *SGLanguageSummary(void) { return @"English"; }
SGModSection *SGDJLabsSection(void) { return SGSection(nil, @[]); }
SGModSection *SGDJSettingsSection(void) { return SGSection(nil, @[]); }
NSArray<SGModSection *> *SGDJMatchSettingsSections(void) { return @[]; }
SGModSection *SGVitrineDJSettingsSection(void) { return SGSection(nil, @[]); }
NSArray<NSString *> *SGDSPSettingsSearchTerms(void) { return @[]; }
NSArray<NSString *> *SGRNavbarSearchTerms(void) { return @[]; }
void SGPlayerRememberSpeedPitchChanged(BOOL on) {}
void SGHapticAddonExplain(NSString *feature) {}
BOOL SGHapticAddonOutdated(void) { return NO; }
void SGHapticAddonShareSoon(void) {}
BOOL SGHapticEverywhereOffered(void) { return NO; }
BOOL SGHapticRelayAvailable(void) { return NO; }
void SGHapticRelaySendLockArt(void) {}
// Shared/LyricsPiP: the row without its page.
BOOL SGKaraokeRuns(void) { return YES; }
SGModRow *SGLyricsPiPSettingsRow(void) { return SGPageRow(@"Lyrics in Picture in Picture", ^UIViewController *{ return blank(@"SGLyricsPiPPage"); }); }

// What the Kit's glass asks the rest of the redesign for.
UIColor *SGRAccentColor(void) { return SGGreen(); }
void SGRHoldClear(UIView *view) {}
void SGRSetSheetPaintRoot(UIView *root) {}
BOOL SGRSetTemporaryAlphaGuard(UIView *view, BOOL (^guard)(void)) { return NO; }
BOOL SGRWatchLayout(UIView *view, void (^laidOut)(UIView *view)) { return NO; }

// No Encore glyphs here: the settings row takes its system arrow.
UIView *SGTabIconView(NSString *name, BOOL symbol, UIColor *color) { return nil; }
NSString *SGTabIconSymbolName(UIView *icon) { return nil; }
// The Lock screen page's rows tell these of a write (AnimatedArtworkSettings.m); no feature runs here.
void SGKaraokeReaderWillChange(void) {}
void SGLockScreenStarWillChange(void) {}

// The now playing bar main.m's `bars` puts up under the redesign: 21 pt in from either side, as on a phone.
CGRect SGRNowPlayingRowIn(UIView *host) {
    return SGRedesignedUI() ? CGRectInset(host.bounds, 21, 0) : CGRectNull;
}
// Neither Spotify's card nor a minimized tab bar there.
CGRect SGNowPlayingCardFrameIn(UIView *host) { return CGRectNull; }
CGRect SGRTabBarMinimizedRow(UIView *host) { return CGRectNull; }

// Shared/Gestures/TapActionsSettings.m, a page like those above, and the two tab bars its row lists: no bar runs here.
UIViewController *SGTapActionsSettingsPage(NSArray<NSDictionary *> *tabs, void (^changed)(void)) { return blank(@"SGTapActionsSettingsPage"); }
NSArray<NSDictionary *> *SGNavbarShownTabs(void) { return @[]; }
NSArray<NSDictionary *> *SGRNavbarShownTabs(void) { return @[]; }
void SGRefreshTabBar(void) {}
void SGRRefreshTabBar(void) {}

// The Font card's drawing, which needs the player: the stubbed section has no card to show it.
@implementation SGFontPreview
- (void)showFont:(UIFont *(^)(CGFloat size, BOOL bold))make {}
@end

// TabBarUIKit.x, Apple's tab bar as an option: off here.
BOOL SGRSystemTabBarAvailable(void) { return NO; }
