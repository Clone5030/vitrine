#include <stdio.h>
#include <time.h>
#import "SGPlayLog.h"
#import "SGOtherPlays.h"

@implementation SGPlay
@end

BOOL SGPlayCounts(double listened, double duration) {
    return listened * 1000 >= SGPlayMinimumMs || (duration > 0 && listened >= duration / 2);
}

double SGPlayHeard(double elapsed, double duration, double speed) {
    double most = speed > 0 ? duration / speed : duration;
    return most > 0 ? MIN(elapsed, most) : elapsed;
}

// On a row of the mod's own export: the recorder counted this play although it is under SGPlayMinimumMs.
static NSString *const kCountedKey = @"vitrine_counted";

static NSString *stringIn(id value) {
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

// Both shapes are UTC. sscanf and timegm rather than NSDateFormatter: an extended export runs to 100k
// rows and more, and the formatter costs microseconds a row.
static int64_t timeIn(NSString *text, BOOL seconds) {
    struct tm tm = {0};
    const char *c = text.UTF8String;
    int n = seconds ? sscanf(c, "%d-%d-%dT%d:%d:%d", &tm.tm_year, &tm.tm_mon, &tm.tm_mday, &tm.tm_hour, &tm.tm_min, &tm.tm_sec)
                    : sscanf(c, "%d-%d-%d %d:%d", &tm.tm_year, &tm.tm_mon, &tm.tm_mday, &tm.tm_hour, &tm.tm_min);
    if (n < (seconds ? 6 : 5)) return 0;
    tm.tm_year -= 1900;
    tm.tm_mon -= 1;
    return (int64_t)timegm(&tm);
}

// ponytail: the export has no track lengths, so an imported play counts from 30 s only; a full play of
// a track under 30 s is left out. The extended rows' reason_end could tell a finished track apart.
static SGPlay *playFrom(NSDictionary *row) {
    NSString *title, *artist, *album = @"", *uri = @"";
    int64_t end, ms;
    if (row[@"ts"]) {
        title = stringIn(row[@"master_metadata_track_name"]);
        artist = stringIn(row[@"master_metadata_album_artist_name"]);
        album = stringIn(row[@"master_metadata_album_album_name"]) ?: @"";
        uri = stringIn(row[@"spotify_track_uri"]) ?: @"";
        end = stringIn(row[@"ts"]) ? timeIn(row[@"ts"], YES) : 0;
        ms = [row[@"ms_played"] isKindOfClass:NSNumber.class] ? [row[@"ms_played"] longLongValue] : 0;
    } else {
        title = stringIn(row[@"trackName"]);
        artist = stringIn(row[@"artistName"]);
        end = stringIn(row[@"endTime"]) ? timeIn(row[@"endTime"], NO) : 0;
        ms = [row[@"msPlayed"] isKindOfClass:NSNumber.class] ? [row[@"msPlayed"] longLongValue] : 0;
    }
    // A play the recorder counted under SGPlayMinimumMs (half of a short track) is marked in the mod's own
    // export, and is kept; Spotify's rows that short are skips.
    BOOL counted = [row[kCountedKey] isKindOfClass:NSNumber.class] && [row[kCountedKey] boolValue];
    if (!title || !artist || end <= 0 || ms <= 0 || (ms < SGPlayMinimumMs && !counted)) return nil;
    SGPlay *play = [SGPlay new];
    play.end = end;
    play.ms = ms;
    play.uri = uri;
    play.title = title;
    play.artist = artist;
    play.album = album;
    // Spotify says the platform of every extended row; the mod's export has none.
    play.fromSpotify = !row[@"ts"] || row[@"platform"];
    return play;
}

NSArray<SGPlay *> *SGPlaysFromExport(NSData *json) {
    id rows = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
    if (![rows isKindOfClass:NSArray.class]) return nil;
    NSMutableArray<SGPlay *> *plays = [NSMutableArray array];
    BOOL known = NO;
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class]) continue;
        // Podcast files of either shape have their own keys, and the extended one's music rows have
        // ts and ms_played, so the keys say what a file is whatever it was renamed to.
        if (!(row[@"ts"] && row[@"ms_played"]) && !(row[@"endTime"] && row[@"msPlayed"])) continue;
        known = YES;
        SGPlay *play = playFrom(row);
        if (play) [plays addObject:play];
    }
    return known || [rows count] == 0 ? plays : nil;
}

// The other way from timeIn's seconds shape, with the Z Spotify writes.
static NSString *stampOf(int64_t seconds) {
    time_t t = (time_t)seconds;
    struct tm tm;
    char text[32];
    if (!gmtime_r(&t, &tm) || !strftime(text, sizeof text, "%Y-%m-%dT%H:%M:%SZ", &tm)) return nil;
    return [NSString stringWithUTF8String:text];
}

NSData *SGExtendedHistoryJSON(NSArray<SGPlay *> *plays) {
    NSArray<SGPlay *> *ordered = [plays sortedArrayUsingComparator:^NSComparisonResult(SGPlay *a, SGPlay *b) {
        return a.end < b.end ? NSOrderedAscending : a.end > b.end ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableArray<NSDictionary *> *rows = [NSMutableArray arrayWithCapacity:ordered.count];
    for (SGPlay *play in ordered) {
        NSString *ts = stampOf(play.end);
        if (!ts || !play.title.length || !play.artist.length) continue;
        NSMutableDictionary *row = [@{
            @"ts": ts,
            @"ms_played": @(play.ms),
            @"master_metadata_track_name": play.title,
            @"master_metadata_album_artist_name": play.artist,
            @"master_metadata_album_album_name": play.album.length ? play.album : (id)NSNull.null,
            @"spotify_track_uri": play.uri.length ? play.uri : (id)NSNull.null,
        } mutableCopy];
        if (play.ms < SGPlayMinimumMs) row[kCountedKey] = @YES;
        [rows addObject:row];
    }
    return [NSJSONSerialization dataWithJSONObject:rows options:0 error:nil];
}

#pragma mark - zip

static uint32_t le(const uint8_t *p, int bytes) {
    uint32_t v = 0;
    for (int i = bytes - 1; i >= 0; i--) v = v << 8 | p[i];
    return v;
}

// The central directory names each entry and where it starts; stored and deflated entries are read,
// deflate through NSDataCompressionAlgorithmZlib, which is raw DEFLATE (RFC 1951), as zip's method 8 is.
// ponytail: no ZIP64, so a zip over 4 GB or 65535 entries reads as empty; an export is far smaller.
NSArray<NSData *> *SGJSONFilesInZip(NSData *zip) {
    NSMutableArray<NSData *> *files = [NSMutableArray array];
    const uint8_t *b = zip.bytes;
    size_t size = zip.length;
    if (size < 22) return files;
    size_t eocd = SIZE_MAX;
    size_t floor = size > 22 + 0xFFFF ? size - 22 - 0xFFFF : 0;
    for (size_t i = size - 22; ; i--) {
        if (le(b + i, 4) == 0x06054b50) { eocd = i; break; }
        if (i == floor) break;
    }
    if (eocd == SIZE_MAX) return files;
    uint32_t count = le(b + eocd + 10, 2);
    size_t at = le(b + eocd + 16, 4);
    for (uint32_t n = 0; n < count; n++) {
        if (at + 46 > size || le(b + at, 4) != 0x02014b50) break;
        uint32_t method = le(b + at + 10, 2), packed = le(b + at + 20, 4), length = le(b + at + 24, 4);
        uint32_t nameLength = le(b + at + 28, 2), extra = le(b + at + 30, 2), comment = le(b + at + 32, 2);
        size_t local = le(b + at + 42, 4);
        if (at + 46 + nameLength > size) break;
        NSString *name = [[NSString alloc] initWithBytes:b + at + 46 length:nameLength encoding:NSUTF8StringEncoding];
        at += 46 + nameLength + extra + comment;

        BOOL json = [name.lowercaseString hasSuffix:@".json"] && ![name hasPrefix:@"__MACOSX/"];
        if (!json || local + 30 > size || le(b + local, 4) != 0x04034b50) continue;
        size_t data = local + 30 + le(b + local + 26, 2) + le(b + local + 28, 2);
        if (data + packed > size || length > 1u << 30) continue;
        if (method == 0 && packed == length) {
            [files addObject:[zip subdataWithRange:NSMakeRange(data, packed)]];
        } else if (method == 8 && length) {
            NSData *out = [[zip subdataWithRange:NSMakeRange(data, packed)] decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];
            if (out.length == length) [files addObject:out];
        }
    }
    return files;
}

#pragma mark - the log

NSString *SGLogField(NSString *text) {
    if (!text) return @"";
    static NSCharacterSet *tabsAndLines;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ tabsAndLines = [NSCharacterSet characterSetWithCharactersInString:@"\t\r\n"]; });
    NSArray *parts = [text componentsSeparatedByCharactersInSet:tabsAndLines];
    return [parts componentsJoinedByString:@" "];
}

static NSString *lineOf(SGPlay *play) {
    return [NSString stringWithFormat:@"%lld\t%lld\t%@\t%@\t%@\t%@%@\n", play.end, play.ms, SGLogField(play.uri), SGLogField(play.title),
            SGLogField(play.artist), SGLogField(play.album), play.fromSpotify ? @"\tspotify" : @""];
}

static NSString *keyOf(SGPlay *play) {
    return [NSString stringWithFormat:@"%@\x1f%@", play.title.lowercaseString, play.artist.lowercaseString];
}

#pragma mark - which plays are the same

// A play as the pairing below reads it.
typedef struct {
    int64_t end, ms;
    BOOL minute;   // the basic export's: its end is cut to the minute, and it has no URI
    BOOL spotify;
    BOOL paired;
    NSUInteger index;
    __unsafe_unretained SGPlay *play;
} Candidate;

// How far apart two sources put the time listened to one play, at most: plays recorded before
// 2026-12-24 count the time that Spotify buffered as well.
static const int64_t kSameListen = 10000;

// Two songs that only share a title: other URIs, and artists of whom neither names the other. A song's single and album have
// other URIs as well, and the recorder adds the guests to the artist Spotify's export names. The basic export has no URI, and
// names a compilation's artist where the recorder has the song's, so there the times listened to must differ as well.
static BOOL otherSongs(const Candidate *a, const Candidate *b) {
    SGPlay *x = a->play, *y = b->play;
    if (x.uri.length && y.uri.length ? [x.uri isEqualToString:y.uri] : llabs(x.ms - y.ms) <= kSameListen) return NO;
    return ![x.artist localizedCaseInsensitiveContainsString:y.artist] && ![y.artist localizedCaseInsensitiveContainsString:x.artist];
}

static const int64_t kReach = 90;

static int64_t minuteOf(int64_t end) { return end - end % 60; }

static int byEnd(const void *a, const void *b) {
    const Candidate *x = a, *y = b;
    if (x->end != y->end) return x->end < y->end ? -1 : 1;
    return x->ms < y->ms ? -1 : x->ms > y->ms;
}

static int byMinute(const void *a, const void *b) {
    const Candidate *x = a, *y = b;
    int64_t m = minuteOf(x->end), n = minuteOf(y->end);
    if (m != n) return m < n ? -1 : 1;
    return x->ms < y->ms ? -1 : x->ms > y->ms;
}

// Pairs the plays that `order` calls equal, one with one; `shapes`: only a play cut to its minute with one that is not.
static void pairEqual(Candidate *have, size_t n, Candidate *in, size_t m, int (*order)(const void *, const void *), BOOL shapes) {
    qsort(have, n, sizeof *have, order);
    qsort(in, m, sizeof *in, order);
    for (size_t i = 0, from = 0; i < m; i++) {
        if (in[i].paired) continue;
        while (from < n && order(&have[from], &in[i]) < 0) from++;
        for (size_t k = from; k < n && order(&have[k], &in[i]) == 0; k++) {
            if (have[k].paired || (shapes && have[k].minute == in[i].minute) || otherSongs(&have[k], &in[i])) continue;
            have[k].paired = in[i].paired = YES;
            break;
        }
    }
}

// Moves the plays not paired yet to the front, by their ends, and counts them.
static size_t unpairedFirst(Candidate *all, size_t count) {
    size_t left = 0;
    for (size_t i = 0; i < count; i++) {
        if (all[i].paired) continue;
        Candidate other = all[left];
        all[left++] = all[i];
        all[i] = other;
    }
    qsort(all, left, sizeof *all, byEnd);
    return left;
}

// Pairs plays by their ends alone, in the order they were heard: as many pairs as there can be, so nothing counts twice,
// and of those the closest. Two of one shape of Spotify's are never the same play here: theirs would have been equal.
// Asked of plays each within kReach of the one before, so the table is a few plays wide.
static void pairNear(Candidate *have, size_t n, Candidate *in, size_t m) {
    if (!n || !m) return;
    size_t width = m + 1;
    int64_t *best = calloc((n + 1) * width, sizeof *best);
    // A pair is worth more than any distance can cost.
    int64_t (^worth)(size_t, size_t) = ^int64_t(size_t i, size_t j) {
        int64_t apart = llabs(have[i].end - in[j].end);
        if (apart > kReach || (have[i].spotify && in[j].spotify && have[i].minute == in[j].minute) || otherSongs(&have[i], &in[j])) return -1;
        // Anywhere in the minute the basic export names is no distance.
        if (have[i].minute != in[j].minute && minuteOf(have[i].end) == minuteOf(in[j].end)) apart = 0;
        return (1ll << 32) - apart;
    };
    for (size_t i = n; i-- > 0;) {
        for (size_t j = m; j-- > 0;) {
            int64_t value = worth(i, j), skip = MAX(best[(i + 1) * width + j], best[i * width + j + 1]);
            best[i * width + j] = value < 0 ? skip : MAX(skip, value + best[(i + 1) * width + j + 1]);
        }
    }
    for (size_t i = 0, j = 0; i < n && j < m;) {
        int64_t value = worth(i, j), now = best[i * width + j];
        if (value >= 0 && now == value + best[(i + 1) * width + j + 1]) {
            have[i++].paired = YES;
            in[j++].paired = YES;
        } else if (now == best[(i + 1) * width + j]) i++;
        else j++;
    }
    free(best);
}

// Marks the plays of `in` that `have` holds, all of one song.
static void pairPlays(Candidate *have, size_t n, Candidate *in, size_t m) {
    pairEqual(have, n, in, m, byEnd, NO);
    pairEqual(have, n, in, m, byMinute, YES);
    size_t left = unpairedFirst(have, n), asked = unpairedFirst(in, m);
    // A stretch at a time: the plays with no more than kReach from one to the next.
    for (size_t i = 0, j = 0; i < left && j < asked;) {
        size_t a = i, b = j;
        int64_t last = MIN(have[i].end, in[j].end);
        for (;;) {
            if (a < left && have[a].end - last <= kReach && (b == asked || have[a].end <= in[b].end)) last = have[a++].end;
            else if (b < asked && in[b].end - last <= kReach) last = in[b++].end;
            else break;
        }
        pairNear(have + i, a - i, in + j, b - j);
        i = a;
        j = b;
    }
}

static Candidate *candidatesOf(NSArray<SGPlay *> *plays) {
    Candidate *all = malloc(MAX(plays.count, 1) * sizeof *all);
    NSUInteger i = 0;
    for (SGPlay *play in plays) {
        // The basic export alone gives no URI, so its plays are known in a log from before the mark too.
        BOOL minute = !play.uri.length && play.end % 60 == 0;
        all[i] = (Candidate){play.end, play.ms, minute, minute || play.fromSpotify, NO, i, play};
        i++;
    }
    return all;
}

// Which song a play is of, for the pairing: its title, as the basic export has no URI and both name the album's artist where
// the recorder has the track's; titles that came with one URI are one. otherSongs keeps two songs of one title apart where it can.
@interface SGPlaySongs : NSObject
- (void)learn:(SGPlay *)play;
- (NSString *)songOf:(SGPlay *)play;
@end

@implementation SGPlaySongs {
    NSMutableDictionary<NSString *, NSString *> *_nameOfURI, *_same;
}

- (instancetype)init {
    if ((self = [super init])) {
        _nameOfURI = [NSMutableDictionary dictionary];
        _same = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSString *)rootOf:(NSString *)name {
    for (NSString *next; (next = _same[name]);) name = next;
    return name;
}

- (void)learn:(SGPlay *)play {
    if (!play.uri.length) return;
    NSString *name = [self rootOf:play.title.lowercaseString], *known = _nameOfURI[play.uri];
    if (!known) {
        _nameOfURI[play.uri] = name;
        return;
    }
    known = [self rootOf:known];
    if (![known isEqualToString:name]) _same[name] = known;
}

- (NSString *)songOf:(SGPlay *)play { return [self rootOf:play.title.lowercaseString]; }
@end

// The rows of files of one shape, each play once: exports can overlap, and a play in two of them is the same row. Two equal
// rows of one file are two plays when their end is a whole minute, as a short song's are, and one written twice when not.
static NSArray<SGPlay *> *playsOnce(NSArray<NSArray<SGPlay *> *> *files) {
    NSMutableArray<SGPlay *> *plays = [NSMutableArray array];
    NSCountedSet<NSString *> *kept = [NSCountedSet set];
    for (NSArray<SGPlay *> *file in files) {
        NSCountedSet<NSString *> *here = [NSCountedSet set];
        for (SGPlay *play in file) {
            NSString *row = [NSString stringWithFormat:@"%lld\x1f%lld\x1f%@", play.end, play.ms, keyOf(play)];
            if (play.uri.length && [here containsObject:row]) continue;
            [here addObject:row];
            if ([here countForObject:row] <= [kept countForObject:row]) continue;
            [kept addObject:row];
            [plays addObject:play];
        }
    }
    return plays;
}

static NSMutableArray<SGPlay *> *playsAt(NSString *path) {
    NSMutableArray<SGPlay *> *plays = [NSMutableArray array];
    // Line by line: an append cut short inside a letter spoils its own line, not the whole file.
    NSData *data = [NSData dataWithContentsOfFile:path];
    const char *at = data.bytes, *end = at + data.length;
    while (at < end) {
        const char *stop = memchr(at, '\n', end - at) ?: end;
        NSString *line = [[NSString alloc] initWithBytes:at length:stop - at encoding:NSUTF8StringEncoding];
        at = stop + 1;
        NSArray<NSString *> *f = [line componentsSeparatedByString:@"\t"];
        if (f.count < 6) continue;
        SGPlay *play = [SGPlay new];
        play.end = f[0].longLongValue;
        play.ms = f[1].longLongValue;
        play.uri = f[2];
        play.title = f[3];
        play.artist = f[4];
        play.album = f[5];
        play.fromSpotify = f.count > 6;
        [plays addObject:play];
    }
    return plays;
}

void SGAppendText(NSString *text, NSString *path) {
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    FILE *file = fopen(path.fileSystemRepresentation, "a+");
    if (!file) return;
    // After an append cut short, the first new play must not land on its line.
    BOOL cut = !fseek(file, -1, SEEK_END) && fgetc(file) != '\n';
    fseek(file, 0, SEEK_END);
    if (cut) fputc('\n', file);
    fputs(text.UTF8String, file);
    fclose(file);
}

@implementation SGPlayLog {
    NSString *_path;
    NSMutableArray<SGPlay *> *_plays;   // _queue's alone, nil until withPlays or merge needs them
    NSArray<SGPlay *> *_extra;   // _queue's alone: what others adds to _plays, nil until asked for
    dispatch_queue_t _queue;
}

- (instancetype)initWithPath:(NSString *)path {
    if ((self = [super init])) {
        _path = [path copy];
        // The page waits on it.
        _queue = dispatch_queue_create("vitrine.listeningstats.log",
                                       dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    }
    return self;
}

// On _queue.
- (NSMutableArray<SGPlay *> *)keptPlays {
    if (!_plays) _plays = playsAt(_path);
    return _plays;
}

- (void)withPlays:(void (^)(NSArray<SGPlay *> *plays))use {
    SGOtherPlays *others = _countsOthers && _countsOthers() ? _others : nil;
    dispatch_async(_queue, ^{
        NSArray<SGPlay *> *plays = [self keptPlays];
        if (others && !self->_extra) self->_extra = [others playsBeside:plays];
        use(others && self->_extra.count ? [plays arrayByAddingObjectsFromArray:self->_extra] : plays);
    });
}

- (void)read:(void (^)(NSArray<SGPlay *> *plays))done {
    dispatch_async(_queue, ^{
        NSArray<SGPlay *> *plays = self->_plays ? [self->_plays copy] : playsAt(self->_path);
        dispatch_async(dispatch_get_main_queue(), ^{ done(plays); });
    });
}

- (void)flush {
    dispatch_sync(_queue, ^{});
}

// Not loaded for it: a play ending should not read the whole log.
- (void)record:(SGPlay *)play {
    _changes++;
    dispatch_async(_queue, ^{
        [self->_plays addObject:play];
        self->_extra = nil;
        SGAppendText(lineOf(play), self->_path);
    });
}

- (void)merge:(NSArray<NSArray<SGPlay *> *> *)files then:(void (^)(NSUInteger added))done {
    _changes++;
    dispatch_async(_queue, ^{
        NSUInteger added = [self mergeNow:files];
        self->_extra = nil;
        dispatch_async(dispatch_get_main_queue(), ^{ done(added); });
    });
}

// On _queue.
- (NSUInteger)mergeNow:(NSArray<NSArray<SGPlay *> *> *)files {
    NSMutableArray<SGPlay *> *plays = [self keptPlays];
    // Within a batch every play is another one, so each is asked of the log on its own: the mod's own exports, then Spotify's
    // extended files together, which say more of a play, then the basic ones.
    NSMutableArray<NSArray<SGPlay *> *> *batches = [NSMutableArray array], *extended = [NSMutableArray array], *basic = [NSMutableArray array];
    SGPlaySongs *songs = [SGPlaySongs new];
    for (SGPlay *play in plays) [songs learn:play];
    for (NSArray<SGPlay *> *file in files) {
        SGPlay *first = file.firstObject;
        if (!first) continue;
        if (!first.fromSpotify) [batches addObject:playsOnce(@[file])];
        else [first.uri.length ? extended : basic addObject:file];
        for (SGPlay *play in file) [songs learn:play];
    }
    [batches addObject:playsOnce(extended)];
    [batches addObject:playsOnce(basic)];

    NSMutableDictionary<NSString *, NSMutableArray<SGPlay *> *> *had = [NSMutableDictionary dictionary];
    void (^file)(NSMutableDictionary *, SGPlay *) = ^(NSMutableDictionary *into, SGPlay *play) {
        NSString *song = [songs songOf:play];
        if (!into[song]) into[song] = [NSMutableArray array];
        [into[song] addObject:play];
    };
    for (SGPlay *play in plays) file(had, play);

    NSUInteger before = plays.count;
    for (NSArray<SGPlay *> *batch in batches) {
        NSMutableDictionary<NSString *, NSMutableArray<SGPlay *> *> *asked = [NSMutableDictionary dictionary];
        for (SGPlay *play in batch) file(asked, play);
        NSMutableSet<SGPlay *> *known = [NSMutableSet set];
        for (NSString *song in asked) {
            if (!had[song]) continue;
            Candidate *have = candidatesOf(had[song]), *in = candidatesOf(asked[song]);
            pairPlays(have, had[song].count, in, asked[song].count);
            for (NSUInteger i = 0; i < asked[song].count; i++) if (in[i].paired) [known addObject:asked[song][in[i].index]];
            free(have);
            free(in);
        }
        for (SGPlay *play in batch) {
            if ([known containsObject:play]) continue;
            [plays addObject:play];
            file(had, play);
        }
    }
    NSMutableString *text = [NSMutableString string];
    for (NSUInteger i = before; i < plays.count; i++) [text appendString:lineOf(plays[i])];
    if (text.length) SGAppendText(text, _path);
    return plays.count - before;
}

- (void)erase {
    _changes++;
    dispatch_async(_queue, ^{
        [NSFileManager.defaultManager removeItemAtPath:self->_path error:nil];
        self->_plays = [NSMutableArray array];
        self->_extra = nil;
        [self->_others eraseAt:(int64_t)time(NULL)];
    });
}

- (void)forget {
    dispatch_async(_queue, ^{
        self->_plays = nil;
        self->_extra = nil;
        [self->_others forget];
    });
}

- (void)withOthers:(BOOL (^)(SGOtherPlays *others))use then:(void (^)(BOOL changed))done {
    dispatch_async(_queue, ^{
        BOOL changed = use(self->_others);
        if (changed) self->_extra = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (changed) self->_changes++;
            if (done) done(changed);
        });
    });
}

@end
