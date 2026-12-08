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
BOOL SGRArtistHasLogo(NSString *artistID) { return NO; }
void SGRArtistLoadLogo(NSString *artistID, void (^done)(UIImage *)) { if (done) done(nil); }
void SGRArtistPickLogo(NSString *artistID, void (^done)(void)) { }
void SGRArtistRemoveLogo(NSString *artistID) { }
BOOL SGRArtistLogoIsWhite(NSString *artistID) { return NO; }
void SGRArtistSetLogoWhite(NSString *artistID, BOOL white) { }
NSString *SGRPlainID(NSString *identifier) { return identifier; }
NSString *SGURIString(id uri) { return [uri isKindOfClass:NSString.class] ? uri : nil; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) { }
SPTPlayerState *SGPlayerState(void) { return nil; }
BOOL SGOpenSpotifyURI(NSURL *uri) { return NO; }
