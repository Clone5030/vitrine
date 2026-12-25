// What the harness does not compile: the accent hook (SGRAccent.x) and the repaint hook (SGRRepaint.x).
#import <UIKit/UIKit.h>
UIColor *SGRAccentColor(void) { return nil; }
BOOL SGRAccentSwap(CGFloat *r, CGFloat *g, CGFloat *b) { return NO; }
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
#import "Redesigned/Kit/SGRHeaderInfo.h"
#import "Redesigned/Kit/SGRLogo.h"
// Only its picture: what draws one (SGRLogoPicture.m) and moves it is not in the mock.
@implementation SGRLogo
+ (instancetype)logoWithImage:(UIImage *)image {
    SGRLogo *logo = [self new];
    logo->_still = image;
    return logo;
}
@end
void SGRShowLogo(SGRHeaderInfo *info, SGRLogo *logo) { [info showTitleImage:logo.still]; }
BOOL SGRHasLogo(NSString *artistID) { return NO; }
void SGRLoadLogo(NSString *artistID, void (^done)(SGRLogo *)) { if (done) done(nil); }
UIMenu *SGRLogoMenu(NSString *artistID, SGRHeaderInfo *info, void (^changed)(void)) { return nil; }
NSString *SGRPlainID(NSString *identifier) { return identifier; }
NSString *SGURIString(id uri) { return [uri isKindOfClass:NSString.class] ? uri : nil; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) { }
SPTPlayerState *SGPlayerState(void) { return nil; }
BOOL SGOpenSpotifyURI(NSURL *uri) { return NO; }

// Shared/Pixie/PixieDownloads.m: the picker is always there, and is main.m's test presenter.
#import "Shared/Pixie/PixieDownloads.h"
extern void SAPShowArtistDownloads(NSString *uri, NSString *name, UIViewController *presenter);
BOOL SGPixieCanShowArtistDownloads(void) { return YES; }
void SGPixieShowArtistDownloads(NSString *uri, NSString *name, UIViewController *presenter) { SAPShowArtistDownloads(uri, name, presenter); }

// Album/AlbumRows.x: the harness has no song rows with ⋯.
void SGRRowPlaceMore(UIView *row, UIView *title) {}

// Pages/PageBar.m: the harness has no Spotify navigation controller.
void SGRClearPageNavigationAppearance(UIViewController *page) {}
