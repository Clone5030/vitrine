// What the harness does not compile: the accent hook (SGRAccent.x) and the repaint hook (SGRRepaint.x).
#import <UIKit/UIKit.h>
UIColor *SGRAccentColor(void) { return nil; }
__weak UIView *sgr_nowPlayingRoot = nil;
NSHashTable<UIView *> *sgr_nowPlayingPainted = nil;
__weak UIView *sgr_lyricsCardRoot = nil;
__weak UIView *sgr_lyricsPageRoot = nil;
__weak UIView *sgr_playlistRoot = nil;
__weak UIView *sgr_albumRoot = nil;
__weak UIView *sgr_artistRoot = nil;

// Redesigned/Kit/SGRBridges.x: SGRField.m asks whether the player is opening or closing for its moving field.
BOOL SGRPlayerIsTransitioning(void) { return NO; }
void SGRObservePlayerTransition(id owner, void (^began)(id owner), void (^ended)(id owner)) {}

// Shared/AlbumQueue/AlbumQueueMenu.x: a tapped album header ⋯ records its album for the menu; no menu here.
void SGAlbumQueueMarkSource(UIView *view) {}

// The action-row fixture does not display About or a sheet.
void SGRArtistDressAbout(UIView *cell) {}
__weak UIView *sgr_sheetChromeRoot = nil;
void SGRWatchSheetPaint(UIView *root) {}
void SGRHoldClear(UIView *view) {}
#import "Redesigned/Artist/Artist.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Navigation/Links.h"
BOOL SGRHasLogo(NSString *artistID) { return NO; }
void SGRLoadLogo(NSString *artistID, void (^done)(UIImage *)) { if (done) done(nil); }
UIMenu *SGRLogoMenu(NSString *artistID, void (^changed)(void)) { return nil; }
NSString *SGRPlainID(NSString *identifier) { return identifier; }
NSString *SGURIString(id uri) { return [uri isKindOfClass:NSString.class] ? uri : nil; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) { }
SPTPlayerState *SGPlayerState(void) { return nil; }
BOOL SGOpenSpotifyURI(NSURL *uri) { return NO; }

// SGRBridges.x: no window of the mod's covers the harness's.
#import "Redesigned/Kit/SGRBridges.h"
NSNotificationName const SGRCoveringWindowDidChangeNotification = @"SGRCoveringWindowDidChange";
BOOL SGRCoveredByWindow(UIView *view) { return NO; }

// SGRRepaint.x, as above.
#import "Redesigned/Kit/SGRRepaint.h"
void SGRSetSheetPaintRoot(UIView *root) {}

// Settings/SGPage.m: the action row only asks whether a page is one of the mod's, and none here is.
#import "Settings/SGPage.h"
@implementation SGPage
@end

// Shared/Pixie/PixieDownloads.m: the picker is always there, and is main.m's test presenter.
#import "Shared/Pixie/PixieDownloads.h"
extern void SAPShowArtistDownloads(NSString *uri, NSString *name, UIViewController *presenter);
BOOL SGPixieCanShowArtistDownloads(void) { return YES; }
void SGPixieShowArtistDownloads(NSString *uri, NSString *name, UIViewController *presenter) { SAPShowArtistDownloads(uri, name, presenter); }
