#import "Core/SGCore.h"
#import "Shared/Lyrics/Lyrics.h"
#import "SGAlbumTracks.h"
#import "SGPlayCounts.h"
#import "SGShowCover.h"
#import "SpotifyMetadata.h"

// A POST with a body, a GET without. `done` runs off the main queue.
static void ask(NSString *address, NSString *type, NSData *body, void (^done)(NSData *data, NSInteger status, NSError *error)) {
    SGSpclientHeaders(^(NSDictionary<NSString *, NSString *> *headers) {
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]];
        request.timeoutInterval = 15;
        request.allHTTPHeaderFields = headers;
        [request setValue:type forHTTPHeaderField:@"Accept"];
        if (body) {
            request.HTTPMethod = @"POST";
            request.HTTPBody = body;
            [request setValue:type forHTTPHeaderField:@"Content-Type"];
        }
        [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            done(data, [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0, error);
        }] resume];
    });
}

void SGSpotifyMetadata(NSData *body, void (^done)(NSData *data, NSInteger status, NSError *error)) {
    ask(@"https://spclient.wg.spotify.com/extended-metadata/v0/extended-metadata", @"application/x-protobuf", body, done);
}

void SGSpotifyAlbumTracks(NSString *albumURI, void (^done)(NSArray<NSString *> *uris, NSString *error)) {
    NSString *address = [@"https://spclient.wg.spotify.com/context-resolve/v1/" stringByAppendingString:albumURI];
    ask(address, @"application/json", nil, ^(NSData *data, NSInteger status, NSError *failure) {
        id context = status == 200 && data.length > 0 && data.length <= 2 * 1024 * 1024 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *reason;
        NSArray *uris = SGAlbumTracksIn(context, albumURI, &reason);
        if (failure || status != 200) {
            SGLog(@"spotify metadata: context-resolve status %ld, %@", (long)status, failure);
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
            SGLog(@"spotify metadata: show cover %@", cover ? NSStringFromCGSize(cover.size) : error);
            finish(cover);
        }] resume];
    });
}
