// A logo's picture with the part of it that is shown in a frame, moved and resized with a finger.
#import <UIKit/UIKit.h>

@interface SGRLogoTrimView : UIView
@property (nonatomic, strong) UIImage *picture;
@property (nonatomic) CGRect trim;   // in shares of the picture; setting it does not run `changed`
@property (nonatomic, copy) void (^changed)(CGRect trim);   // once the finger lifts, or a step of VoiceOver's
@end
