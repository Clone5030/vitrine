// One session of Vitrine DJ from its start on: when the next set is made, when it goes in the queue or plays at once, and when
// its introduction is said. While a session plays, one set is kept ready, its introduction recorded, for whatever comes first: few
// songs are left, none is left, or the listener asks for another set.
//
// A set that the listener asked for starts with a lead, a few words that were recorded before: a greeting, or that something else comes now. They
// are said at once, while the songs are picked and start to load.
//
// Foundation only, with the rest of the DJ behind a protocol: harness/vitrine-dj runs it with slow answers and none, on a
// made-up clock. Main queue.
#import <Foundation/Foundation.h>
#import "SGDJLines.h"
#import "SGDJSets.h"

// Something the DJ says, as sound: mono floats.
@interface SGDJClip : NSObject
+ (instancetype)clip:(NSData *)samples rate:(double)rate;
@property (nonatomic, readonly) NSData *samples;
@property (nonatomic, readonly) double rate, length;   // samples a second, and seconds
- (instancetype)then:(SGDJClip *)next;                 // both, one after the other
@end

// Samples at another rate, by straight lines between them, which speech over music does not show.
NSData *SGDJResampled(NSData *samples, double from, double to);

@interface SGDJSet : NSObject
@property (nonatomic, copy) NSArray<NSString *> *songs;
@property (nonatomic, strong) SGDJSource *source;
@property (nonatomic) BOOL asked;                 // the listener asked for what is in it
@property (nonatomic) BOOL goesOn;                // with what they asked for before
@property (nonatomic) BOOL tasters;               // songs unlike each other, while the listener searches
@property (nonatomic) BOOL find;                  // its first song is a good find (SGDJTaste.h)
@property (nonatomic) BOOL plain;                 // without an introduction: an album goes on
@property (nonatomic, copy) NSString *made;       // what songs were picked by then, for SGDJStudio's -stands:
@property (nonatomic, copy) NSString *account;    // and its `account`
@property (nonatomic, copy) NSString *reason;     // SGDJReason's, and the names in it
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *names;
@property (nonatomic) double began;               // when it did, in Unix seconds, 0 until then
@property (nonatomic) BOOL quiet;                 // nothing is said of it: `plain`, played again, or by how much the DJ is to talk
@property (nonatomic) BOOL recorded;              // its introduction is there, or will not be
@property (nonatomic, strong) SGDJClip *clip;     // the introduction, nil without one
@property (nonatomic, copy) NSArray<NSString *> *lines;   // what it says (SGDJIntroduction)
@property (nonatomic) BOOL hurries;               // it is to play now: its words are the ready-made ones
@property (nonatomic, copy) dispatch_block_t hurry;   // says so to who still waits for an AI's (SGDJVoice.m), nil when nobody does
@property (nonatomic, copy) NSString *spoken;     // SGDJStudio's `speech` when it was recorded
@property (nonatomic) BOOL acknowledged;          // it began with words on the change
@property (nonatomic) double singing;             // when its first song starts to sing, -1 when that is not known
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *late;   // when those of its songs sing that are to start near it (SGDJLateSinging), in seconds
@end

// What the player reports.
@interface SGDJNow : NSObject
@property (nonatomic, copy) NSString *song;       // nil when a session has run out, or nothing plays
@property (nonatomic, copy) NSString *context;
@property (nonatomic) BOOL mine;                  // a session that this phone started
@property (nonatomic) BOOL queued;                // the song is not one of the session's: the listener queued it
@property (nonatomic) BOOL plays, paused;         // a paused song plays too
@property (nonatomic) BOOL refused;               // the X was tapped on the song before: that it was left is no skip
@property (nonatomic) BOOL undone;                // and then the X was taken back: this is that song again, and that the one between was left is no skip either
@property (nonatomic) double from;                // where the listener had left it, in seconds
@property (nonatomic) BOOL loads;                 // it is to play and has no sound yet, or no more
@property (nonatomic) double position, duration;  // seconds
@property (nonatomic) double reported;            // when the player reported the position
@property (nonatomic) NSUInteger left;            // the session's songs to come that the report has, which can be fewer than there are
@end

// How much the DJ talks, as the setting stores it.
typedef NS_ENUM(NSInteger, SGDJTalks) {
    SGDJTalksAlways,     // of every set
    SGDJTalksSometimes,  // of a request, and of the others after two sets without a word
    SGDJTalksAsked,      // of a request only
};

@protocol SGDJStudio <NSObject>
@property (nonatomic, readonly) double clock;               // seconds
@property (nonatomic, readonly) NSString *account;
@property (nonatomic, readonly) SGDJTalks talks;
@property (nonatomic, readonly) NSString *silence;          // why nothing is to be said now, nil when something can be
@property (nonatomic, readonly) BOOL startsLate;            // songs with a long intro are to start near their singing
@property (nonatomic, readonly) NSString *taken;            // why the song cannot be silent for a moment, nil when it can
@property (nonatomic, readonly) NSString *speech;           // the language that is spoken
@property (nonatomic, readonly) double speed;               // the song's
@property (nonatomic, readonly) double position;            // where the song is now, in seconds
@property (nonatomic, readonly) BOOL elsewhere;              // another device plays, and nothing is heard here
@property (nonatomic, readonly) double said;                // how much of the last clip was heard, -1 before its first word
- (void)after:(double)seconds do:(dispatch_block_t)block;
- (void)pick:(void (^)(SGDJSet *set))done;                  // nil when there are no songs; never answers once it is called again
- (void)record:(SGDJSet *)set done:(dispatch_block_t)done;  // fills in its `clip` and `singing`
- (SGDJClip *)lead:(SGDJLead)lead;                          // a new one each time, nil when none is recorded
- (void)kept:(NSString *)song;                              // the search has ended with it: the next set is to go on from there
- (BOOL)stands:(SGDJSet *)set;                              // it still fits the account, the settings by which songs are picked, what the listener wants more or less of, and the moment
- (void)unpick:(SGDJSet *)set;                              // it will not play
- (void)began:(SGDJSet *)set again:(BOOL)again sets:(NSArray<SGDJSet *> *)sets;   // `sets` has the last ones with this one at the end, to be kept
- (void)left:(void (^)(NSUInteger left))done;               // SGDJKeeper's
- (void)add:(SGDJSet *)set to:(NSString *)context replacing:(BOOL)replacing done:(void (^)(BOOL added))done;
- (void)leave:(NSArray<NSString *> *)songs in:(NSString *)context done:(void (^)(BOOL out))done;   // SGDJKeeper's
- (void)play:(SGDJSet *)set done:(void (^)(BOOL starts))done;   // in a session of its own
- (void)foundNothing;                                       // no set for a start: tells the listener
- (void)playsNothing:(BOOL)over;                            // Spotify does not play the song: tells the listener. `over`: nor will it until they press play
- (void)say:(SGDJClip *)clip alone:(BOOL)alone;             // over the song, or with the song silent under it; nil ends it
- (void)seek:(double)to;
- (void)log:(NSString *)line;
@end

@interface SGDJShow : NSObject
// `sets` are those that `began:again:sets:` gave last, nil at first.
- (instancetype)initWithStudio:(id<SGDJStudio>)studio sets:(NSArray<SGDJSet *> *)sets;
// The listener asked for a set. `fresh`: what was picked before is not what they want now, as after a request.
- (void)start:(BOOL)fresh;
// Other music plays, and the DJ is to go on when its last song is over: picks a set and records its introduction. The next change of the song forgets
// it, unless -takeOver: plays it before that -now:left:. That says whether it does: not without a set that is ready with its introduction, as what plays would be cut off later.
- (void)prepare;
- (BOOL)takeOver:(NSString *)song;   // `song` is the one Spotify goes on with
@property (nonatomic, readonly) BOOL starts;  // a set is to play at once, and has not begun
@property (nonatomic, readonly) BOOL ready;   // a set is ready for that
@property (nonatomic, readonly) SGDJSet *next;   // the one that was picked and has not begun
// What a set is picked by has changed: the one that is ready is picked anew when it no longer fits.
- (void)look;
// The listener skips one song after the other (SGDJSearches): the DJ says nothing and plays songs that are unlike each other, until one is heard
// for 30 s. The next set goes on from that one and takes the place of the others.
@property (nonatomic, readonly) BOOL searching;
@property (nonatomic, readonly) SGDJSet *playing;   // the set whose song plays, nil for a song of the listener's and when the set is not known
@property (nonatomic, readonly) NSArray<SGDJSet *> *sets;   // the last ones, the newest at the end
// The set before the one that plays, nil when there is none of this account's. -back plays it from its start; the set that it cuts off is
// no longer one of `sets`, so that the next one goes back further.
@property (nonatomic, readonly) SGDJSet *before;
- (void)back;
// The set that plays is the last one: none follows, and what was ready or in the queue already is taken back. The listener's own queue then
// plays, and after it nothing. It holds until that is over, or the listener starts the DJ or other music.
@property (nonatomic, readonly) BOOL ends;
- (void)end:(BOOL)ends;
// The listener asked for music in words, and what they mean is looked up. A start follows when something was found.
- (void)hear;
// The listener started other music: a set that was to play at once does not, unless the player was told to play it. Before -now:left: of that music.
- (void)leave;   // another account signs in: what is ready, or being picked, is not for it
- (void)drop;
// At each report of the player's. `position` is where the song before was when it was left.
- (void)now:(SGDJNow *)now left:(double)position;
// At the reports between, of the same song. Spotify stays at 0 s when its server refuses a song or the connection is slow.
// While nothing moves the DJ picks no set and starts none by itself, and it goes on when a song plays again.
- (void)reports:(SGDJNow *)now;
@property (nonatomic, readonly) BOOL stuck;       // for so long that the listener was told
@property (nonatomic, readonly) BOOL unheard;     // the song before never moved: that it was left says nothing
// Where the song is, ten times a second while something is said.
- (void)position:(SGDJNow *)now;
@property (nonatomic, readonly) BOOL talks;
@property (nonatomic, readonly) BOOL speaks;      // words, with the song silent under them: until it is heard, the player shows the DJ in its place
- (double)heard:(double)position;                 // of the song that plays, which can have started near its singing
@end
