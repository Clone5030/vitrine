// What the charts of Listening stats share: a cell with a name and a readout over a plot, and the plot's touches. A tap and
// a finger drawn sideways choose in the plot; up and down stays the page's.
#import <UIKit/UIKit.h>

@interface SGChartPlot : UIView
// A tap, or a finger drawn sideways. For the chart to say.
- (void)touchedAt:(CGPoint)at tap:(BOOL)tap;
@end

@interface SGChartCell : UITableViewCell
// Both are left out of VoiceOver, whose elements are the plot's.
@property (nonatomic, readonly) UILabel *name, *readout;
- (instancetype)initWithPlot:(SGChartPlot *)plot height:(CGFloat)height;
// The fonts at the text size of now, which can change with the page open.
- (void)fitText;
@end

UIFont *SGChartLabelFont(void);
// Lines and bars that are not the chosen one: 3:1 on a card, more with Increase Contrast.
UIColor *SGChartRest(void);
