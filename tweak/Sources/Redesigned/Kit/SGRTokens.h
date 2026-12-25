// The redesign's design tokens: every redesigned screen takes its colors, type, spacing, radii and
// motion from here, so the screens read as one app and nothing is tuned per screen by hand.
//
// Colors are white over the artwork field (SGRField.h), whose color is kept dark enough that
// SGRPrimary and SGRSecondary both pass WCAG AA on it. Type is the system font (SF Pro) sized by the
// text style and capped, since Spotify's pages lay out for a fixed header height. Motion is springs,
// critically damped for layout and a little bounce for press feedback; under Reduce Motion both
// become instant without a host; SGRAnimateLayout crossfades its host instead. Crossfades, responses
// and exits stay, a fade not being motion.
//
// Threading: the constants and the colors are safe anywhere; fonts, SGRAnimate and the
// accessibility reads are main thread only.
#import <UIKit/UIKit.h>

extern const CGFloat SGRSideMargin;      // 16, the page's side margin
extern const CGFloat SGRGrid;            // 8, every gap is a multiple of it
extern const CGFloat SGRRadiusArtwork;   // 10, the player's cover
extern const CGFloat SGRRadiusCard;      // 16, a content card
extern const CGFloat SGRRadiusCover;     // 8, a release cover in a list
extern const CGFloat SGRRadiusHeaderCover;   // 10, the square cover over a header's title
extern const CGFloat SGRRadiusThumb;     // 6, a row's thumbnail up to 64pt
extern const CGFloat SGRGlassCircleSize; // 44, a round glass behind a top bar button
extern const CGFloat SGRTitlePadding;    // 18, the glass each side of a name on its capsule (SGRGlassTitleCapsule)
extern const CGFloat SGRActionHeight;    // 48, a button of the action row under a hero
extern const CGFloat SGRActionSpacing;   // 12, between the buttons of an action row
extern const CGFloat SGRGlassSpacing;    // 16, how near two glass shapes merge in one container
// The side of the square cover over a header's title on a page `width` wide: the Music app's, 68pt in from each side, up to
// 304pt, which the widest iPhone upright has; on an iPad it leaves the title and Play on the first screen both ways up.
CGFloat SGRSquareCoverSide(CGFloat width);
// And how far down the page it starts: 8pt under the round buttons over the page, or beside them where the page is so wide
// that they (a playlist's ⋯ and sort, 112pt in) do not reach over the cover.
CGFloat SGRSquareCoverTop(CGFloat width);
// The side of Spotify's own square, 68pt down: a podcast's, and the room a drawn cover has when it goes across the page.
CGFloat SGRSpotifyCoverSide(CGFloat width);
// The shadow of a square cover drawn here (Liked Songs, Local Files, a podcast), as under an album's. The path is the
// caller's to set, and a new one when the square's size changes.
void SGRSquareCoverShadow(CALayer *layer);
extern const NSTimeInterval SGRCrossfade;   // 0.35, a new image or field color fading in

UIColor *SGRPrimary(void);      // white
UIColor *SGRSecondary(void);    // white 65%, 80% with Increase Contrast
UIColor *SGRPageSecondary(void);   // white 70%, 80% with Increase Contrast: on a page's field, lighter than the player's
UIColor *SGRTertiary(void);     // white 40%, 60% with Increase Contrast
UIColor *SGRAccent(void);       // the accent color of Appearance, else Spotify's green
UIColor *SGRNeutralField(void); // #121212, the field before a color arrives; SGRAmoled.x turns it black
// Where glass cannot be (Reduce Transparency), the shape it would have had: white 16% over the field.
UIColor *SGRSolidGlassFill(void);
// The faint white film over glass below iOS 26 (a floating bar's, a prominent shape's): white 16%, one instance.
UIColor *SGRGlassFilmColor(void);
// A content surface on the field (a card), a step lighter than the field it sits on.
UIColor *SGRElevated(UIColor *field);
// The line between two rows of a list, drawn a pixel thick from the text's leading edge: white 12%, 20% with
// Increase Contrast. Never a border around anything -- the redesign's surfaces are told apart by their fill.
UIColor *SGRHairline(void);
// Lays out the hairline under `row`: a layer kept on the row under `key`, made on the first call, in SGRHairline's
// color (asked on every call so it follows Increase Contrast, written only when it differs), one pixel thick along
// the row's bottom edge, starting at `x` and `width` long. The frame is written only when it changes, without an
// implicit animation. Main thread only.
void SGRLayoutHairline(UIView *row, const void *key, CGFloat x, CGFloat width);

// The system font at the size `style` has for the current content size category, but never larger
// than it has at `largest`, in `weight`. Callers re-ask on traitCollectionDidChange:.
UIFont *SGRFont(UIFontTextStyle style, UIFontWeight weight, UIContentSizeCategory largest);
// The same font with digits of one width, so a time or a count does not twitch as it changes.
UIFont *SGRMonospacedDigitsFont(UIFont *font);

BOOL SGRReduceMotion(void);
BOOL SGRReduceTransparency(void);
BOOL SGRIncreaseContrast(void);

typedef NS_ENUM(NSInteger, SGRMotion) {
    SGRMotionLayout,   // a spring with no overshoot, for anything moving or resizing
    SGRMotionPress,    // a spring with a little bounce, for press feedback
    SGRMotionFade,     // an ease in and out over SGRCrossfade, kept under Reduce Motion
    // A strong ease out over 0.2 s, for what comes back or opens at a touch: the eye is on it from the
    // first frame. Kept under Reduce Motion like a fade, so only alpha, color and a glass effect go in it.
    SGRMotionRespond,
    // An ease out over 0.15 s, for what goes once the finger has let it go (the hold's 2x badge): nothing is
    // watched on its way out. Kept under Reduce Motion like a fade.
    SGRMotionExit,
    // A spring with no overshoot over 0.26 s, for the tab bar minimizing and expanding with the now playing card:
    // it happens many times a session, so it is quicker than a layout spring. At once under Reduce Motion.
    SGRMotionBar,
    // A spring with subtle bounce over 0.38 s (damping 0.88), for the compact Apple Music-style bottom bar.
    SGRMotionCompactBar,
};
// Runs `animations` with the motion's timing, or at once under Reduce Motion (except a fade, a response or an exit), and
// always calls `completion`. Only transform, alpha and color belong in it while a page scrolls.
void SGRAnimate(SGRMotion motion, void (^animations)(void), void (^completion)(BOOL finished));

// Layout with an explicit host: Reduce Motion crossfades the old and new layout in place.
void SGRAnimateLayout(UIView *host, void (^animations)(void), void (^completion)(BOOL finished));
