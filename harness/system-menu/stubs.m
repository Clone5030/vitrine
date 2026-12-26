// What the menu's real sources call that this harness does not exercise: the playlist's Sort, the player's
// Pixie downloads, lyrics refetch and the glass repaint hooks all do nothing.
#import <UIKit/UIKit.h>
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Kit/SGRRepaint.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Playlist/Playlist.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Pixie/PixieDownloads.h"
#import "Shared/Player/KaraokePanel.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/Sing/Sing.h"

UIColor *SGRAccentColor(void) { return nil; }
void SGRSetSheetPaintRoot(UIView *root) {}
void SGRHoldClear(UIView *view) {}
BOOL SGRPlaylistMatchesSortRow(NSString *sortTitle, NSString *title, NSString *identifier) { return NO; }
UIView *SGRPlaylistMoreSortSource(UIView *more, NSString **title, BOOL *visible) { return nil; }
NSArray<NSString *> *SGRPlayerBackgroundNames(void) { return @[@"Still", @"Colors", @"Fluid", @"Animated", @"Visualizer", @"Black", @"Photo"]; }
BOOL SGRPlayerHasPhoto(void) { return NO; }
void SGRPlayerPickPhoto(void (^done)(void)) {}
void SGRPlayerShowLandscape(BOOL show) {}
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {}
void SGLyricsFetchAgain(NSString *trackID) {}
BOOL SGPixieCanDownloadTrack(NSString *uri) { return NO; }
void SGPixieDownloadTrack(NSString *uri, NSString *title) {}
void SGPixieReadTrackState(NSString *uri, NSTimeInterval timeout, void (^done)(SGPixieTrackState state)) {}
UIViewController *SGPlayerSpeedPitchPanelController(void) { return nil; }
UIViewController *SGKaraokePanelController(void) { UIViewController *panel = [UIViewController new]; panel.title = @"Karaoke"; return panel; }
// Shared/LyricsPiP: the lyrics offer no Picture in Picture here.
UIAction *SGLyricsPiPAction(void) { return nil; }
// Shared/Sing: `karaoke` has Karaoke able to run, so the menu has its row; nowhere else.
BOOL sg_singOn;
BOOL SGSingMenuOffered(void) { return [NSProcessInfo.processInfo.arguments containsObject:@"karaoke"]; }
BOOL SGSingOn(void) { return sg_singOn; }
void SGSetSingOn(BOOL on) { sg_singOn = on; }
SGSingState sg_singState = SGSingStateSinging;
SGSingState SGSingCurrentState(void) { return sg_singState; }
NSString *SGSingStatusText(void) { return @"Too slow"; }
// SponsorBlock: submitting and voting are off, so the menu has no row for them.
BOOL SGSponsorBlockContributeAvailable(void) { return NO; }
void SGSponsorBlockShowContribute(void) {}
// Theme/PlayerSkin.x: the Standard player style adds no row.
UIAction *SGRPlayerSkinDeviceItem(void) { return nil; }
BOOL SGRPlayerLyricLineOn(void) { return YES; }
BOOL SGRPlayerLyricsSwitchedOff(void) { return NO; }

// Redesigned/Player/PlayerCustomize.m: the item alone, counted.
NSUInteger sg_customized;
UIAction *SGRPlayerCustomizeItem(UIView *more) {
    return [UIAction actionWithTitle:@"Customize Player" image:nil identifier:nil handler:^(__unused UIAction *action) { sg_customized++; }];
}
NSString *SGKaraokeTrackIn(SPTPlayerState *state) { return SGKaraokePlayingTrack(); }   // main.m's
