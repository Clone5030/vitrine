// SGLRU.h says what the table is for.
#import "SGLRU.h"
#import <os/lock.h>

@interface SGLRUNode : NSObject {
@public
    id key;
    id object;
    SGLRUNode *next;                      // toward the least recent; the list owns its nodes through these
    __unsafe_unretained SGLRUNode *prev;  // toward the most recent
}
@end

@implementation SGLRUNode
@end

static os_unfair_lock sg_playingLock = OS_UNFAIR_LOCK_INIT;
static NSString *sg_playing;

void SGLRUSetPlaying(NSString *track) {
    track = [track copy];
    os_unfair_lock_lock(&sg_playingLock);
    sg_playing = track;
    os_unfair_lock_unlock(&sg_playingLock);
}

NSString *SGLRUPlaying(void) {
    os_unfair_lock_lock(&sg_playingLock);
    NSString *track = sg_playing;
    os_unfair_lock_unlock(&sg_playingLock);
    return track;
}

// Keys are the id itself, its URI (spotify:track:<id>) or the id with more after it (<id>|<language>|).
static BOOL holdsPlaying(id key, NSString *playing) {
    return playing && [key isKindOfClass:NSString.class] && [(NSString *)key containsString:playing];
}

@implementation SGLRU {
    NSMutableDictionary *_nodes;
    SGLRUNode *_head;                       // most recent
    __unsafe_unretained SGLRUNode *_tail;   // least recent
    os_unfair_lock _lock;                   // a read reorders the list, so every call takes it
}

- (instancetype)initWithLimit:(NSUInteger)limit {
    if ((self = [super init])) {
        _limit = MAX(limit, 1);
        _nodes = [NSMutableDictionary dictionaryWithCapacity:_limit + 1];
        _lock = OS_UNFAIR_LOCK_INIT;
    }
    return self;
}

- (NSUInteger)count {
    os_unfair_lock_lock(&_lock);
    NSUInteger count = _nodes.count;
    os_unfair_lock_unlock(&_lock);
    return count;
}

- (NSArray *)allKeys {
    os_unfair_lock_lock(&_lock);
    NSArray *keys = _nodes.allKeys;
    os_unfair_lock_unlock(&_lock);
    return keys;
}

static void lruUnlink(SGLRU *self, SGLRUNode *node) {
    SGLRUNode *keep = node;   // held while its neighbours let go of it
    if (keep->prev) keep->prev->next = keep->next;
    else self->_head = keep->next;
    if (keep->next) keep->next->prev = keep->prev;
    else self->_tail = keep->prev;
    keep->next = nil;
    keep->prev = nil;
}

static void pushFront(SGLRU *self, SGLRUNode *node) {
    node->next = self->_head;
    if (self->_head) self->_head->prev = node;
    self->_head = node;
    if (!self->_tail) self->_tail = node;
}

static void touch(SGLRU *self, SGLRUNode *node) {
    if (node == self->_head) return;
    lruUnlink(self, node);
    pushFront(self, node);
}

- (id)objectForKey:(id)key {
    if (!key) return nil;
    os_unfair_lock_lock(&_lock);
    SGLRUNode *node = _nodes[key];
    if (node) touch(self, node);
    id object = node ? node->object : nil;
    os_unfair_lock_unlock(&_lock);
    return object;
}

- (id)peekObjectForKey:(id)key {
    if (!key) return nil;
    os_unfair_lock_lock(&_lock);
    SGLRUNode *node = _nodes[key];
    id object = node ? node->object : nil;
    os_unfair_lock_unlock(&_lock);
    return object;
}

- (void)setObject:(id)object forKey:(id)key {
    if (!key) return;
    if (!object) {
        [self removeObjectForKey:key];
        return;
    }
    NSMutableArray *gone = nil;
    os_unfair_lock_lock(&_lock);
    SGLRUNode *node = _nodes[key];
    if (node) {
        node->object = object;
        touch(self, node);
    } else {
        node = [SGLRUNode new];
        node->key = [key copy];
        node->object = object;
        _nodes[node->key] = node;
        pushFront(self, node);
        gone = [self trim];
    }
    os_unfair_lock_unlock(&_lock);
    // Told outside the lock, so the owner may use the table from `evicted`.
    if (_evicted) for (SGLRUNode *each in gone) _evicted(each->key, each->object);
    if (gone.count && _trimmed) _trimmed();
}

// Past the limit, lets go of the least recent keys that neither hold the playing track nor `spare` keeps, from the tail, until the table is down to
// `limit - slack`, and answers them. The new key, at the head, is never one of them. Under the lock: `spare` must
// not use the table.
- (NSMutableArray *)trim {
    if (_nodes.count <= _limit) return nil;
    NSUInteger target = _limit - MIN(_slack, _limit - 1);
    NSMutableArray *gone = nil;
    NSString *playing = SGLRUPlaying();
    SGLRUNode *node = _tail;
    while (_nodes.count > target && node && node != _head) {
        SGLRUNode *before = node->prev;
        if (!holdsPlaying(node->key, playing) && (!_spare || !_spare(node->key, node->object))) {
            if (!gone) gone = [NSMutableArray arrayWithCapacity:1];
            [gone addObject:node];
            [_nodes removeObjectForKey:node->key];
            lruUnlink(self, node);
        }
        node = before;
    }
    return gone;
}

- (void)removeObjectForKey:(id)key {
    if (!key) return;
    os_unfair_lock_lock(&_lock);
    SGLRUNode *node = _nodes[key];
    if (node) {
        lruUnlink(self, node);
        [_nodes removeObjectForKey:key];
    }
    os_unfair_lock_unlock(&_lock);
}

- (void)removeAllObjects {
    os_unfair_lock_lock(&_lock);
    // Taken apart from the tail one node at a time, so a long list is not let go of recursively.
    while (_tail) lruUnlink(self, _tail);
    NSDictionary *nodes = _nodes;   // let go of after the lock, in case an object's dealloc reaches the table
    _nodes = [NSMutableDictionary dictionaryWithCapacity:_limit + 1];
    os_unfair_lock_unlock(&_lock);
    (void)nodes;
}

- (void)dealloc {
    while (_tail) lruUnlink(self, _tail);
}

- (id)objectForKeyedSubscript:(id)key {
    return [self objectForKey:key];
}

- (void)setObject:(id)object forKeyedSubscript:(id)key {
    [self setObject:object forKey:key];
}

@end
