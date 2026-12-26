// Save button (Appearance), Plain and Star: Spotify's circled plus and tick on a song swapped for a plus and a checkmark
// without their circles, or for a star, outlined and then filled, the saved song's in the accent.
//
// The Add button (id=Components.UI.AddToButton, a UIButton) draws its state with a Lottie animation in a
// StateMicroInteractionView<AddToButtonState>: a circled plus when the song is not saved, an accent circle with a tick
// when it is. It is the same button in the player, the now playing bar, search and the cards. Spotify marks a saved
// song's button selected ("Added to playlist"), so the button's own selected state tells which. The animation goes
// transparent and a glyph of the Kit's stands in its place. The page headers draw their own copy (SGRActionRow.m).
//
// A saved song's row on an album page has a plain image button instead (id=Components.UI.CurateUndoButton, "Add to
// another playlist"), there only while the song is saved. A playlist's row has an Encore Tertiary button drawing its tick
// in an SPTEncoreIconView (id=Components.UI.CurationButton, "Saved"). It is never marked selected, so its icon's color
// tells: a saved song's is in the accent, a plus is white or gray.
//
// While Spotify plays its recommended songs, the player has a "Don't play this" button beside Add: an Encore Tertiary
// button drawing a thin cross in an SPTEncoreIconView. It gets a cross of the checkmark's size and weight.
//
// Search's first result has its Add button on a glass circle (SGRPlainCheckOnGlass): there the plus is always drawn plain,
// Spotify's own circle ringing the glass's otherwise, and a saved song's tick follows the setting.
//
// Each glyph is as large as the icons beside it, which the size Spotify drew its own at tells: the row's 16 pt ⋯, the
// 20 or 24 pt buttons of a card and the now playing bar, and the player's shuffle and repeat. A plus and the cross are as
// bright as those too: dimmed in a row, white elsewhere.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "SGRKit.h"

// Symbol point sizes. A bold checkmark draws about 0.9 of its own: 14, 20 and 22 pt.
static const CGFloat kRowSize = 16, kCardSize = 22, kPlayerSize = 24, kGlassSize = 18;
// A star is wider than a checkmark of its point size and closes up when bold.
static const CGFloat kStarScale = 0.92;
static NSString *const kAddId = @"Components.UI.AddToButton", *const kRowTickId = @"Components.UI.CurateUndoButton",
                *const kPlaylistTickId = @"Components.UI.CurationButton",
                *const kBanId = @"feedback_headunit_right_ban_button_accessibility_identifier";

@interface NSObject (SGRPlainCheckIcon)
- (UIColor *)foregroundColor;
@end

static char kGlyphKey, kAnimationKey, kIconKey, kSavedKey, kSymbolKey, kSizeKey, kTouchedKey, kOnGlassKey;
// How long after a touch a change to saved is taken for the answer to it.
static const CFTimeInterval kAnswerTime = 2;

static SGRSaveLook launchLook(void) {
    static SGRSaveLook look;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ look = SGRSaveLookPicked(); });
    return look;
}

BOOL SGRPlainCheckOn(void) { return launchLook() != SGRSaveLookCircle; }

NSString *SGRSaveSymbol(BOOL saved) {
    if (launchLook() == SGRSaveLookStar) return saved ? @"star.fill" : @"star";
    return saved ? @"checkmark" : @"plus";
}

static UIView *animationIn(UIView *button) {
    static Class lottie;
    if (!lottie) lottie = NSClassFromString(@"Lottie.LottieAnimationView");
    return SGFindRemembered(button, &kAnimationKey, ^BOOL(UIView *v) { return lottie && [v isKindOfClass:lottie]; });
}

// The Add button's animation is 56 pt wide for a 24 pt icon: 42 in a row, 75 in the player.
static CGFloat sizeForAnimation(CGFloat width) {
    return width < 50 ? kRowSize : width < 65 ? kCardSize : kPlayerSize;
}

static UIColor *restColor(CGFloat size) {
    return size <= kRowSize ? SGRSecondary() : SGRPrimary();
}

// The Kit's glyph over `button`, made once and drawn again only for another symbol or size; it takes no touches, so the button still gets the tap.
static UIImageView *glyphOver(UIView *button, NSString *symbol, CGFloat size) {
    UIImageView *glyph = objc_getAssociatedObject(button, &kGlyphKey);
    if (!glyph) {
        glyph = [[UIImageView alloc] initWithFrame:button.bounds];
        glyph.tintColor = restColor(size);
        glyph.contentMode = UIViewContentModeCenter;
        glyph.userInteractionEnabled = NO;
        glyph.isAccessibilityElement = NO;
        objc_setAssociatedObject(button, &kGlyphKey, glyph, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (objc_getAssociatedObject(glyph, &kSymbolKey) != symbol || [objc_getAssociatedObject(glyph, &kSizeKey) doubleValue] != size) {
        BOOL star = [symbol hasPrefix:@"star"];
        UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:star ? size * kStarScale : size
                                                                                                   weight:star ? UIImageSymbolWeightSemibold : UIImageSymbolWeightBold];
        glyph.image = [UIImage systemImageNamed:symbol withConfiguration:configuration];
        objc_setAssociatedObject(glyph, &kSymbolKey, symbol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(glyph, &kSizeKey, @(size), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glyph.superview != button) [button addSubview:glyph];
    if (!CGRectEqualToRect(glyph.frame, button.bounds)) glyph.frame = button.bounds;
    return glyph;
}

void SGRBounceCheck(UIImageView *check) {
    if (SGRReduceMotion() || !check.window) return;
    if (@available(iOS 17.0, *)) {
        [check addSymbolEffect:[NSSymbolBounceEffect bounceUpEffect]];
        return;
    }
    check.transform = CGAffineTransformMakeScale(0.7, 0.7);
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.45 initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction animations:^{ check.transform = CGAffineTransformIdentity; } completion:nil];
}

// A change to saved also comes with another song in the player or a reused row, so only one that follows a touch of
// the button bounces.
static void noteTouches(UIView *button) {
    if (objc_getAssociatedObject(button, &kTouchedKey) || ![button isKindOfClass:UIControl.class]) return;
    objc_setAssociatedObject(button, &kTouchedKey, @0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakButton = button;
    [(UIControl *)button addAction:[UIAction actionWithHandler:^(UIAction *action) {
        UIView *touched = weakButton;
        if (touched) objc_setAssociatedObject(touched, &kTouchedKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }] forControlEvents:UIControlEventTouchDown];
}

// Colors only when the state changes: Follow the cover paints a saved song's checkmark after this, told by the identifier.
static void showCheck(UIView *button, BOOL saved, CGFloat size) {
    UIImageView *check = glyphOver(button, SGRSaveSymbol(saved), size);
    NSNumber *shown = objc_getAssociatedObject(button, &kSavedKey);
    if (shown && shown.boolValue == saved) {
        // A plus laid out small first and then at its own size is as bright as that one.
        if (!saved && check.tintColor != restColor(size)) check.tintColor = restColor(size);
        return;
    }
    objc_setAssociatedObject(button, &kSavedKey, @(saved), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    noteTouches(button);
    check.tintColor = saved ? SGRAccent() : restColor(size);
    if (saved && shown && CACurrentMediaTime() - [objc_getAssociatedObject(button, &kTouchedKey) doubleValue] < kAnswerTime) SGRBounceCheck(check);
    check.accessibilityIdentifier = saved ? SGRPlainCheckIdentifier : nil;
    [button setNeedsLayout];    // an icon first laid out after its button tells its size then
}

// Alpha, not hidden: Spotify's own state keeps running under the glyph.
static void conceal(UIView *drawn) {
    if (drawn && drawn.alpha != 0) drawn.alpha = 0;
}

// Spotify's own icon back on a button the Kit no longer draws over.
static void giveBack(UIButton *button, UIView *animation) {
    UIImageView *glyph = objc_getAssociatedObject(button, &kGlyphKey);
    if (!glyph.superview) return;
    [glyph removeFromSuperview];
    animation.alpha = 1;
    objc_setAssociatedObject(button, &kSavedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void showState(UIButton *button) {
    NSString *name = button.accessibilityIdentifier;
    if ([name isEqualToString:kAddId]) {
        UIView *animation = animationIn(button);
        // Its container, the button's own subview, is laid out with the button; the animation itself only after it.
        CGFloat width = animation.superview.bounds.size.width;
        if (width <= 0) return;    // selected before its first layout, which comes back here
        BOOL onGlass = objc_getAssociatedObject(button, &kOnGlassKey) != nil;
        if (!SGRPlainCheckOn() && (!onGlass || button.isSelected)) {
            giveBack(button, animation);
            return;
        }
        conceal(animation);
        showCheck(button, button.isSelected, onGlass ? kGlassSize : sizeForAnimation(width));
    } else if (SGRPlainCheckOn() && [name isEqualToString:kRowTickId]) {
        UIImageView *tick = button.imageView;
        if (!tick.image) return;
        conceal(tick);
        showCheck(button, YES, kRowSize);
    }
}

void SGRPlainCheckOnGlass(UIButton *button, BOOL on) {
    if ((objc_getAssociatedObject(button, &kOnGlassKey) != nil) != on) {
        objc_setAssociatedObject(button, &kOnGlassKey, on ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!on && !SGRPlainCheckOn()) giveBack(button, animationIn(button));
    }
    showState(button);
}

// The accent at launch, which SGRAccent.x made Spotify's green into.
static CGFloat launchAccent[3];

// A saved song's icon is in the accent. A white or gray one has no saturation to tell it by, but Spotify builds its green
// from RGB and the plus from a gray, so an RGB color that is the accent is a saved song's too.
static BOOL isSavedColor(UIColor *color) {
    CGFloat h, saturation = 0, brightness, r, g, b, a;
    if ([color getHue:&h saturation:&saturation brightness:&brightness alpha:&a] && saturation > 0.2) return YES;
    CGColorSpaceRef space = CGColorGetColorSpace(color.CGColor);
    if (!space || CGColorSpaceGetModel(space) != kCGColorSpaceModelRGB || ![color getRed:&r green:&g blue:&b alpha:&a]) return NO;
    return fabs(r - launchAccent[0]) < 0.01 && fabs(g - launchAccent[1]) < 0.01 && fabs(b - launchAccent[2]) < 0.01;
}

static void showEncoreState(UIView *button) {
    NSString *name = button.accessibilityIdentifier;
    BOOL ban = [name isEqualToString:kBanId];
    if (!ban && ![name isEqualToString:kPlaylistTickId]) return;
    static Class icon;
    if (!icon) icon = NSClassFromString(@"SPTEncoreIconView");
    UIView *drawn = SGFindRemembered(button, &kIconKey, ^BOOL(UIView *v) { return icon && [v isKindOfClass:icon]; });
    if (!drawn) return;
    conceal(drawn);
    if (ban) {
        glyphOver(button, @"xmark", kPlayerSize);
        return;
    }
    conceal(animationIn(button));    // hidden but for a save, which it would draw over the glyph with its circle
    UIColor *color = [drawn respondsToSelector:@selector(foregroundColor)] ? [drawn foregroundColor] : nil;
    showCheck(button, isSavedColor(color), MAX(drawn.bounds.size.width, kRowSize));
}

%hook UIButton
- (void)layoutSubviews {
    %orig;
    if (SGRPlainCheckOn() || objc_getAssociatedObject(self, &kOnGlassKey)) showState(self);
}

- (void)setSelected:(BOOL)selected {
    %orig;
    if (SGRPlainCheckOn() || objc_getAssociatedObject(self, &kOnGlassKey)) showState(self);
}
%end

%hook _TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button8Tertiary
- (void)layoutSubviews {
    %orig;
    if (SGRPlainCheckOn()) showEncoreState((UIView *)self);
}
%end

%ctor {
    // Installed with the setting off as well, for the buttons on glass.
    if (!SGRedesignedUI()) return;
    NSInteger rgb = SGRAccentRGB();
    launchAccent[0] = ((rgb >> 16) & 0xFF) / 255.0;
    launchAccent[1] = ((rgb >> 8) & 0xFF) / 255.0;
    launchAccent[2] = (rgb & 0xFF) / 255.0;
    %init;
    SGRequireClasses(@[@"_TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button8Tertiary", @"SPTEncoreIconView"]);
}
