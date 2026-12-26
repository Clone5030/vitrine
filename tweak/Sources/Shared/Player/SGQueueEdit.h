// Edits of Spotify's queue that lose no song: remove, clear and move, for the queue in the redesign's player
// (Redesigned/Player/PlayerQueue.m). Each edit names its songs by key, never by place. The queue is fetched again right
// before it is written: when it no longer begins with the songs shown, nothing is written and the fetched one is shown. The
// list that is written is always the fetched one, changed, so a song the screen did not know of stays in it. A song that is
// added waits its turn among the edits, since one of them, written from a queue read before it came, would leave it out.
// Foundation only, and Spotify's player behind a protocol: harness/queue-edit runs it against made-up queues. Main queue.
#import <Foundation/Foundation.h>
#import "Headers/SPTPlayer.h"

typedef NS_ENUM(NSInteger, SGQueuePart) {
    SGQueuePartQueued,     // by the listener
    SGQueuePartComing,     // the rest of the album or playlist
    SGQueuePartAutoplay,   // what Spotify goes on with after that
    SGQueuePartHidden,     // not shown but kept: spotify:delimiter, and the album listed once more behind it
};

@interface SGQueueEntry : NSObject
@property (nonatomic, readonly) SPTPlayerTrack *track;
@property (nonatomic, readonly) SGQueuePart part;
// The core's uid, or the address where it gives none; "#2" and on for one that is there more than once.
@property (nonatomic, readonly) NSString *key;
@end

// Spotify's tracks to come, every one, in its order.
NSArray<SGQueueEntry *> *SGQueueEntries(NSArray<SPTPlayerTrack *> *next);

// What the song that had `key` in `then` has in `now`, which is the same queue some songs further on. Nil once it played, and
// when the two are not the same queue. A key alone does not tell: a list that repeats gives its songs the same uids each round.
NSString *SGQueueKeyNow(NSArray<SGQueueEntry *> *then, NSString *key, NSArray<SGQueueEntry *> *now);

@protocol SGQueuePlayer <NSObject>
// `queue` is Spotify's own, nil when it has none.
- (void)readQueue:(void (^)(id queue, NSArray<SPTPlayerTrack *> *next))done;
- (void)write:(NSArray<SPTPlayerTrack *> *)next in:(id)queue done:(void (^)(BOOL taken))done;
- (void)after:(double)seconds do:(dispatch_block_t)block;
@end

@protocol SGQueueEditPlayer <SGQueuePlayer>
// Spotify's own Add to Queue.
- (void)add:(SPTPlayerTrack *)track done:(void (^)(BOOL taken))done;
@end

@interface SGQueueEditor : NSObject
// `changed` runs whenever `entries` is another list.
- (instancetype)initWithPlayer:(id<SGQueueEditPlayer>)player changed:(void (^)(void))changed;
// What is shown: Spotify's last report, with the edits on their way to it already in.
@property (nonatomic, copy, readonly) NSArray<SGQueueEntry *> *entries;
// An edit is on its way to Spotify.
@property (nonatomic, readonly) BOOL busy;
- (void)reload;
// Spotify reported its queue.
- (void)queueIs:(NSArray<SPTPlayerTrack *> *)next;
- (void)remove:(NSSet<NSString *> *)keys;
// Puts `key` right behind `after`, or first for nil. A song stays in its own part: Spotify plays what was queued before the
// album whatever the order, so one dropped in the part above goes to the front of its own. NO when it would not move, or was
// dropped in a part below.
- (BOOL)move:(NSString *)key after:(NSString *)after;
// Behind the songs the listener queued. `done` hears whether Spotify took it, however late, and nothing when it never answers.
- (void)add:(SPTPlayerTrack *)track done:(void (^)(BOOL added))done;
@end
