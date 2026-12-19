// Offline lyrics bridge (adapted from EeveeSpotifyReincarnated, GPL): which tracks a download names, and the metadata
// lookup lyrics sources search with. Built with SAP_OFFLINE_LYRICS_PATCHED=1.
#import <Foundation/Foundation.h>
#import "OfflineLyrics.h"
#import "WireProto.h"

NSString *const SAPOfflineService = @"spotify.offline_esperanto.proto.Offline";
static NSString *const track = @"spotify:track:0123456789ABCDEFGHIJKL";
static NSString *const album = @"spotify:album:0123456789ABCDEFGHIJKL";
static NSUInteger albums, playlists, metadataCalls, metadataMode;
static void (^albumReply)(NSArray *, NSString *);

dispatch_block_t SAPCallReadOnlyServiceCancellable(NSString *service, NSString *method, NSData *payload, void (^reply)(NSData *, NSString *)) {
    NSCAssert([service isEqual:@"spotify.metadata_esperanto.proto.ClassicMetadataService"] && [method isEqual:@"GetEntity"],
              @"Lyrics must use the native track metadata service");
    NSString *uri = SAPProtoString(SAPProtoFields(payload), 1);
    metadataCalls++;
    uint8_t gid[16] = {0};
    const char *digits = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    for (NSUInteger i = 14; i < uri.length; i++) {
        unsigned carry = (unsigned)(strchr(digits, [uri characterAtIndex:i]) - digits);
        for (NSInteger j = 15; j >= 0; j--) { unsigned v = gid[j] * 62 + carry; gid[j] = v & 255; carry = v >> 8; }
    }
    if (metadataMode == 1) gid[15] ^= 1;  // another track's answer
    NSMutableData *entity = [SAPProtoBytes(1, [NSData dataWithBytes:gid length:16]) mutableCopy];
    [entity appendData:SAPProtoBytes(2, [@"New track" dataUsingEncoding:NSUTF8StringEncoding])];
    if (metadataMode != 2) [entity appendData:SAPProtoBytes(4, SAPProtoBytes(2, [@"New artist" dataUsingEncoding:NSUTF8StringEncoding]))];
    NSMutableData *item = [SAPProtoBytes(4, entity) mutableCopy];
    if (metadataMode == 3) [item appendData:SAPProtoInteger(1, 5)];  // an error status
    NSData *response = SAPProtoBytes(1, item);
    BOOL transportError = metadataMode == 4;
    dispatch_async(dispatch_get_main_queue(), ^{ reply(transportError ? nil : response, transportError ? @"offline" : nil); });
    return ^{};
}

void SAPFetchArtistAlbumTrackURIs(NSString *uri, void (^completion)(NSArray *, NSString *)) {
    albums++;
    albumReply = [completion copy];
}

dispatch_block_t SAPPlaylistReadList(NSString *uri, void (^completion)(id, NSString *)) {
    playlists++;
    completion(@{@"items": @[track, @"spotify:episode:0123456789ABCDEFGHIJKL"]}, nil);
    return ^{};
}

static void runUntil(BOOL (^done)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!done() && deadline.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

int main(void) {
    @autoreleasepool {
        NSCAssert(SAPOfflineLyricsPatched(), @"The fixture is built as a patched build");
        __block NSUInteger received = 0;
        id requested = [NSNotificationCenter.defaultCenter addObserverForName:SAPOfflineLyricsRequestedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            NSCAssert(NSThread.isMainThread, @"Posted on the main queue");
            NSCAssert([note.userInfo[@"tracks"] isEqual:@[track]], @"Only exact track URIs, each once");
            received++;
        }];
        SAPRequestOfflineLyrics(track, nil);
        SAPRequestOfflineLyrics(@"spotify:playlist:0123456789ABCDEFGHIJKL", nil);
        SAPRequestOfflineLyrics(album, @[[NSURL URLWithString:track], track, @"invalid"]);
        SAPRequestOfflineLyrics(@"spotify:track:../escape/0123456789ABC", nil);
        // The native UI and the transport report one album download twice: one read serves both.
        SAPRequestOfflineLyrics(album, nil);
        SAPRequestOfflineLyrics(album, nil);
        runUntil(^BOOL { return received == 3 && albumReply != nil; });
        NSCAssert(received == 3 && playlists == 1 && albums == 1, @"Track, explicit and playlist paths deliver; one album read");
        albumReply(@[track], nil);
        albumReply = nil;
        runUntil(^BOOL { return received == 4; });
        NSCAssert(received == 4, @"The album's tracks were not delivered");
        SAPRequestOfflineLyrics(album, nil);
        runUntil(^BOOL { return albumReply != nil; });
        NSCAssert(albums == 2, @"A finished read does not block the next download of the album");
        albumReply(nil, @"offline");
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
        NSCAssert(received == 4, @"A failed read names no tracks");

        __block NSUInteger metadataReplies = 0;
        void (^metadataReply)(NSDictionary *) = ^(NSDictionary *row) {
            NSCAssert(NSThread.isMainThread && [row[@"name"] isEqual:@"New track"] && [row[@"artist_name"] isEqual:@"New artist"],
                      @"A downloaded track needs Spotify's title and artist");
            metadataReplies++;
        };
        SAPFetchOfflineLyricsMetadata(track, metadataReply);
        SAPFetchOfflineLyricsMetadata(track, metadataReply);
        runUntil(^BOOL { return metadataReplies == 2; });
        NSCAssert(metadataReplies == 2 && metadataCalls == 1, @"Concurrent requests share one read");
        SAPFetchOfflineLyricsMetadata(track, metadataReply);
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
        NSCAssert(metadataReplies == 3 && metadataCalls == 1, @"Verified metadata is cached");
        for (metadataMode = 1; metadataMode <= 4; metadataMode++) {
            NSString *uri = [NSString stringWithFormat:@"spotify:track:%022lu", (unsigned long)metadataMode];
            NSUInteger mode = metadataMode;
            __block BOOL done = NO;
            SAPFetchOfflineLyricsMetadata(uri, ^(NSDictionary *row) {
                NSCAssert(!row[@"name"], @"Another track's, incomplete or failed metadata is not taken");
                NSCAssert(mode == 4 ? [row[@"unavailable"] boolValue] : !row, @"No answer differs from a definite miss");
                done = YES;
            });
            runUntil(^BOOL { return done; });
            NSCAssert(done, @"Metadata read never completed");
        }
        metadataMode = 0;
        __block BOOL retried = NO;
        SAPFetchOfflineLyricsMetadata(@"spotify:track:0000000000000000000001", ^(NSDictionary *row) {
            NSCAssert(row, @"A failure is not cached");
            retried = YES;
        });
        runUntil(^BOOL { return retried; });
        NSCAssert(retried, @"Metadata retry never completed");

        __block NSUInteger removed = 0, all = 0;
        id removal = [NSNotificationCenter.defaultCenter addObserverForName:SAPOfflineLyricsRemovedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if ([note.userInfo[@"all"] boolValue]) all++;
            else {
                NSCAssert([note.userInfo[@"tracks"] isEqual:@[track]], @"A removal names only tracks");
                removed++;
            }
        }];
        SAPRemoveOfflineLyrics(track, nil);
        SAPRemoveOfflineLyrics(@"spotify:playlist:0123456789ABCDEFGHIJKL", nil);
        SAPRemoveOfflineLyrics(album, nil);
        runUntil(^BOOL { return removed == 2 && albumReply != nil; });
        albumReply(@[track], nil);
        albumReply = nil;
        SAPRemoveOfflineLyrics(@"spotify:all", nil);
        runUntil(^BOOL { return removed == 3 && all == 1; });
        NSCAssert(removed == 3 && all == 1, @"Track, playlist, album and every-download removals were not delivered");

        // The transport hook: an added download asks at once; a removal waits for Spotify's success reply.
        NSData *payload = SAPProtoBytes(2, [track dataUsingEncoding:NSUTF8StringEncoding]);
        NSUInteger before = received;
        id unchanged = ^(NSData *data) {};
        NSCAssert(SAPOfflineLyricsFollowCall(SAPOfflineService, @"AddDownload", payload, YES, unchanged) == unchanged,
                  @"An add keeps the callback");
        runUntil(^BOOL { return received == before + 1; });
        NSCAssert(received == before + 1, @"AddDownload asks for the track's lyrics");
        NSCAssert(SAPOfflineLyricsFollowCall(@"other", @"AddDownload", payload, YES, unchanged) == unchanged, @"Other services pass");
        __block BOOL forwarded = NO;
        void (^wrapped)(NSData *) = SAPOfflineLyricsFollowCall(SAPOfflineService, @"RemoveDownload", payload, YES, ^(NSData *data) { forwarded = YES; });
        wrapped(SAPProtoInteger(1, 3));
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
        NSCAssert(forwarded && removed == 3, @"A failed removal is forwarded and keeps the lyrics");
        wrapped(SAPProtoInteger(1, 0));
        runUntil(^BOOL { return removed == 4; });
        NSCAssert(removed == 4, @"A successful removal removes the lyrics");
        [NSNotificationCenter.defaultCenter removeObserver:removal];
        [NSNotificationCenter.defaultCenter removeObserver:requested];
        puts("Offline lyrics bridge tests passed");
    }
}
