// What the sources and headers built here name of UIKit, on the Mac.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
@class UIColor, UIView, UIViewController;
extern NSNotificationName const UIApplicationDidBecomeActiveNotification;
typedef NS_ENUM(NSInteger, UIApplicationState) { UIApplicationStateActive, UIApplicationStateInactive, UIApplicationStateBackground };
@interface UIApplication : NSObject
@property (class, nonatomic, readonly) UIApplication *sharedApplication;
@property (nonatomic, readonly) UIApplicationState applicationState;
@end
typedef NS_ENUM(NSInteger, UIImpactFeedbackStyle) { UIImpactFeedbackStyleLight, UIImpactFeedbackStyleMedium };
@interface UIImpactFeedbackGenerator : NSObject
- (instancetype)initWithStyle:(UIImpactFeedbackStyle)style;
- (void)impactOccurred;
@end
// EpisodeOffer.x's.
@interface UIView : NSObject
@end
@interface UIWindow : UIView
@end
extern NSNotificationName const UISceneDidActivateNotification;
typedef NS_ENUM(NSInteger, UISceneActivationState) { UISceneActivationStateForegroundActive, UISceneActivationStateBackground = 2 };
@interface UIScene : NSObject
@property (nonatomic, readonly) UISceneActivationState activationState;
@end
@interface UIWindowScene : UIScene
@end
@interface UIApplication (Scenes)
@property (nonatomic, readonly) NSSet<UIScene *> *connectedScenes;
@end
