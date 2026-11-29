#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"

static char kScanCloseGlassKey, kScanPhotosGlassKey;
static char kScanCloseDimKey, kScanPhotosDimKey;

// The original Spotify Codes scanner is its own controller, not a native
// navigation bar. Keep Spotify’s actions and place glass behind its controls.
static void dressScannables(UIViewController *controller) {
    UIView *root = controller.viewIfLoaded;
    if (!root.window || !SGBelowiOS26()) return;
    SGForEachView(root, ^(UIView *view) {
        NSString *identifier = view.accessibilityIdentifier;
        if ([identifier isEqualToString:@"scannablesScanningViewCloseButton"] &&
            view.bounds.size.width > 40 && view.bounds.size.height > 40) {
            SGRUnclipUpTo(view, ^BOOL(UIView *v) { return v == root; });
            SGRDarkenGlass(SGRGlassInside(view, &kScanCloseGlassKey, 44),
                          &kScanCloseDimKey, 22, SGRBarDim);
        } else if ([identifier isEqualToString:@"Components.UI.TertiaryButton"] &&
                   [view.accessibilityLabel isEqualToString:@"Select from photos"] &&
                   view.bounds.size.width > 60 && view.bounds.size.height >= 30) {
            // Unlike a 44pt round Back, this is Spotify's 34pt-wide label pill.
            UIView *glass = SGRGlassCapsuleInside(view, &kScanPhotosGlassKey,
                                                  CGSizeMake(view.bounds.size.width, view.bounds.size.height), NO);
            SGRDarkenGlass(glass, &kScanPhotosDimKey, view.bounds.size.height / 2, SGRBarDim);
        }
    });
}

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    SGRPassSwiftController(@"Scannables_ScannablesImpl", @"ScannablesScanViewController", ^(UIViewController *controller) {
        dressScannables(controller);
    });
}
