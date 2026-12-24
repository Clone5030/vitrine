#import <Foundation/Foundation.h>
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/SpotifyMetadata/SGAlbumTracks.h"
static int checks;
static void check(BOOL ok, NSString *name) {
    checks++;
    if (!ok) { NSLog(@"FAIL: %@", name); exit(1); }
}
int main(void) { @autoreleasepool {
    NSString *album = @"spotify:album:4eLPsYPBmXABThSJ821sqY";
    NSString *a = @"spotify:track:1n4jwRVXdkK2U34nBDUKKT", *b = @"spotify:track:6HZILIRieu8S0iqY8kIKhj";
    NSDictionary *(^context)(id) = ^NSDictionary *(id pages) { return @{@"uri":album,@"pages":pages}; };
    NSDictionary *(^page)(NSArray *) = ^NSDictionary *(NSArray *tracks) { return @{@"tracks":tracks}; };
    NSDictionary *ta = @{@"uri":a}, *tb = @{@"uri":b};
    NSString *error = @"stale";
    NSArray *result = SGAlbumTracksIn(context(@[page(@[ta,tb]),page(@[ta])]), album, &error);
    check([result isEqual:@[a,b,a]] && error == nil, @"disc/page order and repeated tracks survive");
    check(SGAlbumQueueIsAlbumURI(album), @"valid album identity");
    check(!SGAlbumQueueIsAlbumURI(a), @"a track is not an album");
    check(!SGAlbumQueueIsAlbumURI(@"spotify:album:../../../../../../../../"), @"invalid album characters");
    NSArray *bad = @[
        NSNull.null, @{}, @{@"uri":a,@"pages":@[page(@[ta])]},
        context(@[]), context(@[NSNull.null]), context(@[@{@"tracks":@"bad"}]),
        context(@[page(@[])]), context(@[page(@[ta,NSNull.null])]),
        context(@[page(@[ta,@{@"uri":album}])]),
        context(@[page(@[ta,@{@"uri":@"spotify:track:../bad"}])]),
        context(@[@{@"tracks":@[ta],@"next_page_url":@"hm://more"}]),
        context(@[page(@[ta]),@{@"page_url":@"hm://missing-page"}])
    ];
    for (id value in bad) {
        error = nil;
        check(SGAlbumTracksIn(value, album, &error) == nil && error.length > 0, @"incomplete or malformed context submits no tracks");
    }
    check(SGAlbumTracksIn(context(@[page(@[ta])]), @"not-an-album", NULL) == nil, @"invalid request identity rejected");
    // A long playlist's next page: on Spotify's own host or not at all, as the request carries the sign-in headers.
    NSString *there = @"https://spclient.wg.spotify.com/context-resolve/v1/x?page=2";
    for (NSString *next in @[there, @"hm://context-resolve/v1/x?page=2", @"/context-resolve/v1/x?page=2", @"context-resolve/v1/x?page=2"])
        check([SGContextPageURL(next).absoluteString isEqual:there], next);
    for (NSString *next in @[@"https://example.com/x", @"http://spclient.wg.spotify.com/x", @"//example.com/x", @"hm:///example.com/x",
                             @"https://spclient.wg.spotify.com.example.com/x", @"https://spclient.wg.spotify.com@example.com/x",
                             @"https://spclient.wg.spotify.com:8443/x", @"file:///x"])
        check(SGContextPageURL(next) == nil, next);
    check([SGContextPagesIn(context(@[page(@[ta]), NSNull.null, page(@[tb])])) isEqual:(@[page(@[ta]), page(@[tb])])], @"a context's pages");
    check([SGContextPagesIn(page(@[ta])) isEqual:@[page(@[ta])]], @"a page answered alone");
    check(!SGContextPagesIn(@{}) && !SGContextPagesIn(@[]) && !SGContextPagesIn(nil), @"no pages");
    NSLog(@"%d album context checks passed", checks);
} return 0; }
