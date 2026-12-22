// What the harness does not compile: the accent hook (SGRAccent.x) and the repaint hook (SGRRepaint.x).
#import <UIKit/UIKit.h>
UIColor *SGRAccentColor(void) { return nil; }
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

// PlaylistLiked.x: no drawn covers, so Liked Songs is a page with no artwork.
#import "Redesigned/Playlist/Playlist.h"
BOOL SGRPlaylistModelIsLiked(id model) { return NO; }
BOOL SGRPlaylistModelHasDrawnCover(id model) { return NO; }
UIImage *SGRPlaylistDrawnCover(id model, UIView *layout) { return nil; }
UIImage *SGRPlaylistArtistPhoto(UIView *root, UIView *layout) { return nil; }
void SGRPlaylistLikedFit(UIView *layout, UIScrollView *list, UIView *bar) {}
void SGRPlaylistLikedScrolled(UIScrollView *list) {}
CGFloat SGRPlaylistLikedPull(UIScrollView *list, CGFloat bar) { return 0; }
void SGRPlaylistArtistFit(UIView *root, UIView *layout) {}
void SGRPlaylistArtistSettle(UIScrollView *list, UIView *root) {}
void SGRPlaylistArtistTighten(UITableView *list, UIView *layout) {}
NSString *SGRPlaylistArtistCount(UITableView *list) { return nil; }
void SGRPlaylistArtistListed(UITableView *list) {}

// PlaylistBar.x, the sort and search dropdowns, the glass morph and the find pull hint: not exercised here.
#import "Redesigned/ContextMenu/ContextMenu.h"
#import "Redesigned/Kit/SGRGlassMotion.h"
#import "Redesigned/Kit/SGRSearchDock.h"
NSString *SGRPlaylistFormatListType(UIViewController *headerVC) { return nil; }
void SGRNotePlaylistSortSource(UIView *button) {}
BOOL SGROpenLegacyPlaylistSort(UIView *anchor, UIView *nativeSource) { return NO; }
void SGRGlassNoteLeaving(UIView *view) {}
void SGRGlassMorphFromLeaving(UIView *to, SGRGlassMaker glass) {}
void SGRStyleSearchPullHint(UIView *hint, const void *paneKey, const void *dimKey) {}
void SGRLayoutSearchPullHint(UIView *hint, UIImageView *glyph, UILabel *label, CGRect frame, BOOL expanded,
                             const void *paneKey, const void *dimKey) {}
