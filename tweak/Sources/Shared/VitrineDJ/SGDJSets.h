// What Vitrine DJ plays next: which of its sources a set comes from, and which songs of it. Foundation only, so the
// Mac harness (harness/vitrine-dj) builds it as the tweak does.
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, SGDJKind) {
    SGDJKindNow,        // daylist
    SGDJKindFamiliar,   // Liked Songs, On Repeat, Repeat Rewind, Your Top Songs, the most played songs of Listening stats
    SGDJKindNew,        // Discover Weekly, Release Radar
    SGDJKindMix,        // Daily Mixes, and the mood, genre, artist, decade and activity mixes
    SGDJKindPopular,    // Today's Top Hits, Mega Hit Mix, Top Tracks of 2026
    SGDJKindRadio,      // of a familiar song or artist: known songs and new ones
    // The two below come for a few weeks only, by chance and not by turns.
    SGDJKindHoliday,    // Christmas and Halloween music, in the season (SGDJSeason.h)
    SGDJKindYear,       // the best songs of the year in a genre, at its end (SGDJSeason.h)
};
enum { SGDJKinds = SGDJKindYear + 1 };
enum { SGDJHolidayEvery = 5, SGDJYearEvery = 8 };   // of about so many sets one is of that kind, while there is such a source, and never two in a row

// Which list of Made For You a mix is on, and so what its name says.
typedef NS_ENUM(NSInteger, SGDJAbout) { SGDJAboutNothing, SGDJAboutDaily, SGDJAboutGenre, SGDJAboutArtist, SGDJAboutDecade, SGDJAboutMood,   // activities are moods
    SGDJAboutChristmas, SGDJAboutHalloween };   // of SGDJKindHoliday

extern NSString *const SGDJMostPlayed;   // the address of the source of the most played songs
extern NSString *const SGDJThrowback;    // of the songs played a lot, but not for months
extern NSString *const SGDJLiked;        // Spotify's own of the listener's Liked Songs
extern NSString *const SGDJRequested;    // and of what the listener asked for in words
extern NSString *const SGDJTasters;      // and of songs unlike each other, while the listener skips one after the other

enum { SGDJSetMinimum = 3 };                          // a source with fewer songs left gives no set
enum { SGDJSetLeast = 4, SGDJSetMost = 7 };           // the songs of an ordinary set
enum { SGDJAskedLeast = 8, SGDJAskedMost = 12 };      // of one that the listener asked for
// Of a mix's songs, how many in a hundred have to be by an artist of the listener's familiar songs for it to play. At 40, two
// songs of a set of five are, on average, and 8 sets in 100 have none (0.6 to the 5th), 13 of four songs and 3 of seven; at 30 it would be 17 in 100 of five. Reasoned,
// not measured: VitrineDJ.x logs both numbers for each mix it looks at.
enum { SGDJKnownPercent = 40 };
enum { SGDJLooks = 3 };   // mixes left out for one set before those not looked at yet stay out of it

// What the listener did that a radio answers.
typedef NS_ENUM(NSInteger, SGDJCause) { SGDJCauseNone, SGDJCauseQueued, SGDJCauseLiked, SGDJCauseEnded };   // the last: their album or playlist is over

@interface SGDJSource : NSObject
+ (instancetype)source:(NSString *)uri kind:(SGDJKind)kind;
@property (nonatomic, copy) NSString *uri;   // what Spotify lists the songs of: a playlist, a station or a search
@property (nonatomic) SGDJKind kind;
@property (nonatomic) SGDJAbout about;
@property (nonatomic, copy) NSString *name;   // the playlist's, or what the listener asked for; nil when it is not known
@property (nonatomic, copy) NSArray<NSString *> *tracks;   // nil until loaded
@property (nonatomic) double loaded;   // when, in seconds since 1970
@property (nonatomic, copy) NSString *seed, *seedName;   // of a radio: the song or artist it is made from, and its name when that is known
@property (nonatomic, copy) NSString *from;   // of a radio: the source whose song or artist it was made from
@property (nonatomic, copy) NSString *first;   // starts the source's first set, played lately or not
@property (nonatomic) double share;   // its chance beside the others of its kind, 1 unless set
@property (nonatomic) BOOL matched;   // `tracks` has the ones that go together best first (SGDJMatch.h): a set is picked from the nearest third, or the nearest 14 of a short one
@property (nonatomic) BOOL ordered;   // an album, played from its start in its order
@property (nonatomic, copy) NSArray<NSString *> *artists;   // the main one of each of `tracks`, by address, an artist once for each song; nil until read
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *traits;   // of the songs of it that were looked up last (SGDJOrder.h), nil until then
@property (nonatomic) BOOL played;   // a familiar source that a set came from
@property (nonatomic) BOOL unproven;   // a mix that Spotify lists for everyone, liked or not, and SGDJJudge has not let play yet
@property (nonatomic) BOOL spent;   // too few songs left that were not played lately
@property (nonatomic) BOOL missed;   // did not load for the set being picked
@property (nonatomic) BOOL held;   // the listener wants less of it for a while (SGDJSteer)
@property (nonatomic) BOOL fits;   // its name goes with the hour, the day or the car (SGDJMoment.h)
@property (nonatomic) NSInteger leaning;   // or more: 0 for one that is not meant, and else the higher the better it fits
@property (nonatomic) SGDJCause cause;
@property (nonatomic, copy) NSArray<NSString *> *following;   // of a request: what goes with it once its songs have played, the closest first
@property (nonatomic, copy) NSArray<NSString *> *named;   // of a request: the songs that were asked for by their name or their album's
@property (nonatomic) BOOL near;   // of a request: a radio that goes with it, and not songs that were asked for
@end

// The source of set number `set` (from 0): the kinds take turns, but for SGDJKindHoliday and SGDJKindYear, which come by chance, a kind with no source left is passed over, and the
// source of the last set comes again only when it is the only one. A source that the listener wants more of goes before the turns, and one that
// is held back plays only when there is no other. `share` and `taste` weigh the sources of one
// kind, each point of `taste` doubling the chance. `taste` also has, by a kind's subject (SGDJTaste.h), the chance that the kind keeps its turn. `random` answers 0 up to 1. Nil when every source is spent or missed.
SGDJSource *SGDJNextSource(NSArray<SGDJSource *> *sources, NSUInteger set, NSString *last,
                           NSDictionary<NSString *, NSNumber *> *taste, double (^random)(void));
// Sources that are unlike each other, `most` of them at most: the kinds take turns, that of `last` at the end, and no source comes twice. For songs to
// find out what the listener wants now.
NSArray<SGDJSource *> *SGDJUnalike(NSArray<SGDJSource *> *sources, NSString *last, NSUInteger most, double (^random)(void));
// How many songs of `mix` are by an artist of the familiar ones of `sources`.
NSUInteger SGDJKnownSongs(SGDJSource *mix, NSArray<SGDJSource *> *sources);
// Whether the next set is one of those that the listener asked for more like (SGDJSteer).
BOOL SGDJWanted(NSArray<SGDJSource *> *sources);
// How much likelier each source that `fits` is, as a power of two for the `taste` of SGDJNextSource: together they get half of the turns that its kind has.
// 0 while SGDJWanted, as the listener said what they want.
double SGDJFitting(NSArray<SGDJSource *> *sources);
// Decides on an unproven mix that SGDJNextSource gave, once its artists and those of the familiar sources were asked for. One with
// enough known songs is unproven no more, and one with too few is taken out of `sources`. When that cannot be told, all
// unproven mixes count as missed, so that of the mixes only the others are left for this set: no artists were read, or
// too few songs are known but not all of the listener's artists are. `complete` is NO when a list of familiar sources did not
// load. The same happens when `looks`, the mixes judged for this set with this one, reaches SGDJLooks.
void SGDJJudge(SGDJSource *mix, NSMutableArray<SGDJSource *> *sources, BOOL complete, NSUInteger looks);
// Up to `most` of the source's songs, none of them in `recent`; empty when fewer than SGDJSetMinimum are left. Takes what
// `first` and `ordered` ask for off the source.
NSArray<NSString *> *SGDJPickSongs(SGDJSource *source, NSSet<NSString *> *recent, NSUInteger most, double (^random)(void));
// `most` of `songs`, by chance, each likelier than the others as `lean` says, a power of two, but 3 times or a third at most: every sound still comes. The first one stays when it has to.
NSArray<NSString *> *SGDJLeaned(NSArray<NSString *> *songs, BOOL stays, NSUInteger most, double (^lean)(NSString *song), double (^random)(void));
// The same for what the listener asked for in words, from its top. `recent` has the oldest first, and `given` the songs that this request has
// brought. Songs played lately fit the words as well as they did then, so a request made again plays them, those of longest ago
// first, where fewer than SGDJAskedLeast others are left. Empty when nothing is, for a request that brought songs already.
NSArray<NSString *> *SGDJPickAsked(SGDJSource *request, NSArray<NSString *> *recent, NSSet<NSString *> *given, NSUInteger most);
// Where a request goes on: at the first of its `following`, whose songs are `songs`. Nil when they did not load: that one is
// tried again after the others, and the request has no songs until then.
SGDJSource *SGDJFollow(SGDJSource *request, NSArray<NSString *> *songs);
// As many of the picked `songs`, from the front, as come nearest to a length that chance draws: 14 to 20 minutes, or 30 to 40 for a set that the
// listener `asked` for, within the numbers of songs above. `lengths` has the seconds of those that are known, and the others count as 3.5 minutes.
NSArray<NSString *> *SGDJSetOf(NSArray<NSString *> *songs, NSDictionary<NSString *, NSNumber *> *lengths, BOOL asked, double (^random)(void));
// `most` of `songs` with the same distance between them, or all when there are no more: of thousands of Liked Songs, old and new ones.
NSArray<NSString *> *SGDJSpread(NSArray<NSString *> *songs, NSUInteger most);
NSArray<NSString *> *SGDJShuffled(NSArray<NSString *> *songs, double (^random)(void));
// The songs of the lists taking turns, each list from its top, where Spotify puts what fits it best. Each song once.
NSArray<NSString *> *SGDJTurns(NSArray<NSArray<NSString *> *> *lists);
// The address of the radio of a song, artist or album.
NSString *SGDJStation(NSString *uri);
// The radio that a set from `known`, a source of familiar songs, brings: of `heard`, a song played to its end in this
// session, or of a song of `known` that was not played lately, which then opens the radio's first set. Nil when there is
// neither.
SGDJSource *SGDJRadio(SGDJSource *known, NSSet<NSString *> *recent, NSString *heard, double (^random)(void));
// The radio of an artist of the songs the listener knows. `artists` has an artist's address once for each such song: more
// songs make it likelier, and one song is not enough. `draw` says how much likelier what is known of the artist makes it. Nil when none but `last`,
// whose radio came before, is left.
SGDJSource *SGDJArtistRadio(NSCountedSet<NSString *> *artists, NSString *last, double (^draw)(NSString *artist), double (^random)(void));
// The address of the artist with the 16 byte id of Spotify's metadata, nil for another length.
NSString *SGDJArtistURI(NSData *identifier);
// What plays next, with the DJ's songs before the listener's own queue. `next` is the queue and `added` the DJ's new set, as
// objects with a UID. The DJ's songs have a uid that starts with `mark`; those of the session `context` stay and those of
// an earlier one go. A song that is not in `waiting` (SGDJWaiting) was queued since and stays where Spotify put it. A nil
// `context` (something else plays) takes all of the DJ's songs out. Another device that plays the session fills it up with
// its own songs again, under the same uids: only the first of each stays, and none in `played`. Songs of `added` that are in
// `next` already are not put in again, and what Spotify added by itself stays last.
@protocol SGDJQueued <NSObject>
@property (nonatomic, readonly, copy) NSString *UID;
@property (nonatomic, readonly) id URI;   // NSURL or NSString
@property (nonatomic, readonly, copy) NSString *provider;
@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *metadata;
@end
// A song that Spotify added by itself behind what was queued.
BOOL SGDJIsAutoplay(id<SGDJQueued> song);
// The uids of the listener's songs behind the last of the DJ's, or of all when none is the DJ's. A song the listener queued
// since, or moved up, is before it.
NSSet<NSString *> *SGDJWaiting(NSArray<id<SGDJQueued>> *next, NSString *mark, NSSet<NSString *> *played);
NSArray *SGDJQueue(NSArray<id<SGDJQueued>> *next, NSArray *added, NSString *mark, NSString *context, NSSet<NSString *> *waiting, NSSet<NSString *> *played);
// How many songs of the session `context` are to come, repeats and `played` left out as above.
NSUInteger SGDJLeft(NSArray<id<SGDJQueued>> *next, NSString *context, NSSet<NSString *> *played);
// Whether two times are in one part of the day, of three hours by the clock in `zone`. Spotify makes daylist anew when one of
// its parts of the day begins, and does not say when that is.
BOOL SGDJSamePart(double one, double other, NSTimeZone *zone);
// The name of a context-resolve answer's playlist, nil when it has none.
NSString *SGDJNameIn(id json);
// The songs of a context-resolve answer, in its order, each once.
NSArray<NSString *> *SGDJTracksIn(id json);
// The playlists of a Made For You section.
NSArray<NSString *> *SGDJPlaylistsIn(id json);
// The playlists of a search answer that Spotify made for this listener alone, in its order. Their ids start with
// 37i9dQZEVX (Your Top Songs 2025 and 2026, read 2026-12-22); other listeners' copies and Spotify's public ones do not.
NSArray<NSString *> *SGDJOwnPlaylistsIn(NSData *answer);
