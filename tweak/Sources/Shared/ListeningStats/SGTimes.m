#import "SGTimes.h"

static const int64_t kDay = 86400;
enum { kMostDays = 45, kMostMonths = 24 };   // as many bars as are drawn before the next larger step

@implementation SGTimes
@end

@implementation SGOneStats
@end

NSCalendar *SGTimesCalendar(void) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = NSTimeZone.localTimeZone;
    calendar.firstWeekday = NSCalendar.currentCalendar.firstWeekday;
    return calendar;
}

NSArray<NSNumber *> *SGWeekdayOrder(NSCalendar *calendar) {
    NSMutableArray<NSNumber *> *order = [NSMutableArray array];
    for (NSUInteger i = 0; i < 7; i++) [order addObject:@((calendar.firstWeekday - 1 + i) % 7)];
    return order;
}

static NSDate *dateOf(int64_t seconds) { return [NSDate dateWithTimeIntervalSince1970:seconds]; }
static int64_t secondsOf(NSDate *date) { return (int64_t)floor(date.timeIntervalSince1970); }

static int64_t dayStart(int64_t at, NSCalendar *calendar) { return secondsOf([calendar startOfDayForDate:dateOf(at)]); }

static int64_t moved(int64_t at, NSInteger days, NSCalendar *calendar) {
    return secondsOf([calendar dateByAddingUnit:NSCalendarUnitDay value:days toDate:dateOf(at) options:0]);
}

SGSpan SGSpanOfPastDays(NSInteger days, int64_t now, NSCalendar *calendar) {
    if (!days) return (SGSpan){INT64_MIN, INT64_MAX};
    // The start of the day again: where the clock changes at midnight, a day begins at one.
    return (SGSpan){dayStart(moved(dayStart(now, calendar), 1 - days, calendar), calendar), INT64_MAX};
}

SGSpan SGSpanOfDays(int64_t first, int64_t last, NSCalendar *calendar) {
    return (SGSpan){dayStart(first, calendar), dayStart(moved(dayStart(last, calendar), 1, calendar), calendar)};
}

NSInteger SGSpanDays(SGSpan span, int64_t now, NSCalendar *calendar) {
    int64_t last = MAX(span.from, MIN(span.to - 1, now));
    return [calendar components:NSCalendarUnitDay fromDate:[calendar startOfDayForDate:dateOf(span.from)]
                         toDate:[calendar startOfDayForDate:dateOf(last)] options:0].day + 1;
}

SGSpan SGSpanBefore(SGSpan span, int64_t now, NSCalendar *calendar) {
    NSInteger days = SGSpanDays(span, now, calendar);
    return (SGSpan){dayStart(moved(span.from, -days, calendar), calendar), moved(MIN(span.to, now), -days, calendar)};
}

#pragma mark - the bars

// Where each day, month or year from `from` to `now` starts, the first of them at `from`: the smallest step from `least` on
// that does not make too many.
static NSArray<NSNumber *> *startsOf(int64_t from, int64_t now, SGStep least, NSCalendar *calendar, SGStep *step) {
    NSCalendarUnit units[] = {NSCalendarUnitDay, NSCalendarUnitMonth, NSCalendarUnitYear};
    NSUInteger most[] = {kMostDays, kMostMonths, NSUIntegerMax};
    for (SGStep unit = least; ; unit++) {
        NSMutableArray<NSNumber *> *starts = [NSMutableArray arrayWithObject:@(from)];
        NSDate *first;
        [calendar rangeOfUnit:units[unit] startDate:&first interval:NULL forDate:dateOf(from)];
        for (NSInteger i = 1; starts.count <= most[unit]; i++) {
            int64_t next = dayStart(secondsOf([calendar dateByAddingUnit:units[unit] value:i toDate:first options:0]), calendar);
            if (next > now) break;
            [starts addObject:@(next)];
        }
        if (starts.count > most[unit]) continue;
        *step = unit;
        return starts;
    }
}

// The last of the starts that is not after `at`.
static NSUInteger partOf(int64_t at, const int64_t *starts, NSUInteger count) {
    NSUInteger low = 0, high = count;
    while (high - low > 1) {
        NSUInteger middle = (low + high) / 2;
        if (starts[middle] <= at) low = middle;
        else high = middle;
    }
    return low;
}

static int64_t *copied(NSArray<NSNumber *> *numbers) {
    int64_t *all = malloc(MAX(numbers.count, 1) * sizeof *all);
    for (NSUInteger i = 0; i < numbers.count; i++) all[i] = numbers[i].longLongValue;
    return all;
}

static NSArray<NSNumber *> *numbersOf(const int64_t *all, NSUInteger count) {
    NSMutableArray<NSNumber *> *numbers = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) [numbers addObject:@(all[i])];
    return numbers;
}

// Seconds since 1970 as the clock on the wall has them. The offset is asked once for each quarter of an hour, as a time
// zone changes on none of the minutes between, and plays lie close together in the log.
typedef struct { int64_t quarter, offset; } Wall;

static int64_t wallTime(int64_t at, NSTimeZone *zone, Wall *wall) {
    int64_t quarter = at / 900;
    if (quarter != wall->quarter) *wall = (Wall){quarter, [zone secondsFromGMTForDate:dateOf(at)]};
    return at + wall->offset;
}

// 1 January 1970 was a Thursday, the fifth from Sunday.
static NSInteger weekdayOf(int64_t day) { return (NSInteger)(((day + 4) % 7 + 7) % 7); }

static int64_t dayOf(int64_t wall) { return wall >= 0 ? wall / kDay : (wall - kDay + 1) / kDay; }

SGTimes *SGTimesOver(NSArray<SGPlay *> *plays, SGSpan span, int64_t now, NSCalendar *calendar) {
    SGTimes *times = [SGTimes new];
    int64_t oldest = INT64_MAX;
    for (SGPlay *play in plays) oldest = MIN(oldest, play.end);
    BOOL all = span.from == INT64_MIN;
    if (all && !plays.count) return times;
    SGSpan before = all ? (SGSpan){0, 0} : SGSpanBefore(span, now, calendar);
    times.compared = !all && oldest <= before.from;

    // Nothing was on record before the oldest play, so weekdays without any are not averaged over.
    int64_t begin = all ? oldest : span.from, end = MAX(begin, MIN(span.to - 1, now));
    SGStep step;
    times.starts = startsOf(begin, end, SGStepDay, calendar, &step);
    times.step = step;
    NSUInteger count = times.starts.count;
    int64_t *starts = copied(times.starts), *parts = calloc(count, sizeof *parts), hours[24] = {0}, weekdays[7] = {0};
    Wall wall = {INT64_MIN, 0};
    NSTimeZone *zone = calendar.timeZone;
    for (SGPlay *play in plays) {
        if (!all && play.end >= before.from && play.end < before.to) {
            times.playsBefore++;
            times.msBefore += play.ms;
        }
        if (play.end < span.from || play.end >= span.to) continue;
        times.plays++;
        times.ms += play.ms;
        int64_t at = wallTime(play.end, zone, &wall), day = dayOf(at);
        hours[(at - day * kDay) / 3600] += play.ms;
        weekdays[weekdayOf(day)] += play.ms;
        parts[partOf(play.end, starts, count)] += play.ms;
    }
    int64_t from = dayOf(wallTime(MAX(begin, MIN(oldest, end)), zone, &wall)), to = dayOf(wallTime(end, zone, &wall));
    for (int i = 0; i < 7; i++) {
        // How many of the days from `from` to `to` are this weekday.
        int64_t first = from + (i - weekdayOf(from) + 7) % 7, days = first > to ? 0 : (to - first) / 7 + 1;
        if (days) weekdays[i] /= days;
    }
    times.hours = numbersOf(hours, 24);
    times.weekdays = numbersOf(weekdays, 7);
    times.parts = numbersOf(parts, count);
    free(starts);
    free(parts);
    return times;
}

#pragma mark - one song, artist or album

// Whether a name is `wanted`, letter case aside. A name is lowercased once, not at each of its plays.
@interface SGSameName : NSObject
- (instancetype)initWithName:(NSString *)name;
- (BOOL)is:(NSString *)name;
@end

@implementation SGSameName {
    NSString *_wanted;
    NSMutableDictionary<NSString *, NSNumber *> *_known;
}

- (instancetype)initWithName:(NSString *)name {
    if ((self = [super init])) {
        _wanted = name.lowercaseString;
        _known = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)is:(NSString *)name {
    NSNumber *known = _known[name];
    if (!known) known = _known[name] = @([name.lowercaseString isEqualToString:_wanted]);
    return known.boolValue;
}

@end

// The last play of a song by its URI.
static SGPlay *playOf(NSString *uri, NSArray<SGPlay *> *plays) {
    if (!uri.length) return nil;
    SGPlay *last;
    for (SGPlay *play in plays) if ((!last || play.end > last.end) && [play.uri isEqualToString:uri]) last = play;
    return last;
}

// The artist in the log whom `credit` names, alone or before others ("Tyler, The Creator, Kali Uchis"): the longest that fits.
// A menu can say what the album is before that ("Single • Artist").
static NSString *firstArtist(NSString *credit, NSArray<SGPlay *> *plays) {
    credit = [credit componentsSeparatedByString:@" • "].lastObject;
    NSString *all = [credit stringByAppendingString:@", "].lowercaseString, *found;
    if ([credit rangeOfString:@", "].location == NSNotFound) return credit;
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (SGPlay *play in plays) {
        if (play.artist.length <= found.length || [seen containsObject:play.artist]) continue;
        [seen addObject:play.artist];
        if ([all hasPrefix:[play.artist stringByAppendingString:@", "].lowercaseString]) found = play.artist;
    }
    return found ?: credit;
}

SGOneStats *SGStatsOfOne(NSArray<SGPlay *> *plays, SGStatKind kind, NSString *uri, NSString *name, NSString *artist, int64_t now, NSCalendar *calendar, NSUInteger top) {
    SGPlay *known = kind == SGStatTrack ? playOf(uri, plays) : nil;
    if (known.title.length && known.artist.length) {
        name = known.title;
        artist = known.artist;
    } else if (kind != SGStatArtist) artist = firstArtist(artist, plays);
    SGSameName *names = [[SGSameName alloc] initWithName:name], *artists = [[SGSameName alloc] initWithName:kind == SGStatArtist ? name : artist];
    SGOneStats *one = [SGOneStats new];
    one.name = name;
    one.artist = artist;
    NSMutableArray<SGPlay *> *its = [NSMutableArray array];
    int64_t since = INT64_MAX, first = INT64_MAX, last = INT64_MIN;
    for (SGPlay *play in plays) {
        since = MIN(since, play.end);
        if (![artists is:play.artist]) continue;
        if (kind != SGStatArtist && ![names is:kind == SGStatTrack ? play.title : play.album]) continue;
        [its addObject:play];
        one.plays++;
        one.ms += play.ms;
        first = MIN(first, play.end);
        last = MAX(last, play.end);
    }
    one.since = plays.count ? since : 0;
    if (!its.count) return one;
    one.first = first;
    one.last = last;
    SGStep step;
    one.starts = startsOf(first, MAX(now, last), SGStepMonth, calendar, &step);
    one.step = step;
    NSUInteger count = one.starts.count;
    int64_t *starts = copied(one.starts), *parts = calloc(count, sizeof *parts);
    for (SGPlay *play in its) parts[partOf(play.end, starts, count)]++;
    one.parts = numbersOf(parts, count);
    free(starts);
    free(parts);
    if (kind != SGStatTrack) one.tracks = SGStatsOver(its, -1, (SGSpan){INT64_MIN, INT64_MAX}, now, top, NO).tracks;
    return one;
}

#pragma mark - the plays day by day

@implementation SGPlayDay
@end

NSArray<SGPlayDay *> *SGPlaysByDay(NSArray<SGPlay *> *plays, NSCalendar *calendar) {
    // Turned around first, so that of two plays of one second, or of one minute of the basic export, the later in the log leads.
    NSArray<SGPlay *> *newest = [plays.reverseObjectEnumerator.allObjects sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(SGPlay *a, SGPlay *b) {
        return a.end > b.end ? NSOrderedAscending : a.end < b.end ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableArray<SGPlayDay *> *days = [NSMutableArray array];
    for (NSUInteger from = 0; from < newest.count;) {
        SGPlayDay *day = [SGPlayDay new];
        day.start = dayStart(newest[from].end, calendar);
        NSUInteger to = from + 1;
        while (to < newest.count && newest[to].end >= day.start) to++;
        day.plays = [newest subarrayWithRange:NSMakeRange(from, to - from)];
        [days addObject:day];
        from = to;
    }
    return days;
}

NSString *SGSongKey(SGPlay *play) { return [NSString stringWithFormat:@"%@\t%@", play.title, play.artist].lowercaseString; }

NSDictionary<NSString *, NSString *> *SGSongAddresses(NSArray<SGPlay *> *plays) {
    NSMutableDictionary<NSString *, NSString *> *addresses = [NSMutableDictionary dictionary];
    for (SGPlay *play in plays) if (play.uri.length) addresses[SGSongKey(play)] = play.uri;
    return addresses;
}
