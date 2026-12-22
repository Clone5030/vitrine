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
#import "Settings/SGPage.h"
// An id, as a real album page has one. `own` on the launch line: the album has a picture of the user's own.
static BOOL argument(NSString *name) { return [NSProcessInfo.processInfo.arguments containsObject:name]; }
NSString *SGRAlbumIDOf(UIView *page) { return @"harness"; }
BOOL SGRAlbumHasCover(NSString *albumID) { return argument(@"own"); }
void SGRAlbumLoadCover(NSString *albumID, void (^done)(UIImage *, NSURL *)) {
    UIImage *own = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(300, 300)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [UIColor.systemOrangeColor setFill];
        UIRectFill(CGRectMake(0, 0, 300, 300));
        [UIColor.systemIndigoColor setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(50, 30, 200, 200)] fill];
    }];
    done(own, nil);
}
// build.sh renames UIKit's Reduce Motion to this, so `reduce` on the launch line turns it on for the harness alone.
BOOL SGRHarnessReduceMotion(void) { return argument(@"reduce"); }
void SGRAlbumPickCover(NSString *albumID, void (^done)(UIImage *)) { }
void SGRAlbumPickClip(NSString *albumID, void (^done)(UIImage *, NSURL *)) { }
void SGRAlbumRemoveCover(NSString *albumID) { }
UIViewController *SGTopController(void) { return nil; }

#import "Redesigned/Kit/SGRLogo.h"
#import "Redesigned/Kit/SGRDrawnCover.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
BOOL SGPlayerIsOpen(void) { return NO; }
BOOL SGRHasLogo(NSString *itemID) { return NO; }
void SGRLoadLogo(NSString *itemID, void (^done)(UIImage *)) { if (done) done(nil); }
UIMenu *SGRLogoMenu(NSString *itemID, void (^changed)(void)) { return nil; }
UIImage *SGRLocalFilesCover(void) { return nil; }
void SGSpotifyShowCover(NSString *showURI, void (^done)(UIImage *)) { if (done) done(nil); }

// AlbumCounts.m, AlbumLocalRows.m and ShowPage.x: the mock is an album with no play counts, not Local Files or a show.
void SGRAlbumAskCounts(UIView *page, NSString *albumID) {}
NSString *SGRAlbumCountOf(UIView *page, UIView *row, BOOL *coming) { *coming = NO; return nil; }
UIView *SGRAlbumLayCount(UIView *row, UILabel *artists, NSString *text, CGFloat end) { return nil; }
BOOL SGRAlbumGlassImport(UICollectionViewCell *cell) { return NO; }
BOOL SGRAlbumLocalLineChanged(UIView *artists) { return NO; }
CGFloat SGRAlbumPlaceLocalRow(UIView *row, UIView *title, UIView *artists) { return 0; }
void SGRShowDressPage(UIView *page) {}
BOOL SGRShowDressRow(UICollectionViewCell *cell, UIView *row) { return NO; }
