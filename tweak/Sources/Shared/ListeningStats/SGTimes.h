// When the plays of Listening stats were: the periods as the phone's calendar cuts them, the listening time by hour, by
// weekday and over the period, and what is on record of one song, artist or album. Foundation only, so the Mac harness
// (harness/listening-stats) runs it. Pure, for any thread. A play counts as a whole at the moment it ended.
#import <Foundation/Foundation.h>
#import "SGStats.h"

// The Gregorian calendar, whose years the export counts in, with the phone's time zone and the first weekday of its region.
NSCalendar *SGTimesCalendar(void);
// The weekdays in the order the region has them, 0 for Sunday: 1 2 3 4 5 6 0 where the week begins on Monday.
NSArray<NSNumber *> *SGWeekdayOrder(NSCalendar *calendar);

// Today and the days before it, `days` in all, from midnight on (0: all time). It has no end, as a clock put back leaves
// plays after now.
SGSpan SGSpanOfPastDays(NSInteger days, int64_t now, NSCalendar *calendar);
// Two days picked and what is between, both of them whole.
SGSpan SGSpanOfDays(int64_t first, int64_t last, NSCalendar *calendar);
// How many days of the calendar it takes in, up to now.
NSInteger SGSpanDays(SGSpan span, int64_t now, NSCalendar *calendar);
// The same stretch as many days earlier, cut at the same time of day when the span is not over yet.
SGSpan SGSpanBefore(SGSpan span, int64_t now, NSCalendar *calendar);

// What one bar stands for.
typedef NS_ENUM(NSInteger, SGStep) { SGStepDay, SGStepMonth, SGStepYear };

@interface SGTimes : NSObject
@property (nonatomic) NSUInteger plays;
@property (nonatomic) int64_t ms;
// Of the same stretch before. Not known, and `compared` NO, when the plays on record begin after that stretch does.
@property (nonatomic) BOOL compared;
@property (nonatomic) NSUInteger playsBefore;
@property (nonatomic) int64_t msBefore;
// Milliseconds listened to in each hour of the day, 24 of them, and on a day of each weekday on average, Sunday first.
@property (nonatomic, copy) NSArray<NSNumber *> *hours, *weekdays;
// The span in days, months or years, where each of them starts and the milliseconds in it.
@property (nonatomic) SGStep step;
@property (nonatomic, copy) NSArray<NSNumber *> *starts, *parts;
@end

SGTimes *SGTimesOver(NSArray<SGPlay *> *plays, SGSpan span, int64_t now, NSCalendar *calendar);

typedef NS_ENUM(NSInteger, SGStatKind) { SGStatTrack, SGStatArtist, SGStatAlbum };

// All there is on record of one song, artist or album.
@interface SGOneStats : NSObject
@property (nonatomic, copy) NSString *name, *artist;   // as the log has them
@property (nonatomic) NSUInteger plays;
@property (nonatomic) int64_t ms, first, last;   // when its first and last play ended, 0 without one
@property (nonatomic) int64_t since;             // the oldest play on record, whatever it is of
@property (nonatomic) SGStep step;               // months, or years after two of them
@property (nonatomic, copy) NSArray<NSNumber *> *starts, *parts;   // its plays in each, from its first to now
@property (nonatomic, copy) NSArray<SGStatEntry *> *tracks;        // an artist's or an album's, most played first
@end

// `name` is the song's, the artist's or the album's, and `artist` the song's or the album's. They are matched as the top
// lists match them, so a line of All time says the same number. The log keeps the first artist alone, so an `artist` who is
// several, with commas between, matches that one, and a song's `uri`, when there is one, finds the names it was played under.
SGOneStats *SGStatsOfOne(NSArray<SGPlay *> *plays, SGStatKind kind, NSString *uri, NSString *name, NSString *artist, int64_t now, NSCalendar *calendar, NSUInteger top);

// The plays of one day, the last one heard first.
@interface SGPlayDay : NSObject
@property (nonatomic) int64_t start;   // the first second of the day
@property (nonatomic, copy) NSArray<SGPlay *> *plays;
@end

// Every play by the day it ended, the newest day first. The log is in the order plays came into it, an import's after those recorded.
NSArray<SGPlayDay *> *SGPlaysByDay(NSArray<SGPlay *> *plays, NSCalendar *calendar);
// The address of each song that has one in the log, by SGSongKey: the basic export's plays have none of their own.
NSDictionary<NSString *, NSString *> *SGSongAddresses(NSArray<SGPlay *> *plays);
NSString *SGSongKey(SGPlay *play);   // its title and artist, whatever the case
