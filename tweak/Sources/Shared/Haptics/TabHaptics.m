// The light tap of Vibrations > Controls as a finger opens another tab. Both looks' bars wrap the tap they pass on to
// Spotify in SGTabTapBegan and SGTabTapDone. Spotify answers a tab's tap before it returns, with no Objective-C call of
// its own to hook (9.1.90): another tab is the container's selectedViewController already, and Home's second tap has
// its list on the way to the top through setContentOffset:animated:, which has moved it a frame or two later. So what is
// open is compared around the tap and the lists a moment after, and a tab that Spotify, a link or the start page opens
// never comes past here.
#import "Core/SGCore.h"
#import "Haptics.h"
#import "Shared/Navigation/TabItems.h"

@implementation SGTabTap {
    __weak UIViewController *_container;
    __weak UIViewController *_shown;
    NSMapTable<UIScrollView *, NSNumber *> *_scrolled;   // the page's lists that are off their top, and how far
}

static UIViewController *shownIn(UIViewController *container) {
    return ((UIViewController *(*)(id, SEL))objc_msgSend)(container, @selector(selectedViewController));
}

static CGFloat pastTop(UIScrollView *list) {
    return list.contentOffset.y + list.adjustedContentInset.top;
}

- (instancetype)initOn:(UIView *)stockBar {
    if (!(self = [super init])) return nil;
    _container = containerOf(stockBar);
    if (!_container) return nil;
    _shown = shownIn(_container);
    _scrolled = [NSMapTable weakToStrongObjectsMapTable];
    UIView *page = _shown.viewIfLoaded;
    SGForEachView(page, ^(UIView *v) {
        if ([v isKindOfClass:UIScrollView.class] && v.window && pastTop((UIScrollView *)v) > 1) [_scrolled setObject:@(pastTop((UIScrollView *)v)) forKey:(UIScrollView *)v];
    });
    return self;
}

- (BOOL)openedAnother {
    return shownIn(_container) != _shown;
}

- (BOOL)wentUp {
    for (UIScrollView *list in _scrolled) if (pastTop(list) < [_scrolled objectForKey:list].doubleValue - 1) return YES;
    return NO;
}

@end

static BOOL tabsOn(void) {
    return SGEnabled(SGKeyControlHaptics) && SGEnabled(SGKeyTabHaptics);
}

SGTabTap *SGTabTapBegan(UIView *stockBar) {
    return tabsOn() ? [[SGTabTap alloc] initOn:stockBar] : nil;
}

void SGTabTapDone(SGTabTap *tap) {
    if (!tap) return;
    if ([tap openedAnother]) {
        SGPlayTabFeedback();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([tap wentUp]) SGPlayTabFeedback();
    });
}

void SGPlayTabFeedback(void) {
    if (tabsOn()) SGPlayFeedback(SGFeedbackTab);
}
