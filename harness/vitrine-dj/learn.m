// What Vitrine DJ writes down (SGDJNotebook.m), learns from it (SGDJTaste.m), and reads in Spotify's own calls (SGDJSaveIn).
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/VitrineDJ/SGDJMessages.h"
#import "Shared/VitrineDJ/SGDJLearning.h"
#import "Shared/VitrineDJ/SGDJOrder.h"
#import "Core/SGPrefs.h"
#import "learn.h"

static int sFailed;
#define CHECK(ok, ...) do { BOOL ok_ = (ok); if (!ok_) sFailed++; printf("%s  ", ok_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); printf("\n"); } while (0)

static const double kDay = 86400, kStart = 1800000000;
static NSString *artist(NSString *name) { return [@"spotify:artist:" stringByAppendingString:name]; }
static double (^const never)(void) = ^double { return 0.99; };
static double (^const always)(void) = ^double { return 0; };

static SGDJNote *note(SGDJNoteKind what, double at, NSString *by) {
    SGDJNote *note = [SGDJNote new];
    note.what = what;
    note.at = at;
    note.song = [NSString stringWithFormat:@"spotify:track:%@%.0f", by, at];
    note.artist = artist(by);
    note.artistName = by;
    note.length = 200;
    return note;
}
static SGDJNote *played(double at, NSString *by, double heard) {
    SGDJNote *one = note(SGDJNotePlayed, at, by);
    one.heard = heard;
    one.end = SGDJEndAt(heard, 200);
    one.kind = SGDJKindMix;
    one.source = @"spotify:playlist:p";
    one.sourceName = @"P";
    return one;
}
static SGDJTaste *tasteOf(NSArray<SGDJNote *> *notes) {
    SGDJTaste *taste = [[SGDJTaste alloc] initWithTold:nil forgot:nil];
    for (SGDJNote *one in notes) [taste take:one];
    return taste;
}
static double draw(NSArray<SGDJNote *> *notes, NSString *by) { return [tasteOf(notes) drawTo:artist(by) at:kStart]; }
static SGDJThought *thought(SGDJTaste *taste, NSString *subject, double at) {
    for (SGDJThought *one in [taste thoughtsAt:at]) if ([one.subject isEqualToString:subject]) return one;
    return nil;
}

static id answer(SGDJNotebook *history) {
    __block id got = nil;
    [history read:^id(NSArray<SGDJNote *> *notes) { return notes; } then:^(id notes) { got = notes; }];
    while (!got) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return got;
}

static void history(void) {
    printf("The history:\n");
    SGDJNote *one = played(kStart, @"a", 71);
    one.artistName = @"A\tB\nC";
    one.place = 3; one.alone = 2; one.asked = YES; one.output = @"CarAudio"; one.context = @"spotify:playlist:c";
    SGDJNote *back = [SGDJNote noteOf:[one.line stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];
    CHECK(back.what == 'p' && back.at == kStart && [back.song isEqual:one.song] && [back.artist isEqual:one.artist] && [back.artistName isEqual:@"A B C"] && [back.source isEqual:one.source] &&
          [back.sourceName isEqual:@"P"] && back.kind == SGDJKindMix && back.place == 3 && back.heard == 71 && back.length == 200 && back.end == SGDJEndSkipped && back.alone == 2 && back.asked &&
          [back.output isEqual:@"CarAudio"] && [back.context isEqual:one.context], "a line has all that was written, and a name cannot break it");
    CHECK([SGDJNote noteOf:[one.line stringByAppendingString:@"\tlater"]] && ![SGDJNote noteOf:@"p\t1\tspotify:track:a"] && ![SGDJNote noteOf:@""], "a newer version's line is read, half a line is not");

    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathComponent:@"Vitrine/DJ.tsv"]];
    SGDJNotebook *history = [[SGDJNotebook alloc] initWithPath:path];
    CHECK([answer(history) count] == 0, "no file reads as nothing");
    for (int i = 0; i < 3; i++) [history add:played(kStart + i, @"a", 200)];
    [SGDJNotebook flush];
    id out = nil;
    [[NSURL fileURLWithPath:path] getResourceValue:&out forKey:NSURLIsExcludedFromBackupKey error:nil];
    CHECK([answer(history) count] == 3 && [out boolValue], "notes are kept in a file that is not backed up");
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:path];
    [file seekToEndOfFile];
    [file writeData:[NSData dataWithBytes:"p\t1800\xff" length:7]];
    [file closeFile];
    [history add:played(kStart + 4, @"a", 200)];
    CHECK([answer(history) count] == 4, "a line cut short takes no other with it");
    NSMutableString *many = [NSMutableString string];
    for (int i = 0; i < SGDJNotesMost + 50; i++) [many appendString:played(kStart + i, @"a", 200).line];
    [many writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    answer(history);
    NSArray<SGDJNote *> *left = answer([[SGDJNotebook alloc] initWithPath:path]);
    out = nil;
    NSURL *url = [NSURL fileURLWithPath:path];
    [url getResourceValue:&out forKey:NSURLIsExcludedFromBackupKey error:nil];
    CHECK(left.count == SGDJNotesMost && left[0].at == kStart + 50 && [out boolValue], "a long file loses its oldest lines, and is still not backed up");
    [history erase];
    CHECK([answer(history) count] == 0, "erased, nothing is left");
    [NSFileManager.defaultManager removeItemAtPath:path.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent error:nil];

    // Whether a song came back, and whether the listener then played it, is in the order of its lines.
    SGDJNote *first = played(kStart, @"a", 200), *again = played(kStart + kDay, @"a", 200), *own = note(SGDJNoteOwn, kStart + 2 * kDay, @"a");
    again.song = own.song = first.song;
    NSString *order = @"";
    for (SGDJNote *line in @[first, again, own]) order = [order stringByAppendingFormat:@"%C", [SGDJNote noteOf:line.line].what];
    CHECK([order isEqual:@"ppo"] && [tasteOf(@[first]) hasPlayed:first.song] && ![tasteOf(@[own]) hasPlayed:first.song], "a song that came back and was then played by the listener can be told");
}

static void ends(void) {
    printf("What a skip says:\n");
    CHECK(SGDJEndAt(200, 200) == SGDJEndFinished && SGDJEndAt(186, 200) == SGDJEndFinished && SGDJEndAt(150, 200) == SGDJEndSkipped && SGDJEndAt(0, 0) == SGDJEndSkipped, "a song that ends in a crossfade was finished");
    NSMutableArray *(^six)(double) = ^(double heard) {
        NSMutableArray *notes = [NSMutableArray array];
        for (int i = 0; i < 6; i++) [notes addObject:played(kStart - 6000 + i * 1000, @"a", heard)];
        [notes addObject:played(kStart, @"b", 200)];   // what decides on quick skips before it
        return notes;
    };
    double quick = draw(six(5), @"a"), early = draw(six(50), @"a"), late = draw(six(150), @"a"), whole = draw(six(200), @"a");
    CHECK(early < quick && quick < late && late < 1 && whole > 1, "in the first seconds it means \"not now\", after half the song almost nothing (%.2f, %.2f, %.2f, finished %.2f)", quick, early, late, whole);
    CHECK(late > 0.75, "six songs left after half of each say little");

    NSArray<NSNumber *> *(^at)(double) = ^(double each) { return @[@0, @(each), @(2 * each), @(3 * each), @(4 * each)]; };
    CHECK(SGDJSearches([at(9) subarrayWithRange:NSMakeRange(0, 3)]) && !SGDJSearches([at(11) subarrayWithRange:NSMakeRange(0, 3)]) && SGDJSearches(at(7)) && !SGDJSearches(@[@0, @1]) && !SGDJSearches(@[]),
          "three quick skips in 20 s or five in 30 s are a search");
    NSMutableArray *run = [NSMutableArray array];
    for (int i = 0; i < 4; i++) [run addObject:played(kStart - 100 + i * 5, @"a", 4)];
    [run addObject:played(kStart, @"b", 200)];
    CHECK(draw(run, @"a") == 1, "skips of a search do not lower an artist");
    [run insertObject:played(kStart - 80, @"a", 60) atIndex:4];
    CHECK(draw(run, @"a") < 1, "one after it, later in the song, does");
    SGDJNote *searched = played(kStart, @"a", 5), *other = played(kStart, @"a", 60);
    searched.end = SGDJEndSearched;
    other.end = SGDJEndOther;
    CHECK(draw(@[searched, other], @"a") == 1, "nor does what was left while the DJ tried songs, or with Back");
}

static void habits(void) {
    printf("What is learned:\n");
    NSMutableArray<SGDJNote *> *notes = [NSMutableArray array];
    for (int i = 0; i < 7; i++) {
        [notes addObject:played(kStart - 20000 + i * 2000, @"bad", 60)];
        [notes addObject:played(kStart - 19000 + i * 2000, @"good", 200)];
    }
    SGDJTaste *taste = tasteOf(notes);
    CHECK([taste drawTo:artist(@"good") at:kStart] > 1.5 && [taste drawTo:artist(@"new") at:kStart] == 1, "an artist whose songs are finished is drawn more often");
    CHECK([taste leavesOut:artist(@"bad") at:kStart random:always] && ![taste leavesOut:artist(@"bad") at:kStart random:never] && [taste leavesOutAnyAt:kStart], "one whose songs are all skipped mostly stays out, and not always");
    CHECK(![taste leavesOut:artist(@"good") at:kStart random:always] && ![taste leavesOut:nil at:kStart random:always] && ![tasteOf(@[notes[0], notes[1]]) leavesOutAnyAt:kStart], "one skip leaves nobody out");
    CHECK([taste drawTo:artist(@"good") at:kStart + 180 * kDay] < [taste drawTo:artist(@"good") at:kStart] && ![taste leavesOutAnyAt:kStart + 400 * kDay], "what is old counts less");
    SGDJThought *bad = thought(taste, artist(@"bad"), kStart), *good = thought(taste, artist(@"good"), kStart);
    CHECK(bad && !bad.likes && bad.songs == 7 && bad.skipped == 7 && [bad.name isEqual:@"bad"] && good.likes && good.songs == 7 && !good.skipped, "the page has what it rests on");
    CHECK([[tasteOf([notes subarrayWithRange:NSMakeRange(0, 4)]) thoughtsAt:kStart] count] == 0, "after two songs the DJ says nothing of an artist");

    SGDJNote *like = note(SGDJNoteLiked, kStart, @"l"), *add = note(SGDJNoteAdded, kStart, @"l"), *unlike = note(SGDJNoteUnliked, kStart, @"l"), *hide = note(SGDJNoteHidden, kStart, @"l"), *unhide = note(SGDJNoteUnhidden, kStart, @"l");
    CHECK(draw(@[like], @"l") > 1.5 && draw(@[add], @"l") > 1.5 && draw(@[hide], @"l") < 1 && fabs(draw(@[like, unlike], @"l") - 1) < 0.01, "a like and a playlist add count much, and an unlike takes a like back");
    CHECK(thought(tasteOf(@[like]), artist(@"l"), kStart).saved == 1, "one like is enough for the page");
    SGDJTaste *tidied = tasteOf(@[unlike, unlike, hide, unlike]), *fan = tasteOf(@[like, like, like, like, like, like]);
    CHECK(![tidied leavesOutAnyAt:kStart] && [tidied drawTo:artist(@"l") at:kStart] < 0.6, "songs taken out of Liked Songs do not leave their artist out");
    fan.told = SGDJToldAlso(nil, artist(@"m"), @"m", SGDJWordMore, kStart);
    CHECK([fan drawTo:artist(@"m") at:kStart] > [fan drawTo:artist(@"l") at:kStart], "many likes do not go further than what the listener says");
    CHECK(!fan.neverPlaysAny, "more of an artist leaves none out");
    fan.told = SGDJToldAlso(nil, artist(@"m"), @"m", SGDJWordLess, kStart);
    CHECK(fan.neverPlaysAny, "less of one does");
    unhide.song = hide.song;
    CHECK([tasteOf(@[hide]).hidden containsObject:hide.song] && !tasteOf(@[hide, unhide]).hidden.count, "a hidden song is known, until it is shown again");

    SGDJNote *asked = played(kStart, @"r", 60), *askedWhole = played(kStart, @"r", 200), *own = note(SGDJNoteOwn, kStart, @"r"), *queued = note(SGDJNoteQueued, kStart, @"r");
    asked.asked = askedWhole.asked = YES;
    CHECK(draw(@[asked], @"r") == 1 && draw(@[askedWhole], @"r") > 1 && draw(@[own], @"r") > 1 && draw(@[queued], @"r") > 1, "a skip in a request blames nobody, and what was chosen and heard counts for its artist");
    CHECK(![[tasteOf(@[askedWhole]) weightsAt:kStart][@"spotify:playlist:p"] doubleValue], "and for nothing else");
    SGDJNote *alone = played(kStart, @"r", 200);
    alone.alone = 3;
    CHECK(draw(@[alone], @"r") == 1, "the fourth song in a row that nobody touched says nothing: the room can be empty");
}

static void kinds(void) {
    printf("Kinds and playlists:\n");
    CHECK([[[tasteOf(@[]) weightsAt:kStart] allValues] isEqual:(@[@1, @1, @1, @1, @1, @1, @1, @1])], "with nothing learned each kind keeps its turn");
    NSMutableArray<SGDJNote *> *notes = [NSMutableArray array];
    for (int i = 0; i < 60; i++) {
        SGDJNote *new = played(kStart - 60000 + i * 1000, [NSString stringWithFormat:@"n%d", i], 60), *known = played(kStart - 59500 + i * 1000, [NSString stringWithFormat:@"k%d", i], 200);
        new.kind = i % 2 ? SGDJKindNew : SGDJKindPopular;
        new.source = @"spotify:playlist:skipped";
        known.kind = SGDJKindFamiliar;
        known.source = @"spotify:playlist:liked";
        [notes addObject:new];
        [notes addObject:known];
    }
    NSDictionary<NSString *, NSNumber *> *weights = [tasteOf(notes) weightsAt:kStart];
    double new = weights[SGDJKindSubject(SGDJKindNew)].doubleValue, popular = weights[SGDJKindSubject(SGDJKindPopular)].doubleValue;
    CHECK(new >= 0.5 && popular >= 0.3 && popular < 0.6 && weights[SGDJKindSubject(SGDJKindFamiliar)].doubleValue == 1, "a kind that is always skipped still comes, new music at least half as often (%.2f, %.2f)", new, popular);
    CHECK(weights[@"spotify:playlist:liked"].doubleValue > 0.5 && weights[@"spotify:playlist:skipped"].doubleValue < -0.5, "a playlist that is heard comes more often than one that is skipped");

    NSArray *sources = @[[SGDJSource source:@"known" kind:SGDJKindFamiliar], [SGDJSource source:@"popular" kind:SGDJKindPopular], [SGDJSource source:@"new" kind:SGDJKindNew]];
    NSUInteger plain = 0, less = 0;
    uint32_t seed = 1;
    __block uint32_t *random = &seed;
    double (^chance)(void) = ^double { *random = *random * 1664525 + 1013904223; return (*random >> 8) / (double)(1 << 24); };
    for (NSUInteger set = 0; set < 600; set++) {
        plain += [SGDJNextSource(sources, set, nil, nil, chance).uri isEqual:@"popular"];
        less += [SGDJNextSource(sources, set, nil, @{SGDJKindSubject(SGDJKindPopular): @0.3}, chance).uri isEqual:@"popular"];
    }
    CHECK(less < plain * 0.6 && less > plain * 0.15, "a kind with a chance of 0.3 gives up most of its turns (%lu of %lu)", (unsigned long)less, (unsigned long)plain);
    CHECK([SGDJNextSource(@[sources[1]], 0, nil, @{SGDJKindSubject(SGDJKindPopular): @0.3}, never).uri isEqual:@"popular"], "unless there is no other");
}

static void told(void) {
    printf("What the listener says:\n");
    NSMutableArray<SGDJNote *> *notes = [NSMutableArray array];
    for (int i = 0; i < 7; i++) [notes addObject:played(kStart - 20000 + i * 2000, @"a", 60)];
    SGDJTaste *taste = tasteOf(notes);
    taste.told = SGDJToldAlso(nil, artist(@"a"), @"A", SGDJWordMore, kStart);
    CHECK([taste drawTo:artist(@"a") at:kStart] > 2 && ![taste leavesOut:artist(@"a") at:kStart random:always] && !thought(taste, artist(@"a"), kStart), "goes before what was learned, and is no thought of the DJ's");
    CHECK([taste drawTo:artist(@"a") at:kStart + 900 * kDay] > 2, "and does not grow old");
    taste.told = SGDJToldAlso(taste.told, artist(@"a"), @"A", SGDJWordWrong, kStart);
    CHECK([taste drawTo:artist(@"a") at:kStart] == 1 && ![taste leavesOutAnyAt:kStart], "a wrong thought counts for nothing");
    taste.told = SGDJToldAlso(taste.told, artist(@"b"), @"B", SGDJWordLess, kStart);
    CHECK([taste neverPlays:artist(@"b")] && [taste leavesOut:artist(@"b") at:kStart random:never] && [taste leavesOutAnyAt:kStart], "an artist to leave out always is, heard or not");
    taste.told = SGDJToldAlso(taste.told, artist(@"a"), nil, SGDJWordNone, kStart);
    CHECK([taste leavesOutAnyAt:kStart] && taste.told.count == 1 && [taste drawTo:artist(@"a") at:kStart] < 1, "taken back, what was learned counts again");
    [taste forget:artist(@"a") at:kStart];
    CHECK([taste drawTo:artist(@"a") at:kStart] == 1, "forgotten, an artist is as if new");
    SGDJTaste *later = [[SGDJTaste alloc] initWithTold:nil forgot:@{artist(@"a"): @(kStart)}];
    for (SGDJNote *one in notes) [later take:one];
    CHECK([later drawTo:artist(@"a") at:kStart] == 1, "after a relaunch too");
    [later take:played(kStart + 100, @"a", 60)];
    CHECK([later drawTo:artist(@"a") at:kStart + 100] < 1, "and is learned anew");
    CHECK([NSPropertyListSerialization propertyList:taste.told isValidForFormat:NSPropertyListBinaryFormat_v1_0], "it can be stored");
}

static NSData *message(NSArray<SGPBField *> *fields) { return SGPBSerialize(fields); }
static BOOL reads(NSString *service, NSString *method, NSArray<SGPBField *> *fields, SGDJNoteKind what, NSArray<NSString *> *songs, NSString *context) {
    SGDJSave *save = SGDJSaveIn(service, method, message(fields));
    return save && save.what == what && [save.songs isEqual:songs] && (save.context == context || [save.context isEqual:context]);
}

static void saves(void) {
    printf("Spotify's calls:\n");
    NSString *collection = @"spotify.collection_esperanto.proto.CollectionService", *playlists = @"spotify.playlist_esperanto.proto.PlaylistService";
    NSString *a = @"spotify:track:a", *b = @"spotify:track:b", *list = @"spotify:playlist:p", *album = @"spotify:album:x";
    CHECK(reads(collection, @"Add", @[SGPBString(1, a), SGPBString(1, album)], SGDJNoteLiked, @[a], nil), "a like, and not an album's");
    CHECK(reads(collection, @"Add", @[SGPBBytes(2, message(@[SGPBString(1, a)])), SGPBBytes(2, message(@[SGPBString(1, b)]))], SGDJNoteLiked, @[a, b], nil), "in its other form");
    CHECK(reads(collection, @"Remove", @[SGPBString(1, a)], SGDJNoteUnliked, @[a], nil), "an unlike");
    CHECK(reads(collection, @"Ban", @[SGPBString(1, list), SGPBString(2, a)], SGDJNoteHidden, @[a], nil) && reads(collection, @"Unban", @[SGPBString(1, list), SGPBString(2, a)], SGDJNoteUnhidden, @[a], nil) &&
          reads(collection, @"BanInPlayContext", @[SGPBString(1, list), SGPBString(2, a)], SGDJNoteHidden, @[a], nil) && reads(collection, @"UnbanGlobal", @[SGPBString(1, a)], SGDJNoteUnhidden, @[a], nil), "a song hidden and shown again");
    NSArray *(^change)(NSString *) = ^(NSString *operation) { return @[SGPBString(1, list), SGPBBytes(2, message(@[SGPBString(1, operation), SGPBString(7, a), SGPBString(7, b)]))]; };
    CHECK(reads(playlists, @"Modify", change(@"add"), SGDJNoteAdded, @[a, b], list) && reads(playlists, @"Modify", change(@"remove"), SGDJNoteRemoved, @[a, b], list), "songs put into a playlist and taken out");
    CHECK(!SGDJSaveIn(playlists, @"Modify", message(change(@"move"))) && !SGDJSaveIn(collection, @"Add", message(@[SGPBString(1, album)])) && !SGDJSaveIn(collection, @"Contains", message(@[SGPBString(1, a)])) &&
          !SGDJSaveIn(playlists, @"Get", message(change(@"add"))) && !SGDJSaveIn(@"x", @"Add", message(@[SGPBString(1, a)])) && !SGDJSaveIn(collection, @"Add", nil) && !SGDJSaveIn(collection, @"Add", [@"no message" dataUsingEncoding:NSUTF8StringEncoding]),
          "any other call says nothing");
}

static void unlike(void) {
    printf("Songs for a search:\n");
    NSMutableArray<SGDJSource *> *sources = [NSMutableArray array];
    for (int i = 0; i < 12; i++) [sources addObject:[SGDJSource source:[NSString stringWithFormat:@"mix%d", i] kind:SGDJKindMix]];
    for (NSNumber *kind in @[@(SGDJKindPopular), @(SGDJKindNew), @(SGDJKindFamiliar)]) [sources addObject:[SGDJSource source:SGDJKindSubject(kind.integerValue) kind:kind.integerValue]];
    NSArray<SGDJSource *> *some = SGDJUnalike(sources, @"mix3", 8, always);
    NSArray *kinds = [some valueForKey:@"kind"];
    CHECK(some.count == 8 && [NSSet setWithArray:[some valueForKey:@"uri"]].count == 8 && [NSSet setWithArray:[kinds subarrayWithRange:NSMakeRange(0, 4)]].count == 4 && [kinds[3] integerValue] == SGDJKindMix,
          "each from another source, the kinds in turn, and that of the skipped set last");
    CHECK(![[some valueForKey:@"uri"] containsObject:@"mix3"], "not from the skipped source");
    CHECK(SGDJUnalike(@[sources[0]], nil, 8, always).count == 1 && !SGDJUnalike(@[], nil, 8, always).count, "from as many as there are");
}

// What SGDJLearning.m has from the rest of the mod.
static NSString *sWho;
static NSDictionary *sStored;
static BOOL sLearns = YES;
NSString *SGDJAccount(void) { return sWho; }
BOOL SGEnabled(NSString *key) { return sLearns; }
NSDictionary *SGDJKept(void) { return sStored ?: @{}; }
void SGDJKeep(NSDictionary<NSString *, id> *changes) {
    NSMutableDictionary *kept = [SGDJKept() mutableCopy];
    [kept addEntriesFromDictionary:changes];
    [kept removeObjectsForKeys:[changes allKeysForObject:NSNull.null]];
    sStored = kept;
}
static void signs(NSString *who, BOOL waits) {
    sWho = who;
    SGDJLearningTurns();
    if (waits) while (!SGDJTasteNow()) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}
static double drawn(NSString *by) { return [SGDJTasteNow() drawTo:artist(by) at:kStart]; }

static void accounts(void) {
    printf("Two accounts on one phone:\n");
    NSString *folder = SGDJLearningFolder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSString *mix = @"spotify:playlist:p";
    sStored = @{@"recent": @[@"r"], @"taste": @{mix: @2}, @"taps": @[@{@"at": @1}]};
    SGDJLearningBegin(nil);
    SGDJLearn(note(SGDJNoteLiked, kStart, @"early"));
    SGDJTell(artist(@"early"), @"early", SGDJWordLess);
    SGDJForgetAll();
    [SGDJNotebook flush];
    CHECK(!SGDJTasteNow() && !SGDJTold().count && !SGDJOwn().count && sStored[@"taste"] && ![NSFileManager.defaultManager fileExistsAtPath:folder], "while no account is known, nothing is learned, kept or erased");

    signs(@"aaaa", YES);
    CHECK([SGDJOwn()[@"taste"][mix] isEqual:@2] && SGDJOwn()[@"taps"] && !sStored[@"taste"] && !sStored[@"taps"] && sStored[@"recent"], "the scores of older versions go to the first account");
    SGDJLearn(note(SGDJNoteLiked, kStart, @"a"));
    SGDJLearn(note(SGDJNoteHidden, kStart + 1, @"h"));
    SGDJTell(artist(@"x"), @"x", SGDJWordLess);
    double liked = drawn(@"a");
    CHECK(liked > 1.5 && SGDJTasteNow().hidden.count == 1 && SGDJTasteNow().neverPlaysAny, "the first one is learned from");

    signs(nil, NO);
    SGDJLearn(note(SGDJNoteLiked, kStart, @"none"));
    CHECK(!SGDJTasteNow() && !SGDJTold().count, "signed out, nothing of it is left at hand");
    signs(@"bbbb", YES);
    CHECK(drawn(@"a") == 1 && drawn(@"none") == 1 && !SGDJTasteNow().hidden.count && !SGDJTasteNow().neverPlaysAny && !SGDJTold().count && !SGDJOwn().count && ![[SGDJTasteNow() thoughtsAt:kStart] count], "the second starts with nothing of the first one's");
    SGDJLearn(note(SGDJNoteLiked, kStart, @"b"));
    SGDJTell(artist(@"y"), @"y", SGDJWordMore);
    SGDJForget(artist(@"a"));

    signs(@"aaaa", NO);
    SGDJLearn(note(SGDJNoteLiked, kStart + 2, @"c"));   // before the file was read
    signs(@"bbbb", NO);
    signs(@"aaaa", YES);
    CHECK(drawn(@"a") == liked && drawn(@"b") == 1 && drawn(@"c") == liked && [SGDJTold().allKeys isEqual:@[artist(@"x")]] && !SGDJOwn()[@"forgot"], "the first has all of its own back, also what came while its file was read");

    signs(@"bbbb", YES);
    SGDJForgetAll();
    CHECK(drawn(@"b") == 1 && !SGDJOwn().count, "one forgets everything");
    signs(@"aaaa", YES);
    CHECK(drawn(@"a") == liked && SGDJTold().count == 1 && SGDJOwn()[@"taste"], "and the other's stays");
    signs(@"bbbb", YES);
    CHECK(drawn(@"b") == 1 && drawn(@"y") == 1, "forgotten also when its file is read again");
    sLearns = NO;
    SGDJLearn(note(SGDJNoteLiked, kStart, @"b"));
    CHECK(drawn(@"b") == 1, "nothing is learned while the switch is off");
    [SGDJNotebook flush];
    [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

// What songs sound like: calm ones by artists who were never played before.
static void sounds(void) {
    printf("\nWhat songs sound like:\n");
    NSArray *calm = @[@"sound:Indie", @"sound:calm", @"sound:sad", @"sound:slow"], *lively = @[@"sound:Pop", @"sound:energetic", @"sound:fast"];
    int __block count = 0;
    SGDJNote *(^one)(SGDJNoteKind, NSArray *, double) = ^(SGDJNoteKind what, NSArray *traits, double heard) {
        count++;
        NSString *by = [NSString stringWithFormat:@"n%d", count];
        SGDJNote *note_ = what == SGDJNotePlayed ? played(kStart + 300 * count, by, heard) : note(what, kStart + 300 * count, by);
        note_.traits = traits;
        return note_;
    };
    double now = kStart + kDay;
    SGDJNote *kept = one(SGDJNotePlayed, calm, 200), *back = [SGDJNote noteOf:[kept.line stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];
    CHECK([back.traits isEqual:calm] && [back.song isEqual:kept.song], "a line keeps the traits");
    NSArray *parts = [kept.line componentsSeparatedByString:@"\t"];
    SGDJNote *old = [SGDJNote noteOf:[[parts subarrayWithRange:NSMakeRange(0, 16)] componentsJoinedByString:@"\t"]];
    CHECK(old && !old.traits, "one from before has none, and is read");

    NSMutableArray *notes = [NSMutableArray array];
    for (int i = 0; i < 12; i++) {
        [notes addObject:one(SGDJNotePlayed, calm, 200)];
        [notes addObject:one(SGDJNotePlayed, lively, 40)];
    }
    SGDJTaste *taste = tasteOf(notes);
    double up = [taste leanTo:calm at:now], down = [taste leanTo:lively at:now];
    CHECK([taste leansAt:now] && up > 0.6 && down < -0.6, "finished calm songs and skipped lively ones: calm %.2f, lively %.2f", up, down);
    CHECK([taste leanTo:@[] at:now] == 0 && [taste leanTo:nil at:now] == 0 && [taste leanTo:@[@"sound:Jazz"] at:now] == 0, "a song of which nothing is known is as likely as ever");
    CHECK(fabs([taste leanTo:calm at:now + 720 * kDay]) < 0.05, "it goes back with time: %.2f after two years", [taste leanTo:calm at:now + 720 * kDay]);
    CHECK(thought(taste, @"sound:calm", now).likes && !thought(taste, @"sound:energetic", now).likes && thought(taste, @"sound:energetic", now).songs == 12, "the page says both");
    NSUInteger said = 0;
    for (SGDJThought *of in [taste thoughtsAt:now]) said += SGDJIsTrait(of.subject);
    CHECK(said && said <= SGDJTraitsMost, "%lu traits on it", (unsigned long)said);
    CHECK(![[taste weightsAt:now].allKeys filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'sound:'"]].count, "and none among the playlists");

    // One song with four traits must not count four times.
    SGDJTaste *split = tasteOf(@[one(SGDJNoteLiked, calm, 0)]), *whole = tasteOf(@[one(SGDJNoteLiked, @[@"sound:calm"], 0)]);
    double four = [split leanTo:calm at:now], single = [whole leanTo:@[@"sound:calm"] at:now];
    CHECK(four > 0 && four <= single + 1e-9, "a like is split: %.2f with four traits, %.2f with one", four, single);
    SGDJTaste *undone = tasteOf(@[one(SGDJNoteLiked, calm, 0), one(SGDJNoteUnliked, calm, 0)]);
    CHECK(fabs([undone leanTo:calm at:now]) < 0.03, "and an unlike takes it back");
    NSMutableArray *likes = [NSMutableArray array];
    for (int i = 0; i < 60; i++) [likes addObject:one(SGDJNoteLiked, calm, 0)];
    double fan = [tasteOf(likes) leanTo:@[@"sound:calm"] at:kStart + 300 * count];
    CHECK(fabs(fan - 1.4) < 0.02, "60 likes take a trait to 0.7 and no further: %.2f", fan);
    // The artist's score does not get less for it.
    SGDJNote *plain = one(SGDJNoteLiked, nil, 0), *full = one(SGDJNoteLiked, calm, 0);
    CHECK([tasteOf(@[plain]) drawTo:plain.artist at:plain.at] == [tasteOf(@[full]) drawTo:full.artist at:full.at], "a like says as much for the artist as before");

    taste.told = SGDJToldAlso(nil, @"sound:calm", nil, SGDJWordLess, now);
    CHECK([taste leanTo:@[@"sound:calm"] at:now] == -2.4 && !thought(taste, @"sound:calm", now), "what the listener says goes first");
    taste.told = SGDJToldAlso(nil, @"sound:calm", nil, SGDJWordWrong, now);
    CHECK([taste leanTo:@[@"sound:calm"] at:now] == 0, "no preference is none");
    taste.told = nil;
    [taste forget:@"sound:calm" at:now];
    CHECK([taste leanTo:@[@"sound:calm"] at:now] == 0, "and it can be forgotten");

    // The draw for a set, with the scores of one who likes calm songs and of one who likes both.
    NSMutableArray *songs = [NSMutableArray array];
    for (int i = 0; i < 14; i++) [songs addObject:[NSString stringWithFormat:@"%s%d", i % 2 ? "calm" : "lively", i]];
    NSMutableArray *both = [NSMutableArray array];
    for (int i = 0; i < 24; i++) [both addObject:one(SGDJNotePlayed, i % 2 ? calm : lively, i % 3 ? 200 : 40)];
    srand48(3);
    double (^share)(SGDJTaste *) = ^(SGDJTaste *of) {
        double sum = 0;
        for (int round = 0; round < 2000; round++) {
            NSArray *set = SGDJLeaned(songs, YES, 7, ^(NSString *song) { return [of leanTo:[song hasPrefix:@"calm"] ? calm : lively at:now]; }, ^{ return drand48(); });
            if (set.count != 7 || [NSSet setWithArray:set].count != 7 || ![set[0] isEqual:songs[0]]) return -1.0;
            for (NSString *song in set) sum += [song hasPrefix:@"calm"];
        }
        return sum / 14000;
    };
    double fond = share(tasteOf(notes)), mixed = share(tasteOf(both));
    CHECK(fond > 0.55 && fond < 0.85, "more calm songs come, and others still do: %.0f %%", 100 * fond);
    CHECK(mixed > 0.38 && mixed < 0.62, "and one who likes both gets both: %.0f %%", 100 * mixed);
    // One who skips nearly all, but calm songs less.
    NSMutableArray *few = [NSMutableArray array];
    for (int i = 0; i < 60; i++) [few addObject:one(SGDJNotePlayed, i % 2 ? calm : lively, i % 2 && i % 6 == 1 ? 200 : 40)];
    double picky = share(tasteOf(few));
    CHECK(picky > 0.52, "one who skips nearly all still gets what they skip less: %.0f %%", 100 * picky);
    CHECK([SGDJLeaned(@[@"a", @"b"], NO, 7, ^(NSString *song) { return 0.0; }, ^{ return 0.0; }) isEqual:(@[@"a", @"b"])], "too few songs all come");
}

int DJLearnChecks(void) {
    history();
    ends();
    habits();
    kinds();
    told();
    saves();
    unlike();
    accounts();
    sounds();
    return sFailed;
}
