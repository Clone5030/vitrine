// The app looks' drawings (AppLook.h). Each is drawn once per size and kept as a picture; nothing is drawn per frame.
// All are safe off the main thread.
#import <UIKit/UIKit.h>

// A bay under a wide sky: clouds, a green shore with wind turbines, and the water below it cut open, with light on the
// sea bed and a few fish. `horizon` is where the shore meets the water, in points from the top. `deep` keeps the day's
// water dark enough for white text.
UIImage *SGRTextureBay(CGSize size, CGFloat horizon, BOOL night, BOOL deep);

#pragma mark - glossy

// A bar's plate, lit from above; `night` in navy.
UIImage *SGRTextureGlossPlate(CGSize size, CGFloat radius, BOOL night);
// The chosen tab's.
UIImage *SGRTextureGlossChosen(CGSize size, BOOL night);
// A white rim and a highlight, to lay over a cover.
UIImage *SGRTextureGlossCover(CGSize size, CGFloat radius);
// The green play button without its glyph.
UIImage *SGRTextureGlossDisc(CGFloat side);

#pragma mark - pixels

// A city at night under a red sky, from the top down to `shore`, over its own reflection and then darkness. One pixel for
// each `cell` points: shown with the nearest filter.
UIImage *SGRTextureCity(CGSize size, CGFloat shore, CGFloat cell);
// A dark box with a pale edge, its corners a step in.
UIImage *SGRTexturePixelPlate(CGSize size);
// The chosen tab: yellow, with a darker foot.
UIImage *SGRTexturePixelFill(CGSize size);
// A glyph `cells` hard pixels wide and tall, in `ink`.
UIImage *SGRTexturePixelGlyph(UIImage *glyph, NSInteger cells, UIColor *ink);

#pragma mark - bubbles

// `cover` seen through moving water in its own color, dark enough for white text, going out toward the foot. Small: it
// is shown several times its size. nil draws the water alone, in plum.
UIImage *SGRTextureSubmerged(UIImage *cover, CGSize size);
// The light on a glass ball: a dark limb, a highlight at the top and one reflected from below. To lay over a round cover.
UIImage *SGRTextureBubble(CGSize size);
// The same highlight and rim, without the dark limb, for a large cover that keeps its corners.
UIImage *SGRTextureSoftCover(CGSize size, CGFloat radius);
// A bar's plate: dark glass with a thin rim.
UIImage *SGRTextureInkPlate(CGSize size, CGFloat radius);
// The chosen tab's round light.
UIImage *SGRTextureInkChosen(CGSize size);
