// What turns without end on the page under the open player stands still there: the playing indicator of a list, the
// rainbow of Mod Settings, the ring of a waiting download. Spotify's player lies over the whole page and keeps it in the
// window, so nothing told these that nobody sees them, and each frame of theirs had the player over them drawn again as
// well: with the backdrop's own frames in between, it was over half of what the open player cost.
//
// Only what repeats for ever is stopped, each on its own layer: UIKit waits for the end of any other animation, a push
// made from the player among them. A layer goes on from where it stood as the player starts to close.
#import "Core/SGCore.h"
#import "PlayerEvents.h"
#import "PlayerState.h"

static NSHashTable<CALayer *> *sg_stopped;
static BOOL sg_moves;   // the player opens or closes, a finger that holds it halfway included

static BOOL turnsForEver(CALayer *layer) {
    for (NSString *key in layer.animationKeys) {
        if ([layer animationForKey:key].repeatCount > 1e6) return YES;
    }
    return NO;
}

static void stopUnder(CALayer *layer) {
    if (layer.speed == 1 && turnsForEver(layer)) {
        CFTimeInterval at = [layer convertTime:CACurrentMediaTime() fromLayer:nil];
        layer.speed = 0;
        layer.timeOffset = at;
        [sg_stopped addObject:layer];
        return;
    }
    if (layer.hidden) return;
    for (CALayer *sub in layer.sublayers) stopUnder(sub);
}

static void goOn(void) {
    for (CALayer *layer in sg_stopped) {
        CFTimeInterval at = layer.timeOffset;
        layer.speed = 1;
        layer.timeOffset = layer.beginTime = 0;
        layer.beginTime = [layer convertTime:CACurrentMediaTime() fromLayer:nil] - at;
    }
    [sg_stopped removeAllObjects];
}

// In a wide window (an iPad's) the player is part of the page, which stays in sight, and not presented over it.
BOOL SGPlayerCovers(UIWindow *window) {
    UIViewController *over = window.rootViewController.presentedViewController;
    return SGPlayerIsOpen() && over && !over.isBeingDismissed && SGClassNamed(over.class, @"NowPlaying");
}

static void stopWhatIsUnder(void) {
    if (sg_moves) return;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (SGPlayerCovers(window)) stopUnder(window.rootViewController.view.layer);
        }
    }
}

// The next song's row takes the indicator a moment after the song does, and a song that goes on gets its own back.
@interface SGUnderPlayerWatcher : NSObject <SGPlayerStateObserver>
@end
@implementation SGUnderPlayerWatcher
- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (!SGPlayerIsOpen()) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(look) object:nil];
    [self performSelector:@selector(look) withObject:nil afterDelay:1];
}
- (void)look { stopWhatIsUnder(); }
@end

%ctor {
    static SGUnderPlayerWatcher *watcher;
    watcher = [SGUnderPlayerWatcher new];
    sg_stopped = [NSHashTable weakObjectsHashTable];
    SGAddPlayerStateObserver(watcher);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:SGPlayerTransitionNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        sg_moves = YES;
        goOn();
    }];
    [center addObserverForName:SGPlayerTransitionEndedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        sg_moves = NO;
        goOn();
        stopWhatIsUnder();
    }];
}
