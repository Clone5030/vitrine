// One sentence of the DJ's from its first word until the music has its sound back: whether it is said over the song's
// first bars or alone, with the song silent under it and then started over, and what ends it. Foundation only:
// harness/vitrine-dj runs it on the Mac.
#import <Foundation/Foundation.h>

// Whether a sentence of `length` seconds, said from `position` in the song, is over before the singing starts at
// `singing` (-1 when that is not known). The song plays at `speed`, the sentence always at 1.
BOOL SGDJFitsIntro(double length, double position, double singing, double speed);

typedef NS_OPTIONS(NSUInteger, SGDJTalkStep) {
    SGDJTalkGoesOn = 0,
    SGDJTalkStop = 1 << 0,     // the voice stops, and the music has its sound: the talk is over
    SGDJTalkRewind = 1 << 1,   // the song goes to `back`
    SGDJTalkMore = 1 << 2,     // it is over, and what is said after it can begin
};

@interface SGDJTalk : NSObject
// `position` is where the song is. Times are in seconds, of one clock.
- (instancetype)initWithSong:(NSString *)song length:(double)length alone:(BOOL)alone position:(double)position now:(double)now;
@property (nonatomic, readonly) BOOL alone;
@property (nonatomic) double back;                       // where the song starts after a sentence said alone
@property (nonatomic) BOOL waits;                        // another one is to come: the song stays silent for 1.5 s more
@property (nonatomic, readonly, copy) NSString *outcome; // for the log, once it is over; nil when all went as it should
// What to do now. `plays` is NO for a pause, `position` was reported by the player at `reported`, and `said` is how much
// of the sentence the output has played, -1 before its first word.
- (SGDJTalkStep)song:(NSString *)song plays:(BOOL)plays position:(double)position reported:(double)reported said:(double)said now:(double)now;
@end
