// A track's ISRC from Spotify's own metadata (Haptics.h, SGSpotifyISRC). Music Haptics, BiniLyrics and the block list can
// each want the same song's as it starts: a request already out answers everyone who asks meanwhile.
#import <os/lock.h>
#import "Core/SGLog.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
#import "Haptics.h"
#import "SGHapticTrack.h"

static const NSTimeInterval kRetryAfter = 4;
static const NSUInteger kKeptISRCs = 100;

// Someone waiting for an answer, and how many unanswered requests they still sit through.
@interface SGISRCAsker : NSObject {
@public
    NSUInteger triesLeft;
    void (^done)(NSString *isrc);
}
@end
@implementation SGISRCAsker
@end

// A track asked about: who waits, whether a request is out now (else the next try is due), and how many have been sent.
@interface SGISRCLook : NSObject {
@public
    NSMutableArray<SGISRCAsker *> *askers;
    BOOL out;
    NSUInteger sent;
}
@end
@implementation SGISRCLook
@end

// BiniLyrics may ask from any thread.
static os_unfair_lock sg_lock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, SGISRCLook *> *sg_looks;   // under the lock, by track URI

// By track URI; NSNull for a track Spotify answered for with no ISRC.
static NSCache<NSString *, id> *isrcs(void) {
    static NSCache<NSString *, id> *kept;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kept = [NSCache new];
        kept.countLimit = kKeptISRCs;
    });
    return kept;
}

static void send(NSString *uri);

// Main queue. No answer: whoever has no try left is told nil, and the rest have it asked again.
static void unanswered(NSString *uri, NSInteger status, NSError *error) {
    NSMutableArray<SGISRCAsker *> *gone = [NSMutableArray array];
    os_unfair_lock_lock(&sg_lock);
    SGISRCLook *look = sg_looks[uri];
    look->out = NO;
    for (SGISRCAsker *asker in look->askers) if (--asker->triesLeft == 0) [gone addObject:asker];
    [look->askers removeObjectsInArray:gone];
    NSUInteger waiting = look->askers.count, sent = look->sent;
    if (!waiting) [sg_looks removeObjectForKey:uri];
    os_unfair_lock_unlock(&sg_lock);
    SGLog(@"isrc: Spotify's metadata for %@ not answered (%ld, %@), %lu still wait for it", uri, (long)status, SGErrorCode(error),
          (unsigned long)waiting);
    for (SGISRCAsker *asker in gone) asker->done(nil);
    if (!waiting) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRetryAfter * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        os_unfair_lock_lock(&sg_lock);
        // Not when someone who asked during the pause had it sent already.
        BOOL due = sg_looks[uri] == look && !look->out && look->sent == sent;
        if (due) {
            look->out = YES;
            look->sent++;
        }
        os_unfair_lock_unlock(&sg_lock);
        if (due) send(uri);
    });
}

// The headers are read again for every try: a refused one may have expired, and Spotify's next request of its own brings a
// fresh one. They are never logged.
static void send(NSString *uri) {
    SGSpotifyMetadata(SGMetadataRequest(@[uri], @[@(SGMetadataTrack)]), ^(NSData *data, NSInteger status, NSError *error) {
        BOOL answered = NO;
        NSString *isrc = status == 200 ? SGHapticISRCInReply(data, uri, &answered) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!answered) {
                unanswered(uri, status, error);
                return;
            }
            [isrcs() setObject:isrc ?: (id)NSNull.null forKey:uri];
            os_unfair_lock_lock(&sg_lock);
            NSArray<SGISRCAsker *> *askers = sg_looks[uri]->askers;
            [sg_looks removeObjectForKey:uri];
            os_unfair_lock_unlock(&sg_lock);
            for (SGISRCAsker *asker in askers) asker->done(isrc);
        });
    });
}

void SGSpotifyISRC(NSString *uri, NSUInteger tries, void (^done)(NSString *isrc)) {
    id kept = [isrcs() objectForKey:uri];
    if (kept) {
        done(kept == NSNull.null ? nil : kept);
        return;
    }
    SGISRCAsker *asker = [SGISRCAsker new];
    asker->triesLeft = MAX(tries, 1);
    asker->done = done;
    os_unfair_lock_lock(&sg_lock);
    if (!sg_looks) sg_looks = [NSMutableDictionary dictionary];
    SGISRCLook *look = sg_looks[uri];
    if (!look) {
        look = sg_looks[uri] = [SGISRCLook new];
        look->askers = [NSMutableArray array];
    }
    [look->askers addObject:asker];
    BOOL first = !look->out;
    if (first) {
        look->out = YES;
        look->sent++;
    }
    os_unfair_lock_unlock(&sg_lock);
    if (first) send(uri);
}

NSString *SGKnownISRC(NSString *uri) {
    id kept = [isrcs() objectForKey:uri];
    return kept == NSNull.null ? nil : kept;
}
