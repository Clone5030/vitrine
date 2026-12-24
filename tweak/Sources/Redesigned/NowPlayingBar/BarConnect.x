// The device button and the Like button of the now playing bar, hidden on request; the Like button also unless asked for
// where Next has its place (SGRBarSlim). The redesign keeps Spotify's own buttons on its glass card, so the device button
// and the way to hide it are the native look's, copied over.
//
// Tree (trees/test6.txt): the button row is a UIStackView holding Connect_EntryPointsImpl.ConnectStateView
// (the connected device) and .ConnectButtonView, each wrapped; hiding the wrapper closes the gap.
// The ConnectStateView under the title ("playing on ...") sits in InformationContainer and stays.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "NowPlayingBar.h"

// `marker` is a literal: SGClassNamed keeps its answers by the marker's address.
static BOOL insideClass(UIView *view, NSString *marker) {
    for (UIView *v = view; v; v = v.superview) if (SGClassNamed(v.class, marker)) return YES;
    return NO;
}

// What this file hid, so the switch going the other way shows it again. The alpha too: an item the minimized tab bar's row
// also tucked away (NowPlayingBar.x) is left faded out while it is hidden here.
static NSHashTable<UIView *> *sg_connect, *sg_like;

static UIView *rowItem(UIView *view) {
    UIView *item = view;
    while (item.superview && ![item.superview isKindOfClass:UIStackView.class]) item = item.superview;
    return item.superview ? item : nil;
}

static void showAgain(NSHashTable<UIView *> *hidden) {
    for (UIView *item in hidden.allObjects) {
        item.hidden = NO;
        item.alpha = 1;
    }
    [hidden removeAllObjects];
}

static void hide(UIView *button, NSHashTable<UIView *> *hidden) {
    UIView *item = rowItem(button);
    if (!item) return;
    // One already hidden and not faded is Spotify's doing, and stays Spotify's.
    if (!item.hidden || item.alpha == 0) [hidden addObject:item];
    if (!item.hidden) item.hidden = YES;
}

void SGRBarHideButtons(UIView *bar) {
    if (!sg_connect) {
        sg_connect = [NSHashTable weakObjectsHashTable];
        sg_like = [NSHashTable weakObjectsHashTable];
    }
    if (!SGHidden(SGRHideBarConnect)) {
        showAgain(sg_connect);
    } else {
        SGForEachView(bar, ^(UIView *v) {
            if (!SGClassNamed(v.class, @"ConnectButtonView") && !SGClassNamed(v.class, @"ConnectStateView")) return;
            if (!insideClass(v, @"InformationContainer")) hide(v, sg_connect);
        });
    }
    // A sheet's bar (inSheet in NowPlayingBar.x) keeps the Like button: it gets no Next in its place.
    if (bar != sgr_nowPlayingRoot) return;
    static char kLikeKey;
    if (!SGFlag(SGRHideBarLike, SGRBarSlim(bar.window))) showAgain(sg_like);
    else hide(SGRFindByIdentifier(bar, @"Components.UI.AddToButton", &kLikeKey), sg_like);
}

BOOL SGRBarHidesButton(UIView *item) {
    return [sg_connect containsObject:item] || [sg_like containsObject:item];
}

%hook _TtC18NowPlaying_BarImpl27NowPlayingBarViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *bar = ((UIViewController *)self).view;
    static char kPlayKey;
    UIView *play = SGRFindByIdentifier(bar, @"SPTNowPlayingPlayButton", &kPlayKey);
    UIStackView *row = (UIStackView *)rowItem(play).superview;
    if (row && bar == sgr_nowPlayingRoot) SGRBarWatchButtons(row, bar);
    SGRBarHideButtons(bar);
}
%end

%ctor {
    // Turned on here, it is there: the native look's row turns the same button off by Spotify's flag.
    if (SGString(SGRHideBarLike) && !SGHidden(SGRHideBarLike)) SGRedesignForceFlags(@"mini player", @{SGRBarLikeFlag: @YES});
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC18NowPlaying_BarImpl27NowPlayingBarViewController"]);
}
