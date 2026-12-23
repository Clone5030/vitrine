// Search redesign, iOS 26 and later: the results page's filter chips (Songs, Videos, Playlists...) and the cross that
// clears them, on Liquid Glass. Below iOS 26 SearchHeader.x and Library/LibraryHeader.x dress the same chips.
//
// Tree (9.2.10, recorded 2026-12-23): each FilterChipView, and the ClearChipView, has a plain UIView as its fill, and
// first in that a Reprise_LiquidGlassKit FrostedChipView of the chip's size, a visual effect view with a flat blur.
// Spotify hides that view while the chip is picked and paints the fill solid. So the blur's effect is
// swapped for the glass and nothing else: which chip shows it stays Spotify's.
//
// The frosted view is on other pages too, so the row it is in is asked once and kept on it.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Search.h"

static char kOursKey;

static BOOL inSearchFilters(UIView *view) {
    NSNumber *known = objc_getAssociatedObject(view, &kOursKey);
    if (known) return known.boolValue;
    if (!view.window) return NO;
    BOOL ours = NO;
    for (UIView *v = view.superview; v && !ours; v = v.superview) ours = [v.accessibilityIdentifier isEqualToString:SGRSearchFiltersIdentifier];
    objc_setAssociatedObject(view, &kOursKey, @(ours), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return ours;
}

%hook SGRSearchFrostedChip
- (void)layoutSubviews {
    %orig;
    UIVisualEffectView *frost = (UIVisualEffectView *)self;
    if (!inSearchFilters(frost)) return;
    // Under Reduce Transparency the system draws Spotify's own blur solid.
    if (SGRReduceTransparency()) return;
    static Class glass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ glass = NSClassFromString(@"UIGlassEffect"); });
    if ([frost.effect isKindOfClass:glass]) return;
    [UIView performWithoutAnimation:^{
        frost.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        frost.effect = SGGlassEffect();
        SGShapeGlass(frost, frost.bounds.size.height / 2, YES);
    }];
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    if (SGBelowiOS26()) return;
    Class frost = NSClassFromString(@"_TtCO22Reprise_LiquidGlassKit11LiquidGlass15FrostedChipView");
    if (![frost isSubclassOfClass:UIVisualEffectView.class]) {
        SGLog(@"class Reprise_LiquidGlassKit FrostedChipView not found, the search filters keep Spotify's look");
        return;
    }
    %init(SGRSearchFrostedChip = frost);
}
