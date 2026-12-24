// The plays of Listening stats added up: the top tracks, artists and albums of a period, and which place each of them had
// on the days before. Foundation only, so the Mac harness (harness/listening-stats) runs it. Pure, for any thread.
#import <Foundation/Foundation.h>
#import "SGPlayLog.h"

// A stretch of time, in Unix seconds: `from` is in it, `to` is not. A play belongs to the second it ended.
typedef struct { int64_t from, to; } SGSpan;

// One line of a top list: a track (detail is its artist), an artist (no detail) or an album (its artist).
@interface SGStatEntry : NSObject
@property (nonatomic, copy) NSString *name, *detail;
@property (nonatomic) NSUInteger plays;
@property (nonatomic) int64_t ms;
// For each of SGStats' days, its place in the list as it stood then, from 1 on (0: no plays), and what the list goes by: its plays then, or
// the milliseconds listened to. The last day is now, so the last place is the one it has here.
@property (nonatomic, copy) NSArray<NSNumber *> *places, *valuesThen;
@end

@interface SGStats : NSObject
@property (nonatomic) NSUInteger plays;
@property (nonatomic) int64_t ms;
// Most played first, then most listened to, or the other way around when asked by time; at most `top` of each.
@property (nonatomic, copy) NSArray<SGStatEntry *> *tracks, *artists, *albums;
// The days the places are of, in Unix seconds, oldest first, the last one now: over a week, a month or a year each step
// is a day, 5 days or a month, and over all time a twelfth of the history. Nil with too few plays on record to compare,
// when `daysFrom` is the first day there will be some (0 with no plays at all).
@property (nonatomic, copy) NSArray<NSNumber *> *days;
@property (nonatomic) int64_t daysFrom;
@end

// The plays of `span`, added up. `length` says how its places are stepped through: a span of 7, 30 or 365 days up to now, or
// 0 for all time, has them, and any other length has none.
SGStats *SGStatsOver(NSArray<SGPlay *> *plays, int64_t length, SGSpan span, int64_t now, NSUInteger top, BOOL byTime);
