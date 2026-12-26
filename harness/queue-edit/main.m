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
    BOOL other;   // an earlier song's queue, the DJ's or a Jam's: shown, not to be written to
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
- (void)readQueue:(void (^)(id, NSArray<SPTPlayerTrack *> *))done { [held addObject:^{ done(self->other ? nil : self, self->list); }]; }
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
// Behind those queued by hand, as Spotify does.
- (void)add:(SPTPlayerTrack *)track done:(void (^)(BOOL))done {
    if (manner == Silent) return;
    [held addObject:^{
        if (self->manner == Refuses) { done(NO); return; }
        NSMutableArray<SPTPlayerTrack *> *next = [self->list mutableCopy];
        NSUInteger at = 0;
        while (at < next.count && [next[at].provider isEqualToString:@"queue"]) at++;
        [next insertObject:track atIndex:at];
        self->list = next;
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
        check(@"Move to Top moves the last of the album", number([e move:@"ub" after:nil]), @"1");
        check(@"to the top of the album, under what was queued", shown(e), @"q r b a z | c d");
        [p run];
        check(@"and Spotify has it so", names(p->list), @"q r b a z | c d");
        e = over(&p, whole);
        [e move:@"ur" after:nil];
        [p run];
        check(@"Move to Top of a queued song puts it before all", names(p->list), @"r q a b z | c d");
        e = over(&p, @"a b ~y ~z");
        [e move:@"uz" after:nil];
        [p run];
        check(@"Move to Top of one of autoplay's stays under the album", names(p->list), @"a b z y");
        e = over(&p, whole);
        BOOL moves = [e move:@"uq" after:nil] || [e move:@"ua" after:nil] || [e move:@"uz" after:nil] || [e move:@"gone" after:nil];
        [p run];
        check(@"the first of a part, or a song that played meanwhile, does not move", number(moves + p->writes), @"0");
        e = over(&p, whole);
        p->list = queue(@"+r a b ~z | c d");
        [e queueIs:p->list];
        [e move:@"ub" after:nil];
        [p run];
        check(@"a song played while the menu was up: the one it was opened on moves", names(p->list), @"r b a z | c d");

        __block NSString *told = @"";
        void (^tell)(BOOL) = ^(BOOL added) { told = [told stringByAppendingString:added ? @"yes " : @"no "]; };
        e = over(&p, whole);
        [e add:track(@"+n") done:tell];
        check(@"an added song is not shown before Spotify has it", shown(e), @"q r a b z | c d");
        check(@"and the editor is busy with it", number(e.busy), @"1");
        [p run];
        check(@"it comes behind what was queued", shown(e), @"q r n a b z | c d");
        check(@"and is told once", told, @"yes ");
        check(@"with no queue written", number(p->writes + e.busy), @"0");
        e = over(&p, whole);
        [e remove:[NSSet setWithObject:@"ua"]];
        [e add:track(@"+n") done:tell];
        [p run];
        check(@"added while an edit is on its way: both are there", names(p->list), @"q r n b z | c d");
        e = over(&p, whole);
        p->list = queue(@"+r a b ~z | c d");
        [e remove:[NSSet setWithObject:@"ub"]];
        [e add:track(@"+n") done:tell];
        [e remove:[NSSet setWithObject:@"ua"]];
        [p run];
        check(@"an edit that no longer fits is dropped, the added song is not", names(p->list), @"r n a b z | c d");
        check(@"nor is the list left as it was", shown(e), names(p->list));
        e = over(&p, whole);
        [e add:track(@"+n") done:tell];
        [e remove:[NSSet setWithObject:@"ua"]];
        [p run];
        check(@"an edit right after an added song keeps both", names(p->list), @"q r n b z | c d");
        check(@"and both are shown", shown(e), names(p->list));
        e = over(&p, whole);
        p->manner = Refuses;
        [e add:track(@"+n") done:tell];
        [e remove:[NSSet setWithObject:@"ua"]];
        [p step]; [p step];
        p->manner = Answers;
        [p run];
        check(@"one after a song Spotify refused is written all the same", names(p->list), @"q r b z | c d");
        e = over(&p, whole);
        p->list = queue(@"a: b");
        [e reload];
        [p run];
        [e add:track(@"+a:") done:tell];
        [e remove:[NSSet setWithObject:@"spotify:track:a"]];
        [p run];
        check(@"an edit behind the same song added again, neither with a uid, takes neither out", names(p->list), @"a a b");
        e = over(&p, whole);
        p->manner = Silent;
        [e add:track(@"+n") done:tell];
        [e remove:[NSSet setWithObject:@"ua"]];
        [p run];
        p->manner = Answers;
        [p patienceEnds];
        check(@"one behind an add without an answer is dropped: the song may still come", names(p->list), @"q r a b z | c d");
        told = @"";
        e = over(&p, whole);
        [e add:track(@"+n") done:tell];
        [p patienceEnds];
        check(@"not asked for in time: told so", [told stringByAppendingString:names(p->list)], @"no q r a b z | c d");
        told = @"";
        e = over(&p, whole);
        [e add:track(@"+n") done:tell];
        [p step];
        for (dispatch_block_t block in [p->timers copy]) block();
        [p run];
        check(@"an answer that comes late is told, once", told, @"yes ");
        // A song of a list that repeats has the same uid each round, and "#2" goes to the next one as the first plays.
        NSString *(^now)(NSString *, NSString *, NSString *) = ^(NSString *then, NSString *key, NSString *text) {
            return SGQueueKeyNow(SGQueueEntries(queue(then)), key, SGQueueEntries(queue(text))) ?: @"gone";
        };
        check(@"the same queue: the same key", now(@"x y z w x y", @"ux#2", @"x y z w x y"), @"ux#2");
        check(@"a song that began to play is not its next round", now(@"x y z w x y", @"ux", @"y z w x y z"), @"gone");
        check(@"nor where one round is all there is", now(@"x y z w", @"ux", @"y z w x"), @"gone");
        check(@"the next round's song stays itself", now(@"x y z w x y", @"ux#2", @"y z w x y z"), @"ux");
        check(@"one without a uid too", now(@"+x: a +x: b", @"spotify:track:x#2", @"a +x: b"), @"spotify:track:x");
        check(@"three songs later", now(@"x y z w", @"uw", @"w x y"), @"uw");
        check(@"the last copy of one without a uid is not the one that played", now(@"x: x:", @"spotify:track:x", @"x:"), @"gone");
        check(@"a song added meanwhile is stepped over", now(@"+q a b", @"ub", @"+q +n a b"), @"ub");
        check(@"also as the first one plays", now(@"+q a b", @"ub", @"+n a b c"), @"ub");
        check(@"another queue has none of it", now(@"x y z", @"uy", @"y x z"), @"gone");
        check(@"nor an empty one", now(@"x y z", @"uy", @""), @"gone");

        told = @"";
        e = over(&p, whole);
        p->manner = Refuses;
        [e add:track(@"+n") done:tell];
        [p run];
        check(@"refused: told so", [told stringByAppendingString:shown(e)], @"no q r a b z | c d");
        told = @"";
        e = over(&p, whole);
        p->other = YES;
        [e add:track(@"+n") done:tell];
        [p run];
        check(@"not added to a queue that is not ours to write", [told stringByAppendingString:names(p->list)], @"no q r a b z | c d");
        check(@"and the editor rests", number(e.busy), @"0");
        e = over(&p, whole);
        p->manner = Silent;
        [e add:track(@"+n") done:tell];
        [p run];
        [p patienceEnds];
        check(@"no answer to an added song: the editor rests", number(e.busy), @"0");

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
