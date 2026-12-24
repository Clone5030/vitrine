#import "SGDJMemory.h"
#import "SGDJShow.h"
#import "Shared/ListeningStats/SGPlayLog.h"

static NSArray *last(NSArray *all, NSUInteger most) { return all.count > most ? [all subarrayWithRange:NSMakeRange(all.count - most, most)] : all; }

#pragma mark - What it said

NSArray<NSArray<NSString *> *> *SGDJSaidAlso(NSArray<NSArray<NSString *> *> *said, NSArray<NSString *> *lines) {
    NSMutableArray *all = [NSMutableArray arrayWithArray:said.count ? said : @[@[]]];
    all[all.count - 1] = [all.lastObject arrayByAddingObjectsFromArray:lines ?: @[]];
    return all;
}

NSArray<NSArray<NSString *> *> *SGDJSaidOfSet(NSArray<NSArray<NSString *> *> *said, NSArray<NSString *> *lines) {
    said = SGDJSaidAlso(said, lines);
    return said.lastObject.count ? last([said arrayByAddingObject:@[]], SGDJSaidSets + 1) : said;
}

NSArray<NSString *> *SGDJSaidLines(NSArray<NSArray<NSString *> *> *said) {
    NSMutableArray *lines = [NSMutableArray array];
    for (NSArray *one in said) [lines addObjectsFromArray:one];
    return lines;
}

#pragma mark - More and less

BOOL SGDJLeans(SGDJSource *source) { return source.seed || !([source.uri isEqualToString:SGDJRequested] || [source.uri isEqualToString:SGDJTasters]); }

NSArray<NSDictionary *> *SGDJTapped(NSArray<NSDictionary *> *taps, BOOL more, SGDJSource *source, BOOL guest, double now) {
    NSMutableDictionary *tap = [@{@"at": @(now), @"more": @(more), @"source": source.uri} mutableCopy];
    BOOL request = [source.uri isEqualToString:SGDJRequested];
    if (!request) tap[@"kind"] = @(source.kind);
    else if (source.seed) {
        tap[@"source"] = SGDJStation(source.seed);
        if (more) tap[@"kind"] = @(SGDJKindRadio);
    }
    tap[@"seed"] = source.seed;
    tap[@"name"] = source.seedName;
    if (guest) tap[@"guest"] = @YES;
    return last([taps ?: @[] arrayByAddingObject:tap], SGDJKeptTaps);
}

void SGDJSteer(NSMutableArray<SGDJSource *> *sources, NSArray<NSDictionary *> *taps, NSArray<NSNumber *> *began, BOOL guest, double now) {
    for (SGDJSource *source in sources) {
        source.held = NO;
        source.leaning = 0;
    }
    NSMutableSet *told = [NSMutableSet set];   // the kinds, and the sources of requests, that a newer tap was about
    BOOL leans = NO;
    for (NSDictionary *tap in taps.reverseObjectEnumerator) {
        double at = [tap[@"at"] doubleValue];
        NSNumber *kind = tap[@"kind"];
        // One from after now was made before the clock was set back.
        if (at > now || now - at > SGDJTapHolds || [told containsObject:kind ?: tap[@"source"]] || [told containsObject:tap[@"source"]] || ([tap[@"guest"] boolValue] && !guest)) continue;
        [told addObject:kind ?: tap[@"source"]];
        BOOL more = [tap[@"more"] boolValue];
        if (more && leans) continue;
        leans |= more;
        NSUInteger since = 0;
        for (NSNumber *one in began) since += one.doubleValue > at;
        if (more && since < SGDJLeaningSets && kind.integerValue == SGDJKindRadio && tap[@"seed"] && ![[sources valueForKey:@"uri"] containsObject:tap[@"source"]]) {
            SGDJSource *radio = [SGDJSource source:tap[@"source"] kind:SGDJKindRadio];
            radio.seed = tap[@"seed"];
            radio.seedName = tap[@"name"];
            [sources addObject:radio];
        }
        for (SGDJSource *source in sources) {
            BOOL itself = [source.uri isEqualToString:tap[@"source"]], from = [source.from isEqualToString:tap[@"source"]], alike = kind && source.kind == kind.integerValue;
            if (!more) source.held |= !source.leaning && (alike || from || itself);
            else if (since < SGDJLeaningSets && !source.held) source.leaning = itself ? 3 : from ? 2 : alike;
        }
    }
}

#pragma mark - The last sets

NSArray<NSDictionary *> *SGDJKeptOf(NSArray<SGDJSet *> *sets) {
    NSMutableArray *kept = [NSMutableArray array];
    for (SGDJSet *set in sets) {
        NSMutableDictionary *one = [@{@"songs": set.songs, @"source": set.source.uri, @"kind": @(set.source.kind), @"asked": @(set.asked), @"began": @(set.began)} mutableCopy];
        if (set.tasters) one[@"tasters"] = @YES;
        one[@"seed"] = set.source.seed;
        one[@"named"] = [set.source.named filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", set.songs]];
        one[@"from"] = set.source.from;
        one[@"account"] = set.account;
        one[@"reason"] = set.reason;
        one[@"names"] = set.names;
        [kept addObject:one];
    }
    return kept;
}

NSArray<SGDJSet *> *SGDJSetsIn(NSArray<NSDictionary *> *kept) {
    NSMutableArray *sets = [NSMutableArray array];
    for (NSDictionary *one in kept) {
        SGDJSet *set = [SGDJSet new];
        set.source = [SGDJSource source:one[@"source"] kind:[one[@"kind"] integerValue]];
        set.source.seed = one[@"seed"];
        set.source.from = one[@"from"];
        set.source.named = one[@"named"];
        set.songs = one[@"songs"];
        set.asked = [one[@"asked"] boolValue];
        set.tasters = [one[@"tasters"] boolValue];
        set.began = [one[@"began"] doubleValue];
        set.account = one[@"account"];
        set.reason = one[@"reason"];
        set.names = one[@"names"];
        set.source.seedName = set.names[@"seed"];
        [sets addObject:set];
    }
    return sets;
}

#pragma mark - A request

NSDictionary *SGDJRequestKept(SGDJSource *request, NSSet<NSString *> *given, NSNumber *kind, NSString *without, NSString *account, double now) {
    if (!account || !(request || kind || without)) return nil;
    enum { kKeptSongs = 100 };   // the closest: an evening has fewer, and Liked Songs can have thousands
    NSMutableDictionary *kept = [@{@"account": account, @"at": @(now)} mutableCopy];
    kept[@"without"] = without;
    if (!request) {
        kept[@"kind"] = kind;
        return kept;
    }
    NSArray *left = [request.tracks ?: @[] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *song, NSDictionary *bindings) { return ![given containsObject:song]; }]];
    kept[@"songs"] = [left subarrayWithRange:NSMakeRange(0, MIN(left.count, (NSUInteger)kKeptSongs))];
    kept[@"name"] = request.name;
    kept[@"seed"] = request.seed;
    kept[@"seedName"] = request.seedName;
    kept[@"following"] = request.following;
    if (request.ordered) kept[@"ordered"] = @YES;
    if (request.near) kept[@"near"] = @YES;
    return kept;
}

BOOL SGDJRequestStands(NSDictionary *kept, NSString *account, double now) {
    double at = [kept[@"at"] doubleValue];
    return kept && [kept[@"account"] isEqualToString:account] && at <= now && now - at < SGDJRequestHolds;
}

SGDJSource *SGDJRequestIn(NSDictionary *kept) {
    if (!kept[@"songs"]) return nil;
    SGDJSource *request = [SGDJSource source:SGDJRequested kind:SGDJKindNow];
    request.tracks = kept[@"songs"];
    request.name = kept[@"name"];
    request.seed = kept[@"seed"];
    request.seedName = kept[@"seedName"];
    request.following = kept[@"following"];
    request.ordered = [kept[@"ordered"] boolValue];
    if (request.ordered) request.named = request.tracks;
    request.near = [kept[@"near"] boolValue];
    return request;
}

#pragma mark - Not me tonight

// {from, the seconds of its time zone from GMT, the day whose morning ends it, and to once it is over}
static NSString *const kFrom = @"from", *const kZone = @"zone", *const kDay = @"day", *const kTo = @"to";
static const double kDaySeconds = 86400;
enum { kMorning = 6, kKeptDays = 31 };   // the most played songs are those of 30 days (SGDJTopSongs)

static NSCalendar *calendarIn(NSTimeZone *zone) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = zone;
    return calendar;
}

static double morningOf(NSDictionary *night, NSTimeZone *zone) {
    NSDateComponents *parts = [NSDateComponents new];
    parts.year = [night[kDay][0] integerValue];
    parts.month = [night[kDay][1] integerValue];
    parts.day = [night[kDay][2] integerValue];
    parts.hour = kMorning;
    return MIN([calendarIn(zone) dateFromComponents:parts].timeIntervalSince1970, [night[kFrom] doubleValue] + kDaySeconds);
}

NSArray<NSDictionary *> *SGDJNightBegins(NSArray<NSDictionary *> *nights, double now, NSTimeZone *zone) {
    NSCalendar *calendar = calendarIn(zone);
    NSDate *morning = [calendar nextDateAfterDate:[NSDate dateWithTimeIntervalSince1970:now] matchingHour:kMorning minute:0 second:0 options:NSCalendarMatchNextTime];
    NSDateComponents *day = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:morning];
    NSMutableArray *all = [NSMutableArray array];
    for (NSDictionary *night in SGDJNightsAt(nights, now, zone, YES)) if ([night[kTo] doubleValue] > now - kKeptDays * kDaySeconds) [all addObject:night];
    [all addObject:@{kFrom: @(now), kZone: @([zone secondsFromGMTForDate:[NSDate dateWithTimeIntervalSince1970:now]]), kDay: @[@(day.year), @(day.month), @(day.day)]}];
    return all;
}

NSArray<NSDictionary *> *SGDJNightsAt(NSArray<NSDictionary *> *nights, double now, NSTimeZone *zone, BOOL stop) {
    NSDictionary *night = nights.lastObject;
    double from = [night[kFrom] doubleValue];
    if (!night || night[kTo] || (!stop && now >= from && now < morningOf(night, zone))) return nights;
    // The app can have been closed since. Of two time zones the later morning: the songs before the journey were not the listener's either.
    double end = MIN(MAX(now, from), MAX(morningOf(night, zone), morningOf(night, [NSTimeZone timeZoneForSecondsFromGMT:[night[kZone] integerValue]])));
    NSMutableDictionary *over = [night mutableCopy];
    over[kTo] = @(end);
    return [[nights subarrayWithRange:NSMakeRange(0, nights.count - 1)] arrayByAddingObject:over];
}

double SGDJNightEnds(NSArray<NSDictionary *> *nights, NSTimeZone *zone) {
    NSDictionary *night = nights.lastObject;
    return night && !night[kTo] ? morningOf(night, zone) : 0;
}

NSArray<SGPlay *> *SGDJPlaysWithout(NSArray<NSDictionary *> *nights, NSArray<SGPlay *> *plays) {
    if (!nights.count) return plays;
    return [plays filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGPlay *play, NSDictionary *bindings) {
        for (NSDictionary *night in nights)
            if (play.end > [night[kFrom] doubleValue] && (!night[kTo] || play.end - play.ms / 1000.0 < [night[kTo] doubleValue])) return NO;
        return YES;
    }]];
}
