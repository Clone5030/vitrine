// The parts the player styles are put together from. Main thread only.
#import <UIKit/UIKit.h>

// A glyph on a plate, or on none: at least 44pt to touch whatever its size. The plate's shadow has a path and nothing
// is masked, so a still button costs no offscreen pass.
@interface SGRSkinButton : UIControl
+ (instancetype)buttonWithSymbol:(NSString *)symbol label:(NSString *)label onTap:(void (^)(void))tapped;
@property (nonatomic, copy) NSString *symbol;
@property (nonatomic) CGFloat glyphSize;
@property (nonatomic) UIImageSymbolWeight glyphWeight;
@property (nonatomic, strong) UIColor *ink, *plateColor;
@property (nonatomic, strong) UIColor *borderColor;
@property (nonatomic) CGFloat borderWidth;
@property (nonatomic) CGFloat corner;        // negative, the default: round
@property (nonatomic) CGFloat shadow;        // the height a key stands at, 0 for none; it goes down when pressed
@property (nonatomic, readonly) CALayer *plate;
// For a style that draws its buttons itself: no glyph, `face` in its place if set, and `pressColor` while touched.
@property (nonatomic) BOOL bare;
@property (nonatomic, strong) UIImage *face;
@property (nonatomic, strong) UIColor *pressColor;
@property (nonatomic) BOOL crowded;          // others stand right beside it: it takes touches no wider than it is
@property (nonatomic) BOOL swipeable;        // a swipe that starts on it skips, as one beside it does
@end

// The song's progress as a line of any shape. `point` answers where `share` (0 to 1) of the song is in the view's
// bounds. A touch near the line seeks, and VoiceOver adjusts it.
@interface SGRSkinProgress : UIControl
@property (nonatomic, copy) CGPoint (^point)(CGFloat share, CGRect bounds);
@property (nonatomic, strong) UIColor *trackColor, *fillColor;
@property (nonatomic) CGFloat lineWidth;
@property (nonatomic, copy) CAShapeLayerLineCap cap;
@property (nonatomic, readonly) CALayer *knob;
// What a chorus still ahead is marked in on the line (PlayerChorus.h), and whether its two ends are hard instead of soft.
@property (nonatomic, strong) UIColor *markColor;
@property (nonatomic) CGFloat markAlpha, markContrastAlpha;   // the second with Increase Contrast
@property (nonatomic) BOOL markHard;
@property (nonatomic) CGFloat share;             // not moved while a finger holds it
@property (nonatomic, readonly) CGFloat heldShare;
@property (nonatomic, copy) void (^scrubbed)(CGFloat share);
@property (nonatomic, copy) void (^sought)(CGFloat share);
@property (nonatomic, copy) NSString *(^spoken)(void);
@end

// `size` at the phone's text size, never past `most` times itself.
CGFloat SGRSkinTextSize(CGFloat size, CGFloat most);
// `text` in `label` in the largest size of `font`, from its own down to `least` of it, at which it fits `width` and
// `most` in height with no word broken; past that it ends in "…". `kern` is a share of the size. Returns its height.
CGFloat SGRSkinFit(UILabel *label, NSString *text, UIFont *font, CGFloat kern, CGFloat width, CGFloat most, CGFloat least);
