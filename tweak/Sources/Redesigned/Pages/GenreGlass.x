// Browse > Genres has a custom floating heading, not a UINavigationBar title.
// The page's Share/Back actions stay Spotify's, with glass behind their glyphs.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRChips.h"
#import "Pages.h"

static char kTitleGlass, kShareGlass;

static void glassGenreTitle(UIView *header, UIView *holder, UILabel *label,
                            UIView *root, UIView *back) {
    CGFloat margin = SGRGlassCircleSize + 16 + 6;
    if (back) {
        CGRect frame = [back convertRect:back.bounds toView:root];
        margin = MAX(margin, CGRectGetMaxX(frame) - CGRectGetMinX(root.bounds) + 6);
        CGFloat backY = CGRectGetMidY(frame);
        CGFloat titleY = CGRectGetMidY([holder convertRect:holder.bounds toView:root]) - holder.transform.ty;
        CGFloat delta = round(backY - titleY);
        CGAffineTransform aligned = fabs(delta) < 24 ? CGAffineTransformMakeTranslation(0, delta) : CGAffineTransformIdentity;
        if (!CGAffineTransformEqualToTransform(holder.transform, aligned)) holder.transform = aligned;
    }

    CGFloat room = MIN(holder.bounds.size.width, CGRectGetWidth(root.bounds) - 2 * margin);
    if (room < SGRGlassCircleSize) return;
    CGFloat contentWidth = SGRTitleWidth(label);
    CGFloat fitted = MIN(contentWidth, room - 2 * SGRTitlePadding);
    if (fitted < 1) return;
    if (fitted < contentWidth || label.adjustsFontSizeToFitWidth) {
        label.numberOfLines = 1;
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = 0.65;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.textAlignment = NSTextAlignmentCenter;
        CGRect frame = label.frame;
        frame.origin.x = round((holder.bounds.size.width - fitted) / 2);
        frame.size.width = fitted;
        if (!CGRectEqualToRect(label.frame, frame)) label.frame = frame;
    }
    SGRGlassTitleCapsule(holder, &kTitleGlass, fitted, room, ^BOOL(UIView *v) { return v == header; });
}

static void dress(UIViewController *page) {
    if (!page.viewIfLoaded.window) return;
    SGRDressBarPageBackOnly(page);
    UIView *content = SGRChildNamed(page.navigationController.navigationBar, @"_UINavigationBarContentView");
    UIView *trailing = SGRBarStackButton(content, NO);
    UIView *button = SGRChildNamed(trailing, @"_UIModernBarButton");
    if (button.bounds.size.width > 1) {
        SGRUnclipUpTo(button, ^BOOL(UIView *v) { return v.superview == page.navigationController.navigationBar; });
        SGRGlassInside(button, &kShareGlass, 44);
    }
    UIView *root = page.viewIfLoaded;
    UIView *back = SGRPinnedBackIn(root);
    BOOL legacy = SGUseLegacyGlass();
    __block UIView *header = nil, *title = nil;
    __block UILabel *label = nil;
    __block CGFloat bestDistance = CGFLOAT_MAX;
    SGForEachView(root, ^(UIView *view) {
        NSString *name = NSStringFromClass(view.class);
        if (legacy && [name isEqualToString:@"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8ChipView"]) {
            SGRGlassEncoreChip(view);
            return;
        }
        if ([name hasSuffix:@"HeaderView"] && [name containsString:@"Browse_GenrePageImpl"]) {
            if (view.backgroundColor && SGIsBaseSurface(view.layer.backgroundColor)) {
                view.backgroundColor = UIColor.clearColor;
                view.layer.backgroundColor = NULL;
                SGRHoldClear(view);
            }
            for (UIView *sub in view.subviews)
                if ([NSStringFromClass(sub.class) containsString:@"GradientFillView"]) SGRConceal(sub);
            return;
        }
        if (![name hasSuffix:@"EncoreLabel"] || view.hidden || view.alpha < 0.05 ||
            view.bounds.size.height <= 1 || view.bounds.size.height > 25) return;
        UIView *container = view.superview;
        while (container && container != root) {
            NSString *parent = NSStringFromClass(container.class);
            if ([parent hasSuffix:@"HeaderView"] && [parent containsString:@"Browse_GenrePageImpl"]) break;
            container = container.superview;
        }
        if (!container || container == root || container.bounds.size.height > 120 ||
            container.hidden || container.alpha < 0.05) return;
        UILabel *text = (UILabel *)SGRChildNamed(view, @"UILabel");
        if (!text.text.length) return;

        // The sticky title is the compact label nearest the pinned Back row.
        CGFloat y = CGRectGetMidY([view convertRect:view.bounds toView:root]) - view.transform.ty;
        CGFloat rowY = back ? CGRectGetMidY([back convertRect:back.bounds toView:root]) : root.safeAreaInsets.top;
        CGFloat distance = fabs(y - rowY);
        if (distance >= bestDistance) return;
        bestDistance = distance;
        header = container;
        title = view;
        label = text;
    });
    if (title) glassGenreTitle(header, title, label, root, back);
}

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    Class genre = SGRSwiftClass(@"Browse_GenrePageImpl", @"GenrePageViewController");
    if (genre) SGRDressBarPagesWith(genre, YES, ^(UIViewController *c) { dress(c); });
}
