// The redesign's copy of Native/Appearance/EdgeEffect.x.
// Soft top edge: iOS 27 resolves a scroll view's automatic top edge effect to the hard style, the
// flat dark band under the navigation bar (UIKit.ScrollEdgeEffectView in trees/continuous/1.txt).
// Setting the soft style brings back iOS 26's thin fading blur. Set on every layout pass as well as
// on arrival, in case UIKit resolves the style again after the page appears.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "SGRRestyle.h"

// The style last set here, so a layout pass the setter itself causes does not set it again; and whether a page asked
// for the hard style rather than the soft one (SGRHardTopEdge).
static char setKey, hardKey;

static void styleTopEdge(UIScrollView *scrollView) {
    if (@available(iOS 26.0, *)) {
        UIScrollEdgeEffect *top = scrollView.topEdgeEffect;
        if (top.style == objc_getAssociatedObject(scrollView, &setKey)) return;
        // The mod's own pages have a title with no glass under it, which rows would show through.
        BOOL hard = objc_getAssociatedObject(scrollView, &hardKey) || [scrollView.delegate isKindOfClass:SGPage.class];
        top.style = hard ? UIScrollEdgeEffectStyle.hardStyle : UIScrollEdgeEffectStyle.softStyle;
        objc_setAssociatedObject(scrollView, &setKey, top.style, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        static dispatch_once_t once;
        dispatch_once(&once, ^{ SGLog(@"soft top edge: first scroll view %@", NSStringFromClass(scrollView.class)); });
    }
}

void SGRHardTopEdge(UIScrollView *scrollView) {
    if (objc_getAssociatedObject(scrollView, &hardKey)) return;
    objc_setAssociatedObject(scrollView, &hardKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(scrollView, &setKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    styleTopEdge(scrollView);
}

void SGRHideTopEdge(UIView *view) {
    if (@available(iOS 26.0, *)) {
        UIScrollView *scroll = [view isKindOfClass:UIScrollView.class] ? (UIScrollView *)view : nil;
        if (scroll && !scroll.topEdgeEffect.hidden) scroll.topEdgeEffect.hidden = YES;
    }
}

%hook UIScrollView
- (void)didMoveToWindow {
    %orig;
    if (self.window) styleTopEdge(self);
}

- (void)layoutSubviews {
    %orig;
    if (self.window) styleTopEdge(self);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    // Below iOS 26 there is no edge effect, and every scroll view's layout would call in for nothing.
    if (@available(iOS 26.0, *)) {
        %init;
    }
}
