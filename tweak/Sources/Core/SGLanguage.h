// The app language: the mod's settings pages in a language other than English. The pages are written in
// English and stay so in the code; what draws their text asks SGL for it, and gets the English back when the
// language has no line for it. Each language is a table compiled in (Core/Languages/), as the tweak ships no
// bundle. The language is read once, at the first text drawn, so a change takes a restart.
#import <Foundation/Foundation.h>

// A code of SGLanguageCodes(), or "en"; unset follows the language Spotify itself runs in.
#define SGKeyLanguage @"spotifyglass.language"

// `english` in the app language, or `english` itself (nil for nil). Exact text only: a format string is looked
// up before it is filled in.
NSString *SGL(NSString *english);
// The code of the language SGL answers in.
NSString *SGLanguageInUse(void);
// That language with the phone's region, for dates, numbers and lengths of time.
NSLocale *SGLanguageLocale(void);
// A length of time in the app language ("30s", "5m 3s", "1h 52m"), in as many of `units` as it has: a unit at zero
// is left out.
NSString *SGLDuration(NSTimeInterval seconds, NSCalendarUnit units);
// The time skipping or trimming has saved, in its two largest units.
NSString *SGLTimeSaved(NSTimeInterval seconds);

// The languages there are tables for, in the order the Settings language page lists them.
NSArray<NSString *> *SGLanguageCodes(void);
// A language's name in itself ("Deutsch") and in the language in use ("German", "niemiecki"), which iOS knows.
NSString *SGLanguageName(NSString *code);
NSString *SGLanguageTranslatedName(NSString *code);
// The table Spotify's own language picks, nil when there is none for it (English is shown then).
NSString *SGLanguageOfSpotify(void);
