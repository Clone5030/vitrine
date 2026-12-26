// The chips between the two times under the progress bar (PlayerQuality.x, PlayerChorus.m), after the Music app's
// lossless badge: a soft rounded fill behind the text, in the look of the times.
#import <UIKit/UIKit.h>

static const CGFloat SGRChipInsetX = 7, SGRChipInsetY = 3;
static const CGFloat SGRChipGlyphGap = 4, SGRChipGlyphShare = 0.8;   // between a chip's text and symbol, and the symbol's size
static const CGFloat SGRChipApart = 8;                               // between the two chips
// How far the times and the chips between them stand under Spotify's own place for them, clear of the progress bar.
static const CGFloat SGRChipRowDrop = 5;

// How far past its fill the quality chip is touched, 44 points high in all: the bar above starts right over it, and the chip beside it takes the other half of the gap.
static const UIEdgeInsets SGRChipReach = {1, 4, 23, 4};
// As far under the quality chip a finger still means the chip, also where the play button's area has begun: its glyph starts lower.
static const CGFloat SGRChipOverControls = 10;

static inline void SGRChipStyle(UIView *chip) {
    chip.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return [UIColor colorWithWhite:1 alpha:traits.accessibilityContrast == UIAccessibilityContrastHigh ? 0.28 : 0.12];
    }];
    chip.layer.cornerRadius = 6;
    chip.layer.cornerCurve = kCACornerCurveContinuous;
}

// The time's own color, too faint on the stronger fill of Increase Contrast.
static inline UIColor *SGRChipInk(UILabel *time) {
    return UIAccessibilityDarkerSystemColorsEnabled() ? UIColor.whiteColor : time.textColor;
}

static inline UIImage *SGRChipGlyph(NSString *symbol, UIFont *font) {
    UIFont *smaller = [font fontWithSize:font.pointSize * SGRChipGlyphShare];
    return [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithFont:smaller]];
}

// PlayerChorusBar.x. Hands a chip its touches where the unit under `unit` lies over it.
void SGRChipTakesTouches(UIView *unit, UIControl *chip);
// The chip a point of the unit touches, nil for none.
UIControl *SGRChipAt(UIView *unit, CGPoint point);
