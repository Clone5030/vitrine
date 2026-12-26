// What the pages of Listening stats share: how a time, a number and a day are written, a line of a top list, and the
// pages that open from one another. Main thread only.
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "SGTimes.h"

// Whether the top lists go by the time listened to instead of the plays.
#define SGKeyStatsByTime @"spotifyglass.stats.byTime"

// In place of a listening time where there are plays and none of them has one.
extern NSString *const SGStatsNoTime;
extern NSString *const SGStatsLoading;

// The app language, as it is written in the region of the phone.
NSLocale *SGStatsLocale(void);
NSString *SGStatsDuration(int64_t ms);         // "5h 49m", seconds under a minute
NSString *SGStatsSpokenDuration(int64_t ms);   // "5 hours, 49 minutes"
NSString *SGStatsNumber(NSUInteger number);
NSString *SGStatsPlays(NSUInteger plays);      // "12 plays"
NSString *SGStatsDate(int64_t at, NSString *format);   // a date format template, such as dMMMy
NSString *SGStatsTime(int64_t at);             // "18:04", or by the 12-hour clock where the phone goes by that
NSString *SGStatsDay(int64_t at);              // "Today", "Yesterday", "Tuesday, December 23", with the year when it is another one
// "18:00–19:00", or by the 12-hour clock where the phone goes by that; and the hour alone, as short as it goes.
NSString *SGStatsHour(NSUInteger hour);
NSString *SGStatsShortHour(NSUInteger hour);

// The text under a bar and the name of the chosen one, for the days, months or years that begin at `starts`.
NSString *(^SGStatsPartAxis(SGStep step, NSArray<NSNumber *> *starts))(NSUInteger bar);
NSString *(^SGStatsPartName(SGStep step, NSArray<NSNumber *> *starts))(NSUInteger bar);

// A line of a list with its value and a chevron. `before` is drawn before the value, or nil; `spoken` is what VoiceOver says
// after the title. The title is a name, and not looked up in the app language.
UITableViewCell *SGStatsLineCell(UITableView *table, NSString *title, NSString *detail, NSAttributedString *before, NSString *value, NSArray<NSString *> *spoken);

// A period up to now by its days (0: all time), or the dates picked on the page itself.
enum { SGStatsPickedDates = -1 };
UIViewController *SGListeningPeriodPage(NSString *title, NSInteger days);
// All there is on record of one song, artist or album; what the names and the URI may be, SGStatsOfOne says.
UIViewController *SGListeningOnePage(SGStatKind kind, NSString *uri, NSString *name, NSString *artist);
// Every play in the log, the newest first (SGRecentPage.m).
UIViewController *SGListeningRecentPage(void);
