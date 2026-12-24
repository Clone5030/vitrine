// A finger's tap on the redesign's tab bars, passed on to Spotify's hidden bar (Navbar.h).
#import "Core/SGCore.h"
#import "Navbar.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Navigation/TabItems.h"

void SGRNavbarPassTap(UIView *source, UIView *stockBar, UIView *was) {
    // Create pops its menu and opens no tab. The row holds it in a wrapper of Spotify's.
    BOOL create = SGFirstView(source, ^BOOL(UIView *v) { return SGClassNamed(v.class, @"CreateMenuTabBarItemView"); }) != nil;
    if (create) {
        forwardTap(source);
        return;
    }
    BOOL own = SGClassIs(source.class, @"SGRTabItemView"), another = own ? source != was : was != nil;
    SGTabTap *tap = own || another ? nil : SGTabTapBegan(stockBar);
    forwardTap(source);
    if (another) SGPlayTabFeedback();
    else SGTabTapDone(tap);
}
