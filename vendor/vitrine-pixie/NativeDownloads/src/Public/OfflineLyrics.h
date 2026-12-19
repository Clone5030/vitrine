#pragma once
#import <Foundation/Foundation.h>
#import "OfflineLyricsPatch.h"

// Offline lyrics run only when the build patched Spotify's lyrics repository to read its SQLite table afresh
// (tools/patch_lyrics_offline_cache.py). Vitrine finds this with dlsym.
__attribute__((visibility("default"))) BOOL SAPOfflineLyricsPatched(void);

// Pixie names the tracks of every download Spotify is asked to add or remove, and Vitrine
// (tweak/Sources/Shared/Pixie/OfflineLyrics.x) saves or removes their lyrics. Both post on the main queue, with
// userInfo "tracks": the spotify:track: URIs. A removal of every download has "all" set instead. Neither waits
// for anything or changes the download itself.
extern NSNotificationName const SAPOfflineLyricsRequestedNotification;
extern NSNotificationName const SAPOfflineLyricsRemovedNotification;

// `uri` is the track, album or playlist the download is for; `trackURLs` its tracks when the caller already has
// them (NSURL or NSString). An album's or playlist's tracks are read from Spotify. Any thread.
void SAPRequestOfflineLyrics(NSString *uri, NSArray *trackURLs);
// The same for a removal; "spotify:all" is every download.
void SAPRemoveOfflineLyrics(NSString *uri, NSArray *trackURLs);
// Called by the transport hook for every service call Spotify makes outside Pixie's own hooks: requests lyrics for
// an added download at once, and returns `callback` wrapped so a removal is reported once Spotify says it is done
// (`single` is a callSingle: command). Any other call gets `callback` back unchanged.
id SAPOfflineLyricsFollowCall(id service, id method, id payload, BOOL single, id callback);

// A track's title and artist from Spotify's metadata, for lyrics sources that search by name: @{"name", "artist_name"},
// nil when Spotify answered without them or for another track, @{"unavailable": @YES} when it did not answer.
// Completion runs on the main queue.
__attribute__((visibility("default")))
void SAPFetchOfflineLyricsMetadata(NSString *trackURI, void (^completion)(NSDictionary *metadata));
