#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerEvents.h"
#import "SGRBridges.h"
#import "SGRLogoMotion.h"
#import "SGRTokens.h"

static void *kListContext = &kListContext;

// A subview of the image view, there to hear of the window; it draws nothing itself.
@interface SGRLogoMotion : UIView
- (instancetype)initWithFrames:(SGRLogoFrames *)frames still:(UIImage *)still;
@end

@implementation SGRLogoMotion {
    SGRLogoFrames *_frames;
    UIImage *_still;
    NSUInteger _shown;       // the frame on screen
    NSUInteger _run;         // counts starts and stops: what an earlier run still has under way is dropped
    BOOL _moving, _seen;
    UIScrollView *_list;     // the page's, held while watched
}

// One for every logo, so that two pages never draw frames side by side.
static dispatch_queue_t drawing(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("vitrine.logo", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
    return queue;
}

- (instancetype)initWithFrames:(SGRLogoFrames *)frames still:(UIImage *)still {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _frames = frames;
    _still = still;
    _shown = frames.delays.count - 1;   // the first one comes next
    self.userInteractionEnabled = NO;
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationWillResignActiveNotification,
                                      NSProcessInfoPowerStateDidChangeNotification, UIAccessibilityReduceMotionStatusDidChangeNotification,
                                      NSProcessInfoThermalStateDidChangeNotification,
                                      SGRCoveringWindowDidChangeNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(updateSoon) name:name object:nil];
    }
    SGRObservePlayerTransition(self, ^(id owner) { [owner update]; }, ^(id owner) { [owner update]; });
    return self;
}

// The power and thermal states are reported off the main thread.
- (void)updateSoon {
    dispatch_async(dispatch_get_main_queue(), ^{ [self update]; });
}

- (BOOL)seen {
    UIWindow *window = self.window;
    return window && CGRectIntersectsRect([self.superview convertRect:self.superview.bounds toView:window], window.bounds);
}

- (void)update {
    _seen = [self seen];
    BOOL still = SGRReduceMotion();
    BOOL may = _seen && !still && UIApplication.sharedApplication.applicationState == UIApplicationStateActive
        && !NSProcessInfo.processInfo.lowPowerModeEnabled && NSProcessInfo.processInfo.thermalState < NSProcessInfoThermalStateSerious
        && !SGPlayerIsOpen() && !SGRCoveredByWindow(self);
    UIImageView *view = (UIImageView *)self.superview;
    if (still && view.image != _still) view.image = _still;
    if (may == _moving) return;
    _moving = may;
    _run++;
    if (may) [self drawNextFor:CACurrentMediaTime()];
}

// The frame after the one on screen, drawn now and shown at `due`, or as soon as it is drawn when the phone is slower
// than the logo: the frames then come late, and none is skipped or piles up.
- (void)drawNextFor:(CFTimeInterval)due {
    SGRLogoFrames *frames = _frames;
    NSUInteger run = _run, next = (_shown + 1) % frames.delays.count;
    __weak SGRLogoMotion *weakSelf = self;
    dispatch_async(drawing(), ^{
        CGImageRef frame = [frames newFrame:next];
        UIImage *image = frame ? [UIImage imageWithCGImage:frame] : nil;
        CGImageRelease(frame);
        dispatch_async(dispatch_get_main_queue(), ^{
            CFTimeInterval early = due - CACurrentMediaTime();
            if (early <= 0.001) return [weakSelf show:image at:next run:run];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(early * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf show:image at:next run:run];
            });
        });
    });
}

// A frame that cannot be read (its logo was removed or replaced under it) ends the run.
- (void)show:(UIImage *)image at:(NSUInteger)index run:(NSUInteger)run {
    if (run != _run || !image) return;
    ((UIImageView *)self.superview).image = image;
    _shown = index;
    [self drawNextFor:CACurrentMediaTime() + _frames.delays[index].doubleValue];
}

#pragma mark - on screen or not

- (void)didMoveToWindow {
    [super didMoveToWindow];
    UIView *list = self.window ? self.superview : nil;
    while (list && ![list isKindOfClass:UIScrollView.class]) list = list.superview;
    if (list != _list) {
        [_list removeObserver:self forKeyPath:@"contentOffset" context:kListContext];
        _list = (UIScrollView *)list;
        [_list addObserver:self forKeyPath:@"contentOffset" options:0 context:kListContext];
    }
    [self update];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != kListContext) return [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    if ([self seen] != _seen) [self update];
}

- (void)dealloc {
    [_list removeObserver:self forKeyPath:@"contentOffset" context:kListContext];
}

@end

void SGRPlayLogo(UIImageView *view, SGRLogoFrames *frames, UIImage *still) {
    static char kMotionKey;
    [(UIView *)objc_getAssociatedObject(view, &kMotionKey) removeFromSuperview];
    SGRLogoMotion *motion = frames ? [[SGRLogoMotion alloc] initWithFrames:frames still:still] : nil;
    objc_setAssociatedObject(view, &kMotionKey, motion, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (motion) [view addSubview:motion];
}
