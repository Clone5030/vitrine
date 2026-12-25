// Runs the DJ's queue rules (SGDJKeeper.m) against a stand-in for Spotify's player that refuses, is slow, never answers,
// still gives an old queue after a write, and is closed between any two steps. The time is made up, so it takes no waiting.
// What the stand-in does was measured in Spotify 9.1.90 (2026-12-22): docs/tweaks.md, "Playing, and the listener's queue".
#import "Shared/VitrineDJ/SGDJKeeper.h"
#import "Shared/VitrineDJ/SGDJRefusal.h"
#import "queue.h"

static NSString *const kMark = @"dj:";
static int sFailed;
static BOOL sQuiet;
static const NSUInteger kCut = 3;   // songs to come in the first report after a start

@interface Song : NSObject <SGDJQueued>
@property (nonatomic, copy) NSString *UID, *provider;
@property (nonatomic, strong) id URI;
@property (nonatomic, strong) NSDictionary *metadata;
@end
@implementation Song
+ (Song *)song:(NSString *)uri uid:(NSString *)uid from:(NSString *)provider {
    Song *song = [Song new];
    song.URI = uri;
    song.UID = uid;
    song.provider = provider;
    return song;
}
@end

@interface Read : NSObject   // a queue as Spotify gives it
@property (nonatomic, copy) NSArray<Song *> *next, *before;   // with the one that plays before
@property (nonatomic, copy) NSString *revision, *context;
@end
@implementation Read
@end

@interface Event : NSObject
@property (nonatomic) double at;
@property (nonatomic) NSUInteger number;
@property (nonatomic, weak) id owner;
@property (nonatomic) BOOL owned;
@property (nonatomic, copy) dispatch_block_t work;
@end
@implementation Event
@end

typedef NS_ENUM(NSInteger, Fault) { Works, Refuses, Slow, Silent, Lost };   // Silent does it and says nothing, Lost does nothing

@protocol DJ <NSObject>
- (void)start:(NSArray<NSString *> *)songs;
- (void)set:(NSArray<NSString *> *)songs;
- (void)stateChanged;
- (void)queueChanged;
- (void)edited:(NSArray<NSArray<NSString *> *> *)songs revision:(NSString *)revision;
- (void)woke;
- (void)refuse;   // the X, and then the tap on its notice
- (void)undo;
- (void)left:(void (^)(NSUInteger left))done;
- (void)ask:(NSUInteger)count then:(dispatch_block_t)then;   // a start that is asked for and never plays
@end

@interface Core : NSObject
@property (nonatomic, strong) NSMutableArray<Event *> *events;
@property (nonatomic, strong) NSMutableArray<id<DJ>> *devices, *asleep;
@property (nonatomic, strong) NSMutableArray<Song *> *next, *before;
@property (nonatomic, strong) Song *current;
@property (nonatomic, copy) NSString *context, *account;
@property (nonatomic, strong) Read *old;   // what a read gives until staleUntil
@property (nonatomic) double now, staleUntil, noneUntil, fills, cuts;
@property (nonatomic) NSUInteger starts;
@property (nonatomic) BOOL cut, jumped;   // until the whole queue is known: the first three songs only, or those queued by hand missing
@property (nonatomic) BOOL keepsWaiting;   // after a tap on a song that waits, the ones behind it are not marked as queued by hand
@property (nonatomic) NSUInteger revision, numbers, uids, handUids;
@property (nonatomic) BOOL keepsWritten;   // what the DJ wrote into the queue stays when something else plays, the listener's songs too, as in 9.2.10
@property (nonatomic) BOOL dropsHand;   // closing drops hand-queued songs of a session too: 9.1.90 keeps them
@property (nonatomic, strong) NSMutableArray<NSNumber *> *writes, *adds;   // the faults of the next ones
@property (nonatomic, strong) NSMutableArray<NSString *> *heard;
@end
@implementation Core
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _events = [NSMutableArray array];
    _devices = [NSMutableArray array];
    _asleep = [NSMutableArray array];
    _next = [NSMutableArray array];
    _before = [NSMutableArray array];
    _writes = [NSMutableArray array];
    _adds = [NSMutableArray array];
    _heard = [NSMutableArray array];
    _fills = 1;
    _cuts = 0.4;
    _account = @"one";
    return self;
}
- (void)after:(double)seconds for:(id)owner do:(dispatch_block_t)work {
    Event *event = [Event new];
    event.at = self.now + seconds;
    event.number = self.numbers++;
    event.owner = owner;
    event.owned = owner != nil;
    event.work = work;
    [self.events addObject:event];
}
- (BOOL)step {
    Event *first = nil;
    for (Event *event in self.events) if ([self.asleep containsObject:event.owner]) continue; else if (!first || event.at < first.at || (event.at == first.at && event.number < first.number)) first = event;
    if (!first) return NO;
    [self.events removeObject:first];
    self.now = MAX(self.now, first.at);
    if (!first.owned || (first.owner && [self.devices containsObject:first.owner])) first.work();
    return YES;
}
- (void)run:(double)seconds {
    __block BOOL over = NO;
    [self after:seconds for:nil do:^{ over = YES; }];
    while (!over && [self step]) {}
}
- (Read *)reading {
    Read *read = [Read new];
    NSArray *next = self.jumped ? [self.next subarrayWithRange:NSMakeRange([self hand], self.next.count - [self hand])] : self.next;
    read.next = [next subarrayWithRange:NSMakeRange(0, MIN(next.count, self.cut ? kCut : next.count))];
    read.revision = @(self.revision).stringValue;
    read.context = self.context;
    read.before = self.current ? [self.before arrayByAddingObject:self.current] : self.before;
    return read;
}
- (void)change:(void (^)(void))what stale:(double)seconds {
    Read *old = self.now < self.staleUntil ? self.old : [self reading];
    what();
    self.revision++;
    self.old = old;
    self.staleUntil = MAX(self.staleUntil, self.now + seconds);
    [self after:0 for:nil do:^{ for (id<DJ> device in self.devices.copy) if (![self.asleep containsObject:device]) [device queueChanged]; }];
}
- (void)tell { [self after:0 for:nil do:^{ for (id<DJ> device in self.devices.copy) if (![self.asleep containsObject:device]) [device stateChanged]; }]; }
- (NSUInteger)hand {   // how many hand-queued songs are at the front
    NSUInteger count = 0;
    while (count < self.next.count && [self.next[count].provider isEqualToString:@"queue"]) count++;
    return count;
}
- (void)be:(Song *)song {
    self.current = song;
    if (![song.UID hasPrefix:kMark] && ![song.UID hasPrefix:@"album"]) [self.heard addObject:song.URI];
}
// The session's songs and what waits behind them go. The DJ's own songs that were written into the queue stay, like hand-queued ones.
- (void)play:(NSString *)context songs:(NSArray<Song *> *)songs {
    [self change:^{
        [self.next filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(Song *song, id _) { return [song.provider isEqualToString:@"queue"] || [song.provider isEqualToString:@"written"]; }]];
        if (self.current) [self.before addObject:self.current];
        self.context = context;
        [self be:songs[0]];
        self.cut = YES;
        self.jumped = NO;
    } stale:0];
    NSUInteger start = ++self.starts;
    [self after:self.cuts for:nil do:^{ if (start == self.starts) [self change:^{ self.cut = NO; } stale:0]; }];
    // The second song comes first, and the others 0.2 s later at the end, as in Spotify.
    [self after:self.fills for:nil do:^{
        if (![self.context isEqualToString:context]) return;
        [self change:^{ [self.next insertObject:songs[1] atIndex:[self hand]]; } stale:0];
        [self after:0.2 for:nil do:^{
            if (![self.context isEqualToString:context]) return;
            [self change:^{ [self.next addObjectsFromArray:[songs subarrayWithRange:NSMakeRange(2, songs.count - 2)]]; } stale:0];
        }];
    }];
    [self tell];
}
- (void)album {
    NSMutableArray *songs = [NSMutableArray array];
    for (int i = 0; i < 6; i++) [songs addObject:[Song song:@"album" uid:[NSString stringWithFormat:@"album%lu", (unsigned long)self.uids++] from:@"context"]];
    [self play:[NSString stringWithFormat:@"album:%lu", (unsigned long)self.uids++] songs:songs];
}
- (void)skip {
    if (!self.next.count) return;
    [self change:^{
        [self.before addObject:self.current];
        [self be:self.next[0]];
        [self.next removeObjectAtIndex:0];
    } stale:0];
    [self tell];
}
// The listener taps a song to come. Those before it are passed over. A tap on what waits behind the DJ's songs marks the rest of
// it as queued by hand, and a tap further on leaves those queued by hand in front.
- (void)tap:(Song *)song {
    NSUInteger at = [self.next indexOfObjectIdenticalTo:song], hand = [self hand];
    if (at == NSNotFound) return;
    BOOL waits = ![song.provider isEqualToString:@"queue"] && ![song.UID hasPrefix:kMark] && ![song.UID hasPrefix:@"album"] && !SGDJIsAutoplay(song);
    NSRange passed = at < hand || waits ? NSMakeRange(0, at) : NSMakeRange(hand, at - hand);
    [self change:^{
        [self.before addObject:self.current];
        for (Song *other in [self.next subarrayWithRange:passed]) {
            [self.before addObject:other];
            if (![other.UID hasPrefix:kMark] && ![other.UID hasPrefix:@"album"] && !SGDJIsAutoplay(other)) [self.heard addObject:other.URI];
        }
        [self.next removeObjectsInRange:passed];
        [self.next removeObjectIdenticalTo:song];
        if (waits) for (Song *other in self.next) if ([other.provider isEqualToString:@"context"] && ![other.UID hasPrefix:kMark]) other.provider = self.keepsWaiting ? @"written" : @"queue";
        [self be:song];
        self.jumped = !waits;
    } stale:0];
    [self after:0.1 for:nil do:^{ if (self.jumped) [self change:^{ self.jumped = NO; } stale:0]; }];
    [self tell];
}
- (void)queue:(NSString *)uri {   // by the listener
    Song *song = [Song song:uri uid:[NSString stringWithFormat:@"q%lu", (unsigned long)self.handUids++] from:@"queue"];
    [self change:^{ [self.next insertObject:song atIndex:[self hand]]; } stale:0];
}
- (void)arrange:(NSArray<Song *> *)next {   // by the listener
    NSMutableArray *songs = [NSMutableArray array];
    for (Song *song in next) [songs addObject:@[song.URI, song.UID]];
    NSString *revision = @(self.revision).stringValue;
    [self change:^{ self.next = next.mutableCopy; } stale:0.5];
    for (id<DJ> device in self.devices) if (![self.asleep containsObject:device]) [device edited:songs revision:revision];
}
// Its Spotify is suspended: what is under way for it waits, and it is told nothing.
- (void)sleep:(id<DJ>)device { if ([self.devices containsObject:device]) [self.asleep addObject:device]; }
- (void)wake:(id<DJ>)device {
    if (![self.asleep containsObject:device]) return;
    [self.asleep removeObject:device];
    [self after:0 for:device do:^{ [device woke]; [device queueChanged]; [device stateChanged]; }];
}
// Spotify is closed on one device, and the music goes on on another. Opened again, it gets the queue as it is by then.
- (void)leave:(id<DJ>)device {
    [self.devices removeObject:device];
    [self.asleep removeObject:device];
    self.staleUntil = 0;
}
static Fault pop(NSMutableArray<NSNumber *> *faults) {
    if (!faults.count) return Works;
    Fault fault = faults[0].integerValue;
    [faults removeObjectAtIndex:0];
    return fault;
}
- (void)command:(Fault)fault for:(id)owner work:(BOOL (^)(void))work done:(void (^)(NSError *))done {
    void (^answer)(BOOL) = ^(BOOL worked) {
        if (fault == Silent || fault == Lost) return;
        [self after:0.1 for:owner do:^{ done(worked ? nil : [NSError errorWithDomain:@"queue" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Conflict"}]); }];
    };
    [self after:fault == Slow ? 20 : 0.1 for:owner do:^{ answer(fault != Refuses && fault != Lost && work()); }];
}
- (void)read:(void (^)(Read *))done for:(id)owner {
    [self after:0.05 for:owner do:^{ done(self.now < self.noneUntil ? nil : self.now < self.staleUntil ? self.old : [self reading]); }];
}
- (void)write:(NSArray<Song *> *)next revision:(NSString *)revision for:(id)owner done:(void (^)(NSError *))done {
    [self command:pop(self.writes) for:owner work:^{
        if (![revision isEqualToString:@(self.revision).stringValue]) return NO;
        // Songs that the report did not have stay behind the written ones, and those queued by hand in front.
        NSArray *hidden = self.jumped ? [self.next subarrayWithRange:NSMakeRange(0, [self hand])] : @[];
        NSArray *rest = self.cut && self.next.count > hidden.count + kCut ? [self.next subarrayWithRange:NSMakeRange(hidden.count + kCut, self.next.count - hidden.count - kCut)] : @[];
        [self change:^{
            self.next = hidden.mutableCopy;
            BOOL behind = NO;
            for (Song *song in next) {
                BOOL ours = [song.UID hasPrefix:kMark];
                behind |= ours;
                NSString *from = ours ? @"written" : behind || ![song.provider isEqualToString:@"queue"] ? self.keepsWritten ? @"written" : @"context" : song.provider;
                [self.next addObject:SGDJIsAutoplay(song) ? song : [Song song:song.URI uid:song.UID from:from]];
            }
            [self.next addObjectsFromArray:rest];
        } stale:0.5];
        return YES;
    } done:done];
}
- (void)add:(NSString *)uri for:(id)owner done:(void (^)(NSError *))done {
    [self command:pop(self.adds) for:owner work:^{
        [self change:^{ [self.next insertObject:[Song song:uri uid:[NSString stringWithFormat:@"q%lu", (unsigned long)self.handUids++] from:@"queue"] atIndex:[self hand]]; } stale:0.5];
        return YES;
    } done:done];
}
// Spotify is closed, and opened again: a session comes back paused and without the listener's songs.
- (void)close {
    [self.devices removeAllObjects];
    [self.events removeAllObjects];
    self.staleUntil = self.noneUntil = 0;
    self.cut = self.jumped = NO;
    [self.asleep removeAllObjects];
    if ([self.context hasPrefix:kMark]) [self.next filterUsingPredicate:[NSPredicate predicateWithFormat:@"UID BEGINSWITH %@ OR (provider == 'queue' AND %d == 0)", kMark, self.dropsHand]];
    self.noneUntil = self.now + 0.5;
}
@end

// ---- the DJ
@interface Device : NSObject <DJ, SGDJPlayer>
@property (nonatomic, strong) Core *core;
@property (nonatomic, strong) SGDJKeeper *keeper;
@property (nonatomic, copy) NSString *account;
@property (nonatomic, strong) SGDJRefusal *refusal;
@property (nonatomic, strong) Song *playing;
@property (nonatomic) BOOL back;   // the refused song plays again
@end
@implementation Device
static SGDJQueueNow *nowOf(Read *read) {
    SGDJQueueNow *now = read ? [SGDJQueueNow new] : nil;
    now.revision = read.revision;
    now.context = read.context;
    now.next = read.next;
    now.current = read.before.lastObject;
    now.before = read.before.reverseObjectEnumerator.allObjects;   // Spotify gives them in no order
    return now;
}
- (void)readQueue:(void (^)(SGDJQueueNow *))done { [self.core read:^(Read *read) { done(nowOf(read)); } for:self]; }
- (void)write:(NSArray *)next in:(SGDJQueueNow *)now done:(void (^)(NSError *))done { [self.core write:next revision:now.revision for:self done:done]; }
- (void)queueSong:(NSString *)uri done:(void (^)(NSError *))done { [self.core add:uri for:self done:done]; }
- (id<SGDJQueued>)song:(NSString *)uri uid:(NSString *)uid { return [Song song:uri uid:uid from:@"context"]; }
- (void)after:(double)seconds do:(dispatch_block_t)block { [self.core after:seconds for:self do:block]; }
- (NSArray<Song *> *)songs:(NSArray<NSString *> *)uris of:(NSString *)context {
    NSMutableArray *songs = [NSMutableArray array];
    for (NSString *uri in uris) [songs addObject:[Song song:uri uid:[NSString stringWithFormat:@"%@:%lu", context, (unsigned long)self.core.uids++] from:@"context"]];
    return songs;
}
- (void)start:(NSArray<NSString *> *)uris {
    [self.keeper start:uris.count play:^(NSString *address) { if (address) [self.core play:address songs:[self songs:uris of:address]]; }];
}
- (void)set:(NSArray<NSString *> *)uris {
    [self.keeper left:^(NSUInteger left) {
        if (left < SGDJSetMinimum) [self.keeper add:[self songs:uris of:self.core.context] to:self.core.context replacing:NO done:^(BOOL added) {}];
    }];
}
- (void)replace:(NSArray<NSString *> *)uris done:(void (^)(BOOL))done { [self.keeper add:[self songs:uris of:self.core.context] to:self.core.context replacing:YES done:done]; }
- (void)leave:(NSArray<NSString *> *)uris done:(void (^)(BOOL))done { [self.keeper leave:[NSSet setWithArray:uris] in:self.core.context done:done]; }
- (void)stateChanged {
    [self.keeper plays:self.core.context];
    Song *left = self.playing, *now = self.playing = self.core.current;
    if (left == now) return;
    self.back = [self.refusal isBack:now.UID];
    if (left) [self.refusal left:left.URI for:now.UID in:self.core.context];
}
- (void)refuse {
    self.refusal = [[SGDJRefusal alloc] initWithSong:self.core.current.URI position:42];
    [self.core skip];
}
- (void)undo {
    [self.refusal undo:self.keeper skip:^(NSString *uid) { if ([self.core.current.UID isEqualToString:uid]) [self.core skip]; }];
}
- (void)queueChanged { [self.keeper queueIs:nowOf([self.core reading])]; }
- (void)edited:(NSArray<NSArray<NSString *> *> *)songs revision:(NSString *)revision { [self.keeper listenerSet:songs revision:revision]; }
- (void)woke { [self.keeper woke]; }
- (void)left:(void (^)(NSUInteger))done { [self.keeper left:done]; }
- (void)ask:(NSUInteger)count then:(dispatch_block_t)then { [self.keeper start:count play:^(NSString *address) { then(); }]; }
@end
id<DJ> DJOpen(Core *core, NSMutableDictionary *store, BOOL off) {
    Device *device = [Device new];
    device.core = core;
    device.keeper = [[SGDJKeeper alloc] initWithPlayer:device mark:kMark kept:store save:^(NSDictionary *kept) { [store setDictionary:kept]; }];
    device.keeper.off = off;
    device.account = core.account;
    if (off && ![SGDJKeeper isNeeded:store]) return nil;
    [core.devices addObject:device];
    [core tell];
    return device;
}
// ---- end of the DJ

static BOOL sLong;   // a set of a request
static NSArray<NSString *> *set(void) { return sLong ? [@"a b c d e f g h i j k l" componentsSeparatedByString:@" "] : @[@"a", @"b", @"c", @"d", @"e"]; }
// The queue: the DJ's songs as "-", another's by address, Spotify's own as "~".
static NSString *shown(Core *core) {
    NSMutableArray *songs = [NSMutableArray array];
    for (Song *song in core.next) if (![song.UID hasPrefix:@"album"]) [songs addObject:[song.UID hasPrefix:kMark] ? @"-" : SGDJIsAutoplay(song) ? @"~" : song.URI];
    return [songs componentsJoinedByString:@" "];
}
static BOOL is(NSString *got, NSString *want, NSString *what) {
    BOOL ok = [got isEqualToString:want];
    if (!ok) sFailed++;
    if (!ok || !sQuiet) printf("%s  %s%s\n", ok ? "ok  " : "FAIL", what.UTF8String, ok ? "" : [NSString stringWithFormat:@": \"%@\", not \"%@\"", got, want].UTF8String);
    return ok;
}
static Core *withSongs(NSArray<NSString *> *songs) {
    Core *core = [Core new];
    [core album];
    [core run:3];
    for (NSString *song in songs) [core queue:song];
    [core run:1];
    return core;
}
static Core *withDJ(NSMutableDictionary *store, id<DJ> *dj) {   // w x y z wait behind a session
    Core *core = withSongs(@[@"w", @"x", @"y", @"z"]);
    *dj = DJOpen(core, store, NO);
    [core run:3];
    [*dj start:set()];
    [core run:12];
    return core;
}

static Song *coming(Core *core, NSString *uri) {
    for (Song *song in core.next) if ([song.URI isEqual:uri] && ![song.UID hasPrefix:kMark]) return song;
    return nil;
}

// The addresses in the saved queue.
static NSString *saved(NSDictionary *store) {
    NSMutableArray *songs = [NSMutableArray array];
    for (NSArray *song in store[@"queues"][@"one"][@"queue"]) [songs addObject:song[0]];
    return [songs componentsJoinedByString:@" "];
}

static NSArray<Song *> *without(Core *core, NSString *song) { return [core.next filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"URI != %@", song]]; }

// Another set in the place of the session's songs to come.
static void putsInPlace(void) {
    NSMutableDictionary *store = [NSMutableDictionary dictionary];
    id<DJ> dj = nil;
    Core *core = withDJ(store, &dj);
    [core queue:@"n"];
    [core run:3];
    __block int answers = 0;
    __block BOOL added = NO;
    [(Device *)dj replace:@[@"r1", @"r2", @"r3"] done:^(BOOL there) { answers++; added = there; }];
    [core run:20];
    NSMutableArray *ours = [NSMutableArray array];
    for (Song *song in core.next) if ([song.UID hasPrefix:kMark]) [ours addObject:song.URI];
    is([ours componentsJoinedByString:@" "], @"r1 r2 r3", @"a set takes the place of the session's songs to come");
    is(shown(core), @"n - - - w x y z", @"and the listener's own songs stay");
    is([NSString stringWithFormat:@"%d %d", answers, added], @"1 1", @"it is said once that it is there");
    [core album];
    [core run:20];
    is(shown(core), @"n w x y z", @"and they are back when the session is over");
}

// The set that was put in the queue is taken out again, since the one that plays is to be the last.
static void takesOut(void) {
    id<DJ> dj = nil;
    Core *core = withDJ([NSMutableDictionary dictionary], &dj);
    [core skip];
    [core skip];
    [core run:5];
    [core queue:@"r2"];   // the listener's own copy of one of its songs
    [core run:3];
    [dj set:@[@"r1", @"r2", @"r3"]];
    [core run:12];
    is(shown(core), @"r2 - - - - - w x y z", @"a set is in the queue");
    __block int answers = 0;
    __block BOOL out = NO;
    void (^answer)(BOOL) = ^(BOOL gone) { answers++; out = gone; };
    [(Device *)dj leave:set() done:answer];
    [core run:20];
    is(shown(core), @"r2 - - w x y z", @"and is taken out, but none of the set before and none of the listener's");
    is([NSString stringWithFormat:@"%d %d", answers, out], @"1 1", @"it is said once that it is out");
    for (int i = 0; i < 5; i++) [core skip];
    [core run:20];
    is(shown(core), @"y z", @"after the last set the listener's queue plays");

    // Spotify refuses at first, and never lets it happen.
    for (int always = 0; always < 2; always++) {
        core = withDJ([NSMutableDictionary dictionary], &dj);
        [core skip];
        [core skip];
        [core run:5];
        [dj set:@[@"r1", @"r2", @"r3"]];
        [core run:12];
        for (int i = 0; i < (always ? 6 : 2); i++) [core.writes addObject:@(Refuses)];
        answers = 0;
        [(Device *)dj leave:set() done:answer];
        [core run:30];
        is([NSString stringWithFormat:@"%@ %d %d", shown(core), answers, out], always ? @"- - - - - w x y z 1 0" : @"- - w x y z 1 1", always ? @"it is said when Spotify never takes it out" : @"it is out after two refusals");
    }
    // The next set begins before it is out.
    core = withDJ([NSMutableDictionary dictionary], &dj);
    for (int i = 0; i < 3; i++) [core skip];
    [core run:5];
    [dj set:@[@"r1", @"r2", @"r3"]];
    [core run:12];
    [core skip];
    answers = 0;
    [(Device *)dj leave:set() done:answer];
    [core skip];
    [core run:20];
    is([NSString stringWithFormat:@"%@ %d %d", shown(core), answers, out], @"- - w x y z 1 0", @"a set that begins just then stays whole");
}

// Spotify is closed with one song queued by hand after the start, the only one that it keeps.
static void restarts(void) {
    NSMutableDictionary *store = [NSMutableDictionary dictionary];
    id<DJ> dj = nil;
    Core *core = withDJ(store, &dj);
    [core queue:@"n"];
    [core run:3];
    [core close];
    DJOpen(core, store, NO);
    [core run:12];
    is(shown(core), @"n - - - - w x y z", @"closed with a song queued by hand, the others come back too");
    NSMutableArray *moved = core.next.mutableCopy;
    [moved exchangeObjectAtIndex:1 withObjectAtIndex:2];
    [core arrange:moved];
    [core run:12];
    [core album];
    [core run:20];
    is(shown(core), @"n w x y z", @"and the listener moving a song then forgets none");

    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core queue:@"n"];
    [core run:3];
    [core close];
    core.noneUntil = core.now + 100;   // so that nothing is back yet at the edit
    DJOpen(core, store, NO);
    [core run:3];
    moved = core.next.mutableCopy;
    [moved exchangeObjectAtIndex:1 withObjectAtIndex:2];
    [core arrange:moved];
    core.noneUntil = 0;
    [core run:12];
    [core album];
    [core run:20];
    is(shown(core), @"n w x y z", @"nor does moving one before they are back");

    // Edits after a relaunch.
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core leave:dj];
    DJOpen(core, store, NO);
    [core run:12];
    [core arrange:without(core, @"x")];
    [core run:12];
    [core album];
    [core run:20];
    is(shown(core), @"w y z", @"a song taken out after a relaunch, before the queue changed by itself, does not come back");
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core arrange:without(core, @"x")];
    [core close];
    DJOpen(core, store, NO);
    [core run:12];
    [core album];
    [core run:20];
    is(shown(core), @"w y z", @"nor when Spotify is closed at once");

    // Spotify is closed right after a start, while the look at what played before is under way.
    core = withSongs(@[@"w", @"x", @"y", @"z"]);
    core.dropsHand = YES;
    dj = DJOpen(core, store = [NSMutableDictionary dictionary], NO);
    [dj start:set()];
    while (![core.context hasPrefix:kMark] && [core step]) {}
    [core close];
    DJOpen(core, store, NO);
    [core run:12];
    [core album];
    [core run:20];
    is(shown(core), @"w x y z", @"closed right after a start that came right after a launch, no song is lost");
    // A start while the songs of the session before come back: a read still gives the queue without them.
    int few = 0;
    for (int stop = 0; stop < 60; stop++) {
        core = withDJ(store = [NSMutableDictionary dictionary], &dj);
        core.dropsHand = YES;
        [core album];
        for (int i = 0; i < stop; i++) [core step];
        NSString *before = core.context;
        [dj start:set()];
        while ([core.context isEqualToString:before] && [core step]) {}
        [core close];
        DJOpen(core, store, NO);
        [core run:12];
        [core album];
        [core run:20];
        few += ![[[[shown(core) componentsSeparatedByString:@" "] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "] isEqualToString:@"w x y z"];
    }
    is(@(few).stringValue, @"0", @"nor when the start comes at any step of putting them back (cases that lost or doubled one)");

    // Another account signs in.
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core close];
    core.context = @"album:two";
    [core.next removeAllObjects];
    core.account = @"two";
    DJOpen(core, store, NO);
    [core run:20];
    is(shown(core), @"", @"another account does not get the songs of the first");
    [core close];
    core.account = @"one";
    DJOpen(core, store, NO);
    [core run:20];
    is(shown(core), @"w x y z", @"and the first gets them when it is back");

    // It signs in without Spotify being closed, and what is reported first is still the session of the account before.
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    core.account = ((Device *)dj).account = @"two";
    BOOL threw = NO;
    @try { [dj stateChanged]; } @catch (NSException *problem) { threw = YES; }
    is(threw ? @"an exception" : @"", @"", @"another account signs in during a session");
    NSMutableArray *kept = [NSMutableArray array];
    for (NSArray *song in store[@"queues"][@"one"][@"queue"]) [kept addObject:song[0]];
    is([kept componentsJoinedByString:@" "], @"w x y z", @"and the songs of the first stay stored");
    // Spotify still gives the first one's queue for a while. Then the second plays something.
    [dj queueChanged];
    [core run:1];
    [core.next removeAllObjects];
    [core album];
    [core run:40];
    is(shown(core), @"", @"nor do they come to the queue of the second when it plays something");

    // Something else plays right after an edit.
    core = withDJ([NSMutableDictionary dictionary], &dj);
    [core arrange:without(core, @"x")];
    [core run:0.3];
    [core album];
    [core run:20];
    is(shown(core), @"w y z", @"a song taken out right before something else plays does not come back");
    core = withDJ([NSMutableDictionary dictionary], &dj);
    [core album];
    [core arrange:without(core, @"album")];   // before the DJ hears that something else plays
    [core run:20];
    is(shown(core), @"w x y z", @"an edit of the queue of what plays next is not one of the session's");
}

// Spotify keeps the listener's songs when something else plays, as songs of that, since the DJ wrote them into the queue.
static void keeps(void) {
    NSMutableDictionary *store = [NSMutableDictionary dictionary];
    id<DJ> dj = nil;
    Core *(^after)(void) = ^{
        id<DJ> started = nil;
        Core *core = withDJ(store, &started);
        core.keepsWritten = YES;
        [core skip];
        [core skip];
        [core run:5];
        [started set:set()];
        [core run:12];
        [core album];
        [core run:20];
        return core;
    };
    Core *core = after();
    is(shown(core), @"w x y z", @"songs that Spotify keeps after a session are there once");
    is(saved(store), @"", @"and the saved queue is empty");
    [core arrange:without(core, @"x")];
    [core run:12];
    [core album];
    [core run:20];
    is(shown(core), @"w y z", @"one that the listener then takes out does not come back");

    [store removeAllObjects];
    core = withDJ(store, &dj);
    core.keepsWritten = YES;
    [core skip];
    [core skip];
    [core run:5];
    [dj set:set()];
    [core run:12];
    for (int i = 0; i < 6; i++) [core.writes addObject:@(Refuses)];
    [core album];
    [core run:20];
    [core.writes removeAllObjects];
    [core close];
    DJOpen(core, store, NO);
    [core run:20];
    is([NSString stringWithFormat:@"%@ | %@", shown(core), saved(store)], @"w x y z | ", @"nor does the saved queue stay full when Spotify refused the change and was closed");

    // They are there as songs of the album, since the change was refused, and Spotify drops them when another one starts.
    [store removeAllObjects];
    core = withDJ(store, &dj);
    core.keepsWritten = YES;
    [core skip];
    [core skip];
    [core run:5];
    [dj set:set()];
    [core run:12];
    for (int i = 0; i < 6; i++) [core.writes addObject:@(Refuses)];
    [core album];
    [core run:20];
    NSString *first = coming(core, @"w").provider;
    for (Song *song in core.next) if (![song.UID hasPrefix:kMark]) song.provider = @"context";
    [core.writes removeAllObjects];
    [core album];
    [core run:0.01];
    NSString *then = coming(core, @"w") ? @"kept" : @"dropped";
    [core run:20];
    is([NSString stringWithFormat:@"%@, %@ | %@ | %@", first, then, shown(core), saved(store)], @"written, dropped | w x y z | ", @"songs that Spotify drops only with the album after come back, and are no longer saved");
}

// The listener taps a song of theirs behind the DJ's, by which the DJ adds a set, and then plays something else: more than
// three songs are in the queue then, and the first report has three.
static void taps(void) {
    for (int keeps = 0; keeps < 2; keeps++) {
        NSString *how = keeps ? @" (the rest not marked as queued)" : @"";
        NSMutableDictionary *store = [NSMutableDictionary dictionary], *other = [NSMutableDictionary dictionary];
        __block id<DJ> dj = nil;
        Core *(^tapped)(void) = ^{
            id<DJ> started = nil;
            Core *core = withDJ(store, &started);
            dj = started;
            core.keepsWaiting = keeps;
            [core tap:coming(core, @"x")];
            [core run:5];
            [dj set:set()];
            [core run:12];
            return core;
        };
        Core *core = tapped();
        is(shown(core), @"- - - - - y z", [@"a tap on a waiting song: the next set goes before the rest" stringByAppendingString:how]);
        [core album];
        [core run:20];
        is(shown(core), @"y z", [@"and something else then leaves none of the DJ's songs, and the listener's once" stringByAppendingString:how]);

        [store removeAllObjects];
        core = tapped();
        core.cuts = 2.5;
        [core album];
        [core run:20];
        is(shown(core), @"y z", [@"also when the whole queue is reported late" stringByAppendingString:how]);

        [store removeAllObjects];
        core = tapped();
        [core close];
        dj = DJOpen(core, store, NO);
        [core run:12];
        [core album];
        [core run:20];
        is(shown(core), @"y z", [@"also when Spotify was closed in between" stringByAppendingString:how]);

        [store removeAllObjects];
        core = tapped();
        [core album];
        [core run:0.2];
        [core close];
        DJOpen(core, store, NO);
        [core run:20];
        is(shown(core), @"y z", [@"and when it is closed right after" stringByAppendingString:how]);

        [store removeAllObjects];
        core = tapped();
        DJOpen(core, other, NO);
        [core run:12];
        [core leave:dj];
        [core album];
        [core run:60];
        is(shown(core), @"y z", [@"and when the music has moved to another device" stringByAppendingString:how]);
    }

    // The DJ picked a song that the listener queued too.
    NSMutableDictionary *store = [NSMutableDictionary dictionary];
    id<DJ> dj = nil;
    Core *core = withDJ(store, &dj);
    [core queue:@"d"];
    [core run:3];
    [core album];
    [core run:20];
    is(shown(core), @"d w x y z", @"a song queued by the listener stays when the DJ picked it too");

    // A song's jump hides those queued by hand for a moment.
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core.adds addObjectsFromArray:@[@(Works), @(Works), @(Refuses)]];
    [core album];
    [core run:12];
    [core tap:core.next.lastObject];
    [core run:20];
    is(shown(core), @"w x y z", @"a jump in the album while songs still come back doubles none");

    // Vitrine DJ is switched off during a session, and nothing of the listener's was queued.
    core = withSongs(@[]);
    dj = DJOpen(core, store = [NSMutableDictionary dictionary], NO);
    [core run:3];
    [dj start:set()];
    [core run:12];
    [core skip];
    [core skip];
    [core run:12];
    [dj set:set()];
    [core run:12];
    [core close];
    DJOpen(core, store, YES);
    [core run:12];
    [core album];
    [core run:20];
    is(shown(core), @"", @"switched off during a session, none of its songs stay when something else plays");
    [core close];
    is(DJOpen(core, store, YES) ? @"runs" : @"nothing", @"nothing", @"and after that nothing runs");
}

// Another session was asked for and does not play yet: the one that plays takes no further set.
static void replaces(void) {
    id<DJ> dj = nil;
    Core *core = withDJ([NSMutableDictionary dictionary], &dj);
    [core skip];
    [core skip];
    [core run:5];
    __block NSUInteger before = NSNotFound, during = 0, after = NSNotFound;
    [dj left:^(NSUInteger left) { before = left; }];
    [core run:1];
    [dj ask:5 then:^{ [dj left:^(NSUInteger left) { during = left; }]; }];
    [core run:3];
    is([NSString stringWithFormat:@"%lu, %@", (unsigned long)before, during == NSNotFound ? @"none" : @(during)], @"2, none", @"a session about to be replaced takes no set");
    [core run:20];
    [dj left:^(NSUInteger left) { after = left; }];
    [core run:1];
    is([NSString stringWithFormat:@"%lu", (unsigned long)after], @"2", @"but does again when the other one never plays");
}

// What plays and what comes, the DJ's songs by their address too.
static NSString *all(Core *core) { return [NSString stringWithFormat:@"%@ | %@", core.current.URI, [[core.next valueForKey:@"URI"] componentsJoinedByString:@" "]]; }
static void refuses(void) {
    NSMutableDictionary *store = [NSMutableDictionary dictionary];
    id<DJ> dj = nil;
    Core *core = withDJ(store, &dj);
    [core skip]; [core run:3];
    [dj refuse]; [core run:3];
    is(all(core), @"c | d e w x y z", @"a refused song is skipped");
    [dj undo]; [core run:3];
    is(all(core), @"b | c d e w x y z", @"undo plays it again, and the song that had begun comes next");
    is([(Device *)dj back] && [core.current.UID hasPrefix:core.context] ? @"yes" : @"no", @"yes", @"it is known to be back, and is a song of the DJ's");
    [dj refuse]; [core run:3];
    is(all(core), @"c | d e w x y z", @"the X works on it again");
    [dj undo]; [core run:3];
    is(all(core), @"b | c d e w x y z", @"and so does undo");
    [core skip]; [core run:3]; [core skip]; [core run:3];
    is(all(core), @"d | e w x y z", @"then the set goes on, no song missing and none twice");
    is([(Device *)dj back] ? @"yes" : @"no", @"no", @"and nothing else counts as back");
    [dj set:@[@"f", @"g"]]; [core run:12];
    is(all(core), @"d | e f g w x y z", @"the next set goes behind it");
    [core skip]; [core run:3]; [core skip]; [core run:3]; [dj refuse]; [core run:3];
    is(all(core), @"g | w x y z", @"with a song refused that was written into the queue");
    [dj undo]; [core run:3];
    is(all(core), @"f | g w x y z", @"undo brings that back too");
    [core album]; [core run:20];
    is(shown(core), @"w x y z", @"and the listener's queue is whole after the session");

    // The next set was on its way.
    core = withDJ([NSMutableDictionary dictionary], &dj);
    [core skip]; [core skip]; [core run:3];
    [dj refuse]; [core run:2];
    [dj set:@[@"f", @"g"]]; [dj undo]; [core run:12];
    is(all(core), @"c | d e f g w x y z", @"a set that is put in the queue at the same time is in it once");

    core = withDJ([NSMutableDictionary dictionary], &dj);
    [core skip]; [core run:3];
    [dj refuse]; [dj undo]; [core run:3];
    is(all(core), @"b | c d e w x y z", @"a tap before the next song has begun brings it back as well");

    // What the listener queued.
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core queue:@"n"]; [core queue:@"o"]; [core run:3];
    [dj refuse]; [core run:3];
    is(all(core), @"n | o b c d e w x y z", @"a song that the listener queued follows");
    [dj undo]; [core run:3];
    is(all(core), @"a | n o b c d e w x y z", @"and is not lost by undo");
    is(saved(store), @"n o w x y z", @"nor when Spotify is closed then");
    [core album]; [core run:20];
    is(shown(core), @"n o w x y z", @"nor after the session");

    // The listener went on to something else.
    core = withDJ([NSMutableDictionary dictionary], &dj);
    [dj refuse]; [core run:3]; [core tap:core.next[1]]; [core run:3];
    [dj undo]; [core run:8];
    is(all(core), @"d | e w x y z", @"with another song chosen since, undo leaves it playing");
    core = withDJ([NSMutableDictionary dictionary], &dj);
    [dj refuse]; [core run:3]; [core album]; [core run:12];
    [dj undo]; [core run:8];
    is([NSString stringWithFormat:@"%@ | %@", core.current.URI, shown(core)], @"album | w x y z", @"and so it does with an album");
    core = withDJ([NSMutableDictionary dictionary], &dj);
    [dj refuse]; [core run:3];
    [(Device *)dj setAccount:@"two"];
    [dj undo]; [core run:8];
    is(all(core), @"b | c d e w x y z", @"and with another account");
    core = withDJ([NSMutableDictionary dictionary], &dj);
    [dj refuse]; [core run:3];
    [core.writes addObject:@(Refuses)];
    [dj undo]; [core run:0.3]; [core skip]; [core run:8];
    is(all(core), @"c | d e w x y z", @"and when they skip while Spotify refuses the first try");

    core = withDJ([NSMutableDictionary dictionary], &dj);
    [dj refuse]; [core run:3];
    [core.writes addObject:@(Refuses)];
    [dj undo]; [core run:8];
    is(all(core), @"a | b c d e w x y z", @"a refused write is tried again");
    core = withDJ([NSMutableDictionary dictionary], &dj);
    [dj refuse]; [core run:3];
    for (int i = 0; i < 10; i++) [core.writes addObject:@(Refuses)];
    [dj undo]; [core run:30];
    is(all(core), @"b | c d e w x y z", @"and when Spotify refuses all of them the music goes on");
}

static void devices(void) {
    NSMutableDictionary *store = [NSMutableDictionary dictionary], *other = [NSMutableDictionary dictionary];
    id<DJ> dj = nil;
    Core *core = withDJ(store, &dj);
    id<DJ> second = DJOpen(core, other, NO);
    [core run:12];
    [dj start:set()];
    [core run:0.5];
    [second start:set()];
    [core run:20];
    [core album];
    [core run:40];
    is(shown(core), @"w x y z", @"after two devices started half a second apart the songs come back, once");

    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    second = DJOpen(core, other = [NSMutableDictionary dictionary], NO);
    [core run:3];
    [core sleep:dj];
    [second start:set()];
    [core run:12];
    [core album];
    [core run:40];
    [core wake:dj];
    [core run:40];
    is(shown(core), @"w x y z", @"a suspended device does not put back again what the other one did");

    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    second = DJOpen(core, other = [NSMutableDictionary dictionary], NO);
    [core run:3];
    [second start:set()];
    [core run:12];
    [core leave:second];
    [core run:3];
    [core album];
    [core run:40];
    is(shown(core), @"w x y z", @"when the device that started a session is closed, the other one puts the songs back");
    DJOpen(core, other, NO);
    [core run:40];
    is(shown(core), @"w x y z", @"and the first does not do it again when it is opened");
    [core close];
    core = withSongs(@[@"w", @"x", @"y", @"z"]);
    dj = DJOpen(core, store = [NSMutableDictionary dictionary], NO);
    second = DJOpen(core, other = [NSMutableDictionary dictionary], NO);
    [core run:3];
    [second start:set()];
    [core run:12];
    [core leave:second];
    [core album];
    [core run:40];
    [core skip];
    [core skip];
    [core run:12];
    is(shown(core), @"y z", @"so does one that never started the DJ");
    DJOpen(core, other, NO);
    [core run:40];
    is(shown(core), @"y z", @"and those that were played since stay away");

    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    second = DJOpen(core, other = [NSMutableDictionary dictionary], NO);
    [core run:3];
    [core sleep:dj];
    [second start:set()];
    [core run:12];
    [core album];
    [core run:40];
    [core.asleep removeObject:dj];
    [dj woke];
    [core run:12];
    [dj stateChanged];
    [dj queueChanged];
    [core run:40];
    is(shown(core), @"w x y z", @"a device that hears what plays long after it was opened does not double the queue");

    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    second = DJOpen(core, other = [NSMutableDictionary dictionary], NO);
    [core run:12];
    [core sleep:second];
    [core run:3];
    [core leave:dj];
    [core.asleep removeObject:second];
    [second woke];   // and Spotify reports nothing: the same song plays on
    [core run:3];
    [core album];
    [core run:40];
    is(shown(core), @"w x y z", @"a device opened during another one's session, which is closed by then, puts the songs back");

    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    second = DJOpen(core, other = [NSMutableDictionary dictionary], NO);
    [core run:12];
    [core album];
    [core run:10];
    [core arrange:without(core, @"x")];
    [core run:60];
    is(shown(core), @"w y z", @"a song taken out right after one device put it back is not put back by the other");

    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    second = DJOpen(core, other = [NSMutableDictionary dictionary], NO);
    [core run:12];
    [core.adds addObjectsFromArray:@[@(Refuses), @(Refuses)]];
    [core album];
    [core run:40];
    [core tell];
    [core run:40];
    is(shown(core), @"w x y z", @"when both were refused, they do not put the songs back together");

    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    second = DJOpen(core, other = [NSMutableDictionary dictionary], NO);
    [core run:12];
    [core album];
    [core run:4];
    [dj start:set()];   // while the second one waits, to put back what the first may have left
    [core run:4];
    [core sleep:second];
    [core run:1];
    [core leave:dj];
    [core.asleep removeObject:second];
    [second woke];
    [core run:3];
    [core album];
    [core run:60];
    is(shown(core), @"w x y z", @"a device that waits after one session still reads the queue of the next");
}

static void cases(void) {
    NSMutableDictionary *store = [NSMutableDictionary dictionary];
    id<DJ> dj = nil;
    Core *core = withDJ(store, &dj);
    is(shown(core), @"- - - - w x y z", @"a session plays before the listener's queue");
    [core album];
    [core run:12];
    is(shown(core), @"w x y z", @"and the queue comes back after it");
    // To the last set again is another session of the DJ's, during the first.
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core queue:@"n"];
    [core run:3];
    [dj start:set()];
    [core run:12];
    is(shown(core), @"- - - - n w x y z", @"back to the last set: what the listener queued waits behind it, as after the DJ button");
    [core album];
    [core run:20];
    is(shown(core), @"n w x y z", @"and is there after it");

    // 1
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core.adds addObjectsFromArray:@[@(Works), @(Refuses)]];
    [core album];
    [core run:12];
    [core skip];
    [core run:12];
    is([[core.heard componentsJoinedByString:@" "] stringByAppendingFormat:@" | %@", shown(core)], @"w | x y z", @"1: a refused song is put back at the next change");
    int worst = 0;
    for (int stop = 0; stop < 60; stop++) {
        core = withDJ(store = [NSMutableDictionary dictionary], &dj);
        [core album];
        for (int i = 0; i < stop; i++) [core step];
        [core close];
        DJOpen(core, store, NO);
        [core run:12];
        [core skip];
        [core run:12];
        NSArray *all = [core.heard arrayByAddingObjectsFromArray:[shown(core) componentsSeparatedByString:@" "]];
        if (![[[all sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "] isEqualToString:@"w x y z"]) { worst++; if (worst == 1) printf("      closed after step %d: %s\n", stop, [all componentsJoinedByString:@" "].UTF8String); }
    }
    is(@(worst).stringValue, @"0", @"1: Spotify closed at any step of putting them back loses and repeats none (cases that did)");

    // 2
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core close];
    [core.writes addObject:@(Refuses)];
    DJOpen(core, store, NO);
    [core run:12];
    is(shown(core), @"- - - - w x y z", @"2: after a relaunch the songs come back behind the session, also when the first write is refused");
    [core album];
    [core run:12];
    is(shown(core), @"w x y z", @"2: and after it");

    // 3
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [dj start:set()];
    [core run:0.4];
    [dj start:set()];
    [core run:12];
    is(shown(core), @"- - - - w x y z", @"3: two starts in a row keep the queue");
    [dj start:set()];
    [core run:0.4];
    [core album];
    [core run:12];
    is(shown(core), @"w x y z", @"3: so does an album before the session is filled");
    core = withSongs(@[@"w", @"x", @"y", @"z"]);
    dj = DJOpen(core, store = [NSMutableDictionary dictionary], NO);
    core.noneUntil = core.now + 2;
    [dj start:set()];
    [core run:12];
    is(shown(core), @"- - - - w x y z", @"3: a start before the queue can be read still plays before it");
    core = withSongs(@[@"w", @"x", @"y", @"z"]);
    core.dropsHand = YES;
    dj = DJOpen(core, store = [NSMutableDictionary dictionary], NO);
    core.noneUntil = core.now + 6;
    NSString *album = core.context;
    [dj start:set()];
    [core run:5];
    is(core.context, album, @"a session does not start before the queue was read");
    while ([core.context isEqualToString:album] && [core step]) {}
    [core close];
    dj = DJOpen(core, store, NO);
    [core run:12];
    is(shown(core), @"w x y z", @"and Spotify closed the moment it starts loses no song");
    core = withSongs(@[@"w", @"x", @"y", @"z"]);
    core.noneUntil = core.now + 100;
    dj = DJOpen(core, [NSMutableDictionary dictionary], NO);
    [dj start:set()];
    [core run:60];
    is([core.context hasPrefix:kMark] ? @"it plays" : @"it says so", @"it says so", @"a session does not start when the queue cannot be read at all");
    core = [Core new];
    dj = DJOpen(core, [NSMutableDictionary dictionary], NO);
    [core run:3];
    [dj start:set()];
    [core run:12];
    is(shown(core), @"- - - -", @"a session starts when nothing plays yet");

    // 4
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core close];
    DJOpen(core, store, YES);
    [core run:12];
    [core album];
    [core run:12];
    is(shown(core), @"w x y z", @"4: switched off and restarted, the songs are put back");
    [core close];
    id<DJ> none = DJOpen(core, store, YES);
    is(none ? @"runs" : @"nothing", @"nothing", @"4: and after that nothing runs while it is off");
    DJOpen(core, store, NO);
    [core run:12];
    [core album];
    [core run:12];
    is(shown(core), @"w x y z", @"4: nor do they come again when it is switched on");

    // 5
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    NSMutableDictionary *other = [NSMutableDictionary dictionary];
    id<DJ> second = DJOpen(core, other, NO);
    [core run:12];
    [core skip];
    [core skip];
    [core run:12];
    [dj set:set()];
    [second set:set()];
    [core run:20];
    is(shown(core), @"- - - - - - - w x y z", @"5: of two devices with the DJ, the one that started it adds the sets");
    [core album];
    [core run:20];
    is(shown(core), @"w x y z", @"5: and puts the songs back, once");
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core.devices removeObject:dj];   // Spotify is closed on the first, and the second goes on
    second = DJOpen(core, other = [NSMutableDictionary dictionary], NO);
    [core run:12];
    [second start:set()];
    [core run:12];
    DJOpen(core, store, NO);
    [core run:12];
    is(shown(core), @"- - - - w x y z", @"5: opened again, the first leaves the second's queue alone");
    [core album];
    [core run:20];
    is(shown(core), @"w x y z", @"5: and the songs come back once");

    // A set is asked for at a change of what plays, which is also when the queue is looked at.
    core = withDJ([NSMutableDictionary dictionary], &dj);
    [core skip];
    [core skip];
    [core after:0 for:nil do:^{ [dj set:set()]; }];
    [core run:12];
    is(shown(core), @"- - - - - - - w x y z", @"a set asked for while the queue is looked at is put in");

    // 6
    for (NSNumber *fault in @[@(Silent), @(Lost), @(Slow)]) {
        NSString *how = @[@"", @"", @"slow", @"done without an answer", @"never done"][fault.unsignedIntegerValue];
        core = withDJ(store = [NSMutableDictionary dictionary], &dj);
        [core skip];
        [core skip];
        [core run:12];
        [core.writes addObject:fault];
        [dj set:set()];
        [core run:40];
        [core skip];
        [core run:40];
        is([shown(core) hasPrefix:@"- - - - - - w x y z"] ? @"goes on" : shown(core), @"goes on", [NSString stringWithFormat:@"6: a set whose write is %@ is in the queue once", how]);
        [core.adds addObjectsFromArray:@[@(Works), fault]];
        [core album];
        [core run:40];
        [core skip];
        [core run:60];
        NSArray *all = [core.heard arrayByAddingObjectsFromArray:[shown(core) componentsSeparatedByString:@" "]];
        // One that Spotify does after the limit cannot be told from a lost one, so it may come twice, but never go.
        NSArray *each = fault.integerValue == Slow ? [NSOrderedSet orderedSetWithArray:all].array : all;
        is([[each sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "], @"w x y z", [NSString stringWithFormat:@"6: a song whose return is %@ is there", how]);
    }

    // 7
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core arrange:[core.next filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"URI != 'x'"]]];
    [core run:12];
    NSMutableArray *moved = core.next.mutableCopy;
    [moved removeLastObject];
    [moved insertObject:core.next.lastObject atIndex:0];
    [core arrange:moved];
    [core run:12];
    [core queue:@"n"];
    [core run:3];
    core.fills = 1;
    NSString *before = shown(core);
    [dj set:set()];
    [core run:12];
    is(before, @"n z - - - - w y", @"7: a song the listener moves up stays there");
    [core skip];
    [core skip];
    [core skip];
    [core skip];
    [core run:12];
    [dj set:set()];
    [core run:12];
    is(shown(core), @"- - - - - - - w y", @"7: and the next set still goes before the others");
    [core album];
    [core run:12];
    is(shown(core), @"w y", @"7: a song the listener took out does not come back");
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core skip];
    [core skip];
    [core run:12];
    moved = core.next.mutableCopy;
    [moved removeLastObject];
    [moved insertObject:core.next.lastObject atIndex:0];
    [core arrange:moved];
    [core run:12];
    [dj set:set()];
    [core run:12];
    is(shown(core), @"z - - - - - - - w x y", @"7: a set leaves a song that was moved up where it is");

    // 9
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core change:^{ [core.next addObject:[Song song:@"auto" uid:@"auto1" from:@"autoplay"]]; } stale:0];
    [core skip];
    [core skip];
    [core run:12];
    [dj set:set()];
    [core run:12];
    is(shown(core), @"- - - - - - - w x y z ~", @"9: what Spotify adds by itself stays last");
    [core album];
    [core run:12];
    is([shown(core) stringByReplacingOccurrencesOfString:@" ~" withString:@""], @"w x y z", @"9: and is not put back as the listener's");

    // The same song twice.
    core = withSongs(@[@"w", @"w", @"x"]);
    dj = DJOpen(core, store = [NSMutableDictionary dictionary], NO);
    [core run:3];
    [dj start:set()];
    [core run:12];
    [core.adds addObjectsFromArray:@[@(Works), @(Refuses)]];
    [core album];
    [core run:12];
    [core tell];
    [core run:12];
    is(shown(core), @"w w x", @"a song that is queued twice comes back twice");
    core = withDJ(store = [NSMutableDictionary dictionary], &dj);
    [core queue:@"w"];
    [core run:3];
    moved = core.next.mutableCopy;
    [moved removeObjectAtIndex:0];
    [moved addObject:core.next.firstObject];
    [core arrange:moved];
    [core run:12];
    [core album];
    [core run:40];
    is([[[shown(core) componentsSeparatedByString:@" "] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "], @"w w x y z", @"also when one was queued during the session and moved behind the other");
    putsInPlace();
    takesOut();
    restarts();
    keeps();
    taps();
    replaces();
    refuses();
    devices();
}

// Everything at random. No song is lost, and on one device none comes twice. The limits, which are counted and not failed, are
// in docs/tweaks.md: of a song that was queued twice one copy can be lost, one that was taken out while this app was suspended or
// in the moment the queue changed can come back, and two devices that put the same songs back at the same time do it twice.
typedef NS_OPTIONS(NSInteger, How) { DropsHand = 1, TwoDevices = 2 };

static void random_(int rounds, How how) {
    int lost = 0, fewer = 0, twice = 0, back = 0, stranded = 0, full = 0, shownRuns = 0, count = how & TwoDevices ? 2 : 1;
    for (int seed = 0; seed < rounds; seed++) {
        srandom((unsigned)seed + 1);
        NSMutableArray *owed = @[@"w", @"x", @"y", @"z"].mutableCopy, *story = [NSMutableArray array];
        NSMutableSet *out = [NSMutableSet set], *doubled = [NSMutableSet set], *unseen = [NSMutableSet set];
        Core *core = withSongs(owed);
        core.dropsHand = how & DropsHand;
        core.keepsWaiting = random() % 2;
        core.keepsWritten = seed % 2;
        core.cuts = random() % 4 ? 0.4 : 2.5;
        NSMutableArray<NSMutableDictionary *> *stores = [NSMutableArray array];
        NSMutableArray<id<DJ>> *djs = [NSMutableArray array];
        for (int i = 0; i < count; i++) {
            [stores addObject:[NSMutableDictionary dictionary]];
            [djs addObject:DJOpen(core, stores[i], NO)];
        }
        BOOL off = NO;
        for (int i = 0; i < 25; i++) {
            long what = random() % 16, which = random() % count;
            id<DJ> dj = djs[which];
            BOOL awake = ![core.asleep containsObject:dj];
            [story addObject:which ? [NSString stringWithFormat:@"%ldb", what] : @(what)];
            Fault fault = (Fault)(random() % 5);
            if (fault == Slow) fault = Refuses;
            if (off && what <= 1) what = 2;   // nothing starts a session then
            if (what <= 1) { if (awake) [dj start:set()]; }
            else if (what == 2) [core album];
            else if (what == 3) [core skip];
            else if (what == 4) { if (!off && awake) [dj set:set()]; }
            else if (what == 5) { NSString *song = [NSString stringWithFormat:@"n%d", i]; [owed addObject:song]; [core queue:song]; [core run:3]; if (core.asleep.count || core.cut) [unseen addObject:song]; }   // not in what the app was told so far
            else if (what == 6) [core.writes addObject:@(fault)];
            else if (what == 7) [core.adds addObject:@(fault)];
            else if (what == 8) {
                [core close];
                off = random() % 4 == 0 && !how;   // switched off, the songs are in Spotify's own hands
                for (int d = 0; d < count; d++) djs[d] = DJOpen(core, stores[d], off) ?: djs[d];
            }
            else if (what == 9) core.noneUntil = core.now + random() % 3;
            else if (what <= 11 && core.next.count) {
                NSMutableArray<Song *> *next = core.next.mutableCopy;
                NSUInteger from = (NSUInteger)random() % next.count;
                Song *song = next[from];
                [next removeObjectAtIndex:from];
                if (what == 10) [next insertObject:song atIndex:(NSUInteger)random() % (next.count + 1)];
                else if ([owed containsObject:song.URI]) {
                    [owed removeObjectAtIndex:[owed indexOfObject:song.URI]];
                    [out addObject:song.URI];
                }
                [core arrange:next];
            }
            else if (what == 12) { NSString *song = owed.firstObject; if (song) { [owed addObject:song]; [doubled addObject:song]; [core queue:song]; } }
            else if (what == 13) { if (awake) [core sleep:dj]; else [core wake:dj]; }
            else if (what == 14 && !off) { [core leave:dj]; djs[which] = DJOpen(core, stores[which], NO); }
            else if (what == 15 && core.next.count) [core tap:core.next[(NSUInteger)random() % core.next.count]];
            for (long steps = random() % 40; steps > 0; steps--) if (![core step]) break;
        }
        [core.writes removeAllObjects];
        [core.adds removeAllObjects];
        for (id<DJ> dj in djs) [core wake:dj];
        [core run:20];   // longer than a start waits for the queue
        [core album];
        [core run:60];
        [core tell];
        [core run:60];
        NSCountedSet *there = [NSCountedSet setWithArray:[core.heard arrayByAddingObjectsFromArray:[shown(core) componentsSeparatedByString:@" "]]], *wanted = [NSCountedSet setWithArray:owed];
        NSMutableArray *bad = [NSMutableArray array];
        BOOL gone = NO, less = NO, more = NO, again = NO;
        for (NSString *song in [NSSet setWithArray:[owed arrayByAddingObjectsFromArray:out.allObjects]]) {
            NSUInteger has = [there countForObject:song], should = [wanted countForObject:song];
            // Of a song queued twice a copy can be lost, and the listener can take out the one that is left.
            BOOL lastTaken = [doubled containsObject:song] && (should == 1 || [out containsObject:song]);
            if (!has && should && !lastTaken && !(core.dropsHand && [unseen containsObject:song])) { gone = YES; [bad addObject:[@"-" stringByAppendingString:song]]; }
            else if (has < should && !(core.dropsHand && [unseen containsObject:song])) less = YES;
            else if (has > should && [out containsObject:song]) { again = YES; }
            else if (has > should) { more = YES; [bad addObject:[@"+" stringByAppendingString:song]]; }
        }
        BOOL strands = [[shown(core) componentsSeparatedByString:@" "] containsObject:@"-"];
        if (strands) [bad addObject:@"a DJ song left"];
        BOOL still = NO;
        for (NSDictionary *store in stores) still |= saved(store).length > 0;
        if (still) [bad addObject:@"songs left in the saved queue"];
        full += still;
        stranded += strands;
        lost += gone;
        fewer += less;
        twice += more;
        back += again;
        if ((gone || strands || still || (more && count == 1)) && shownRuns++ < 3) printf("      seed %d: %s after %s\n", seed, [bad componentsJoinedByString:@" "].UTF8String, [story componentsJoinedByString:@" "].UTF8String);
    }
    NSString *kind = [NSString stringWithFormat:@"%s, closing %s", how & TwoDevices ? "two devices" : "one device", how & DropsHand ? "drops all that waits" : "keeps what was queued by hand"];
    is([NSString stringWithFormat:@"%d lost, %d twice, %d with the DJ's, %d saved", lost, count == 1 ? twice : 0, stranded, full], @"0 lost, 0 twice, 0 with the DJ's, 0 saved", [NSString stringWithFormat:@"%d sessions at random (%@; in %d a removed song came back, in %d a song came twice, in %d one of several copies was lost)", rounds, kind, back, twice, fewer]);
}

int DJQueueChecks(void) {
    cases();
    for (How how = 0; how < 4; how++) random_(4000, how);
    printf("With sets of 12 songs:\n");
    sLong = YES;
    for (How how = 0; how < 4; how++) random_(1000, how);
    return sFailed;
}
