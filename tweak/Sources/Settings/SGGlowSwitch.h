// A switch that glows when on: a capsule whose rim is then a rainbow with a soft glow of the same colors, and a plain
// grey line when off, so it reads as off. The rainbow goes round once as its page opens and once as it is switched on. A white knob slides on a spring.
// For the one switch of a page that changes the whole app (Redesigned UI, the first row of Mod Settings); every other
// switch stays a UISwitch.
//
// It answers isOn and sends UIControlEventValueChanged the way a UISwitch does, so a page treats both
// alike. The rainbow is a view of its own, SGGlowRing, which the pill of the side drawer's Vitrine settings row wears
// too (App/ModSettings.x), standing still. It never turns under Reduce Motion or in Low Power Mode (SGMotion.h has the switches that keep it turning, and turning there), and the glow is left out under Reduce Transparency.
// Threading: main thread only.
#import <UIKit/UIKit.h>

// The rainbow around a rounded rectangle of any size: the rim, its glow past the bounds, and a faint wash inside.
// Takes no touches; the view under it draws the background.
@interface SGGlowRing : UIView
// The rainbow goes round once from now, on the rings that come into a window or are painted meanwhile.
+ (void)turnOnce;
@property (nonatomic) CGFloat cornerRadius;
@property (nonatomic, getter=isBright) BOOL bright;   // full, as on the switch when on; NO, the default, is softer
// Melts the wash's colors together, 0 by default: with no knob over it the wash shows the point its colors turn about.
@property (nonatomic) CGFloat washBlur;
// The colors never turn, NO by default: for a ring people pass often, where each turning frame draws the blur again.
@property (nonatomic, getter=isStill) BOOL still;
@end

@interface SGGlowSwitch : UIControl
@property (nonatomic, getter=isOn) BOOL on;
- (void)setOn:(BOOL)on animated:(BOOL)animated;
@end
