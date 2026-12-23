// An album's track URIs out of context-resolve's answer. Foundation only, for harness/album-queue.
#import <Foundation/Foundation.h>

// Order and repeated tracks are kept; an album that is not all there gives nil and a sentence for the user.
NSArray<NSString *> *SGAlbumTracksIn(id context, NSString *uri, NSString **error);
