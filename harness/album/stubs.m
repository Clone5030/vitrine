// What the harness does not compile: the accent hook (SGRAccent.x) and the repaint hook (SGRRepaint.x).
#import <UIKit/UIKit.h>
UIColor *SGRAccentColor(void) { return nil; }
__weak UIView *sgr_nowPlayingRoot = nil;
NSHashTable<UIView *> *sgr_nowPlayingPainted = nil;
__weak UIView *sgr_lyricsCardRoot = nil;
__weak UIView *sgr_lyricsPageRoot = nil;
__weak UIView *sgr_playlistRoot = nil;
__weak UIView *sgr_albumRoot = nil;
__weak UIView *sgr_sheetChromeRoot = nil;
void SGRWatchSheetPaint(UIView *root) {}
void SGRHoldClear(UIView *view) {}

// Pages/PageBar.m: the harness has no Spotify navigation controller.
void SGRClearPageNavigationAppearance(UIViewController *page) {}
void SGRGlassChip(UIView *chip, UIView *fill, BOOL selected, const void *key) {}

// Redesigned/Kit/SGRBridges.x: SGRField.m asks whether the player is opening or closing for its moving field.
BOOL SGRPlayerIsTransitioning(void) { return NO; }
void SGRObservePlayerTransition(id owner, void (^began)(id owner), void (^ended)(id owner)) {}

// Shared/Fonts/FontImport.m: no font of the user's own in the harness.
NSString *SGRegisterCustomFont(void) { return nil; }

// MotionSources.m: Apple Music is on, as it is by default.
BOOL SGMotionAppleMusicOn(void) { return YES; }

// Shared/AlbumQueue/AlbumQueueMenu.x: a tapped album header ⋯ records its album for the menu; no menu here.
void SGAlbumQueueMarkSource(UIView *view) {}
#import "Redesigned/Album/Album.h"
#import "Settings/SGPageStyle.h"
NSString *SGRAlbumIDOf(UIView *page) { return nil; }
BOOL SGRAlbumHasCover(NSString *albumID) { return NO; }
void SGRAlbumLoadCover(NSString *albumID, void (^done)(UIImage *, NSURL *)) { if (done) done(nil, nil); }
void SGRAlbumPickCover(NSString *albumID, void (^done)(UIImage *)) { }
void SGRAlbumPickClip(NSString *albumID, void (^done)(UIImage *, NSURL *)) { }
void SGRAlbumRemoveCover(NSString *albumID) { }
UIViewController *SGTopController(void) { return nil; }
