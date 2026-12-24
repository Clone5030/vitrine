// The plays from other devices (SGOtherPlays.m): the reply read, each rule on a list written out here, and what ordinary
// listening on two devices comes to, made up from fixed random numbers. main.m runs it.
#import <Foundation/Foundation.h>
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/ListeningStats/SGOtherPlays.h"
#import "Shared/ListeningStats/SGPlayLog.h"

extern int failures;
#define CHECK(cond, ...) do { if (cond) printf("ok    "); else { printf("FAIL  "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static SGPBField *message(uint32_t number, NSArray<SGPBField *> *fields) {
    return SGPBBytes(number, SGPBSerialize(fields));
}

static SGPBField *item(NSString *uri, int64_t ms, NSArray<NSString *> *keys) {
    NSMutableArray<SGPBField *> *attributes = [NSMutableArray arrayWithObject:SGPBVarint(2, ms)];
    for (NSString *key in keys) [attributes addObject:message(11, @[SGPBString(1, key), SGPBString(2, @"")])];
    [attributes addObject:SGPBBytes(12, [NSData dataWithBytes:"abcd" length:4])];
    return message(3, @[SGPBString(1, uri), message(2, attributes)]);
}

static NSString *track(NSString *name) {
    return [@"spotify:track:" stringByAppendingString:name];
}

static SGListedPlay *listed(int64_t at, NSString *name) {
    SGListedPlay *play = [SGListedPlay new];
    play.at = at;
    play.uri = [name hasPrefix:@"spotify:"] ? name : track(name);
    return play;
}

static SGSongName *song(NSString *title, int64_t seconds) {
    SGSongName *name = [SGSongName new];
    name.title = title;
    name.artist = @"Artist";
    name.album = @"Album";
    name.ms = seconds * 1000;
    return name;
}

static SGPlay *own(int64_t end, int64_t seconds, NSString *name) {
    SGPlay *play = [SGPlay new];
    play.end = end;
    play.ms = seconds * 1000;
    play.uri = name.length ? track(name) : @"";
    play.title = name;
    play.artist = @"Artist";
    play.album = @"Album";
    return play;
}

static NSString *path(void) {
    return @"build/others.tsv";   // build.sh starts it in its own folder
}

// 200 s songs A to F, one after the other from 1000 on: A ends at 1200, B at 1400...
static SGOtherPlays *six(void) {
    [NSFileManager.defaultManager removeItemAtPath:path() error:nil];
    SGOtherPlays *others = [[SGOtherPlays alloc] initWithPath:path()];
    NSMutableArray *list = [NSMutableArray arrayWithObject:listed(100000, @"First")];
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    int64_t at = 100000;
    for (NSString *name in @[@"A", @"B", @"C", @"D", @"E", @"F"]) {
        [list addObject:listed(at += 200, name)];
        names[track(name)] = song(name, 200);
    }
    [others take:list];
    [others name:names];
    return others;
}

static NSString *namesOf(NSArray<SGPlay *> *plays) {
    return [[plays valueForKey:@"title"] componentsJoinedByString:@""];
}

static void checkReply(void) {
    NSArray *music = @[@"group_id_1", @"recent_type_played", @"content_type_music"];
    NSData *reply = SGPBSerialize(@[SGPBVarint(2, 6), message(5, @[SGPBVarint(1, 0), SGPBVarint(2, 0),
        item(@"spotify:album:x", 1700000300999, @[@"group_id_0", @"children_group_id", @"recent_type_played"]),
        item(track(@"b"), 1700000300999, music), item(track(@"a"), 1700000100000, music),
        item(@"spotify:episode:e", 1700000200000, @[@"group_id_0", @"recent_type_played", @"content_type_podcasts"]),
        item(track(@"saved"), 1700000400000, @[@"recent_type_saved"]), item(track(@"never"), 0, music),
        item(track(@"seconds"), 1700000400, music), item(track(@"far"), 95617584000000, music), item(@"spotify:track:a\nerased\t2000000000", 1700000400000, music)])]);
    NSArray<SGListedPlay *> *list = SGListedPlaysIn(reply);
    CHECK(list.count == 3 && list[0].at == 1700000300 && [list[0].uri isEqualToString:track(@"b")] && [list[2].uri isEqualToString:@"spotify:episode:e"],
          "the reply's songs and episodes are read, not albums, what was saved, or a row with an impossible time or address: %lu", (unsigned long)list.count);
    CHECK(!SGListedPlaysIn(nil) && !SGListedPlaysIn([NSData data]) && !SGListedPlaysIn([@"<html>busy</html>" dataUsingEncoding:NSUTF8StringEncoding])
              && !SGListedPlaysIn([reply subdataWithRange:NSMakeRange(0, reply.length - 9)]) && !SGListedPlaysIn(SGPBSerialize(@[SGPBVarint(2, 0)])),
          "no reply, an odd one, one cut short and an empty list are no list");

    NSArray *trackFields = @[SGPBString(2, @"Name"), message(3, @[SGPBString(2, @"Record")]), message(4, @[SGPBString(2, @"Singer")]),
                             message(4, @[SGPBString(2, @"Guest")]), SGPBVarint(7, 201500 << 1)];
    NSData *names = SGPBSerialize(@[message(2, @[SGPBVarint(2, 10), message(3, @[message(1, @[SGPBVarint(1, 200)]), SGPBString(2, track(@"a")),
                                                                               message(3, @[SGPBBytes(2, SGPBSerialize(trackFields))])])])]);
    SGSongName *name = SGSongNamesIn(names)[track(@"a")];
    CHECK([name.title isEqualToString:@"Name"] && [name.artist isEqualToString:@"Singer"] && [name.album isEqualToString:@"Record"] && name.ms == 201500,
          "a song's name, artist, album and length are read");
}

static void checkRules(void) {
    NSArray<SGPlay *> *plays = [six() playsBeside:@[]];
    BOOL whole = YES;
    for (SGPlay *play in plays) whole = whole && play.ms == 200000;
    CHECK([namesOf(plays) isEqualToString:@"ABCDEF"] && whole && plays[0].end == 100200, "songs one after the other are heard whole");

    SGOtherPlays *others = six();
    CHECK(others.unnamed.count == 1, "only the song with no name is asked for");
    [others take:@[listed(101210, @"Skipped"), listed(101310, @"E"), listed(105000, @"D"), listed(105250, @"spotify:episode:x"), listed(105450, @"C")]];
    CHECK(others.unnamed.count == 1, "a song left within 30 s needs no name");
    plays = [others playsBeside:@[]];
    CHECK(plays.count == 9 && plays[6].ms == 0 && plays[6].end == 101310, "a song left early, or paused, is a play with no time, a skipped one is no play");
    CHECK(plays[7].ms == 0 && plays[7].end == 101510, "a song with a break in it counts with no time, on the day it was begun");
    CHECK([plays[8].title isEqualToString:@"C"] && plays[8].ms == 200000, "a song after an episode has its own time");

    // B counted here; C left here after 20 s and a pause; D with a pause; E under another address; F by title alone.
    others = six();
    [others leftAt:100600];
    CHECK([namesOf([others playsBeside:@[own(100401, 200, @"B"), own(100650, 50, @"D"), own(101000, 200, @"Other"), own(101240, 200, @"F")]]) isEqualToString:@"A"],
          "songs of this phone are not counted again: %s", namesOf([others playsBeside:@[own(100401, 200, @"B"), own(100650, 50, @"D"), own(101000, 200, @"Other"), own(101240, 200, @"F")]]).UTF8String);
    SGPlay *untitled = own(100210, 200, @"a");
    untitled.uri = @"";
    CHECK([namesOf([six() playsBeside:@[untitled]]) isEqualToString:@"BCDEF"], "a play with no address is known by its title");
    CHECK([namesOf([six() playsBeside:@[own(100200 - 7200, 200, @"A")]]) isEqualToString:@"ABCDEF"], "the same song two hours before is another play");

    CHECK([namesOf([six() playsBeside:@[own(100330, 200, @"A")]]) isEqualToString:@"BCDEF"], "nor one the log saw in the middle, on another device, and let run on");

    SGPlay *from = own(100400, 200, @"B"), *to = own(100800, 200, @"Else");
    from.fromSpotify = to.fromSpotify = YES;
    CHECK([namesOf([six() playsBeside:@[from, to]]) isEqualToString:@"AEF"], "nothing between the first and last play of an export");

    others = six();
    SGOtherPlays *again = [[SGOtherPlays alloc] initWithPath:path()];
    NSUInteger more = [again take:@[listed(100200, @"A"), listed(101200, @"F")]];
    CHECK(more == 0 && [namesOf([again playsBeside:@[]]) isEqualToString:@"ABCDEF"],
          "the file is read back, the same list again adds nothing, and songs the list let go of stay");
    [again leftAt:100200];
    [again forget];
    CHECK([namesOf([again playsBeside:@[]]) isEqualToString:@"BCDEF"], "the moments this phone went on are kept too");
    [again eraseAt:100900];
    [again take:@[listed(100800, @"D"), listed(101000, @"E"), listed(101200, @"F")]];
    [again name:@{track(@"D"): song(@"D", 200), track(@"E"): song(@"E", 200), track(@"F"): song(@"F", 200)}];
    [again forget];
    CHECK([namesOf([again playsBeside:@[]]) isEqualToString:@"EF"], "what was erased does not come back with the list");
    [again eraseAt:200000];
    [again name:@{track(@"E"): song(@"E", 200)}];
    NSString *kept = [NSString stringWithContentsOfFile:path() encoding:NSUTF8StringEncoding error:nil];
    CHECK([kept isEqualToString:@"erased\t200000\n"], "nor does a name that comes in after the erase");

    others = six();
    [others recording:NO at:100500];
    [others recording:YES at:100900];
    [others recording:NO at:101100];
    [others forget];
    CHECK([namesOf([others playsBeside:@[]]) isEqualToString:@"ABE"], "nothing counts from while Record plays was off");
    others = [[SGOtherPlays alloc] initWithPath:path()];
    [others eraseAt:0];
    [others recording:NO at:100500];
    [others recording:YES at:100900];
    [others take:@[listed(100800, @"D"), listed(101100, @"E")]];
    CHECK([others.unnamed isEqualToArray:@[track(@"E")]], "nor is a name asked for from then");
}

static void checkLog(void) {
    NSString *file = @"build/others-log.tsv";
    [NSFileManager.defaultManager removeItemAtPath:file error:nil];
    SGPlayLog *log = [[SGPlayLog alloc] initWithPath:file];
    log.others = six();
    __block BOOL on = YES;
    log.countsOthers = ^{ return on; };
    [log record:own(100200, 200, @"A")];
    __block NSUInteger counted = 0, exported = 0;
    [log withPlays:^(NSArray<SGPlay *> *plays) { counted = plays.count; }];
    [log flush];
    CHECK(counted == 6, "the log adds the plays of other devices to its own: %lu", (unsigned long)counted);
    [log record:own(100400, 200, @"B")];
    [log withPlays:^(NSArray<SGPlay *> *plays) { counted = plays.count; }];
    [log flush];
    CHECK(counted == 6, "one it counts itself takes the other's place: %lu", (unsigned long)counted);
    on = NO;
    [log withPlays:^(NSArray<SGPlay *> *plays) { counted = plays.count; }];
    __block BOOL done = NO;
    [log read:^(NSArray<SGPlay *> *plays) { exported = plays.count; done = YES; }];
    while (!done) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    CHECK(counted == 2 && exported == 2, "with the switch off only its own count, and the export has only those: %lu, %lu", (unsigned long)counted, (unsigned long)exported);
}

#pragma mark - ordinary listening

static double chance(void) { return drand48(); }
static double between(double from, double to) { return from + (to - from) * drand48(); }

typedef struct { double skips, pauses, repeats; BOOL marks; } Habits;

// Ninety days of one to four sittings a day, half of them on this phone, of 3 to 25 songs each. Some songs are skipped at any
// point, some have a pause of three minutes on average, and most sittings end within a song. The list has a song once in a
// sitting, at its last time, and a second off here and there, as measured on Spotify's.
static void listen(const char *name, Habits habits, BOOL held) {
    srand48(526);
    [NSFileManager.defaultManager removeItemAtPath:path() error:nil];
    SGOtherPlays *others = [[SGOtherPlays alloc] initWithPath:path()];
    double lengths[400];
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    for (int i = 0; i < 400; i++) {
        lengths[i] = floor(between(120, 300));
        NSString *title = [NSString stringWithFormat:@"s%d", i];
        names[track(title)] = song(title, lengths[i]);
    }
    NSMutableArray<SGListedPlay *> *list = [NSMutableArray array];
    NSMutableArray<SGPlay *> *log = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *truth = [NSMutableDictionary dictionary];   // the other device's plays, by title and moment
    NSUInteger all = 0;
    double seconds = 0, t = 1700000000;
    for (int day = 0; day < 90; day++) {
        t = MAX(t, 1700000000 + day * 86400 + between(7, 10) * 3600);
        for (int sitting = 1 + (int)(chance() * 4); sitting > 0; sitting--) {
            BOOL here = chance() < 0.5;
            NSMutableDictionary<NSString *, SGListedPlay *> *group = [NSMutableDictionary dictionary];
            int songs = 3 + (int)(chance() * 23), last = -1, first = (int)(chance() * 370);
            for (int i = 0; i < songs; i++) {
                int which = last >= 0 && chance() < habits.repeats ? first + (int)(chance() * i) : first + i;
                last = which;
                NSString *title = [NSString stringWithFormat:@"s%d", which];
                double heard = chance() < habits.skips ? between(3, lengths[which]) : lengths[which];
                double rest = chance() < habits.pauses ? -180 * log1p(-chance()) : 0;
                if (i == songs - 1) {
                    if (chance() < 0.8) heard = between(5, lengths[which]);
                    rest = between(20 * 60, 5 * 3600);
                }
                double stopped = t + heard;
                t = stopped + rest;
                SGListedPlay *entry = listed((int64_t)(t + between(-1, 1)), title);
                group[title] = entry;
                if (here && habits.marks) [others leftAt:(int64_t)t];
                if (heard < 30) continue;
                if (here) {
                    [log addObject:own((int64_t)stopped, (int64_t)heard, title)];
                } else {
                    all++;
                    seconds += heard;
                    truth[[NSString stringWithFormat:@"%@ %lld", title, entry.at]] = @(heard);
                }
            }
            [list addObjectsFromArray:group.allValues];
        }
    }
    [others take:list];
    [others name:names];
    // What a play counted from the list is, looked up by its entry: the play's own end can be before it.
    NSUInteger timed = 0, right = 0, wrong = 0, untimed = 0, strangers = 0;
    double said = 0;
    for (SGPlay *play in [others playsBeside:log]) {
        NSNumber *heard = nil;
        for (SGListedPlay *entry in list) {
            if (![entry.uri isEqualToString:play.uri] || entry.at < play.end || entry.at > play.end + 6 * 86400) continue;
            if (play.ms && entry.at != play.end) continue;
            heard = truth[[NSString stringWithFormat:@"%@ %lld", play.title, entry.at]];
            if (heard) break;
        }
        said += play.ms / 1000.0;
        if (!heard) strangers++;
        if (!play.ms) untimed++;
        else {
            timed++;
            double off = heard ? fabs(play.ms / 1000.0 - heard.doubleValue) : INFINITY;
            if (off <= 5) right++;
            else if (off > 30) wrong++;
        }
    }
    NSUInteger found = timed + untimed;
    printf("      %s: of %lu plays on the other device %lu counted (%lu no play of it), %lu with a time, of those %.1f%% within 5 s, %.1f%% off by more than 30 s; %.0f of %.0f hours\n",
           name, (unsigned long)all, (unsigned long)found, (unsigned long)strangers, (unsigned long)timed, 100.0 * right / timed, 100.0 * wrong / timed, said / 3600, seconds / 3600);
    if (held) {
        CHECK(right >= timed * 0.95 && said <= seconds, "%s: 95 of 100 times shown are within 5 s, and the hours are too few rather than too many", name);
        CHECK(found <= all && found >= all * 0.8 && strangers <= found / 50, "%s: no more plays than there were, and at most 2 of 100 are none of the other device's", name);
    }
}

void checkOthers(void) {
    checkReply();
    checkRules();
    checkLog();
    listen("few pauses", (Habits){.2, .03, .03, YES}, YES);
    listen("ordinary listening", (Habits){.25, .08, .05, YES}, YES);
    listen("ordinary, plays from before the switch", (Habits){.25, .08, .05, NO}, NO);
    listen("many pauses, skips and repeats", (Habits){.35, .2, .15, YES}, NO);
}
