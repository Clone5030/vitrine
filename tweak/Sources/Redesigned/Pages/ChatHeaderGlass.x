// The chat's navigation bar uses a custom _UITAMICAdaptorView for Back, not
// UIKit's normal _UIButtonBarButton. Mirror that existing control rather than
// sending an unconditional pop, so its own navigation handler is retained.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Pages.h"

static char kTitleTap;

static UIView *titleOf(UIViewController *page) {
    UIView *content = SGRChildNamed(page.navigationController.navigationBar, @"_UINavigationBarContentView");
    return SGRChildNamed(content, @"_UINavigationBarTitleControl");
}

// The title's button, which opens Chat details: the widest control in the
// title, as a face in it can be a control of its own.
static UIView *titleButton(UIView *title) {
    if (!title) return nil;
    __block UIView *button = nil;
    SGForEachView(title, ^(UIView *v) {
        if (v != title && [v isKindOfClass:UIControl.class] && v.bounds.size.width > button.bounds.size.width) button = v;
    });
    return button;
}

// The dressed bar takes no touches, so a clear control on the page under the
// title takes them and fires the title's own button.
static void pinTitleTap(UIViewController *page) {
    UIView *root = page.viewIfLoaded, *title = titleOf(page), *back = SGRPinnedBackIn(root);
    if (!title || !back) return;
    UIControl *tap = objc_getAssociatedObject(root, &kTitleTap);
    if (!tap) {
        tap = [UIControl new];
        __weak UIViewController *weakPage = page;
        [tap addAction:[UIAction actionWithHandler:^(UIAction *action) { SGRActivate(titleButton(titleOf(weakPage))); }]
            forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(root, &kTitleTap, tap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect shown = [title convertRect:title.bounds toView:root];
    CGRect frame = CGRectInset(shown, -SGRTitlePadding, MIN(0, (shown.size.height - SGRGlassCircleSize) / 2));
    if (!CGRectEqualToRect(tap.frame, frame)) tap.frame = frame;
    // Under Back, which is on top of the page.
    NSArray<UIView *> *views = root.subviews;
    if (tap.superview != root || [views indexOfObject:tap] + 1 != [views indexOfObject:back]) [root insertSubview:tap belowSubview:back];
}

static void dressChatHeader(UIViewController *page) {
    UIView *root = page.viewIfLoaded;
    if (!root.window) return;
    SGRDressBarPageBackOnly(page);

    UIView *content = SGRChildNamed(page.navigationController.navigationBar, @"_UINavigationBarContentView");
    UIView *leading = SGRBarStackButton(content, YES);
    UIView *adapter = SGClassIs(leading.class, @"_UITAMICAdaptorView") ? leading : nil;
    UIView *back = SGRChildNamed(adapter, @"UIButton");
    if (back && back.bounds.size.width > 1) {
        SGRMirrorButton *mirror = SGRPinnedBackOf(root, back);
        // The adaptor's source glyph is only 12pt. Give the mirror a real
        // navigation-sized chevron without changing the original Back action.
        if (mirror) {
            mirror.ownGlyph = YES;
            mirror.fallbackGlyph = [[UIImage systemImageNamed:@"chevron.left"
                withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:22
                                                                                  weight:UIImageSymbolWeightSemibold]]
                imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            [mirror feedFrom:back];
        }
        // The mirror is above the shared bar; its original adaptor must not
        // paint an opaque system button underneath the new circle.
        SGRConceal(adapter);
    }
    pinTitleTap(page);
}

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    Class chat = SGRSwiftClass(@"Campfire_ChatPageImpl", @"ChatPageViewController");
    if (chat) SGRDressBarPagesWith(chat, YES, ^(UIViewController *page) { dressChatHeader(page); });
}
