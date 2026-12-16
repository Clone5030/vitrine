// Imported lyrics: the user's own .lrc and .ttml files, for the local files no source has lyrics for (rare
// or self-made recordings) and for any song whose lyrics they would rather have their own way, under either
// look. Kept in Documents/Vitrine/Lyrics as UTF-8, each by the name it came with. A file is linked to the
// track playing ("Import for current track"), a local file's URI or a Spotify track's, and that file is the
// track's whatever its tags say; a TTML naming a Spotify track by the spotifyId of its AMLL metadata is that
// track's too. Both win over every source and over Spotify's own lines. Any other track is matched by title
// and artist, folded (case, diacritics, width and everything but letters and digits ignored), through an
// index of the folder built off the main thread, so a lookup reads only the files that may be the track's.
//
//     LocalLyrics.m       the files, the links, the LRC and TTML read into lines, the index and the match
//     LocalLyricsPage.m   the Imported lyrics page on the Lyrics page
//
// The lyrics engine asks for a local file's imported lines before any source (Shared/Lyrics/KaraokeSource.x).
#import <UIKit/UIKit.h>
#import "Shared/LyricsSources/LyricsSources.h"

// Local file URI, or a Spotify track's spotify:track: URI -> the name of the file linked to it.
#define SGKeyImportedLRCLinks @"spotifyglass.localFiles.lrcLinks"

// The source's key in the lyrics sources order, and its ask: a linked file needs no name, since it is
// found by the track's URI. The order moves it to the top at the first import and at every link, once
// LyricsSources lists a provider by this key.
extern NSString *const SGImportedLRCKey;
extern SGLyricsAsk SGImportedLRCAsk;

// The imported files' names, .lrc and .ttml, sorted. Safe from any thread.
NSArray<NSString *> *SGImportedLRCFiles(void);
// Copies an .lrc or .ttml file in (empty, over 1 MB, not UTF-8 or UTF-16, an .lrc with no "]", a .ttml with
// no <tt> element or no timed line is refused, with an error to show), linked to `uri` when that is a local
// file's or a spotify:track: URI. The name it is kept under, nil on a refusal. Main thread.
NSString *SGImportLRC(NSURL *url, NSString *uri, NSError **error);
// Removes the file and any link to it. Main thread.
BOOL SGDeleteImportedLRC(NSString *name);
// The file linked to a local file, by its URI or its lyrics key; nil for none and for any Spotify track.
// Safe from any thread.
NSString *SGImportedLRCLinkedTo(NSString *uri);
// The file that is a track's own, by a local file's URI or lyrics key, a Spotify track's id or its URI:
// linked to it, or naming it by its Spotify id. It parses nothing: the id is looked up in the index as it
// is, nil before it is first built. Safe from any thread.
NSString *SGImportedLyricsLinkFor(NSString *track);
// The lines for a track: its own file, else the first file whose title and artist match the names given
// (for a local file, nil names are read from the file's URI and the player's track). nil when no file has
// it, or while the index is first built. Safe from any thread.
SGLyricsResult *SGImportedLRCFor(NSString *trackID, NSString *title, NSString *artist);
// Posted on the main thread after an import or a delete, once the index has the change.
extern NSNotificationName const SGImportedLRCDidChangeNotification;

UIViewController *SGImportedLRCPage(void);
