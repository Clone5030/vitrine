// The cell of a picture row (SGPictureRow, SGModPage.h).
#import "SGModPage.h"

@interface SGPictureCell : UITableViewCell
+ (CGFloat)heightFor:(SGModRow *)row width:(CGFloat)width;
+ (CGFloat)widthFor:(SGModRow *)row;   // that holds its cards at their widest, in a popover
// `waiting`: the row waits on a switch, so no card takes a touch and a tap reaches the row (SGModPage's nudge).
- (void)showRow:(SGModRow *)row waiting:(BOOL)waiting;
// The ring to the choice in effect, after something else changed it.
- (void)readSegment;
// A card was tapped and its choice stored, or it was the choice already.
@property (nonatomic, copy) void (^picked)(void);
@end
