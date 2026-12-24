// What Vitrine DJ says before a set: what the set is, then which song starts it, each in one of its ready-made lines with
// the names filled in. A line is used only when what it says is known to be true. Foundation only: harness/vitrine-dj checks
// it on the Mac.
#import <Foundation/Foundation.h>
#import "SGDJSets.h"
@class SGPlay;

typedef NS_OPTIONS(NSUInteger, SGDJFacts) {
    SGDJFactAsked = 1 << 0,        // the set answers a request, and nothing else is said of it
    SGDJFactKnown = 1 << 1,        // songs the listener knows
    SGDJFactMostPlayed = 1 << 2,   // the most played songs of Listening stats
    SGDJFactNew = 1 << 3,          // Discover Weekly or Release Radar
    SGDJFactPopular = 1 << 4,      // a chart
    SGDJFactListed = 1 << 5,       // the name of the playlist is known, and it is no mix
    SGDJFactDecade = 1 << 6,       // the mix of a decade
    SGDJFactPast = 1 << 7,         // which is not the present one
    SGDJFactGenre = 1 << 8,        // the mix of a genre
    SGDJFactMood = 1 << 9,         // the mix of a mood or an activity
    SGDJFactUsual = 1 << 10,       // a mix close to what the listener plays, of which nothing else can be said
    SGDJFactLike = 1 << 11,        // the radio of a song or artist whose name is known, or an artist's mix
    SGDJFactListening = 1 << 12,   // and the listener played that one lately (SGDJListened)
    SGDJFactAround = 1 << 13,      // a song's radio, and the set starts with that song
    SGDJFactQueued = 1 << 15,      // the radio of a song that the listener queued and heard to its end
    SGDJFactLiked = 1 << 16,       // or liked just now
    SGDJFactChristmas = 1 << 17,   // the music of the season
    SGDJFactHalloween = 1 << 18,
    SGDJFactBefore = 1 << 19,      // songs the listener played a lot, but not for months
    SGDJFactBest = 1 << 20,        // the best songs of a year in a genre
    SGDJFactSaved = 1 << 21,       // the listener's Liked Songs
    SGDJFactMoment = 1 << 22,      // its list goes with the hour, the day or the car
    SGDJFactNear = 1 << 23,        // of one that goes on: songs close to what was asked for, whose own songs have played
    SGDJFactFind = 1 << 24,        // songs the listener knows, after a good find (SGDJTaste.h) that the DJ played before
    SGDJFactEnded = 1 << 25,       // like the album, or the last song, that has just ended
    SGDJFactGoesOn = 1 << 14,      // another set of what the listener asked for: of a request (SGDJFactAsked when its words are known), or of a kind
};

// What is true of a set of `source` that starts with `song`. `asked` is for a request of the listener's, `listened` is SGDJListened's
// answer, and `year` is the present one. Adds the names that the lines for these facts have places for to `names`.
SGDJFacts SGDJFactsOf(SGDJSource *source, BOOL asked, NSString *song, NSSet<NSString *> *listened, NSInteger year, NSMutableDictionary<NSString *, NSString *> *names);
// The same for a set that goes on with a request, or with the kind that was asked for. `request` is as `asked` above.
SGDJFacts SGDJFactsOfMore(SGDJSource *source, BOOL request, NSMutableDictionary<NSString *, NSString *> *names);
// What a mix is about, taken out of its name: "Rock" of "Rock Mix", and the number alone of "60s Mix", since other languages write
// something else after it. Nil when the name has another form, as it can in another language. The DJ never says "Mix".
NSString *SGDJTopic(SGDJAbout about, NSString *name);
// `plays` without those that the DJ chose: its songs say nothing about what the listener likes. `chosen` holds the DJ's plays by address,
// and by when they were left (`end`) and the time from their start to that (`ms`), in which the same play in `plays` ended.
NSArray<SGPlay *> *SGDJOwnPlays(NSArray<SGPlay *> *plays, NSArray<SGPlay *> *chosen);
// The addresses of the songs played most in the 30 days before `now` (Unix seconds), `most` of them at most.
NSArray<NSString *> *SGDJTopSongs(NSArray<SGPlay *> *plays, int64_t now, NSUInteger most);
// The addresses of the songs that the listener played five times or more, but nobody, the DJ too, in the 180 days before `now`: the most played
// first, `most` of them at most. `own` are the listener's plays of `all`. The log goes back to the first day with Vitrine, or as far as the
// history does that the listener imported from Spotify. Plays of its short form have no address and do not count.
NSArray<NSString *> *SGDJThrowbacks(NSArray<SGPlay *> *own, NSArray<SGPlay *> *all, int64_t now, NSUInteger most);
// The addresses of the songs and the names of the artists that were played three times or more in the 7 days before `now`. Once can be chance,
// and what is older is not "lately".
NSSet<NSString *> *SGDJListened(NSArray<SGPlay *> *plays, int64_t now);
// Why the set was picked, in a few words for the screen, in English and with places for names as in the lines below. `asked` is
// whether the listener asked for it, and the names it needs are added to `names`.
NSString *SGDJReason(SGDJSource *source, BOOL asked, NSMutableDictionary<NSString *, NSString *> *names);
// `line` with its names filled in.
NSString *SGDJFilled(NSString *line, NSDictionary<NSString *, NSString *> *names);
// What the DJ says, a line in English for each part: what the set is, and its first song, which one that goes on mostly leaves out. None of them is in `said`, what it said
// of the last sets (SGDJMemory.h). When all that fit the set were said, one that is true of any set takes their place, and when those were too, only its first song is named. {song}, {artist}, {request}, {playlist}, {decade}, {genre}, {mood} and {seed} stand for names, so that each language
// can put them where they belong. The translations are in Core/Languages.
NSArray<NSString *> *SGDJIntroduction(SGDJFacts facts, NSArray<NSString *> *said, double (^random)(void));
// What is said before the introduction of a set, or while it is not ready yet.
typedef NS_ENUM(NSInteger, SGDJLead) {
    SGDJLeadGreeting,   // the DJ has not played for a while
    SGDJLeadChange,     // the listener left the set before, and something else comes
    SGDJLeadRequest,    // what the listener asked for is looked up
};
enum { SGDJLeads = SGDJLeadRequest + 1 };
// A line in English for `lead` that is not in `said`, nil when all of them are. `named`: the listener's name is known, and half of the
// greetings have a place for it.
NSString *SGDJLeadLine(SGDJLead lead, BOOL named, NSArray<NSString *> *said, double (^random)(void));
// Every line of `lead`, for the harness, and every greeting with a name.
NSArray<NSString *> *SGDJLeadLines(SGDJLead lead);
NSArray<NSString *> *SGDJNamedLines(void);
// The listener's name as the DJ says it: one line of 40 characters at most, nil for none.
NSString *SGDJNameOf(id stored);
// What an AI is asked, so that it says `text`, an introduction with its names filled in, in words of its own. `language` is its English name.
NSString *SGDJWritingAsked(NSString *text, NSString *language);
// The AI's `answer` to that, with the places of `line` for names back in it. Nil when it cannot be used: a name of `line` is missing or was
// changed, it is long, says "mix", or holds a number, quoted words or, but for German, a capital letter in a sentence that `line` does not have. Those can be made up.
NSString *SGDJWritten(NSString *answer, NSString *line, NSDictionary<NSString *, NSString *> *names, NSString *language);
// The sentence in pieces, in order: @[text, language] for a name that a voice of `voice` cannot read, as it is written in
// another script ("热恋冰淇淋" in an English sentence), else @[text].
NSArray<NSArray<NSString *> *> *SGDJPieces(NSString *line, NSDictionary<NSString *, NSString *> *names, NSString *voice);
// A song's title as one says it: "Creep", not "Creep - 2017 Remaster" or "Creep (feat. X)".
NSString *SGDJSpokenTitle(NSString *title);
// "pt" of "pt-BR".
NSString *SGDJBaseOf(NSString *language);
// Every line that says what a set is, and every one that brings in its first song, for the harness.
NSArray<NSString *> *SGDJSetLines(void);
NSArray<NSString *> *SGDJFirstSongLines(void);
// When the singing starts, in seconds, in Spotify's answer to color-lyrics/v2/track/<id>; -1 when it does not say.
double SGDJSingingStart(id json);
