// What Vitrine DJ writes down (SGDJNotebook.m), learns from it (SGDJTaste.m), and reads in Spotify's own calls (SGDJSaveIn).
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/VitrineDJ/SGDJMessages.h"
#import "Shared/VitrineDJ/SGDJLearning.h"
#import "Shared/VitrineDJ/SGDJMemory.h"
#import "Shared/VitrineDJ/SGDJRequest.h"
#import "Shared/VitrineDJ/SGDJOrder.h"
#import "Core/SGPrefs.h"
#import "learn.h"
#import "Shared/VitrineDJ/SGDJMoment.h"
#import "Shared/VitrineDJ/SGDJSinging.h"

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
static NSTimeZone *sZone;
static SGDJTaste *tasteOf(NSArray<SGDJNote *> *notes) {
    SGDJTaste *taste = [[SGDJTaste alloc] initWithTold:nil forgot:nil];
    taste.zone = sZone;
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
    for (int i = 0; i < 1200; i++) [many insertString:note(SGDJNoteHidden, kStart - 1 - i, @"h").line atIndex:0];
    [many writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    answer(history);
    left = answer([[SGDJNotebook alloc] initWithPath:path]);
    CHECK(left.count == SGDJNotesMost + SGDJHiddenMost && left[0].at == kStart - SGDJHiddenMost && tasteOf(left).hidden.count == SGDJHiddenMost, "but not which songs are hidden, up to %d of them", SGDJHiddenMost);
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
    double up = [taste leanTo:calm late:YES at:now], down = [taste leanTo:lively late:YES at:now];
    CHECK([taste leansAt:now] && up > 0.6 && down < -0.6, "finished calm songs and skipped lively ones: calm %.2f, lively %.2f", up, down);
    CHECK([taste leanTo:@[] late:YES at:now] == 0 && [taste leanTo:nil late:YES at:now] == 0 && [taste leanTo:@[@"sound:Jazz"] late:YES at:now] == 0, "a song of which nothing is known is as likely as ever");
    CHECK(fabs([taste leanTo:calm late:YES at:now + 720 * kDay]) < 0.05, "it goes back with time: %.2f after two years", [taste leanTo:calm late:YES at:now + 720 * kDay]);
    CHECK(thought(taste, @"sound:calm", now).likes && !thought(taste, @"sound:energetic", now).likes && thought(taste, @"sound:energetic", now).songs == 12, "the page says both");
    NSUInteger said = 0;
    for (SGDJThought *of in [taste thoughtsAt:now]) said += SGDJIsTrait(of.subject);
    CHECK(said && said <= SGDJTraitsMost, "%lu traits on it", (unsigned long)said);
    CHECK(![[taste weightsAt:now].allKeys filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'sound:'"]].count, "and none among the playlists");

    // One song with four traits must not count four times.
    SGDJTaste *split = tasteOf(@[one(SGDJNoteLiked, calm, 0)]), *whole = tasteOf(@[one(SGDJNoteLiked, @[@"sound:calm"], 0)]);
    double four = [split leanTo:calm late:YES at:now], single = [whole leanTo:@[@"sound:calm"] late:YES at:now];
    CHECK(four > 0 && four <= single + 1e-9, "a like is split: %.2f with four traits, %.2f with one", four, single);
    SGDJTaste *undone = tasteOf(@[one(SGDJNoteLiked, calm, 0), one(SGDJNoteUnliked, calm, 0)]);
    CHECK(fabs([undone leanTo:calm late:YES at:now]) < 0.03, "and an unlike takes it back");
    NSMutableArray *likes = [NSMutableArray array];
    for (int i = 0; i < 60; i++) [likes addObject:one(SGDJNoteLiked, calm, 0)];
    double fan = [tasteOf(likes) leanTo:@[@"sound:calm"] late:YES at:kStart + 300 * count];
    CHECK(fabs(fan - 1.4) < 0.02, "60 likes take a trait to 0.7 and no further: %.2f", fan);
    // The artist's score does not get less for it.
    SGDJNote *plain = one(SGDJNoteLiked, nil, 0), *full = one(SGDJNoteLiked, calm, 0);
    CHECK([tasteOf(@[plain]) drawTo:plain.artist at:plain.at] == [tasteOf(@[full]) drawTo:full.artist at:full.at], "a like says as much for the artist as before");

    taste.told = SGDJToldAlso(nil, @"sound:calm", nil, SGDJWordLess, now);
    CHECK([taste leanTo:@[@"sound:calm"] late:YES at:now] == -2.4 && !thought(taste, @"sound:calm", now), "what the listener says goes first");
    taste.told = SGDJToldAlso(nil, @"sound:calm", nil, SGDJWordWrong, now);
    CHECK([taste leanTo:@[@"sound:calm"] late:YES at:now] == 0, "no preference is none");
    taste.told = nil;
    [taste forget:@"sound:calm" at:now];
    CHECK([taste leanTo:@[@"sound:calm"] late:YES at:now] == 0, "and it can be forgotten");

    // The draw for a set, with the scores of one who likes calm songs and of one who likes both.
    NSMutableArray *songs = [NSMutableArray array];
    for (int i = 0; i < 14; i++) [songs addObject:[NSString stringWithFormat:@"%s%d", i % 2 ? "calm" : "lively", i]];
    NSMutableArray *both = [NSMutableArray array];
    for (int i = 0; i < 24; i++) [both addObject:one(SGDJNotePlayed, i % 2 ? calm : lively, i % 3 ? 200 : 40)];
    srand48(3);
    double (^share)(SGDJTaste *) = ^(SGDJTaste *of) {
        double sum = 0;
        for (int round = 0; round < 2000; round++) {
            NSArray *set = SGDJLeaned(songs, YES, 7, ^(NSString *song) { return [of leanTo:[song hasPrefix:@"calm"] ? calm : lively late:YES at:now]; }, ^{ return drand48(); });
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

// In New York on a day of January 2027, whose 16th is a Saturday.
static double on(NSInteger day, NSInteger hour) {
    NSDateComponents *date = [NSDateComponents new];
    date.year = 2027; date.month = 1; date.day = day; date.hour = hour; date.timeZone = sZone;
    return [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian] dateFromComponents:date].timeIntervalSince1970;
}

static void moment(void) {
    printf("The moment:\n");
    sZone = [NSTimeZone timeZoneWithName:@"America/New_York"];
    CHECK(!SGDJIsLate(on(16, 21), sZone) && SGDJIsLate(on(16, 22), sZone) && SGDJIsLate(on(17, 0), sZone) && SGDJIsLate(on(17, 4), sZone) && !SGDJIsLate(on(17, 5), sZone) && !SGDJIsLate(on(17, 12), sZone), "late is from ten to five, where the listener is");
    CHECK(SGDJFitsMoment(@"Peaceful Morning Mix", on(16, 8), sZone, NO) == 1 && SGDJFitsMoment(@"Peaceful Morning Mix", on(16, 20), sZone, NO) == -1 && SGDJFitsMoment(@"Wake Up Mix", on(16, 23), sZone, NO) == -1, "a morning list is for the morning");
    CHECK(SGDJFitsMoment(@"Evening Mix", on(16, 19), sZone, NO) == 1 && SGDJFitsMoment(@"Late Night Mix", on(17, 1), sZone, NO) == 1 && SGDJFitsMoment(@"Late Night Mix", on(17, 9), sZone, NO) == -1 && SGDJFitsMoment(@"Sleep Mix", on(17, 14), sZone, NO) == -1, "so are those for the evening, the night and sleep");
    CHECK(SGDJFitsMoment(@"Saturday Mix", on(16, 14), sZone, NO) == 1 && SGDJFitsMoment(@"Saturday Mix", on(17, 2), sZone, NO) == 1 && SGDJFitsMoment(@"Saturday Mix", on(17, 14), sZone, NO) == -1 && SGDJFitsMoment(@"Saturday Night Mix", on(16, 14), sZone, NO) == -1, "a Saturday goes on until its night is over");
    CHECK(SGDJFitsMoment(@"Weekend Mix", on(15, 14), sZone, NO) == -1 && SGDJFitsMoment(@"Weekend Mix", on(15, 18), sZone, NO) == 1 && SGDJFitsMoment(@"Weekend Mix", on(18, 2), sZone, NO) == 1 && SGDJFitsMoment(@"Weekend Mix", on(18, 9), sZone, NO) == -1, "and the weekend from Friday evening to Sunday night");
    CHECK(SGDJFitsMoment(@"Road Trip Mix", on(16, 14), sZone, YES) == 1 && !SGDJFitsMoment(@"Road Trip Mix", on(16, 14), sZone, NO) && SGDJFitsMoment(@"Morning Commute Mix", on(16, 20), sZone, YES) == -1, "a road trip is for the car, and plays elsewhere too");
    CHECK(!SGDJFitsMoment(@"Cooking Mix", on(16, 3), sZone, YES) && !SGDJFitsMoment(@"Mornington Crescent", on(16, 20), sZone, NO) && !SGDJFitsMoment(@"Mix für den Morgen", on(16, 20), sZone, NO) && !SGDJFitsMoment(nil, on(16, 3), sZone, NO), "other names say nothing");

    NSArray *calm = @[@"sound:Pop", @"sound:calm"], *lively = @[@"sound:Pop", @"sound:energetic"];
    double day = on(16, 15), night = on(16, 23);
    double (^apart)(SGDJTaste *, double) = ^(SGDJTaste *taste, double at) { return [taste leanTo:calm late:YES at:at] - [taste leanTo:lively late:YES at:at]; };
    CHECK(!apart(tasteOf(@[]), day) && ![tasteOf(@[]) leansAt:day] && apart(tasteOf(@[]), night) > 0.4 && apart(tasteOf(@[]), night) < 1 && ![tasteOf(@[]) leanTo:calm late:NO at:night] && ![tasteOf(@[]) leanTo:@[@"sound:Pop"] late:YES at:night], "late, calm songs are a little likelier: %.2f", apart(tasteOf(@[]), night));
    // Plays of the last 20 days at `hour`: those with `kept` to their end, the others left after 60 s.
    SGDJTaste *(^after)(NSInteger, NSArray *) = ^(NSInteger hour, NSArray *kept) {
        NSMutableArray<SGDJNote *> *notes = [NSMutableArray array];
        for (int i = 0; i < 40; i++) {
            NSArray *of = i % 2 ? calm : lively;
            SGDJNote *one = played(on(16, hour) - (20 - i / 2) * kDay + i % 2 * 300, i % 2 ? @"c" : @"l", of == kept ? 200 : 60);
            one.traits = of;
            [notes addObject:one];
        }
        return tasteOf(notes);
    };
    SGDJTaste *owl = after(23, lively), *early = after(15, lively), *quiet = after(23, calm);
    CHECK(apart(owl, night) < -0.5, "one whose late plays are lively keeps them: %.2f", apart(owl, night));
    CHECK(apart(early, night) < 0 && apart(early, night) > apart(early, day), "one who likes lively songs by day still gets them late, a little less: %.2f and %.2f", apart(early, day), apart(early, night));
    CHECK(apart(quiet, night) > apart(tasteOf(@[]), night), "and one who wants it calm gets it calmer");
    SGDJTaste *forgotten = after(23, lively);
    [forgotten forget:@"sound:calm" at:night];
    [forgotten forget:@"sound:energetic" at:night];
    CHECK(fabs(apart(forgotten, night) - apart(tasteOf(@[]), night)) < 1e-9, "forgetting a trait forgets its late score");
    SGDJNote *before = played(on(16, 23) - kDay, @"l", 200);
    before.traits = lively;
    [forgotten take:before];
    CHECK(fabs([forgotten leanTo:@[@"sound:energetic"] late:YES at:night] - [tasteOf(@[]) leanTo:@[@"sound:energetic"] late:YES at:night]) < 1e-9, "and a play from before does not bring it back");
    owl.told = SGDJToldAlso(nil, @"sound:energetic", nil, SGDJWordWrong, night);
    CHECK([owl leanTo:@[@"sound:energetic"] late:YES at:night] == 0, "no preference is none at night too");
    owl.told = nil;
    BOOL shown = NO;
    for (NSString *subject in [owl weightsAt:night]) shown |= [subject hasPrefix:@"late:"];
    for (SGDJThought *thought in [owl thoughtsAt:night]) shown |= [thought.subject hasPrefix:@"late:"];
    CHECK(!shown, "the hour's own scores are on no page and weigh no list");
}

// A song of 200 s as Spotify describes it, 70 values a second: `parts` are @[from, to, value], and the rest has no voice.
static double singsAt(NSArray<NSArray *> *parts) {
    NSMutableData *values = [NSMutableData dataWithLength:14000];
    for (NSArray *part in parts) for (int i = [part[0] doubleValue] * 70; i < [part[1] doubleValue] * 70; i++) ((uint8_t *)values.mutableBytes)[i] = [part[2] intValue];
    float rate = 22050;
    SGPBField *samples = [SGPBField new];
    samples.number = 1; samples.wire = 5; samples.payload = [NSData dataWithBytes:&rate length:4];
    return SGDJLateSinging(SGPBParse(SGPBSerialize(@[samples, SGPBVarint(4, 315), SGPBBytes(5, values)])));
}
static void singing(void) {
    printf("Where a song sings:\n");
    CHECK(fabs(singsAt(@[@[@30, @90, @90]]) - 30) < 0.1, "after 30 s without a voice");
    CHECK(!singsAt(@[@[@12, @90, @90]]), "an intro under 15 s is short");
    CHECK(!singsAt(@[]) && !SGDJLateSinging(@[]), "nothing sung, or no data");
    CHECK(!singsAt(@[@[@70, @190, @90]]), "a song that sings after a minute starts at its beginning");
    CHECK(!singsAt(@[@[@8, @8.3, @30], @[@30, @90, @90]]), "and so does one with something faint in what would be left out");
    CHECK(singsAt(@[@[@26, @26.3, @30], @[@30, @90, @90]]) > 29, "which can be in the seconds that stay");
    CHECK(!singsAt(@[@[@20, @21, @90], @[@50, @90, @90]]), "a shout is not the singing");
    CHECK(!singsAt(@[@[@30, @90, @120]]), "values that are none of these");
}

// What was written down of the song "x", as {letter, day, end, kind}.
static SGDJTaste *found(NSArray<NSArray *> *lines) {
    NSMutableArray *notes = [NSMutableArray array];
    for (NSArray *line in lines) {
        SGDJNote *one = note([line[0] characterAtIndex:0], kStart + [line[1] doubleValue] * 86400, @"a");
        one.song = @"spotify:track:x";
        one.end = [line[2] integerValue];
        one.kind = [line[3] integerValue];
        [notes addObject:one];
    }
    return tasteOf(notes);
}
static NSString *dueOn(SGDJTaste *taste) {
    NSMutableArray *days = [NSMutableArray array];
    for (int day = 0; day < 200; day++) if ([taste findsDueAt:kStart + day * 86400 + 60].count != [taste findsDueAt:kStart + (day - 1) * 86400 + 60].count) [days addObject:@(day)];
    return [days componentsJoinedByString:@"-"];
}
static void finds(void) {
    printf("Good finds:\n");
    NSArray *new = @[@"p", @0, @(SGDJEndFinished), @(SGDJKindNew)], *back = @[@"p", @6, @(SGDJEndFinished), @(SGDJKindFamiliar)], *again = @[@"p", @21, @(SGDJEndFinished), @(SGDJKindFamiliar)];
    CHECK([dueOn(found(@[new])) isEqualToString:@"5-60"], "a new song that was heard to its end comes back after 5 days, but not after 60: %s", dueOn(found(@[new])).UTF8String);
    CHECK([dueOn(found(@[new, back])) isEqualToString:@"20-66"], "once more, 14 days after that: %s", dueOn(found(@[new, back])).UTF8String);
    CHECK(!dueOn(found(@[new, back, again])).length && !found(@[new, back, again]).finds.count, "and no third time");
    BOOL ends = YES;
    for (NSArray *line in @[@[@"p", @6, @(SGDJEndSkipped), @(SGDJKindFamiliar)], @[@"p", @6, @(SGDJEndSearched), @(SGDJKindMix)], @[@"l", @1, @0, @-1], @[@"h", @1, @0, @-1], @[@"a", @1, @0, @-1], @[@"o", @1, @0, @-1], @[@"o", @1, @1, @-1], @[@"q", @1, @0, @-1]])
        ends &= !found(@[new, line]).finds.count && !found(@[new, line, @[@"p", @8, @0, @(SGDJKindNew)]]).finds.count;
    CHECK(ends, "one skip ends it, and so does a like, a playlist, hiding it, or the listener playing or queueing it, for good");
    CHECK(found(@[new, @[@"p", @6, @(SGDJEndOther), @(SGDJKindFamiliar)]]).finds.count == 1, "other music in the middle of it does not");
    BOOL none = YES;
    for (NSArray *line in @[@[@"p", @0, @(SGDJEndSkipped), @(SGDJKindNew)], @[@"p", @0, @(SGDJEndOther), @(SGDJKindNew)], @[@"p", @0, @0, @(SGDJKindFamiliar)], @[@"p", @0, @0, @(SGDJKindNow)], @[@"p", @0, @0, @-1], @[@"o", @0, @0, @-1], @[@"l", @0, @0, @-1]]) none &= !found(@[line]).finds.count && !found(@[line, @[@"p", @1, @0, @(SGDJKindNew)]]).finds.count;
    CHECK(none, "a song that was skipped, left or known the first time is none, then or later");
    SGDJNote *asked = played(kStart, @"a", 200), *asleep = played(kStart, @"b", 200);
    asked.asked = YES;
    asleep.alone = 3;
    CHECK(!tasteOf(@[asked, asleep]).finds.count, "nor one that was asked for, or that played to an empty room");
    SGDJNote *opens = played(kStart, @"a", 200), *searched = played(kStart, @"b", 200);
    opens.kind = SGDJKindRadio;
    opens.source = SGDJStation(opens.song);
    searched.source = SGDJTasters;
    CHECK(!tasteOf(@[opens, searched]).finds.count, "nor the known song that its own radio starts with, or one of a search");
    SGDJNote *request = played(kStart + 6 * 86400, @"a", 200), *before = played(kStart, @"a", 200);
    request.song = before.song;
    request.asked = YES;
    CHECK(tasteOf(@[before]).finds.count == 1 && !tasteOf(@[before, request]).finds.count, "and asking for one ends it");
    // Three new ones a day for 40 days, and one that came back 15 days ago.
    NSMutableArray *many = [NSMutableArray array];
    for (int one = 0; one < 120; one++) [many addObject:played(kStart + one * 28800, @"m", 200)];
    SGDJNote *second = played(kStart + 25 * 86400, @"m", 200);
    second.song = [many[3] song];
    second.kind = -1;
    [many addObject:second];
    NSArray<NSString *> *due = [tasteOf(many) findsDueAt:kStart + 40 * 86400];
    CHECK(due.count > 100 && [due[0] isEqualToString:second.song], "one that came back once goes before %lu others", (unsigned long)due.count - 1);
    CHECK([due[1] isEqualToString:[many[105] song]], "then the newest of them, which played 5 days ago, not the one that is nearly given up");
}

// The X on a song of the DJ's is written down as a hidden song, and so is Spotify's own.
static void refused(void) {
    printf("Refused songs:\n");
    NSString *folder = SGDJLearningFolder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSArray *traits = @[@"sound:calm", @"sound:slow", @"sound:sad", @"sound:Jazz"];
    SGDJNote *x = note(SGDJNoteHidden, kStart, @"x"), *skip = played(kStart, @"x", 60), *less = nil;
    x.title = @"Paper\tMoon";
    x.traits = skip.traits = traits;
    skip.source = nil; skip.kind = -1;
    less = [SGDJNote noteOf:[x.line stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];
    CHECK([less.title isEqualToString:@"Paper Moon"] && [less.traits isEqual:traits] && !skip.title, "its title is written down for the page");
    double by = [tasteOf(@[x]) drawTo:artist(@"x") at:kStart], bySkip = [tasteOf(@[skip]) drawTo:artist(@"x") at:kStart];
    double sound = [tasteOf(@[x]) leanTo:traits late:NO at:kStart], soundSkip = [tasteOf(@[skip]) leanTo:traits late:NO at:kStart];
    printf("      the artist's radio: %.2f times as likely, %.2f after a skip; its traits: %.2f, %.2f after a skip\n", by, bySkip, sound, soundSkip);
    CHECK(by < bySkip && bySkip < 1 && sound < soundSkip && soundSkip < 0, "it says more against the artist and the traits than a skip");
    SGDJTaste *once = tasteOf(@[x]), *never_ = tasteOf(@[]);
    never_.told = SGDJToldAlso(nil, artist(@"x"), @"x", SGDJWordLess, kStart);
    CHECK(![once leavesOut:artist(@"x") at:kStart random:always] && !once.neverPlaysAny && by > 1.5 * [never_ drawTo:artist(@"x") at:kStart], "and far less than leaving the artist out, who still plays");
    SGDJNote *twin = note(SGDJNoteHidden, kStart, @"x");
    twin.traits = traits;
    CHECK([tasteOf(@[x, twin]) drawTo:artist(@"x") at:kStart] == by, "the same song refused twice counts once");

    sLearns = YES;
    signs(@"xone", YES);
    SGDJLearn(note(SGDJNoteLiked, kStart - 2, @"x"));
    SGDJLearn(played(kStart - 1, @"x", 200));
    double was = drawn(@"x");
    NSString *path = [folder stringByAppendingPathComponent:@"DJ-xone.tsv"];
    [SGDJNotebook flush];
    NSString *before = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    SGDJLearn(x);
    CHECK(SGDJTasteNow().hidden.count == 1 && [SGDJTasteNow().hiddenNotes[0].title length] && drawn(@"x") < was, "a refused song is known at once");
    SGDJSource *source = [SGDJSource source:@"spotify:playlist:p" kind:SGDJKindMix];
    BOOL came = NO;
    for (int i = 0; i < 50; i++) {
        source.tracks = @[@"spotify:track:1", x.song, @"spotify:track:2"];
        came |= [SGDJPickSongs(source, SGDJTasteNow().hidden, 3, ^{ return (double)arc4random_uniform(1000) / 1000; }) containsObject:x.song];
    }
    CHECK(!came, "and the DJ does not pick it");
    SGDJChoice *choice = [SGDJChoice new];
    choice.heard = SGDJHeardSong;
    choice.first = x.song;
    SGDJSource *request = [SGDJSource source:SGDJRequested kind:SGDJKindNow];
    request.tracks = @[@"spotify:track:1", @"spotify:track:2"];   // playRequest leaves hidden ones out
    request.first = x.song;
    CHECK([SGDJPickAsked(request, @[], NSSet.set, 10)[0] isEqualToString:x.song] && [SGDJSongsToQueue(choice, @[], @[]) isEqual:@[x.song]], "but plays or queues it when it is asked for by name");

    signs(@"xtwo", YES);
    CHECK(!SGDJTasteNow().hidden.count && drawn(@"x") == 1, "another account knows nothing of it");
    signs(@"xone", YES);
    CHECK(SGDJTasteNow().hidden.count == 1 && drawn(@"x") < was, "and it is still refused after a relaunch");

    __block BOOL done = NO;
    SGDJTakeBack(@"spotify:track:other", nil);
    SGDJTakeBack(x.song, ^{ done = YES; });
    SGDJLearn(note(SGDJNoteLiked, kStart + 1, @"y"));   // while the file is read again
    for (int i = 0; i < 200 && !done; i++) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    [SGDJNotebook flush];
    NSString *after = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    id out = nil;
    [[NSURL fileURLWithPath:path] getResourceValue:&out forKey:NSURLIsExcludedFromBackupKey error:nil];
    CHECK(done && !SGDJTasteNow().hidden.count && drawn(@"x") == was && drawn(@"y") > 1 && [after hasPrefix:before] && ![after containsString:x.song] && [out boolValue], "undone, nothing of it is left, and what came meanwhile is");
    done = NO;
    SGDJLearn(note(SGDJNoteLiked, NSDate.date.timeIntervalSince1970 - 10, @"z"));
    SGDJLearn(x);
    SGDJTakeBack(x.song, ^{ done = YES; });
    SGDJForget(artist(@"z"));
    for (int i = 0; i < 200 && !done; i++) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    CHECK(done && drawn(@"z") == 1 && drawn(@"y") > 1, "an artist forgotten while one is taken back stays forgotten");
    done = NO;
    SGDJLearn(x);
    SGDJTakeBack(x.song, ^{ done = YES; });
    SGDJForgetAll();
    for (int i = 0; i < 200 && !done; i++) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    CHECK(done && drawn(@"x") == 1 && !SGDJTasteNow().hidden.count, "everything forgotten while one is taken back stays forgotten");

    NSMutableDictionary *kept = [NSMutableDictionary dictionaryWithDictionary:sStored];
    CHECK(SGDJLearnsNow(), "it learns");
    double now = NSDate.date.timeIntervalSince1970;
    SGDJKeep(@{@"nights": SGDJNightBegins(nil, now, NSTimeZone.localTimeZone)});
    CHECK(!SGDJLearnsNow(), "but nothing with Not me tonight on");
    sStored = kept;
    sLearns = NO;
    CHECK(!SGDJLearnsNow(), "nor with the switch off");
    sLearns = YES;
    [SGDJNotebook flush];
    [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

int DJLearnChecks(void) {
    sZone = [NSTimeZone timeZoneWithName:@"UTC"];
    history();
    ends();
    habits();
    kinds();
    told();
    saves();
    unlike();
    accounts();
    refused();
    sounds();
    moment();
    singing();
    finds();
    return sFailed;
}
