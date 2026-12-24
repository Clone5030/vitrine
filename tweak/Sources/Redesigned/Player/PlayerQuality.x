// The streaming quality Spotify reports for the file playing, between the two times under the progress bar, in their
// font and color. Set again when the player reports a state, and when the unit lays out or appears; no timer.
//
// Tree (trees/clean/player/01.txt): DurationElementUnit's view holds the two time labels PlayerControls.x names.
// The AI DJ's player has its own unit and shows none.
#import <objc/message.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Lossless/SGLossless.h"
#import "Shared/Player/PlayerState.h"
#import "PlayerChorus.h"
#import "PlayerQuality.h"

static char kTakenKey, kRemainingKey, kLabelKey, kPinKey, kMiddleKey;
static __weak UIView *sg_host;

static NSString *qualityName(void) {
    // shortcut: nothing at all while Lossless files is on, since a file can take over from Spotify's stream with no
    // state report; ask SGLosslessPlaying here once the engine says when that changes.
    if (!SGHidden(SGRKeyPlayerQuality) || SGHidden(SGKeyLossless)) return nil;
    id state = SGPlayerState();
    if (![state respondsToSelector:NSSelectorFromString(@"playbackQuality")]) return nil;
    id quality = [state valueForKey:@"playbackQuality"];
    SEL level = NSSelectorFromString(@"bitrateLevel"), name = NSSelectorFromString(@"bitrateLevelToString:");
    if (![quality respondsToSelector:level] || ![quality respondsToSelector:name]) return nil;
    NSUInteger value = ((NSUInteger (*)(id, SEL))objc_msgSend)(quality, level);
    return SGRQualityName(((id (*)(id, SEL, NSUInteger))objc_msgSend)(quality, name, value));
}

static void showQuality(void) {
    UIView *host = sg_host;
    if (!host) return;
    UILabel *label = objc_getAssociatedObject(host, &kLabelKey);
    NSString *name = qualityName();
    UILabel *taken = (UILabel *)SGRFindByIdentifier(host, @"now-playing-time-take-label-internal", &kTakenKey);
    UILabel *remaining = (UILabel *)SGRFindByIdentifier(host, @"now-playing-time-remaning-label-internal", &kRemainingKey);
    if (!name || ![taken isKindOfClass:UILabel.class] || ![remaining isKindOfClass:UILabel.class]) {
        label.hidden = YES;
        if (label && taken && remaining) SGRChorusPlaceBetween(host, taken, remaining, 0);
        return;
    }
    if (!label) {
        label = [UILabel new];
        label.accessibilityLabel = SGL(@"Streaming quality");
        objc_setAssociatedObject(host, &kLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [host addSubview:label];
        NSLayoutConstraint *middle = [label.centerXAnchor constraintEqualToAnchor:host.centerXAnchor];
        middle.active = YES;
        objc_setAssociatedObject(host, &kMiddleKey, middle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Pinned to the times, not placed: Spotify's stack puts them there after the unit has laid out.
    NSLayoutConstraint *pin = objc_getAssociatedObject(label, &kPinKey);
    if (!pin.active || pin.secondItem != taken.superview) {
        pin.active = NO;
        pin = [label.centerYAnchor constraintEqualToAnchor:taken.superview.centerYAnchor];
        pin.active = YES;
        objc_setAssociatedObject(label, &kPinKey, pin, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    label.font = taken.font;
    label.textColor = taken.textColor;
    label.text = SGL(name);
    label.accessibilityValue = label.text;
    // Only where it fits with room to spare: nothing moves to make way. From the widths, as the times' own frames are
    // not final here either; the row is 24 points in from both edges (the tree).
    CGFloat side = (CGRectGetWidth(host.bounds) - label.intrinsicContentSize.width) / 2 - 24 - 8;
    label.hidden = MAX(taken.intrinsicContentSize.width, remaining.intrinsicContentSize.width) > side;
    // The button to the next chorus stands beside it, the two centered together.
    NSLayoutConstraint *middle = objc_getAssociatedObject(host, &kMiddleKey);
    middle.constant = SGRChorusPlaceBetween(host, taken, remaining, label.hidden ? 0 : label.intrinsicContentSize.width);
}

@interface SGRPlayerQualityWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGRPlayerQualityWatcher
- (void)playerStateDidChange:(SPTPlayerState *)state {
}
// Every report, not only changes: the level can move within a song.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    showQuality();
}
@end

static SGRPlayerQualityWatcher *sg_watcher;

%hook _TtC20NowPlaying_ModesImpl19DurationElementUnit
- (void)viewDidLayoutSubviews {
    %orig;
    sg_host = ((UIViewController *)self).viewIfLoaded;
    showQuality();
}
// A paused song reports nothing, and the switch can have changed while the player was away.
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    showQuality();
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    sg_watcher = [SGRPlayerQualityWatcher new];
    SGAddPlayerStateObserver(sg_watcher);
    [NSNotificationCenter.defaultCenter addObserverForName:SGRChorusDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) { showQuality(); }];
    SGRequireClasses(@[@"_TtC20NowPlaying_ModesImpl19DurationElementUnit"]);
}
