// What a redesigned page takes from its artwork, worked out off the main thread in one pass: the
// color along the artwork's bottom edge, the field color made from it (or from the artwork's main
// color, for a page), and the blurred bitmaps the field (SGRField.h) draws instead of a live blur.
//
// The field color is the edge or main color with its saturation held to 0.55 and its relative luminance to
// 0.07 (0.04 with Increase Contrast). On anything that dark white text is past 8:1 and SGRSecondary
// (white 65%) past 4.5:1, WCAG AA, whatever the hue.
//
// A page's own (`page`, SGRPageColorFor) is lighter, 0.08, since a page keeps its cover's color to the last song: there
// text under a title is SGRPageSecondary (white 70%), past 4.5:1. It is never black: a dark cover is lifted to 0.02.
//
// Threading: +paletteForImage: may be called from the main thread only and calls back on it. The work
// runs on one serial background queue; UIImage and CoreImage are read there, UIKit views are not.
#import <UIKit/UIKit.h>

typedef struct {
    // The area a backdrop bitmap covers, in points; CGSizeZero when none is wanted. The bitmap is the
    // artwork filling that area, blurred, dimmed from 0.25 black at the top to 0.45 (0.55 with
    // AMOLED) at 55% of the height, and transparent from 55% down to the bottom, so the field color
    // under it shows through with no edge.
    CGSize backdropSize;
    // A blurred copy at the artwork's own aspect, transparent down to 55% of its height and opaque
    // from 85%, to lay over the sharp picture with the same aspect fill.
    BOOL dissolve;
    BOOL amoled;
    // The colors of a moving field (SGRFlow.h): the artwork's main color in each quarter and overall.
    BOOL flow;
    // The field color from the artwork's main color (the one +tintForImage: finds) rather than its bottom
    // edge: for a page, whose cover dissolves into the field across its whole width, where the bottom edge
    // is a scanned cover's pale border or whatever strip happens to sit at the foot of the picture.
    BOOL mainColor;
    // The field color a page's (SGRPageColorFor) rather than the player's.
    BOOL page;
} SGRPaletteRequest;

@interface SGRPalette : NSObject
@property (nonatomic, readonly) UIColor *edgeColor;
@property (nonatomic, readonly) UIColor *fieldColor;
@property (nonatomic, readonly) UIImage *backdrop;   // nil unless asked for, at most 160px wide
@property (nonatomic, readonly) UIImage *dissolve;   // nil unless asked for, 96px wide
// nil unless asked for: top left, top right, bottom left, bottom right, then the whole artwork's, each
// the dominant color there, its saturation lifted a little and its luminance held between
// kFlowLuminanceMin and kFlowLuminanceMax, so white text keeps better than 5.5:1 on any of them.
@property (nonatomic, readonly) NSArray<UIColor *> *flowColors;
// nil to the completion when the image has no bitmap to read (a symbol, a CIImage).
+ (void)paletteForImage:(UIImage *)image request:(SGRPaletteRequest)request completion:(void (^)(SGRPalette *palette))completion;

// The artwork's dominant color as a surface: its saturation lifted a fifth, brought down to a luminance of 0.04
// (the reference's card and tile surfaces), so a tile or card wears its cover's color while white text on it
// keeps better than 11:1. Never dimmer than `surface`: a color that came out darker is lifted back to its
// luminance keeping its hue, so a near-black cover cannot cost the tile the step of elevation it stands on,
// nor sink it into the gray band SGRAmoled.x turns pure black. nil to the completion when the image has no
// bitmap to read.
// `strong` NO is the tint as it was before the Home look (2026-10-11): the dominant color at a luminance of 0.05
// with 35% of it mixed into `surface`, a faint cast rather than the cover's color.
+ (void)tintForImage:(UIImage *)image surface:(UIColor *)surface strong:(BOOL)strong completion:(void (^)(UIColor *tint))completion;
@end

// Any color made fit to be a field, the same way the edge color is: for a color Spotify hands over
// before the artwork is read. Main thread.
UIColor *SGRFieldColorFor(UIColor *color);
// The same for a playlist, album or artist page. Main thread.
UIColor *SGRPageColorFor(UIColor *color);

// A cover's or a field's color made bright and clear enough to read as text on the dark page, the hue kept.
// nil for a gray, which has no hue to keep.
UIColor *SGRBrightTint(UIColor *color);

// The track that is playing, which Spotify writes in the accent, takes the page's own color instead: every label
// under `row` in the accent is set to `field` made bright (SGRBrightTint). A gray field leaves the accent. Either is
// lightened as far as 4.5:1 on `field` takes. Spotify
// sets the color again whenever the row's state changes, so nothing is kept to put back. The play indicator beside
// the title is drawn in the same color through a color matrix on its layer, kept until the field changes.
void SGRTintPlayingRow(UIView *row, UIColor *field);
// The same for a song's row whose title and play indicator the caller has at hand: only the two are ever in the accent
// (every song's row in the recorded trees of 9.1.90 and 9.2.10), so the rest of the row is not walked. The whole row
// while one of them is nil.
void SGRTintPlayingSong(UIView *row, UIView *title, UIView *indicator, UIColor *field);

// Every label under `view` in the gray Spotify writes on black (#B3B3B3, 3.9:1 on a page's field) set to
// SGRPageSecondary, which can be read on it.
void SGRLiftGrays(UIView *view);
