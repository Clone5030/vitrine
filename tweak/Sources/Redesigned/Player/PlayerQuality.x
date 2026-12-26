// The streaming quality Spotify reports for the file playing, on a chip (PlayerChip.h) between the two times under the
// progress bar, in their font and color. Set again when the player reports a state, and when the unit lays out or appears; no timer.
// A tap opens the menu in PlayerQualityMenu.x, and the chip stays as it is until that has closed.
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

static void showQuality(void);

// A waveform and the quality's name on a chip, in a button as large as what it is touched by (SGRChipReach).
@interface SGRQualityChip : UIButton
- (void)show:(NSString *)name like:(UILabel *)time;
@property (nonatomic, readonly) CGFloat chipWidth;   // of the fill alone
@property (nonatomic, readonly) BOOL menuUp;
@end

@implementation SGRQualityChip {
    UIView *_face;
    UIImageView *_wave;
    UILabel *_name;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _face = [UIView new];
    _face.userInteractionEnabled = NO;
    SGRChipStyle(_face);
    _wave = [UIImageView new];
    _wave.contentMode = UIViewContentModeCenter;
    _name = [UILabel new];
    [_face addSubview:_wave];
    [_face addSubview:_name];
    [self addSubview:_face];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = SGL(@"Streaming quality");
    self.accessibilityHint = SGL(@"Opens a menu to change it");
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.menu = SGRQualityMenu();
    self.showsMenuAsPrimaryAction = YES;
    self.preferredMenuElementOrder = UIContextMenuConfigurationElementOrderFixed;
    return self;
}

- (void)show:(NSString *)name like:(UILabel *)time {
    BOOL font = ![_name.font isEqual:time.font], text = ![_name.text isEqualToString:name];
    if (font) {
        _name.font = time.font;
        _wave.image = SGRChipGlyph(@"waveform", time.font);
    }
    if (text) _name.text = self.accessibilityValue = name;
    UIColor *ink = SGRChipInk(time);
    if (![_name.textColor isEqual:ink]) _name.textColor = _wave.tintColor = ink;
    if (!font && !text) return;
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (CGFloat)chipWidth {
    return ceil(_wave.image.size.width) + SGRChipGlyphGap + ceil(_name.intrinsicContentSize.width) + 2 * SGRChipInsetX;
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(self.chipWidth + SGRChipReach.left + SGRChipReach.right,
                      ceil(_name.intrinsicContentSize.height) + 2 * SGRChipInsetY + SGRChipReach.top + SGRChipReach.bottom);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _face.frame = UIEdgeInsetsInsetRect(self.bounds, SGRChipReach);
    CGSize size = _face.bounds.size;
    CGFloat wave = ceil(_wave.image.size.width), name = MAX(0, size.width - 2 * SGRChipInsetX - wave - SGRChipGlyphGap);
    BOOL mirrored = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _wave.frame = CGRectMake(mirrored ? size.width - SGRChipInsetX - wave : SGRChipInsetX, 0, wave, size.height);
    _name.frame = CGRectMake(mirrored ? SGRChipInsetX : SGRChipInsetX + wave + SGRChipGlyphGap, 0, name, size.height);
}

// As the button to the next chorus beside it.
- (void)setHighlighted:(BOOL)highlighted {
    if (highlighted == self.highlighted) return;
    [super setHighlighted:highlighted];
    CGFloat alpha = highlighted ? 0.5 : 1;
    void (^dim)(void) = ^{ self->_name.alpha = self->_wave.alpha = alpha; };
    if (highlighted) dim();
    else [UIView animateWithDuration:0.2 animations:dim];
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willDisplayMenuForConfiguration:configuration animator:animator];
    _menuUp = YES;
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willEndForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willEndForConfiguration:configuration animator:animator];
    void (^closed)(void) = ^{
        self->_menuUp = NO;
        showQuality();
    };
    if (animator) [animator addCompletion:closed];
    else closed();
}
@end

NSString *SGRPlayerQualityNow(void) {
    // shortcut: nothing at all while Lossless files is on, since a file can take over from Spotify's stream with no
    // state report; ask SGLosslessPlaying here once the engine says when that changes.
    if (SGHidden(SGKeyLossless)) return nil;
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
    if (chip.menuUp) return;   // the menu hangs on it
    NSString *name = SGHidden(SGRKeyPlayerQuality) ? SGRPlayerQualityNow() : nil;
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
    SGRChipTakesTouches(host, chip);
    // Pinned to the times, not placed: Spotify's stack puts them there after the unit has laid out.
    NSLayoutConstraint *pin = objc_getAssociatedObject(chip, &kPinKey);
    if (!pin.active || pin.secondItem != taken.superview) {
        pin.active = NO;
        pin = [chip.centerYAnchor constraintEqualToAnchor:taken.superview.centerYAnchor];
        pin.constant = SGRChipRowDrop + (SGRChipReach.bottom - SGRChipReach.top) / 2;
        pin.active = YES;
        objc_setAssociatedObject(chip, &kPinKey, pin, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [chip show:SGL(name) like:taken];
    // Only where it fits with room to spare: nothing moves to make way. From the widths, as the times' own frames are
    // not final here either; the row is 24 points in from both edges (the tree).
    CGFloat side = (CGRectGetWidth(host.bounds) - chip.chipWidth) / 2 - 24 - 8;
    chip.hidden = MAX(taken.intrinsicContentSize.width, remaining.intrinsicContentSize.width) > side;
    // The button to the next chorus stands beside it, the two centered together.
    NSLayoutConstraint *middle = objc_getAssociatedObject(host, &kMiddleKey);
    middle.constant = SGRChorusPlaceBetween(host, taken, remaining, chip.hidden ? 0 : chip.chipWidth);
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
    [NSNotificationCenter.defaultCenter addObserverForName:UIAccessibilityDarkerSystemColorsStatusDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) { showQuality(); }];
    SGRequireClasses(@[@"_TtC20NowPlaying_ModesImpl19DurationElementUnit"]);
}
