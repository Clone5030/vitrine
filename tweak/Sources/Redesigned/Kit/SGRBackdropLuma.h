// Whether what is behind a pane of glass is bright, from UIKit's own tracker (the home indicator goes dark over white by
// the same kind). The render server does the measuring, over the pane's area, and reports only when it changes.
#import <UIKit/UIKit.h>

// NO while dark behind `view`, and before the first report. `changed` gets `view` each time the answer turns. The tracker
// lies under `view`, so the glass is not what it measures. YES where UIKit has no tracker: the caller then dims always.
BOOL SGRBrightBehind(UIView *view, void (^changed)(UIView *view));
// Measures only behind `part` of `view`, in its coordinates, and close around it: a line of text there. CGRectNull is all of it.
void SGRMeasureBehind(UIView *view, CGRect part);
// For a pane that is taken off or switched off: nothing is measured until SGRBrightBehind asks again.
void SGRStopBehind(UIView *view);
