#import <AVFoundation/AVFoundation.h>
#import "Core/SGCore.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/Player/PlayerEvents.h"
#import "SGRBridges.h"
#import "SGRMovingCover.h"
#import "SGRTokens.h"

NSNotificationName const SGRMovingCoverDidEndNotification = @"SGRMovingCoverDidEnd";

static void *kReadyContext = &kReadyContext, *kStatusContext = &kStatusContext;
static const NSTimeInterval kStopped = 0.2;    // motion switched off under it
static const NSTimeInterval kForPlayer = 0.15; // the player on its way: the cover it takes along is the still one

// Its own time, also inside the tab bar's animation.
static const UIViewAnimationOptions kFade = UIViewAnimationOptionOverrideInheritedDuration | UIViewAnimationOptionOverrideInheritedCurve;

static __weak SGRMovingCover *sg_playing;

@implementation SGRMovingCover {
    AVPlayer *_player;
    AVPlayerItem *_item;
    BOOL _shown, _leaving;
}

+ (Class)layerClass {
    return AVPlayerLayer.class;
}

+ (instancetype)playing {
    return sg_playing;
}

+ (BOOL)mayPlayIn:(UIView *)view {
    NSProcessInfo *phone = NSProcessInfo.processInfo;
    return view.window && UIApplication.sharedApplication.applicationState == UIApplicationStateActive
        && !SGPlayerIsOpen() && !SGRPlayerIsTransitioning() && !SGRCoveredByWindow(view)
        && !SGRReduceMotion() && UIAccessibilityIsVideoAutoplayEnabled()
        && !phone.lowPowerModeEnabled && phone.thermalState < NSProcessInfoThermalStateSerious;
}

+ (instancetype)play:(NSURL *)file over:(UIView *)still {
    [sg_playing leaveOver:kStopped];
    SGRMovingCover *cover = [[self alloc] initWithFile:file];
    cover.frame = still.bounds;
    [still addSubview:cover];
    sg_playing = cover;
    [cover->_player play];
    return cover;
}

- (instancetype)initWithFile:(NSURL *)file {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.alpha = 0;
    SGMotionHold(self, file);
    _item = [AVPlayerItem playerItemWithURL:file];
    _player = [AVPlayer playerWithPlayerItem:_item];
    _player.muted = YES;
    _player.actionAtItemEnd = AVPlayerActionAtItemEndPause;
    _player.allowsExternalPlayback = NO;
    _player.preventsDisplaySleepDuringVideoPlayback = NO;
    // A file on the phone: nothing to buffer against.
    _player.automaticallyWaitsToMinimizeStalling = NO;
    AVPlayerLayer *layer = (AVPlayerLayer *)self.layer;
    layer.player = _player;
    layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    [layer addObserver:self forKeyPath:@"readyForDisplay" options:0 context:kReadyContext];
    [_item addObserver:self forKeyPath:@"status" options:0 context:kStatusContext];

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(itemEnded) name:AVPlayerItemDidPlayToEndTimeNotification object:_item];
    for (NSNotificationName name in @[UIApplicationWillResignActiveNotification, NSProcessInfoPowerStateDidChangeNotification,
                                      NSProcessInfoThermalStateDidChangeNotification, UIAccessibilityReduceMotionStatusDidChangeNotification,
                                      UIAccessibilityVideoAutoplayStatusDidChangeNotification, SGRCoveringWindowDidChangeNotification]) {
        [center addObserver:self selector:@selector(checkSoon) name:name object:nil];
    }
    SGRObservePlayerTransition(self, ^(id owner) { [owner leaveOver:kForPlayer]; }, ^(id owner) { [owner checkSoon]; });
    return self;
}

- (void)dealloc {
    [self.layer removeObserver:self forKeyPath:@"readyForDisplay" context:kReadyContext];
    [_item removeObserver:self forKeyPath:@"status" context:kStatusContext];
}

- (NSTimeInterval)played {
    CMTime at = _player.currentTime;
    return CMTIME_IS_NUMERIC(at) ? CMTimeGetSeconds(at) : 0;
}

// Both, and the power and thermal states, are reported off the main thread.
- (void)itemEnded {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_ranOut = YES;
        [self leaveOver:SGRCrossfade];
    });
}

- (void)checkSoon {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![SGRMovingCover mayPlayIn:self]) [self leaveOver:kStopped];
    });
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != kReadyContext && context != kStatusContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    __weak SGRMovingCover *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf itemChanged]; });
}

- (void)itemChanged {
    if (_leaving) return;
    if (_item.status == AVPlayerItemStatusFailed) {
        SGLog(@"moving cover: the clip does not play (%@)", SGErrorCode(_item.error));
        [self leaveOver:0];
    } else if (!_shown && ((AVPlayerLayer *)self.layer).readyForDisplay) {
        _shown = YES;
        [UIView animateWithDuration:SGRCrossfade delay:0 options:kFade | UIViewAnimationOptionCurveEaseInOut animations:^{ self.alpha = 1; } completion:nil];
    }
}

// Its page left the screen, or Spotify took the cover away. It goes once UIKit is through with the views it moves.
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window || _leaving) return;
    [_player pause];
    dispatch_async(dispatch_get_main_queue(), ^{ [self leaveOver:0]; });
}

- (void)leaveOver:(NSTimeInterval)duration {
    if (_leaving) return;
    _leaving = YES;
    [_player pause];
    if (sg_playing == self) sg_playing = nil;
    if (duration > 0 && self.window) {
        [UIView animateWithDuration:duration delay:0 options:kFade | UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{ self.alpha = 0; } completion:^(BOOL finished) { [self removeFromSuperview]; }];
    } else {
        [self removeFromSuperview];
    }
    if (!sg_playing) [NSNotificationCenter.defaultCenter postNotificationName:SGRMovingCoverDidEndNotification object:nil];
}

@end
