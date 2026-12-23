// Settings redesign: the three tiles at the top of Spotify's settings (Data saver mode, Offline mode, Private session)
// on glass. Each is an Encore Box that draws its gray as a shape layer the size of the box, the one gray block left on
// the page. Here that layer is hidden and the tile stands on a glass pane with rounded corners; the press highlight beside
// it (a shape inset by 4 at opacity 0) stays.
//
// Tree: QuickAccessSettingsRowElement > UIStackView of three MultipleChoiceQuickAccessSettingsElements, each
// holding Encore.Box id=QuickSettingsButton 124.5x71 with sublayers [CAShapeLayer 124.5x71; CAShapeLayer op=0 inset
// 4]. On 9.2.10 the first is Encore's BackgroundLayer, a CAShapeLayer still, filled #1F1F1F.
// From iOS 26 the pane is the system's glass, below it the Kit's sheet body. The tiles are found from the settings page
// (Settings_PlatformImpl.SettingsListViewController).
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRGlassLook.h"

static char kTileGlassKey;
static const CGFloat kTileRadius = 12;

// The system's glass answers only touches its own view gets, so with the glass's touch switch on the pane takes the
// tile's, and a tap on it runs the action of the tile's control (the UIControl right around the Box).
@interface SGRSettingsTileTap : NSObject
@end

@implementation SGRSettingsTileTap
- (void)tapped:(UITapGestureRecognizer *)tap {
    UIView *box = tap.view.superview;
    UIControl *tile = (UIControl *)box.superview;
    if (![tile isKindOfClass:UIControl.class] || !tile.enabled) return;
    if ([box isKindOfClass:UIControl.class] && !((UIControl *)box).enabled) return;
    [tile sendActionsForControlEvents:UIControlEventTouchUpInside];
}
@end

static void takeTouches(UIView *pane) {
    // With Reduce Transparency on the pane is a plain view, which shows nothing for a touch: Spotify's tile keeps it.
    if (![pane isKindOfClass:UIVisualEffectView.class] || pane.userInteractionEnabled || !SGFlag(SGRKeyGlassTouch, NO)) return;
    static SGRSettingsTileTap *target;
    if (!target) target = [SGRSettingsTileTap new];
    pane.userInteractionEnabled = YES;
    [pane addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:target action:@selector(tapped:)]];
}

static void dressTile(UIView *box) {
    if (![box.accessibilityIdentifier isEqualToString:@"QuickSettingsButton"] || !box.window || box.bounds.size.width < 1) return;
    CGRect bounds = box.layer.bounds;
    for (CALayer *layer in box.layer.sublayers) {
        if (![layer isKindOfClass:CAShapeLayer.class] || !CGRectEqualToRect(layer.frame, bounds)) continue;
        // Hidden, not cleared: the Box fills it again on each of its own layouts (the row scrolled away and back), with
        // no pass of the page after it.
        if (!layer.hidden) layer.hidden = YES;
    }
    if (SGBelowiOS26()) SGRGlassPaneIn(box, &kTileGlassKey, kTileRadius);
    else takeTouches(SGRGlassRoundedInside(box, &kTileGlassKey, bounds.size, kTileRadius));
}

// The tiles found from the settings page's own passes, not from a pass on every Encore Box of the app.
static void dressTiles(UIView *root) {
    if (!root.window) return;
    SGForEachView(root, ^(UIView *view) {
        if ([view.accessibilityIdentifier isEqualToString:@"QuickSettingsButton"]) dressTile(view);
    });
}

%ctor {
    if (!SGRedesignedUI()) return;
    Class page = NSClassFromString(@"_TtC21Settings_PlatformImpl26SettingsListViewController");
    if (page) SGRPassController(page, ^(UIViewController *c) { dressTiles(c.viewIfLoaded); });
    else SGLog(@"class Settings_PlatformImpl.SettingsListViewController not found, the settings tiles stay gray");
}
