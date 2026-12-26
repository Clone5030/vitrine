// SkinArt.m's one call Mac Catalyst does not have: the narrow Verdana comes back as wide as it is.
#import <UIKit/UIKit.h>
@interface UIFontDescriptor (SGCheckMatrix)
- (UIFontDescriptor *)sg_withMatrix:(CGAffineTransform)matrix;
@end
#define fontDescriptorWithMatrix sg_withMatrix
