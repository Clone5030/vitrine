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
NSArray<UIFontDescriptor *> *SGCustomFontFaces(void) { return @[]; }
UIFontDescriptor *SGFontFaceNearest(NSArray<UIFontDescriptor *> *faces, UIFontWeight weight) { return nil; }
void SGRegisterCustomFont(NSSet<NSString *> *taken) {}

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
void SGRAlbumPickCover(NSString *albumID, UIView *asker, void (^done)(UIImage *)) { }
void SGRAlbumPickClip(NSString *albumID, UIView *asker, void (^done)(UIImage *, NSURL *)) { }
void SGRAlbumRemoveCover(NSString *albumID) { }
UIViewController *SGTopController(void) { return nil; }

#import "Redesigned/Kit/SGRHeaderInfo.h"
#import "Redesigned/Kit/SGRLogo.h"
#import "Redesigned/Kit/SGRDrawnCover.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
BOOL SGPlayerIsOpen(void) { return NO; }
// Only its picture: what draws one (SGRLogoPicture.m) and moves it is not in the mock.
@implementation SGRLogo
+ (instancetype)logoWithImage:(UIImage *)image {
    SGRLogo *logo = [self new];
    logo->_still = image;
    return logo;
}
@end
void SGRShowLogo(SGRHeaderInfo *info, SGRLogo *logo) { [info showTitleImage:logo.still]; }
// `logo`: the user has put a picture in the title's place, drawn at its tallest (64pt). It is read off the main thread, as theirs is.
BOOL SGRHasLogo(NSString *itemID) { return argument(@"logo"); }
void SGRLoadLogo(NSString *itemID, void (^done)(SGRLogo *)) {
    UIImage *logo = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(240, 120)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [UIColor.systemYellowColor setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 240, 120) cornerRadius:24] fill];
    }];
    dispatch_async(dispatch_get_main_queue(), ^{ done([SGRLogo logoWithImage:logo]); });
}
UIMenu *SGRLogoMenu(NSString *itemID, SGRHeaderInfo *info, void (^changed)(void)) { return nil; }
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

// What Apple Music says about the album (build.sh sends AlbumNote.m here). `note`: a note of two lines with more to it, and with
// `long-note` one of about four, at once; with `past` or `fling` at 4.8 s, once the page has been scrolled or moves. Otherwise the catalog is asked.
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/AnimatedArtwork/SGAlbumAbout.h"
void SGRHarnessAlbumAbout(NSString *artist, NSString *album, void (^done)(SGAlbumAbout *about, BOOL answered)) {
    BOOL longer = argument(@"long-note");
    if (!argument(@"note") && !longer) { SGMotionAlbumAbout(artist, album, done); return; }
    NSString *line = @"A sprawling farewell to the persona that made him one of the biggest stars in the world.";
    if (longer) line = [line stringByAppendingString:@" It closes a trilogy with synths, choirs and a cast of guests who come and go."];
    NSString *whole = argument(@"short") ? line : [line stringByAppendingString:@" The whole of it is longer."];
    SGAlbumAbout *about = [SGAlbumAbout aboutIn:@{@"genreNames": @[@"R&B"], @"editorialNotes": @{@"short": line, @"standard": whole}}];
    if (!argument(@"past") && !argument(@"fling")) { done(about, YES); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ done(about, YES); });
}

// The place kept of an album left part way, for `continue`. A tap on the line answers in the log.
#import "Shared/Player/SGAlbumPlaces.h"
#import "Shared/Player/PlayerState.h"
SGPlace *SGAlbumPlace(NSString *album) {
    return argument(@"continue") ? [SGPlace placeInContext:album track:@"spotify:track:1" title:@"I Can't Help It" seconds:134] : nil;
}
NSString *SGPlaceLine(SGPlace *place) { return [place.title stringByAppendingString:@", 2:14"]; }
NSString *SGPlaceSpoken(SGPlace *place) { return [place.title stringByAppendingString:@", 2 minutes, 14 seconds"]; }
void SGContinueAlbum(SGPlace *place) { NSLog(@"[harness] continue tapped"); }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {}
id SGPlayer(void) { return nil; }
NSString *SGURIString(id uri) { return [uri description]; }

// Redesigned/Playlist/PlaylistHeader.x: the side of a square cover, beside a disc or alone.
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRDiscView.h"
#import "Core/SGPrefs.h"
CGFloat SGRPlaylistSquareSide(CGFloat width, UIWindow *window) {
    return SGHidden(SGRKeyAlbumDisc) && !SGRFullBleedCovers() ? SGRDiscCoverSide(width, window.safeAreaInsets.top) : SGRSquareCoverSide(width);
}
