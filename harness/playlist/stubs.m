// What the harness does not compile: the accent hook (SGRAccent.x) and the repaint hook (SGRRepaint.x).
#import <UIKit/UIKit.h>
UIColor *SGRAccentColor(void) { return nil; }
BOOL SGRAccentSwap(CGFloat *r, CGFloat *g, CGFloat *b) { return NO; }
__weak UIView *sgr_nowPlayingRoot = nil;
NSHashTable<UIView *> *sgr_nowPlayingPainted = nil;
__weak UIView *sgr_lyricsCardRoot = nil;
__weak UIView *sgr_lyricsPageRoot = nil;
__weak UIView *sgr_playlistRoot = nil;

// Redesigned/Kit/SGRBridges.x: SGRField.m asks whether the player is opening or closing for its moving field.
BOOL SGRPlayerIsTransitioning(void) { return NO; }
void SGRObservePlayerTransition(id owner, void (^began)(id owner), void (^ended)(id owner)) {}

// Shared/AlbumQueue/AlbumQueueMenu.x: a tapped album header ⋯ records its album for the menu; no menu here.
void SGAlbumQueueMarkSource(UIView *view) {}

// SGRRepaint.x, the layer hooks that keep a glassed sheet clear of Spotify's grey: the harness has no Spotify sheet.
__weak UIView *sgr_sheetChromeRoot = nil;
void SGRWatchSheetPaint(UIView *root) {}
void SGRHoldClear(UIView *view) {}

// What PlaylistHeader.x, PlaylistMenu.x and the Kit call in files the harness does not compile: no lyrics page covers
// the page, no glass morph, no pull hint and no sort sheet here.
#import "Redesigned/Kit/SGRBridges.h"
#import "Redesigned/Kit/SGRGlassMotion.h"
NSNotificationName const SGRCoveringWindowDidChangeNotification = @"SGRCoveringWindowDidChange";
BOOL SGRCoveredByWindow(UIView *view) { return NO; }
void SGRGlassNoteLeaving(UIView *view) {}
void SGRGlassMorphFromLeaving(UIView *to, SGRGlassMaker glass) {}
void SGRStyleSearchPullHint(UIView *hint, const void *paneKey, const void *dimKey) {}
void SGRLayoutSearchPullHint(UIView *hint, UIImageView *glyph, UILabel *label, CGRect frame, BOOL expanded,
                             const void *paneKey, const void *dimKey) {}
void SGRNotePlaylistSortSource(UIView *button) {}
BOOL SGRPlaylistSelecting(UIView *chip) { return ((UIControl *)chip).selected; }
UIView *SGRPlaylistSelectHost(UIView *tile) { return nil; }
BOOL SGROpenLegacyPlaylistSort(UIView *anchor, UIView *nativeSource) { return NO; }
void SGRSetSheetPaintRoot(UIView *root) {}
NSString *SGRPlaylistFormatListType(UIViewController *headerVC) { return nil; }
// The accent as SGRAccent.x reads it, its hooks apart.
NSInteger SGRAccentRGB(void) {
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:@"spotifyglass.redesign.accent"];
    return stored ? [stored integerValue] : 0x37F200;
}
// Spotify's glyphs: the system's heart stands in, as SGRGlyphCover takes it on a Spotify without the glyph.
UIView *SGTabIconView(NSString *name, BOOL symbol, UIColor *color) {
    UIImageView *view = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol ? name : @"heart.fill"]];
    view.tintColor = color;
    view.contentMode = UIViewContentModeScaleAspectFit;
    return view;
}
NSString *SGTabIconSymbolName(UIView *icon) { return nil; }
// MSHookMessageEx, as the hooks on a header controller's height use it: the mock has neither class.
void MSHookMessageEx(Class cls, SEL sel, IMP replacement, IMP *original) {}
// The id check of SGRPhotoPick.m, asked only for an artist's photo, which the harness shows none of.
NSString *SGRPlainID(NSString *identifier) { return nil; }

// Kit/SGRPlainCheck.x: Save button is Circle, as it is by default. HARNESS_SAVE=plain or star is another look.
static NSString *saveLook(void) { return NSProcessInfo.processInfo.environment[@"HARNESS_SAVE"]; }
BOOL SGRPlainCheckOn(void) { return saveLook() != nil; }
NSString *SGRSaveSymbol(BOOL saved) {
    if ([saveLook() isEqualToString:@"star"]) return saved ? @"star.fill" : @"star";
    return saved ? @"checkmark" : @"plus";
}
void SGRBounceCheck(UIImageView *check) {}

// LibraryPinnedRow.x: no pinned row.
BOOL SGRLibraryPinnedRowAvailable(void) { return NO; }

// NowPlayingBar/NowPlayingBar.x: no now playing bar.
CGRect SGRNowPlayingCardFrameIn(UIView *host, CGFloat *radius) { return CGRectNull; }
CGFloat SGRNowPlayingBarInlineShift(void) { return 0; }
void SGRRowPlaceMore(UIView *row, UIView *title) {}
