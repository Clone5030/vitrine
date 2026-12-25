// Keeps the listener's own queue through a session of Vitrine DJ. Spotify drops the songs that wait behind the DJ's when
// something else plays, and when it is closed, so they are stored here and put back.
//
// A stored song is forgotten only when it was seen playing, when the listener took it out, or when Spotify has it in its
// queue again. A refused or unanswered command, or Spotify closed between two steps, leaves it stored. Each account has its
// own. The songs behind a session that another device started are kept too, for when that device does not put them back.
//
// Foundation only, and Spotify's player behind a protocol: harness/vitrine-dj runs it against a player that refuses,
// delays, never answers and is closed at any step. Main queue.
#import <Foundation/Foundation.h>
#import "SGDJSets.h"

// The queue as it was read.
@interface SGDJQueueNow : NSObject
@property (nonatomic, strong) id queue;               // Spotify's own
@property (nonatomic, copy) NSString *revision;       // new with each change of the queue
@property (nonatomic, copy) NSString *context;        // the address of what plays, nil when nothing does
@property (nonatomic, copy) NSArray<id<SGDJQueued>> *next;
@property (nonatomic, strong) id<SGDJQueued> current;           // the song that plays
@property (nonatomic, copy) NSArray<id<SGDJQueued>> *before;    // that one and those played before it, in any order
@property (nonatomic, readonly) NSSet<NSString *> *played;      // their uids
@end

@protocol SGDJPlayer <NSObject>
// Nil while Spotify has no queue yet, or still the one of an earlier song.
- (void)readQueue:(void (^)(SGDJQueueNow *now))done;
// These answer nil, or why Spotify refused.
- (void)write:(NSArray *)next in:(SGDJQueueNow *)now done:(void (^)(NSError *error))done;
- (void)queueSong:(NSString *)uri done:(void (^)(NSError *error))done;
- (id<SGDJQueued>)song:(NSString *)uri uid:(NSString *)uid;   // as a song of the session
- (void)after:(double)seconds do:(dispatch_block_t)block;
@property (nonatomic, copy, readonly) NSString *account;   // that is signed in, nil until it is known
@end

@interface SGDJKeeper : NSObject
// `mark` is how the address of each session starts. `kept` is what `save` was last given, nil at first.
- (instancetype)initWithPlayer:(id<SGDJPlayer>)player mark:(NSString *)mark kept:(NSDictionary *)kept save:(void (^)(NSDictionary *kept))save;
// Whether `kept` has songs of any account, or a session whose songs can still be in the queue.
+ (BOOL)isNeeded:(NSDictionary *)kept;
// Vitrine DJ was switched off: what is stored is put back, whatever plays, and the sessions' songs go once something else does.
@property (nonatomic) BOOL off;
@property (nonatomic, readonly, getter=isDone) BOOL done;   // off, and nothing of this account's is left to do
// Gives the address for a new session of `count` songs, once the queue was read and the listener's songs in it are stored; nil
// when it could not be read for 15 s.
- (void)start:(NSUInteger)count play:(void (^)(NSString *address))play;
// Whether this device started the session at `context`: only that one adds sets to it and keeps its queue.
- (BOOL)owns:(NSString *)context;
// At each change of the player's state.
- (void)plays:(NSString *)context;
// The app came to the front: until now Spotify may have been suspended.
- (void)woke;
// At each change of the queue.
- (void)queueIs:(SGDJQueueNow *)now;
// The listener rearranged the queue in Spotify, from that of `revision` to these songs, each as its address and uid.
- (void)listenerSet:(NSArray<NSArray<NSString *> *> *)songs revision:(NSString *)revision;
// How many of the session's songs are to come; NSNotFound while that is not known, and once another session was asked for.
- (void)left:(void (^)(NSUInteger left))done;
// Puts a set behind the session's songs, or in the place of those to come (`replacing`). Answers once: whether it is in the queue.
- (void)add:(NSArray<id<SGDJQueued>> *)songs to:(NSString *)context replacing:(BOOL)replacing done:(void (^)(BOOL added))done;
// Of the session's songs to come only these addresses stay in the queue. Answers once: whether the others are out. They stay when one of them plays
// by then.
- (void)leave:(NSSet<NSString *> *)songs in:(NSString *)context done:(void (^)(BOOL out))done;
// Makes `song` the next one, and behind it comes the song that plays, the one with `uid`, once more: after a skip the queue goes on as it does now.
// Answers once: the uid that `song` has there, or nil when another song plays by then or Spotify refuses.
- (void)bringBack:(NSString *)song over:(NSString *)uid in:(NSString *)context done:(void (^)(NSString *uid))done;
@end
