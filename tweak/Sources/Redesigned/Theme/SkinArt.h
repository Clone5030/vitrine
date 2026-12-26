// The drawing the three retro player styles share (SkinAmp.m, SkinMedia9.m, SkinMedia11.m): boxes, gradients, outlines
// written as SVG paths, the 5x7 pixel type and the glass of the two Windows styles. Everything draws into the current
// context, which runs down the page as UIKit's does. Safe off the main thread.
#import <UIKit/UIKit.h>

typedef struct { CGFloat at; uint32_t rgb; CGFloat alpha; } SGRStop;
#define SGRStops(...) (const SGRStop[]){__VA_ARGS__}, (int)(sizeof((const SGRStop[]){__VA_ARGS__}) / sizeof(SGRStop))

UIColor *SGRHex(uint32_t rgb, CGFloat alpha);

// M, L, H, V, C, Q, Z and circular A, all in absolute numbers. The caller releases it.
CGPathRef SGRPathMake(NSString *path) CF_RETURNS_RETAINED;
// A rectangle with each corner's own radius: top left, top right, bottom right, bottom left.
CGPathRef SGRCorners(CGRect rect, CGFloat tl, CGFloat tr, CGFloat br, CGFloat bl) CF_RETURNS_RETAINED;

void SGRBox(CGContextRef context, CGRect rect, CGFloat radius, UIColor *color);
void SGREdge(CGContextRef context, CGRect rect, CGFloat radius, UIColor *color, CGFloat width);
void SGRFill(CGContextRef context, CGPathRef path, UIColor *color);
void SGRStroke(CGContextRef context, CGPathRef path, UIColor *color, CGFloat width);
// Fills `path` with a gradient that runs from `from` to `to`.
void SGRShade(CGContextRef context, CGPathRef path, CGPoint from, CGPoint to, const SGRStop *stops, int count);
void SGRShadeBox(CGContextRef context, CGRect rect, CGFloat radius, const SGRStop *stops, int count);   // top to bottom
// A round glow from `focus`, held inside the circle at `center`.
void SGRBall(CGContextRef context, CGPoint center, CGFloat radius, CGPoint focus, CGFloat reach, UIColor *inner, UIColor *outer);
void SGRDot(CGContextRef context, CGFloat x, CGFloat y, CGFloat radius, UIColor *color);

// Verdana drawn a little narrower, which stands in for Tahoma (iOS has none).
UIFont *SGRNarrowFont(CGFloat size, BOOL bold);
// One line with its middle at `y`, cut with "…" past `most`. `align`: -1 starts at x, 0 is centered on it, 1 ends at it.
void SGRText(NSString *text, CGFloat x, CGFloat y, UIFont *font, UIColor *color, int align, CGFloat most);
// Whether the pixel type has every character of `text` (capitals, digits and ASCII marks).
BOOL SGRPixelCan(NSString *text);
CGFloat SGRPixelWidth(NSString *text, CGFloat dot);
// Pixel type with its top at `y`; in Menlo where the pixel type lacks a character. `align` as SGRText's.
void SGRPixel(CGContextRef context, NSString *text, CGFloat x, CGFloat y, CGFloat dot, UIColor *color, int align);

// Glyphs, about their middle.
void SGRTriangle(CGContextRef context, CGFloat x, CGFloat y, CGFloat size, int way, UIColor *color);
void SGRPlayGlyph(CGContextRef context, CGFloat x, CGFloat y, CGFloat size, UIColor *color, BOOL playing);
void SGRSpeakerGlyph(CGContextRef context, CGFloat x, CGFloat y, UIColor *color);
void SGRHeartGlyph(CGContextRef context, CGFloat x, CGFloat y, CGFloat size, UIColor *color, BOOL filled);
void SGRShuffleGlyph(CGContextRef context, CGFloat x, CGFloat y, UIColor *color);
void SGRRepeatGlyph(CGContextRef context, CGFloat x, CGFloat y, UIColor *color, BOOL one);

// A glossy ball, `lit` its bright middle and `rim` its edge.
void SGRGlossOrb(CGContextRef context, CGFloat x, CGFloat y, CGFloat radius, uint32_t lit, uint32_t rim);
// Vitrine's mark on the two Windows title bars, about its middle.
void SGRAppMark(CGContextRef context, CGFloat x, CGFloat y);
// Minimize, maximize or restore, and close, at the three places both title bars have them.
void SGRWindowGlyphs(CGContextRef context, CGFloat top, BOOL maximized);

// A picture of `size` page units at `unit` points each, `draw` in page units.
UIImage *SGRArtImage(CGSize size, CGFloat unit, void (^draw)(CGContextRef context));

// A label whose text scrolls where it does not fit (SGMarqueeLabel), instead of shrinking or being cut.
@interface SGRSlidingLabel : UILabel
@property (nonatomic) BOOL hurried;   // a lyric line: it sets off almost at once
@property (nonatomic) BOOL held;      // no new turn begins, as SGMarqueeLabel's
- (void)scrollAgain;                  // from the start, as SGMarqueeLabel's
@end

// The same in pixel type where it can be; its font's size sets the dot, one eighth of it.
@interface SGRPixelLabel : SGRSlidingLabel
@end
