// Room for the whole letter in Spotify's one-line labels. Encore's row gives its second line the height of the explicit
// or video badge beside it: SPTEncoreLabel 13 high for a 13pt font whose line needs 15.7, so the tail of a g ends at the
// label's edge (9.1.90). The label's own UILabel fills it and draws within its bounds, so that one grows past the row's
// line, about the same middle: the letters stay where they were, and Spotify's layout keeps its numbers.
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"

%hook SPTEncoreLabel
- (void)layoutSubviews {
    %orig;
    UILabel *text = (UILabel *)((UIView *)self).subviews.firstObject;
    CGSize size = text.bounds.size;
    if (![text isKindOfClass:UILabel.class] || size.height < 1 || size.height >= text.font.lineHeight || !text.text.length) return;
    // Arabic and Japanese come from fonts with taller lines than the label's.
    CGFloat height = [text textRectForBounds:CGRectMake(0, 0, size.width, CGFLOAT_MAX) limitedToNumberOfLines:1].size.height;
    if (height > size.height) text.bounds = CGRectMake(0, 0, size.width, ceil(height));
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    SGRequireClasses(@[@"SPTEncoreLabel"]);
    %init;
}
