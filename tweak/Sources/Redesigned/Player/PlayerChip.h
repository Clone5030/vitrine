// The chips between the two times under the progress bar (PlayerQuality.x, PlayerChorus.m), after the Music app's
// lossless badge: a soft rounded fill behind the text, in the look of the times.
#import <UIKit/UIKit.h>

static const CGFloat SGRChipInsetX = 7, SGRChipInsetY = 3;
static const CGFloat SGRChipGlyphGap = 4, SGRChipGlyphShare = 0.8;   // between a chip's text and symbol, and the symbol's size
static const CGFloat SGRChipApart = 8;                               // between the two chips
// How far the times and the chips between them stand under Spotify's own place for them, clear of the progress bar.
static const CGFloat SGRChipRowDrop = 5;

static inline void SGRChipStyle(UIView *chip) {
    chip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    chip.layer.cornerRadius = 6;
    chip.layer.cornerCurve = kCACornerCurveContinuous;
}

static inline UIImage *SGRChipGlyph(NSString *symbol, UIFont *font) {
    UIFont *smaller = [font fontWithSize:font.pointSize * SGRChipGlyphShare];
    return [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithFont:smaller]];
}
