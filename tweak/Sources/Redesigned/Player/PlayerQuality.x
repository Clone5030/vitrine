// The streaming quality Spotify reports for the file playing, on a chip (PlayerChip.h) between the two times under the
// progress bar, in their font and color. Set again when the player reports a state, and when the unit lays out or appears; no timer.
//
// Tree (trees/clean/player/01.txt): DurationElementUnit's view holds the two time labels PlayerControls.x names.
// The AI DJ's player has its own unit and shows none.
#import <objc/message.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Lossless/SGLossless.h"
#import "Shared/Player/PlayerState.h"
#import "PlayerChorus.h"
#import "PlayerChip.h"
#import "PlayerQuality.h"

static char kTakenKey, kRemainingKey, kChipKey, kPinKey, kMiddleKey;
static __weak UIView *sg_host;

// A waveform and the quality's name.
@interface SGRQualityChip : UIView
- (void)show:(NSString *)name like:(UILabel *)time;
@end

@implementation SGRQualityChip {
    UIImageView *_wave;
    UILabel *_name;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    SGRChipStyle(self);
    _wave = [UIImageView new];
    _wave.contentMode = UIViewContentModeCenter;
    _name = [UILabel new];
    [self addSubview:_wave];
    [self addSubview:_name];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitStaticText;
    self.accessibilityLabel = SGL(@"Streaming quality");
    return self;
}

- (void)show:(NSString *)name like:(UILabel *)time {
    BOOL font = ![_name.font isEqual:time.font], text = ![_name.text isEqualToString:name];
    if (font) {
        _name.font = time.font;
        _wave.image = SGRChipGlyph(@"waveform", time.font);
    }
    if (text) _name.text = self.accessibilityValue = name;
    if (![_name.textColor isEqual:time.textColor]) _name.textColor = _wave.tintColor = time.textColor;
    if (!font && !text) return;
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (CGSize)intrinsicContentSize {
    CGSize name = _name.intrinsicContentSize;
    return CGSizeMake(ceil(_wave.image.size.width) + SGRChipGlyphGap + ceil(name.width) + 2 * SGRChipInsetX,
                      ceil(name.height) + 2 * SGRChipInsetY);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    CGFloat wave = ceil(_wave.image.size.width), name = MAX(0, size.width - 2 * SGRChipInsetX - wave - SGRChipGlyphGap);
    BOOL mirrored = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _wave.frame = CGRectMake(mirrored ? size.width - SGRChipInsetX - wave : SGRChipInsetX, 0, wave, size.height);
    _name.frame = CGRectMake(mirrored ? SGRChipInsetX : SGRChipInsetX + wave + SGRChipGlyphGap, 0, name, size.height);
}
@end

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
    SGRQualityChip *chip = objc_getAssociatedObject(host, &kChipKey);
    NSString *name = qualityName();
    UILabel *taken = (UILabel *)SGRFindByIdentifier(host, @"now-playing-time-take-label-internal", &kTakenKey);
    UILabel *remaining = (UILabel *)SGRFindByIdentifier(host, @"now-playing-time-remaning-label-internal", &kRemainingKey);
    if (!name || ![taken isKindOfClass:UILabel.class] || ![remaining isKindOfClass:UILabel.class]) {
        chip.hidden = YES;
        if (chip && taken && remaining) SGRChorusPlaceBetween(host, taken, remaining, 0);
        return;
    }
    if (!chip) {
        chip = [SGRQualityChip new];
        objc_setAssociatedObject(host, &kChipKey, chip, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        chip.translatesAutoresizingMaskIntoConstraints = NO;
        [host addSubview:chip];
        NSLayoutConstraint *middle = [chip.centerXAnchor constraintEqualToAnchor:host.centerXAnchor];
        middle.active = YES;
        objc_setAssociatedObject(host, &kMiddleKey, middle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Pinned to the times, not placed: Spotify's stack puts them there after the unit has laid out.
    NSLayoutConstraint *pin = objc_getAssociatedObject(chip, &kPinKey);
    if (!pin.active || pin.secondItem != taken.superview) {
        pin.active = NO;
        pin = [chip.centerYAnchor constraintEqualToAnchor:taken.superview.centerYAnchor];
        pin.constant = SGRChipRowDrop;
        pin.active = YES;
        objc_setAssociatedObject(chip, &kPinKey, pin, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [chip show:SGL(name) like:taken];
    // Only where it fits with room to spare: nothing moves to make way. From the widths, as the times' own frames are
    // not final here either; the row is 24 points in from both edges (the tree).
    CGFloat side = (CGRectGetWidth(host.bounds) - chip.intrinsicContentSize.width) / 2 - 24 - 8;
    chip.hidden = MAX(taken.intrinsicContentSize.width, remaining.intrinsicContentSize.width) > side;
    // The button to the next chorus stands beside it, the two centered together.
    NSLayoutConstraint *middle = objc_getAssociatedObject(host, &kMiddleKey);
    middle.constant = SGRChorusPlaceBetween(host, taken, remaining, chip.hidden ? 0 : chip.intrinsicContentSize.width);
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
