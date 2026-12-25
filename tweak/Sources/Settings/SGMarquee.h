// A line of text that scrolls when it does not fit, the way iOS's own titles do: it rests at its start (the
// right end for Hebrew or Arabic), runs one way until a copy of it that follows stands where it began, and rests again,
// faded at each edge it runs past. Text that fits stands still. Under Reduce Motion and in Low Power
// Mode it ends in "…" instead.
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
// A line shown with this one, set on both: they start over together, and neither leaves its start while the other moves.
@property (nonatomic, weak) SGMarqueeLabel *partner;
@end
