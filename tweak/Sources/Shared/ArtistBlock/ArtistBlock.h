// Artist block: tracks by artists on the list are skipped as they come up (ArtistSkip.x). An artist
// is kept by URI, with the name it had when it was blocked, so a rename or a namesake changes nothing.
//
// Song block: single songs, blocked from their menu (SongBlockMenu.x) and skipped the same way, whether or not
// blocked artists are. A song is kept by its URI, which is known at once and offline, and by its ISRC, which
// Spotify's metadata gives: the same recording on another album has another URI and the same ISRC.
#import <UIKit/UIKit.h>

#define SGKeyArtistBlock @"spotifyglass.artistBlock"
#define SGKeyArtistBlockFeatured @"spotifyglass.artistBlock.featured"   // off: the main artist only
#define SGKeyArtistBlockList @"spotifyglass.artistBlock.list"
#define SGKeySongBlockList @"spotifyglass.artistBlock.songs"

extern NSString *const SGArtistURI;    // NSString, spotify:artist:…
extern NSString *const SGArtistName;   // NSString
// A blocked song: its URI and title under the two keys above, and its artist under this one.
extern NSString *const SGSongArtist;   // NSString
extern NSString *const SGSongISRC;     // NSString, none until Spotify has said it

NSArray<NSDictionary *> *SGBlockedArtists(void);
void SGBlockArtist(NSDictionary *artist);
void SGUnblockArtist(NSString *uri);
BOOL SGArtistBlocked(NSString *uri);

NSArray<NSDictionary *> *SGBlockedSongs(void);
// Skipped at once when it is the song playing.
void SGBlockSong(NSString *uri, NSString *title, NSString *artist);
// The recording: every copy of it on the list.
void SGUnblockSong(NSString *uri);
// By its URI, or its ISRC when that is known already.
BOOL SGSongBlocked(NSString *uri);
// The same with its ISRC asked for, on the main queue: at once when the URI settles it or no ISRC is on the list.
void SGAskSongBlocked(NSString *uri, void (^answer)(BOOL blocked));
// Asks for the ISRC of one blocked song that has none yet, the next one each time.
void SGFillSongISRCs(void);
// ArtistSkip.x: the song playing now as a blocked song is kept, nil when it is none (an episode, a local file, an ad).
NSDictionary *SGPlayingSong(void);
void SGSkipIfPlaying(NSString *uri);
// SongBlockMenu.x: Block This Song put into a song's menu that has Spotify's rows, for the redesign, which reads the
// sheet's rows before the sheet lays out.
void SGSongBlockInstall(UIViewController *menu);
// The song Spotify's menu is for, with the keys above, or nil. Asked once its rows are there.
NSDictionary *SGMenuSong(UIViewController *menu);
// The URI of the album or artist it is for, or nil, asked at the same time.
NSString *SGMenuCollection(UIViewController *menu);
// The lines of the sheet's heading: the title, then the artists.
NSArray<NSString *> *SGMenuHeading(UIViewController *menu);

// The artists of a track, the main one first, as dictionaries of the keys above.
NSArray<NSDictionary *> *SGArtistsOfTrack(id track);
// ArtistSkip.x: the artists of the track playing now, empty before the player has reported one.
NSArray<NSDictionary *> *SGPlayingArtists(void);

// The skips in a row, so a repeating list of nothing but blocked tracks does not skip for ever. Told of every
// track that comes up and whether it is blocked: YES when it is to be skipped. Past the limit the blocked
// track plays, and the next one is skipped again.
typedef struct { NSInteger skips; CFTimeInterval last; } SGSkipRun;
extern const NSInteger SGSkipsInARow;
BOOL SGSkipRunTakes(SGSkipRun *run, BOOL blocked, CFTimeInterval now);

UIViewController *SGArtistBlockSettingsPage(void);
