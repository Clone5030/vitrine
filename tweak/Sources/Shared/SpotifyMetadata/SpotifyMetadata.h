// What the mod asks Spotify's own servers about its catalog, with the headers of Spotify's own requests
// (SGSpclientHeaders in Shared/Lyrics/Lyrics.h), which are never logged. Main queue.
#import <UIKit/UIKit.h>
#import "SGExtendedMetadata.h"

// Sends a body SGMetadataRequest made, once. `done` runs off the main queue; the status is 0 for no answer.
void SGSpotifyMetadata(NSData *body, void (^done)(NSData *data, NSInteger status, NSError *error));
// One of the account's lists that Spotify's server makes, such as recents/page for spotify:list:recents:page, as a playlist
// message, nil when it could not be read. `done` runs on the main queue.
void SGSpotifyList(NSString *list, void (^done)(NSData *reply, NSInteger status));
// What Spotify's server answers to `path` as JSON, nil when it could not be read, and the status, 0 for no answer.
// `done` runs on the main queue.
void SGSpotifyJSON(NSString *path, void (^done)(id json, NSInteger status));
// What Spotify's search answers to `words` as a protobuf message, best first, nil when it could not be asked. `types` is
// what to look for: any of artist, track, album and playlist, with commas between. `done` runs on the main queue.
void SGSpotifySearch(NSString *types, NSString *words, void (^done)(NSData *answer));
// The album's track URIs in its order. `done` runs on the main queue, with nil and a sentence for the user when the whole
// album could not be read.
void SGSpotifyAlbumTracks(NSString *albumURI, void (^done)(NSArray<NSString *> *uris, NSString *error));
// How often each of the album's tracks was played on Spotify, by URI (SGPlayCounts.h), nil when it could not be asked.
// Kept for the launch. `done` runs on the main queue.
void SGSpotifyPlayCounts(NSString *albumURI, void (^done)(NSDictionary<NSString *, NSNumber *> *counts));
// The podcast's cover at its largest, nil when it could not be fetched. Kept for the launch. `done` runs on the main queue.
void SGSpotifyShowCover(NSString *showURI, void (^done)(UIImage *cover));
