#import <UIKit/UIKit.h>
#import "SGPortCardDrawing.h"

// MediaPlayer can ask for the same still for both preview and video. Each invocation
// completes on a worker with the image, or nil if cancelled or unable to draw.
typedef void (^SGPortCardImageRequest)(BOOL (^current)(void), void (^reply)(UIImage *));

@interface SGPortNativeCard : NSObject
@property(nonatomic,readonly) UIImage *cover;
@property(nonatomic,readonly) BOOL coverOnly;
- (instancetype)initWithStyle:(NSDictionary *)style cover:(UIImage *)cover
                        title:(NSString *)title artist:(NSString *)artist album:(NSString *)album;
- (SGPortCardImageRequest)requestForIdentifier:(NSString *)identifier cue:(SGPortCardCueText *)cue;
@end
