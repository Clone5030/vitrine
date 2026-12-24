// Library redesign: the playing song's color behind the header of Your Library (SGRKeyLibraryPlayingColour): the
// cover's tint at the page's top edge, fading to clear at the header's foot. The rows and the sort bar paint their own
// black (trees, 9.1.78: id=Playlist.Row.Library bg=#000000), so a wash taller than the header would end in a hard line
// where the list starts. It is a view of the mod's own at the back of the page, with no touches, and the rows cover it
// as they scroll up under the header. With nothing in the player there is no view at all.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Library.h"

@interface SGRLibraryWashView : UIView
// The color last painted. The page's layout pass asks again each time, and the same color is nothing to do.
@property (nonatomic, strong) UIColor *shown;
@end

@implementation SGRLibraryWashView
+ (Class)layerClass {
    return CAGradientLayer.class;
}
@end

static char kWashKey;
static BOOL sg_follows;
static __weak UIView *sg_page;
static __weak UIView *sg_header;

static void paint(SGRLibraryWashView *wash, UIColor *color, BOOL animated) {
    if ([color isEqual:wash.shown]) return;
    wash.shown = color;
    CAGradientLayer *layer = (CAGradientLayer *)wash.layer;
    NSArray *colors = @[(id)color.CGColor, (id)[color colorWithAlphaComponent:0].CGColor];
    if (animated && wash.window) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"colors"];
        fade.fromValue = layer.colors;
        fade.duration = SGRCrossfade;
        [layer addAnimation:fade forKey:@"colors"];
    }
    layer.colors = colors;
}

static void apply(UIView *page, UIView *header, BOOL animated) {
    UIColor *color = SGRPlayingColour();
    SGRLibraryWashView *wash = objc_getAssociatedObject(page, &kWashKey);
    if (!color) {
        [wash removeFromSuperview];
        objc_setAssociatedObject(page, &kWashKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    BOOL fresh = !wash;
    if (fresh) {
        wash = [SGRLibraryWashView new];
        wash.userInteractionEnabled = NO;
        objc_setAssociatedObject(page, &kWashKey, wash, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (wash.superview != page) [page insertSubview:wash atIndex:0];
    else if (page.subviews.firstObject != wash) [page sendSubviewToBack:wash];
    CGRect frame = CGRectMake(0, 0, page.bounds.size.width, CGRectGetMaxY([header convertRect:header.bounds toView:page]));
    if (!CGRectEqualToRect(wash.frame, frame)) wash.frame = frame;

    // Coming in, it fades up from nothing.
    if (fresh) paint(wash, [color colorWithAlphaComponent:0], NO);
    paint(wash, color, animated || fresh);
}

void SGRLibraryWash(UIView *page, UIView *header) {
    if (!sg_follows) return;
    sg_page = page;
    sg_header = header;
    apply(page, header, NO);
}

%ctor {
    if (!SGRedesignedUI()) return;
    sg_follows = SGHidden(SGRKeyLibraryPlayingColour);
    if (!sg_follows) return;
    [NSNotificationCenter.defaultCenter addObserverForName:SGRPlayingColourDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        UIView *page = sg_page, *header = sg_header;
        if (page && header) apply(page, header, YES);
    }];
}
