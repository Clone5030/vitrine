// The redesign's AMOLED background, always on: its copy of Native/Appearance/Amoled.x without the switch.
// AMOLED background: Spotify paints its base surface #121212; with the switch on, that gray and
// the gradients fading into it go pure black. Lighter grays stay (#1F1F1F placeholders, #292929
// cards), so elevated surfaces still read against the black.
//
// Trees: #121212 sits on the Home, Search, Library and settings scroll views, on list rows, the
// message bar and the player's bottom gradient view.
#import "Core/SGCore.h"

// Neutral and darker than #1A1A1A, but not already black.
static BOOL isBaseGrey(CGColorRef color) {
    if (!color || CFGetTypeID(color) != CGColorGetTypeID()) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    if (n == 2) return c[0] > 0.01 && c[0] <= 0.10;
    if (n < 3) return NO;
    return c[0] > 0.01 && c[0] <= 0.10 && fabs(c[0] - c[1]) < 0.02 && fabs(c[1] - c[2]) < 0.02;
}

// Layers get set from background threads too, so no autoreleased UIColor here.
static CGColorRef opaqueBlack(void) {
    static CGColorRef black;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ black = CGColorCreateGenericGray(0, 1); });
    return black;
}

static CGColorRef copyBlack(CGColorRef color) {
    CGFloat alpha = CGColorGetAlpha(color);
    if (alpha >= 1.0) return CGColorRetain(opaqueBlack());
    return CGColorCreateGenericGray(0, alpha);
}

%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    if (!isBaseGrey(color)) {
        %orig;
        return;
    }
    CGColorRef black = copyBlack(color);
    %orig(black);
    CGColorRelease(black);
}
%end

%hook CAGradientLayer
- (void)setColors:(NSArray *)colors {
    // Most gradients hold no base gray: those go through as they are, and a copy is made only from the first gray on.
    NSMutableArray *mapped = nil;
    NSUInteger index = 0;
    for (id entry in colors) {
        CGColorRef color = (__bridge CGColorRef)entry;
        if (isBaseGrey(color)) {
            if (!mapped) mapped = [[colors subarrayWithRange:NSMakeRange(0, index)] mutableCopy];
            CGColorRef black = copyBlack(color);
            [mapped addObject:(__bridge id)black];
            CGColorRelease(black);
        } else if (mapped) {
            [mapped addObject:entry];
        }
        index++;
    }
    %orig(mapped ?: colors);
}
%end

// Spotify's settings list paints nothing of its own and shows whatever sits under it, which is not
// the base gray the hooks above turn black. The list is the top surface, so it takes the black.
%hook _TtC21Settings_PlatformImpl26SettingsListViewController
- (void)viewDidLayoutSubviews {
    %orig;
    for (UIView *sub in ((UIViewController *)self).view.subviews) {
        if ([sub isKindOfClass:UICollectionView.class]) sub.backgroundColor = UIColor.blackColor;
    }
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
}
