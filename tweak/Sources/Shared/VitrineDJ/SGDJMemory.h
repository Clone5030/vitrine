// What Vitrine DJ keeps from one launch to the next, beside the songs and scores: the lines it said, what the listener
// told it about its sets, the sets themselves, and the nights on which someone else listened. All of it is property lists that
// VitrineDJ.x stores, and each function gives a new one. Times are Unix seconds. Foundation only (harness/vitrine-dj).
#import <Foundation/Foundation.h>
#import "SGDJSets.h"
@class SGDJSet, SGPlay;

#pragma mark - What it said

enum { SGDJSaidSets = 10 };   // the lines of so many sets are not said again
// `said` has the lines of each of those sets, and last what was said since the newest one began.
NSArray<NSArray<NSString *> *> *SGDJSaidAlso(NSArray<NSArray<NSString *> *> *said, NSArray<NSString *> *lines);
// A set began that is introduced with `lines`, nil for none. A set without a word takes no other's place.
NSArray<NSArray<NSString *> *> *SGDJSaidOfSet(NSArray<NSArray<NSString *> *> *said, NSArray<NSString *> *lines);
// All of them.
NSArray<NSString *> *SGDJSaidLines(NSArray<NSArray<NSString *> *> *said);

#pragma mark - More and less

enum { SGDJKeptTaps = 100, SGDJTapHolds = 2 * 60 * 60, SGDJLeaningSets = 3 };
// `taps` with one more, the newest last: {at, more, source, and when they are known kind, seed, and guest for one of a night that was
// not the listener's}. A request has a kind only when the listener wants more of one for songs like another: its source is then the radio of
// that song or artist (`seed`, called `name`). They say something of the kind of set, and nothing of its songs or artists.
// Whether there is something for the next sets to lean towards after a set from `source`: not after any other request.
BOOL SGDJLeans(SGDJSource *source);
NSArray<NSDictionary *> *SGDJTapped(NSArray<NSDictionary *> *taps, BOOL more, SGDJSource *source, BOOL guest, double now);
// Marks the sources for what the listener told the DJ in the last SGDJTapHolds seconds, by the newest tap on each kind. After "less" that kind
// is held back, with the radio made from the set. After "more" the next SGDJLeaningSets sets lean towards the set, then its radio, then
// its kind. `began` has when the last sets did, and `guest` is whether it is still such a night: the taps of one go with it.
// The radio that is wanted more of is added to `sources` when it is not there.
void SGDJSteer(NSMutableArray<SGDJSource *> *sources, NSArray<NSDictionary *> *taps, NSArray<NSNumber *> *began, BOOL guest, double now);

#pragma mark - The last sets

enum { SGDJKeptSets = 10 };
NSArray<NSDictionary *> *SGDJKeptOf(NSArray<SGDJSet *> *sets);
NSArray<SGDJSet *> *SGDJSetsIn(NSArray<NSDictionary *> *kept);

#pragma mark - A request

enum { SGDJRequestHolds = 6 * 60 * 60 };   // seconds after its last set began
// A request that is in force, for when Spotify is closed: its songs but the `given` ones, one of the DJ's own `kind`s, or only the artist to leave out. Nil for none of them.
NSDictionary *SGDJRequestKept(SGDJSource *request, NSSet<NSString *> *given, NSNumber *kind, NSString *without, NSString *account, double now);
// Whether it still holds for `account`.
BOOL SGDJRequestStands(NSDictionary *kept, NSString *account, double now);
// The request in it, nil without songs. The kind is under `kind`, and the artist to leave out under `without`.
SGDJSource *SGDJRequestIn(NSDictionary *kept);

#pragma mark - Not me tonight

// `nights` with one that begins now and ends in the morning, at 6:00. The morning is that of the clock on the wall: in another
// time zone it ends when it is 6:00 there, or at once when that has passed, and never more than a day after it began.
// A clock that was set back to before its start ends it too.
NSArray<NSDictionary *> *SGDJNightBegins(NSArray<NSDictionary *> *nights, double now, NSTimeZone *zone);
// `nights` as they are now: one that is over is written down with its end. The listener ends one with `stop`.
NSArray<NSDictionary *> *SGDJNightsAt(NSArray<NSDictionary *> *nights, double now, NSTimeZone *zone, BOOL stop);
// When the night that is on ends, 0 when none is. `nights` is SGDJNightsAt's.
double SGDJNightEnds(NSArray<NSDictionary *> *nights, NSTimeZone *zone);
// The plays of none of the nights.
NSArray<SGPlay *> *SGDJPlaysWithout(NSArray<NSDictionary *> *nights, NSArray<SGPlay *> *plays);
