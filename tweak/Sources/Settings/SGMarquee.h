// A line of text that scrolls when it does not fit, the way iOS's own titles do: it rests at its start (the
// right end for Hebrew or Arabic), runs one way until a copy of it that follows stands where it began, and rests again,
// faded at each edge it runs past. After two turns it stays at its start, until its text changes, it comes back into a
// window, the app comes to the front or `scrollAgain` is called. Text that fits stands still. Under Reduce Motion and in Low Power
// Mode it ends in "…" instead. SGMotion.h has the switches that keep it going round, and going in Low Power Mode.
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

@interface SGMarqueeLabel : UIView
@property (nonatomic, copy) NSString *text;
// Text with its own type, in place of the three around it.
@property (nonatomic, copy) NSAttributedString *attributedText;
@property (nonatomic, strong) UIFont *font;
@property (nonatomic, strong) UIColor *textColor;
// While YES no new turn begins; one under way runs to its end. NO by default.
@property (nonatomic) BOOL held;
// The same for a paused song. A line that goes round without end (SGKeyMotionTitles) goes on all the same.
@property (nonatomic) BOOL paused;
// A line shown with this one, set on both: they start over together, and neither leaves its start while the other moves.
// Two that go round without end each keep their own time.
@property (nonatomic, weak) SGMarqueeLabel *partner;
// For a line that is not up for long, as a lyric's: the rest before each turn and the points a second. 0 is the usual.
@property (nonatomic) CFTimeInterval rest;
@property (nonatomic) CGFloat speed;
// From the start and for two turns, the partner too: for a line that came back into sight without leaving its window, or a
// new song whose line reads the same.
- (void)scrollAgain;
@end
