#import "SGDJSeason.h"
#import "Shared/ListeningStats/SGPlayLog.h"

enum { kPlays = 3, kDays = 30, kLists = 3 };

SGDJAbout SGDJSeasonAt(double now, NSTimeZone *zone) {
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = zone;
    NSDateComponents *day = [calendar components:NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[NSDate dateWithTimeIntervalSince1970:now]];
    if (day.month == 12 && day.day <= 26) return SGDJAboutChristmas;
    if (day.month == 10 && day.day >= 24) return SGDJAboutHalloween;
    return SGDJAboutNothing;
}

NSString *SGDJSeasonWord(SGDJAbout season) { return season == SGDJAboutHalloween ? @"Halloween" : @"Christmas"; }

BOOL SGDJAsksForSeason(NSString *words, SGDJAbout season) {
    if (season != SGDJAboutChristmas && season != SGDJAboutHalloween) return NO;
    static NSString *const kChristmas = @"\\b(?:christmas|x-?mas|carols|(?:holiday|noel) (?:music|songs?|hits)|navidad|navideñ[ao]s?|villancicos?|noël|weihnacht\\w*|natal(?:e|izi[aeo]?|in[ao]s?)?|kerst(?:mis|muziek|liedjes|nummers|hits)?"
                                          "|święta|świąteczn\\w*|boż\\w+ narodzeni\\w+|kolędy?|рождеств\\w*|новогодн\\w*|giáng sinh)\\b|クリスマス|크리스마스|캐럴|圣诞";
    static NSString *const kHalloween = @"\\bhalloween|хэллоуин|хеллоуин|ハロウィン|할로윈|핼러윈|万圣";
    BOOL (^has)(NSString *) = ^BOOL(NSString *pattern) { return [words ?: @"" rangeOfString:pattern options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound; };
    return !has(@"^\\W*(?:please |dj )*(?:stop|don['’]?t|do not|never|enough)\\b") && has(season == SGDJAboutHalloween ? kHalloween : kChristmas);
}

BOOL SGDJPlaysSeason(NSArray<SGPlay *> *plays, NSArray<NSArray<NSString *> *> *lists, int64_t now) {
    NSMutableSet<NSString *> *songs = [NSMutableSet set];
    for (NSArray *list in lists) [songs addObjectsFromArray:list];
    NSUInteger count = 0;
    for (SGPlay *play in plays) count += play.end >= now - kDays * 86400 && [songs containsObject:play.uri];
    return count >= kPlays;
}

NSArray<NSString *> *SGDJEditorial(NSArray<NSString *> *playlists) {
    NSArray *made = [playlists filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'spotify:playlist:37i9dQZF1DX' OR SELF BEGINSWITH 'spotify:playlist:37i9dQZF1DW'"]];
    return [made subarrayWithRange:NSMakeRange(0, MIN(made.count, (NSUInteger)kLists))];
}
