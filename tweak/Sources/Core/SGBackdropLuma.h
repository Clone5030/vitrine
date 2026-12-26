// Whether what is behind a pane of glass is bright, from UIKit's own tracker (the home indicator goes dark over white by
// the same kind). The render server does the measuring, over the pane's area, and reports only when it changes.
#import <UIKit/UIKit.h>

// The dark a bar of glass takes over something bright, for its white text and glyphs.
#define SGGlassBrightDim 0.45
// The tint of SGGlassEffect() with that dark under it. iOS 26 and later.
UIColor *SGGlassDimmedTint(void);
// For a pane of the mod's with white text that may lie over anything, a banner or a toast: `glass`, SGGlassEffect()'s,
// takes the dark while what is behind `surface` is bright. `surface` is what lies on the page, the glass or a view
// around it. Call it once `surface` is in the window, and SGStopBehind as it leaves. Nothing below iOS 26, whose pane
// is dark over anything.
void SGKeepGlassReadable(UIView *surface, UIVisualEffectView *glass);
// The same, for a pane with something that changes with the dark, as a coloured title does: `turned` is called each time
// the glass takes the dark or gives it up, with `surface`. The glass starts without it, so keep no reference to `surface`.
void SGKeepGlassReadableThen(UIView *surface, UIVisualEffectView *glass, void (^turned)(UIView *surface, BOOL dimmed));

// NO while dark behind `view`, and before the first report. `changed` gets `view` each time the answer turns. The tracker
// lies under `view`, so the glass is not what it measures. YES where UIKit has no tracker: the caller then dims always.
BOOL SGBrightBehind(UIView *view, void (^changed)(UIView *view));
// Measures only behind `part` of `view`, in its coordinates, and close around it: a line of text there. CGRectNull is all of it.
void SGMeasureBehind(UIView *view, CGRect part);
// For a pane that is taken off or switched off: nothing is measured until SGBrightBehind asks again.
void SGStopBehind(UIView *view);
