// Holiday music: when it is the season for it, and whether the listener wants it. Foundation only: harness/vitrine-dj checks it.
#import "SGDJSets.h"
@class SGPlay;

// How the setting stores it. An imported file can hold any number, which counts as the first.
typedef NS_ENUM(NSInteger, SGDJHoliday) {
    SGDJHolidayAutomatic,   // in the season, once the listener played such songs or asked the DJ for some
    SGDJHolidayOn,          // in the season
    SGDJHolidayOff,         // only when they ask for it
};

// SGDJAboutChristmas or SGDJAboutHalloween in the days before it and on the day, else SGDJAboutNothing.
SGDJAbout SGDJSeasonAt(double now, NSTimeZone *zone);
// What Spotify's search is asked for, in English and in the tables of Core/Languages, as Spotify has lists for each language.
NSString *SGDJSeasonWord(SGDJAbout season);
// Whether the words of a request are about it.
BOOL SGDJAsksForSeason(NSString *words, SGDJAbout season);
// Whether they played songs of `lists` in the 30 days before `now`: three times, as one can be chance or a shop's.
BOOL SGDJPlaysSeason(NSArray<SGPlay *> *plays, NSArray<NSArray<NSString *> *> *lists, int64_t now);
// The first few of the playlists that a search found which Spotify's own editors make for everyone.
NSArray<NSString *> *SGDJEditorial(NSArray<NSString *> *playlists);
