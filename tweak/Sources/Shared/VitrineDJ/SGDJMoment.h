// What fits now: the hour, the day and the car. A workout is not known without asking for a permission. Foundation only (harness/vitrine-dj).
#import <Foundation/Foundation.h>

// From ten in the evening to five in the morning.
BOOL SGDJIsLate(double at, NSTimeZone *zone);
// Whether a mood or activity list with this name goes with the moment, by the words in it: 1 when it does ("Saturday Mix" on a Saturday, "Road Trip Mix"
// in a car), -1 when it does not ("Wake Up Mix" in the evening), 0 when the name says nothing of it. English only: Spotify's own names for these lists.
NSInteger SGDJFitsMoment(NSString *name, double at, NSTimeZone *zone, BOOL car);
