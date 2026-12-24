// An album's track URIs out of context-resolve's answer. Foundation only, for harness/album-queue.
#import <Foundation/Foundation.h>

// Order and repeated tracks are kept; an album that is not all there gives nil and a sentence for the user.
NSArray<NSString *> *SGAlbumTracksIn(id context, NSString *uri, NSString **error);

// A context's pages of tracks. The answer for a next page can be that page alone. nil when it is neither.
NSArray<NSDictionary *> *SGContextPagesIn(id context);
// Where a page's next_page_url is asked: a whole address, an hm:// one or a path, on Spotify's own spclient host. nil for
// any other host, as the request carries the account's sign-in headers.
NSURL *SGContextPageURL(NSString *next);
