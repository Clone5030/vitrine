// Which tracks a download adds or removes, for Vitrine's offline lyrics (from EeveeSpotifyReincarnated, GPL).
#import "OfflineLyrics.h"
#import "ArtistMetadata.h"
#import "SpotifyTransport.h"
#import "TrackDownload.h"
#import "WireProto.h"
#import "../Playlists/PlaylistDownloadsInternal.h"

NSNotificationName const SAPOfflineLyricsRequestedNotification = @"SAPOfflineLyricsRequested";
NSNotificationName const SAPOfflineLyricsRemovedNotification = @"SAPOfflineLyricsRemoved";

__attribute__((visibility("default"))) BOOL SAPOfflineLyricsPatched(void) { return SAP_OFFLINE_LYRICS_PATCHED; }

// spotify:<kind>:<22 base62 characters>, nothing else: the URI ends up in a SQLite key and a provider query.
static BOOL entityURI(NSString *uri, NSString *kind) {
    NSString *prefix = [NSString stringWithFormat:@"spotify:%@:", kind];
    if (![uri isKindOfClass:NSString.class] || ![uri hasPrefix:prefix] || uri.length != prefix.length + 22) return NO;
    static NSCharacterSet *invalid;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        invalid = [NSCharacterSet characterSetWithCharactersInString:
            @"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"].invertedSet;
    });
    return [[uri substringFromIndex:prefix.length] rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

static NSArray<NSString *> *tracksIn(NSArray *values) {
    NSMutableOrderedSet *tracks = [NSMutableOrderedSet orderedSet];
    for (id value in values) {
        NSString *text = [value respondsToSelector:@selector(absoluteString)] ? [value absoluteString] : value;
        if (entityURI(text, @"track")) [tracks addObject:text];
    }
    return tracks.array;
}

// An album's or playlist's tracks, read from Spotify; nil for any other URI. Main queue.
static void readTracks(NSString *uri, void (^done)(NSArray *tracks)) {
    if (entityURI(uri, @"album")) SAPFetchArtistAlbumTrackURIs(uri, ^(NSArray *tracks, NSString *error) { done(tracks); });
    else if (entityURI(uri, @"playlist")) SAPPlaylistReadList(uri, ^(id contents, NSString *error) {
        done([contents isKindOfClass:NSDictionary.class] ? contents[@"items"] : nil);
    });
}

static void post(NSNotificationName name, NSArray *values) {
    NSArray *tracks = tracksIn(values);
    if (tracks.count) [NSNotificationCenter.defaultCenter postNotificationName:name object:nil userInfo:@{@"tracks": tracks}];
}

void SAPRequestOfflineLyrics(NSString *uri, NSArray *trackURLs) {
    if (!SAP_OFFLINE_LYRICS_PATCHED) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (trackURLs.count) post(SAPOfflineLyricsRequestedNotification, trackURLs);
        else if (entityURI(uri, @"track")) post(SAPOfflineLyricsRequestedNotification, @[uri]);
        else {
            // The native UI and the transport both report one album download: read its tracks once.
            static NSMutableSet<NSString *> *reading;
            if (!reading) reading = [NSMutableSet set];
            if (!uri || [reading containsObject:uri]) return;
            [reading addObject:uri];
            readTracks(uri, ^(NSArray *tracks) {
                [reading removeObject:uri];
                post(SAPOfflineLyricsRequestedNotification, tracks);
            });
        }
    });
}

void SAPRemoveOfflineLyrics(NSString *uri, NSArray *trackURLs) {
    if (!SAP_OFFLINE_LYRICS_PATCHED) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([uri isEqual:@"spotify:all"])
            [NSNotificationCenter.defaultCenter postNotificationName:SAPOfflineLyricsRemovedNotification object:nil
                                                            userInfo:@{@"all": @YES}];
        else if (trackURLs.count) post(SAPOfflineLyricsRemovedNotification, trackURLs);
        else if (entityURI(uri, @"track")) post(SAPOfflineLyricsRemovedNotification, @[uri]);
        else readTracks(uri, ^(NSArray *tracks) { post(SAPOfflineLyricsRemovedNotification, tracks); });
    });
}

id SAPOfflineLyricsFollowCall(id service, id method, id payload, BOOL single, id callback) {
    if (!SAP_OFFLINE_LYRICS_PATCHED || ![payload isKindOfClass:NSData.class]) return callback;
    BOOL offline = [service isEqual:SAPOfflineService];
    BOOL playlist = [service isEqual:@"spotify.playlist_esperanto.proto.PlaylistService"] && [method isEqual:@"SetOfflineState"];
    BOOL add = offline && [method isEqual:@"AddDownload"];
    BOOL remove = offline && ([method isEqual:@"RemoveDownload"] || [method isEqual:@"RemoveAllDownloads"]);
    if (!add && !playlist && !remove) return callback;
    NSArray *fields = SAPProtoFields(payload);
    // Playlist offline state, field 3: 1 adds the download, 2 removes it.
    uint64_t state = playlist ? SAPProtoNumber(fields, 3, 0) : 0;
    if (add || state == 1) {
        SAPRequestOfflineLyrics(SAPProtoString(fields, add ? 2 : 1), nil);
        return callback;
    }
    if (!single || !callback || !(remove || state == 2)) return callback;
    NSString *uri = [method isEqual:@"RemoveAllDownloads"] ? @"spotify:all" : SAPProtoString(fields, remove ? 2 : 1);
    void (^next)(NSData *) = callback;
    return ^(NSData *data) {
        NSArray *reply = [data isKindOfClass:NSData.class] ? SAPProtoFields(data) : nil;
        uint64_t code = remove ? SAPProtoNumber(reply, 1, 0) : SAPProtoNumber(SAPProtoFields(SAPProtoData(reply, 1)), 1, 0);
        if (reply && (remove ? code == 0 : (code >= 200 && code < 300))) SAPRemoveOfflineLyrics(uri, nil);
        next(data);
    };
}

void SAPFetchOfflineLyricsMetadata(NSString *trackURI, void (^completion)(NSDictionary *)) {
    if (!completion) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!entityURI(trackURI, @"track")) { completion(nil); return; }
        static NSCache *cache;
        static NSMutableDictionary<NSString *, NSMutableArray *> *waiting;
        if (!cache) { cache = [NSCache new]; cache.countLimit = 512; waiting = [NSMutableDictionary dictionary]; }
        NSDictionary *known = [cache objectForKey:trackURI];
        if (known) { completion(known); return; }
        if (waiting[trackURI]) { [waiting[trackURI] addObject:[completion copy]]; return; }
        waiting[trackURI] = [NSMutableArray arrayWithObject:[completion copy]];
        SAPCallReadOnlyServiceCancellable(@"spotify.metadata_esperanto.proto.ClassicMetadataService", @"GetEntity",
            SAPProtoBytes(1, [trackURI dataUsingEncoding:NSUTF8StringEncoding]), ^(NSData *data, NSString *error) {
                NSArray *item = SAPProtoFields(SAPProtoData(SAPProtoFields(data), 1));
                NSArray *track = SAPProtoFields(SAPProtoData(item, 4));
                // GetEntity.item.track.gid is the 16-byte id. An answer for a relinked or another track must not
                // name this one.
                NSData *gid = SAPProtoData(track, 1);
                NSString *identity = nil;
                if (gid.length == 16) {
                    uint8_t bytes[16];
                    memcpy(bytes, gid.bytes, 16);
                    const char *digits = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
                    char id[23] = {0};
                    for (NSInteger i = 21; i >= 0; i--) {
                        unsigned rest = 0;
                        for (unsigned j = 0; j < 16; j++) {
                            unsigned value = (rest << 8) | bytes[j];
                            bytes[j] = value / 62;
                            rest = value % 62;
                        }
                        id[i] = digits[rest];
                    }
                    identity = [@"spotify:track:" stringByAppendingString:@(id)];
                }
                NSString *title = SAPProtoString(track, 2), *artist = nil;
                for (NSDictionary *field in track)
                    if ([field[@"number"] unsignedIntValue] == 4 && [field[@"wire"] unsignedIntValue] == 2) {
                        artist = SAPProtoString(SAPProtoFields(field[@"value"]), 2);
                        if (artist.length) break;
                    }
                NSDictionary *result = nil;
                if (error || !item) result = @{@"unavailable": @YES};
                else if (!SAPProtoNumber(item, 1, 0) && [identity isEqual:trackURI] && title.length && artist.length) {
                    result = @{@"uri": trackURI, @"name": title, @"artist_name": artist};
                    [cache setObject:result forKey:trackURI];
                }
                NSArray *callbacks = [waiting[trackURI] copy];
                [waiting removeObjectForKey:trackURI];
                for (void (^callback)(NSDictionary *) in callbacks) callback(result);
            });
    });
}
