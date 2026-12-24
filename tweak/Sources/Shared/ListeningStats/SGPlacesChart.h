// The chart of a stats page: which place each of the first five lines of a top list had on the days before. One line is the
// chosen one, in the accent color, and the row says its name, its place and its plays. A tap chooses the line it is
// nearest to, a finger drawn sideways reads the chosen one's days. VoiceOver has each line as an adjustable element.
#import <UIKit/UIKit.h>
#import "SGStats.h"

@interface SGPlacesChart : UITableViewCell
// `days` is SGStats.days, which the entries' places are of.
- (void)showEntries:(NSArray<SGStatEntry *> *)entries days:(NSArray<NSNumber *> *)days;
@end

// The day of one of SGStats' days, in the app language, with its year when `days` span about a year or more.
NSString *SGPlacesDay(int64_t day, NSArray<NSNumber *> *days);
// "up from number 4", "down from number 2" or "New", for VoiceOver; nil when the first day had it at the same place.
NSString *SGPlacesMove(SGStatEntry *entry);
