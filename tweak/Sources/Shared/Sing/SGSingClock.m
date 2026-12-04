// The debug clock (build 75): the phone's time as HH:mm:ss at the top of the screen, under the status bar, over every
// page, so a moment in the debug report's lines (stamped in the same local time) can be matched to what was seen or
// heard. A window of its own that lets every touch through. Off unless the Karaoke page's "Show clock (debug)" is on.
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Sing.h"

@interface SGSingClockWindow : UIWindow
@end

@implementation SGSingClockWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    return nil;
}
@end

static SGSingClockWindow *sg_clockWindow;
static UILabel *sg_clockLabel;
static NSDateFormatter *sg_clockFormat;

static UIWindowScene *foregroundScene(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] && scene.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)scene;
    }
    return nil;
}

static void clockTick(void) {
    if (!SGHidden(SGKeySingClock)) {
        sg_clockWindow.hidden = YES;
        return;
    }
    UIWindowScene *scene = foregroundScene();
    if (!scene) return;
    if (!sg_clockWindow || sg_clockWindow.windowScene != scene) {
        sg_clockWindow.hidden = YES;
        sg_clockWindow = [[SGSingClockWindow alloc] initWithWindowScene:scene];
        sg_clockWindow.windowLevel = UIWindowLevelAlert + 100;
        sg_clockWindow.backgroundColor = UIColor.clearColor;
        sg_clockWindow.userInteractionEnabled = NO;
        UIViewController *controller = [UIViewController new];
        controller.view.backgroundColor = UIColor.clearColor;
        controller.view.userInteractionEnabled = NO;
        sg_clockWindow.rootViewController = controller;
        sg_clockLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 96, 24)];
        sg_clockLabel.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold];
        sg_clockLabel.textColor = UIColor.whiteColor;
        sg_clockLabel.textAlignment = NSTextAlignmentCenter;
        sg_clockLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
        sg_clockLabel.layer.cornerRadius = 8;
        sg_clockLabel.layer.masksToBounds = YES;
        [controller.view addSubview:sg_clockLabel];
    }
    CGRect bounds = scene.coordinateSpace.bounds;
    CGFloat top = scene.statusBarManager.statusBarFrame.size.height;
    sg_clockWindow.frame = CGRectMake((bounds.size.width - 96) / 2, top + 2, 96, 24);
    sg_clockLabel.frame = CGRectMake(0, 0, 96, 24);
    if (!sg_clockFormat) {
        sg_clockFormat = [NSDateFormatter new];
        sg_clockFormat.dateFormat = @"HH:mm:ss";
    }
    sg_clockLabel.text = [sg_clockFormat stringFromDate:NSDate.date];
    sg_clockWindow.hidden = NO;
}

void SGSingClockStart(void) {
    static NSTimer *timer;
    if (timer) return;
    timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) { clockTick(); }];
}
