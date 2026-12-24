#import "SGDJMoment.h"

static NSDateComponents *partsOf(double at, NSTimeZone *zone) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = zone;
    return [calendar components:NSCalendarUnitHour | NSCalendarUnitWeekday fromDate:[NSDate dateWithTimeIntervalSince1970:at]];
}

// Without a calendar: a history of 10,000 songs asks.
BOOL SGDJIsLate(double at, NSTimeZone *zone) {
    int64_t second = (int64_t)at + [zone secondsFromGMTForDate:[NSDate dateWithTimeIntervalSince1970:at]];
    int64_t hour = second / 3600 % 24;
    return hour >= 22 || hour < 5;
}

NSInteger SGDJFitsMoment(NSString *name, double at, NSTimeZone *zone, BOOL car) {
    BOOL (^says)(NSString *) = ^BOOL(NSString *words) {
        return [name rangeOfString:[NSString stringWithFormat:@"\\b(%@)\\b", words] options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound;
    };
    if (!name.length) return 0;
    // From and until which hour, over midnight when the second is smaller.
    static const struct { __unsafe_unretained NSString *words; NSInteger from, until; } kHours[] = {
        {@"mornings?|wake up|waking up|breakfast|sunrise", 5, 12}, {@"afternoons?", 12, 18}, {@"evenings?|dinner|sunset", 17, 23}, {@"nights?|midnight", 20, 5}, {@"sleep|sleepy|bedtime", 21, 6},
    };
    NSInteger hour = partsOf(at, zone).hour, fits = 0;
    for (size_t i = 0; i < sizeof kHours / sizeof kHours[0]; i++) {
        if (!says(kHours[i].words)) continue;
        BOOL in = kHours[i].from < kHours[i].until ? hour >= kHours[i].from && hour < kHours[i].until : hour >= kHours[i].from || hour < kHours[i].until;
        if (!in) return -1;
        fits = 1;
    }
    // The night belongs to the day it began on.
    NSInteger day = partsOf(at - 5 * 3600, zone).weekday;   // 1 for Sunday
    static NSString *const kDays[] = {@"sundays?", @"mondays?", @"tuesdays?", @"wednesdays?", @"thursdays?", @"fridays?", @"saturdays?"};
    for (NSInteger i = 0; i < 7; i++) if (says(kDays[i])) {
        if (day != i + 1) return -1;
        fits = 1;
    }
    if (says(@"weekends?")) {
        if (day != 1 && day != 7 && !(day == 6 && (hour >= 17 || hour < 5))) return -1;
        fits = 1;
    }
    return car && says(@"road trip|driving|drive|car|commute") ? 1 : fits;
}
