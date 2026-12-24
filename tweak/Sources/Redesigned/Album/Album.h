// The album redesign: Spotify's album page kept, with its header, its track list and its controls, and laid
// out the way the Music app lays an album out -- the same page the playlist redesign gives a playlist, so
// the two read as one app.
//
// The album page is not the playlist's. It is built by the Creative Work Platform out of the element
// framework (trees/clean/album/01.txt: CreativeWorkPlatform.CreativeWorkTemplateView, a header element over
// one list), its header is a column of stack views rather than a plain block, and its play and shuffle
// float over the page instead of scrolling with the header. So none of Redesigned/Playlist/ is shared: only
// the Kit is, which is what keeps the look the same.
//
//     AlbumField.x     the artwork field behind the whole page, the artwork it is read from, the flags the
//                      screen forces
//     AlbumHeader.x    the header: the cover full bleed at the top dissolving into the field, and the Kit's
//                      SGRHeaderInfo over it -- title, artist, kind and date, shuffle, a white Play, add
//     AlbumCover.m     the picture the user picks for one album, stored by its id, shown by the header
//     AlbumRows.x      the track rows on the field with no surface of their own and a hairline between them,
//                      and no artist line where it only repeats the album's (AlbumCredits.m decides)
//     AlbumCounts.m    how often each track was played, on its second line
//     AlbumLocalRows.m the rows of a Local Files on this template, placed as a playlist's are
//     AlbumNote.m      Apple Music's note about the album, under the header's buttons, and its genre
//     AlbumContinue.m  the line that goes on with an album left part way
//     ShowPage.x       a podcast's page, on the same template: its tabs and its episodes' rows
//     AlbumSections.x  everything under the tracks dropped but the album's own line and its copyright: no
//                      more by the artist, no videos, no concerts, no merch, no you might also like, each
//                      back once its switch is off
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

// Apple Music's animated cover at the top of an album; on until switched off (AlbumSettings.m).
#define SGRKeyAlbumMotion @"spotifyglass.redesign.album.motion"
UIViewController *SGRAlbumSettingsPage(void);
// AlbumHeader.x. The square cover with a CD of it slid out from behind; off until switched on. While on it wins over
// Full bleed covers on an album's page.
#define SGRKeyAlbumDisc @"spotifyglass.redesign.album.disc"

// AlbumNote.m. What Apple Music writes about the album, and its genre before the kind in the header; on until switched off.
#define SGRKeyAlbumNotes @"spotifyglass.redesign.album.notes"
// Asks once for each album the page shows; `arrived` runs when something came for the album still on it. The switch is
// read here.
void SGRAlbumAskAbout(UIView *page, NSString *artist, NSString *album, void (^arrived)(void));
// The genre of the album on the page, nil before it is known.
NSString *SGRAlbumGenre(UIView *page);
// What came for the album on the page, nil before it has. The header draws its teaser (AlbumHeader.x).
@class SGAlbumAbout;
SGAlbumAbout *SGRAlbumAboutOf(UIView *page);
// The whole note in a sheet; nothing without one.
void SGRAlbumShowNote(UIView *page);

// AlbumContinue.m. Puts the line that goes on with an album left part way under the buttons, once for each album `info` shows.
@class SGRHeaderInfo;
void SGRAlbumOfferContinue(SGRHeaderInfo *info, NSString *albumURI);

// AlbumSections.x. The sections under the tracks, one switch each, all dropped until switched on (the key
// stores the hiding, SGHiddenAtFirstRow); the last is every section none of the others names.
#define SGRKeyAlbumHideMoreBy @"spotifyglass.redesign.album.hide.moreBy"
#define SGRKeyAlbumHideVideos @"spotifyglass.redesign.album.hide.videos"
#define SGRKeyAlbumHideConcerts @"spotifyglass.redesign.album.hide.concerts"
#define SGRKeyAlbumHideMerch @"spotifyglass.redesign.album.hide.merch"
#define SGRKeyAlbumHideYouMightLike @"spotifyglass.redesign.album.hide.youMightLike"
#define SGRKeyAlbumHideOther @"spotifyglass.redesign.album.hide.other"

// AlbumRows.x. A track row's artist line goes when it only repeats the album's artist, with the explicit badge
// moved up beside the title where it fits, until Artist under every track is switched on (AlbumSettings.m).
#define SGRKeyAlbumHideTrackArtists @"spotifyglass.redesign.album.hide.trackArtists"
// AlbumRows.x. Each track row's number at its leading edge, as the Music app has it; on until switched off
// (AlbumSettings.m).
#define SGRKeyAlbumTrackNumbers @"spotifyglass.redesign.album.trackNumbers"
// AlbumCounts.m. How often each track was played on Spotify, on its second line; off until switched on.
#define SGRKeyAlbumPlayCounts @"spotifyglass.redesign.album.playCounts"
// Asks once for each album the page shows, and lays the rows out again when the answer came. The switch is read here.
void SGRAlbumAskCounts(UIView *page, NSString *albumID);
// The count of the row's track, written out, or nil. `coming` says the page still waits for its counts.
NSString *SGRAlbumCountOf(UIView *page, UIView *row, BOOL *coming);
// The text from where the row's artists start to `end`, both in the row's coordinates. The label stays on the row and is
// hidden to take the count off again.
UIView *SGRAlbumLayCount(UIView *row, UILabel *artists, NSString *text, CGFloat end);
// AlbumRows.x. Puts a track row's ⋯ at the trailing edge at the accessibility text sizes, on an artist's and a playlist's page too. `title` is
// a view in the row that ⋯ is not in.
void SGRRowPlaceMore(UIView *row, UIView *title);

// AlbumRows.x. Lays the page's track rows out again.
void SGRAlbumLayRows(UIView *page);
// The album's artist as the header of the page `view` is on shows it, for the rows to compare theirs with. A
// change lays the page's track rows out again; the same artist again is a no-op.
void SGRAlbumSetArtist(UIView *view, NSString *artist);
// AlbumCredits.m. Whether a row's artist line says nothing the album's header does not: it is the album's
// artist, or the album's artist and the guests the title names after "feat.", "ft.", "featuring" or "with".
BOOL SGRCreditRepeatsAlbum(NSString *albumArtist, NSString *rowArtist, NSString *title);

// AlbumHeader.x. Whether the page is Local Files, which some accounts have on this template. Kept on the page once known.
BOOL SGRAlbumIsLocalFiles(UIView *page);
// Whether the page is a podcast's, with its episodes.
BOOL SGRAlbumIsShow(UIView *page);
// ShowPage.x. The podcast page's tabs as a segmented control over Spotify's, and its trailer's card in the page's color.
void SGRShowDressPage(UIView *page);
// ShowPage.x. Lays an episode's row out the redesign's way; NO for any other row.
BOOL SGRShowDressRow(UICollectionViewCell *cell, UIView *row);
// AlbumLocalRows.m. Moves a view by a transform, written only when it is another one.
void SGRAlbumMove(UIView *view, CGFloat x, CGFloat y);
// AlbumLocalRows.m. Places a Local Files row, laid out already, as a playlist's: `title` is its TitleView, `artists` the
// label with the artists. Returns the room its cover takes before the text, 0 without one.
CGFloat SGRAlbumPlaceLocalRow(UIView *row, UIView *title, UIView *artists);
// Whether that placed the row `title` (its TitleView) is in.
BOOL SGRAlbumIsLocalTitle(UIView *title);
// The Import row's square in `cell` on glass, as a playlist's Add songs is (SGRKeyGlassAddButtons, Playlist/Playlist.h). Nothing
// for a cell without one. Returns whether the switch is on.
BOOL SGRAlbumGlassImport(UICollectionViewCell *cell);
// Whether the badges before `artists` take other room than when the row was placed; NO for a row that never was.
BOOL SGRAlbumLocalLineChanged(UIView *artists);

// The album page `view` is on, or nil: the CreativeWorkTemplateView that carries the header, the list and
// the two floating controls (trees/clean/album/01.txt:22).
UIView *SGRAlbumPageOf(UIView *view);

// AlbumField.x. The field belongs to the page `view` is on, found by walking up from it, so two album pages
// on the navigation stack keep a field each.
//
// The color the page's field is showing, SGRNeutralField() before one has been read: what the header's
// cover has to dissolve into for there to be no seam.
UIColor *SGRAlbumFieldColor(UIView *view);
// The cover of the page `view` is on, for its field to take its color from. The same image again is a no-op.
void SGRAlbumSetArtwork(UIView *view, UIImage *image);
// The color Spotify picked for the album, read off the wash it paints behind the header: the field shows it
// until the cover's own main color has been read, and not after.
void SGRAlbumSetSpotifyColor(UIView *view, UIColor *color);
// The page comes in whole once its cover has been read (Kit/SGRField.h). Called from the album header's pass
// only, so a podcast's episode page, the same template with no cover for the field to read, is never held.
void SGRAlbumHoldPage(UIView *page);

void SGRAlbumClearNavigationBar(UIView *page);

// AlbumCover.m. The picture the user picked for an album, stored by the album's base-62 id.
// The id of the album page `page` is, or nil before its controller has the URI or when it is not an album's. Reads the
// controllers above the page by reflection, so not for a layout pass.
NSString *SGRAlbumIDOf(UIView *page);
BOOL SGRAlbumHasCover(NSString *albumID);
// Decoded off the main thread; `done` runs on the main thread, with nil when there is no picture or it cannot be read, and
// the video beside the picture, if there is one.
void SGRAlbumLoadCover(NSString *albumID, void (^done)(UIImage *image, NSURL *clip));
// The system photo picker; `done` gets the stored picture, and an alert shows only while `asker` does (Kit/SGRPhotoPick.h).
void SGRAlbumPickCover(NSString *albumID, UIView *asker, void (^done)(UIImage *image));
// The system video picker; `done` gets the video's first frame and the stored copy (Kit/SGRPhotoPick.h).
void SGRAlbumPickClip(NSString *albumID, UIView *asker, void (^done)(UIImage *still, NSURL *clip));
// The picture and the video; a pick of them still being scaled is dropped.
void SGRAlbumRemoveCover(NSString *albumID);
