// The playlist redesign: Spotify's playlist page kept, with its controllers, its header and its list, and
// laid out the way the Music app lays a playlist out. Liked Songs and a playlist of the user's own are the
// same page (trees/clean/liked-songs/01.txt, own-playlist/01.txt: one FTPViewController, one
// SPTFreeTierPlaylistEncoreHeaderViewController), so one redesign covers all three. Album and artist pages
// are built by another framework and are left alone. The page of the songs the user liked by one artist
// (CollectionArtist_ArtistImpl) is the same header kit with no cover, like Liked Songs, and is given the same files
// and the artist's photo for a cover.
//
//     PlaylistField.x   the artwork field behind the whole page, the artwork it is read from, the flags
//                       the screen forces
//     PlaylistHeader.x  the header: the cover full bleed at the top dissolving into the field, the title,
//                       the creator and the length centered under it, and one row of glass controls --
//                       shuffle, a prominent Play capsule, add, and more where Spotify still has it
//     PlaylistChipsGlass.x  the chip rows over the first track on Liquid Glass from iOS 26, off until switched on
//     PlaylistLiked.x   the covers of Liked Songs, Local Files and the songs liked by one artist, which Spotify's
//                       headers have none of: their pictures, and each header's height made room for one
//     PlaylistRows.x    the track rows on the field with no surface of their own, rounded artwork, a
//                       hairline between them, and the curation pills collapsed unless Glass playlist chips is on
//     PlaylistMenu.x    Sort, Mix and Select, the curation pills the ⋯ menu does not already offer,
//                       put on that menu's own sheet
//
// Every hook installs only while Redesigned UI is on (SGRedesignedUI); the native look's do not then.
// Threading: main thread only.
#import <UIKit/UIKit.h>

@class SGRSearchDock, SGRArtworkField;
SGRSearchDock *SGRPlaylistSearchDock(UIViewController *controller);

// The page's list (trees/clean/playlist/02.txt:23).
extern NSString *const SGRPlaylistListIdentifier;
// PlaylistMenu.x. The row of curation pills over the first track (own-playlist/01.txt:33).
extern NSString *const SGRPlaylistCurationIdentifier;
// That row where `cell` is the one it belongs to, else nil.
UIView *SGRPlaylistCurationIn(UIView *cell);
// PlaylistRows.x. Whether that row is closed up, its pills standing on the ⋯ sheet instead: from iOS 26, unless Glass
// playlist chips is on. As of launch.
BOOL SGRPlaylistClosesCuration(void);
// The page keeps the curation row the cell `cell` is laying out, so the ⋯ sheet has Spotify's own Sort and
// Mix buttons to fire once the list has scrolled past them. Does nothing for any other cell.
void SGRPlaylistTakeCuration(UIView *cell);
// And keeps Spotify's own Sort button from the header's find-on-page toolbar, which sorts the same list
// and, unlike the pill, is in the header rather than in a cell the list reuses.
void SGRPlaylistTakeSort(UIView *page, UIView *button);
BOOL SGRPlaylistMatchesSortRow(NSString *sortTitle, NSString *title, NSString *identifier);
UIView *SGRPlaylistMoreSortSource(UIView *more, NSString **title, BOOL *visible);
BOOL SGRPlaylistPlaceSort(UIView *page, UIView *headerButton, UIView *moreButton, UIViewController *header);
// An in-flight pull preview consumed only by the playlist's native find page.
UIView *SGRPlaylistPendingPullPreview(UIWindow *window);
void SGRPlaylistConsumePullPreview(UIWindow *window, UIView *preview);
void SGRPlaylistHoldPullBackdrop(UIView *preview, BOOL hold);
void SGRPlaylistReleasePullBackdrop(UIView *preview, BOOL animated);
void SGRPlaylistFindDidReturn(UIView *page);

// The playlist page `view` is on, or nil: SPTFreeTierPlaylistEncoreHeaderViewController's own view, the one
// the tree names PL.Header, for anything under the header, and FTPViewController's view for the list.
UIViewController *SGRPlaylistHeaderOf(UIView *view);

// Its SPTEntityHeaderViewController, which follows the list.
@protocol SGPlaylistHeaderScroll
- (void)forceLayoutUpdate;
@end

// Its header controller: the least height the header may have, which has the status bar in it.
@protocol SGPlaylistHeaderLeast
@property (nonatomic, readonly) double minimumHeaderHeight;   // counted anew
- (void)headerHeightDidChange:(double)minimum;                // keeps it, and does nothing for the one it has
@end

// What SPTFreeTierPlaylistEncoreHeaderViewController keeps of its header's height (9.2.10).
@protocol SGPlaylistHeaderHeights
@property (nonatomic) double fullHeaderHeight;
@property (nonatomic, readonly) double topAccessoryViewHeight;
@property (nonatomic, readonly) NSLayoutConstraint *layoutGuideHeightConstraint;
@property (nonatomic, weak, readonly) UIScrollView *parentScrollView;
@property (nonatomic, weak, readonly) id<SGPlaylistHeaderScroll> entityHeaderViewController;
@property (nonatomic, readonly) id<SGPlaylistHeaderLeast> headerController;
- (void)update;
@end

NSString *SGRPlaylistFormatListType(UIViewController *headerVC);
BOOL SGRPlaylistIsLikedSongs(UIViewController *headerVC);
// The page `view` is on -- FTPViewController's own view, the one the field and the pinned ⋯ belong to --
// or nil when it is on no playlist page.
UIView *SGRPlaylistPageOf(UIView *view);

// PlaylistField.x. The field belongs to the page `view` is on, found by walking up from it, so two playlist
// pages on the navigation stack keep a field each.
//
// The color the page's field is showing, SGRNeutralField() before one has been read: what the header's
// cover has to dissolve into for there to be no seam.
UIColor *SGRPlaylistFieldColor(UIView *view);
// The field of the page `view` is on.
SGRArtworkField *SGRPlaylistFieldOn(UIView *view);
// The cover of the page `view` is on, for its field to take its color from. The same image again is a no-op.
void SGRPlaylistSetArtwork(UIView *view, UIImage *image);
// The page `view` is on has no cover to wait for, or one still being downloaded: shown now rather than after the field's limit.
void SGRPlaylistShowPage(UIView *view);

// PlaylistChipsGlass.x. Liked Songs' genres and a playlist's chips on Liquid Glass, from iOS 26. Off until switched on; read at launch.
#define SGRKeyPlaylistGlassChips @"spotifyglass.redesign.playlist.glassChips"
// PlaylistMenu.x. Whether the page's header has a Sort button of its own.
BOOL SGRPlaylistHeaderHasSort(UIView *page);
// PlaylistSortChip.x. The header has just got it, so the Sort chip of `curation`, the page's row of chips, goes.
void SGRPlaylistSortPlaced(UIView *curation);
// PlaylistSelect.x. The row over the tab bar that `tile`, one of Select mode's, is in; nil for any other chip.
UIView *SGRPlaylistSelectHost(UIView *tile);
// Whether Select mode is on, by `chip`, Spotify's Select. The chip is what ends the mode before a song is picked: the tiles,
// ✕ with them, come with the first one.
BOOL SGRPlaylistSelecting(UIView *chip);
// PlaylistChipsGlass.x. The pane that Glass playlist chips put behind `chip`, nil without one.
UIView *SGRPlaylistChipGlass(UIView *chip);
// PlaylistAddSongs.x and Album/AlbumLocalRows.m. The square of a playlist's Add songs row, and that of Local Files' Import row, on
// Liquid Glass, from iOS 26. Off until switched on; read at launch. Below iOS 26 Add songs has its glass circle whatever this says.
#define SGRKeyGlassAddButtons @"spotifyglass.redesign.playlist.glassAddButtons"

CGFloat SGRPlaylistRestingOffset(UIScrollView *list);

// PlaylistLiked.x. Whether the header's view model is Liked Songs'; whether it is one of the pages given a cover
// (Liked Songs, Local Files); and that cover. Liked Songs' is drawn here until Spotify's picture is in, when `layout`,
// the header asking, is laid out again; Local Files' is nil when its folder could not be drawn.
BOOL SGRPlaylistModelIsLiked(id model);
BOOL SGRPlaylistModelHasDrawnCover(id model);
UIImage *SGRPlaylistDrawnCover(id model, UIView *layout);
// Whether the header's controller is Your Episodes', which is given SGRYourEpisodesCover (SGRDrawnCover.h).
BOOL SGRPlaylistIsYourEpisodes(id controller);
// The colors of Liked Songs' cover: 0, the default, is Spotify's picture; 1 to 5 are gradients of the mod's and 6 one
// from the accent color, each drawn here with no download.
#define SGRKeyLikedColors @"spotifyglass.redesign.liked.colors"
// The drawn cover with the colors of `index`, `side` across; 0 is Spotify's colors.
UIImage *SGRLikedSongsPicture(NSInteger index, CGFloat side);
// The drawn cover in the stored colors, 640 across, Spotify's two for 0; nil when it could not be drawn. Main thread only.
UIImage *SGRLikedSongsCover(void);
// LikedCovers.x: the stored colors changed, so every other cover of Liked Songs in the app goes from `before` to `now`.
void SGRLikedCoversChanged(UIImage *before, UIImage *now);
// A picture came in or the stored colors changed: the headers waiting for one or showing Liked Songs' are laid out again.
void SGRLikedSongsCoverChanged(void);
// The photo of the artist whose liked songs the header with the content view `root` is of: nil while it is being fetched,
// when `layout` is laid out again as it arrives, and Liked Songs' picture when there is none to be had.
UIImage *SGRPlaylistArtistPhoto(UIView *root, UIView *layout);
// Raises by `room` the heights Spotify fixed in a header whose content is `height` tall under a find bar of `bar`.
void SGRPlaylistRaiseFixed(UIView *layout, CGFloat height, CGFloat bar, CGFloat room);
// The rest of the room made for it, from the header's pass: `bar` is the holder of the find bar, which is then
// shown only while `list` is pulled down. -Scrolled is the list's own pass; -Pull is how far it is pulled down.
void SGRPlaylistLikedFit(UIView *layout, UIScrollView *list, UIView *bar);
void SGRPlaylistLikedScrolled(UIScrollView *list);
CGFloat SGRPlaylistLikedPull(UIScrollView *list, CGFloat bar);
// The same room in the header of the songs liked by one artist, whose content view is `root`.
void SGRPlaylistArtistFit(UIView *root, UIView *layout, UIScrollView *list);
// Takes that page's list to its top if it opened short of it, while the page is opening.
void SGRPlaylistArtistSettle(UIScrollView *list, UIView *root);
// The gap over that page's first song made an album's, and how many songs and releases it lists, nil before it has any.
void SGRPlaylistArtistTighten(UITableView *list, UIView *layout);
NSString *SGRPlaylistArtistCount(UITableView *list);
// From the list's pass: lays that `layout`, the header, out again when the number of rows has changed.
void SGRPlaylistArtistListed(UITableView *list);
// PlaylistHeader.x. The list of a page with a drawn cover was scrolled, and the cover follows; `bar` is the height of the
// find bar over the header, 0 where there is none. Does nothing for a list whose page has no such cover.
void SGRPlaylistCoverScrolled(UIScrollView *list, CGFloat bar);
void SGRPlaylistSquareScrolled(UIScrollView *list);
// The side of the square cover in a page `width` wide, in `window` (nil for the one on screen).
CGFloat SGRPlaylistSquareSide(CGFloat width, UIWindow *window);
// PlaylistWide.x. The margins of the page's list beside the pane of two columns, or Spotify's own back on one.
void SGRPlaylistWideMargins(UIScrollView *list);
