// The cover art as a background: shrunk until no shape of it survives, blurred, under a scrim
// darkening toward the bottom.
#import <UIKit/UIKit.h>

UIImage *SGBackdropSample(UIImage *cover);
// The scrim runs from 0.40 black at the top to `bottomAlpha` at the bottom.
UIView *SGBackdropMake(CGRect frame, CGFloat bottomAlpha);
UIImageView *SGBackdropImageView(UIView *backdrop);
