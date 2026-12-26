// Moving artwork for a track: its Canvas, or Apple Music's animated album cover where the album has one,
// and for the lock screen, failing both, the cover over a moving blur of itself (SGFluidClip.h).
// SGMotionCatalog.m looks covers and logos up in Apple Music's catalog. SGMotionStore.m keeps every video
// as a local file, the form the system's lock screen takes.
#import <UIKit/UIKit.h>

// What the lock screen fills the screen with, stored as the index of SGLockArtwork. It took over from the
// Moving artwork switch, whose key is moved onto it once: on is Moving artwork, off is Off.
#define SGKeyLockScreenArtwork @"spotifyglass.lockscreen.artwork"
#define SGKeyLockScreenMotion @"spotifyglass.lockscreen.motion"
typedef NS_ENUM(NSInteger, SGLockArtwork) {
    SGLockArtworkOff = 0,
    SGLockArtworkMotion,   // the Canvas, else Apple Music's animated cover (LockScreenMotion.x)
    SGLockArtworkLyrics,   // a clip per line of lyrics (Shared/LockScreenLyrics/LyricsArtwork.x)
    SGLockArtworkEverySong,   // Moving artwork, else the cover over a moving blur of it (LockScreenMotion.x)
    // The lyrics over the moving artwork, else Lyrics: LockScreenMotion.x finds the clip, LyricsArtwork.x
    // draws the lines over it.
    SGLockArtworkMotionLyrics,
};
// Off below iOS 26, which has no animated artwork on the lock screen.
SGLockArtwork SGLockScreenArtwork(void);
NSString *SGLockScreenArtworkSummary(void);   // the choice's name, beside the root page's row
// Below iOS 26 with a jailbreak: the song's Canvas, or Apple Music's animated cover, in place of the lock screen's own
// large cover (a tap on its player's cover opens it), by Vitrine Addon in SpringBoard (Shared/Haptics/SGHapticRelay.h).
// Off until switched on.
#define SGKeyLockCoverAddon @"spotifyglass.lockscreen.cover.addon"
// The song's lyrics over that Canvas, drawn live as the lyrics page draws them (LockScreenAddonLyrics.x), with a button
// in the lock screen player's header, in the place of its small cover while the large one is open, between them and the
// Canvas. On until switched off; nothing shows until the Canvas switch is on too, and nothing is fetched until the lyrics
// are picked with the button.
#define SGKeyLockCoverLyrics @"spotifyglass.lockscreen.cover.addon.lyrics"
// Both switches on below iOS 26: the song's lines are wanted for the large cover, under either look.
BOOL SGLockCoverLyricsWanted(void);
// Whether the lyrics are picked with the large cover's button, as SpringBoard last told Spotify. Main queue.
BOOL SGLockCoverLyricsPicked(void);
// Under Moving artwork with lyrics, LyricsArtwork.x says whether the playing track has no synced lines (YES), so
// LockScreenMotion.x shows its moving artwork plain, as Moving artwork does, or has them (NO), so it takes it off
// for the lyrics' clips. Main queue.
void SGLockMotionShowPlain(BOOL plain);
static inline BOOL SGLockArtworkShowsLyrics(SGLockArtwork artwork) {
    return artwork == SGLockArtworkLyrics || artwork == SGLockArtworkMotionLyrics;
}
// How the lyrics are drawn, stored as the index of SGLyricsClipStyle (Still unless changed).
#define SGKeyLockScreenLyricsStyle @"spotifyglass.lockscreen.lyricsStyle"
// Off until switched on: a line with a translation shows it dimmed under it, in the next line's place.
#define SGKeyLockScreenLyricsTranslation @"spotifyglass.lockscreen.lyricsTranslation"
// Off until switched on: the lock screen widget's star switches the choice between a choice with lyrics and
// one without (LockScreenStar.x), and takes the place of Spotify's like and dislike buttons. StarBack is the
// choice the star left, to go back to.
#define SGKeyLockScreenStar @"spotifyglass.lockscreen.star"
#define SGKeyLockScreenStarBack @"spotifyglass.lockscreen.star.back"
// Called just before a write to the star's switch or the artwork: like and dislike buttons switched on are forced off
// or left on at launch, so that part of the change waits for a restart (SGRestartWillChange). Main thread.
void SGLockScreenStarWillChange(void);
// Off until switched on: download in Low Data Mode too.
#define SGKeyMotionLowData @"spotifyglass.motion.lowdata"

typedef NS_ENUM(NSInteger, SGMotionShape) {
    SGMotionSquare,
    SGMotionTall,     // 3:4
};

// Apple Music's animated cover for an album, as a local file, or nil. `done` runs on the main queue.
// `pixels` is the width it is shown at; the closest stream at or above it is downloaded. ahead: as SGMotionFile's. `uri`
// is the song it is for, nil for an album's: the log leaves out the names of a local file.
void SGMotionAlbumCover(NSString *uri, NSString *artist, NSString *album, SGMotionShape shape, CGFloat pixels, BOOL ahead,
                        void (^done)(NSURL *file));

// The same small, for a cover the size of a card's or less: square, in the catalog's smallest stream (360 pixels wide,
// 0.3 to 1 MB for the 10 looked at on 2026-12-24). `answered` is NO when the catalog could not be asked, so whether the
// album has one is not known. Main queue.
void SGMotionSmallCover(NSString *artist, NSString *album, void (^done)(NSURL *file, BOOL answered));

// The album's genre and Apple Music's note about it (SGAlbumAbout.h), or nil; `answered` is NO when the catalog could not be
// asked, so whether there is a note is not known. Asked in one pass with SGMotionAlbumCover, the two share one search.
// Kept for a week. `done` runs on the main queue.
@class SGAlbumAbout;
void SGMotionAlbumAbout(NSString *artist, NSString *album, void (^done)(SGAlbumAbout *about, BOOL answered));

// The editions of the album that have an animated cover of their own, by the catalog's names (Midnights, Midnights
// (3am Edition)), or nil when the catalog could not be asked. One search each call, so call it for a person's choice
// only. Main queue.
void SGMotionAlbumEditions(NSString *artist, NSString *album, void (^done)(NSArray<NSString *> *names));
// Chooses the edition whose animated cover SGMotionAlbumCover gives for the album, and drops the cover kept for the
// album, so the next SGMotionAlbumCover asks again. Main queue.
void SGMotionSetAlbumEdition(NSString *artist, NSString *album, NSString *edition);
// The edition chosen for the album, or nil.
NSString *SGMotionChosenEdition(NSString *artist, NSString *album);

// The artist's logo from Apple Music, a transparent PNG `pixels` wide, or nil. Kept for 30 days, and that there is none
// for a week. Main queue.
void SGMotionArtistLogo(NSString *artist, CGFloat pixels, void (^done)(UIImage *logo));

// The width a full-screen clip is downloaded at: three quarters of the screen's pixels. A tall cover at the
// screen's full width ran to 29 MB a song; at this width it was 7 MB and looks the same in motion.
CGFloat SGMotionPixels(void);

// Apple Music's catalog songs with this ISRC, each with its isrc, durationInMillis and hasHaptics, or nil
// when the catalog could not be asked. The answers asked for last are kept in memory. Main queue.
void SGMotionSongsWithISRC(NSString *isrc, void (^done)(NSArray *songs));

// Where moving artwork comes from (MotionSources.m): the keys that are on, in the order they are asked,
// Spotify's Canvas then Apple Music's animated cover unless the user changed it.
#define SGKeyMotionSources @"spotifyglass.motion.sources"
NSArray<NSString *> *SGMotionSourceOrder(void);
BOOL SGMotionAppleMusicOn(void);
// The redesign moves a track's canvas.* metadata keys under this prefix, so Spotify's player makes no Canvas cell.
#define SGMotionHiddenCanvas @"spotifyglass."
// The track's Canvas video as its metadata names it (canvas.url, of a canvas.type that is a video, under either
// name), or nil.
NSURL *SGMotionCanvasIn(NSDictionary *metadata);
// The track's Canvas video as Spotify's Canvas service names it, or nil; nil too before Spotify's first request, whose
// headers it takes. An answer is kept for the launch. Main queue.
void SGMotionServiceCanvas(NSString *uri, void (^done)(NSURL *canvas));
// The first clip the order finds for the track `uri`, as a local file, or nil, and the key of the source it
// came from. `canvas` is the track's Canvas video, nil when its metadata names none, and then Spotify's
// Canvas service is asked for it. ahead: as SGMotionFile's. Main queue.
void SGMotionClipFor(NSString *uri, NSURL *canvas, NSString *artist, NSString *album, SGMotionShape shape, CGFloat pixels, BOOL ahead,
                     void (^done)(NSURL *file, NSString *source));

// Follows the player for one user of moving artwork, the lock screen or the redesign's player
// (SGMotionFollower.m). Each track's sources are walked once, and again when its Canvas turns up in a later
// state, as it does on a skip, where Spotify reports the track before its extended metadata, unless the clip
// showing came from a source above Canvas. A track walked before Spotify's first request, as at launch, has
// its Canvas asked of the service once that request is seen. `begin` runs as a walk starts, to take the last
// clip off, and says whether to walk at all; `found` gets the walk's clip, nil for none, and never runs for a walk a newer
// one overtook. Once a walk has ended, the next track's clip is fetched ahead. Main queue.
@class SPTPlayerState;
@interface SGMotionFollower : NSObject
- (instancetype)initWithBegin:(BOOL (^)(NSString *uri, SPTPlayerState *state))begin
                        found:(void (^)(NSString *uri, NSURL *file))found;
// The track is walked again from the player's last state: a setting it depends on changed.
- (void)restart;
// Both can be left out. `waiting` runs when a walk did not end in the turn it began: `found` comes later.
@property (nonatomic, copy) void (^waiting)(NSString *uri);
// The next track's clip was fetched ahead, nil when none was kept; not for a track that is no longer the one fetched last.
@property (nonatomic, copy) void (^fetchedAhead)(NSString *uri, NSURL *file);
@end
// The row that opens the ordered list, for the Player page and the lock screen's.
@class SGModRow;
SGModRow *SGMotionSourcesRow(void);

// Any remote video (a Canvas) as a local file, or nil. ahead: for a song that does not play yet, so it is not downloaded
// over cellular or a personal hotspot; asked for again without it, it is. Main queue.
void SGMotionFile(NSURL *remote, BOOL ahead, void (^done)(NSURL *file));
// Where a video the mod makes itself is kept under `key`, among the downloads. Whether it is there yet is the caller's to
// check. The key names the version of what draws it, so that a change there is not hidden by old clips. Any thread.
NSURL *SGMotionMadeFile(NSString *key);
// The store lets go of the clips used longest ago, but not of one that an `owner` holds: the view that plays it, or what
// hands it to the system. An owner holds one, until it holds another, or nil, or is gone. Any thread.
void SGMotionHold(id owner, NSURL *file);

// The first frame of a local video. Main queue.
void SGMotionPoster(NSURL *file, void (^done)(UIImage *poster));

// Settings: what the lock screen shows, the lyrics' style and Low Data Mode; below iOS 26 the one row
// SGLockScreenArtworkNeedsRow, which says the setting needs iOS 26 and, tapped, why.
NSArray *SGLockScreenMotionRows(void);
SGModRow *SGLockScreenArtworkNeedsRow(void);

// Pure steps, for the harness.
NSString *SGMotionNameKey(NSString *name);
NSString *SGMotionSearchName(NSString *name);
NSString *SGMotionStreamIn(NSString *master, CGFloat pixels);
NSString *SGMotionWholeFileIn(NSString *media);
