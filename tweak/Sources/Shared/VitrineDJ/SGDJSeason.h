// Music of a few weeks: holiday music, when it is the season for it and whether the listener wants it, and the best of the year in the genres they play. Foundation only: harness/vitrine-dj checks it.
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

// The year to look back on, from the 25th of November to the end of January, else 0.
NSInteger SGDJYearAt(double now, NSTimeZone *zone);
// The genres that a fifth or more of `songs` are of, the most common first and two at most, as Spotify's editors name them: "Hip-Hop". Each song
// is given by its words (SGDJWordsIn), and is of the genre of its heaviest one.
NSArray<NSString *> *SGDJGenresOf(NSArray<NSDictionary<NSString *, NSNumber *> *> *songs);
// The genre and the year of the name of such a list: "Rock" and "2026" of "Editors' Picks: Best Rock & Alt Songs of 2026". Nil for any other.
NSArray<NSString *> *SGDJBestOf(NSString *name);
