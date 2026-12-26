// Vitrine's mark in one color: the app icon's ball sliced by reeded glass. icons/source/vitrine-mark.svg is the same
// drawing on the same 24pt grid. Any thread.
#import <UIKit/UIKit.h>

// Drawn into `context`, which runs down the page, on a grid of 24 by 24 that fills `rect`.
void SGVitrineMarkDraw(CGContextRef context, CGRect rect, UIColor *color);
