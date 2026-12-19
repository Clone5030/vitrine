#import "PixieFeedback.h"
#import "ArtistListAppearance.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>

// Vitrine's SGFeedback values (Shared/Haptics/Haptics.h): the add button's tap, and the scrubber's edge.
enum { SAPFeedbackAdd = 4, SAPFeedbackEdge = 7 };

void SAPPlayResultFeedback(BOOL failure) {
    static void (*play)(NSInteger);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ play = dlsym(RTLD_DEFAULT, "SGPlayFeedback"); });
    if (!play) return;
    dispatch_async(dispatch_get_main_queue(), ^{ play(failure ? SAPFeedbackEdge : SAPFeedbackAdd); });
}

static UIWindow *keyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) if (window.isKeyWindow) return window;
    }
    return nil;
}

static UIView *current;

static void dismiss(UIView *banner) {
    if (current != banner) return;
    current = nil;
    [UIView animateWithDuration:0.25 animations:^{ banner.alpha = 0; banner.transform = CGAffineTransformMakeTranslation(0, -12); }
                     completion:^(BOOL done) { [banner removeFromSuperview]; }];
}

void SAPShowBanner(NSString *text, BOOL failure) {
    if (!text.length) return;
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ SAPShowBanner(text, failure); }); return; }
    SAPPlayResultFeedback(failure);
    UIWindow *window = keyWindow();
    if (!window) return;
    if (current) { [current removeFromSuperview]; current = nil; }

    UIVisualEffectView *banner = SAPArtistListMaterial();
    banner.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    banner.layer.cornerCurve = kCACornerCurveContinuous;
    banner.clipsToBounds = YES;
    banner.translatesAutoresizingMaskIntoConstraints = NO;
    banner.isAccessibilityElement = YES;
    banner.accessibilityLabel = text;
    banner.accessibilityTraits = UIAccessibilityTraitStaticText;

    UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleSubheadline scale:UIImageSymbolScaleMedium];
    UIImageView *symbol = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:failure ? @"exclamationmark.triangle.fill" : @"checkmark.circle.fill" withConfiguration:size]];
    symbol.tintColor = failure ? UIColor.systemOrangeColor : UIColor.systemGreenColor;
    [symbol setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UILabel *label = [UILabel new];
    label.text = text;
    label.numberOfLines = 3;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = UIColor.labelColor;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[symbol, label]];
    row.spacing = 10;
    row.alignment = UIStackViewAlignmentCenter;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [banner.contentView addSubview:row];
    [window addSubview:banner];
    UILayoutGuide *safe = window.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [row.topAnchor constraintEqualToAnchor:banner.contentView.topAnchor constant:12],
        [row.bottomAnchor constraintEqualToAnchor:banner.contentView.bottomAnchor constant:-12],
        [row.leadingAnchor constraintEqualToAnchor:banner.contentView.leadingAnchor constant:16],
        [row.trailingAnchor constraintEqualToAnchor:banner.contentView.trailingAnchor constant:-16],
        [banner.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [banner.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [banner.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:16],
        [banner.widthAnchor constraintLessThanOrEqualToConstant:560],
    ]];
    [window layoutIfNeeded];
    banner.layer.cornerRadius = MIN(banner.bounds.size.height / 2, 24);
    __weak UIView *weakBanner = banner;
    // A recognizer does not keep its target, so the banner does.
    NSBlockOperation *onTap = [NSBlockOperation blockOperationWithBlock:^{ if (weakBanner) dismiss(weakBanner); }];
    objc_setAssociatedObject(banner, &current, onTap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [banner addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:onTap action:@selector(main)]];
    current = banner;

    BOOL still = UIAccessibilityIsReduceMotionEnabled();
    banner.alpha = 0;
    banner.transform = still ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(0, -12);
    [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0 options:0
                     animations:^{ banner.alpha = 1; banner.transform = CGAffineTransformIdentity; } completion:nil];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
    // Long enough to read: about a second per eight words, at least three.
    NSTimeInterval shown = MAX(3, [text componentsSeparatedByString:@" "].count / 8.0 + 1.5);
    if (UIAccessibilityIsVoiceOverRunning()) shown += 3;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(shown * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ dismiss(banner); });
}
