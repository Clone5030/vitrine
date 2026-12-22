#import "SGRestartBar.h"
#import "SGPageStyle.h"
#import "Core/SGCore.h"

static const CGFloat kSide = 16, kGap = 8, kHeight = 48, kWidest = 480, kRise = 12;

@interface SGRestartBar : UIView
@property (nonatomic) NSUInteger count;
@property (nonatomic) BOOL shown;
@property (nonatomic, readonly) UILabel *label;
@end

@implementation SGRestartBar {
    UIButton *_button;
    CGFloat _fitted, _height;   // the width the height was measured at, 0 to measure again
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    _label = [UILabel new];
    _label.textColor = UIColor.whiteColor;
    _label.numberOfLines = 0;
    [self addSubview:_label];
    _button = [UIButton buttonWithType:UIButtonTypeSystem];
    [_button setTitle:SGL(@"Restart") forState:UIControlStateNormal];
    _button.accessibilityLabel = SGL(@"Restart Spotify");
    [_button addTarget:self action:@selector(restart) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_button];
    return self;
}

- (void)restart {
    SGOfferRestart(@"Your changes apply when Spotify starts again. Spotify closes now; open it again to see them.");
}

- (void)setCount:(NSUInteger)count {
    if (_count == count) return;
    _count = count;
    _label.text = count == 1 ? SGL(@"1 change needs a restart")
        : [NSString stringWithFormat:SGL(@"%d changes need a restart"), (int)count];
    _fitted = 0;
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    _fitted = 0;
}

- (CGFloat)buttonWidth { return ceil([[_button titleForState:UIControlStateNormal] sizeWithAttributes:@{NSFontAttributeName: _button.titleLabel.font}].width) + 2 * kSide; }

- (CGFloat)heightForWidth:(CGFloat)width {
    if (_fitted == width) return _height;
    _fitted = width;
    _label.font = SGCappedFont(SGTitleFont(), 22);
    UIFont *font = _label.font;
    _button.titleLabel.font = [UIFont fontWithDescriptor:[font.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold] ?: font.fontDescriptor size:font.pointSize];
    [_button setTitleColor:SGAccentMark() forState:UIControlStateNormal];
    CGFloat text = [_label sizeThatFits:CGSizeMake(width - kSide - self.buttonWidth, CGFLOAT_MAX)].height;
    [self setNeedsLayout];
    return _height = MAX(kHeight, ceil(text) + 24);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    CGFloat button = self.buttonWidth, radius = MIN(size.height / 2, 26);
    BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _label.frame = CGRectMake(rtl ? button : kSide, 0, size.width - button - kSide, size.height);
    _button.frame = CGRectMake(rtl ? 0 : size.width - button, 0, button, size.height);
    static char glassKey;
    UIView *glass = SGGlassFor(self, &glassKey);
    glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    glass.frame = self.bounds;
    SGShapeGlass(glass, radius, NO);
    // The approximated glass below iOS 26 does not go solid by itself.
    BOOL solid = UIAccessibilityIsReduceTransparencyEnabled();
    glass.hidden = solid;
    self.backgroundColor = solid ? SGCardBackground() : nil;
    self.layer.cornerRadius = radius;
}

@end

static __weak UIViewController *sg_page, *sg_hiddenOn;
static __weak UINavigationController *sg_nav;
static __weak SGRestartBar *sg_bar;   // the one over sg_nav, nil while no setting waits

static SGRestartBar *barOver(UINavigationController *nav) {
    for (UIView *view in nav.viewIfLoaded.subviews) if ([view isKindOfClass:SGRestartBar.class]) return (SGRestartBar *)view;
    return nil;
}

// `changed`: a setting was written, rather than a page shown.
static void update(BOOL changed) {
    UINavigationController *nav = sg_nav;
    NSUInteger count = SGRestartCount();
    BOOL shown = count && sg_page && sg_page != sg_hiddenOn;
    SGRestartBar *bar = barOver(nav);
    sg_bar = bar;
    if (!nav || (!bar && !shown)) return;
    if (!bar) {
        bar = [SGRestartBar new];
        bar.alpha = 0;
        [nav.view addSubview:bar];
        sg_bar = bar;
    }
    if (shown) bar.count = count;   // one on its way out keeps its text
    UITableView *table = [sg_page.viewIfLoaded isKindOfClass:UITableView.class] ? (UITableView *)sg_page.view : nil;
    [table setNeedsLayout];   // its insets follow the bar
    if (bar.shown == shown) return;
    bar.shown = shown;
    if (shown && table) SGPlaceRestartBar(table, SGBarBottomInsetForView(table));

    void (^settled)(void) = ^{
        bar.alpha = bar.shown;
        if (!bar.shown) [bar removeFromSuperview];
    };
    // With the page it comes or goes with, and by itself when a setting brought it.
    if ([nav.transitionCoordinator animateAlongsideTransition:^(id context) { bar.alpha = shown; }
                                                    completion:^(id context) { settled(); }]) return;
    if (shown && changed) {
        // After whatever VoiceOver is saying about the switch just flipped.
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,
            [[NSAttributedString alloc] initWithString:bar.label.text attributes:@{UIAccessibilitySpeechAttributeQueueAnnouncement: @YES}]);
    }
    if (shown && !UIAccessibilityIsReduceMotionEnabled()) bar.transform = CGAffineTransformMakeTranslation(0, kRise);
    [UIView animateWithDuration:shown ? 0.3 : 0.2 delay:0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        bar.alpha = shown;
        bar.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) { if (finished) settled(); }];
}

void SGShowRestartBar(UIViewController *page, BOOL shown) {
    UINavigationController *nav = page.navigationController;
    if (shown) {
        if (!nav || nav.presentingViewController.presentedViewController == nav) return;
        SGRestartMayHaveChanged = ^{ update(YES); };
        if (sg_nav != nav) [barOver(sg_nav) removeFromSuperview];   // settings open in another tab too
        sg_nav = nav;
    } else if (sg_page != page) return;
    sg_page = shown ? page : nil;
    update(NO);
}

void SGHideRestartBar(UIViewController *page, BOOL hidden) {
    if (hidden == (sg_hiddenOn == page)) return;
    sg_hiddenOn = hidden ? page : nil;
    update(NO);
}

static CGFloat widthIn(UIView *host) {
    UIEdgeInsets safe = host.safeAreaInsets;
    return MIN(host.bounds.size.width - 2 * MAX(kSide, MAX(safe.left, safe.right)), kWidest);
}

CGFloat SGRestartBarRoom(UITableView *table) {
    SGRestartBar *bar = sg_bar;
    if (!bar.shown) return 0;
    UIView *host = sg_nav.viewIfLoaded;
    if (!table.window || ![table isDescendantOfView:host]) return 0;
    return [bar heightForWidth:widthIn(host)] + 2 * kGap;
}

void SGPlaceRestartBar(UITableView *table, CGFloat bottom) {
    SGRestartBar *bar = sg_bar;
    if (!bar.shown) return;
    UIView *host = sg_nav.viewIfLoaded;
    if (!table.window || table != sg_page.viewIfLoaded) return;
    CGFloat width = widthIn(host), height = [bar heightForWidth:width];
    CGFloat covered = MAX(bottom + table.safeAreaInsets.bottom, host.safeAreaInsets.bottom);
    CGRect bounds = CGRectMake(0, 0, width, height);
    CGPoint center = CGPointMake(CGRectGetMidX(host.bounds), CGRectGetHeight(host.bounds) - covered - kGap - height / 2);
    if (CGRectEqualToRect(bar.bounds, bounds) && CGPointEqualToPoint(bar.center, center)) return;
    // At once, also from the layout of a push that is animating its pages.
    [UIView performWithoutAnimation:^{
        bar.bounds = bounds;
        bar.center = center;
        [bar layoutIfNeeded];
    }];
}
