// A least-recently-used table: a dictionary of nodes on a doubly linked list, most recent first, so a lookup, a
// store and an eviction are each O(1). Reading a key through objectForKey: or a subscript marks it used; peek does
// not. Past `limit`, a store lets go of the least recently used key that `spare` does not keep, and tells
// `evicted`, so a set kept beside the table can drop the same key. Keys `spare` keeps all stay, the table running
// over its limit until one may go.
//
// For tables that NSCache cannot hold: one whose keys must be known as they go, one that must keep some keys
// whatever happens, or one whose entries are someone's choice and must not go when iOS runs low.
// Every call takes an unfair lock (a read needs it too, since it reorders the list), so any thread may use a table;
// `spare` runs under it and must not use the table, `evicted` after it. Foundation only, so Mac harnesses build it.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SGLRU<KeyType, ObjectType> : NSObject
- (instancetype)initWithLimit:(NSUInteger)limit;
@property (nonatomic, readonly) NSUInteger limit;
@property (nonatomic, readonly) NSUInteger count;
// A copy of the keys, in no order.
@property (nonatomic, readonly) NSArray<KeyType> *allKeys;
// Asked before a key goes for room, with what it holds; YES keeps it.
@property (nonatomic, copy, nullable) BOOL (^spare)(KeyType key, ObjectType object);
// Told of each key let go for room (not of removeObjectForKey: or removeAllObjects).
@property (nonatomic, copy, nullable) void (^evicted)(KeyType key, ObjectType object);
// Told once after a store let keys go for room, after `evicted` for each of them.
@property (nonatomic, copy, nullable) void (^trimmed)(void);
// Keys let go of together: past `limit`, a store trims the table down to `limit - slack`, so a table whose
// owner pays for each trim (one `trimmed` for the batch) pays once per `slack + 1` new keys. 0, the default, trims
// to `limit`. Set before the table is used.
@property (nonatomic) NSUInteger slack;
- (nullable ObjectType)objectForKey:(KeyType)key;
- (nullable ObjectType)peekObjectForKey:(KeyType)key;
- (void)setObject:(ObjectType)object forKey:(KeyType)key;
- (void)removeObjectForKey:(KeyType)key;
- (void)removeAllObjects;
- (nullable ObjectType)objectForKeyedSubscript:(KeyType)key;
// nil removes the key.
- (void)setObject:(nullable ObjectType)object forKeyedSubscript:(KeyType)key;
@end

// The playing track's id (Spotify's id, or a local file's lyrics key), set when the player moves to a track. No table
// lets go of a key that holds it for room: the playing song's lyrics, credit, meanings and Canvas stay while it plays.
void SGLRUSetPlaying(NSString *_Nullable track);
NSString *_Nullable SGLRUPlaying(void);

NS_ASSUME_NONNULL_END
