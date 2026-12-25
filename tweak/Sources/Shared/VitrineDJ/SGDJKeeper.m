#import "SGDJKeeper.h"

@implementation SGDJQueueNow
- (NSSet<NSString *> *)played { return [NSSet setWithArray:[self.before valueForKey:@"UID"] ?: @[]]; }
@end

static NSString *const kAccounts = @"queues";     // for each account, the two below
static NSString *const kSongs = @"queue";         // [address, uid, how many copies of it are queued or played without this one]
static NSString *const kLater = @"later";         // they were in another device's session, which puts them back first
static NSString *const kSessions = @"sessions";   // the one that plays and the newest, which may not play yet
static NSString *const kPut = @"vitrine-";        // how the uid starts of a song that was put in after a launch
enum { kTries = 5, kLimit = 15, kStale = 5, kNothing = 2, kOthers = 20, kTurn = 5, kWhole = 1, kFirst = 3, kNew = 4, kStill = 10 };

static NSString *address(id<SGDJQueued> song) {
    return [song.URI isKindOfClass:NSURL.class] ? [(NSURL *)song.URI absoluteString] : song.URI;
}

// A song is known by its uid and address together.
static NSString *key(NSString *uri, NSString *uid) { return [NSString stringWithFormat:@"%@ %@", uid, uri]; }

static NSSet<NSString *> *keys(NSArray<id<SGDJQueued>> *songs) {
    NSMutableSet *all = [NSMutableSet set];
    for (id<SGDJQueued> song in songs) if (song.UID) [all addObject:key(address(song), song.UID)];
    return all;
}

@implementation SGDJKeeper {
    id<SGDJPlayer> _player;
    NSMutableDictionary<NSString *, NSDictionary *> *_accounts;
    NSString *_account;
    NSString *_mark;
    void (^_save)(NSDictionary *);
    NSArray<NSArray *> *_songs;
    NSArray<NSArray *> *_theirs;   // the listener's songs in the queue of another device's session
    NSArray<NSString *> *_sessions;
    NSMutableDictionary<NSString *, NSNumber *> *_started;   // since the launch, with how many songs
    NSString *_context;
    NSString *_left;           // what played for the account before this one: its queue has none of this one's songs
    BOOL _launched;            // a session comes back, and songs may have been put behind it before Spotify was closed
    BOOL _held, _later;
    BOOL _filled;              // Spotify has the session's songs in the queue
    BOOL _settled;             // nothing is left to do in this context
    NSSet<NSString *> *_waiting;   // the listener's songs behind the DJ's
    NSArray<id<SGDJQueued>> *_added;
    BOOL _replacing;           // _added comes in the place of the session's songs to come
    NSSet<NSString *> *_stay;  // addresses, of the only ones of the session's songs to come that stay
    void (^_addedDone)(BOOL);
    NSString *_brings, *_over;   // the address of a song that is to play again, and the uid of the one that plays until then
    NSArray<id<SGDJQueued>> *_brought;   // both, as they go in the queue
    void (^_broughtDone)(NSString *);
    NSUInteger _tries;
    BOOL _asking, _again, _due;
    NSUInteger _changes;
    BOOL _changing;            // what plays or the queue changed less than kWhole ago: a report can lack songs that are in it
    BOOL _new;                 // the context began less than kNew ago, and no more than kFirst songs were to come in it so far
    NSCountedSet<NSString *> *_old;   // revisions that were replaced: a read soon after it can still give that queue
    NSString *_starting;       // the session that was asked for and does not play yet
    SGDJQueueNow *_last;       // the newest queue that was reported or read
    NSString *_lastAccount;    // whose it is, nil when that was not known
    NSUInteger _edits;
    BOOL _edited;              // by the listener, and the queue was not read since
}

- (instancetype)initWithPlayer:(id<SGDJPlayer>)player mark:(NSString *)mark kept:(NSDictionary *)kept save:(void (^)(NSDictionary *))save {
    if (!(self = [super init])) return nil;
    _player = player;
    _mark = mark;
    _save = save;
    _accounts = [kept[kAccounts] mutableCopy] ?: [NSMutableDictionary dictionary];
    _songs = @[];
    _sessions = @[];
    _theirs = @[];
    _started = [NSMutableDictionary dictionary];
    _old = [NSCountedSet set];
    return self;
}

+ (BOOL)isNeeded:(NSDictionary *)kept {
    for (NSDictionary *account in [kept[kAccounts] allValues]) if ([account[kSongs] count] || [account[kSessions] count]) return YES;
    return NO;
}

- (BOOL)isDone { return _off && _account && !_songs.count && !_sessions.count; }

// Each account has its own songs. NO until Spotify has said which one is signed in.
- (BOOL)knowsAccount {
    NSString *account = _player.account;
    if (!account) return NO;
    if ([account isEqualToString:_account]) return YES;
    _left = _account ? _context : nil;
    _account = account;
    _songs = _accounts[account][kSongs] ?: @[];
    _sessions = _accounts[account][kSessions] ?: @[];
    _later = [_accounts[account][kLater] boolValue];
    _theirs = @[];
    [_started removeAllObjects];   // the player's last state can still be the session of the account before
    _context = _starting = nil;
    if (_later) [self holdFor:kOthers];
    if (_lastAccount && ![_lastAccount isEqualToString:account]) _last = nil;
    _edited = NO;
    [self addEnds:NO];
    [self bringEnds:nil];
    return YES;
}

- (void)store {
    _accounts[_account] = @{kSongs: _songs, kSessions: _sessions, kLater: @(_later && _songs.count)};
    _save(@{kAccounts: [_accounts copy]});
}

- (BOOL)owns:(NSString *)context { return context && !_off && ([_sessions containsObject:context] || _started[context]); }

- (BOOL)isLeft:(NSString *)context { return [context hasPrefix:_mark] && [context isEqualToString:_left] && ![self owns:context]; }

- (void)keep:(NSArray<NSArray *> *)songs {
    if ([songs isEqualToArray:_songs]) return;
    _songs = songs;
    [self store];
}

// `song` becomes `other`, or goes when that is nil. Two copies of a song can have the same uid: one of them changes.
- (void)change:(NSArray *)song to:(NSArray *)other {
    NSUInteger at = [_songs indexOfObjectPassingTest:^BOOL(NSArray *one, NSUInteger i, BOOL *stop) { return [one[0] isEqualToString:song[0]] && [one[1] isEqualToString:song[1]]; }];
    if (at == NSNotFound) return;
    NSMutableArray *songs = [_songs mutableCopy];
    if (other) songs[at] = other;
    else [songs removeObjectAtIndex:at];
    [self keep:songs];
}

- (BOOL)isListeners:(id<SGDJQueued>)song {
    return song.UID && address(song) && ![song.UID hasPrefix:_mark] && !SGDJIsAutoplay(song);
}

// How often each of the listener's songs is in `list` as one queued by hand, stored or not.
- (NSCountedSet<NSString *> *)queuedIn:(NSArray<id<SGDJQueued>> *)list {
    NSCountedSet<NSString *> *queued = [NSCountedSet set];
    for (id<SGDJQueued> song in list) if ([song.provider isEqualToString:@"queue"] && [self isListeners:song]) [queued addObject:address(song)];
    return queued;
}

typedef NS_ENUM(NSInteger, SGDJCopies) { Queued, PutBack, Any };

// The listener's songs that are not stored, by address: one that was put back has a new uid.
- (NSCountedSet<NSString *> *)othersIn:(NSArray<id<SGDJQueued>> *)list of:(SGDJCopies)copies {
    NSSet<NSString *> *stored = [self storedKeys];
    NSCountedSet<NSString *> *others = [NSCountedSet set];
    for (id<SGDJQueued> song in list) {
        BOOL counts = copies == Any || (copies == Queued ? [song.provider isEqualToString:@"queue"] : [song.UID hasPrefix:kPut]);
        if (counts && [self isListeners:song] && ![stored containsObject:key(address(song), song.UID)]) [others addObject:address(song)];
    }
    return others;
}

// Whether a stored song is back, or was: this app or another device put it in the queue, and was closed, suspended or silent
// before that was known here. `queued` are those to come and those played.
static BOOL arrived(NSArray *song, NSCountedSet<NSString *> *queued) {
    return [queued countForObject:song[0]] > [song[2] unsignedIntegerValue];
}

// The stored songs that are neither in the queue of `now` nor known to have been in it since they were stored.
- (NSArray<NSArray *> *)goneIn:(SGDJQueueNow *)now {
    BOOL theirs = [self isOthers:now.context], ours = [self owns:now.context];
    NSCountedSet *queued = [self queuedIn:[now.next arrayByAddingObjectsFromArray:now.before]];
    // In a session, one that was put back is a song of the session.
    NSCountedSet *back = theirs || (ours && _launched) ? [self othersIn:now.next of:theirs ? PutBack : _filled ? Any : Queued] : nil, *same = [NSCountedSet set];
    NSSet *there = [keys(now.next) setByAddingObjectsFromSet:keys(now.before)];
    NSMutableArray *gone = [NSMutableArray array];
    for (NSArray *song in _songs) {
        if ([there containsObject:key(song[0], song[1])]) continue;
        BOOL returned = [back countForObject:song[0]] > [same countForObject:song[0]];
        [same addObject:song[0]];
        if (!returned && !arrived(song, queued)) [gone addObject:song];
    }
    return gone;
}

// The stored songs that are there, but not as ones queued by hand. The DJ wrote them into the queue of its session, and when
// that is over Spotify drops them or makes them songs of what plays next.
- (NSSet<NSString *> *)leftIn:(SGDJQueueNow *)now {
    NSMutableSet *left = [NSMutableSet set], *safe = [keys(now.before) mutableCopy];
    for (id<SGDJQueued> song in now.next) if ([self isListeners:song]) [[song.provider isEqualToString:@"queue"] ? safe : left addObject:key(address(song), song.UID)];
    [left minusSet:safe];
    [left intersectSet:[self storedKeys]];
    return left;
}

// Those, and the ones that are gone.
- (NSArray<NSArray *> *)missingIn:(SGDJQueueNow *)now {
    NSArray<NSArray *> *gone = [self goneIn:now];
    NSSet<NSString *> *left = [self leftIn:now];
    NSMutableArray<NSArray *> *songs = [NSMutableArray array];
    for (NSArray *song in _songs) if ([gone containsObject:song] || [left containsObject:key(song[0], song[1])]) [songs addObject:song];
    return songs;
}

// The listener's songs in the queue, in its order, and behind them the stored ones that are not in it. In a session
// everything but the DJ's songs is the listener's; elsewhere only what is queued by hand is known to be.
- (NSArray<NSArray *> *)songsWith:(SGDJQueueNow *)now {
    if ([self isLeft:now.context]) return _songs;
    NSMutableArray *songs = [NSMutableArray array];
    NSSet *stored = [self storedKeys], *played = keys(now.before);
    NSCountedSet<NSString *> *copies = [self queuedIn:now.before], *behind = [self queuedIn:now.next];
    for (id<SGDJQueued> song in now.next) {
        if (![self isListeners:song]) continue;
        if ([song.provider isEqualToString:@"queue"]) [behind removeObject:address(song)];
        NSString *known = key(address(song), song.UID);
        if (![played containsObject:known] && ([now.context hasPrefix:_mark] || [song.provider isEqualToString:@"queue"] || [stored containsObject:known])) {
            [songs addObject:@[address(song), song.UID, @([copies countForObject:address(song)] + [behind countForObject:address(song)])]];
            [copies addObject:address(song)];
        }
    }
    return [songs arrayByAddingObjectsFromArray:[self goneIn:now]];
}
- (NSSet<NSString *> *)storedKeys {
    NSMutableSet *all = [NSMutableSet set];
    for (NSArray *song in _songs) [all addObject:key(song[0], song[1])];
    return all;
}

#pragma mark - One thing at a time

// `then` gets the answer, or NSNull after kLimit. A look asked for in between comes after it.
- (void)ask:(void (^)(void (^answer)(id)))what then:(void (^)(id answer))then {
    _asking = YES;
    __block BOOL over = NO;
    void (^end)(id) = ^(id answer) {
        if (over) return;
        over = YES;
        self->_asking = NO;
        then(answer);
        if (self->_again && !self->_asking) [self look];
    };
    what(end);
    [_player after:kLimit do:^{ end(NSNull.null); }];
}

- (BOOL)isNow:(SGDJQueueNow *)now {
    return [now isKindOfClass:SGDJQueueNow.class] && [_player.account isEqualToString:_account] && [now.context isEqualToString:_context] && !(now.revision && [_old containsObject:now.revision]);
}

- (void)newest:(SGDJQueueNow *)now {
    if (![now.revision isEqualToString:_last.revision]) {
        [self replaced:_last.revision];
        [self changed];
    }
    while (now.revision && [_old containsObject:now.revision]) [_old removeObject:now.revision];
    if (now.next.count > kFirst && [now.context isEqualToString:_context]) _new = NO;
    _last = now;
    _lastAccount = _player.account;
}

- (void)replaced:(NSString *)revision {
    if (!revision) return;
    [_old addObject:revision];
    [_player after:kStale do:^{ [self->_old removeObject:revision]; }];
}

// After a start Spotify first reports kFirst songs of the queue at most, and the others half a second later, or 2 s when the
// device is busy. A write made from that takes only those out, and the listener's songs behind them would be put back a
// second time.
- (void)changed {
    NSUInteger change = ++_changes;
    _changing = YES;
    [_player after:kWhole do:^{
        if (change != self->_changes) return;
        self->_changing = NO;
        if (self->_again) [self look];
    }];
}

- (BOOL)mayLack:(SGDJQueueNow *)now { return _changing || (_new && now.next.count == kFirst); }

- (void)look {
    if (_asking || _changing || _edited || _starting || (_held && ![self owns:_context] && ![self isOthers:_context])) { _again = YES; return; }
    _again = NO;
    [self ask:^(void (^answer)(id)) { [self->_player readQueue:answer]; } then:^(SGDJQueueNow *now) {
        // An edit made during the read is looked at when it has settled, and a start when it plays.
        if (self->_edited || self->_starting) { self->_again = YES; return; }
        if (![self isNow:now]) { [self retry]; return; }
        [self newest:now];
        if ([self mayLack:now]) { self->_again = YES; return; }
        if ([self owns:now.context]) [self session:now];
        else [self other:now];
    }];
}

// A second later, kTries times. After that the next change of the player's state starts over.
- (void)retry {
    if (!_tries) {
        [self addEnds:NO];
        [self bringEnds:nil];
        return;
    }
    if (_due) return;
    _tries--;
    _due = YES;
    [_player after:1 do:^{
        self->_due = NO;
        [self look];
    }];
}

- (void)addEnds:(BOOL)added {
    void (^done)(BOOL) = _addedDone;
    _added = nil;
    _stay = nil;
    _addedDone = nil;
    if (done) done(added);
}

- (void)bringEnds:(NSString *)uid {
    void (^done)(NSString *) = _broughtDone;
    _brings = _over = nil;
    _brought = nil;
    _broughtDone = nil;
    if (done) done(uid);
}

// Spotify refuses when the queue changed since it was read.
- (void)write:(NSArray *)next in:(SGDJQueueNow *)now then:(void (^)(BOOL written))then {
    [self ask:^(void (^answer)(id)) { [self->_player write:next in:now done:answer]; } then:^(id problem) {
        if (!problem) [self replaced:now.revision];
        then(!problem);
    }];
}

#pragma mark - What plays

- (void)plays:(NSString *)context {
    if (!context || ![self knowsAccount]) return;
    if (![context isEqualToString:_context]) {
        // Another device's session has ended: that device puts the songs back first.
        BOOL others = [self isOthers:_context];
        if (others && ![self owns:context] && ![self isOthers:context]) {
            _later = YES;
            [self keep:[_songs arrayByAddingObjectsFromArray:_theirs]];
            _theirs = @[];
            if (_songs.count) [self holdFor:kOthers];
        }
        _launched = !_context;
        _context = context;
        _starting = nil;
        _filled = _settled = NO;
        _waiting = nil;
        _edited = NO;
        [self addEnds:NO];
        [self bringEnds:nil];
        [self changed];
        _new = YES;
        [_player after:kNew do:^{
            if (![context isEqualToString:self->_context]) return;
            self->_new = NO;
            if (self->_again) [self look];
        }];
        // The first of two starts in a row can be the one that plays.
        if (_started[context] && ![_sessions containsObject:context]) {
            _sessions = @[context, _sessions.lastObject];
            [self store];
        }
        if (_last) [self queueIs:_last];   // it can be reported before the session is
    }
    _tries = kTries;
    // After an error both devices try again at the same change of what plays: the one that started the session goes first.
    if (_later && _songs.count && ![self owns:context] && ![self isOthers:context]) [self holdFor:kTurn];
    if (!_settled || [self owns:context]) [self look];
}

- (void)queueIs:(SGDJQueueNow *)now {
    [self newest:now];
    if (!_account || ![self isNow:now]) return;
    if ([self owns:_context]) [self keep:[self songsWith:now]];
    else if ([self isOthers:_context]) [self theyHave:now];
    else {
        if (_later) [self keep:[self missingIn:now]];   // the other device put them back, and the listener can take them out again
        if ([self hasOurs:now]) { _settled = NO; _tries = kTries; [self look]; }
    }
}

// Whether songs of a session are to come although something else plays.
- (BOOL)hasOurs:(SGDJQueueNow *)now {
    for (id<SGDJQueued> song in now.next) if ([song.UID hasPrefix:_mark]) return YES;
    return NO;
}

- (BOOL)isOthers:(NSString *)context { return !_off && [context hasPrefix:_mark] && ![self owns:context]; }

// Another device that has a song in the queue of its session puts it back. In case it cannot, as when Spotify is closed there,
// the songs are kept here as well.
- (void)theyHave:(SGDJQueueNow *)now {
    if (_starting || [self isLeft:now.context]) return;
    _filled |= SGDJLeft(now.next, now.context, now.played) > 0;
    NSArray<NSArray *> *gone = [self goneIn:now], *all = [self songsWith:now];
    _theirs = [all subarrayWithRange:NSMakeRange(0, all.count - gone.count)];
    [self keep:gone];
}

- (void)holdFor:(double)seconds {
    if (_held) return;
    _held = YES;
    [_player after:seconds do:^{
        self->_held = NO;
        [self look];
    }];
}

// What was seen before this app was suspended is old. The session's queue is read again, since Spotify may not report it.
- (void)woke {
    _theirs = @[];
    if (![self isOthers:_context]) return;
    _settled = NO;
    _tries = kTries;
    [self look];
}

// A session's own id, and those it took over.
- (NSArray<NSString *> *)ids:(NSString *)context { return [[context substringFromIndex:_mark.length] componentsSeparatedByString:@":"]; }

- (void)start:(NSUInteger)count play:(void (^)(NSString *))play { [self start:count play:play waited:0]; }

- (void)start:(NSUInteger)count play:(void (^)(NSString *))play waited:(double)waited {
    __block BOOL over = NO;
    void (^then)(SGDJQueueNow *) = ^(SGDJQueueNow *now) {
        if (over) return;
        over = YES;
        BOOL known = [self knowsAccount];
        BOOL nothing = now && !now.context && waited >= kNothing;   // right after a launch Spotify may still bring something back
        if (![self isNow:now] && !nothing) now = [self isNow:self->_last] ? self->_last : nil;
        BOOL whole = ![self mayLack:now] || waited >= kStill;
        if (known && now && whole) play([self addressAfter:now count:count]);
        else if (waited >= kLimit) play(nil);
        else [self->_player after:0.5 do:^{ [self start:count play:play waited:waited + 0.5]; }];
    };
    [_player readQueue:then];
    [_player after:kLimit do:^{ if (!over) { over = YES; play(nil); } }];
}

// A new session's address, with what waits in `now` stored. It names the sessions it took the place of.
- (NSString *)addressAfter:(SGDJQueueNow *)now count:(NSUInteger)count {
    NSString *address = [_mark stringByAppendingString:NSUUID.UUID.UUIDString];
    if ([now.context hasPrefix:_mark]) {
        NSArray *ids = [self ids:now.context];
        if ([self owns:now.context]) ids = [ids subarrayWithRange:NSMakeRange(1, ids.count - 1)];
        for (NSString *taken in ids) address = [address stringByAppendingFormat:@":%@", taken];
    }
    _started[address] = @(count);
    _later = NO;
    _sessions = [self owns:now.context] ? @[now.context, address] : @[address];
    _theirs = @[];
    _songs = [self songsWith:now];
    [self store];
    // Until it plays the list stays as it is: the queue that these songs are in goes with what plays now.
    _starting = address;
    [_player after:kLimit do:^{
        if (self->_starting != address) return;
        self->_starting = nil;
        [self look];
    }];
    return address;
}

// Spotify puts a new session's songs in the queue in parts, and the later ones at its end.
- (BOOL)isWhole:(SGDJQueueNow *)now {
    if (!SGDJLeft(now.next, now.context, now.played)) return NO;
    NSMutableSet *all = [now.played mutableCopy];
    for (id<SGDJQueued> song in now.next) if (song.UID) [all addObject:song.UID];
    [all filterUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH %@", now.context]];
    return all.count >= _started[now.context].unsignedIntegerValue;
}

- (void)session:(SGDJQueueNow *)now {
    NSArray<id<SGDJQueued>> *next = now.next;
    [self keep:[self songsWith:now]];
    if (!_filled && _tries && ![self isWhole:now]) {
        [self retry];
        return;
    }
    _filled = YES;

    BOOL started = _started[now.context] != nil;
    NSMutableArray<id<SGDJQueued>> *whole = [next mutableCopy];
    if (!_settled) {
        NSUInteger end = [next indexOfObjectPassingTest:^BOOL(id<SGDJQueued> song, NSUInteger i, BOOL *stop) { return SGDJIsAutoplay(song); }];
        for (NSArray *song in [self goneIn:now]) {
            NSString *uid = song[1];
            if (!started && ![uid hasPrefix:kPut]) {
                uid = [kPut stringByAppendingString:NSUUID.UUID.UUIDString];
                [self change:song to:@[song[0], uid, song[2]]];
            }
            [whole insertObject:[_player song:song[0] uid:uid] atIndex:end == NSNotFound ? whole.count : end++];
        }
    }
    // Everything queued before a session started is behind it.
    if (!_waiting) {
        NSMutableSet *all = [NSMutableSet set];
        for (NSArray *song in _songs) [all addObject:song[1]];
        _waiting = started ? all : SGDJWaiting(whole, _mark, now.played);
    }
    if (_brings && ![now.current.UID isEqualToString:_over]) [self bringEnds:nil];
    if (_settled && !_added && !_brings) return;
    if (_added && _replacing) {
        NSSet<NSString *> *new = [NSSet setWithArray:[_added valueForKey:@"UID"]];   // there already when the queue is read again after the write
        [whole filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id<SGDJQueued> song, NSDictionary *bindings) {
            return ![song.UID hasPrefix:now.context] || [new containsObject:song.UID];
        }]];
    }
    if (_stay) {
        BOOL (^goes)(id<SGDJQueued>) = ^BOOL(id<SGDJQueued> song) { return [song.UID hasPrefix:now.context] && ![self->_stay containsObject:address(song)]; };
        if (goes(now.current)) {
            [self addEnds:NO];
            if (_brings) [self look];
            return;
        }
        [whole filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id<SGDJQueued> song, NSDictionary *bindings) { return !goes(song); }]];
    }

    if (_brings) {
        NSString *(^uid)(NSString *) = ^(NSString *start) { return [start stringByAppendingString:NSUUID.UUID.UUIDString]; };
        NSString *ours = [now.context stringByAppendingString:@":"];
        if (!_brought) _brought = @[[_player song:_brings uid:uid(ours)], [_player song:address(now.current) uid:uid([_over hasPrefix:_mark] ? ours : kPut)]];
        NSSet<NSString *> *there = keys(whole);   // when the queue is read again after the write
        NSUInteger at = 0;
        for (id<SGDJQueued> song in _brought) if (![there containsObject:key(address(song), song.UID)]) [whole insertObject:song atIndex:at++];
    }

    NSArray *sorted = SGDJQueue(whole, _added, _mark, now.context, _waiting, now.played);
    void (^settle)(void) = ^{
        self->_settled = YES;
        [self addEnds:YES];
        [self bringEnds:self->_brought.firstObject.UID];
    };
    if ([sorted isEqualToArray:next]) { settle(); return; }
    void (^done)(BOOL) = _addedDone;
    void (^broughtDone)(NSString *) = _broughtDone;
    [self write:sorted in:now then:^(BOOL written) {
        if (![now.context isEqualToString:self->_context]) return;
        if (written && (self->_addedDone != done || self->_broughtDone != broughtDone)) [self look];   // asked for meanwhile, and not in what was written
        else if (written) settle();
        else [self retry];
    }];
}

// Something else plays, or a session of another device.
- (void)other:(SGDJQueueNow *)now {
    BOOL session = [now.context hasPrefix:_mark];
    if (session) { [self putBackIn:now]; return; }
    // The listener's songs go out with the DJ's, to be put back as ones queued by hand: Spotify keeps those whatever plays,
    // and only of those is it known that they need no storing.
    NSSet<NSString *> *left = [self leftIn:now];
    NSMutableArray<id<SGDJQueued>> *without = [NSMutableArray array];
    for (id<SGDJQueued> song in SGDJQueue(now.next, nil, _mark, nil, nil, now.played))
        if (!song.UID || ![left containsObject:key(address(song), song.UID)]) [without addObject:song];
    if ([without isEqualToArray:now.next]) { [self putBackIn:now]; return; }
    // How many others of each song are there is known now, and not after the write.
    NSCountedSet<NSString *> *copies = [self queuedIn:[now.next arrayByAddingObjectsFromArray:now.before]];
    NSMutableArray<NSArray *> *songs = [NSMutableArray array];
    for (NSArray *song in [self missingIn:now]) {
        [songs addObject:@[song[0], song[1], @([copies countForObject:song[0]])]];
        [copies addObject:song[0]];
    }
    [self keep:songs];
    [self write:without in:now then:^(BOOL written) {
        if (![now.context isEqualToString:self->_context]) return;
        if (!written && self->_tries) { [self retry]; return; }
        if (written) now.next = without;
        [self putBackIn:now];
    }];
}

- (void)putBackIn:(SGDJQueueNow *)now {
    if (_starting) { _again = YES; return; }
    if ([self isOthers:now.context]) {
        [self theyHave:now];
        _settled = !_songs.count;
        return;
    }
    NSCountedSet<NSString *> *copies = [self queuedIn:[now.next arrayByAddingObjectsFromArray:now.before]];
    NSArray<NSArray *> *gone = [self goneIn:now], *songs = [self missingIn:now];
    [self keep:songs];
    if (gone.count < songs.count && _tries) { [self retry]; return; }
    _settled = !songs.count;
    if (_off && _sessions.count && ![self hasOurs:now]) {
        _sessions = @[];
        [self store];
    }
    [self putBack:gone copies:copies in:now.context];
}

// At the end of the hand-made queue, one after the other: together they land in any order. The rest waits for the next
// change after an error. A song is marked with the `copies` of it that are in the queue before it is sent, by which
// it is known to have arrived when Spotify is closed or silent before it says so.
- (void)putBack:(NSArray<NSArray *> *)songs copies:(NSCountedSet<NSString *> *)copies in:(NSString *)context {
    if (!songs.count || _starting || ![_player.account isEqualToString:_account] || ![context isEqualToString:_context]) return;
    NSArray *song = songs[0], *rest = [songs subarrayWithRange:NSMakeRange(1, songs.count - 1)];
    // Another device can put them back at the same time.
    NSCountedSet<NSString *> *reported = [self isNow:_last] ? [self queuedIn:[_last.next arrayByAddingObjectsFromArray:_last.before]] : nil;
    if (arrived(song, reported)) {
        [self change:song to:nil];
        _settled = !_songs.count;
        [self putBack:rest copies:copies in:context];
        return;
    }
    NSArray *sent = @[song[0], song[1], @(MAX([copies countForObject:song[0]], [reported countForObject:song[0]]))];
    [self change:song to:sent];
    [self ask:^(void (^answer)(id)) { [self->_player queueSong:song[0] done:answer]; } then:^(id problem) {
        if (problem) {
            if (problem != NSNull.null) [self change:sent to:song];
            return;
        }
        if (self->_starting) return;   // it stays marked, and is found in the queue when the session plays
        [copies addObject:song[0]];
        [self change:sent to:nil];
        self->_settled = !self->_songs.count;
        [self putBack:rest copies:copies in:context];
    }];
}

#pragma mark - The listener's edits

// Only what was in the queue just before can have been taken out: a song that is not back in it yet stays stored. It is forgotten
// at once, since Spotify can be closed the next moment. If Spotify refused the edit, it is stored again when the queue is read.
- (void)listenerSet:(NSArray<NSArray<NSString *> *> *)songs revision:(NSString *)revision {
    if (![self owns:_context]) return;
    if ([_last.context isEqualToString:_context] && [_last.revision isEqualToString:revision]) {
        NSMutableSet *after = [NSMutableSet set];
        for (NSArray *song in songs) [after addObject:key(song[0], song[1])];
        NSSet *before = keys(_last.next);
        NSMutableArray<NSArray *> *left = [NSMutableArray array];
        for (NSArray *song in _songs) {
            NSString *known = key(song[0], song[1]);
            if (![before containsObject:known] || [after containsObject:known]) [left addObject:song];
        }
        [self keep:left];
    }
    _edited = YES;
    NSUInteger edit = ++_edits;
    // A read right after it can still give the queue before it.
    [_player after:1 do:^{ [self readEdit:edit]; }];
}

- (void)readEdit:(NSUInteger)edit {
    if (!_edited || edit != _edits) return;   // edited again, or something else plays
    if (_asking) { [_player after:1 do:^{ [self readEdit:edit]; }]; return; }
    [self ask:^(void (^answer)(id)) { [self->_player readQueue:answer]; } then:^(SGDJQueueNow *now) {
        if (!self->_edited || edit != self->_edits) return;
        self->_edited = NO;
        self->_again = YES;
        if ([now isKindOfClass:SGDJQueueNow.class] && [now.context isEqualToString:self->_context]) self->_waiting = SGDJWaiting(now.next, self->_mark, now.played);
    }];
}

#pragma mark - Sets

- (void)left:(void (^)(NSUInteger))done {
    if ([self owns:_context] && (_asking || _changing || _edited || _due)) {   // each of them ends
        [_player after:0.5 do:^{ [self left:done]; }];
        return;
    }
    if (!_settled || _starting || ![self owns:_context]) { done(NSNotFound); return; }
    [self ask:^(void (^answer)(id)) { [self->_player readQueue:answer]; } then:^(SGDJQueueNow *now) {
        done([self isNow:now] && !self->_starting ? SGDJLeft(now.next, now.context, now.played) : NSNotFound);
    }];
}

- (void)add:(NSArray<id<SGDJQueued>> *)songs to:(NSString *)context replacing:(BOOL)replacing done:(void (^)(BOOL))done {
    if (!_account || ![self owns:context] || ![context isEqualToString:_context]) { done(NO); return; }
    [self addEnds:NO];
    _added = songs;
    _replacing = replacing;
    _addedDone = done;
    _tries = kTries;
    [self look];
}

- (void)leave:(NSSet<NSString *> *)songs in:(NSString *)context done:(void (^)(BOOL))done {
    if (!_account || ![self owns:context] || ![context isEqualToString:_context]) { done(NO); return; }
    [self addEnds:NO];
    _added = @[];
    _stay = songs;
    _replacing = NO;
    _addedDone = done;
    _tries = kTries;
    [self look];
}

- (void)bringBack:(NSString *)song over:(NSString *)uid in:(NSString *)context done:(void (^)(NSString *))done {
    if (!_account || ![self owns:context] || ![context isEqualToString:_context]) { done(nil); return; }
    [self bringEnds:nil];
    _brings = song;
    _over = uid;
    _broughtDone = done;
    _tries = kTries;
    [self look];
}

@end
