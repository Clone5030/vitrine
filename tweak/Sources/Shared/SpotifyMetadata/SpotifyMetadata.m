#import "Core/SGCore.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "SGAlbumTracks.h"
#import "SGPlayCounts.h"
#import "SGShowCover.h"
#import "SpotifyMetadata.h"

// A POST with a body, a GET without. `more` goes over Spotify's own headers. `done` runs off the main queue.
static void ask(NSString *address, NSString *type, NSDictionary<NSString *, NSString *> *more, NSData *body, void (^done)(NSData *data, NSInteger status, NSError *error)) {
    SGSpclientHeaders(^(NSDictionary<NSString *, NSString *> *headers) {
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]];
        request.timeoutInterval = 15;
        request.allHTTPHeaderFields = headers;
        [request setValue:type forHTTPHeaderField:@"Accept"];
        for (NSString *name in more) [request setValue:more[name] forHTTPHeaderField:name];
        if (body) {
            request.HTTPMethod = @"POST";
            request.HTTPBody = body;
            [request setValue:type forHTTPHeaderField:@"Content-Type"];
        }
        [NSURLProtocol setProperty:@YES forKey:SGLyricsOwnRequestKey inRequest:request];
        [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            done(data, [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0, error);
        }] resume];
    });
}

void SGSpotifyMetadata(NSData *body, void (^done)(NSData *data, NSInteger status, NSError *error)) {
    ask(@"https://spclient.wg.spotify.com/extended-metadata/v0/extended-metadata", @"application/x-protobuf", nil, body, done);
}

void SGSpotifyList(NSString *list, void (^done)(NSData *reply, NSInteger status)) {
    ask([@"https://spclient.wg.spotify.com/playlist/v2/list/" stringByAppendingString:list], @"application/x-protobuf", nil, nil, ^(NSData *data, NSInteger status, NSError *error) {
        if (status != 200) SGLog(@"spotify metadata: a list, status %ld, %@", (long)status, SGErrorCode(error));
        dispatch_async(dispatch_get_main_queue(), ^{ done(status == 200 ? data : nil, status); });
    });
}

void SGSpotifyJSON(NSString *path, void (^done)(id json, NSInteger status)) {
    ask([@"https://spclient.wg.spotify.com/" stringByAppendingString:path], @"application/json", nil, nil, ^(NSData *data, NSInteger status, NSError *error) {
        id json = status == 200 && data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        // Without the path's end, which can hold a search the user typed. The error's description holds the whole address.
        if (!json) SGLog(@"spotify metadata: %@ status %ld, %@ %ld", path.stringByDeletingLastPathComponent, (long)status, error.domain, (long)error.code);
        dispatch_async(dispatch_get_main_queue(), ^{ done(json, status); });
    });
}

void SGSpotifySearch(NSString *types, NSString *words, void (^done)(NSData *answer)) {
    NSString *query = [words stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
    NSString *address = [NSString stringWithFormat:@"https://spclient.wg.spotify.com/searchview/v3/search?entity_types=%@&limit=20&locale=en&query=%@", types, query];
    // Without these two the server answers 400.
    NSDictionary *stamps = @{@"x-search-request-id": NSUUID.UUID.UUIDString.lowercaseString,
                             @"x-search-timestamp": [NSString stringWithFormat:@"%lld", (long long)(NSDate.date.timeIntervalSince1970 * 1000)]};
    ask(address, @"application/x-protobuf", stamps, nil, ^(NSData *data, NSInteger status, NSError *error) {
        NSData *answer = status == 200 && data.length ? data : nil;
        if (!answer) SGLog(@"spotify metadata: a search, status %ld, %@ %ld", (long)status, error.domain, (long)error.code);
        dispatch_async(dispatch_get_main_queue(), ^{ done(answer); });
    });
}

void SGSpotifyAlbumTracks(NSString *albumURI, void (^done)(NSArray<NSString *> *uris, NSString *error)) {
    NSString *address = [@"https://spclient.wg.spotify.com/context-resolve/v1/" stringByAppendingString:albumURI];
    ask(address, @"application/json", nil, nil, ^(NSData *data, NSInteger status, NSError *failure) {
        id context = status == 200 && data.length > 0 && data.length <= 2 * 1024 * 1024 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *reason;
        NSArray *uris = SGAlbumTracksIn(context, albumURI, &reason);
        if (failure || status != 200) {
            SGLog(@"spotify metadata: context-resolve status %ld, %@", (long)status, SGErrorCode(failure));
            reason = @"Spotify could not load the album. Try again.";
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(uris, reason); });
    });
}

void SGSpotifyPlayCounts(NSString *albumURI, void (^done)(NSDictionary<NSString *, NSNumber *> *counts)) {
    static NSCache<NSString *, NSDictionary *> *kept;
    if (!kept) {
        kept = [NSCache new];
        kept.countLimit = 100;
    }
    NSDictionary *known = [kept objectForKey:albumURI];
    if (known) {
        done(known);
        return;
    }
    SGSpotifyAlbumTracks(albumURI, ^(NSArray<NSString *> *uris, NSString *error) {
        if (!uris) {
            done(nil);
            return;
        }
        SGSpotifyMetadata(SGMetadataRequest(uris, @[@(SGMetadataReputation)]), ^(NSData *data, NSInteger status, NSError *failure) {
            NSDictionary *counts = status == 200 ? SGPlayCountsIn(data) : nil;
            SGLog(@"spotify metadata: play counts for %lu of %lu tracks, status %ld", (unsigned long)counts.count, (unsigned long)uris.count, (long)status);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (counts.count) [kept setObject:counts forKey:albumURI];
                done(counts);
            });
        });
    });
}

void SGSpotifyShowCover(NSString *showURI, void (^done)(UIImage *cover)) {
    static NSCache<NSString *, UIImage *> *kept;
    if (!kept) {
        kept = [NSCache new];
        kept.countLimit = 10;
    }
    UIImage *known = [kept objectForKey:showURI];
    if (known) {
        done(known);
        return;
    }
    void (^finish)(UIImage *) = ^(UIImage *cover) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cover) [kept setObject:cover forKey:showURI];
            done(cover);
        });
    };
    SGSpotifyMetadata(SGMetadataRequest(@[showURI], @[@(SGMetadataShow)]), ^(NSData *data, NSInteger status, NSError *failure) {
        NSString *picture = status == 200 ? SGShowCoverIn(data) : nil;
        if (!picture) {
            SGLog(@"spotify metadata: no show cover, status %ld", (long)status);
            finish(nil);
            return;
        }
        NSURL *url = [NSURL URLWithString:[@"https://i.scdn.co/image/" stringByAppendingString:picture]];
        [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *bytes, NSURLResponse *response, NSError *error) {
            UIImage *cover = bytes ? [[UIImage imageWithData:bytes] imageByPreparingForDisplay] : nil;
            SGLog(@"spotify metadata: show cover %@", cover ? NSStringFromCGSize(cover.size) : SGErrorCode(error));
            finish(cover);
        }] resume];
    });
}
