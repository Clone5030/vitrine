// Runs SGPlayLog.m on the Mac against synthetic export files, loose and zipped, and checks what the stats
// page would read out. Exits non-zero when a check fails.
//
//     ./build.sh
#import <Foundation/Foundation.h>
#import "Shared/ListeningStats/SGPlayLog.h"
#import "Shared/ListeningStats/SGStats.h"
#import "Shared/ListeningStats/SGTimes.h"

int failures = 0;
void checkOthers(void);   // others.m
static void checkRecent(void);
#define CHECK(cond, ...) do { if (cond) printf("ok    "); else { printf("FAIL  "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static NSData *json(id object) {
    return [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
}

static NSString *stamp(int64_t t, BOOL extended) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = extended ? @"yyyy-MM-dd'T'HH:mm:ss'Z'" : @"yyyy-MM-dd HH:mm";
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}

static NSDictionary *extendedRow(int64_t end, int64_t ms, NSString *title, NSString *artist, NSString *album) {
    return @{@"ts": stamp(end, YES), @"platform": @"ios", @"ms_played": @(ms), @"conn_country": @"CZ",
             @"master_metadata_track_name": title ?: (id)NSNull.null, @"master_metadata_album_artist_name": artist ?: (id)NSNull.null,
             @"master_metadata_album_album_name": album ?: (id)NSNull.null,
             @"spotify_track_uri": title ? [@"spotify:track:" stringByAppendingString:title] : (id)NSNull.null,
             @"episode_name": NSNull.null, @"spotify_episode_uri": NSNull.null, @"reason_end": @"trackdone"};
}

static NSDictionary *basicRow(int64_t end, int64_t ms, NSString *title, NSString *artist) {
    return @{@"endTime": stamp(end, NO), @"artistName": artist, @"trackName": title, @"msPlayed": @(ms)};
}

static SGPlay *play(int64_t end, int64_t ms, NSString *title, NSString *artist, NSString *album) {
    SGPlay *p = [SGPlay new];
    p.end = end; p.ms = ms; p.title = title; p.artist = artist; p.album = album ?: @""; p.uri = @"";
    return p;
}

static void zip(NSString *dir, NSString *out, NSArray<NSString *> *names, BOOL stored) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/zip"];
    task.currentDirectoryURL = [NSURL fileURLWithPath:dir];
    NSMutableArray *args = [NSMutableArray arrayWithObjects:@"-q", stored ? @"-0" : @"-9", out, nil];
    [args addObjectsFromArray:names];
    task.arguments = args;
    [task launchAndReturnError:nil];
    [task waitUntilExit];
}

static double since(NSDate *start) {
    return -start.timeIntervalSinceNow * 1000;
}

// The log's plays, waited for as the tweak never does.
static NSArray<SGPlay *> *playsOf(SGPlayLog *log) {
    __block NSArray<SGPlay *> *all;
    [log withPlays:^(NSArray<SGPlay *> *plays) { all = [plays copy]; }];
    [log flush];
    return all;
}

// Runs the main queue until `done`, `meanwhile` between its turns.
static void waitFor(BOOL *done, void (^meanwhile)(void)) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:60];
    while (!*done) {
        if (limit.timeIntervalSinceNow < 0) { puts("FAIL: not done in 60 s"); exit(1); }
        if (meanwhile) meanwhile();
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.002, true);
    }
}

static NSUInteger mergedFiles(SGPlayLog *log, NSArray<NSArray<SGPlay *> *> *files) {
    __block NSUInteger count = 0;
    __block BOOL done = NO;
    [log merge:files then:^(NSUInteger added) { count = added; done = YES; }];
    waitFor(&done, nil);
    return count;
}

static NSUInteger merged(SGPlayLog *log, NSArray<SGPlay *> *plays) {
    return mergedFiles(log, @[plays]);
}

// Song R by Artist R, 40 s a time: each row's end in seconds, in one of Spotify's files.
static NSArray<SGPlay *> *quick(BOOL extended, NSArray<NSNumber *> *ends) {
    NSMutableArray *rows = [NSMutableArray array];
    for (NSNumber *end in ends) [rows addObject:extended ? extendedRow(end.longLongValue, 40000, @"Song R", @"Artist R", @"Album R")
                                                         : basicRow(end.longLongValue, 40000, @"Song R", @"Artist R")];
    return SGPlaysFromExport(json(rows));
}

// The same song as the recorder writes it down: a second or so off in what was heard.
static SGPlay *heard(int64_t end) {
    SGPlay *p = play(end, 41300, @"Song R", @"Artist R", @"Album R");
    p.uri = @"spotify:track:Song R";
    return p;
}

static SGPlayLog *freshLog(NSString *dir) {
    static int number;
    return [[SGPlayLog alloc] initWithPath:[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"quick-%d.tsv", number++]]];
}

// Whether the log, both as it is kept and as its file reads back, has `count` plays and each of `recorded` once.
static BOOL hasOnce(SGPlayLog *log, NSString *path, NSUInteger count, NSArray<SGPlay *> *recorded) {
    for (NSArray<SGPlay *> *plays in @[playsOf(log), playsOf([[SGPlayLog alloc] initWithPath:path])]) {
        NSCountedSet *titles = [NSCountedSet set];
        for (SGPlay *p in plays) [titles addObject:p.title];
        if (plays.count != count) { printf("      %lu plays, not %lu\n", (unsigned long)plays.count, (unsigned long)count); return NO; }
        for (SGPlay *p in recorded) if ([titles countForObject:p.title] != 1) return NO;
    }
    return YES;
}

static NSString *row(NSArray<NSNumber *> *numbers) { return [numbers componentsJoinedByString:@" "]; }

static SGStatEntry *named(NSArray<SGStatEntry *> *entries, NSString *name) {
    for (SGStatEntry *entry in entries) if ([entry.name isEqualToString:name]) return entry;
    return nil;
}

// The list of the last `length` days to the second, most played first (0: all time).
static SGStats *over(NSArray<SGPlay *> *plays, int64_t length, int64_t now, NSUInteger top) {
    return SGStatsOver(plays, length, (SGSpan){length ? now - length * 86400 : INT64_MIN, INT64_MAX}, now, top, NO);
}

// The places on the days before now. Whatever day a list is of, its places have to be the ones the page showed that day,
// so each of them is asked again of the plays there were by then.
static void checkPlaces(int64_t now, int64_t day) {
    NSMutableArray<SGPlay *> *plays = [NSMutableArray array];
    void (^heard)(NSString *, double, int) = ^(NSString *title, double ago, int times) {
        for (int i = 0; i < times; i++) [plays addObject:play(now - (int64_t)(ago * day) - i * 300, 200000 + ago, title, [title stringByAppendingString:@"'s"], @"Album")];
    };
    // Steady leads until Riser passes it; Faller was on top a week ago; Newcomer had no plays then.
    heard(@"Old", 100, 1);
    heard(@"Faller", 10.5, 9);
    for (int d = 0; d < 14; d++) heard(@"Steady", d + 0.5, 1);
    heard(@"Riser", 8.5, 2); heard(@"Riser", 2.5, 8);
    heard(@"Newcomer", 1.5, 3);
    SGStats *week = over(plays, 7, now, 25);
    CHECK(week.days.count == 8 && week.days[0].longLongValue == now - 7 * day && week.days.lastObject.longLongValue == now, "places: a week has its 8 days: %lu", (unsigned long)week.days.count);
    CHECK([row(named(week.tracks, @"Riser").places) isEqualToString:@"3 3 3 3 2 1 1 1"], "places: a song on the way up: %s", row(named(week.tracks, @"Riser").places).UTF8String);
    CHECK([row(named(week.tracks, @"Newcomer").places) isEqualToString:@"0 0 0 0 0 0 3 3"], "places: a song new this week has none before its first play: %s", row(named(week.tracks, @"Newcomer").places).UTF8String);
    CHECK([row(named(week.tracks, @"Steady").valuesThen) isEqualToString:@"7 7 7 7 7 7 7 7"], "places: with the plays of each day's list: %s", row(named(week.tracks, @"Steady").valuesThen).UTF8String);
    CHECK(!named(week.tracks, @"Faller"), "places: a song not played this week is not in this week's list");

    // Two years of plays, unordered as an import leaves them, against the page as it was on each of the days.
    [plays removeAllObjects];
    srand(7);
    for (int i = 0; i < 6000; i++) {
        double ago = (rand() % 730000) / 1000.0;
        NSString *title = [NSString stringWithFormat:@"T%d", (int)(pow(rand() / (double)RAND_MAX, 2) * 60 + ago / 40)];
        [plays addObject:play(now - (int64_t)(ago * day), 60000 + rand() % 200000, title, [@"A" stringByAppendingString:[title substringToIndex:2]], [@"L" stringByAppendingString:title])];
    }
    NSUInteger wrong = 0, asked = 0;
    for (NSNumber *length in @[@7, @30, @365, @0]) {
        SGStats *stats = over(plays, length.longLongValue, now, 10);
        for (NSUInteger d = 0; d < stats.days.count; d++) {
            int64_t then = stats.days[d].longLongValue;
            NSArray<SGPlay *> *known = [plays filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGPlay *p, id b) { return p.end <= then; }]];
            SGStats *shown = over(known, length.longLongValue, then, 1000);
            for (NSArray *pair in @[@[stats.tracks, shown.tracks], @[stats.artists, shown.artists], @[stats.albums, shown.albums]]) {
                for (SGStatEntry *entry in pair[0]) {
                    SGStatEntry *was = named(pair[1], entry.name);
                    asked++;
                    NSUInteger place = was ? [pair[1] indexOfObject:was] + 1 : 0;
                    if (entry.places.count != stats.days.count || entry.places[d].unsignedIntegerValue != place || entry.valuesThen[d].unsignedIntegerValue != was.plays) wrong++;
                }
            }
        }
        [stats.tracks enumerateObjectsUsingBlock:^(SGStatEntry *entry, NSUInteger i, BOOL *stop) {
            CHECK(entry.places.lastObject.unsignedIntegerValue == i + 1 && entry.valuesThen.lastObject.unsignedIntegerValue == entry.plays, "places: over %s days, today's place is the one in the list (%lu)", length.stringValue.UTF8String, (unsigned long)i + 1);
        }];
    }
    CHECK(asked > 900 && !wrong, "places: each is what the page showed on its day: %lu asked, %lu wrong", (unsigned long)asked, (unsigned long)wrong);

    // Too little history says from which day there is some, and on that day there is.
    for (NSNumber *length in @[@7, @30, @365, @0]) {
        int64_t begun = now - 5 * day, n = length.longLongValue;
        [plays removeAllObjects];
        for (int d = 0; d < 400; d++) [plays addObject:play(begun + d * day / 2, 60000, @"Daily", @"D", @"")];
        NSArray<SGPlay *> *(^by)(int64_t) = ^(int64_t then) {
            return [plays filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGPlay *p, id b) { return p.end <= then; }]];
        };
        SGStats *early = over(by(now), n, now, 5);
        SGStats *eve = over(by(early.daysFrom - 3600), n, early.daysFrom - 3600, 5), *then = over(by(early.daysFrom), n, early.daysFrom, 5);
        CHECK(!early.days && early.daysFrom > now && !eve.days && then.days.count >= 3, "places: over %s days, 5 days of history wait %lld more, and then there are %lu days",
              length.stringValue.UTF8String, (early.daysFrom - now) / day, (unsigned long)then.days.count);
        CHECK(early.tracks.firstObject.plays > 0 && !early.tracks.firstObject.places.count, "places: the list is there meanwhile, without places");
    }
    SGStats *none = over(@[], 7, now, 5);
    CHECK(!none.days && !none.daysFrom && !none.tracks.count, "places: no plays, no days");

    // Back after a year without music: the days before the first new play are not compared with.
    [plays removeAllObjects];
    heard(@"Long ago", 400, 20);
    heard(@"Back", 4.5, 3); heard(@"Back", 0.5, 3);
    SGStats *back = over(plays, 7, now, 5);
    CHECK(back.days.count == 5 && ![back.tracks[0].places containsObject:@0], "places: after a year away they start with the first new play: %lu days", (unsigned long)back.days.count);

    // A clock that was ahead left a play after now: it is in the list, so it is in today's place too.
    [plays addObject:play(now + day, 60000, @"Ahead", @"Clock", @"")];
    back = over(plays, 7, now, 5);
    CHECK([named(back.tracks, @"Ahead").places.lastObject isEqual:@2], "places: a play dated after now counts today");

    // Sorted by time, the places have to follow the time as well.
    [plays removeAllObjects];
    for (int d = 0; d < 20; d++) {
        for (int i = 0; i < 3; i++) [plays addObject:play(now - d * day - i * 300, 60000, @"Short", @"S", @"")];
        if (d < 5) [plays addObject:play(now - d * day - 1000, 900000, @"Long", @"L", @"")];
    }
    SGSpan week7 = {now - 7 * day, INT64_MAX};
    SGStats *byPlays = SGStatsOver(plays, 7, week7, now, 5, NO), *byTime = SGStatsOver(plays, 7, week7, now, 5, YES);
    CHECK([byPlays.tracks[0].name isEqualToString:@"Short"] && [byTime.tracks[0].name isEqualToString:@"Long"], "sort: the most played song is not the one listened to longest");
    CHECK([row(byTime.tracks[0].places) isEqualToString:@"0 0 0 2 1 1 1 1"] && byTime.tracks[0].valuesThen.lastObject.longLongValue == 4500000
          && [byTime.tracks[1].places.lastObject isEqual:@2], "sort: by time, the places and what they stand for are by time: %s", row(byTime.tracks[0].places).UTF8String);
}

static NSCalendar *calendarIn(NSString *zone) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:zone];
    return calendar;
}

static int64_t at(NSCalendar *calendar, NSInteger y, NSInteger mo, NSInteger d, NSInteger h, NSInteger mi) {
    return (int64_t)[calendar dateWithEra:1 year:y month:mo day:d hour:h minute:mi second:0 nanosecond:0].timeIntervalSince1970;
}

static NSString *when(int64_t t, NSCalendar *calendar) {
    if (t == INT64_MIN || t == INT64_MAX) return @"-";
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = calendar.timeZone;
    f.dateFormat = @"yyyy-MM-dd HH:mm";
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}

static int64_t sumOf(NSArray<NSNumber *> *numbers) {
    int64_t sum = 0;
    for (NSNumber *n in numbers) sum += n.longLongValue;
    return sum;
}

static SGPlay *heardAt(int64_t end) { return play(end, 60000, @"S", @"A", @"L"); }

// Which day, hour and weekday a play is on, and what a period is compared with.
static void checkTimes(void) {
    NSCalendar *prague = calendarIn(@"Europe/Prague"), *kathmandu = calendarIn(@"Asia/Kathmandu"), *york = calendarIn(@"America/New_York");
    int64_t now = at(prague, 2026, 12, 24, 15, 30);

    SGSpan today = SGSpanOfPastDays(1, now, prague), week = SGSpanOfPastDays(7, now, prague), all = SGSpanOfPastDays(0, now, prague);
    CHECK([when(today.from, prague) isEqualToString:@"2026-12-24 00:00"] && [when(week.from, prague) isEqualToString:@"2026-12-18 00:00"]
          && all.from == INT64_MIN, "period: today and the past week begin at midnight: %s", when(week.from, prague).UTF8String);
    SGSpan yesterday = SGSpanBefore(today, now, prague), weekBefore = SGSpanBefore(week, now, prague);
    CHECK([when(yesterday.from, prague) isEqualToString:@"2026-12-23 00:00"] && [when(yesterday.to, prague) isEqualToString:@"2026-12-23 15:30"],
          "period: today is compared with yesterday up to the same time: %s", when(yesterday.to, prague).UTF8String);
    CHECK([when(weekBefore.from, prague) isEqualToString:@"2026-12-11 00:00"] && [when(weekBefore.to, prague) isEqualToString:@"2026-12-17 15:30"],
          "period: a week with the 7 days before, cut at the same time");
    SGSpan picked = SGSpanOfDays(at(prague, 2026, 3, 1, 18, 0), at(prague, 2026, 3, 31, 2, 0), prague), pickedBefore = SGSpanBefore(picked, now, prague);
    CHECK([when(picked.from, prague) isEqualToString:@"2026-03-01 00:00"] && [when(picked.to, prague) isEqualToString:@"2026-04-01 00:00"] && SGSpanDays(picked, now, prague) == 31,
          "dates: the last one counts as a whole, and March has 31 days with the clock changed in it");
    CHECK([when(pickedBefore.from, prague) isEqualToString:@"2026-01-29 00:00"] && [when(pickedBefore.to, prague) isEqualToString:@"2026-03-01 00:00"],
          "dates: as many days before them, whole ones: %s", when(pickedBefore.to, prague).UTF8String);
    SGSpan one = SGSpanOfDays(now, now, prague);
    CHECK(SGSpanDays(one, now, prague) == 1 && [when(SGSpanBefore(one, now, prague).to, prague) isEqualToString:@"2026-12-23 15:30"], "dates: today alone is one day, not over yet");

    // The days the clock changes, 25 and 23 hours long: seven days of 86400 s would begin at another hour.
    int64_t autumn = at(prague, 2026, 10, 27, 9, 0), spring = at(prague, 2026, 3, 31, 9, 0);
    CHECK([when(SGSpanOfPastDays(7, autumn, prague).from, prague) isEqualToString:@"2026-10-21 00:00"]
          && [when(SGSpanOfPastDays(7, spring, prague).from, prague) isEqualToString:@"2026-03-25 00:00"]
          && SGSpanDays(SGSpanOfPastDays(7, autumn, prague), autumn, prague) == 7, "clock change: a week over it begins at midnight and has 7 days");
    SGTimes *changed = SGTimesOver(@[heardAt(at(prague, 2026, 10, 25, 23, 30)), heardAt(at(prague, 2026, 10, 25, 0, 30)), heardAt(at(prague, 2026, 10, 24, 8, 5)), heardAt(at(prague, 2026, 10, 26, 8, 5))],
                                   SGSpanOfPastDays(7, autumn, prague), autumn, prague);
    CHECK([row(changed.parts) isEqualToString:@"0 0 0 60000 120000 60000 0"], "clock change: both ends of the long day are on it: %s", row(changed.parts).UTF8String);
    CHECK([changed.hours[8] isEqual:@120000] && [changed.hours[0] isEqual:@60000] && [changed.hours[23] isEqual:@60000], "clock change: 8:05 is the hour from 8 on either side of it");

    // Hours are the wall's, also where the offset is not a whole hour, and midnight belongs to the day it begins.
    SGTimes *nepal = SGTimesOver(@[heardAt(at(kathmandu, 2026, 12, 24, 0, 0)), heardAt(at(kathmandu, 2026, 12, 23, 23, 59))],
                                 SGSpanOfPastDays(7, at(kathmandu, 2026, 12, 24, 12, 0), kathmandu), at(kathmandu, 2026, 12, 24, 12, 0), kathmandu);
    CHECK([nepal.hours[0] isEqual:@60000] && [nepal.hours[23] isEqual:@60000] && [nepal.parts[6] isEqual:@60000] && [nepal.parts[5] isEqual:@60000],
          "midnight: the first second of a day is on it, and the last minute on the one before");
    int64_t evening = at(york, 2026, 12, 24, 21, 0);
    SGTimes *there = SGTimesOver(@[heardAt(evening)], SGSpanOfPastDays(1, evening, york), evening, york), *here = SGTimesOver(@[heardAt(evening)], SGSpanOfPastDays(1, evening, prague), evening, prague);
    CHECK([there.hours[21] isEqual:@60000] && [here.hours[3] isEqual:@60000], "time zone: the same play is at 21 in New York and at 3 in Prague");

    // In Cairo 24 April 2026 begins at one in the morning, and the days after it at midnight again.
    NSCalendar *cairo = calendarIn(@"Africa/Cairo");
    int64_t late = at(cairo, 2026, 4, 28, 12, 0);
    SGTimes *summer = SGTimesOver(@[play(at(cairo, 2026, 4, 28, 0, 30), 60000, @"Song", @"Artist", @"Record")], SGSpanOfPastDays(5, late, cairo), late, cairo);
    CHECK([row(summer.parts) isEqualToString:@"0 0 0 0 60000"], "clock change at midnight: the bars after that day begin at midnight: %s", row(summer.parts).UTF8String);

    // Weekdays, Sunday first, on average: 30 days have five of two weekdays and four of the others.
    NSMutableArray<SGPlay *> *daily = [NSMutableArray array];
    for (int d = 0; d < 90; d++) [daily addObject:heardAt(at(prague, 2026, 12, 24 - d, 12, 0))];
    SGTimes *month = SGTimesOver(daily, SGSpanOfPastDays(30, now, prague), now, prague);
    CHECK([row(month.weekdays) isEqualToString:@"60000 60000 60000 60000 60000 60000 60000"], "weekdays: one play a day is as much on each of them: %s", row(month.weekdays).UTF8String);
    SGTimes *thursday = SGTimesOver(@[heardAt(at(prague, 2026, 12, 24, 1, 0))], SGSpanOfPastDays(30, now, prague), now, prague);
    CHECK([thursday.weekdays[4] isEqual:@60000] && sumOf(thursday.weekdays) == 60000, "weekdays: 24 December 2026 is a Thursday, and days before the first play are not averaged over");
    CHECK(month.step == SGStepDay && month.parts.count == 30 && month.plays == 30 && sumOf(month.parts) == month.ms && sumOf(month.hours) == month.ms, "bars: a month has 30 days, which add up to its time");

    // Compared only when what is on record covers the whole stretch before.
    CHECK(month.compared && month.playsBefore == 30 && month.msBefore == 30 * 60000, "compared: 30 days with the 30 before: %lu", (unsigned long)month.playsBefore);
    SGTimes *young = SGTimesOver([daily subarrayWithRange:NSMakeRange(0, 45)], SGSpanOfPastDays(30, now, prague), now, prague);
    CHECK(!young.compared && young.plays == 30, "compared: not with 15 days of history before");
    CHECK(!SGTimesOver(daily, all, now, prague).compared, "compared: all time has nothing before it");
    SGTimes *none = SGTimesOver(@[], SGSpanOfPastDays(7, now, prague), now, prague);
    CHECK(!none.plays && !none.compared && none.parts.count == 7 && !SGTimesOver(@[], all, now, prague).parts, "no plays: nothing to add up, and nothing breaks");

    // The bars get larger with the stretch: 45 days, 24 months, then years.
    SGTimes *year = SGTimesOver(daily, SGSpanOfPastDays(365, now, prague), now, prague);
    CHECK(year.step == SGStepMonth && year.starts.count == 13 && [when(year.starts[1].longLongValue, prague) isEqualToString:@"2026-01-01 00:00"] && sumOf(year.parts) == year.ms, "bars: a year is 13 months, cut at the first of each");
    [daily addObject:heardAt(at(prague, 2015, 6, 1, 12, 0))];
    SGTimes *years = SGTimesOver(daily, all, now, prague);
    CHECK(years.step == SGStepYear && years.starts.count == 12 && sumOf(years.parts) == years.ms && [years.parts[0] isEqual:@60000], "bars: eleven years are years, the empty ones among them: %lu", (unsigned long)years.starts.count);
    [daily addObject:heardAt(now + 86400)];
    SGTimes *ahead = SGTimesOver(daily, SGSpanOfPastDays(7, now, prague), now, prague);
    CHECK(ahead.plays == 8 && [ahead.parts[6] isEqual:@120000], "a play dated after now counts today");

    // One song, artist or album.
    int64_t first = at(prague, 2026, 2, 3, 10, 0), last = at(prague, 2026, 11, 30, 23, 30);
    NSArray<SGPlay *> *mine = @[play(last, 60000, @"Song", @"Artist", @"Album"), play(first, 50000, @"SONG", @"artist", @"Single"), play(first + 60, 40000, @"Other", @"Artist", @"Album"),
                                play(first - 86400, 30000, @"Song", @"Someone else", @"Album")];
    SGOneStats *song = SGStatsOfOne(mine, SGStatTrack, nil, @"Song", @"Artist", now, prague, 10), *artist = SGStatsOfOne(mine, SGStatArtist, nil, @"Artist", nil, now, prague, 10),
        *album = SGStatsOfOne(mine, SGStatAlbum, nil, @"album", @"Artist", now, prague, 10), *never = SGStatsOfOne(mine, SGStatTrack, nil, @"Never", @"Artist", now, prague, 10);
    CHECK(song.plays == 2 && song.ms == 110000 && song.first == first && song.last == last && song.since == first - 86400, "one song: its plays from a single and an album, not another artist's: %lu", (unsigned long)song.plays);
    CHECK(song.step == SGStepMonth && song.parts.count == 11 && [song.parts[0] isEqual:@1] && [song.parts[9] isEqual:@1] && sumOf(song.parts) == 2, "one song: by month from its first play to now: %s", row(song.parts).UTF8String);
    CHECK(artist.plays == 3 && artist.tracks.count == 2 && [artist.tracks[0].name isEqualToString:@"Song"] && artist.tracks[0].plays == 2, "one artist: every play, and the songs most played first");
    CHECK(album.plays == 2 && album.tracks.count == 2, "one album: the songs played from it");
    // As a menu of Spotify's names them: all the artists, and a title the song was not played under.
    SGPlay *renamed = play(first, 1000, @"Old Title", @"Tyler, The Creator", @"Record");
    renamed.uri = @"spotify:track:renamed";
    NSArray<SGPlay *> *menu = [mine arrayByAddingObjectsFromArray:@[renamed, play(first, 1000, @"Other", @"Tyler", @"Record")]];
    CHECK(SGStatsOfOne(menu, SGStatTrack, nil, @"Song", @"Artist, Guest", now, prague, 10).plays == 2, "one song: found with its guest named as well");
    CHECK([SGStatsOfOne(menu, SGStatAlbum, nil, @"Record", @"Tyler, The Creator, Guest", now, prague, 10).artist isEqualToString:@"Tyler, The Creator"], "one album: an artist with a comma in the name is one artist");
    CHECK(SGStatsOfOne(menu, SGStatAlbum, nil, @"Record", @"Single • Tyler, The Creator", now, prague, 10).plays == 1, "one album: found when the menu says what it is before the artist");
    SGOneStats *old = SGStatsOfOne(menu, SGStatTrack, @"spotify:track:renamed", @"New Title", @"Tyler, The Creator", now, prague, 10);
    CHECK(old.plays == 1 && [old.name isEqualToString:@"Old Title"], "one song: found by its address under the title it was played with");
    CHECK(!never.plays && !never.first && !never.starts && never.since == first - 86400, "one song never played: no plays, and where the record starts");
}

// The list of every play: SGPlaysByDay and SGSongAddresses.
static SGPlay *listed(int64_t end, NSString *title, NSString *artist, NSString *uri) {
    SGPlay *p = [SGPlay new];
    p.end = end; p.ms = 60000; p.title = title; p.artist = artist; p.album = @""; p.uri = uri;
    return p;
}

static void checkRecent(void) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:@"America/New_York"];
    // Midnight of Sunday, November 1, 2026 in New York, a day of 25 hours, and of the days around it.
    const int64_t sunday = 1793505600, monday = sunday + 25 * 3600, saturday = sunday - 24 * 3600;
    // As an import leaves the log: the recorder's plays, and older ones after them.
    NSArray<SGPlay *> *plays = @[listed(sunday, @"First second", @"A", @""), listed(monday - 1, @"Last second", @"A", @""), listed(monday + 60, @"Monday", @"A", @""),
                                 listed(saturday + 60, @"Early", @"A", @""), listed(sunday - 1, @"Late", @"A", @""), listed(sunday - 1, @"Late again", @"A", @"")];
    NSArray<SGPlayDay *> *days = SGPlaysByDay(plays, calendar);
    NSMutableArray<NSString *> *read = [NSMutableArray array];
    for (SGPlayDay *day in days) [read addObject:[NSString stringWithFormat:@"%lld: %@", day.start, [[day.plays valueForKey:@"title"] componentsJoinedByString:@", "]]];
    NSArray<NSString *> *expected = @[[NSString stringWithFormat:@"%lld: Monday", monday], [NSString stringWithFormat:@"%lld: Last second, First second", sunday],
                                      [NSString stringWithFormat:@"%lld: Late again, Late, Early", saturday]];
    CHECK([read isEqualToArray:expected], "every play is under its day, the newest first, an imported one between those recorded, on the day the clock changes too");
    CHECK(SGPlaysByDay(@[], calendar).count == 0, "no plays are no days");

    NSDictionary<NSString *, NSString *> *addresses = SGSongAddresses(@[listed(1, @"Song", @"Artist", @"spotify:track:one"), listed(2, @"song", @"ARTIST", @""), listed(3, @"Song", @"Other", @"")]);
    CHECK([addresses[SGSongKey(listed(9, @"SONG", @"artist", @""))] isEqualToString:@"spotify:track:one"] && !addresses[SGSongKey(listed(9, @"Song", @"Other", @""))],
          "a play with no address has that of the same song, and never one of another artist's");

    // Whoever is told of a change and reads the plays then has it.
    NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".tsv"]]];
    SGPlayLog *log = [[SGPlayLog alloc] initWithPath:file.path];
    __block NSUInteger told = 0, inIt = 0;
    id observer = [NSNotificationCenter.defaultCenter addObserverForName:SGPlayLogChanged object:log queue:nil usingBlock:^(NSNotification *note) {
        told++;
        [log withPlays:^(NSArray<SGPlay *> *all) { inIt = all.count; }];
    }];
    [log record:listed(sunday, @"Song", @"Artist", @"")];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    [log flush];
    [NSNotificationCenter.defaultCenter removeObserver:observer];
    [NSFileManager.defaultManager removeItemAtURL:file error:nil];
    CHECK(told == 1 && inIt == 1, "a play recorded is told once, and plays read then have it");

    NSMutableArray<SGPlay *> *many = [NSMutableArray arrayWithCapacity:20000];
    for (int64_t i = 0; i < 20000; i++) [many addObject:listed(monday - (i * 7919 % 20000) * 1700, [NSString stringWithFormat:@"Song %lld", i % 3000], @"Artist", i % 2 ? @"" : [NSString stringWithFormat:@"spotify:track:%lld", i % 3000])];
    NSDate *start = [NSDate date];
    NSUInteger counted = 0;
    for (SGPlayDay *day in SGPlaysByDay(many, calendar)) counted += day.plays.count;
    double sorted = -start.timeIntervalSinceNow * 1000;
    start = [NSDate date];
    SGSongAddresses(many);
    double found = -start.timeIntervalSinceNow * 1000;
    CHECK(counted == 20000 && sorted + found < 500, "20,000 plays by day: %.1f ms, and their addresses %.1f ms", sorted, found);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        // Whole, since zip runs in a folder of its own.
        NSString *dir = [[[NSURL fileURLWithPath:@(argv[0])].path stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"files"];
        NSString *exportDir = [dir stringByAppendingPathComponent:@"export"];
        [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
        [NSFileManager.defaultManager createDirectoryAtPath:[exportDir stringByAppendingPathComponent:@"__MACOSX"] withIntermediateDirectories:YES attributes:nil error:nil];

        // A fixed "now" on a whole minute, so the basic export's minute stamps land exactly.
        int64_t now = 1790000000 - 1790000000 % 60, day = 86400;

        // Extended: Song A twice and Song B 3 days ago, Song C 20 days ago, Song D 200 days ago, Song A
        // 2 years ago; then a podcast row (nulls), a 10 s skip and a row without a ts.
        NSArray *extended = @[
            extendedRow(now - 3 * day, 200000, @"Song A", @"Artist 1", @"Album X"),
            extendedRow(now - 3 * day + 300, 180000, @"Song A", @"Artist 1", @"Album X"),
            extendedRow(now - 3 * day + 600, 60000, @"Song B", @"Artist 2", @"Album Y"),
            extendedRow(now - 20 * day, 240000, @"Song C", @"Artist 1", @"Album Z"),
            extendedRow(now - 200 * day, 210000, @"Song D", @"Artist 3", @"Album W"),
            extendedRow(now - 730 * day, 200000, @"Song A", @"Artist 1", @"Album X"),
            extendedRow(now - 4 * day, 1800000, nil, nil, nil),
            extendedRow(now - 4 * day + 100, 10000, @"Song E", @"Artist 4", @"Album V"),
            @{@"ms_played": @50000, @"ts": NSNull.null},
        ];
        NSArray<SGPlay *> *ext = SGPlaysFromExport(json(extended));
        CHECK(ext.count == 6, "extended: 6 music plays kept of 9 rows (podcast, skip, no ts out): %lu", (unsigned long)ext.count);
        CHECK(ext.firstObject.end == now - 3 * day, "extended: ts read as UTC to the second");
        CHECK([ext.firstObject.album isEqualToString:@"Album X"] && [ext.firstObject.uri isEqualToString:@"spotify:track:Song A"],
              "extended: album and URI read");

        // Basic: the same two Song A plays 20 s later than the extended ts (minute stamps and drift), a play
        // only the basic file has, a 5 s skip and a podcast-shaped row.
        NSArray *basic = @[
            basicRow(now - 3 * day + 20, 200000, @"Song A", @"Artist 1"),
            basicRow(now - 3 * day + 300 + 20, 180000, @"Song A", @"Artist 1"),
            basicRow(now - 1 * day, 100000, @"Song F", @"Artist 2"),
            basicRow(now - 1 * day + 400, 5000, @"Song F", @"Artist 2"),
            @{@"endTime": stamp(now, NO), @"podcastName": @"Pod", @"episodeName": @"Ep", @"msPlayed": @900000},
        ];
        NSArray<SGPlay *> *bas = SGPlaysFromExport(json(basic));
        CHECK(bas.count == 3, "basic: 3 music plays kept of 5 rows: %lu", (unsigned long)bas.count);
        CHECK(bas.firstObject.end == now - 3 * day, "basic: endTime read as UTC, to the minute");
        CHECK(SGPlaysFromExport(json(@[@{@"spotify": @"settings"}])) == nil, "a JSON array that is not an export is refused");
        CHECK(SGPlaysFromExport(json(@{@"settings": @{}})) == nil, "a JSON object is refused");
        CHECK(SGPlaysFromExport([@"not json" dataUsingEncoding:NSUTF8StringEncoding]) == nil, "not JSON is refused");

        // Zips as the export arrives, stored and deflated, with a PDF and a __MACOSX twin beside the JSON.
        [json(extended) writeToFile:[exportDir stringByAppendingPathComponent:@"Streaming_History_Audio_2023.json"] atomically:YES];
        [json(basic) writeToFile:[exportDir stringByAppendingPathComponent:@"StreamingHistory_music_0.json"] atomically:YES];
        [@"readme" writeToFile:[exportDir stringByAppendingPathComponent:@"ReadMeFirst.pdf"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [@"junk" writeToFile:[exportDir stringByAppendingPathComponent:@"__MACOSX/._StreamingHistory_music_0.json"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSArray *names = @[@"Streaming_History_Audio_2023.json", @"StreamingHistory_music_0.json", @"ReadMeFirst.pdf", @"__MACOSX/._StreamingHistory_music_0.json"];
        for (NSNumber *stored in @[@YES, @NO]) {
            NSString *path = [dir stringByAppendingPathComponent:stored.boolValue ? @"stored.zip" : @"deflated.zip"];
            zip(exportDir, path, names, stored.boolValue);
            NSArray<NSData *> *files = SGJSONFilesInZip([NSData dataWithContentsOfFile:path]);
            NSUInteger plays = 0;
            for (NSData *file in files) plays += SGPlaysFromExport(file).count;
            CHECK(files.count == 2 && plays == 9, "%s zip: 2 JSON files, 9 plays: %lu files, %lu plays",
                  stored.boolValue ? "stored" : "deflated", (unsigned long)files.count, (unsigned long)plays);
        }
        CHECK(SGJSONFilesInZip(json(extended)).count == 0, "a file that is not a zip has no files in it");
        NSData *deflated = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"deflated.zip"]];
        CHECK(SGJSONFilesInZip([deflated subdataWithRange:NSMakeRange(0, deflated.length / 2)]).count == 0, "a cut-off zip reads as empty");

        // The log: Song B recorded on the phone 30 s after the export's, then both files merged, twice.
        NSString *logPath = [dir stringByAppendingPathComponent:@"Vitrine/plays.tsv"];
        SGPlayLog *log = [[SGPlayLog alloc] initWithPath:logPath];
        SGPlay *recorded = play(now - 3 * day + 630, 61000, @"Song B", @"Artist 2", @"Album Y");
        recorded.uri = @"spotify:track:b";
        [log record:recorded];
        NSUInteger added = merged(log, ext);
        CHECK(added == 5, "merge extended: 5 added, the recorded Song B already there: %lu", (unsigned long)added);
        added = merged(log, bas);
        CHECK(added == 1, "merge basic: only Song F is new: %lu", (unsigned long)added);
        added = merged(log, ext) + merged(log, bas);
        CHECK(added == 0, "importing the same files again adds nothing: %lu", (unsigned long)added);
        CHECK(merged(log, @[play(now, 40000, @"Tab\there", @"New\nline", @"")]) == 1, "a title with a tab and an artist with a newline merge");

        [log flush];   // another log writes on a queue of its own
        SGPlayLog *reread = [[SGPlayLog alloc] initWithPath:logPath];
        NSArray<SGPlay *> *plays = playsOf(reread);
        CHECK(plays.count == 8, "the log reads back 8 plays: %lu", (unsigned long)plays.count);
        SGPlay *last = plays.lastObject;
        CHECK([last.title isEqualToString:@"Tab here"] && [last.artist isEqualToString:@"New line"], "tab and newline become spaces");
        CHECK([plays.firstObject.uri isEqualToString:@"spotify:track:b"] && plays.firstObject.ms == 61000, "the recorded play round-trips");

        // The log exported as an extended streaming history and read back: the same plays, field for field, and
        // merged into the log they came from, nothing new.
        NSData *exported = SGExtendedHistoryJSON(plays);
        NSArray<SGPlay *> *back = SGPlaysFromExport(exported);
        NSArray<SGPlay *> *byEnd = [plays sortedArrayUsingComparator:^NSComparisonResult(SGPlay *a, SGPlay *b) {
            return a.end < b.end ? NSOrderedAscending : a.end > b.end ? NSOrderedDescending : NSOrderedSame;
        }];
        BOOL same = back.count == byEnd.count;
        for (NSUInteger i = 0; same && i < back.count; i++) {
            SGPlay *a = byEnd[i], *b = back[i];
            same = a.end == b.end && a.ms == b.ms && [a.title isEqualToString:b.title] && [a.artist isEqualToString:b.artist]
                && [a.album isEqualToString:b.album] && [a.uri isEqualToString:b.uri];
        }
        CHECK(same, "export: %lu plays read back as they were, oldest first: %lu", (unsigned long)byEnd.count, (unsigned long)back.count);
        NSArray *rows = [NSJSONSerialization JSONObjectWithData:exported options:0 error:nil];
        NSUInteger plain = [byEnd indexOfObjectPassingTest:^BOOL(SGPlay *p, NSUInteger i, BOOL *stop) { return !p.uri.length; }];
        CHECK(rows.count == byEnd.count && [rows.firstObject[@"ts"] isEqual:stamp(byEnd.firstObject.end, YES)] && plain != NSNotFound
              && rows[plain][@"spotify_track_uri"] == NSNull.null && rows[plain][@"master_metadata_album_album_name"] == NSNull.null,
              "export: ts as the extended export writes it, a basic play's missing URI and album as null");
        CHECK(merged(reread, back) == 0, "export: imported again into its own log, it adds nothing");
        NSArray<SGPlay *> *brief = SGPlaysFromExport(SGExtendedHistoryJSON(@[play(now - 2 * day, 26000, @"Short song", @"Artist 5", @"")]));
        CHECK(brief.count == 1 && brief.firstObject.ms == 26000, "export: a counted play under 30 s is read back");
        CHECK(SGExtendedHistoryJSON(@[]).length == 2 && SGPlaysFromExport(SGExtendedHistoryJSON(@[])).count == 0, "export: an empty log is an empty file");

        // A 40 s song heard again and again: each play is one, whichever files say so and however often they are read.
        int64_t t = now - 5 * day + 7;
        NSArray *four = @[@(t), @(t + 41), @(t + 83), @(t + 125)];
        SGPlayLog *q = freshLog(dir);
        CHECK(merged(q, quick(YES, four)) == 4, "quick repeats: all 4 of an extended file are kept");
        CHECK(merged(q, quick(YES, four)) == 0 && merged(q, quick(NO, four)) == 0, "quick repeats: that file again, and the basic one of the same plays, add nothing");
        q = freshLog(dir);
        CHECK(merged(q, quick(NO, four)) == 4 && merged(q, quick(NO, four)) == 0, "quick repeats: all 4 of a basic file are kept, two of them in one minute, and none again");
        CHECK(merged(q, quick(YES, four)) == 0, "quick repeats: the extended file of the same plays adds nothing to the basic one's");
        q = freshLog(dir);
        CHECK(mergedFiles(q, @[quick(YES, four), quick(NO, four)]) == 4, "quick repeats: both shapes picked at once are 4 plays");

        // The recorder's own, 3 s late and one of them 60 s early (paused, then skipped), and the first not recorded.
        for (NSNumber *extendedShape in @[@YES, @NO]) {
            const char *shape = extendedShape.boolValue ? "extended" : "basic";
            q = freshLog(dir);
            for (NSNumber *end in @[@(t + 44), @(t + 86), @(t + 65 + 63)]) [q record:heard(end.longLongValue)];
            CHECK(merged(q, quick(extendedShape.boolValue, four)) == 1, "quick repeats: 3 recorded and 4 in the %s file make 4", shape);
            CHECK(merged(q, quick(extendedShape.boolValue, four)) == 0, "quick repeats: and the %s file again adds nothing", shape);
            CHECK(merged(q, quick(!extendedShape.boolValue, four)) == 0, "quick repeats: nor does the other shape after the %s one", shape);
        }
        // Each recorded play 25 s before Spotify's end of it: nearer to the play before than to its own.
        q = freshLog(dir);
        for (NSNumber *end in four) [q record:heard(end.longLongValue - 25)];
        CHECK(merged(q, quick(YES, four)) == 0 && merged(q, quick(NO, four)) == 0, "quick repeats: recorded 25 s off, all 4 are still known");

        // Two exports that overlap, at once and one after the other; and a song played across the end of one file.
        NSArray *early = @[four[0], four[1], four[2]], *late = @[four[1], four[2], four[3]];
        for (NSNumber *extendedShape in @[@YES, @NO]) {
            const char *shape = extendedShape.boolValue ? "extended" : "basic";
            NSArray *a = quick(extendedShape.boolValue, early), *b = quick(extendedShape.boolValue, late);
            CHECK(mergedFiles(freshLog(dir), @[a, b]) == 4, "overlap: two %s exports picked at once are 4 plays", shape);
            q = freshLog(dir);
            CHECK(merged(q, a) == 3 && merged(q, b) == 1 && merged(q, a) == 0, "overlap: and one after the other (%s)", shape);
            q = freshLog(dir);
            [q record:heard(t + 1)];
            CHECK(mergedFiles(q, @[quick(extendedShape.boolValue, @[four[0]]), quick(extendedShape.boolValue, @[four[2]])]) == 1,
                  "overlap: a repeat in the next %s file is not taken for the recorded play before it", shape);
        }
        // The mod's own export, of a log with all three sources in it, into another log that has Spotify's.
        q = freshLog(dir);
        [q record:heard(t + 1)];
        merged(q, quick(YES, @[four[1]]));
        merged(q, quick(NO, four));
        NSArray<SGPlay *> *own = SGPlaysFromExport(SGExtendedHistoryJSON(playsOf(q)));
        CHECK(own.count == 4 && merged(q, own) == 0, "own export: 4 plays of three sources, and none new to their log: %lu", (unsigned long)own.count);
        q = freshLog(dir);
        CHECK(mergedFiles(q, @[quick(YES, four), own]) == 4 && merged(q, own) == 0, "own export: picked with Spotify's, the plays of both are 4");

        // A row written twice in one file is one play.
        CHECK(merged(freshLog(dir), quick(YES, @[four[0], four[0]])) == 1, "an extended row written twice is one play");
        // The recorder names the track's artist, Spotify's export the album's; the URI says they are one song.
        q = freshLog(dir);
        SGPlay *guest = heard(t);
        guest.artist = @"Artist R, Guest";
        [q record:guest];
        CHECK(merged(q, quick(YES, @[@(t + 2)])) == 0 && merged(q, quick(NO, @[@(t + 2)])) == 0, "a song whose artist is named another way is the same, in either shape");
        // Another song of that title, heard just after, which the recorder missed.
        NSMutableDictionary *namesake = [extendedRow(t + 45, 40000, guest.title, @"Someone Else", @"Other") mutableCopy];
        namesake[@"spotify_track_uri"] = @"spotify:track:namesake";
        CHECK(merged(q, SGPlaysFromExport([NSJSONSerialization dataWithJSONObject:@[namesake] options:0 error:nil])) == 1, "another artist's song of the same title is another play");
        // The same in the basic export, which has no URI to tell them by; a compilation's artist there is still the same play.
        q = freshLog(dir);
        [q record:heard(t)];
        CHECK(merged(q, SGPlaysFromExport(json(@[basicRow(t + 45, 90000, guest.title, @"Someone Else")]))) == 1, "nor does a basic export's namesake go for it");
        CHECK(merged(q, SGPlaysFromExport(json(@[basicRow(t + 2, 40000, guest.title, @"Various Artists")]))) == 0, "a compilation's artist in a basic export is the same play");
        q = freshLog(dir);
        SGPlay *renamed = heard(t);
        renamed.title = @"Song R - Live";
        [q record:renamed];
        CHECK(mergedFiles(q, @[quick(YES, @[@(t + 2)]), quick(NO, @[@(t + 2)])]) == 0, "and one whose title is, by its URI");
        // Files of one export picked one at a time, the log closed in between: a repeat across their border is a play of its own.
        NSString *border = [dir stringByAppendingPathComponent:@"border.tsv"];
        for (NSNumber *extendedShape in @[@YES, @NO]) {
            [NSFileManager.defaultManager removeItemAtPath:border error:nil];
            NSUInteger all = 0;
            for (NSNumber *end in @[four[0], four[2]]) {
                SGPlayLog *opened = [[SGPlayLog alloc] initWithPath:border];
                all += merged(opened, quick(extendedShape.boolValue, @[end]));
                [opened flush];
            }
            CHECK(all == 2, "overlap: a repeat across the border of two %s files picked one at a time is kept", extendedShape.boolValue ? "extended" : "basic");
        }
        // A song recorded once and heard 100 s later again.
        q = freshLog(dir);
        [q record:heard(t)];
        CHECK(merged(q, quick(YES, @[@(t + 100)])) == 1, "a play past the 90 s is another one");

        // Periods from the fixed now. Week: Song A x2, Song B, Song F, Tab here. Month adds Song C, year
        // Song D, all time the old Song A.
        SGStats *week = over(plays, 7, now, 10), *month = over(plays, 30, now, 10);
        SGStats *year = over(plays, 365, now, 10), *all = over(plays, 0, now, 10);
        CHECK(week.plays == 5 && month.plays == 6 && year.plays == 7 && all.plays == 8, "plays per period 5/6/7/8: %lu/%lu/%lu/%lu",
              (unsigned long)week.plays, (unsigned long)month.plays, (unsigned long)year.plays, (unsigned long)all.plays);
        CHECK(week.ms == 200000 + 180000 + 61000 + 100000 + 40000, "week: listening time adds up: %lld", week.ms);
        CHECK([week.tracks.firstObject.name isEqualToString:@"Song A"] && week.tracks.firstObject.plays == 2, "week: Song A tops the tracks with 2 plays");
        CHECK([week.artists[0].name isEqualToString:@"Artist 1"] && [week.artists[1].name isEqualToString:@"Artist 2"] && week.artists[1].plays == 2,
              "week: Artists 1 and 2 tie on 2 plays, and the one listened to longer leads");
        CHECK(all.tracks.firstObject.plays == 3 && [all.tracks.firstObject.name isEqualToString:@"Song A"], "all time: Song A x3");
        CHECK([all.artists.firstObject.name isEqualToString:@"Artist 1"] && all.artists.firstObject.plays == 4, "all time: Artist 1 x4");
        CHECK(all.albums.count == 4 && [all.albums.firstObject.name isEqualToString:@"Album X"], "all time: 4 albums (basic plays have none), Album X first");
        CHECK(over(plays, 0, now, 2).tracks.count == 2, "a top list is capped");

        checkPlaces(now, day);
        checkTimes();

        CHECK(SGPlayCounts(30, 300) && !SGPlayCounts(29, 300) && SGPlayCounts(20, 40) && !SGPlayCounts(19, 40) && !SGPlayCounts(10, 0),
              "a play counts past 30 s or half the track");

        // An export's size: 100k extended rows.
        NSMutableArray *big = [NSMutableArray arrayWithCapacity:100000];
        for (int i = 0; i < 100000; i++) {
            [big addObject:extendedRow(now - i * 200, 120000 + i % 90001, [NSString stringWithFormat:@"Track %d", i % 3000],
                                       [NSString stringWithFormat:@"Artist %d", i % 400], [NSString stringWithFormat:@"Album %d", i % 900])];
        }
        NSData *bigData = json(big);
        NSString *bigPath = [dir stringByAppendingPathComponent:@"big.tsv"];
        NSDate *start = [NSDate date];
        NSArray *bigPlays = SGPlaysFromExport(bigData);
        double parse = since(start);
        SGPlayLog *bigLog = [[SGPlayLog alloc] initWithPath:bigPath];
        start = [NSDate date];
        NSUInteger bigAdded = merged(bigLog, bigPlays);
        double merge = since(start);
        start = [NSDate date];
        NSUInteger again = merged(bigLog, bigPlays);
        double remerge = since(start);
        start = [NSDate date];
        SGPlayLog *bigReread = [[SGPlayLog alloc] initWithPath:bigPath];
        NSArray<SGPlay *> *bigRead = playsOf(bigReread);
        NSUInteger readBack = bigRead.count;
        double load = since(start);
        start = [NSDate date];
        over(bigRead, 0, now, 25);
        double stats = since(start);
        start = [NSDate date];
        SGTimesOver(bigRead, SGSpanOfPastDays(0, now, SGTimesCalendar()), now, SGTimesCalendar());
        double times = since(start);
        start = [NSDate date];
        SGStatsOfOne(bigRead, SGStatArtist, nil, @"Artist 7", nil, now, SGTimesCalendar(), 10);
        double one = since(start);
        CHECK(bigAdded == 100000 && again == 0 && readBack == 100000, "100k rows: all added, none twice, all read back");
        printf("      100k rows (%.1f MB JSON): parse %.0f ms, merge %.0f ms, merge again %.0f ms, load %.0f ms, add up %.0f ms, times %.0f ms, one artist %.0f ms\n",
               bigData.length / 1e6, parse, merge, remerge, load, stats, times, one);

        // A song can end while the log is read or an import merged, so plays are recorded all through each.
        __block int number = 0;
        NSMutableArray<SGPlay *> *recording = [NSMutableArray array];
        __block double held = 0;
        void (^songEnds)(SGPlayLog *) = ^(SGPlayLog *to) {
            SGPlay *p = play(now + number * 200, 40000, [NSString stringWithFormat:@"Recorded %d", number], @"Recorder", @"");
            number++;
            [recording addObject:p];
            NSDate *at = [NSDate date];
            [to record:p];
            held = MAX(held, since(at));
        };
        SGPlayLog *busy = [[SGPlayLog alloc] initWithPath:bigPath];
        __block BOOL done = NO;
        start = [NSDate date];
        [busy withPlays:^(NSArray<SGPlay *> *all) { dispatch_async(dispatch_get_main_queue(), ^{ done = YES; }); }];
        held = MAX(held, since(start));
        waitFor(&done, ^{ songEnds(busy); });
        NSUInteger during = recording.count;
        CHECK(during > 1 && hasOnce(busy, bigPath, 100000 + during, recording), "a play recorded while the log is read is kept once: %lu of them", (unsigned long)during);

        done = NO;
        [busy forget];
        [busy read:^(NSArray<SGPlay *> *all) { done = YES; }];
        waitFor(&done, ^{ songEnds(busy); });
        CHECK(recording.count > during + 1 && hasOnce(busy, bigPath, 100000 + recording.count, recording), "and while it is read without being kept");

        // The same export 100 s out, past the 90 s of one play, so that all of it is new, into a log not read yet.
        NSMutableArray<SGPlay *> *later = [NSMutableArray arrayWithCapacity:bigPlays.count];
        for (SGPlay *p in bigPlays) [later addObject:play(p.end + 100, p.ms, p.title, p.artist, p.album)];
        [busy forget];
        during = recording.count;
        done = NO;
        __block NSUInteger mergedIn = 0;
        start = [NSDate date];
        [busy merge:@[later] then:^(NSUInteger count) { mergedIn = count; done = YES; }];
        held = MAX(held, since(start));
        waitFor(&done, ^{ songEnds(busy); });
        CHECK(mergedIn == 100000 && recording.count > during + 1 && hasOnce(busy, bigPath, 200000 + recording.count, recording),
              "a play recorded while an import is merged is kept once: %lu of them", (unsigned long)(recording.count - during));

        [busy forget];
        [busy withPlays:^(NSArray<SGPlay *> *all) {}];
        [busy erase];
        [recording removeAllObjects];
        songEnds(busy);
        CHECK(hasOnce(busy, bigPath, 1, recording), "a log erased while it is read keeps only what came after");
        printf("      the longest a read, a merge or a record held the thread that asked: %.1f ms\n", held);

        // Two reports of the player hours apart, with Spotify suspended between them, are at most the track once through.
        CHECK(SGPlayHeard(7200, 200, 1) == 200 && SGPlayHeard(7200, 200, 0.5) == 400, "hours between two reports count as one time through the track");
        CHECK(SGPlayHeard(150, 200, 1) == 150 && SGPlayHeard(90, 0, 1) == 90 && SGPlayHeard(7200, 200, 0) == 200, "shorter ones as they are, and a track of unknown length");

        // An append cut inside a letter (the first byte of an é), as when the app is killed while it writes.
        NSString *cutPath = [dir stringByAppendingPathComponent:@"cut.tsv"];
        SGPlayLog *cutLog = [[SGPlayLog alloc] initWithPath:cutPath];
        [cutLog record:play(now - 600, 60000, @"Before", @"Artist", @"Album")];
        [cutLog flush];
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:cutPath];
        [handle seekToEndOfFile];
        [handle writeData:[@"1790000000\t60000\t\tCaf" dataUsingEncoding:NSUTF8StringEncoding]];
        [handle writeData:[NSData dataWithBytes:"\xc3" length:1]];
        [handle closeFile];
        [cutLog record:play(now, 60000, @"After", @"Artist", @"Album")];
        [cutLog flush];
        NSArray<SGPlay *> *left = playsOf([[SGPlayLog alloc] initWithPath:cutPath]);
        CHECK(left.count == 2 && [left[0].title isEqualToString:@"Before"] && [left[1].title isEqualToString:@"After"],
              "a line cut inside a letter is left out, and the plays before and after it stay: %lu", (unsigned long)left.count);

        // Bytes that are no text in the two numbers.
        NSString *brokenPath = [dir stringByAppendingPathComponent:@"broken.tsv"];
        const char broken[] = "\xff\xfe\t60000\t\tNo end\tArtist\tAlbum\n1790000000\t\xff\t\tNo time\tArtist\tAlbum\n"
                              "17900\xff" "00000\t60000\t\tCut end\tArtist\tAlbum\n1790000000\t60\xff" "000\t\tCut time\tArtist\tAlbum\n"
                              "1790000000\t60000\t\tWhole\tArtist\tAlbum\n";
        [[NSData dataWithBytes:broken length:sizeof broken - 1] writeToFile:brokenPath atomically:YES];
        NSArray<SGPlay *> *read = playsOf([[SGPlayLog alloc] initWithPath:brokenPath]);
        CHECK(read.count == 1 && [read[0].title isEqualToString:@"Whole"] && read[0].end == 1790000000 && read[0].ms == 60000,
              "a line with broken bytes in its numbers is left out: %lu", (unsigned long)read.count);

        checkOthers();
        checkRecent();

        printf(failures ? "\n%d FAILED\n" : "\nall passed\n", failures);
        return failures ? 1 : 0;
    }
}
