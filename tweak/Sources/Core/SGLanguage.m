#import "SGLanguage.h"
#import "SGPrefs.h"

// Each table is English text and its translation by turns, ended by 0 (Core/Languages/<code>.m).
// scripts/check-languages.py holds them to one set of English lines and to the same format specifiers.
extern const char *const SGLanguage_zh_Hans[], *const SGLanguage_nl[], *const SGLanguage_fr[], *const SGLanguage_de[],
    *const SGLanguage_it[], *const SGLanguage_ja[], *const SGLanguage_ko[], *const SGLanguage_pl[], *const SGLanguage_pt_BR[], *const SGLanguage_es[], *const SGLanguage_ru[], *const SGLanguage_vi[];

// In the order the Settings language page lists them: by the name shown, the Latin alphabet first.
static const struct { const char *code, *name, *english; const char *const *pairs; } kLanguages[] = {
    {"de", "Deutsch", "German", SGLanguage_de},
    {"es", "Español", "Spanish", SGLanguage_es},
    {"fr", "Français", "French", SGLanguage_fr},
    {"it", "Italiano", "Italian", SGLanguage_it},
    {"nl", "Nederlands", "Dutch", SGLanguage_nl},
    {"pl", "Polski", "Polish", SGLanguage_pl},
    {"pt-BR", "Português (Brasil)", "Portuguese, Brazil", SGLanguage_pt_BR},
    {"vi", "Tiếng Việt", "Vietnamese", SGLanguage_vi},
    {"ru", "Русский", "Russian", SGLanguage_ru},
    {"ja", "日本語", "Japanese", SGLanguage_ja},
    {"zh-Hans", "简体中文", "Chinese, Simplified", SGLanguage_zh_Hans},
    {"ko", "한국어", "Korean", SGLanguage_ko},
};
static const NSUInteger kLanguageCount = sizeof(kLanguages) / sizeof(kLanguages[0]);

static NSInteger indexOf(NSString *code) {
    for (NSUInteger i = 0; i < kLanguageCount; i++) {
        if ([code isEqualToString:@(kLanguages[i].code)]) return (NSInteger)i;
    }
    return -1;
}

NSArray<NSString *> *SGLanguageCodes(void) {
    NSMutableArray *codes = [NSMutableArray array];
    for (NSUInteger i = 0; i < kLanguageCount; i++) [codes addObject:@(kLanguages[i].code)];
    return codes;
}

NSString *SGLanguageName(NSString *code) {
    NSInteger i = indexOf(code);
    return i < 0 ? nil : @(kLanguages[i].name);
}

NSString *SGLanguageTranslatedName(NSString *code) {
    NSInteger i = indexOf(code);
    if (i < 0) return nil;
    NSString *shown = SGLanguageInUse();
    if ([shown isEqualToString:@"en"]) return @(kLanguages[i].english);
    return [[NSLocale localeWithLocaleIdentifier:shown] localizedStringForLocaleIdentifier:code] ?: @(kLanguages[i].english);
}

NSString *SGLanguageOfSpotify(void) {
    // The .lproj Spotify loaded: "de", "fr-CA", "es-419", "pt" (Brazil's) and "pt-PT", "zh-Hans" and "zh-Hant".
    NSString *spotify = NSBundle.mainBundle.preferredLocalizations.firstObject;
    if (!spotify) return nil;
    if (indexOf(spotify) >= 0) return spotify;
    // A regional form reads the table of its language. Chinese does not: the traditional script is another table.
    NSString *language = [spotify componentsSeparatedByString:@"-"].firstObject;
    if ([language isEqualToString:@"zh"]) return nil;
    for (NSUInteger i = 0; i < kLanguageCount; i++) {
        NSString *code = @(kLanguages[i].code);
        if ([[code componentsSeparatedByString:@"-"].firstObject isEqualToString:language]) return code;
    }
    return nil;
}

#if SG_DRIVER
// A driver build tests the pages with the language "x-test": every text that is asked for comes back in
// brackets, so text left bare on a page never reached SGL, and each one the German table has no line for is
// written once to tmp/sg-language-missed.txt.
static BOOL pseudo;
static void noteMissed(NSString *english) {
    static NSMutableSet *seen;
    static NSFileHandle *file;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        seen = [NSMutableSet set];
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"sg-language-missed.txt"];
        [NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:nil];
        file = [NSFileHandle fileHandleForWritingAtPath:path];
    });
    @synchronized (seen) {
        if ([seen containsObject:english]) return;
        [seen addObject:english];
        NSDictionary *line = @{@"missed": english};
        [file writeData:[NSJSONSerialization dataWithJSONObject:line options:0 error:nil]];
        [file writeData:[@"\n" dataUsingEncoding:NSUTF8StringEncoding]];
    }
}
#endif

static NSString *chosen(void) {
    static NSString *code;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ code = SGString(SGKeyLanguage) ?: SGLanguageOfSpotify(); });
    return code;
}

NSString *SGLanguageInUse(void) {
    NSString *code = chosen();
    return code && indexOf(code) >= 0 ? code : @"en";
}

NSLocale *SGLanguageLocale(void) {
    static NSLocale *locale;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *parts = [[NSLocale componentsFromLocaleIdentifier:SGLanguageInUse()] mutableCopy];
        if (!parts[NSLocaleCountryCode]) parts[NSLocaleCountryCode] = NSLocale.currentLocale.countryCode;
        locale = [NSLocale localeWithLocaleIdentifier:[NSLocale localeIdentifierFromComponents:parts]];
    });
    return locale;
}

NSString *SGLDuration(NSTimeInterval seconds, NSCalendarUnit units) {
    NSDateComponentsFormatter *formatter = [NSDateComponentsFormatter new];
    NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    calendar.locale = SGLanguageLocale();
    formatter.calendar = calendar;
    formatter.unitsStyle = NSDateComponentsFormatterUnitsStyleAbbreviated;
    formatter.allowedUnits = units;
    formatter.zeroFormattingBehavior = NSDateComponentsFormatterZeroFormattingBehaviorDropAll;
    return [formatter stringFromTimeInterval:round(MAX(0, seconds))];
}

NSString *SGLTimeSaved(NSTimeInterval seconds) {
    seconds = round(seconds);
    NSCalendarUnit units = seconds < 60 ? NSCalendarUnitSecond
        : seconds < 3600 ? NSCalendarUnitMinute | NSCalendarUnitSecond
        : seconds < 86400 ? NSCalendarUnitHour | NSCalendarUnitMinute : NSCalendarUnitDay | NSCalendarUnitHour;
    return SGLDuration(seconds, units);
}

static NSDictionary<NSString *, NSString *> *table(void) {
    static NSDictionary *lines;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *code = chosen();
#if SG_DRIVER
        pseudo = [code isEqualToString:@"x-test"];
        if (pseudo) code = @"de";
#endif
        NSInteger i = code ? indexOf(code) : -1;
        if (i < 0) return;
        NSMutableDictionary *built = [NSMutableDictionary dictionary];
        for (const char *const *pair = kLanguages[i].pairs; pair[0] && pair[1]; pair += 2) built[@(pair[0])] = @(pair[1]);
        lines = built;
    });
    return lines;
}

NSString *SGL(NSString *english) {
    if (!english.length) return english;
    NSString *line = table()[english];
#if SG_DRIVER
    if (pseudo) {
        if (!line) noteMissed(english);
        return [NSString stringWithFormat:@"[%@]", english];
    }
#endif
    return line ?: english;
}
