#import "SGQueueEdit.h"

// Spotify can leave a command without an answer, and the queue it reports next can be long in coming.
static const double kPatience = 3;

@implementation SGQueueEntry
- (instancetype)initWithTrack:(SPTPlayerTrack *)track part:(SGQueuePart)part key:(NSString *)key {
    if (!(self = [super init])) return nil;
    _track = track;
    _part = part;
    _key = [key copy];
    return self;
}
@end

static BOOL says(SPTPlayerTrack *track, NSString *field) {
    return [[track.metadata[field] description] isEqualToString:@"true"];
}

NSArray<SGQueueEntry *> *SGQueueEntries(NSArray<SPTPlayerTrack *> *next) {
    NSMutableArray<SGQueueEntry *> *entries = [NSMutableArray arrayWithCapacity:next.count];
    NSCountedSet<NSString *> *seen = [NSCountedSet set];
    BOOL behind = NO;
    for (SPTPlayerTrack *track in next) {
        NSString *address = [track.URI isKindOfClass:NSURL.class] ? [track.URI absoluteString] : [track.URI description] ?: @"";
        SGQueuePart part = SGQueuePartComing;
        if ([address isEqualToString:@"spotify:delimiter"]) behind = YES, part = SGQueuePartHidden;
        else if ([address hasPrefix:@"spotify:ad:"] || says(track, @"hidden")) part = SGQueuePartHidden;
        else if ([track.provider isEqualToString:@"queue"] || says(track, @"is_queued")) part = SGQueuePartQueued;
        else if ([track.provider isEqualToString:@"autoplay"] || says(track, @"autoplay.is_autoplay")) part = SGQueuePartAutoplay;
        else if (behind) part = SGQueuePartHidden;
        NSString *key = track.UID.length ? track.UID : address;
        [seen addObject:key];
        NSUInteger times = [seen countForObject:key];
        if (times > 1) key = [key stringByAppendingFormat:@"#%lu", (unsigned long)times];
        [entries addObject:[[SGQueueEntry alloc] initWithTrack:track part:part key:key]];
    }
    return entries;
}

static NSArray<NSString *> *keysOf(NSArray<SGQueueEntry *> *entries) { return [entries valueForKey:@"key"]; }

static NSUInteger placeOf(NSArray<SGQueueEntry *> *entries, NSString *key) {
    return [entries indexOfObjectPassingTest:^BOOL(SGQueueEntry *entry, NSUInteger i, BOOL *stop) { return [entry.key isEqualToString:key]; }];
}

// Songs that Spotify added behind the ones shown are no change: they stay where they are.
static BOOL begins(NSArray<NSString *> *all, NSArray<NSString *> *first) {
    return all.count >= first.count && [[all subarrayWithRange:NSMakeRange(0, first.count)] isEqualToArray:first];
}

static NSArray<SGQueueEntry *> *without(NSArray<SGQueueEntry *> *entries, NSSet<NSString *> *keys) {
    return [entries filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGQueueEntry *entry, NSDictionary *bindings) {
        return ![keys containsObject:entry.key];
    }]];
}

static NSArray<SGQueueEntry *> *moved(NSArray<SGQueueEntry *> *entries, NSString *key, NSString *after) {
    NSUInteger from = placeOf(entries, key);
    if (from == NSNotFound || [key isEqualToString:after]) return entries;
    SGQueueEntry *entry = entries[from];
    NSMutableArray<SGQueueEntry *> *left = [entries mutableCopy];
    [left removeObjectAtIndex:from];
    NSUInteger to = after ? placeOf(left, after) : NSNotFound;
    if (after && to == NSNotFound) return entries;
    if (after && left[to].part > entry.part) return entries;
    if (after && left[to].part == entry.part) to++;
    else to = [left indexOfObjectPassingTest:^BOOL(SGQueueEntry *other, NSUInteger i, BOOL *stop) { return other.part == entry.part; }];
    [left insertObject:entry atIndex:to == NSNotFound ? from : to];
    return left;
}

@interface SGQueueChange : NSObject
@property (nonatomic, copy) NSArray<NSString *> *shown;   // the keys it was made on
@property (nonatomic, copy) NSArray<SGQueueEntry *> *(^apply)(NSArray<SGQueueEntry *> *entries);
@end
@implementation SGQueueChange
@end

@implementation SGQueueEditor {
    id<SGQueueEditPlayer> _player;
    void (^_changed)(void);
    NSMutableArray<SGQueueChange *> *_changes;   // the first is under way
    NSUInteger _turn;                            // an answer to an earlier turn counts for nothing
    NSArray<NSString *> *_written;               // the queue as it was fetched for the write that is under way
    NSArray<SPTPlayerTrack *> *_reported;        // another one than that, heard since
    BOOL _taken;
}

- (instancetype)initWithPlayer:(id<SGQueueEditPlayer>)player changed:(void (^)(void))changed {
    if (!(self = [super init])) return nil;
    _player = player;
    _changed = [changed copy];
    _changes = [NSMutableArray array];
    _entries = @[];
    return self;
}

- (void)show:(NSArray<SGQueueEntry *> *)entries {
    _entries = [entries copy];
    _changed();
}

- (BOOL)busy { return _changes.count > 0; }

- (void)reload {
    if (_changes.count) return;   // read at its end anyway
    NSUInteger turn = ++_turn;
    __weak SGQueueEditor *weakSelf = self;
    [_player readQueue:^(id queue, NSArray<SPTPlayerTrack *> *next) {
        SGQueueEditor *editor = weakSelf;
        if (editor && editor->_turn == turn) [editor show:SGQueueEntries(next)];
    }];
}

- (void)queueIs:(NSArray<SPTPlayerTrack *> *)next {
    if (!_changes.count) {
        _turn++;   // a read that was asked for before this has an older queue
        [self show:SGQueueEntries(next)];
        return;
    }
    // A report right after a write can still be of the queue before it.
    if (!_written || [keysOf(SGQueueEntries(next)) isEqualToArray:_written]) return;
    _reported = [next copy];
    if (_taken) [self settle];
}

- (void)remove:(NSSet<NSString *> *)keys {
    [self change:^(NSArray<SGQueueEntry *> *entries) { return without(entries, keys); }];
}

- (BOOL)move:(NSString *)key after:(NSString *)after {
    return [self change:^(NSArray<SGQueueEntry *> *entries) { return moved(entries, key, after); }];
}

- (BOOL)change:(NSArray<SGQueueEntry *> *(^)(NSArray<SGQueueEntry *> *entries))apply {
    NSArray<NSString *> *shown = keysOf(_entries);
    NSArray<SGQueueEntry *> *after = apply(_entries);
    if ([keysOf(after) isEqualToArray:shown]) return NO;
    SGQueueChange *change = [SGQueueChange new];
    change.shown = shown;
    change.apply = apply;
    [_changes addObject:change];
    if (_changes.count == 1) [self begin];
    // Only what is still under way is shown ahead of Spotify: a player that answers at once has reported by now.
    if ([_changes containsObject:change]) [self show:after];
    return YES;
}

- (void)begin {
    SGQueueChange *change = _changes.firstObject;
    NSUInteger turn = ++_turn;
    _written = nil;
    _reported = nil;
    _taken = NO;
    __weak SGQueueEditor *weakSelf = self;
    [_player after:kPatience do:^{
        SGQueueEditor *editor = weakSelf;
        if (editor && editor->_turn == turn) [editor giveUp];
    }];
    [_player readQueue:^(id queue, NSArray<SPTPlayerTrack *> *next) {
        SGQueueEditor *editor = weakSelf;
        if (!editor || editor->_turn != turn) return;
        NSArray<SGQueueEntry *> *entries = SGQueueEntries(next);
        if (!queue || !begins(keysOf(entries), change.shown)) {
            [editor->_changes removeAllObjects];
            editor->_turn++;
            [editor show:entries];
            return;
        }
        editor->_written = keysOf(entries);
        [editor->_player write:[change.apply(entries) valueForKey:@"track"] in:queue done:^(BOOL taken) {
            SGQueueEditor *writer = weakSelf;
            if (!writer || writer->_turn != turn) return;
            if (!taken) { [writer giveUp]; return; }
            writer->_taken = YES;
            if (writer->_reported) [writer settle];
        }];
    }];
}

// Spotify has the edit in its queue.
- (void)settle {
    NSArray<SPTPlayerTrack *> *next = _reported;
    [_changes removeObjectAtIndex:0];
    if (_changes.count) { [self begin]; return; }
    _turn++;
    [self show:SGQueueEntries(next)];
}

// What Spotify has is shown, whatever became of the edits.
- (void)giveUp {
    [_changes removeAllObjects];
    [self reload];
}
@end
