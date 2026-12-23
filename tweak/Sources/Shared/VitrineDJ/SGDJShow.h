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
@property (nonatomic) BOOL plain;                 // without an introduction: an album goes on
@property (nonatomic, copy) NSString *made;       // SGDJStudio's `conditions` when it was picked
@property (nonatomic) BOOL recorded;              // its introduction is there, or will not be
@property (nonatomic, strong) SGDJClip *clip;     // the introduction, nil without one
@property (nonatomic, copy) NSString *spoken;     // SGDJStudio's `speech` when it was recorded
@property (nonatomic) BOOL acknowledged;          // it began with words on the change
@property (nonatomic) double singing;             // when its first song starts to sing, -1 when that is not known
@end

// What the player reports.
@interface SGDJNow : NSObject
@property (nonatomic, copy) NSString *song;       // nil when a session has run out, or nothing plays
@property (nonatomic, copy) NSString *context;
@property (nonatomic) BOOL mine;                  // a session that this phone started
@property (nonatomic) BOOL plays, paused;         // a paused song plays too
@property (nonatomic) double position, duration;  // seconds
@property (nonatomic) double reported;            // when the player reported the position
@property (nonatomic) NSUInteger left;            // the session's songs to come that the report has, which can be fewer than there are
@end

@protocol SGDJStudio <NSObject>
@property (nonatomic, readonly) double clock;               // seconds
@property (nonatomic, readonly) NSString *conditions;       // the account and the settings by which songs are picked
@property (nonatomic, readonly) NSString *silence;          // why nothing is to be said now, nil when something can be
@property (nonatomic, readonly) NSString *speech;           // the language that is spoken
@property (nonatomic, readonly) double speed;               // the song's
@property (nonatomic, readonly) double said;                // how much of the last clip was heard, -1 before its first word
- (void)after:(double)seconds do:(dispatch_block_t)block;
- (void)pick:(void (^)(SGDJSet *set))done;                  // nil when there are no songs; never answers once it is called again
- (void)record:(SGDJSet *)set done:(dispatch_block_t)done;  // fills in its `clip` and `singing`
- (SGDJClip *)lead:(SGDJLead)lead;                          // a new one each time, nil when none is recorded
- (void)unpick:(SGDJSet *)set;                              // it will not play
- (void)left:(void (^)(NSUInteger left))done;               // SGDJKeeper's
- (void)add:(SGDJSet *)set to:(NSString *)context done:(void (^)(BOOL added))done;
- (void)play:(SGDJSet *)set done:(void (^)(BOOL starts))done;   // in a session of its own
- (void)foundNothing;                                       // no set for a start: tells the listener
- (void)say:(SGDJClip *)clip alone:(BOOL)alone;             // over the song, or with the song silent under it; nil ends it
- (void)seek:(double)to;
- (void)log:(NSString *)line;
@end

@interface SGDJShow : NSObject
- (instancetype)initWithStudio:(id<SGDJStudio>)studio;
// The listener asked for a set. `fresh`: what was picked before is not what they want now, as after a request.
- (void)start:(BOOL)fresh;
@property (nonatomic, readonly) BOOL ready;   // a set is ready for that
// The listener asked for music in words, and what they mean is looked up. A start follows when something was found.
- (void)hear;
// At each report of the player's. `position` is where the song before was when it was left.
- (void)now:(SGDJNow *)now left:(double)position;
// Where the song is, ten times a second while something is said.
- (void)position:(SGDJNow *)now;
@property (nonatomic, readonly) BOOL talks;
@end
