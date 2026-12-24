// Bars on a stats page: listening time by hour, weekday, day, month or year, or the plays of one song. One bar is the chosen
// one, in the accent color, and the row says what it stands for. A tap or a finger drawn sideways chooses the nearest.
// VoiceOver has the chart as one adjustable element.
#import "SGChart.h"

@interface SGBarsChart : SGChartCell
// `label` is what VoiceOver calls the chart. `axis` answers the text under a bar, nil for none; what does not fit is left
// out. `name` and `written` say the chosen bar ("18:00–19:00" and "2h 5m"), and `spoken` its number for VoiceOver. The
// largest is chosen at first.
- (void)showBars:(NSArray<NSNumber *> *)bars label:(NSString *)label axis:(NSString *(^)(NSUInteger bar))axis
            name:(NSString *(^)(NSUInteger bar))name written:(NSString *(^)(int64_t value))written spoken:(NSString *(^)(int64_t value))spoken;
@end
