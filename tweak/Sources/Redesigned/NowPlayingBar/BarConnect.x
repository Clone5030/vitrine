// The device button of the now playing bar, hidden on request. The redesign keeps Spotify's own buttons
// on its glass card, so the button and the way to hide it are the native look's, copied over.
//
// Tree (trees/test6.txt): the button row is a UIStackView holding Connect_EntryPointsImpl.ConnectStateView
// (the connected device) and .ConnectButtonView, each wrapped; hiding the wrapper closes the gap.
// The ConnectStateView under the title ("playing on ...") sits in InformationContainer and stays.
#import "Core/SGCore.h"
#import "NowPlayingBar.h"

// `marker` is a literal: SGClassNamed keeps its answers by the marker's address.
static BOOL insideClass(UIView *view, NSString *marker) {
    for (UIView *v = view; v; v = v.superview) if (SGClassNamed(v.class, marker)) return YES;
    return NO;
}

// What this file hid, so the switch going off shows it again. The alpha too: an item the minimized tab bar's row also
// tucked away (NowPlayingBar.x) is left faded out while this switch is on.
static NSHashTable<UIView *> *sg_hidden;

static void hideConnectButton(UIView *bar) {
    if (!SGHidden(SGRHideBarConnect)) {
        for (UIView *item in sg_hidden.allObjects) {
            item.hidden = NO;
            item.alpha = 1;
        }
        [sg_hidden removeAllObjects];
        return;
    }
    if (!sg_hidden) sg_hidden = [NSHashTable weakObjectsHashTable];
    SGForEachView(bar, ^(UIView *v) {
        Class cls = v.class;
        if (!SGClassNamed(cls, @"ConnectButtonView") && !SGClassNamed(cls, @"ConnectStateView")) return;
        if (insideClass(v, @"InformationContainer")) return;
        UIView *item = v;
        while (item.superview && ![item.superview isKindOfClass:UIStackView.class]) item = item.superview;
        if (!item.superview) return;
        // One already hidden and not faded is Spotify's doing, and stays Spotify's.
        if (!item.hidden || item.alpha == 0) [sg_hidden addObject:item];
        if (!item.hidden) item.hidden = YES;
    });
}

%hook _TtC18NowPlaying_BarImpl27NowPlayingBarViewController
- (void)viewDidLayoutSubviews {
    %orig;
    hideConnectButton(((UIViewController *)self).view);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC18NowPlaying_BarImpl27NowPlayingBarViewController"]);
}
