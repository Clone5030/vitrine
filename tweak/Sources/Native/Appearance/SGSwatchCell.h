// A row of the native look's settings that picks a color: the title over a circle for each preset, a ring round the
// chosen one, and a rainbow circle last for a color of one's own (SGAccentSwatches.m, Home/HomeGradientSwatches.m).
#import <UIKit/UIKit.h>

@interface SGSwatches : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSArray<NSString *> *names;   // of the presets, and the custom one's last
@property (nonatomic, copy) NSInteger (^color)(NSInteger index);   // 0xRRGGBB; the last index asks for the custom one
@property (nonatomic, copy) NSInteger (^chosen)(void);
@property (nonatomic, copy) void (^pick)(NSInteger index);
@property (nonatomic, copy) void (^pickCustom)(void (^picked)(void));
@property (nonatomic) BOOL recolorsPage;   // the page's other rows wear the color
@end

UITableViewCell *SGSwatchCellFor(UITableView *table, SGSwatches *swatches);
