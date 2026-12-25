#import "SGQueueEdit.h"

@implementation SPTPlayerTrack {
@public
    id _URI; NSString *_UID, *_provider; NSDictionary *_metadata;
}
@synthesize URI = _URI, UID = _UID, provider = _provider, metadata = _metadata;
- (id)artistURI { return nil; }
- (NSString *)artistName { return nil; }
- (NSString *)trackTitle { return nil; }
@end

// "a" is a song of the album, "+a" one queued by hand, "~a" autoplay's, "|" the delimiter. "a:7" has the uid 7, "a:" none.
static SPTPlayerTrack *track(NSString *text) {
    SPTPlayerTrack *t = [SPTPlayerTrack new];
    t->_provider = [text hasPrefix:@"+"] ? @"queue" : [text hasPrefix:@"~"] ? @"autoplay" : @"context";
    NSString *name = [text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"+~"]];
    NSArray<NSString *> *parts = [name componentsSeparatedByString:@":"];
    t->_URI = [NSURL URLWithString:[name isEqualToString:@"|"] ? @"spotify:delimiter" : [@"spotify:track:" stringByAppendingString:parts[0]]];
    t->_UID = parts.count > 1 ? parts[1] : [@"u" stringByAppendingString:name];
    t->_metadata = @{};
    return t;
}
static NSArray<SPTPlayerTrack *> *queue(NSString *text) {
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSString *part in [text componentsSeparatedByString:@" "]) if (part.length) [tracks addObject:track(part)];
    return tracks;
}
static NSString *names(NSArray<SPTPlayerTrack *> *tracks) {
    NSMutableArray *all = [NSMutableArray array];
    for (SPTPlayerTrack *t in tracks) {
        NSString *address = [t.URI absoluteString];
        [all addObject:[address isEqualToString:@"spotify:delimiter"] ? @"|" : [address substringFromIndex:14]];
    }
    return [all componentsJoinedByString:@" "];
}

typedef NS_ENUM(NSInteger, Manner) { Answers, Refuses, Silent };

@interface Player : NSObject <SGQueueEditPlayer> {
@public
    NSArray<SPTPlayerTrack *> *list;
    NSMutableArray<dispatch_block_t> *held, *timers;
    Manner manner;
    NSUInteger writes;
    __weak SGQueueEditor *editor;
}
@end
@implementation Player
- (instancetype)init {
    if (!(self = [super init])) return nil;
    held = [NSMutableArray array];
    timers = [NSMutableArray array];
    return self;
}
- (void)readQueue:(void (^)(id, NSArray<SPTPlayerTrack *> *))done { [held addObject:^{ done(self, self->list); }]; }
- (void)write:(NSArray<SPTPlayerTrack *> *)next in:(id)queue done:(void (^)(BOOL))done {
    writes++;
    if (manner == Silent) return;
    [held addObject:^{
        if (self->manner == Refuses) { done(NO); return; }
        NSArray *before = self->list;
        self->list = next;
        [self->editor queueIs:before];   // the old queue once more, as Spotify can
        done(YES);
        [self->editor queueIs:next];
    }];
}
- (void)after:(double)seconds do:(dispatch_block_t)block { [timers addObject:block]; }
- (void)step {
    dispatch_block_t next = held.firstObject;
    if (!next) return;
    [held removeObjectAtIndex:0];
    next();
}
- (void)run { while (held.count) [self step]; }
- (void)patienceEnds {
    NSArray<dispatch_block_t> *all = [timers copy];
    [timers removeAllObjects];
    for (dispatch_block_t block in all) block();
    [self run];
}
@end

static int failed, checks;
static void check(NSString *what, NSString *got, NSString *wanted) {
    checks++;
    BOOL ok = [got isEqualToString:wanted];
    if (!ok) failed++;
    printf("%s %s%s\n", ok ? "ok  " : "FAIL", what.UTF8String, ok ? "" : [NSString stringWithFormat:@": \"%@\", wanted \"%@\"", got, wanted].UTF8String);
}
static NSString *shown(SGQueueEditor *editor) { return names([editor.entries valueForKey:@"track"]); }
static NSString *number(NSUInteger n) { return [@(n) stringValue]; }

static SGQueueEditor *over(Player **player, NSString *text) {
    Player *p = [Player new];
    p->list = queue(text);
    SGQueueEditor *editor = [[SGQueueEditor alloc] initWithPlayer:p changed:^{}];
    p->editor = editor;
    [editor reload];
    [p run];
    *player = p;
    return editor;
}

int main(void) {
    @autoreleasepool {
        Player *p;
        SGQueueEditor *e;
        NSString *const whole = @"+q +r a b ~z | c d";

        NSArray<SGQueueEntry *> *entries = SGQueueEntries(queue(whole));
        check(@"the parts", [[entries valueForKeyPath:@"part"] componentsJoinedByString:@""], @"00112333");
        check(@"a song there three times has three keys", [[SGQueueEntries(queue(@"a: b: a: a:")) valueForKey:@"key"] componentsJoinedByString:@" "],
              @"spotify:track:a spotify:track:b spotify:track:a#2 spotify:track:a#3");
        SPTPlayerTrack *marked = track(@"a");
        marked->_metadata = @{@"is_queued": @"true"};
        check(@"queued by its metadata alone", number(SGQueueEntries(@[marked])[0].part), number(SGQueuePartQueued));
        marked->_metadata = @{@"hidden": @"true"};
        check(@"a hidden track is not shown", number(SGQueueEntries(@[marked])[0].part), number(SGQueuePartHidden));

        e = over(&p, whole);
        [e remove:[NSSet setWithObject:@"ua"]];
        check(@"a removed song goes at once", shown(e), @"q r b z | c d");
        check(@"before Spotify has it", names(p->list), @"q r a b z | c d");
        [p run];
        check(@"and then in Spotify", names(p->list), @"q r b z | c d");
        check(@"and stays away", shown(e), @"q r b z | c d");

        e = over(&p, whole);
        [e remove:[NSSet setWithObjects:@"uq", @"ur", nil]];
        [p run];
        check(@"clear takes what was queued alone", names(p->list), @"a b z | c d");

        e = over(&p, @"+a:1 +a:2 b");
        [e remove:[NSSet setWithObject:@"2"]];
        [p run];
        check(@"one of two of a song goes", [[p->list valueForKey:@"UID"] componentsJoinedByString:@" "], @"1 ub");
        e = over(&p, @"a: b: a: c:");
        [e remove:[NSSet setWithObject:@"spotify:track:a#2"]];
        [p run];
        check(@"the second of two with no uid goes", names(p->list), @"a b c");

        e = over(&p, whole);
        check(@"a move is one", number([e move:@"ub" after:nil]), @"1");
        [p run];
        check(@"to the front of its own part", names(p->list), @"q r b a z | c d");
        e = over(&p, whole);
        [e move:@"ub" after:@"uq"];
        [p run];
        check(@"dropped among the queued ones, the same", names(p->list), @"q r b a z | c d");
        e = over(&p, whole);
        [e move:@"uq" after:@"ur"];
        [p run];
        check(@"down inside its part", names(p->list), @"r q a b z | c d");
        e = over(&p, whole);
        check(@"dropped in the part below is no move", number([e move:@"uq" after:@"ua"]), @"0");
        check(@"nor where it is", number([e move:@"ur" after:@"uq"]), @"0");
        check(@"nor behind a song that is not there", number([e move:@"ur" after:@"none"]), @"0");
        [p run];
        check(@"and nothing is written", number(p->writes), @"0");

        e = over(&p, whole);
        p->list = queue(@"+q +new +r a b ~z | c d");
        [e remove:[NSSet setWithObject:@"ua"]];
        [p run];
        check(@"a song queued meanwhile: nothing is written", number(p->writes), @"0");
        check(@"and the new queue is shown", shown(e), @"q new r a b z | c d");
        e = over(&p, whole);
        p->list = queue(@"+r a b ~z | c d");
        [e move:@"ub" after:nil];
        [p run];
        check(@"the next song began meanwhile: nothing is written", number(p->writes), @"0");
        check(@"and the new queue is shown then too", shown(e), @"r a b z | c d");
        e = over(&p, @"+q a b");
        p->list = queue(@"+q a b ~y ~z");
        [e remove:[NSSet setWithObject:@"ua"]];
        [p run];
        check(@"songs added behind are kept", names(p->list), @"q b y z");

        e = over(&p, whole);
        [e remove:[NSSet setWithObject:@"ua"]];
        [e move:@"ur" after:nil];
        check(@"two edits are shown at once", shown(e), @"r q b z | c d");
        [p run];
        check(@"and written after each other", names(p->list), @"r q b z | c d");
        check(@"in two writes", number(p->writes), @"2");

        e = over(&p, whole);
        p->manner = Refuses;
        [e remove:[NSSet setWithObject:@"ua"]];
        [p run];
        check(@"refused: Spotify's queue is shown", shown(e), @"q r a b z | c d");

        e = over(&p, whole);
        p->manner = Silent;
        [e remove:[NSSet setWithObject:@"ua"]];
        [p run];
        [p patienceEnds];
        check(@"no answer: Spotify's queue is shown", shown(e), @"q r a b z | c d");
        p->manner = Answers;
        [e remove:[NSSet setWithObject:@"ub"]];
        [p run];
        check(@"and the next edit goes", names(p->list), @"q r a z | c d");

        e = over(&p, whole);
        [e remove:[NSSet setWithObject:@"ua"]];
        [p step];
        [e queueIs:queue(@"+r a b ~z | c d")];
        [p run];
        check(@"a new queue between the write and its answer", shown(e), names(p->list));

        e = over(&p, whole);
        [e reload];
        [e queueIs:queue(@"a b")];
        [p run];
        check(@"a read asked for before a report does not undo it", shown(e), @"a b");
        check(@"an empty queue", number(SGQueueEntries(nil).count), @"0");
    }
    printf("%d of %d checks passed\n", checks - failed, checks);
    return failed ? 1 : 0;
}
