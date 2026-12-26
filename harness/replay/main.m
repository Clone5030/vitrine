// Checks Shared/Player/SGReplay.m against a made-up player: the song is played once more at its place, and the queue, repeat and the
// album come out as they were, also when a step is refused, never answered, or the song ends meanwhile. Exits non-zero on a wrong answer.
#import "SGReplay.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

@implementation SPTPlayerTrack {
@public
    id _URI; NSString *_UID, *_provider; NSDictionary *_metadata;
}
@synthesize URI = _URI, UID = _UID, provider = _provider, metadata = _metadata;
- (id)artistURI { return nil; }
- (NSString *)artistName { return nil; }
- (NSString *)trackTitle { return nil; }
@end

// "a" is a song of the album, "+a" one queued by hand.
static SPTPlayerTrack *track(NSString *text, NSString *uid) {
    SPTPlayerTrack *t = [SPTPlayerTrack new];
    t->_provider = [text hasPrefix:@"+"] ? @"queue" : @"context";
    t->_URI = [NSURL URLWithString:[@"spotify:track:" stringByAppendingString:[text stringByReplacingOccurrencesOfString:@"+" withString:@""]]];
    t->_UID = uid;
    return t;
}

typedef NS_ENUM(NSInteger, Manner) { Answers, Refuses, Silent };

@interface Player : NSObject <SGReplayPlayer> {
@public
    NSMutableArray<SPTPlayerTrack *> *list, *stale;
    SPTPlayerTrack *now;
    NSMutableArray<dispatch_block_t> *held, *timers;
    Manner write, skip;
    NSUInteger loads, uids, staleReads, stayed;
    double at, length;
    void (^watching)(NSArray<SPTPlayerTrack *> *);
    BOOL deaf;
    BOOL repeats, paused;
}
@end
@implementation Player
- (NSString *)playingUID { return now.UID; }
- (BOOL)paused { return paused; }
- (void)entryStayed { stayed++; }
- (NSString *)playback { return [NSString stringWithFormat:@"p%lu", (unsigned long)loads]; }
- (double)position { return at; }
- (double)left { return length - at; }
- (BOOL)repeatsSong { return repeats; }
- (SPTPlayerTrack *)entry { SPTPlayerTrack *t = track(@"+", nil); t->_URI = now.URI; return t; }
- (void)readQueue:(void (^)(id, NSArray<SPTPlayerTrack *> *))done {
    [held addObject:^{
        BOOL old = self->staleReads > 0;
        if (old) self->staleReads--;
        done(self, old ? self->stale : [self->list copy]);
    }];
}
- (void)write:(NSArray<SPTPlayerTrack *> *)next in:(id)queue done:(void (^)(BOOL))done {
    Manner manner = write;
    [held addObject:^{
        if (manner != Silent) done(manner == Answers);
    }];
    // Spotify's queue is the new one only after the answer.
    if (manner != Refuses) [held addObject:^{
        self->stale = self->list;
        self->list = [next mutableCopy];
        for (SPTPlayerTrack *t in next) if (!t.UID) t->_UID = [NSString stringWithFormat:@"q%lu", (unsigned long)++self->uids];
        [self report];
    }];
}
- (void)report { if (watching && !deaf) watching([list copy]); }
- (void)watchQueue:(void (^)(NSArray<SPTPlayerTrack *> *))changed {
    watching = changed;
    if (changed) [held addObject:^{ [self report]; }];
}
- (void)next {
    now = list.firstObject;
    [list removeObjectAtIndex:0];
    loads++;
    at = 0;
    repeats = NO;
}
- (void)skipTo:(SPTPlayerTrack *)song at:(double)position done:(void (^)(BOOL))done {
    Manner manner = skip;
    [held addObject:^{
        if (manner != Refuses) { CHECK(self->list.firstObject == song); [self next]; self->at = position; self->paused = NO; }
        if (manner != Silent) done(manner == Answers);
    }];
}
- (void)repeatSong { repeats = YES; }
- (void)after:(double)seconds do:(dispatch_block_t)block { [timers addObject:block]; }
- (void)step { dispatch_block_t next = held.firstObject; [held removeObjectAtIndex:0]; next(); }
- (void)run { while (held.count) [self step]; }
- (void)time {
    NSArray<dispatch_block_t> *all = [timers copy];
    [timers removeAllObjects];
    for (dispatch_block_t block in all) block();
    [self run];
}
- (NSString *)names {
    NSMutableArray *all = [NSMutableArray array];
    for (SPTPlayerTrack *t in list) [all addObject:[([t.provider isEqual:@"queue"] ? @"+" : @"") stringByAppendingString:[[t.URI absoluteString] substringFromIndex:14]]];
    return [all componentsJoinedByString:@" "];
}
@end

static Player *playing(NSString *queue) {
    Player *p = [Player new];
    p->held = [NSMutableArray array];
    p->timers = [NSMutableArray array];
    p->list = [NSMutableArray array];
    for (NSString *part in [queue componentsSeparatedByString:@" "]) if (part.length) [p->list addObject:track(part, [@"u" stringByAppendingFormat:@"%@%lu", part, (unsigned long)p->list.count])];
    p->now = track(@"a", @"ua");
    p->at = 60;
    p->length = 200;
    return p;
}

static NSString *sg_why;
static NSUInteger sg_answers;
static void replay(Player *p) {
    sg_why = nil;
    sg_answers = 0;
    SGReplay(p, ^(NSString *why) { sg_why = why; sg_answers++; });
}
static BOOL isSong(Player *p, NSString *name) { return [[p->now.URI absoluteString] isEqualToString:[@"spotify:track:" stringByAppendingString:name]]; }

int main(void) {
    @autoreleasepool {
        // The song from where it is, then the listener's queue and the album as before. One of the same song in the queue stays.
        Player *p = playing(@"+x +a +y b c");
        replay(p);
        [p run];
        CHECK(sg_answers == 1 && !sg_why && isSong(p, @"a") && [p->now.UID isEqual:@"q1"] && p->at == 60 && p->loads == 1 && !p->repeats && !p->watching);
        CHECK([p.names isEqual:@"+x +a +y b c"]);
        [p time];
        CHECK(sg_answers == 1 && [p.names isEqual:@"+x +a +y b c"]);
        // Again, with the song now one that was queued.
        replay(p);
        [p run];
        CHECK(!sg_why && isSong(p, @"a") && [p.names isEqual:@"+x +a +y b c"]);
        // The last song, and repeat.
        p = playing(@"");
        p->repeats = YES;
        replay(p);
        [p run];
        CHECK(!sg_why && isSong(p, @"a") && p->repeats && !p->list.count);
        // Too little left: nothing is asked.
        p = playing(@"b");
        p->at = 186;
        replay(p);
        CHECK(sg_why && !p->held.count);
        // The queue changed since it was read.
        p = playing(@"+x b");
        p->write = Refuses;
        replay(p);
        [p run];
        [p time];
        CHECK(sg_why && sg_answers == 1 && p->loads == 0 && [p.names isEqual:@"+x b"]);
        // The skip is refused: the entry goes, and the listener's own of the same song stays.
        p = playing(@"+a +x b");
        p->skip = Refuses;
        replay(p);
        [p run];
        CHECK(sg_why && p->loads == 0 && p->at == 60 && [p.names isEqual:@"+a +x b"] && [p->list[0].UID isEqual:@"u+a0"]);
        // The read right after gives the queue from before: it goes a moment later.
        p = playing(@"+x b");
        p->skip = Refuses;
        replay(p);
        [p step], [p step], [p step], [p step];
        p->staleReads = 1;
        [p run];
        CHECK([p.names isEqual:@"+a +x b"]);
        [p time];
        CHECK([p.names isEqual:@"+x b"]);
        // The new queue is never reported: no skip, and the entry goes.
        p = playing(@"+x b");
        p->deaf = YES;
        replay(p);
        [p run];
        CHECK(!sg_answers && p->loads == 0 && [p.names isEqual:@"+a +x b"]);
        [p time];
        CHECK(sg_why && sg_answers == 1 && [p.names isEqual:@"+x b"]);
        // No answer to the write, but its queue comes.
        p = playing(@"+x b");
        p->write = Silent;
        replay(p);
        [p run];
        CHECK(!sg_why && sg_answers == 1 && isSong(p, @"a") && [p.names isEqual:@"+x b"]);
        // No answer to a skip that came through.
        p = playing(@"+x b");
        p->skip = Silent;
        replay(p);
        [p run];
        [p time];
        CHECK(sg_answers == 1 && !sg_why && isSong(p, @"a") && [p.names isEqual:@"+x b"]);
        // The same with repeat, which the skip turns off.
        p = playing(@"+x b");
        p->skip = Silent;
        p->repeats = YES;
        replay(p);
        [p run];
        [p time];
        CHECK(!sg_why && p->repeats);
        // Another song is started as the skip is on its way, and Spotify refuses it: the entry goes, and that song is not taken for it.
        for (int silent = 0; silent < 2; silent++) {
            p = playing(@"+x b");
            replay(p);
            p->skip = Refuses;
            while (!p->uids) [p step];
            if (silent) [p->held removeAllObjects];
            p->now = track(@"z", @"uz");
            p->loads++;
            [p run];
            [p time];
            CHECK(sg_why && sg_answers == 1 && isSong(p, @"z") && [p.names isEqual:@"+x b"]);
        }
        // Paused as the queue is written: it stays paused.
        p = playing(@"+x b");
        replay(p);
        [p step], [p step];
        p->paused = YES;
        [p run];
        CHECK(sg_why && p->paused && p->loads == 0 && [p.names isEqual:@"+x b"]);
        // The entry is gone and the listener queued the song by hand before it is taken out: theirs stays.
        p = playing(@"+x b");
        p->skip = Refuses;
        replay(p);
        while (!p->uids) [p step];
        [p->list removeObjectAtIndex:0];
        [p->list addObject:track(@"+a", @"own")];
        [p run];
        CHECK(sg_why && [p.names isEqual:@"+x b +a"]);
        // Every write is refused from the skip on: the log hears of it.
        p = playing(@"+x b");
        p->skip = Refuses;
        replay(p);
        while (!p->uids) [p step];
        p->write = Refuses;
        [p run];
        for (int i = 0; i < 4; i++) [p time];
        CHECK(p->stayed == 1 && !p->timers.count && [p.names isEqual:@"+a +x b"]);
        // Another song begins before the queue is read.
        p = playing(@"+x b");
        replay(p);
        [p next];
        [p run];
        CHECK(sg_why && isSong(p, @"x") && [p.names isEqual:@"b"]);
        // The song is nearly over once the queue is written.
        p = playing(@"+x b");
        replay(p);
        [p step], [p step];
        p->at = 195;
        [p run];
        CHECK(sg_why && p->loads == 0 && [p.names isEqual:@"+x b"]);
    }
    printf("replay: ok\n");
    return 0;
}
