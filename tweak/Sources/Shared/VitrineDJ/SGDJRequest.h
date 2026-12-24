// What a listener's words ask Vitrine DJ for (SGDJRead), and which of the things Spotify's search finds for them fit
// (SGDJBest). The search ranks by meaning and forgives typos, so what is here takes the talk around the words away,
// tells an artist, song or album from a mood, genre or activity, and checks that a playlist is about the words.
// Foundation only: harness/vitrine-dj scores it on recorded answers.
#import <Foundation/Foundation.h>
#import "SGDJSets.h"

@interface SGDJRequest : NSObject
@property (nonatomic, copy) NSString *words;     // what to look for, without the talk around it; nil for nothing in particular
@property (nonatomic, copy) NSString *without;   // an artist to leave out
@property (nonatomic, copy) NSString *title;     // all of it, or all after "play", when that could be a title: "Ain't No Sunshine", "Let's Dance"
@property (nonatomic) BOOL playing;              // like the song that plays: "more like this"
@property (nonatomic) BOOL like;                 // songs like it, not only its own
@property (nonatomic) BOOL artist;               // the words name an artist: "songs by Heart"
@property (nonatomic) BOOL album;                // the words name an album: "the album Rumours"
@property (nonatomic) BOOL queue;                // "queue Hello", "play Hello next": after what plays, which goes on
@property (nonatomic) BOOL again;                // the song that plays, in the queue: "queue this song"
@property (nonatomic, copy) NSString *orTitle;   // with "next" at its end, that can be a title's: "play thank u, next"
@property (nonatomic) BOOL mood;                 // the words are a mood, in a language other than English; SGDJBest knows the English ones
@property (nonatomic) BOOL change;               // "more upbeat": goes with what was asked before
@property (nonatomic) BOOL liked;                // the listener's own Liked Songs
@property (nonatomic, strong) NSNumber *kind;    // the listener asked for one of the DJ's own kinds (SGDJKind): "something new"
@end
// English only; words in another language are looked for as they are.
SGDJRequest *SGDJRead(NSString *text);
// The same for a listener who uses `languages` ("es-MX", "en-US"): the first of them that knows how the request is put reads it
// (SGDJPhrases.m), and English when none does.
SGDJRequest *SGDJReadIn(NSString *text, NSArray<NSString *> *languages);

// One thing of a search answer.
@interface SGDJFound : NSObject
@property (nonatomic, copy) NSString *uri, *name;
@property (nonatomic, copy) NSArray<NSString *> *artists;   // a song's or album's
@property (nonatomic, copy) NSString *artist;               // the first one's uri
@property (nonatomic, copy) NSArray<NSString *> *tags;      // what Spotify says one of its playlists is about
@property (nonatomic) BOOL made;                            // one of Spotify's own playlists
@property (nonatomic) NSUInteger count;                     // a playlist's songs, 0 when the answer does not say
@end
NSArray<SGDJFound *> *SGDJFoundIn(NSData *answer);

typedef NS_ENUM(NSInteger, SGDJHeard) { SGDJHeardPlaylists, SGDJHeardArtist, SGDJHeardLike, SGDJHeardSong, SGDJHeardAlbum, SGDJHeardLiked };

@interface SGDJChoice : NSObject
@property (nonatomic) SGDJHeard heard;
@property (nonatomic, copy) NSString *name;                 // what was understood, for the listener
@property (nonatomic, copy) NSArray<NSString *> *sources;   // what Spotify lists the songs of
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *lists;   // the names of Spotify's own playlists among them, by source
@property (nonatomic, copy) NSString *first;                // the song asked for, played first
@property (nonatomic) BOOL loose;                           // goes with a part of the words only
@property (nonatomic, copy) NSArray<NSString *> *more;      // other playlists for the same words
@end
// The words that say which music, with "mix" after them: Spotify's search answers them with the playlists it makes for
// this listener, "Work Mix" for "music for work".
NSString *SGDJMixWords(NSString *words);
// A request with all that Spotify's search found for it, and what Apple's model read in it (SGDJReading.swift).
@interface SGDJHearing : NSObject
@property (nonatomic, strong) SGDJRequest *request;
@property (nonatomic, copy) NSArray<SGDJFound *> *found;    // for the request's words, artists alone when they name one
@property (nonatomic, copy) NSArray<SGDJFound *> *mixes;    // for SGDJMixWords, playlists alone
@property (nonatomic, copy) NSArray<NSString *> *names;     // the artists, songs and albums the model heard
@property (nonatomic, strong) SGDJFound *artist;            // one of them that Spotify has
@property (nonatomic, copy) NSArray<SGDJHearing *> *searched;   // each of the model's searches
@end
// What fits best but for the sources in `tried`: what the words themselves name, else what the model heard. Nil when
// nothing is left.
SGDJChoice *SGDJBest(SGDJHearing *hearing, NSSet<NSString *> *tried);
// The same, with `more` for playlists.
SGDJChoice *SGDJBestAndMore(SGDJHearing *hearing, NSSet<NSString *> *tried);
// What a request goes on with once its songs have played, the closest first: more playlists for the words, then the radios of the
// artists or the album it named, and those of the first songs of `set`, its first one. `choice` is nil for songs that an AI named.
NSArray<NSString *> *SGDJFollowing(SGDJChoice *choice, NSArray<NSString *> *set);
// The first of `names` that is in the listener's own words, as the model adds names of its own, and is no genre or mood.
NSString *SGDJNameSaid(NSArray<NSString *> *names, NSString *said);
// `found`, but of several songs called `title` the first by an artist that the listener `plays` is in the place of the first one.
NSArray<SGDJFound *> *SGDJPlayedFirst(NSArray<SGDJFound *> *found, NSString *title, BOOL (^plays)(SGDJFound *song));
// The song, album or artist called `title` among the first few found, nil for none.
SGDJChoice *SGDJTitled(NSString *title, NSArray<SGDJFound *> *found);
// What to put in the queue for a request that says so. A name on its own is a song's before anything else's: "queue Hello".
SGDJChoice *SGDJBestToQueue(SGDJHearing *hearing);
// And its songs, of the `songs` that the choice's sources have: the one that was named, an album in its order, or SGDJQueuedMost of the rest.
// None of `recent`, the oldest first, as long as there are enough others.
enum { SGDJQueuedMost = 5 };
NSArray<NSString *> *SGDJSongsToQueue(SGDJChoice *choice, NSArray<NSString *> *songs, NSArray<NSString *> *recent);
// The artist the words name among the first few found, nil for none.
SGDJFound *SGDJArtistNamed(NSString *words, NSArray<SGDJFound *> *found);
// The first song found whose title and artist are both in `line`, a title and an artist an AI wrote.
SGDJFound *SGDJSongNamed(NSString *line, NSArray<SGDJFound *> *found);
