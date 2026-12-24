// The line being sung, over the player's progress bar: bright as far as it is sung and dim past it, a chevron after it, a
// tap opening the lyrics. The lyrics page's three dots stand there through a long break before a line. One row, no box.
// The upright player's (PlayerLyricLine.x) and the landscape one's (PlayerLandscape.x) are each a view of their own.
//
// The lines, their times and the clock are the lyrics page's (Shared/Lyrics/Lyrics.h). A line is drawn once, dim and
// bright; a mask moves over the bright one, and a line too long for the row moves on with the singing. Both are Core
// Animation timelines on a layer whose clock is laid against the song's, so nothing of the mod's runs from one line to
// the next: one timer wakes the view when the line changes, and nothing at all while the song rests or the view is not
// seen. Main thread only, but for the functions at the top.
#import <UIKit/UIKit.h>
#import "Shared/Lyrics/Lyrics.h"

#pragma mark - the timing (LyricLineTiming.m)

// The lines the row can show, in order: timed ones with something to read. nil for a song without any.
NSArray<SGKaraokeLine *> *SGRLyricRowLines(NSArray<SGKaraokeLine *> *lines);

typedef struct {
    NSInteger line;               // the line shown, -1 for none
    NSInteger restFrom, restTo;   // with none shown: when the singing stopped and when it goes on, restTo -1 for never
    NSInteger change;             // when this next changes, -1 for never
} SGRLyricMoment;
// What the row shows at `ms`. A line stays through a short pause, and goes a moment after it is sung out when a break as
// long as the lyrics page's (SGKaraokeBreakMinMs) or the end of the song follows.
SGRLyricMoment SGRLyricMomentAt(NSArray<SGKaraokeLine *> *lines, NSInteger ms);

// How far a line is sung over time: x is a distance from where its reading starts, t the seconds since the line's start.
// Neither ever goes back. `ends` has where each word starts and ends (two numbers a word).
NSArray<NSValue *> *SGRLyricSweep(SGKaraokeLine *line, NSArray<NSNumber *> *ends);
CGFloat SGRLyricSweepAt(NSArray<NSValue *> *sweep, double t);
// How far a line `width` wide is moved on in a row of `room`, over the same time: the singing stays in the row, and the
// movement is evened out, so it does not stop and start with the words.
NSArray<NSValue *> *SGRLyricGlide(NSArray<NSValue *> *sweep, CGFloat width, CGFloat room);
// The same in steps, for Reduce Motion: each starts at the first word the one before had no room for, as it is sung.
NSArray<NSValue *> *SGRLyricParts(SGKaraokeLine *line, NSArray<NSNumber *> *ends, CGFloat width, CGFloat room);

#pragma mark - the row (SGRLyricLine.m)

@interface SGRLyricLineView : UIView
// Off while something is over it or the player is away: nothing runs then.
@property (nonatomic) BOOL held;
// Its height at the text size now.
+ (CGFloat)rowHeight;
// Reads the song, the line and the clock again. Cheap when nothing changed.
- (void)follow;
@end
