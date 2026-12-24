// Runs SGPlayLog.m on the Mac against synthetic export files, loose and zipped, and checks what the stats
// page would read out. Exits non-zero when a check fails.
//
//     ./build.sh && build/listening-stats
#import <Foundation/Foundation.h>
#import "Shared/ListeningStats/SGPlayLog.h"

static int failures = 0;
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
    while (!*done) {
        if (meanwhile) meanwhile();
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.002, true);
    }
}

static NSUInteger merged(SGPlayLog *log, NSArray<SGPlay *> *plays) {
    __block NSUInteger count = 0;
    __block BOOL done = NO;
    [log merge:plays then:^(NSUInteger added) { count = added; done = YES; }];
    waitFor(&done, nil);
    return count;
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

int main(void) {
    @autoreleasepool {
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"listening-stats-harness"];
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

        // Periods from the fixed now. Week: Song A x2, Song B, Song F, Tab here. Month adds Song C, year
        // Song D, all time the old Song A.
        SGStats *week = SGStatsSince(plays, now - 7 * day, 10), *month = SGStatsSince(plays, now - 30 * day, 10);
        SGStats *year = SGStatsSince(plays, now - 365 * day, 10), *all = SGStatsSince(plays, 0, 10);
        CHECK(week.plays == 5 && month.plays == 6 && year.plays == 7 && all.plays == 8, "plays per period 5/6/7/8: %lu/%lu/%lu/%lu",
              (unsigned long)week.plays, (unsigned long)month.plays, (unsigned long)year.plays, (unsigned long)all.plays);
        CHECK(week.ms == 200000 + 180000 + 61000 + 100000 + 40000, "week: listening time adds up: %lld", week.ms);
        CHECK([week.tracks.firstObject.name isEqualToString:@"Song A"] && week.tracks.firstObject.plays == 2, "week: Song A tops the tracks with 2 plays");
        CHECK([week.artists[0].name isEqualToString:@"Artist 1"] && [week.artists[1].name isEqualToString:@"Artist 2"] && week.artists[1].plays == 2,
              "week: Artists 1 and 2 tie on 2 plays, and the one listened to longer leads");
        CHECK(all.tracks.firstObject.plays == 3 && [all.tracks.firstObject.name isEqualToString:@"Song A"], "all time: Song A x3");
        CHECK([all.artists.firstObject.name isEqualToString:@"Artist 1"] && all.artists.firstObject.plays == 4, "all time: Artist 1 x4");
        CHECK(all.albums.count == 4 && [all.albums.firstObject.name isEqualToString:@"Album X"], "all time: 4 albums (basic plays have none), Album X first");
        CHECK(SGStatsSince(plays, 0, 2).tracks.count == 2, "a top list is capped");

        CHECK(SGPlayCounts(30, 300) && !SGPlayCounts(29, 300) && SGPlayCounts(20, 40) && !SGPlayCounts(19, 40) && !SGPlayCounts(10, 0),
              "a play counts past 30 s or half the track");

        // An export's size: 100k extended rows.
        NSMutableArray *big = [NSMutableArray arrayWithCapacity:100000];
        for (int i = 0; i < 100000; i++) {
            [big addObject:extendedRow(now - i * 200, 120000, [NSString stringWithFormat:@"Track %d", i % 3000],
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
        SGStatsSince(bigRead, 0, 10);
        double stats = since(start);
        CHECK(bigAdded == 100000 && again == 0 && readBack == 100000, "100k rows: all added, none twice, all read back");
        printf("      100k rows (%.1f MB JSON): parse %.0f ms, merge %.0f ms, merge again %.0f ms, load %.0f ms, add up %.0f ms\n",
               bigData.length / 1e6, parse, merge, remerge, load, stats);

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
        [busy merge:later then:^(NSUInteger count) { mergedIn = count; done = YES; }];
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

        printf(failures ? "\n%d FAILED\n" : "\nall passed\n", failures);
        return failures ? 1 : 0;
    }
}
