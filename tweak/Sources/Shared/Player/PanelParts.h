// What the panels from the player's ⋯ are drawn from: Speed, Pitch & Reverb (SpeedPitchMenu.x) and Karaoke
// (KaraokePanel.m). They have their own measures and type, so they stand on Spotify's sheet under either look rather
// than on the redesign's Kit. Every color is set on the view that draws it, and glyphs have theirs painted in: a tint
// inherited from the sheet came up as the system blue for a moment (issue #68).
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

// The sheet's side margin, and the gap everything else is a multiple of.
static const CGFloat SGPanelSide = 16, SGPanelGrid = 8, SGPanelWidth = 320, SGPanelBottom = 12;

UIColor *SGPanelPrimary(void);
// White at the weight the sheet's own secondary text is, a step firmer with Increase Contrast.
UIColor *SGPanelSecondary(void);
// The system font at a text style's size, which stops growing past `largest` so the row still fits.
UIFont *SGPanelFont(UIFontTextStyle style, UIFontWeight weight, UIContentSizeCategory largest);
// Digits of one width, so a value does not shuffle as it counts.
UIFont *SGPanelDigits(UIFont *base);
UILabel *SGPanelLabel(UIFont *font, UIColor *color);
UIImage *SGPanelSymbol(NSString *name, CGFloat size, UIImageSymbolWeight weight, UIColor *color);
// What is in `row`, laid out from the left, for a language that is read from the right.
void SGPanelMirror(UIView *row, CGFloat width);
// The room over a panel's first line. Below iOS 26 it stands on the mod's glass, which reaches to the popover's edge
// with no inset of the system's.
CGFloat SGPanelTop(void);

// VoiceOver moves a slider by a tenth of its range, which passes over most of the steps these have.
@interface SGStepSlider : UISlider
@property (nonatomic) float step;
@end

// A slider under its name and its value; a tap on the value resets it.
@interface SGPanelSlider : UIView
@property (nonatomic, readonly) UILabel *name;
@property (nonatomic, readonly) UIButton *value;
@property (nonatomic, readonly) SGStepSlider *slider;
// As tall as it has to be for its text.
@property (nonatomic, readonly) CGFloat height;
// A tick marks `normal` where it is not an end of the range. `minImage` and
// `maxImage` are symbols for the two ends.
- (instancetype)initWithName:(NSString *)name min:(float)min max:(float)max normal:(float)normal step:(float)step
                    minImage:(NSString *)minImage maxImage:(NSString *)maxImage largest:(UIContentSizeCategory)largest;
// What the value reads, with no animation of its own.
- (void)showValue:(NSString *)text;
@end
