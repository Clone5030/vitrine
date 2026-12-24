#import "SGStats.h"

@implementation SGStatEntry
@end

@implementation SGStats
@end

enum { kTracks, kArtists, kAlbums, kLists };
static const int64_t kDay = 86400;

// How the places over a period are stepped through. A list counts what is on record by its day, so the first of them waits
// until `warm` seconds of history lie before it: a list of two plays says nothing about where a song stood.
typedef struct { int64_t step, warm; int steps; } Steps;

static Steps stepsOver(int64_t length) {
    if (length == 7) return (Steps){kDay, 7 * kDay, 7};
    if (length == 30) return (Steps){5 * kDay, 7 * kDay, 6};
    return (Steps){365 * kDay / 12, 30 * kDay, 12};
}

// A play with its track, artist and album as numbers, so that a day's list is added up without a string looked at.
typedef struct { int64_t end, ms; int32_t in[kLists]; } Row;
typedef struct { int64_t plays, ms; } Sum;

static int byEnd(const void *a, const void *b) {
    int64_t x = ((const Row *)a)->end, y = ((const Row *)b)->end;
    return x < y ? -1 : x > y;
}

// Numbers the names there are, letter case aside. A name is lowercased once, not at each of its plays.
@interface SGNames : NSObject
- (int64_t)numberOf:(NSString *)name;
@end

@implementation SGNames {
    NSMutableDictionary<NSString *, NSNumber *> *_written, *_lowered;
}

- (instancetype)init {
    if ((self = [super init])) {
        _written = [NSMutableDictionary dictionary];
        _lowered = [NSMutableDictionary dictionary];
    }
    return self;
}

- (int64_t)numberOf:(NSString *)name {
    NSNumber *known = _written[name];
    if (!known) {
        NSString *lowered = name.lowercaseString;
        known = _lowered[lowered] ?: @(_lowered.count);
        _written[name] = _lowered[lowered] = known;
    }
    return known.longLongValue;
}

@end

// The number of the line that is `name` by `artist`, a new one when there is none.
static int32_t lineOf(NSMutableDictionary<NSNumber *, NSNumber *> *lines, NSMutableArray<SGStatEntry *> *entries, int64_t name,
                      int64_t artist, NSString *written, NSString *detail) {
    NSNumber *key = @(name << 32 | artist), *known = lines[key];
    if (known) return known.intValue;
    SGStatEntry *entry = [SGStatEntry new];
    entry.name = written;
    entry.detail = detail;
    lines[key] = @(entries.count);
    [entries addObject:entry];
    return (int32_t)entries.count - 1;
}

static void add(Sum *const *sums, const Row *row, int sign) {
    for (int list = 0; list < kLists; list++) {
        if (row->in[list] < 0) continue;
        sums[list][row->in[list]].plays += sign;
        sums[list][row->in[list]].ms += sign * row->ms;
    }
}

// What a list goes by first, and what it goes by between equals: the plays and the time listened to, or the other way around.
static int64_t valueOf(Sum sum, BOOL byTime) { return byTime ? sum.ms : sum.plays; }

static BOOL before(const Sum *sums, NSArray<SGStatEntry *> *entries, BOOL byTime, NSUInteger a, NSUInteger b) {
    int64_t x = valueOf(sums[a], byTime), y = valueOf(sums[b], byTime);
    if (x != y) return x > y;
    x = valueOf(sums[a], !byTime), y = valueOf(sums[b], !byTime);
    if (x != y) return x > y;
    NSComparisonResult order = [entries[a].name localizedCaseInsensitiveCompare:entries[b].name];
    return order == NSOrderedSame ? a < b : order == NSOrderedAscending;
}

static NSArray<NSNumber *> *topOf(const Sum *sums, NSArray<SGStatEntry *> *entries, BOOL byTime, NSUInteger top) {
    NSMutableArray<NSNumber *> *played = [NSMutableArray array];
    for (NSUInteger i = 0; i < entries.count; i++) if (sums[i].plays) [played addObject:@(i)];
    [played sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        if (a == b || a.integerValue == b.integerValue) return NSOrderedSame;
        return before(sums, entries, byTime, a.unsignedIntegerValue, b.unsignedIntegerValue) ? NSOrderedAscending : NSOrderedDescending;
    }];
    return [played subarrayWithRange:NSMakeRange(0, MIN(top, played.count))];
}

static NSUInteger placeOf(NSUInteger one, const Sum *sums, NSArray<SGStatEntry *> *entries, BOOL byTime) {
    if (!sums[one].plays) return 0;
    NSUInteger place = 1, count = entries.count;
    for (NSUInteger i = 0; i < count; i++) {
        if (valueOf(sums[i], byTime) < valueOf(sums[one], byTime) || i == one) continue;
        if (before(sums, entries, byTime, i, one)) place++;
    }
    return place;
}

// `first` is the oldest play on record, `reached` the oldest that counts on any of the days. After a year without plays the
// lists begin again with the first new one, so no day is taken before it.
static NSArray<NSNumber *> *daysOver(int64_t length, int64_t now, int64_t first, int64_t reached, int64_t *from) {
    Steps steps = stepsOver(length);
    int64_t start = MAX(first + steps.warm, reached);
    if (!length) {
        steps.warm = 14 * kDay;
        start = first + steps.warm;
        *from = start + 14 * kDay;
        if (now < *from) return nil;
        steps.step = (now - start) / steps.steps;
    }
    *from = start + 2 * steps.step;
    NSMutableArray<NSNumber *> *days = [NSMutableArray array];
    for (int i = steps.steps; i >= 0; i--) if (now - i * steps.step >= start) [days addObject:@(now - i * steps.step)];
    return days.count >= 3 ? days : nil;
}

// Tracks go by title and artist rather than URI: the basic export has no URIs, and a track's URI can
// differ between its single and its album.
SGStats *SGStatsOver(NSArray<SGPlay *> *plays, int64_t length, SGSpan span, int64_t now, NSUInteger top, BOOL byTime) {
    BOOL hasDays = !length || length == 7 || length == 30 || length == 365;
    // The list of a day before counts as long a stretch up to that day.
    int64_t since = span.from, window = length ? now - since : 0, reach = length && hasDays ? since - length * kDay : since;
    int64_t first = INT64_MAX, reached = INT64_MAX;
    NSMutableArray<SGStatEntry *> *entries[kLists];
    NSMutableDictionary<NSNumber *, NSNumber *> *lines[kLists];
    for (int list = 0; list < kLists; list++) {
        entries[list] = [NSMutableArray array];
        lines[list] = [NSMutableDictionary dictionary];
    }
    SGNames *names = [SGNames new];
    Row *rows = malloc(MAX(plays.count, 1) * sizeof *rows);
    size_t count = 0;
    SGStats *stats = [SGStats new];
    for (SGPlay *play in plays) {
        if (play.end >= span.to) continue;
        first = MIN(first, play.end);
        if (play.end < reach) continue;
        reached = MIN(reached, play.end);
        int64_t artist = [names numberOf:play.artist];
        Row *row = &rows[count++];
        row->end = play.end;
        row->ms = play.ms;
        row->in[kTracks] = lineOf(lines[kTracks], entries[kTracks], [names numberOf:play.title], artist, play.title, play.artist);
        row->in[kArtists] = lineOf(lines[kArtists], entries[kArtists], artist, 0, play.artist, nil);
        row->in[kAlbums] = play.album.length ? lineOf(lines[kAlbums], entries[kAlbums], [names numberOf:play.album], artist, play.album, play.artist) : -1;
        if (play.end < since) continue;
        stats.plays++;
        stats.ms += play.ms;
    }
    qsort(rows, count, sizeof *rows, byEnd);

    int64_t from = 0;
    stats.days = hasDays && plays.count ? daysOver(length, now, first, reached, &from) : nil;
    stats.daysFrom = from;

    // The list as it stands now, the plays of the period added up; then as it stood on each day, each day's plays put in and
    // those too old for it taken out.
    Sum *sums[kLists];
    NSArray<NSNumber *> *tops[kLists];
    for (int list = 0; list < kLists; list++) sums[list] = calloc(MAX(entries[list].count, 1), sizeof(Sum));
    for (size_t i = 0; i < count; i++) if (rows[i].end >= since) add(sums, &rows[i], 1);
    for (int list = 0; list < kLists; list++) {
        NSMutableArray<SGStatEntry *> *best = [NSMutableArray array];
        tops[list] = topOf(sums[list], entries[list], byTime, top);
        for (NSNumber *number in tops[list]) {
            SGStatEntry *entry = entries[list][number.unsignedIntegerValue];
            entry.plays = (NSUInteger)sums[list][number.unsignedIntegerValue].plays;
            entry.ms = sums[list][number.unsignedIntegerValue].ms;
            entry.places = entry.valuesThen = @[];
            [best addObject:entry];
        }
        if (list == kTracks) stats.tracks = best;
        else if (list == kArtists) stats.artists = best;
        else stats.albums = best;
        memset(sums[list], 0, entries[list].count * sizeof(Sum));
    }
    size_t in = 0, out = 0;
    for (NSNumber *day in stats.days) {
        // A clock put back leaves plays that end after now; the list above has them.
        int64_t end = day == stats.days.lastObject ? INT64_MAX : day.longLongValue;
        for (; in < count && rows[in].end <= end; in++) add(sums, &rows[in], 1);
        if (length) for (; out < in && rows[out].end < day.longLongValue - window; out++) add(sums, &rows[out], -1);
        for (int list = 0; list < kLists; list++) {
            for (NSNumber *number in tops[list]) {
                NSUInteger one = number.unsignedIntegerValue;
                SGStatEntry *entry = entries[list][one];
                entry.places = [entry.places arrayByAddingObject:@(placeOf(one, sums[list], entries[list], byTime))];
                entry.valuesThen = [entry.valuesThen arrayByAddingObject:@(valueOf(sums[list][one], byTime))];
            }
        }
    }
    for (int list = 0; list < kLists; list++) free(sums[list]);
    free(rows);
    return stats;
}
