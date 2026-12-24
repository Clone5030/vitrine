// Those of Spotify's messages Vitrine DJ takes part in: the request to play Spotify's DJ, and Your Library's list,
// which gets one row more. Field numbers from the .proto descriptors in the 9.1.78 and 9.2.10 binaries, which agree on
// every field used here. Foundation only (harness/vitrine-dj).
#import <Foundation/Foundation.h>
#import "SGDJNotebook.h"

#define SGDJPlaylistURI @"spotify:playlist:37i9dQZF1EYkqdzj48dyYq"
#define SGDJName @"Vitrine DJ"

// Whether a PlaylistPlayRequest asks for Spotify's DJ, and in `prompt` what the user asked it for, nil for nothing.
BOOL SGDJPlayRequest(NSData *payload, NSString **prompt);
// The PlaylistPlayResponse to a request that worked.
NSData *SGDJPlayAnswer(void);

// What a call to one of Spotify's services does to the listener's songs: liked or unliked, hidden or shown again, or added to a playlist or
// removed from one. Every button of Spotify's and of the mod's ends in one of these calls (the clients in the 9.1.90 and 9.2.10 binaries). Nil for any
// other call. `songs` are addresses of tracks, and `context` is the playlist.
@interface SGDJSave : NSObject
@property (nonatomic) SGDJNoteKind what;
@property (nonatomic, copy) NSArray<NSString *> *songs;
@property (nonatomic, copy) NSString *context;
@end
SGDJSave *SGDJSaveIn(NSString *service, NSString *method, NSData *payload);

// The request that makes a playlist of `songs` at the top of Your Library, as Spotify's own New playlist sends it to SGDJPlaylistService's method
// Modify, and whether its answer says that it was made.
#define SGDJPlaylistService @"spotify.playlist_esperanto.proto.RootlistModificationService"
NSData *SGDJPlaylistRequest(NSString *name, NSArray<NSString *> *songs);
BOOL SGDJPlaylistMade(NSData *answer);

typedef NS_ENUM(NSInteger, SGDJLibraryPart) {
    SGDJLibraryOther,   // a list Vitrine DJ has no place in: a folder, a filter that leaves playlists out, another search
    SGDJLibraryFirst,   // the start of the list, where the row goes
    SGDJLibraryLater,   // a later stretch, which starts one row further down than Spotify knows once the row was added
};
SGDJLibraryPart SGDJLibraryPartOf(NSData *request);
// The request for a later stretch as Spotify has to be asked it: one row earlier.
NSData *SGDJLibraryShifted(NSData *request);
// What tells one list (its filters, order and search) from another, whichever stretch of it is asked for.
NSData *SGDJLibraryList(NSData *request);
// The list's answer with Vitrine DJ in it, under the pinned rows. `held` says whether Spotify's own DJ was in it: at
// the start it keeps its row, renamed, and no other is added; in a later stretch it is taken out. Nil when the answer
// does not parse.
NSData *SGDJLibraryAnswer(NSData *answer, SGDJLibraryPart part, BOOL *held);
