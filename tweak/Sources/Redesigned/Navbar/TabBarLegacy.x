// Tab bar below iOS 26: Spotify's own bar stays in place but invisible, and a system UITabBar floats over it as a
// capsule with a selection pill, drag-to-switch and Create's menu. The capsule sits on SGGlassFor's pane, so it is
// legacy glass or the plain dark blur depending on the Legacy Liquid Glass switch (read once at launch).
//
// TabBar.x is the iOS 26 bar. The hooks here run only where SGRLegacyTabBarOn() says so and TabBar.x's do not,
// so exactly one of the two is ever in place. Reads of Spotify's own items are shared (Shared/Navigation/TabItems.h).
//
// The selection pill is SGRLegacyLens (TabBarLens.m): a finger on the bar lifts it into a glass bubble that follows the
// finger on springs, stretches with the move and settles on the tab it is let go over, as the system bar of iOS 26 does.
//
// A page scrolled down minimizes the bar to a circle with the open tab, a circle for the set-apart tab, and the
// now playing card between them. The last set-apart tab never sits on the capsule: it has its own round button
// at the trailing end. A tab picked here is passed on as a tap on the hidden Spotify item it mirrors, and
// Navbar.x composes that hidden row, so order, hidden tabs and the mod's own tabs carry over.
//
// View tree: NavigationUI_TabBarImpl.TabBarView > TabBarCompactView > UIStackView of
// ElementContentView<TabBarItemElement>, each with an SPTEncoreIconView and an SPTEncoreLabel.
#import "Core/SGCore.h"
#import "Core/SGGlassTouch.h"
#import "Navbar.h"
#import "TabBarLens.h"
#import "TabBarGeometry.h"
#import "TabBarLensStyle.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Redesigned/Kit/SGRTokens.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Home/Home.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Settings/SGPage.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Navigation/BarTabs.h"
#import "Shared/Navigation/StartPage.h"
#import "Shared/Navigation/TabItems.h"
#import "Headers/SPTEncoreIconView.h"
#import <objc/message.h>

static char kBarKey, kHostKey, kNavGlassKey, kNavTintKey, kSelPillKey, kRetriesKey, kGlyphOverlayKey, kOutlineLiveKey, kFilledLiveKey, kCreateDiscKey, kGlyphsTakenKey, kLearnedFromKey;
static char kCirclePaneKey, kCircleFilmKey, kLeadKey, kTrailKey, kTabColorKey, kTemplateKey;
static char kCreateTargetKey, kCreateGenerationKey;
static char kAccentCopyKey, kAccentIconKey, kAccentNameKey, kAccentCreateDiscKey, kAccentDiscImageKey, kBottomFadeKey;
// The bar is a floating capsule, not a full-width slab.
static const CGFloat kNavGlassMargin = 16;        // gap at each side
static const CGFloat kNavGlassBottomMargin = 8;   // gap under it, and over it to the now playing card
// The capsule itself, never the safe-area room under it: SGRTabBarGlassHeight() can be 83pt on a Face ID phone.
// Native iOS 26's measured platter is 62pt tall, buttons 54pt, and the lens 54pt resting / 70pt held.
// Fix only the four-tab full bar to the measured overlapping slot geometry; other layouts remain adaptive.
static const CGFloat kNavPlatterHeight = 62;
static const CGFloat kNavButtonHeight = 54;
static const CGFloat kNavPlatterHeightIconOnly = 62;
static const CGFloat kNavIconOnlyImageShift = 4; // adaptive (>4 tabs) fallback only
static const CGFloat kNavItemSpacing = 0;
static const CGFloat kNavCircleSide = 48;   // fallback size for an apart circle outside compact mode
static const CGFloat kBottomSearchSide = 48, kBottomSearchMargin = 20;
static const CGFloat kNavCompactCircleSide = 62; // native compact platter: 54pt rest / 70pt pressed

static __weak UIView *sg_stockBar;

static inline BOOL SGRIsMinimizedCircleCompact(void) {
    return SGHidden(SGRKeyNavbarCompact) || SGRIsBarCompact(sg_stockBar.window);
}
static const CGFloat kNavItemWidth = 90;    // fixed, so the capsule hugs its items instead of stretching them
static const CGFloat kSelPillInset = 4;     // a slightly taller bubble with more tab title headroom
static const CGFloat kLensOverhang = 4;     // the held bubble stands a little taller above and below the capsule
static NSUInteger sg_searchTabCount;
// See "compact". The circles' frames in the host's coordinates, the trailing one empty when no tab is set apart.
static BOOL sg_minimized, sg_searchMode;
static CGRect sg_leadFrame, sg_trailFrame;

// A deliberately faint page-bottom shadow behind the floating glass bar.
// Spotify's original full-width gradient is disabled in this fallback, and
// this one stays behind the *whole* bar, never over its icons or player.
@interface SGRLegacyBottomFade : UIView
@property (nonatomic) BOOL endsAtMessageBar;
@end
@implementation SGRLegacyBottomFade
+ (Class)layerClass { return CAGradientLayer.class; }
@end

static BOOL legacyContainerEndsAboveWindow(UIView *stockBar) {
    UIView *container = stockBar.superview.superview;
    UIWindow *window = stockBar.window;
    if (!container || !window) return NO;
    CGRect frame = [container convertRect:container.bounds toView:window];
    return CGRectGetMaxY(frame) < CGRectGetMaxY(window.bounds) - 0.5;
}

// Spotify puts the message bar beside its main content view's touch-forwarding
// subtree. Recheck those siblings when they change, including after a miss.
@interface SGRLegacyBannerLookup : NSObject
@property(nonatomic, copy) NSArray<UIView *> *siblings;
@property(nonatomic, weak) UIView *banner;
@end
@implementation SGRLegacyBannerLookup
@end

CGFloat SGRLegacyTabBarMinimumHeight(UIView *stockBar) {
    if (!legacyContainerEndsAboveWindow(stockBar)) return 0;
    UIView *root = stockBar.superview;
    while (root && ![root.accessibilityIdentifier isEqualToString:@"App-Main-Content-View"]) {
        root = root.superview;
    }
    if (!root) return 0;

    static char kMessageBarKey;
    SGRLegacyBannerLookup *lookup = objc_getAssociatedObject(root, &kMessageBarKey);
    if (!lookup) {
        lookup = [SGRLegacyBannerLookup new];
        objc_setAssociatedObject(root, &kMessageBarKey, lookup, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSArray<UIView *> *siblings = root.subviews;
    if (![lookup.siblings isEqualToArray:siblings]) {
        lookup.siblings = siblings;
        lookup.banner = nil;
        for (UIView *view in siblings) {
            if ([view.accessibilityIdentifier isEqualToString:@"LimitedExperienceIndicatorBar"]) {
                lookup.banner = view;
                break;
            }
        }
    }

    UIView *banner = lookup.banner;
    if (!banner || banner.hidden || banner.alpha < 0.01 || CGRectIsEmpty(banner.bounds)) return 0;
    return MAX(kNavPlatterHeight, kNavPlatterHeightIconOnly) + kNavGlassBottomMargin;
}

static void updateBottomFade(UIView *stockBar) {
    UIView *parent = stockBar.superview;
    SGRLegacyBottomFade *fade = objc_getAssociatedObject(stockBar, &kBottomFadeKey);
    UIWindow *window = stockBar.window;
    if (!parent.superview || !window) {
        fade.hidden = YES;
        return;
    }
    // With a message bar, Spotify clips the content container above the
    // window's bottom. Fade to black at that seam, as the message bar does.
    BOOL endsAtMessageBar = legacyContainerEndsAboveWindow(stockBar);
    BOOL needsColors = !fade || fade.endsAtMessageBar != endsAtMessageBar;
    if (!fade) {
        fade = [SGRLegacyBottomFade new];
        fade.userInteractionEnabled = NO;
        fade.accessibilityElementsHidden = YES;
        fade.accessibilityIdentifier = @"Vitrine.LegacyTabBarBottomFade";
        CAGradientLayer *gradient = (CAGradientLayer *)fade.layer;
        gradient.startPoint = CGPointMake(0.5, 0);
        gradient.endPoint = CGPointMake(0.5, 1);
        objc_setAssociatedObject(stockBar, &kBottomFadeKey, fade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (needsColors) {
        fade.endsAtMessageBar = endsAtMessageBar;
        CAGradientLayer *gradient = (CAGradientLayer *)fade.layer;
        gradient.colors = @[(id)UIColor.clearColor.CGColor,
                            (id)[UIColor colorWithWhite:0 alpha:endsAtMessageBar ? 0.62 : 0.045].CGColor,
                            (id)[UIColor colorWithWhite:0 alpha:endsAtMessageBar ? 1 : 0.22].CGColor];
        gradient.locations = endsAtMessageBar ? @[@0, @0.40, @1] : @[@0, @0.50, @1];
    }
    CGFloat top = CGRectGetMinY(stockBar.frame) - (endsAtMessageBar ? 48 : 72);
    if (!endsAtMessageBar) top = MAX(0, top);
    CGFloat bottom = CGRectGetHeight(parent.bounds);
    CGRect frame = CGRectMake(0, top, CGRectGetWidth(parent.bounds), MAX(0, bottom - top));
    if (!CGRectEqualToRect(fade.frame, frame)) fade.frame = frame;
    fade.hidden = stockBar.hidden || stockBar.alpha < 0.01 || CGRectIsEmpty(frame);
    if (fade.superview != parent) [parent insertSubview:fade belowSubview:stockBar];
    else if ([parent.subviews indexOfObject:fade] > [parent.subviews indexOfObject:stockBar])
        [parent insertSubview:fade belowSubview:stockBar];
}

// The tab selection gesture: Began the instant a finger lands (no distance or duration threshold), Changed on
// every move after, so the bubble follows the finger from the first frame.
@interface SGRLegacyTabDragRecognizer : UIGestureRecognizer
@property (nonatomic) CGPoint currentLocation;
@property (nonatomic) BOOL moved;
@property (nonatomic, weak) UITouch *finger;
@end

@implementation SGRLegacyTabDragRecognizer

- (instancetype)initWithTarget:(id)target action:(SEL)action {
    self = [super initWithTarget:target action:action];
    if (self) {
        self.delaysTouchesBegan = NO;
        self.delaysTouchesEnded = NO;
        // UITabBar's own tap handling must not race this recognizer for the same touch.
        self.cancelsTouchesInView = YES;
    }
    return self;
}

- (void)reset {
    [super reset];
    self.moved = NO;
    self.finger = nil;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    // The first finger leads until it lifts. UIKit takes a later one from the tab's own button only as the state is set.
    if (self.state == UIGestureRecognizerStateBegan || self.state == UIGestureRecognizerStateChanged) {
        self.state = UIGestureRecognizerStateChanged;
        return;
    }
    if (self.state != UIGestureRecognizerStatePossible) return;
    self.finger = touches.anyObject;
    self.currentLocation = [self.finger locationInView:self.view];
    self.state = UIGestureRecognizerStateBegan;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    if (!self.finger || ![touches containsObject:self.finger]) return;
    self.currentLocation = [self.finger locationInView:self.view];
    self.moved = YES;
    self.state = UIGestureRecognizerStateChanged;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    if (!self.finger || ![touches containsObject:self.finger]) return;
    self.currentLocation = [self.finger locationInView:self.view];
    self.state = UIGestureRecognizerStateEnded;
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    if (!self.finger || ![touches containsObject:self.finger]) return;
    self.state = UIGestureRecognizerStateCancelled;
}

@end

// Exact visual target of the raised lens for an off-centre finger gesture.
// Keeping selection and lens on one coordinate mapping prevents premature
// filled/white glyph switches before the bubble reaches the next tab.
@interface SGRLegacyLens (SGRLegacyTracking)
- (CGFloat)trackingCenterForFingerX:(CGFloat)x;
@end

@interface SGRLegacyTabBar : UITabBar <UITabBarDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *stockBar;
@property (nonatomic, copy) NSArray<UIView *> *sources;
// The tab set apart (Split tabs), on its own round button and not on the capsule: Spotify's view of it and the
// item that stands for it (never one of `items`), and whether its page is the open one, in which case the
// capsule has no selection.
@property (nonatomic, weak) UIView *apartSource;
@property (nonatomic, strong) UITabBarItem *apartItem;
@property (nonatomic) BOOL apartSelected;
// A short bar (SGRLegacyFoldLimit tabs or fewer) holds the split tab in the capsule while it is expanded, and the
// round button shows only when it is minimized. `apartItem` is then the capsule's own item for it (one of `items`),
// the capsule's selection says whether its page is open (apartSelected stays NO), and lastLeadItem is the tab the
// leading circle falls back to while that item is the open one.
@property (nonatomic) BOOL folded;
@property (nonatomic) BOOL pinnedSearch;
@property (nonatomic) CGFloat rowWidth;   // the capsule and the button beside it, expanded
@property (nonatomic, weak) UIView *searchSource, *lastNonSearchSource;
@property (nonatomic) BOOL compactApplied, searchApplied;
@property (nonatomic) BOOL rebuildingItems;
@property (nonatomic, weak) UITabBarItem *lastLeadItem;
// The compact glyph is the sole visible rendition of this item during an
// unfold. Both normal and lens artwork must respect this ownership on layout.
@property (nonatomic, weak) UITabBarItem *rollGlyphItem;
@property (nonatomic, strong) UIImageView *rollGlyph;
@property (nonatomic, weak) UIView *selectedArtwork;
@property (nonatomic, weak) UILongPressGestureRecognizer *hold;
@property (nonatomic, weak) UIGestureRecognizer *drag;
@property (nonatomic) BOOL holding;
// Extra counter-scale for glyphs seen through the 0.92x lifted lens.
@property (nonatomic) BOOL heldGlyphCounterScale;
// The capsule's tab that was open last. Never Create, which opens a menu and no page.
@property (nonatomic, weak) UITabBarItem *lastRealItem;
// Until then the pill stays where a finger or a tap put it. After that every pass puts it on the open tab (lightOpenTab).
@property (nonatomic) CFTimeInterval handUntil;
// The tab selected when the touch began: a release on it is a tap (or a there-and-back drag) and bumps the icon
// instead of moving the pill.
@property (nonatomic, weak) UITabBarItem *gestureStartItem;
// The Spotify tab open when Create was tapped, compared with the open one once the menu closes to tell whether the
// menu navigated. Also kept by name: Spotify rebuilds its items while the menu is up.
@property (nonatomic, weak) UIView *sourceBeforeCreate;
@property (nonatomic, copy) NSString *labelBeforeCreate;
@property (nonatomic) BOOL awaitingCreateClose;
@property (nonatomic) NSUInteger createEpoch;
@end

// Spotify repaints its labels a moment after another tab opened.
static const CFTimeInterval kLabelRepaint = 0.25;

static void syncBar(UIView *stockBar);
// For a change of Spotify's selected controller from outside our bar (a link, the side drawer): the bottom search row
// goes by Spotify's labels at once.
static void syncBarExternalChange(UIView *stockBar);
static void syncBarCore(UIView *stockBar, BOOL rescanSelection);
static void followCreateClose(UIView *stockBar);

#pragma mark - the compact bar's circles

static UIColor *openTabColor(void);
static BOOL tintedTabs(void);

// The disc's mask with the plus cut out of it, turned as the open plus is: the disc in the accent shows the glass
// through the plus, the way it looked before Tabs in the accent, rather than a plus of its own on top.
static CALayer *discHole(UIImage *glyph, CGFloat size) {
    if (!glyph || size < 1) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.opaque = NO;
    UIImage *mask = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size) format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef c = context.CGContext;
        [UIColor.whiteColor setFill];
        CGContextFillEllipseInRect(c, CGRectMake(0, 0, size, size));
        CGContextTranslateCTM(c, size / 2, size / 2);
        CGContextRotateCTM(c, M_PI_4);
        CGSize g = glyph.size;
        [glyph drawInRect:CGRectMake(-g.width / 2, -g.height / 2, g.width, g.height) blendMode:kCGBlendModeDestinationOut alpha:1];
    }];
    CALayer *layer = [CALayer layer];
    layer.frame = CGRectMake(0, 0, size, size);
    layer.contents = (__bridge id)mask.CGImage;
    return layer;
}

static void applyCreatePose(UIView *disc, UIView *glyph, BOOL open) {
    BOOL tinted = tintedTabs();
    disc.alpha = open ? 1 : 0;
    disc.transform = open ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.4, 0.4);
    glyph.transform = open ? CGAffineTransformMakeRotation(M_PI_4) : CGAffineTransformIdentity;
    glyph.tintColor = open ? UIColor.blackColor : UIColor.whiteColor;
    glyph.alpha = open && tinted ? 0 : 1;
}

// Create's menu open: its plus turns 45 degrees, black, onto a white disc that grows in behind it; closed, back again.
// With Tabs in the accent the disc is the accent's and the plus is cut out of it.
// The last requested state, not a presentation-layer alpha, is authoritative.
// Every transition gets a generation; an interrupted close cannot restore a
// rotated glyph after a newer open has started (or vice versa).
static void turnCreate(UIView *disc, UIView *glyph, BOOL open, void (^layoutPose)(void)) {
    NSNumber *target = objc_getAssociatedObject(disc, &kCreateTargetKey);
    if (target && target.boolValue == open) return;
    NSUInteger generation = [objc_getAssociatedObject(disc, &kCreateGenerationKey) unsignedIntegerValue] + 1;
    objc_setAssociatedObject(disc, &kCreateTargetKey, @(open), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(disc, &kCreateGenerationKey, @(generation), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIColor *accent = openTabColor();
    BOOL tinted = tintedTabs();
    disc.backgroundColor = tinted ? accent : UIColor.whiteColor;
    UIImage *image = [glyph isKindOfClass:UIImageView.class] ? ((UIImageView *)glyph).image : nil;
    disc.layer.mask = tinted ? discHole(image, disc.bounds.size.width) : nil;
    if ((!target && !open) || SGRReduceMotion()) {
        [UIView performWithoutAnimation:^{ applyCreatePose(disc, glyph, open); if (layoutPose) layoutPose(); }];
        return;
    }
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        applyCreatePose(disc, glyph, open);
        if (layoutPose) layoutPose();
    } completion:^(__unused BOOL finished) {
        NSNumber *current = objc_getAssociatedObject(disc, &kCreateGenerationKey);
        if (current.unsignedIntegerValue != generation) return;
        [UIView performWithoutAnimation:^{ applyCreatePose(disc, glyph, open); }];
    }];
}

// Create's menu dims the page behind the bar, and the bar reads best then: the glass carries that dimming itself,
// always (SGRDarkenGlass).
static char kNavDimKey, kCircleDimKey;

// A round control of the compact bar: a glass circle with one tab's glyph on it. The glass is SGGlassFor's, so
// it is a legacy glass pane with Legacy Liquid Glass on and a plain blur without it, and comes and goes by its
// effect (SGRShowGlass), never by an alpha on the control, which UIKit draws a blur wrongly under. The control
// is scaled while it is away, so it grows in as the bar minimizes; its size and place are set by bounds and
// center, since a frame is undefined under a transform.
@interface SGRLegacyCircle : UIControl
@property (nonatomic, strong, readonly) UIImageView *glyph;
@property (nonatomic, copy) void (^onTap)(void);
@property (nonatomic, copy) NSString *place;   // its tab, for the double tap the user set (TapActions.h)
@property (nonatomic, weak) UITabBarItem *item;
@property (nonatomic) BOOL holdsCreate;
// Shows or hides the circle; asked for inside an animation it moves in that animation.
- (void)setShown:(BOOL)shown;
// The circle while the capsule's own glass stands in its place, rolling out of it or back into it (placeCompact): no glass
// of its own, full size, its glyph at `alpha`. Counts as hidden, so a setShown:YES after it brings the glass back.
- (void)holdGlyphOnly:(CGFloat)alpha;
- (void)setRollRimProgress:(CGFloat)progress;
// Create's menu open: the plus turns 45 degrees onto a white disc, as on the capsule's own Create button.
- (void)setCreateOpen:(BOOL)open;
- (void)setHeld:(BOOL)held animated:(BOOL)animated;
// Compact circles retain their 54pt glass; expanded Split Tabs uses 58pt.
- (void)setCompactSizing:(BOOL)compact;
- (void)setBottomSearchSizing:(BOOL)bottomSearch;
// The two outside buttons guard only the OUTWARD backdrop edge.
- (void)setOutwardRefractionGuardOnLeft:(BOOL)left;
@end

@implementation SGRLegacyCircle {
    UIView *_pane;
    UIView *_film;
    UIView *_disc;
    SGLegacyGlassView *_heldEdge;
    CAGradientLayer *_heldGlare;
    CAShapeLayer *_heldGlarePath;
    CAGradientLayer *_heldLongSpecular;
    CAShapeLayer *_heldSpecularPath;
    CALayer *_heldRimOverlay;
    CALayer *_restRimHost;
    BOOL _outwardGuardLeft;
    BOOL _held;
    CGPoint _trackingStart, _trackingDelta;
    CAShapeLayer *_heldPerimeter;
    CAGradientLayer *_heldGlow;
    CAShapeLayer *_heldGlowMask;
    BOOL _shown, _configured, _open, _compactSizing, _bottomSearchSizing, _capsuleBacked;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    _compactSizing = YES;
    _pane = SGGlassFor(self, &kCirclePaneKey);
    _pane.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    // Do NOT install SGGlassInteractive here. Its generic recognizer
    // stretches the *whole circle* with a strong rubber-band transform and
    // adds a coloured central spotlight; native compact controls move only
    // the raised lens a short distance behind the finger.
    _film = SGRGlassFilm(self, &kCircleFilmKey, _pane, 0);
    _glyph = [UIImageView new];
    _glyph.userInteractionEnabled = NO;
    _glyph.contentMode = UIViewContentModeCenter;
    _glyph.tintColor = UIColor.whiteColor;
    [self addSubview:_glyph];
    // The two isolated compact edge buttons have their own press lens; the
    // ordinary glass-touch highlight alone never made an iOS 26-style bubble.
    if (SGUseLegacyGlass()) {
        _heldEdge = [SGLegacyGlassView new];
        _heldEdge.userInteractionEnabled = NO;
        _heldEdge.accessibilityElementsHidden = YES;
        _heldEdge.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        _heldEdge.clipsToBounds = YES;
        _heldEdge.layer.cornerCurve = kCACornerCurveCircular;
        _heldEdge.capsule = YES;
        _heldEdge.clear = YES;
        // Identical raised-material profile to the full Legacy tab lens.
        _heldEdge.blurRadius = SGRLegacyHeldBlur;
        _heldEdge.magnification = SGRLegacyHeldMagnification;
        _heldEdge.lensScale = SGRLegacyHeldBend;
        _heldEdge.lateralVerticalReach = SGRLegacyHeldVerticalReach;
        _heldEdge.lateralRefraction = YES;
        _heldEdge.sharp = YES;
        _heldEdge.rimless = YES;
        _heldEdge.alpha = 0;
        // The clear raised lens bends the backdrop ABOVE a stationary black
        // compact button. The black pane never disappears on touch.
        [self insertSubview:_heldEdge belowSubview:_glyph];

        _heldGlare = [CAGradientLayer layer];
        _heldGlarePath = [CAShapeLayer layer];
        _heldPerimeter = [CAShapeLayer layer];
        _heldLongSpecular = [CAGradientLayer layer];
        _heldSpecularPath = [CAShapeLayer layer];
        SGRLegacyConfigureDirectionalRim(_heldGlare, _heldGlarePath,
                                          _heldPerimeter, _heldLongSpecular,
                                          _heldSpecularPath);
        // The rim belongs to the same animated material as the raised glass.
        // Let the glass view own its visibility; separate CA opacity tracks
        // were why the white highlight lagged behind the moving refraction.
        _heldGlare.opacity = 1;
        _heldPerimeter.opacity = 1;
        _heldLongSpecular.opacity = 1;
        // A soft edge halo shares the EXACT circle path with the sharp rim;
        // unlike a white stroke offset into the glass it cannot drift.
        _heldGlow = [CAGradientLayer layer];
        _heldGlow.startPoint = CGPointMake(0, 0);
        _heldGlow.endPoint = CGPointMake(1, 1);
        _heldGlow.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.26].CGColor,
                             (id)[UIColor colorWithWhite:1 alpha:0.005].CGColor,
                             (id)[UIColor colorWithWhite:1 alpha:0.005].CGColor,
                             (id)[UIColor colorWithWhite:1 alpha:0.24].CGColor];
        _heldGlow.locations = @[@0, @0.40, @0.60, @1];
        _heldGlowMask = [CAShapeLayer layer];
        _heldGlowMask.fillColor = nil;
        _heldGlowMask.strokeColor = UIColor.whiteColor.CGColor;
        _heldGlowMask.lineWidth = 3.2;
        _heldGlow.mask = _heldGlowMask;
        _heldRimOverlay = [CALayer layer];
        _heldRimOverlay.name = @"Vitrine.LegacyCompactAboveGlyphRim";
        _heldRimOverlay.zPosition = 100;
        _heldRimOverlay.masksToBounds = YES;
        _heldRimOverlay.cornerCurve = kCACornerCurveCircular;
        [_heldRimOverlay addSublayer:_heldGlow];
        [_heldRimOverlay addSublayer:_heldPerimeter];
        [_heldRimOverlay addSublayer:_heldGlare];
        [_heldRimOverlay addSublayer:_heldLongSpecular];
        // One compositor transform for glass, black dim and all rim layers.
        // The glyph remains outside this subtree and does not move.
        [_heldEdge.layer addSublayer:_heldRimOverlay];
    }
    self.accessibilityTraits = UIAccessibilityTraitButton;
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    // A true circle: the circular corner curve, not the continuous one the capsule's ends and the now playing
    // card have, which on a square draws a squircle.
    // Native compact platter is 62pt, its quiet glass inset 4pt: 54pt.
    // Compact: 62pt slot with 54pt glass, aligned with the mini-player.
    // Expanded Split Tabs: 58pt glass, closer to the 62pt full tab platter.
    CGFloat inset = _bottomSearchSizing ? 0 : (_compactSizing ? 4 : 2);
    CGRect quiet = CGRectInset(bounds, inset, inset);
    if (!CGRectEqualToRect(_pane.frame, quiet)) _pane.frame = quiet;
    CGFloat quietRadius = quiet.size.height / 2;
    SGShapeGlass(_pane, quietRadius, YES);
    _pane.layer.cornerCurve = kCACornerCurveCircular;
    // Chrome: exactly the same dim and film as the Now Playing card.
    // The native-looking Legacy Glass circle retains its own darker tint.
    SGRDarkenGlass(_pane, &kCircleDimKey, quietRadius,
                  SGUseLegacyGlass() ? (_bottomSearchSizing ? 0.63 : 0.62) : SGRBarDim);
    UIView *film = SGRGlassFilm(self, &kCircleFilmKey, _pane, quietRadius);
    film.layer.cornerCurve = kCACornerCurveCircular;
    film.backgroundColor = SGUseLegacyGlass()
        ? [UIColor colorWithWhite:1 alpha:_bottomSearchSizing ? 0.05 : 0.045] : SGRGlassFilmColor();
    // Use the SAME common specular as chips, player and normal buttons.
    // This particular rim must live on the circle host: minimisation hides
    // _pane and lets the tab capsule supply the circle's glass backdrop.
    if (SGUseLegacyGlass() && _outwardGuardLeft) {
        if (!_restRimHost) {
            _restRimHost = [CALayer layer];
            _restRimHost.name = @"Vitrine.LegacyCompactRestRim";
            _restRimHost.zPosition = 100;
            _restRimHost.opacity = _shown ? 1 : 0;
            [self.layer addSublayer:_restRimHost];
        }
        SGLegacyGlassSpecular(_restRimHost, quiet, quietRadius);
    }
    if (_heldEdge) {
        CGRect expanded = CGRectInset(quiet, -8, -8); // 70pt raised circle from 54pt rest
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        CGRect raisedBounds = (CGRect){CGPointZero, expanded.size};
        CGPoint raisedCenter = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
        if (!CGRectEqualToRect(_heldEdge.bounds, raisedBounds) ||
            !CGPointEqualToPoint(_heldEdge.center, raisedCenter) ||
            !CGRectEqualToRect(_heldRimOverlay.bounds, raisedBounds)) {
            _heldEdge.bounds = (CGRect){CGPointZero, expanded.size};
            _heldEdge.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
            CGFloat raisedRadius = expanded.size.height / 2;
            SGShapeGlass(_heldEdge, raisedRadius, YES);
            _heldRimOverlay.bounds = (CGRect){CGPointZero, expanded.size};
            // The rim is now inside _heldEdge.layer, so its position is LOCAL.
            _heldRimOverlay.position = CGPointMake(expanded.size.width / 2,
                                                    expanded.size.height / 2);
            _heldRimOverlay.cornerRadius = raisedRadius;
            SGRLegacyLayoutDirectionalRim(_heldRimOverlay.bounds, _heldGlare,
                                          _heldGlarePath, _heldPerimeter,
                                          _heldLongSpecular, _heldSpecularPath);
            _heldGlow.frame = _heldRimOverlay.bounds;
            _heldGlowMask.frame = _heldGlow.bounds;
            _heldGlowMask.path = _heldPerimeter.path;
        }
        // A 54pt quiet circle grows into a 70pt transparent pressed bubble.
        // Set the REST pose only when not animating a touch or return spring.
        if (!_held && ![_heldEdge.layer animationForKey:@"sg.compact.lift"]) {
            _heldEdge.transform = CGAffineTransformMakeScale(quiet.size.width / expanded.size.width,
                                                              quiet.size.height / expanded.size.height);
        }
        [CATransaction commit];
    }
    // bounds and center, not frame: the glyph is turned while Create's menu is up.
    _glyph.bounds = (CGRect){CGPointZero, bounds.size};
    _glyph.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    if (_disc) {
        CGFloat size = MIN(round(_glyph.image.size.height * 4.0 / 3.0), bounds.size.height - 8);
        _disc.bounds = CGRectMake(0, 0, size, size);
        _disc.layer.cornerRadius = size / 2;
        _disc.center = _glyph.center;
    }
}

- (void)setCompactSizing:(BOOL)compact {
    if (_compactSizing == compact) return;
    _compactSizing = compact;
    [self setNeedsLayout];
}

- (void)setBottomSearchSizing:(BOOL)bottomSearch {
    if (_bottomSearchSizing == bottomSearch) return;
    _bottomSearchSizing = bottomSearch;
    [self setNeedsLayout];
}

- (void)setOutwardRefractionGuardOnLeft:(BOOL)left {
    if (_outwardGuardLeft != left) {
        _outwardGuardLeft = left;
        [self setNeedsLayout];
    }
    // Do not mask the entire moving circle: that would also remove its rim.
    // The glass core masks only its CABackdropLayer, leaving black dim and
    // both directional highlights untouched at the outer edge.
    [_heldEdge setBackdropOuterEdgeGuardLeft:left right:!left];
    if ([_pane isKindOfClass:SGLegacyGlassView.class])
        [(SGLegacyGlassView *)_pane setBackdropOuterEdgeGuardLeft:left right:!left];
    if (_restRimHost && _restRimHost.hidden == left) _restRimHost.hidden = !left;
}

- (void)setShown:(BOOL)shown {
    // Before the early return: holdGlyphOnly already counts as hidden, and a roll cut short leaves the rim part way.
    [self setRollRimProgress:shown ? 1 : 0];
    self.isAccessibilityElement = shown;   // VoiceOver reads a button whose parts are all clear
    if (_configured && _shown == shown) return;
    _configured = YES;
    _shown = shown;
    SGRShowGlass(_pane, shown && !_capsuleBacked);
    _film.alpha = shown && !_capsuleBacked ? 1 : 0;
    _glyph.alpha = shown ? 1 : 0;
    self.transform = shown ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.6, 0.6);
    self.userInteractionEnabled = shown;
    if (!shown) { [self setHeld:NO animated:NO]; [self setCreateOpen:NO]; }
}

- (void)setCapsuleGlassBacking:(BOOL)backed {
    if (_capsuleBacked == backed) return;
    _capsuleBacked = backed;
    SGRShowGlass(_pane, _shown && !backed);
    _film.alpha = _shown && !backed ? 1 : 0;
}

- (void)setRollRimProgress:(CGFloat)progress {
    if (_restRimHost && fabs(_restRimHost.opacity - progress) > 0.001) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _restRimHost.opacity = progress;
        [CATransaction commit];
    }
}

- (void)holdGlyphOnly:(CGFloat)alpha {
    _configured = YES;
    _shown = NO;
    self.isAccessibilityElement = NO;
    SGRShowGlass(_pane, NO);
    _film.alpha = 0;
    _glyph.alpha = alpha;
    self.transform = CGAffineTransformIdentity;
    self.userInteractionEnabled = NO;
    // endTracking may already have set _held=NO but left a release spring
    // presenting the raised glass. The full capsule now owns all backing.
    _held = NO;
    _trackingDelta = CGPointZero;
    if (_heldEdge) [self animateCompactPose:[self compactPoseForHeld:NO] visible:NO
                                      spring:SGGlassLiftOff animated:NO];
}

// Geometry is the same shared pose function as the full lens. The circle has
// its own touch target, but uses the SAME legacy lift/release spring constants.
- (CGAffineTransform)compactPoseForHeld:(BOOL)held {
    CGFloat restScale = _compactSizing ? 54.0 / 70.0 : 58.0 / 74.0;
    if (_bottomSearchSizing) restScale = kBottomSearchSide / (kBottomSearchSide + 16);
    if (!held || SGRReduceMotion())
        return SGRLegacyGlassPoseTransform(0, restScale, restScale);
    // Keep the small folded/compact controls on their existing horizontal pose.
    if (!_compactSizing) {
        CGFloat length = hypot(_trackingDelta.x, _trackingDelta.y);
        if (length < 0.001) return CGAffineTransformIdentity;
        CGFloat ux = _trackingDelta.x / length, uy = _trackingDelta.y / length;
        CGRect b = self.bounds;
        // Normalize to the actual edge along this ray. A touch starting near
        // an edge must still have at least half the diameter of travel.
        CGFloat tx = fabs(ux) > 0.001 ? ((ux > 0 ? CGRectGetMaxX(b) : CGRectGetMinX(b)) - _trackingStart.x) / ux : CGFLOAT_MAX;
        CGFloat ty = fabs(uy) > 0.001 ? ((uy > 0 ? CGRectGetMaxY(b) : CGRectGetMinY(b)) - _trackingStart.y) / uy : CGFLOAT_MAX;
        CGFloat travel = MAX(1, MAX(MIN(b.size.width, b.size.height) * 0.5, MIN(tx, ty)));
        CGFloat progress = MIN(1, length / travel);
        CGFloat along = 1.0 + 0.12 * progress, across = 1.0 - 0.084 * progress;
        CGFloat d = along - across;
        return CGAffineTransformMake(across + d * ux * ux, d * ux * uy,
                                     d * ux * uy, across + d * uy * uy,
                                     14 * progress * ux, 14 * progress * uy);
    }
    CGFloat dx = MAX(-14, MIN(14, _trackingDelta.x * 0.75));
    CGFloat stretch = MIN(0.12, fabs(dx) / 14 * 0.12);
    // Direction-dependent volume compensation: a travelling circle widens
    // along the swipe and slightly compresses across it, like the big lens.
    return SGRLegacyGlassPoseTransform(dx, 1.0 + stretch, 1.0 - stretch * 0.70);
}

- (void)animateCompactPose:(CGAffineTransform)pose visible:(BOOL)visible
                      spring:(SGSpring)spring animated:(BOOL)animated {
    CALayer *layer = _heldEdge.layer;
    CALayer *presented = layer.presentationLayer ?: layer;
    CATransform3D from = presented.transform;
    CGFloat alphaFrom = presented.opacity;
    [layer removeAnimationForKey:@"sg.compact.lift"];
    [layer removeAnimationForKey:@"sg.compact.opacity"];
    [UIView performWithoutAnimation:^{
        self->_heldEdge.transform = pose;
        self->_heldEdge.alpha = visible ? 1 : 0;
    }];
    if (!animated || SGRReduceMotion()) return;
    CASpringAnimation *move = [CASpringAnimation animationWithKeyPath:@"transform"];
    move.fromValue = [NSValue valueWithCATransform3D:from];
    move.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(pose)];
    move.mass = spring.mass;
    move.stiffness = spring.stiffness;
    move.damping = spring.damping;
    move.duration = move.settlingDuration;
    [layer addAnimation:move forKey:@"sg.compact.lift"];
    CASpringAnimation *fade = [CASpringAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(alphaFrom);
    fade.toValue = @(visible ? 1 : 0);
    fade.mass = spring.mass;
    fade.stiffness = spring.stiffness;
    fade.damping = spring.damping;
    fade.duration = move.duration;
    [layer addAnimation:fade forKey:@"sg.compact.opacity"];
}

- (void)applyCompactFingerPose {
    CALayer *layer = _heldEdge.layer;
    CGAffineTransform pose = [self compactPoseForHeld:_held];
    // Repeated coordinates (including the saturated ends) must not restart
    // the same spring. In expanded Split Tabs a new full settling spring on
    // every movement never catches up with the finger.
    if (CGAffineTransformEqualToTransform(_heldEdge.transform, pose)) return;
    CATransform3D from = (layer.presentationLayer ?: layer).transform;
    [UIView performWithoutAnimation:^{ self->_heldEdge.transform = pose; }];
    if (SGRReduceMotion()) {
        [layer removeAnimationForKey:@"sg.compact.lift"];
        return;
    }
    if (!_compactSizing) {
        // Keep the original lift/release and opacity springs. Only live
        // tracking uses a short presentation-to-target interpolation;
        // glass, rim and glyph hierarchy stay unchanged.
        CABasicAnimation *track = [CABasicAnimation animationWithKeyPath:@"transform"];
        track.fromValue = [NSValue valueWithCATransform3D:from];
        track.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(pose)];
        track.duration = 0.075;
        track.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [layer addAnimation:track forKey:@"sg.compact.lift"];
        return;
    }
    // Compact mode keeps the original spring; its opacity track is never
    // restarted by finger motion.
    CASpringAnimation *move = [CASpringAnimation animationWithKeyPath:@"transform"];
    move.fromValue = [NSValue valueWithCATransform3D:from];
    move.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(pose)];
    move.mass = SGGlassLiftOn.mass;
    move.stiffness = SGGlassLiftOn.stiffness;
    move.damping = SGGlassLiftOn.damping;
    move.duration = move.settlingDuration;
    [layer addAnimation:move forKey:@"sg.compact.lift"];
}

- (void)setHeld:(BOOL)held animated:(BOOL)animated {
    if (_held == held || !_heldEdge) return;
    _held = held;
    if (!held) _trackingDelta = CGPointZero;
    // The stationary dark pane is intentionally NEVER hidden. Pressing adds
    // a transparent moving lens over it, matching the full tab-bar substrate.
    [self animateCompactPose:[self compactPoseForHeld:held] visible:held
                     spring:held ? SGGlassLiftOn : SGGlassLiftOff animated:animated];
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL accepted = [super beginTrackingWithTouch:touch withEvent:event];
    if (accepted && _shown) {
        _trackingStart = [touch locationInView:self];
        _trackingDelta = CGPointZero;
        [self layoutIfNeeded];
        [self setHeld:YES animated:YES];
    }
    return accepted;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = [super continueTrackingWithTouch:touch withEvent:event];
    if (_held) {
        CGPoint finger = [touch locationInView:self];
        _trackingDelta = CGPointMake(finger.x - _trackingStart.x, finger.y - _trackingStart.y);
        [self applyCompactFingerPose];
    }
    return tracking;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self setHeld:NO animated:YES];
    [super endTrackingWithTouch:touch withEvent:event];
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [self setHeld:NO animated:YES];
    [super cancelTrackingWithEvent:event];
}

- (void)setCreateOpen:(BOOL)open {
    if (_open == open || (open && !_shown)) return;
    _open = open;
    if (!_disc) {
        _disc = [[UIView alloc] initWithFrame:CGRectZero];
        _disc.userInteractionEnabled = NO;
        _disc.backgroundColor = UIColor.whiteColor;
        _disc.alpha = 0;
        _disc.transform = CGAffineTransformMakeScale(0.4, 0.4);
        [self insertSubview:_disc belowSubview:_glyph];
    }
    [self setNeedsLayout];
    [self layoutIfNeeded];
    turnCreate(_disc, _glyph, open, nil);
}

- (void)tapped {
    if (!self.onTap || SGTapWaits(self.place, self.onTap, nil)) return;
    self.onTap();
}

@end

#pragma mark - reading Spotify's items

// The tab that stands on the round button of its own: the last one set apart. With nothing but split tabs the
// bar has one group and no tab is apart (Navbar.x), so then there is none.
// Only recognize the stock Search tab. Identifiers are preferred; localized
// titles are a fallback for builds that do not expose an identifier.
static UIView *searchSourceIn(NSArray<UIView *> *items) {
    for (UIView *item in items) if (SGRIsSearchTab(item)) return item;
    return nil;
}

static UIView *sourceForItem(SGRLegacyTabBar *bar, UITabBarItem *item) {
    if (!item) return nil;
    if (!bar.folded && item == bar.apartItem) return bar.apartSource;
    NSUInteger index = [bar.items indexOfObjectIdenticalTo:item];
    return index < bar.sources.count ? bar.sources[index] : nil;
}

static UITabBarItem *itemForSource(SGRLegacyTabBar *bar, UIView *source) {
    if (!source) return nil;
    if (!bar.folded && source == bar.apartSource) return bar.apartItem;
    NSUInteger index = [bar.sources indexOfObjectIdenticalTo:source];
    return index < bar.items.count ? bar.items[index] : nil;
}

static UIView *trailingSource(NSArray<UIView *> *items) {
    UIView *trail = nil;
    NSUInteger apartCount = 0;
    for (UIView *item in items) {
        if (!SGRTabIsApart(item)) continue;
        trail = item;
        apartCount++;
    }
    // Only the explicit Split Tabs assignment creates a permanent trailing
    // circle. Search presentation is independent (placeCompact) and still
    // creates its temporary field when the Search page is selected.
    if (apartCount >= items.count) return nil;
    return trail;
}

static BOOL isSearchIconView(UIView *live) {
    if (!live) return NO;
    Ivar ivar = class_getInstanceVariable(live.class, "icon");
    if (!ivar) return NO;
    const char *type = ivar_getTypeEncoding(ivar);
    if (type && type[0] == '@') {
        id icon = object_getIvar(live, ivar);
        id name = [icon respondsToSelector:@selector(name)] ? [icon name] : nil;
        return [name isKindOfClass:NSString.class] && [((NSString *)name).lowercaseString hasPrefix:@"search"];
    }
    ptrdiff_t heldOffset = ivar_getOffset(ivar);
    if (heldOffset < 0 || (size_t)heldOffset + sizeof(void *) > class_getInstanceSize(live.class)) return NO;
    void *shown = *(void **)((uint8_t *)(__bridge void *)live + heldOffset);
    Class wrapperClass = NSClassFromString(@"SPTEncoreIcon");
    if (!shown || !wrapperClass) return NO;
    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList(wrapperClass, &count);
    BOOL matched = NO;
    size_t instanceSize = class_getInstanceSize(wrapperClass);
    for (NSString *variant in @[@"search", @"searchActive"]) {
        SEL selector = NSSelectorFromString(variant);
        if (![wrapperClass respondsToSelector:selector]) continue;
        id wrapper = ((id (*)(id, SEL))objc_msgSend)(wrapperClass, selector);
        if (![wrapper isKindOfClass:wrapperClass]) continue;
        for (unsigned int i = 0; i < count && !matched; i++) {
            ptrdiff_t offset = ivar_getOffset(ivars[i]);
            if (offset < 0 || (size_t)offset + sizeof(void *) > instanceSize) continue;
            if (*(void **)((uint8_t *)(__bridge void *)wrapper + offset) == shown) matched = YES;
        }
        if (matched) break;
    }
    free(ivars);
    return matched;
}

BOOL SGRIsSearchTab(UIView *source) {
    if (!source || SGClassIs(source.class, @"SGRTabItemView")) return NO;
    static char kSearchTabKey;
    NSNumber *cached = objc_getAssociatedObject(source, &kSearchTabKey);
    if (cached) return cached.boolValue;
    UIView *icon = iconIn(source);
    BOOL found = isSearchIconView(icon)
        || [labelIn(source).text.lowercaseString isEqualToString:@"search"]
        || [source.accessibilityLabel.lowercaseString isEqualToString:@"search"];
    // Do not cache a miss until Spotify has populated the tab.
    if (found || (icon && labelIn(source).text.length))
        objc_setAssociatedObject(source, &kSearchTabKey, @(found), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return found;
}

static UIView *autoSplitTrailingSource(NSArray<UIView *> *items) {
    if (items.count < 2) return nil;
    for (UIView *item in [items reverseObjectEnumerator]) {
        if (SGRIsSearchTab(item)) return item;
    }
    return items.lastObject;
}

// Create pushes no screen, it only pops a menu open, so it is never the bar's real selected tab. The row's items are
// ElementContentView wrappers with CreateMenuTabBarItemView two levels down, so the subtree is searched.
static BOOL isCreateSource(UIView *source) {
    if (!source) return NO;
    __block BOOL found = NO;
    SGFirstView(source, ^BOOL(UIView *v) {
        found = SGClassNamed(v.class, @"CreateMenuTabBarItemView") || [v.accessibilityIdentifier isEqualToString:@"TabBar.Item.Create"];
        return found;
    });
    return found;
}

// The Spotify tab whose page is open (its label is white), never Create. Nil when that tab is hidden from the bar.
static UIView *activeStockSource(UIView *stockBar) {
    for (UIView *item in tabItems(stockBar)) {
        if (!isCreateSource(item) && isActive(item)) return item;
    }
    return nil;
}

// The tab whose page is on screen: one the user added while its page is up, else Spotify's. Nil when it is not on the bar.
static UIView *openTabSource(UIView *stockBar) {
    UIView *lit = SGRNavbarLitTab();
    return [tabItems(stockBar) containsObject:lit] ? lit : activeStockSource(stockBar);
}

// Whether the pill is somewhere on purpose: under a finger, on a tab just tapped or on Create while its menu is up.
static BOOL pillHeld(SGRLegacyTabBar *bar) {
    return bar.awaitingCreateClose || CACurrentMediaTime() < bar.handUntil;
}

// The tab the bar shows as open, or is about to.
static UIView *shownSource(SGRLegacyTabBar *bar, UIView *stockBar) {
    UIView *open = pillHeld(bar) ? nil : openTabSource(stockBar);
    return open ?: (bar.apartSelected ? bar.apartSource : sourceForItem(bar, bar.lastRealItem));
}

static void lightOpenTab(SGRLegacyTabBar *bar, UIView *stockBar) {
    if (pillHeld(bar)) return;
    UIView *open = openTabSource(stockBar);
    if (open ? open == bar.apartSource && !bar.folded : bar.apartSelected) {
        // With the apart tab open the capsule has no tab selected (no pill).
        bar.apartSelected = YES;
        if (bar.selectedItem) bar.selectedItem = nil;
        return;
    }
    UITabBarItem *item = open ? itemForSource(bar, open) : bar.lastRealItem;
    if (!item) return;
    bar.apartSelected = NO;
    if (bar.selectedItem != item) bar.selectedItem = item;
    bar.lastRealItem = item;
}

// A window-hosted Search dock can outlive a tab selection/layout pass.
static BOOL searchInputOwnsBar(UIView *stockBar) {
    if (!SGHidden(SGRKeyBottomSearch)) return NO;
    UIView *active = activeStockSource(stockBar);
    return SGRLocalSearchDockActive() || (SGRLegacySearchInputActive() && (!active || SGRIsSearchTab(active)));
}

// The outline and filled pictures of a tab, from Spotify's icon view, which draws only one. isActive is flipped,
// the other state drawn and isActive put back inside one runloop turn, so nothing reaches the screen.
// Prefer the existing offscreen Encore renderer to flipping the live icon.
// It asks the actual glyph for its active variant, so the filled image can
// exist before Spotify's first visible redraw. Only accept two distinct
// images: an unavailable active variant keeps the original fallback path.
static BOOL captureOffscreenGlyphs(UIView *source, UITabBarItem *item) {
    UIImage *outline = SGRNavbarSourceGlyph(source, NO);
    UIImage *filled = SGRNavbarSourceGlyph(source, YES);
    if (!outline || !filled || [UIImagePNGRepresentation(outline) isEqualToData:UIImagePNGRepresentation(filled)]) return NO;
    item.image = outline;
    item.selectedImage = filled;
    objc_setAssociatedObject(item, &kFilledLiveKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(item, &kOutlineLiveKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

static BOOL captureGlyphs(UIView *live, UITabBarItem *item) {
    if (![live respondsToSelector:@selector(isActive)] || ![live respondsToSelector:@selector(setIsActive:)]) return NO;
    SPTEncoreIconView *view = (SPTEncoreIconView *)live;
    CGSize size = live.bounds.size;
    BOOL was = [view isActive];
    [live layoutIfNeeded];
    [live.layer displayIfNeeded];
    UIImage *now = renderLayer(live.layer, size);
    [view setIsActive:!was];
    [view layoutIfNeeded];
    [live.layer displayIfNeeded];
    UIImage *other = renderLayer(live.layer, size);
    [view setIsActive:was];
    [view layoutIfNeeded];
    [live.layer displayIfNeeded];
    if (!now || !other || [UIImagePNGRepresentation(now) isEqualToData:UIImagePNGRepresentation(other)]) return NO;
    item.image = was ? other : now;
    item.selectedImage = was ? now : other;
    objc_setAssociatedObject(item, &kFilledLiveKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(item, &kOutlineLiveKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

// A tab of the mod's own gets a new icon view with each icon the user gives it (Navbar.x), and keeps its item.
static BOOL hasNewIcon(UIView *source, UIView *live, UITabBarItem *item) {
    return SGClassIs(source.class, @"SGRTabItemView") && live != objc_getAssociatedObject(item, &kLearnedFromKey);
}

// Both pictures of a tab. Create has no filled variant, so it takes each state's picture from the live view the
// first time it is seen in that state.
static void learnGlyphs(UIView *source, UITabBarItem *item) {
    UIView *live = iconIn(source);
    if (!live || live.bounds.size.width < 2) return;
    CGSize size = live.bounds.size;
    if (hasNewIcon(source, live, item)) {
        item.image = item.selectedImage = nil;
        objc_setAssociatedObject(item, &kGlyphsTakenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(item, &kFilledLiveKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(item, &kOutlineLiveKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(item, &kLearnedFromKey, live, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!item.image) item.image = renderLayer(live.layer, size);
    if (!item.selectedImage) item.selectedImage = renderLayer(live.layer, size);
    NSNumber *attempts = objc_getAssociatedObject(item, &kGlyphsTakenKey);
    static char kGlyphAttemptTime;
    BOOL complete = objc_getAssociatedObject(item, &kFilledLiveKey) && objc_getAssociatedObject(item, &kOutlineLiveKey);
    if (!complete && !isCreateSource(source) && attempts.unsignedIntegerValue < 4 &&
        [live respondsToSelector:@selector(setIsActive:)]) {
        CFTimeInterval now = CACurrentMediaTime();
        NSNumber *last = objc_getAssociatedObject(item, &kGlyphAttemptTime);
        if (!last || now - last.doubleValue >= 0.25) {
            objc_setAssociatedObject(item, &kGlyphAttemptTime, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(item, &kGlyphsTakenKey, @(attempts.unsignedIntegerValue + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!captureOffscreenGlyphs(source, item)) captureGlyphs(live, item);
        }
    }
    BOOL active = [live respondsToSelector:@selector(isActive)] ? [(SPTEncoreIconView *)live isActive] : isActive(source);
    const void *key = active ? &kFilledLiveKey : &kOutlineLiveKey;
    if (objc_getAssociatedObject(item, key)) return;
    UIImage *seen = renderLayer(live.layer, size);
    if (!seen) return;
    objc_setAssociatedObject(item, key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (active) item.selectedImage = seen; else item.image = seen;
}

static BOOL glyphNeedsRetry(UIView *source, UITabBarItem *item) {
    UIView *live = iconIn(source);
    return !item.image || !item.selectedImage || hasNewIcon(source, live, item) ||
        (!isCreateSource(source) && [live respondsToSelector:@selector(setIsActive:)] &&
         [objc_getAssociatedObject(item, &kGlyphsTakenKey) unsignedIntegerValue] < 4 &&
         (!objc_getAssociatedObject(item, &kFilledLiveKey) || !objc_getAssociatedObject(item, &kOutlineLiveKey)));
}

#pragma mark - taps

// A tap on the already selected tab bounces the normal and accent images in
// exactly the same coordinates. Never set an image layer's model opacity to
// zero: interrupted taps and UIKit relayout can otherwise strand it hidden.
// Render-server keyframes replace one another without completion callbacks or
// persistent view transforms, so rapid retaps cannot accumulate hidden state.
static NSArray<UIView *> *tabButtons(UITabBar *bar);
static void bumpIcon(UITabBar *bar, UITabBarItem *item) {
    if (!item || SGRReduceMotion()) return;
    NSUInteger index = [bar.items indexOfObject:item];
    NSArray<UIView *> *buttons = tabButtons(bar);
    UIView *button = index < buttons.count ? buttons[index] : nil;
    UIImageView *white = objc_getAssociatedObject(button, &kGlyphOverlayKey);
    UIImageView *accent = objc_getAssociatedObject(button, &kAccentIconKey);
    NSMutableArray<UIImageView *> *glyphs = [NSMutableArray arrayWithCapacity:2];
    if (white && white.superview && !white.hidden) [glyphs addObject:white];
    if (tintedTabs() && !sg_minimized && accent && accent.superview && !accent.hidden)
        [glyphs addObject:accent];
    if (!glyphs.count) {
        // First-layout fallback: the stock UIImageView is the only available
        // renderer until the legacy tab has constructed its two copies.
        SGForEachView(bar, ^(UIView *view) {
            if (glyphs.count || view.hidden || ![view isKindOfClass:UIImageView.class]) return;
            UIImage *image = ((UIImageView *)view).image;
            if (image && (image == item.image || image == item.selectedImage))
                [glyphs addObject:(UIImageView *)view];
        });
    }
    for (UIImageView *glyph in glyphs) {
        [glyph.layer removeAnimationForKey:@"sg.selected.bump"];
        CAKeyframeAnimation *bump = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        bump.values = @[@1.0, @1.12, @1.0];
        bump.keyTimes = @[@0, @0.40, @1];
        bump.calculationMode = kCAAnimationCubic;
        bump.duration = 0.26;
        [glyph.layer addAnimation:bump forKey:@"sg.selected.bump"];
    }
}

// The bar's UITabBarButtons, left to right, which is the order of its items.
static NSArray<UIView *> *tabButtons(UITabBar *bar) {
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *v in bar.subviews) {
        if (SGClassIs(v.class, @"UITabBarButton")) [buttons addObject:v];
    }
    [buttons sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return [@(a.frame.origin.x) compare:@(b.frame.origin.x)];
    }];
    return buttons;
}

// setItems: can leave a button behind for an item that is gone (a second, unplaced "Your Library" after the tab
// list was rebuilt twice during launch). Every live item owns one button, its "view", so any other is a leftover.
// Only acts once every item has its button, so a bar still being built is never stripped.
static void pruneStrayButtons(UITabBar *bar) {
    NSMutableSet<UIView *> *owned = [NSMutableSet set];
    for (UITabBarItem *item in bar.items) {
        id view = nil;
        @try {
            view = [item valueForKey:@"view"];
        } @catch (NSException *e) {
            return;
        }
        if ([view isKindOfClass:UIView.class]) [owned addObject:view];
    }
    if (!bar.items.count || owned.count != bar.items.count) return;
    for (UIView *v in tabButtons(bar)) {
        if (![owned containsObject:v]) [v removeFromSuperview];
    }
}

// Tabs in the accent paints only the *portion* of each icon/name within the lens.
// The actual tab buttons stay white; a masked duplicate supplies the accent.
static BOOL tintedTabs(void) {
    return SGFlag(SGRKeyTabAccent, NO);
}

static UIColor *openTabColor(void) {
    return tintedTabs() ? SGRAccent() : UIColor.whiteColor;
}

// The underlying glyphs stay white so the moving accent mask can reveal arbitrary
// fractions of a glyph as the lens crosses it, instead of switching whole icons.
static void applyTabColors(UITabBar *bar) {
    if (objc_getAssociatedObject(bar, &kTabColorKey)) return;
    objc_setAssociatedObject(bar, &kTabColorKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UITabBarAppearance *appearance = [UITabBarAppearance new];
    [appearance configureWithTransparentBackground];
    for (UITabBarItemAppearance *layout in @[appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance]) {
        layout.normal.iconColor = UIColor.whiteColor;
        layout.normal.titleTextAttributes = @{NSForegroundColorAttributeName: UIColor.whiteColor};
        layout.selected.iconColor = UIColor.whiteColor;
        layout.selected.titleTextAttributes = @{NSForegroundColorAttributeName: UIColor.whiteColor};
    }
    bar.standardAppearance = appearance;
    bar.scrollEdgeAppearance = appearance;
}

// `image` as a template, made once per image, for an overlay that takes the open tab's color: Spotify's glyphs are
// bitmaps rendered white (renderLayer), whose alpha is the glyph.
static UIImage *templateOf(UIImage *image) {
    UIImage *made = objc_getAssociatedObject(image, &kTemplateKey);
    if (!made) {
        made = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        objc_setAssociatedObject(image, &kTemplateKey, made, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return made;
}

// UITabBar does not repaint an icon between its outline and filled bitmaps when the selection changes on this bar,
// so each item's glyph is drawn by an image view of ours laid over UIKit's in the item's button (selectedImage on
// the selected item, image on the rest) and UIKit's is hidden. Run from layout and the selection setter.
static void paintGlyphs(UITabBar *bar) {
    NSArray<UITabBarItem *> *items = bar.items;
    NSArray<UIView *> *buttons = tabButtons(bar);
    if (!items.count || buttons.count != items.count) return;
    applyTabColors(bar);
    for (NSUInteger i = 0; i < items.count; i++) {
        UITabBarItem *item = items[i];
        UIView *button = buttons[i];
        UIImageView *overlay = objc_getAssociatedObject(button, &kGlyphOverlayKey);
        UIImageView *native = nil;
        for (UIView *v in button.subviews) {
            if (v != overlay && [v isKindOfClass:UIImageView.class] && v.bounds.size.width >= 2) { native = (UIImageView *)v; break; }
        }
        BOOL selected = item == bar.selectedItem;
        UIImage *want = (selected && item.selectedImage) ? item.selectedImage : item.image;
        // Accent OFF is still a white *selection*, not an instruction to
        // bypass the lens's SelectedContentView. Keep the plain bar's glyphs
        // outlined/dimmer and let the clipped copy draw every filled glyph
        // touched by the raised lens, even two neighbouring tabs at once.
        // Without this the hovered tab became filled in the normal bar while
        // its neighbour was filled only in the clipped copy.
        BOOL whiteLensAccent = SGUseLegacyGlass() && !tintedTabs() && !sg_minimized;
        if (whiteLensAccent && item.image) want = item.image;
        // Create is selected while its menu is up, but is no tab to open: turnCreate draws it then.
        BOOL create = [bar isKindOfClass:SGRLegacyTabBar.class] && i < ((SGRLegacyTabBar *)bar).sources.count
            && isCreateSource(((SGRLegacyTabBar *)bar).sources[i]);
        // Keep Create's current glyph while the menu rotates the plus. Replacing
        // selectedImage mid-spring would restart its animation.
        UIView *createDisc = create ? objc_getAssociatedObject(button, &kCreateDiscKey) : nil;
        BOOL createAnimating = create && (((SGRLegacyTabBar *)bar).awaitingCreateClose ||
             createDisc.layer.animationKeys.count > 0 ||
             [objc_getAssociatedObject(createDisc, &kCreateTargetKey) boolValue]);
        if (createAnimating && overlay.image) want = overlay.image;
        if (want && tintedTabs()) want = templateOf(want);
        if (!want || (!native && !overlay)) {
            overlay.hidden = YES;
            continue;
        }
        if (!overlay) {
            overlay = [UIImageView new];
            overlay.userInteractionEnabled = NO;
            overlay.contentMode = UIViewContentModeCenter;
            overlay.tintColor = UIColor.whiteColor;
            objc_setAssociatedObject(button, &kGlyphOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (overlay.superview != button) [button addSubview:overlay];
        // bounds + center, not frame: the overlay of Create is rotated while its menu is up, and assigning
        // a frame to a transformed view scrambles it.
        CGRect nativeFrame = native ? native.frame : overlay.frame;
        CGPoint nativeCenter = CGPointMake(CGRectGetMidX(nativeFrame), CGRectGetMidY(nativeFrame));
        if (native && !CGSizeEqualToSize(overlay.bounds.size, nativeFrame.size)) overlay.bounds = (CGRect){CGPointZero, nativeFrame.size};
        if (native && !createAnimating && !CGPointEqualToPoint(overlay.center, nativeCenter)) overlay.center = nativeCenter;
        if (overlay.image != want) overlay.image = want;
        // Color is applied by the clipped accent copy, not as a whole-item tint.
        UIColor *tint = UIColor.whiteColor;
        BOOL createOpen = createAnimating || (create && !CGAffineTransformIsIdentity(overlay.transform));
        if (!createOpen && ![overlay.tintColor isEqual:tint]) overlay.tintColor = tint;
        overlay.hidden = NO;
        // A dimmer white outline underneath makes the masked white filled
        // copy actually light up, rather than being indistinguishable from
        // the already-white normal icon. Restore full opacity when accent ON
        // or when the legacy glass mode is disabled.
        BOOL rollingGlyph = [bar isKindOfClass:SGRLegacyTabBar.class] &&
            ((SGRLegacyTabBar *)bar).rollGlyphItem == item;
        CGFloat glyphAlpha = rollingGlyph ? 0 : (whiteLensAccent ? 0.68 : 1.0);
        if (rollingGlyph) {
            [UIView performWithoutAnimation:^{ overlay.alpha = 0; }];
            [overlay.layer removeAnimationForKey:@"opacity"];
        } else if (!createAnimating && fabs(overlay.alpha - glyphAlpha) > 0.01) overlay.alpha = glyphAlpha;
        // UIKit doesn't reliably refresh the name during an in-place selection change.
        for (UIView *v in button.subviews) {
            if (![v isKindOfClass:UILabel.class]) continue;
            UILabel *name = (UILabel *)v;
            if (![name.textColor isEqual:tint]) name.textColor = tint;
        }
        // UIKit may install a second swappable image during an interrupted
        // selection transition. Only the overlay should draw its glyph.
        for (UIView *view in button.subviews)
            if (view != overlay && [view isKindOfClass:UIImageView.class]) view.hidden = YES;
    }
}

// The real UITabBar is the normal ContentView; this full second set is
// SelectedContentView. Both sets read the very same item glyphs, label metrics
// and button positions. No CALayer snapshots, and no static Create animation.
// One mask cuts the coloured set to the lens at rest and throughout playback.
static void syncLensAccent(SGRLegacyTabBar *bar, UIView *host, SGRLegacyLens *lens) {
    UIView *selected = objc_getAssociatedObject(host, &kAccentCopyKey);
    // Keep the lens's unscaled selected-content copy even with accent OFF.
    // Otherwise the 0.92x lens optics shrink the underlying white icon.
    if (sg_minimized || sg_searchMode || !lens || lens.hidden) {
        lens.tintOverlay = nil;
        lens.normalContent = nil;
        selected.hidden = YES;
        return;
    }
    if (!selected) {
        selected = [UIView new];
        selected.accessibilityIdentifier = @"Vitrine.LegacySelectedContentView";
        selected.userInteractionEnabled = NO;
        selected.accessibilityElementsHidden = YES;
        selected.backgroundColor = UIColor.clearColor;
        objc_setAssociatedObject(host, &kAccentCopyKey, selected, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (selected.superview != host) [host addSubview:selected];
    // The selected copy is the final sharp artwork. It must stay above BOTH
    // refraction layers even when UIKit asks for layout during an active drag;
    // putting it below the main 0.92x lens made glyphs shrink and go dark.
    if (host.subviews.lastObject != selected) [host bringSubviewToFront:selected];
    if (!CGRectEqualToRect(selected.frame, host.bounds)) selected.frame = host.bounds;
    selected.hidden = NO;
    // Keep the capsule mask outside the transparent artwork mesh. The
    // selected artwork is composited once, without a second backdrop pane.
    UIView *artwork = nil;
    for (UIView *child in selected.subviews)
        if ([child.accessibilityIdentifier isEqualToString:@"Vitrine.LegacySelectedArtwork"]) { artwork=child; break; }
    if (!artwork) {
        artwork = [UIView new];
        artwork.accessibilityIdentifier = @"Vitrine.LegacySelectedArtwork";
        artwork.userInteractionEnabled = NO;
        artwork.accessibilityElementsHidden = YES;
        artwork.backgroundColor = UIColor.clearColor;
        [selected addSubview:artwork];
    }
    if (!CGRectEqualToRect(artwork.frame, selected.bounds)) artwork.frame = selected.bounds;
    bar.selectedArtwork = artwork;
    NSArray<UIView *> *buttons = tabButtons(bar);
    if (buttons.count != bar.items.count) { lens.tintOverlay = nil; lens.normalContent = nil; selected.hidden = YES; return; }
    NSMutableSet<UIView *> *used = [NSMutableSet setWithCapacity:buttons.count * 2];
    UIColor *accent = openTabColor();
    for (NSUInteger i = 0; i < buttons.count; i++) {
        UIView *button = buttons[i];
        UIImageView *nativeIcon = objc_getAssociatedObject(button, &kGlyphOverlayKey);
        UITabBarItem *item = i < bar.items.count ? bar.items[i] : nil;
        UIImage *glyph = item.selectedImage ?: nativeIcon.image ?: item.image;
        BOOL createOpen = i < bar.sources.count && isCreateSource(bar.sources[i]) && bar.awaitingCreateClose;
        if (createOpen && nativeIcon.image) glyph = nativeIcon.image;
        if (glyph) {
            UIImageView *coloredIcon = objc_getAssociatedObject(button, &kAccentIconKey);
            if (!coloredIcon) {
                coloredIcon = [UIImageView new];
                coloredIcon.userInteractionEnabled = NO;
                coloredIcon.contentMode = UIViewContentModeCenter;
                objc_setAssociatedObject(button, &kAccentIconKey, coloredIcon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (coloredIcon.superview != artwork) [artwork addSubview:coloredIcon];
            UIImage *tintedImage = templateOf(glyph);
            if (coloredIcon.image != tintedImage) coloredIcon.image = tintedImage;
            coloredIcon.tintColor = accent;
            if (nativeIcon && nativeIcon.superview) {
                coloredIcon.bounds = nativeIcon.bounds;
                coloredIcon.center = [nativeIcon.superview convertPoint:nativeIcon.center toView:artwork];
                // Compensate the lens's 0.92x backdrop reduction so the active
            // glyph visibly grows with the pressed platter rather than
            // appearing unchanged. The regular white icons still use the
            // common host zoom, and there is only ONE green UIImageView.
            coloredIcon.transform = bar.heldGlyphCounterScale
                ? CGAffineTransformScale(nativeIcon.transform, 1.085, 1.085)
                : nativeIcon.transform;
                // UIKit can transiently fade the white source while the Create
            // menu is up. That must not fade the independently masked green
            // rendition of another tab being crossed by the lens.
            coloredIcon.alpha = createOpen ? 0 : 1;
            } else {
                coloredIcon.bounds = CGRectMake(0, 0, 24, 24);
                coloredIcon.center = [button convertPoint:CGPointMake(CGRectGetMidX(button.bounds), 20) toView:artwork];
                coloredIcon.transform = bar.heldGlyphCounterScale
                    ? CGAffineTransformMakeScale(1.085, 1.085)
                    : CGAffineTransformIdentity;
            }
            if (bar.rollGlyphItem == item) {
                [UIView performWithoutAnimation:^{ coloredIcon.alpha = 0; }];
                [coloredIcon.layer removeAnimationForKey:@"opacity"];
            } else {
                coloredIcon.alpha = createOpen ? 0 : 1;
            }
            coloredIcon.hidden = NO;
            [used addObject:coloredIcon];
        }
        // With Create open, turnCreate deliberately hides the white plus and
        // paints a green disc whose *alpha mask* cuts out the plus. The normal
        // bar is excluded from the lens by _normalCutout, so this disc must be
        // mirrored into SelectedContentView or Create becomes an empty hole.
        // Never substitute a rectangular white exception in the cutout.
        UIView *liveDisc = objc_getAssociatedObject(button, &kCreateDiscKey);
        UIView *accentDisc = objc_getAssociatedObject(button, &kAccentCreateDiscKey);
        BOOL showDisc = liveDisc && liveDisc.superview == button && liveDisc.alpha > 0.001;
        if (showDisc) {
            if (!accentDisc) {
                accentDisc = [UIView new];
                accentDisc.userInteractionEnabled = NO;
                accentDisc.accessibilityElementsHidden = YES;
                objc_setAssociatedObject(button, &kAccentCreateDiscKey, accentDisc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (accentDisc.superview != artwork) [artwork insertSubview:accentDisc atIndex:0];
            accentDisc.bounds = liveDisc.bounds;
            accentDisc.center = [liveDisc.superview convertPoint:liveDisc.center toView:artwork];
            accentDisc.transform = liveDisc.transform;
            accentDisc.layer.cornerRadius = liveDisc.layer.cornerRadius;
            accentDisc.backgroundColor = liveDisc.backgroundColor;
            accentDisc.alpha = liveDisc.alpha;
            accentDisc.hidden = NO;
            UIImage *discImage = nativeIcon.image ?: item.image;
            UIImage *lastDiscImage = objc_getAssociatedObject(accentDisc, &kAccentDiscImageKey);
            if (discImage != lastDiscImage || !accentDisc.layer.mask ||
                fabs(accentDisc.layer.mask.bounds.size.width - liveDisc.bounds.size.width) > 0.1) {
                accentDisc.layer.mask = discHole(discImage, liveDisc.bounds.size.width);
                objc_setAssociatedObject(accentDisc, &kAccentDiscImageKey, discImage, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else if (accentDisc) {
            accentDisc.hidden = YES;
        }
        UILabel *nativeTitle = nil;
        for (UIView *view in button.subviews) {
            if ([view isKindOfClass:UILabel.class] && !view.hidden && view.bounds.size.width > 1 && ((UILabel *)view).text.length) {
                nativeTitle = (UILabel *)view;
                break;
            }
        }
        if (nativeTitle) {
            UILabel *coloredTitle = objc_getAssociatedObject(button, &kAccentNameKey);
            if (!coloredTitle) {
                coloredTitle = [UILabel new];
                coloredTitle.userInteractionEnabled = NO;
                coloredTitle.backgroundColor = UIColor.clearColor;
                objc_setAssociatedObject(button, &kAccentNameKey, coloredTitle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (coloredTitle.superview != artwork) [artwork addSubview:coloredTitle];
            coloredTitle.text = nativeTitle.text;
            coloredTitle.font = nativeTitle.font;
            coloredTitle.textColor = accent;
            coloredTitle.textAlignment = nativeTitle.textAlignment;
            coloredTitle.numberOfLines = nativeTitle.numberOfLines;
            coloredTitle.bounds = nativeTitle.bounds;
            coloredTitle.center = [nativeTitle.superview convertPoint:nativeTitle.center toView:artwork];
            coloredTitle.alpha = nativeTitle.alpha;
            coloredTitle.hidden = NO;
            [used addObject:coloredTitle];
        }
    }
    for (UIView *view in [artwork.subviews copy]) {
        if (([view isKindOfClass:UIImageView.class] || [view isKindOfClass:UILabel.class]) &&
            ![used containsObject:view]) [view removeFromSuperview];
    }
    // The normal bar remains wholly cut out within the bubble, including
    // Create. Its live icon transform is mirrored above, not restored as a
    // white rectangular exception that spills into the next tab.
    lens.normalContent = bar;
    lens.tintOverlay = selected;
}

// Spotify's own Create item turns its plus onto a white disc while the menu is open (turnCreate). That runs on the
// hidden stock view, so the glass bar does the same on its own Create button.
static const CGFloat kNativeIconY = 8, kNativeTitleY = 35;
static BOOL nativeTabLayout(UITabBar *bar);
static void setCreateOpen(SGRLegacyTabBar *bar, BOOL open) {
    // Create on the apart tab's own button: that button does it, and the capsule has no Create.
    if (bar.apartSource && isCreateSource(bar.apartSource) && (!bar.folded || sg_minimized)) {
        UIView *stock = bar.stockBar;
        UIView *barHost = stock ? objc_getAssociatedObject(stock, &kHostKey) : nil;
        SGRLegacyCircle *trail = barHost ? objc_getAssociatedObject(barHost, &kTrailKey) : nil;
        [trail setCreateOpen:open];
        return;
    }
    NSUInteger index = NSNotFound;
    for (NSUInteger i = 0; i < bar.sources.count; i++) {
        if (isCreateSource(bar.sources[i])) { index = i; break; }
    }
    if (index == NSNotFound || index >= bar.items.count) return;
    NSArray<UIView *> *buttons = tabButtons(bar);
    if (buttons.count != bar.items.count) return;
    UIView *button = buttons[index];
    UIImageView *overlay = objc_getAssociatedObject(button, &kGlyphOverlayKey);
    if (!overlay) return;
    UIView *disc = objc_getAssociatedObject(button, &kCreateDiscKey);
    if (!disc) {
        disc = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
        disc.userInteractionEnabled = NO;
        disc.backgroundColor = UIColor.whiteColor;
        disc.layer.cornerRadius = 20;
        disc.alpha = 0;
        objc_setAssociatedObject(button, &kCreateDiscKey, disc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (disc.superview != button) [button insertSubview:disc belowSubview:overlay];
    // Sized from the icon it sits behind (a third bigger), so it stays inside the pill with or without labels.
    CGFloat discSize = round(overlay.bounds.size.height * 4.0 / 3.0);
    if (fabs(disc.bounds.size.width - discSize) > 0.5) {
        disc.bounds = CGRectMake(0, 0, discSize, discSize);
        disc.layer.cornerRadius = discSize / 2;
    }
    // A closed disc can follow layout changes before the next opening spring.
    if (![objc_getAssociatedObject(disc, &kCreateTargetKey) boolValue] && !disc.layer.animationKeys.count)
        disc.center = overlay.center;
    // Join the label and vertical movement to the existing rotation/scale
    // spring. Repeated layouts no longer start a second layout animation.
    turnCreate(disc, overlay, open, ^{
        BOOL hidden = SGHidden(SGRKeyNavbarHideLabels) || open;
        CGFloat y = hidden ? CGRectGetMidY(button.bounds) : kNativeIconY + 12;
        if (nativeTabLayout(bar)) overlay.center = CGPointMake(CGRectGetMidX(button.bounds), y);
        disc.center = overlay.center;
        for (UIView *sub in button.subviews)
            if ([sub isKindOfClass:UILabel.class]) sub.alpha = hidden ? 0 : 1;
    });
}

#pragma mark - the system bar

static void setBarPressed(SGRLegacyTabBar *bar, BOOL pressed) {
    UIView *host = bar.stockBar ? objc_getAssociatedObject(bar.stockBar, &kHostKey) : nil;
    if (!host) return;
    pressed &= SGUseLegacyGlass() && !SGRReduceMotion() && !sg_minimized;
    if (bar.heldGlyphCounterScale != pressed) {
        bar.heldGlyphCounterScale = pressed;
        // UIKit may rebuild the accent copy while the finger is down. The
        // same scaling is also applied in syncLensAccent on every layout.
        SGRLegacyLens *lens = objc_getAssociatedObject(host, &kSelPillKey);
        syncLensAccent(bar, host, lens);
    }
    const void *keys[] = { &kNavGlassKey, &kNavTintKey };
    for (NSUInteger i = 0; i < 2; i++) {
        UIView *surface = objc_getAssociatedObject(host, keys[i]);
        if (!surface) continue;
        [surface.layer removeAnimationForKey:@"vitrine.legacyTabPress"];
        if (!CATransform3DIsIdentity(surface.layer.transform)) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            surface.layer.transform = CATransform3DIdentity;
            [CATransaction commit];
        }
    }
    [host.layer removeAnimationForKey:@"vitrine.legacyTabPress"];
    if (!CATransform3DIsIdentity(host.layer.sublayerTransform)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        host.layer.sublayerTransform = CATransform3DIdentity;
        [CATransaction commit];
    }
}

// Measured iOS 26: four 100.333pt visual slots, overlapping by 16.444pt,
// with centers 83.889pt apart. This is visual layout only; the existing
// nearest-center drag recognizer remains authoritative for hit testing.
static CGFloat nativeSlotWidth(UITabBar *bar) {
    if (((SGRLegacyTabBar *)bar).pinnedSearch && bar.items.count == 3)
        return SGRTabPinnedThreeSlotWidth(bar.bounds.size.width);
    return SGRTabNativeSlotWidth(bar.bounds.size.width, bar.items.count);
}
static CGFloat nativeSlotCenter(UITabBar *bar, NSUInteger index) {
    if (((SGRLegacyTabBar *)bar).pinnedSearch && bar.items.count == 3)
        return SGRTabPinnedThreeSlotCenter(bar.bounds.size.width, index);
    return SGRTabNativeSlotCenter(bar.bounds.size.width, bar.items.count, index);
}
static BOOL nativeTabLayout(UITabBar *bar) {
    return nativeSlotWidth(bar) > 0;
}

static CGFloat restPillWidth(UITabBar *bar) {
    CGFloat native = nativeSlotWidth(bar);
    return native > 0 ? native : SGRTabAdaptivePillWidth(bar.bounds.size.width, bar.items.count);
}

static void alignTabContent(UITabBar *bar) {
    NSArray<UIView *> *buttons = tabButtons(bar);
    if (buttons.count != bar.items.count) return;
    BOOL native = nativeTabLayout(bar);
    CGFloat slotWidth = nativeSlotWidth(bar);
    for (NSUInteger i = 0; i < buttons.count; i++) {
        UIView *button = buttons[i];
        CGRect frame = button.frame;
        if (native) {
            CGFloat center = nativeSlotCenter(bar, i);
            frame = CGRectMake(center - slotWidth / 2, 4, slotWidth, kNavButtonHeight);
        }
        else frame.size.height = MIN(frame.size.height, kNavButtonHeight);
        if (!CGRectEqualToRect(button.frame, frame)) {
            button.frame = frame;
            [button layoutIfNeeded];
        }
        SGRLegacyTabBar *legacy = (SGRLegacyTabBar *)bar;
        BOOL create = i < legacy.sources.count && isCreateSource(legacy.sources[i]);
        UIView *disc = create ? objc_getAssociatedObject(button, &kCreateDiscKey) : nil;
        BOOL createOpen = create && [objc_getAssociatedObject(disc, &kCreateTargetKey) boolValue];
        BOOL hideLabels = SGHidden(SGRKeyNavbarHideLabels) || createOpen;
        UIImageView *icon = objc_getAssociatedObject(button, &kGlyphOverlayKey);
        if (icon && !icon.hidden && native) {
            icon.bounds = CGRectMake(0, 0, 24, 24);
            CGFloat y = hideLabels ? CGRectGetMidY(button.bounds) : kNativeIconY + 12;
            CGPoint center = CGPointMake(CGRectGetMidX(button.bounds), y);
            if (!CGPointEqualToPoint(icon.center, center)) icon.center = center;
            if (disc && !CGPointEqualToPoint(disc.center, center)) disc.center = center;
        }
        for (UIView *sub in button.subviews) {
            if (![sub isKindOfClass:UILabel.class]) continue;
            UILabel *title = (UILabel *)sub;
            if (create && title.alpha != (hideLabels ? 0 : 1)) title.alpha = hideLabels ? 0 : 1;
            if (!native || title.bounds.size.height < 1) continue;
            title.center = CGPointMake(slotWidth / 2, kNativeTitleY + title.bounds.size.height / 2);
        }
    }
}

@implementation SGRLegacyTabBar

- (void)layoutSubviews {
    [super layoutSubviews];
    pruneStrayButtons(self);
    paintGlyphs(self);
    alignTabContent(self);
    if (self.rebuildingItems) return; // final host geometry is not established yet
    // UIKit may move buttons and their images in a later layout pass after syncBar.
    // Rebuild the *entire* accent copy from the actual white glyphs (not only the
    // selected tab) so Home, Search, Library and Create are treated equally.
    UIView *host = self.stockBar ? objc_getAssociatedObject(self.stockBar, &kHostKey) : nil;
    if (host && !self.hidden) syncLensAccent(self, host, [self lens]);
    // The pill can be placed before UIKit has put the buttons where they end up, so every pass re-checks it.
    SGRLegacyLens *pill = [self lens];
    CGFloat centerX = pill && !pill.hidden ? [self renderedCenterXForItem:self.selectedItem] : NAN;
    CGRect rest = pill.restFrame;
    if (!isnan(centerX) && rest.size.width > 0) {
        CGFloat width = restPillWidth(self);
        if (width <= 0) return;
        CGFloat wantX = self.frame.origin.x + centerX - width / 2;
        BOOL resized = fabs(rest.size.width - width) > 0.5;
        if (fabs(rest.origin.x - wantX) > 0.5 || resized) {
            rest.origin.x = wantX;
            rest.size.width = width;
            [pill setRestFrame:rest animated:!resized];
        }
    }
}

// The centers of the first and the last tab in the host's coordinates: how far the bubble may run under a finger.
- (void)trackBoundsMin:(CGFloat *)minCenter max:(CGFloat *)maxCenter {
    CGFloat a = [self renderedCenterXForItem:self.items.firstObject];
    CGFloat b = [self renderedCenterXForItem:self.items.lastObject];
    CGFloat x = self.frame.origin.x;
    *minCenter = isnan(a) ? -CGFLOAT_MAX : x + a;
    *maxCenter = isnan(b) ? CGFLOAT_MAX : x + b;
}

- (SGRLegacyLens *)lens {
    UIView *stock = self.stockBar;
    UIView *host = stock ? objc_getAssociatedObject(stock, &kHostKey) : nil;
    return host ? objc_getAssociatedObject(host, &kSelPillKey) : nil;
}

- (void)setSelectedItem:(UITabBarItem *)item {
    // UIKit throws when a deferred tap supplies an item from a replaced list.
    if (item && ![self.items containsObject:item]) return;
    if (item) self.apartSelected = NO;
    [super setSelectedItem:item];
    paintGlyphs(self);
}

- (void)rememberOpenTab {
    UIView *stockBar = self.stockBar;
    self.sourceBeforeCreate = stockBar ? activeStockSource(stockBar) : nil;
    self.labelBeforeCreate = labelIn(self.sourceBeforeCreate).text;
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    NSUInteger index = item ? [self.items indexOfObject:item] : NSNotFound;
    if (index == NSNotFound || index >= self.sources.count) return;
    UIView *source = self.sources[index];
    // The finger lifting after a hold: the drag has picked that tab. Never a first tap of two: by the end of that wait
    // Home would be tapped under Mod Settings.
    if (self.holding) {
        [self showOpenTab];
        return;
    }
    __weak typeof(self) weakSelf = self;
    // Past the wait for a second tap, which ends in openItem: or in the action.
    [self holdPillFor:0.3 + kLabelRepaint];
    if (SGTapWaits(SGBarTabID(source), ^{ [weakSelf openItem:item]; }, ^{ [weakSelf holdPillFor:kLabelRepaint]; })) return;
    [self openItem:item];
}

// The pill stays where it is for that long, then goes to the open tab.
- (void)holdPillFor:(CFTimeInterval)seconds {
    CFTimeInterval until = self.handUntil = CACurrentMediaTime() + seconds;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // Another touch or tap since then has a wait of its own.
        if (weakSelf.handUntil == until) [weakSelf showOpenTab];
    });
}

// The pill on the open tab now.
- (void)showOpenTab {
    self.handUntil = 0;
    UIView *stockBar = self.stockBar;
    if (stockBar) syncBar(stockBar);
}

- (void)openItem:(UITabBarItem *)item {
    NSUInteger index = item ? [self.items indexOfObject:item] : NSNotFound;
    if (index == NSNotFound || index >= self.sources.count) return;
    UIView *source = self.sources[index];
    if (isCreateSource(source)) {
        // The pill sits on Create while the menu is up and goes back to the open tab once it is gone.
        UIView *stockBar = self.stockBar;
        [self rememberOpenTab];
        self.createEpoch++;
        forwardTap(source);
        self.selectedItem = item;
        // The apart tab stays the open one while Create's menu is up over it. The finger on Create cleared that.
        self.apartSelected = stockBar && self.apartSource && !self.folded && openTabSource(stockBar) == self.apartSource;
        setCreateOpen(self, YES);
        if (stockBar) {
            followCreateClose(stockBar);
            syncBar(stockBar);
        }
        // UIKit can still snap selectedItem back on the next runloop turn, so assert it once more.
        __weak typeof(self) weakSelf = self;
        __weak UIView *weakStock = stockBar;
        NSUInteger requestEpoch = self.createEpoch;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            UIView *stock = weakStock;
            if (!strongSelf || !stock || !strongSelf.awaitingCreateClose || strongSelf.createEpoch != requestEpoch) return;
            if ([strongSelf.items containsObject:item] && strongSelf.selectedItem != item) {
                strongSelf.selectedItem = item;
                syncBar(stock);
            }
        });
        return;
    }
    if (SGHidden(SGRKeyBottomSearch)) {
        self.apartSelected = NO;
        if (!SGRIsSearchTab(source)) self.lastNonSearchSource = source;
    }
    self.lastRealItem = item;
    if (isHome(source, self.stockBar)) SGRHomeLegacyResetFilterSelection();
    // A tap Spotify did not take, or a link that opened no page, gives the pill back.
    [self holdPillFor:kLabelRepaint];
    UIView *was = SGRNavbarLitTab();
    SGRNavbarForgetTap();
    SGRNavbarPassTap(source, self.stockBar, was);
}

// The apart tab's round button tapped, as the capsule's own tap would be: Create pops its menu, any other tab is
// opened and the capsule gives up its selection.
- (void)tapApart {
    UIView *source = self.apartSource;
    UIView *stockBar = self.stockBar;
    if (!source) return;
    if (isCreateSource(source)) {
        [self rememberOpenTab];
        self.createEpoch++;
        forwardTap(source);
        setCreateOpen(self, YES);
        if (stockBar) followCreateClose(stockBar);
        return;
    }
    self.apartSelected = YES;
    if (SGHidden(SGRKeyBottomSearch) && !SGRIsSearchTab(source)) self.lastNonSearchSource = source;
    self.selectedItem = nil;
    if (isHome(source, stockBar)) SGRHomeLegacyResetFilterSelection();
    [self holdPillFor:kLabelRepaint];
    UIView *was = SGRNavbarLitTab();
    SGRNavbarForgetTap();
    SGRNavbarPassTap(source, stockBar, was);
    if (stockBar) syncBar(stockBar);
}

// UIKit's item views are private: the item under a touch is the one whose title label or glyph is nearest.
- (UITabBarItem *)itemAt:(CGPoint)point {
    // The Create button can have no image matching the item's cached glyph while
    // Spotify rotates its plus. Use the rendered button slots, not text or icon
    // identity, so Create still participates in highlighting and dragging.
    NSArray<UIView *> *buttons = tabButtons(self);
    if (buttons.count == self.items.count && buttons.count) {
        NSUInteger bestIndex = 0;
        CGFloat best = CGFLOAT_MAX;
        for (NSUInteger i = 0; i < buttons.count; i++) {
            CGFloat distance = fabs(CGRectGetMidX(buttons[i].frame) - point.x);
            if (distance < best) { best = distance; bestIndex = i; }
        }
        return self.items[bestIndex];
    }
    __block UITabBarItem *nearest = nil;
    __block CGFloat best = CGFLOAT_MAX;
    SGForEachView(self, ^(UIView *v) {
        BOOL label = [v isKindOfClass:UILabel.class], glyph = [v isKindOfClass:UIImageView.class];
        if ((!label && !glyph) || v.bounds.size.width < 1) return;
        CGFloat distance = fabs([v convertPoint:CGPointMake(CGRectGetMidX(v.bounds), 0) toView:self].x - point.x);
        if (distance >= best) return;
        for (UITabBarItem *item in self.items) {
            UIImage *image = glyph ? ((UIImageView *)v).image : nil;
            if (label ? ![((UILabel *)v).text isEqualToString:item.title] : !image || (image != item.image && image != item.selectedImage)) continue;
            best = distance;
            nearest = item;
            break;
        }
    });
    return nearest;
}

// The item's on-screen x-center, read from its rendered button (or icon and label), since UIKit's layout does not
// match a width/spacing formula. NAN when the item's views are not in the hierarchy yet.
- (CGFloat)renderedCenterXForItem:(UITabBarItem *)item {
    if (!item) return NAN;
    NSUInteger index = [self.items indexOfObject:item];
    if (index != NSNotFound && nativeTabLayout(self))
        return nativeSlotCenter(self, index);
    NSArray<UIView *> *buttons = tabButtons(self);
    if (index != NSNotFound && buttons.count == self.items.count && buttons.count) {
        if (buttons[index].bounds.size.width > 1) return CGRectGetMidX(buttons[index].frame);
    }
    __block CGRect unionFrame = CGRectNull;
    SGForEachView(self, ^(UIView *v) {
        BOOL label = [v isKindOfClass:UILabel.class], glyph = [v isKindOfClass:UIImageView.class];
        if ((!label && !glyph) || v.bounds.size.width < 1) return;
        if (glyph) {
            UIImage *image = ((UIImageView *)v).image;
            if (!image || (image != item.image && image != item.selectedImage)) return;
        } else if (!item.title.length || ![((UILabel *)v).text isEqualToString:item.title]) {
            return;
        }
        CGRect frame = [v convertRect:v.bounds toView:self];
        unionFrame = CGRectIsNull(unionFrame) ? frame : CGRectUnion(unionFrame, frame);
    });
    return CGRectIsNull(unionFrame) ? NAN : CGRectGetMidX(unionFrame);
}

- (UIView *)sourceHeld:(UIGestureRecognizer *)hold {
    UITabBarItem *hit = [self itemAt:[hold locationInView:self]];
    NSUInteger index = hit ? [self.items indexOfObject:hit] : NSNotFound;
    return index < self.sources.count ? self.sources[index] : nil;
}

// UIView asks itself this for its own recognizers too, so only the hold is answered here.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (recognizer != self.hold) return [super gestureRecognizerShouldBegin:recognizer];
    UIView *source = [self sourceHeld:recognizer];
    return isHome(source, self.stockBar) || SGTapActionOf(SGBarTabID(source), SGTapHold);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (void)held:(UILongPressGestureRecognizer *)hold {
    if (hold.state == UIGestureRecognizerStateBegan) {
        self.holding = YES;
        UIView *source = [self sourceHeld:hold];
        if (isHome(source, self.stockBar)) SGOpenModSettings(self);
        else SGTapHeld(SGBarTabID(source));
    } else if (hold.state != UIGestureRecognizerStateChanged) {
        // The bar may still pick Home as the finger lifts, after this.
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            weakSelf.holding = NO;
        });
    }
}

static const CGFloat kLetGoOutside = 44;

// The lens provides its anchored (not raw-finger) horizontal target.
// The selection is the nearest tab at every touch update; release switches Spotify's content like a plain tap.
- (void)dragged:(SGRLegacyTabDragRecognizer *)g {
    UIView *stockBar = self.stockBar;
    SGRLegacyLens *lens = [self lens];
    CGFloat fingerX = self.frame.origin.x + g.currentLocation.x;
    CGPoint selectedPoint = g.currentLocation;
    if (g.state != UIGestureRecognizerStateBegan && lens.touching) {
        selectedPoint.x = [lens trackingCenterForFingerX:fingerX] - self.frame.origin.x;
    }
    UITabBarItem *item = [self itemAt:selectedPoint];
    NSUInteger itemIndex = item ? [self.items indexOfObject:item] : NSNotFound;
    BOOL itemIsCreate = itemIndex != NSNotFound && itemIndex < self.sources.count && isCreateSource(self.sources[itemIndex]);

    if (g.state == UIGestureRecognizerStateBegan) {
        self.gestureStartItem = self.selectedItem;
        self.handUntil = INFINITY;
        setBarPressed(self, YES);
    }

    if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) {
        // syncBar here, or the pill only moves on some later Spotify event.
        if (item && item != self.selectedItem) {
            // Hovering Create moves the pill there; its menu still opens only on release.
            self.selectedItem = item;
            if (stockBar) syncBar(stockBar);
        }
        // The bubble follows the finger from the first frame, over whatever tab it is on.
        CGFloat hostX = fingerX;
        if (g.state == UIGestureRecognizerStateBegan) {
            CGFloat lo, hi;
            [self trackBoundsMin:&lo max:&hi];
            [lens beginTouchAtX:hostX minCenter:lo maxCenter:hi];
        } else {
            [lens moveTouchToX:hostX];
        }
    } else if (g.state == UIGestureRecognizerStateEnded && CGRectContainsPoint(CGRectInset(self.bounds, -kLetGoOutside, -kLetGoOutside), g.currentLocation)) {
        setBarPressed(self, NO);
        [self holdPillFor:kLabelRepaint];
        // Create is selected before the bubble is let go, so it settles on Create and not back on the open tab.
        if (itemIsCreate && !self.apartSelected) {
            self.selectedItem = item;
            if (stockBar) syncBar(stockBar);
        }
        // Let go first, so the bubble's run is on screen before the tab starts loading.
        [[self lens] endTouch];
        [[self lens] flush];
        if (item) {
            if (!itemIsCreate && item != self.selectedItem) {
                self.selectedItem = item;
                if (stockBar) syncBar(stockBar);
            }
            [self tabBar:self didSelectItem:item];
            if (item == self.gestureStartItem) bumpIcon(self, item);
        } else {
            [self showOpenTab];
        }
        self.gestureStartItem = nil;
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        // Let go well away from the bar changes nothing, as with a button.
        setBarPressed(self, NO);
        [[self lens] cancelTouch];
        [self showOpenTab];
        self.gestureStartItem = nil;
    }
}

@end

// The system bar's view in Spotify's bar. UIKit sizes the bar by the safe area of the view it stands in, and the
// room made under Spotify's bar is not the phone's, so this hands the bar the safe area without the room.
@interface SGRLegacyTabBarHost : UIView
@end

@implementation SGRLegacyTabBarHost
- (UIEdgeInsets)safeAreaInsets {
    UIEdgeInsets insets = [super safeAreaInsets];
    // The host stands kNavGlassBottomMargin above the real safe area, which UITabBar would read as extra
    // home-indicator padding and push the icons off-centre, so it is cancelled out.
    insets.bottom = MAX(0, insets.bottom - SGRTabBarRoom() - kNavGlassBottomMargin);
    return insets;
}

// Minimized, the host still spans the screen, and its bare part between the circles is where the now playing
// card stands: a touch there goes on to the card instead of stopping here.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return (sg_minimized || sg_searchMode) && hit == self ? nil : hit;
}
@end

#pragma mark - room for the glass bar

// The room itself is TabBarRoom.m's, shared with TabBar.x.
static void makeRoom(UIViewController *container) {
    UIView *stockBar = sg_stockBar;
    SGRMakeTabBarRoom(container, stockBar, stockBar ? objc_getAssociatedObject(stockBar, &kBarKey) : nil);
}

// Create's menu closing is not announced (it pushes nothing), so it is polled for: the menu itself, or anything
// presented over the container, so one changed id does not stop it from ever firing. The presentation is asked first,
// as it costs nothing.
static BOOL createMenuIsUp(UIView *stockBar) {
    return containerOf(stockBar).presentedViewController != nil || SGRCreateMenuUp(stockBar);
}

// Once the menu is gone the pill goes to the open tab, which may be another one now. Looked at twice, since Spotify
// repaints its labels late.
static void settleAfterCreate(UIView *stockBar) {
    SGRLegacyTabBar *bar = objc_getAssociatedObject(stockBar, &kBarKey);
    if (!bar) return;
    setCreateOpen(bar, NO);
    UIView *open = activeStockSource(stockBar);
    // The same tab is the same by its view or by its name; only another one means the menu navigated.
    BOOL sameTab = open == bar.sourceBeforeCreate || (open && bar.labelBeforeCreate.length && [labelIn(open).text isEqualToString:bar.labelBeforeCreate]);
    if (open && !sameTab) {
        // The menu took Spotify to another tab: that brings the full bar back, as any other tab does.
        SGRSetTabBarMinimized(NO, YES);
        syncBarExternalChange(stockBar);
        return;
    }
    syncBar(stockBar);
    // Spotify shows the now playing bar again as the menu goes, in its place above the tab bar: the minimized
    // bar stays minimized, so the card goes back between the circles at once.
    if (sg_minimized) {
        UIView *host = objc_getAssociatedObject(stockBar, &kHostKey);
        [UIView performWithoutAnimation:^{
            [host layoutIfNeeded];
            SGRNowPlayingBarFollowTabBar();
        }];
    }
}

// Polled every 0.08 s. `seen`: the menu has been up at least once; before that it is given 10 looks to appear, and
// once seen it is watched for 560 (~45 s) at most.
static void pollCreateClose(UIView *stockBar, NSUInteger attempt, BOOL seen, NSUInteger epoch) {
    __weak UIView *weakStock = stockBar;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *stock = weakStock;
        SGRLegacyTabBar *bar = stock ? objc_getAssociatedObject(stock, &kBarKey) : nil;
        if (!bar || !bar.awaitingCreateClose || bar.createEpoch != epoch) return;
        BOOL up = createMenuIsUp(stock);
        if (up ? attempt < 560 : (!seen && attempt < 10)) {
            pollCreateClose(stock, attempt + 1, seen || up, epoch);
            return;
        }
        bar.awaitingCreateClose = NO;
        NSUInteger closeEpoch = bar.createEpoch;
        settleAfterCreate(stock);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *again = weakStock;
            SGRLegacyTabBar *current = again ? objc_getAssociatedObject(again, &kBarKey) : nil;
            if (current && current.createEpoch == closeEpoch && !current.awaitingCreateClose && !createMenuIsUp(again))
                settleAfterCreate(again);
        });
    });
}

static void followCreateClose(UIView *stockBar) {
    SGRLegacyTabBar *bar = objc_getAssociatedObject(stockBar, &kBarKey);
    if (!bar) return;
    // A new Create request supersedes any earlier menu poll, even when an
    // earlier close is still settling or the menu has not appeared yet.
    bar.awaitingCreateClose = YES;
    pollCreateClose(stockBar, 0, NO, bar.createEpoch);
}

#pragma mark - compact

// A page scrolled down minimizes the bar (TabBarMinimize.x), the way the Music app's does and the way TabBar.x's
// does on iOS 26: the capsule gives way to a circle at the leading end holding the tab that is open, which
// brings the whole bar back, and to a circle at the trailing end holding the last tab set apart (Split tabs),
// when there is one, and the now playing card takes the room between them (NowPlayingBar.x asks
// SGRLegacyTabBarInlineSlot for it). Without a split tab the card runs on to the margin.
//
// The system bar underneath is not rebuilt: it keeps its items, goes clear and takes no touches, so the full
// bar is back as it was, selection and all. The circles are controls of the host with a glass pane of their
// own (SGRLegacyCircle), the capsule's glass goes by its effect, and all of it moves in the one SGRMotionBar
// spring that moves the card. The panes come from SGGlassFor, so this is the same for a plain blur and for
// legacy glass.

// Whether `item` can stand on the leading circle: a real tab of the capsule, not Create.
static BOOL leadsCompact(SGRLegacyTabBar *bar, UITabBarItem *item) {
    NSUInteger index = item ? [bar.items indexOfObject:item] : NSNotFound;
    // The folded split tab has the trailing circle.
    if (bar.folded && item == bar.apartItem) return NO;
    return index < bar.sources.count && !isCreateSource(bar.sources[index]);
}

// A circle's tab, tapped the way the bar's own tap would: Create pops its menu, the rest are picked and passed
// on to Spotify. A tab that was already open just gets the tap (Home scrolls to its top); another one brings the
// full bar back (the hook on setSelectedViewController). The leading circle never brings it back by itself:
// only a scroll up does.
static void tapItem(UIView *stockBar, UITabBarItem *item) {
    SGRLegacyTabBar *bar = stockBar ? objc_getAssociatedObject(stockBar, &kBarKey) : nil;
    NSUInteger index = item ? [bar.items indexOfObject:item] : NSNotFound;
    if (index >= bar.sources.count) return;
    if (!isCreateSource(bar.sources[index])) bar.selectedItem = item;
    [bar openItem:item];
}

// The double tap and the hold the user set for the tab a circle stands for.
static void takeTaps(SGRLegacyCircle *circle, UIView *source) {
    circle.place = SGBarTabID(source);
    SGTapAttach(circle, circle.place);
    SGTapSpeak(circle, circle.place);
}

static SGRLegacyCircle *makeCircle(UIView *host, const void *key) {
    SGRLegacyCircle *circle = (SGRLegacyCircle *)SGLazyChild(host, key, ^UIView *{ return [SGRLegacyCircle new]; });
    // Made away, so it comes in with the bar's motion rather than being there at once.
    [UIView performWithoutAnimation:^{
        [host addSubview:circle];
        [circle setShown:NO];
    }];
    return circle;
}

static void placeCircle(SGRLegacyCircle *circle, CGRect frame, UIView *host) {
    if (!circle || CGRectIsEmpty(frame)) return;
    if (circle.superview != host) [host addSubview:circle];
    CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    if (!CGSizeEqualToSize(circle.bounds.size, frame.size)) circle.bounds = (CGRect){CGPointZero, frame.size};
    if (!CGPointEqualToPoint(circle.center, center)) circle.center = center;
    [circle layoutIfNeeded];
}

// Browse Search is a presentation mode, not the scroll-minimized mode.

static char kGlassMaskKey, kTintMaskKey;

// Follow the moving capsule's presentation geometry so its rim, selection and tab contents
// share the same visible boundary throughout the spring.
@interface SGRRollRadius : NSObject
+ (instancetype)beginWithGlass:(UIView *)glass masks:(NSArray<UIView *> *)masks
                       clipping:(NSArray<UIView *> *)views;
- (void)followUntilSettled:(dispatch_block_t)completion;
- (void)followRimOf:(SGRLegacyCircle *)circle atDiameter:(CGFloat)diameter;
@end

@implementation SGRRollRadius {
    CADisplayLink *_link;
    NSArray<UIView *> *_masks, *_views;
    NSArray<CALayer *> *_clipMasks;
    NSArray *_originalMasks;
    __weak UIView *_glass;
    __weak SGRLegacyCircle *_rimCircle;
    CGFloat _rimDiameter;
    dispatch_block_t _completion;
}

static SGRRollRadius *sg_rollRadius;

+ (instancetype)beginWithGlass:(UIView *)glass masks:(NSArray<UIView *> *)masks
                       clipping:(NSArray<UIView *> *)views {
    [sg_rollRadius stop];
    SGRRollRadius *follower = [SGRRollRadius new];
    follower->_glass = glass;
    follower->_masks = masks;
    follower->_views = views;
    NSMutableArray<CALayer *> *clips = [NSMutableArray arrayWithCapacity:views.count];
    NSMutableArray *originals = [NSMutableArray arrayWithCapacity:views.count];
    for (UIView *view in views) {
        CALayer *mask = [CALayer layer];
        mask.backgroundColor = UIColor.whiteColor.CGColor;
        [clips addObject:mask];
        [originals addObject:view.layer.mask ?: (id)NSNull.null];
        view.layer.mask = mask;
    }
    follower->_clipMasks = clips;
    follower->_originalMasks = originals;
    [follower updateClipUsingPresentation:NO];
    sg_rollRadius = follower;
    return follower;
}

- (void)followUntilSettled:(dispatch_block_t)completion {
    _completion = [completion copy];
    for (UIView *mask in _masks) [mask.layer removeAnimationForKey:@"cornerRadius"];
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    _link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)followRimOf:(SGRLegacyCircle *)circle atDiameter:(CGFloat)diameter {
    _rimCircle = circle;
    _rimDiameter = diameter;
    [self updateRimForWidth:_masks.firstObject.bounds.size.width];
}

- (void)updateRimForWidth:(CGFloat)width {
    if (!_rimCircle || _rimDiameter <= 0) return;
    // Fade in as the rolling capsule narrows into the resting circle.
    CGFloat progress = MAX(0, MIN(1, (2 * _rimDiameter - width) / _rimDiameter));
    [_rimCircle setRollRimProgress:progress];
}

- (void)updateClipUsingPresentation:(BOOL)usePresentation {
    CALayer *glass = _glass.layer;
    CALayer *shape = _masks.firstObject.layer;
    CALayer *drawnGlass = usePresentation ? glass.presentationLayer : nil;
    CALayer *drawnShape = usePresentation ? shape.presentationLayer : nil;
    if (usePresentation && (!drawnGlass || !drawnShape)) return;
    for (NSUInteger i = 0; i < _views.count; i++) {
        CALayer *target = _views[i].layer;
        CALayer *drawnTarget = usePresentation ? target.presentationLayer : nil;
        if (usePresentation && !drawnTarget) continue;
        CGRect rect = usePresentation
            ? [drawnGlass convertRect:drawnShape.frame toLayer:drawnTarget]
            : [glass convertRect:shape.frame toLayer:target];
        CALayer *clip = _clipMasks[i];
        if (!CGRectEqualToRect(clip.frame, rect)) clip.frame = rect;
        CGFloat radius = MIN(rect.size.width, rect.size.height) / 2;
        if (clip.cornerRadius != radius) clip.cornerRadius = radius;
    }
}

- (void)tick {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    BOOL settled = YES;
    for (UIView *mask in _masks) {
        settled &= mask.layer.animationKeys.count == 0;
        CALayer *drawn = mask.layer.presentationLayer ?: mask.layer;
        CGSize size = drawn.bounds.size;
        CGFloat radius = MIN(size.width, size.height) / 2;
        if (mask.layer.cornerRadius != radius) mask.layer.cornerRadius = radius;
    }
    CALayer *shape = _masks.firstObject.layer;
    [self updateRimForWidth:(shape.presentationLayer ?: shape).bounds.size.width];
    [self updateClipUsingPresentation:YES];
    [CATransaction commit];
    if (settled || !_glass.window) {
        dispatch_block_t completion = _completion;
        [self stop];
        if (completion) completion();
    }
}

- (void)stop {
    // The link holds the follower: invalidated, it may let go of the last reference while this still runs.
    __attribute__((objc_precise_lifetime)) SGRRollRadius *keep = self;
    (void)keep;
    [_link invalidate];
    _link = nil;
    _completion = nil;
    for (NSUInteger i = 0; i < _views.count; i++) {
        CALayer *layer = _views[i].layer;
        if (layer.mask == _clipMasks[i]) {
            id original = _originalMasks[i];
            layer.mask = original == NSNull.null ? nil : original;
        }
    }
    for (UIView *mask in _masks) mask.layer.cornerRadius = MIN(mask.bounds.size.width, mask.bounds.size.height) / 2;
    if (sg_rollRadius == self) sg_rollRadius = nil;
}
@end

// The mask a view of the capsule rolls out of the circle under (placeCompact), made once.
static UIView *rollMask(UIView *view, const void *key) {
    UIView *mask = objc_getAssociatedObject(view, key);
    if (!mask) {
        mask = [UIView new];
        mask.backgroundColor = UIColor.blackColor;
        // Circular, so the dot is a circle and not a squircle; on the capsule it lies just outside the glass's own ends.
        mask.layer.cornerCurve = kCACornerCurveCircular;
        objc_setAssociatedObject(view, key, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (view.maskView != mask) view.maskView = mask;
    return mask;
}

// Restore both live artwork passes in the same transaction that removes the
// travelling glyph. Never crossfade two copies at different positions.
static void finishRollGlyph(SGRLegacyTabBar *bar, UIView *host, SGRLegacyLens *lens) {
    if (!bar.rollGlyph) return;
    [UIView performWithoutAnimation:^{
        bar.rollGlyphItem = nil;
        [bar.rollGlyph removeFromSuperview];
        bar.rollGlyph = nil;
        paintGlyphs(bar);
        alignTabContent(bar);
        syncLensAccent(bar, host, lens);
    }];
}

static UIImageView *beginRollGlyph(SGRLegacyTabBar *bar, UIView *host, SGRLegacyCircle *lead,
                                   UITabBarItem *item, SGRLegacyLens *lens, BOOL compact, CGRect currentFrame,
                                   CGPoint *destination, CGRect *destinationBounds) {
    NSUInteger index = item ? [bar.items indexOfObjectIdenticalTo:item] : NSNotFound;
    NSArray<UIView *> *buttons = tabButtons(bar);
    if (index >= buttons.count || !lead.glyph.image) return nil;
    UIImageView *target = objc_getAssociatedObject(buttons[index], &kGlyphOverlayKey);
    if (!target || target.hidden || CGRectIsEmpty(target.bounds)) return nil;
    CGPoint tabCenter = [target.superview convertPoint:target.center toView:host];
    CGPoint circleCenter = [lead.glyph.superview convertPoint:lead.glyph.center toView:host];
    *destination = compact ? circleCenter : tabCenter;
    *destinationBounds = compact ? lead.glyph.bounds : target.bounds;
    UIColor *tint = lead.glyph.tintColor ?: UIColor.whiteColor;
    UIImage *movingImage = [templateOf(lead.glyph.image) imageWithTintColor:tint renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIImageView *moving = [[UIImageView alloc] initWithImage:movingImage];
    moving.contentMode = lead.glyph.contentMode;
    moving.userInteractionEnabled = NO;
    moving.accessibilityElementsHidden = YES;
    moving.accessibilityIdentifier = @"Vitrine.LegacyTabBarRollGlyph";
    moving.layer.zPosition = 100;
    [UIView performWithoutAnimation:^{
        moving.bounds = CGRectIsEmpty(currentFrame)
            ? (compact ? target.bounds : lead.glyph.bounds)
            : (CGRect){CGPointZero, currentFrame.size};
        moving.center = CGRectIsEmpty(currentFrame)
            ? (compact ? tabCenter : circleCenter)
            : CGPointMake(CGRectGetMidX(currentFrame), CGRectGetMidY(currentFrame));
        [host addSubview:moving];
        bar.rollGlyph = moving;
        bar.rollGlyphItem = item;
        lead.glyph.alpha = 0;
        [lead.glyph.layer removeAnimationForKey:@"opacity"];
        paintGlyphs(bar);
        alignTabContent(bar);
        syncLensAccent(bar, host, lens);
    }];
    return moving;
}

// Lays the bar out for the state it is in, called from every pass of syncBarCore with the capsule's frame and
// the frame the apart tab's round button has beside it: the capsule, its film, the selection pill and the system
// bar for the full bar, the leading circle for the compact one. The apart tab's button is there in both, and
// moves between the two places. Inside an animation the change moves in it.
// The origin of a Search/return control is the actual composed slot,
// including a folded split tab or a separate user-selected split tab.
static CGRect tabOriginFrame(SGRLegacyTabBar *bar, UIView *source, CGRect platter, CGRect apartFrame, CGFloat side) {
    if (source && source == bar.apartSource && !bar.folded && !CGRectIsEmpty(apartFrame)) return apartFrame;
    NSUInteger index = source ? [bar.sources indexOfObjectIdenticalTo:source] : NSNotFound;
    if (index >= bar.items.count) return CGRectZero;
    CGFloat center = [bar renderedCenterXForItem:bar.items[index]];
    if (!isfinite(center)) center = (index + 0.5) * CGRectGetWidth(platter) / bar.items.count;
    return CGRectMake(CGRectGetMinX(platter) + center - side/2,
                      CGRectGetMidY(platter) - side/2, side, side);
}

// Calculate the wide slot from the composed platter, even before Search
// becomes the selected mode. Both dock owners use the same coordinates.
static CGRect wideSearchSlot(UIView *host, CGRect platter) {
    CGFloat side = MIN(kBottomSearchSide, CGRectGetHeight(platter));
    CGFloat leading = kBottomSearchMargin + side + SGRLegacySearchGap;
    CGFloat width = SGRTabSearchFieldWidth(CGRectGetWidth(host.bounds), kBottomSearchMargin, side, SGRLegacySearchGap);
    return CGRectMake(leading, CGRectGetMidY(platter) - side / 2, width, side);
}

static void placeCompact(UIView *stockBar, SGRLegacyTabBar *bar, UIView *host, NSArray<UIView *> *sources, CGRect platter, CGRect apartFrame,
                         UIView *navGlass, UIView *navTint, UIView *selPill) {
    UIView *trailSource = bar.apartSource;
    UITabBarItem *trailItem = bar.apartItem;
    BOOL folded = bar.folded && trailSource;
    // One tab has nothing to shrink to: the capsule's tabs and the apart one make two at least (a folded one is
    // among the capsule's).
    UIView *browseField = sg_searchMode && !SGRLocalSearchDockActive() ? SGRLegacyBrowseSearchField() : nil;
    BOOL inputActive = searchInputOwnsBar(stockBar);
    BOOL searchMode = sg_searchMode && (inputActive || (browseField && browseField.window == stockBar.window));
    BOOL enteringSearch = searchMode && !bar.searchApplied;
    BOOL leavingSearch = !searchMode && bar.searchApplied;
    BOOL wasCompact = bar.compactApplied;
    BOOL compact = (sg_minimized || searchMode) && sources.count + (trailSource && !folded ? 1 : 0) >= 2;
    // Minimized with nothing to shrink to draws the full bar, and the state has to say so: left minimized, every
    // scroll down after it asked for what it already was and the full bar stayed until a scroll back to the top.
    if (sg_minimized && !compact) {
        sg_minimized = NO;
        SGLog(@"tab bar: minimized with %lu tabs to show, expanded again", (unsigned long)sources.count);
    }

    // As tall as the now playing card beside them, round, and centered on the capsule's row.
    // When compact mode is active on either the tab bar or mini player, match iOS 26's 48pt visible circle
    // (56pt hit target with 4pt quiet glass inset) at symmetric 28pt visual outer margins.
    BOOL compactSizing = SGRIsMinimizedCircleCompact();
    // Bottom Search and the minimized player share the same 48 pt controls across tabs. Not tied to sg_minimized: the
    // expanding capsule starts from this same circle.
    BOOL matchPlayerSizing = searchMode || SGHidden(SGRKeyBottomSearch);
    CGFloat targetCompactSide = matchPlayerSizing ? kBottomSearchSide : (compactSizing ? 56 : kNavCompactCircleSide);
    // The compact circle's visible edge matches the player card's 28 pt trailing margin.
    CGFloat normalCompactEdge = compactSizing ? kNavGlassMargin + (matchPlayerSizing ? 12 : 8) : kNavGlassMargin + 5;
    CGFloat compactEdge = searchMode && !sg_minimized ? kBottomSearchMargin : normalCompactEdge;
    CGRect card = SGRNowPlayingCardFrameIn(host, NULL);
    CGFloat side = compact ? MIN(targetCompactSide, platter.size.height)
                           : MIN(CGRectIsNull(card) ? kNavCircleSide : card.size.height, platter.size.height);
    CGFloat circleY = platter.origin.y + (platter.size.height - side) / 2;
    BOOL wideSearch = searchMode && !sg_minimized;
    CGFloat compactMargin = compact ? compactEdge : kNavGlassMargin;
    sg_leadFrame = CGRectMake(compactMargin, circleY, side, side);
    // The disappearing control is still the compact control, not the
    // expanded split-tab geometry. In particular its center must not jump
    // toward the screen edge before the capsule starts opening.
    CGFloat leadSide = MIN(targetCompactSide, platter.size.height);
    CGRect compactLead = CGRectMake(compactEdge,
                                   CGRectGetMidY(platter) - leadSide / 2, leadSide, leadSide);
    CGRect quietCircle = matchPlayerSizing ? compactLead : CGRectInset(compactLead, 4, 4);
    if (wideSearch) sg_trailFrame = wideSearchSlot(host, platter);
    else if (searchMode && sg_minimized) sg_trailFrame = CGRectMake(CGRectGetWidth(host.bounds) - compactMargin - side, circleY, side, side);
    else if (!trailSource) sg_trailFrame = CGRectZero;
    else if (compact) sg_trailFrame = CGRectMake(CGRectGetWidth(host.bounds) - compactMargin - side, circleY, side, side);
    else sg_trailFrame = apartFrame;

    UITabBarItem *leadItem = searchMode ? itemForSource(bar, bar.lastNonSearchSource) : nil;
    if (!leadItem && leadsCompact(bar, bar.selectedItem) && (!searchMode || !SGRIsSearchTab(sourceForItem(bar, bar.selectedItem)))) leadItem = bar.selectedItem;
    if (!leadItem && leadsCompact(bar, bar.lastRealItem) && (!searchMode || !SGRIsSearchTab(sourceForItem(bar, bar.lastRealItem)))) leadItem = bar.lastRealItem;
    if (!leadItem && leadsCompact(bar, bar.lastLeadItem) && (!searchMode || !SGRIsSearchTab(sourceForItem(bar, bar.lastLeadItem)))) leadItem = bar.lastLeadItem;
    if (!leadItem) {
        for (UITabBarItem *item in bar.items) {
            if (leadsCompact(bar, item) && (!searchMode || !SGRIsSearchTab(sourceForItem(bar, item)))) {
                leadItem = item;
                break;
            }
        }
    }
    if (!leadItem && searchMode && trailItem && !SGRIsSearchTab(trailSource) && !isCreateSource(trailSource)) leadItem = trailItem;
    if (searchMode && leadItem) bar.lastNonSearchSource = sourceForItem(bar, leadItem);
    bar.lastLeadItem = leadItem;
    // Filled where the tab is open; on the apart button when that tab is, and then not on the leading one.
    BOOL trailSelected = trailSource && (folded ? bar.selectedItem == trailItem : bar.apartSelected) && !isCreateSource(trailSource);
    UIImage *leadImage = leadItem ? (!trailSelected && leadItem.selectedImage ? leadItem.selectedImage : leadItem.image) : nil;
    UIImage *trailImage = trailItem ? (trailSelected && trailItem.selectedImage ? trailItem.selectedImage : trailItem.image) : nil;

    SGRLegacyCircle *lead = objc_getAssociatedObject(host, &kLeadKey);
    SGRLegacyCircle *trail = objc_getAssociatedObject(host, &kTrailKey);
    if (compact && !lead) lead = makeCircle(host, &kLeadKey);
    if (trailSource && (!folded || compact) && !trail) trail = makeCircle(host, &kTrailKey);
    if (SGUseLegacyGlass()) {
        [lead setOutwardRefractionGuardOnLeft:YES];
        [trail setOutwardRefractionGuardOnLeft:NO];
    }
    [lead setCompactSizing:YES];
    [lead setBottomSearchSizing:matchPlayerSizing];
    [trail setCompactSizing:compact];
    [trail setBottomSearchSizing:compact && matchPlayerSizing];
    UIView *leadSource = leavingSearch ? (sourceForItem(bar, lead.item) ?: bar.lastNonSearchSource) : bar.lastNonSearchSource;
    CGRect leadOrigin = tabOriginFrame(bar, leadSource, platter, apartFrame, leadSide);
    if (enteringSearch && !wasCompact && !CGRectIsEmpty(leadOrigin) && UIView.inheritedAnimationDuration > 0) {
        [UIView performWithoutAnimation:^{
            placeCircle(lead, leadOrigin, host);
            [lead setCapsuleGlassBacking:NO];
            [lead setShown:YES];
        }];
        placeCircle(lead, compactLead, host);
    } else if (leavingSearch && !compact && !CGRectIsEmpty(leadOrigin)) {
        placeCircle(lead, leadOrigin, host);
    } else if (!SGHidden(SGRKeyBottomSearch) || compact || (!bar.searchApplied && !bar.compactApplied && !lead.window)) {
        if (searchMode) placeCircle(lead, compactLead, host);
        else [UIView performWithoutAnimation:^{ placeCircle(lead, compactLead, host); }];
    }
    // The apart button is on screen in both states, so on its first pass it is put in place without a
    // motion, and after that it moves.
    if (searchMode) {
        // The Search pill replaces the trailing circle; keep its actual
        // circle geometry intact for the reverse transition.
    } else if (trail && trail.bounds.size.width < 1) {
        [UIView performWithoutAnimation:^{ placeCircle(trail, sg_trailFrame, host); }];
    } else {
        placeCircle(trail, sg_trailFrame, host);
    }
    __weak UIView *weakStock = stockBar;
    if (lead) {
        if (tintedTabs() && leadImage) leadImage = templateOf(leadImage);
        if (lead.glyph.image != leadImage) lead.glyph.image = leadImage;
        // Search occupies the trailing field; the leading circle represents the last active tab.
        BOOL leadActive = leadItem && (searchMode || (!trailSelected && leadItem == bar.selectedItem));
        UIColor *leadTint = leadActive ? openTabColor() : UIColor.whiteColor;
        if (![lead.glyph.tintColor isEqual:leadTint]) lead.glyph.tintColor = leadTint;
        lead.item = leadItem;
        UIView *labelSource = sourceForItem(bar, leadItem);
        lead.accessibilityLabel = labelSource ? labelIn(labelSource).text : nil;
        takeTaps(lead, labelSource);
        if (!lead.onTap) {
            __weak SGRLegacyCircle *weakLead = lead;
            // As the Music app's circle and TabBar.x's do: tapping the minimized bar's active tab brings the
            // whole bar back without popping Spotify's stack. Tapping an inactive tab switches to it and unsandwiches.
            lead.onTap = ^{
                UIView *stock = weakStock;
                SGRLegacyTabBar *legacy = stock ? objc_getAssociatedObject(stock, &kBarKey) : nil;
                SGRLegacyCircle *circle = weakLead;
                BOOL musicTaps = SGHidden(SGRKeyNavbarCompact) || SGHidden(SGRKeyNavbarAutoSplit);
                if (sg_minimized && !musicTaps) {
                    SGRSetTabBarMinimized(NO, YES);
                    return;
                }
                if (sg_minimized && legacy) {
                    NSUInteger idx = circle.item ? [legacy.items indexOfObject:circle.item] : NSNotFound;
                    UIView *leadSource = idx != NSNotFound && idx < legacy.sources.count ? legacy.sources[idx] : nil;
                    UIView *lit = SGRNavbarLitTab();
                    BOOL hasApart = legacy.apartSource != nil;
                    BOOL alreadyActive = !legacy.apartSelected && legacy.selectedItem == circle.item;
                    if (!alreadyActive && leadSource) {
                        alreadyActive = (lit && leadSource == lit) || (!lit && isActive(leadSource));
                    }
                    if (alreadyActive || !hasApart) {
                        SGRSetTabBarMinimized(NO, YES);
                        return;
                    }
                    tapItem(stock, circle.item);
                    SGRSetTabBarMinimized(NO, YES);
                    return;
                }
                tapItem(stock, circle.item);
            };
        }
    }
    if (trail) {
        if (tintedTabs() && trailImage) trailImage = templateOf(trailImage);
        if (trail.glyph.image != trailImage) trail.glyph.image = trailImage;
        UIColor *trailTint = trailSelected ? openTabColor() : UIColor.whiteColor;
        if (CGAffineTransformIsIdentity(trail.glyph.transform) && ![trail.glyph.tintColor isEqual:trailTint]) trail.glyph.tintColor = trailTint;
        trail.item = trailItem;
        trail.holdsCreate = trailSource && isCreateSource(trailSource);
        if (!trail.holdsCreate) [trail setCreateOpen:NO];
        trail.accessibilityLabel = trailSource ? labelIn(trailSource).text : nil;
        takeTaps(trail, trailSource);
        if (!trail.onTap) {
            __weak SGRLegacyCircle *weakTrail = trail;
            trail.onTap = ^{
                UIView *stock = weakStock;
                SGRLegacyTabBar *legacy = stock ? objc_getAssociatedObject(stock, &kBarKey) : nil;
                SGRLegacyCircle *circle = weakTrail;
                BOOL musicTaps = SGHidden(SGRKeyNavbarCompact) || SGHidden(SGRKeyNavbarAutoSplit);
                if (musicTaps && sg_minimized && legacy && !circle.holdsCreate) {
                    NSUInteger apartIndex = (legacy.folded && legacy.apartItem) ? [legacy.items indexOfObject:legacy.apartItem] : NSNotFound;
                    UIView *apartSource = legacy.folded
                        ? (apartIndex < legacy.sources.count ? legacy.sources[apartIndex] : nil)
                        : legacy.apartSource;
                    UIView *lit = SGRNavbarLitTab();
                    BOOL alreadyActive = legacy.folded
                        ? (legacy.apartItem && legacy.selectedItem == legacy.apartItem)
                        : legacy.apartSelected;
                    if (!alreadyActive && apartSource) {
                        alreadyActive = (lit && apartSource == lit) || (!lit && isActive(apartSource));
                    }
                    if (alreadyActive) {
                        SGRSetTabBarMinimized(NO, YES);
                        return;
                    }
                    if (legacy.folded) tapItem(stock, legacy.apartItem);
                    else [legacy tapApart];
                    SGRSetTabBarMinimized(NO, YES);
                    return;
                }
                // Folded, the tab is one of the capsule's: tapped as the capsule's own would be.
                if (legacy.folded) tapItem(stock, legacy.apartItem);
                else [legacy tapApart];
            };
        }
    }

    // The apart tab's button is there in both states, but a folded one only while minimized: expanded, it is in the capsule.
    [trail setShown:!searchMode && trailSource != nil && (!folded || compact)];
    static char kSearchPillKey;
    SGRBrowseSearchPill *searchPill = objc_getAssociatedObject(host, &kSearchPillKey);
    if (searchMode && !searchPill) {
        searchPill = [SGRBrowseSearchPill new];
        objc_setAssociatedObject(host, &kSearchPillKey, searchPill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [host addSubview:searchPill];
    }
    CGFloat searchSide = MIN(kBottomSearchSide, platter.size.height);
    CGRect collapsed = CGRectMake(CGRectGetWidth(host.bounds) - kBottomSearchMargin - searchSide,
                                  CGRectGetMidY(platter) - searchSide / 2, searchSide, searchSide);
    [searchPill updateSource:searchMode && !inputActive ? browseField : nil frame:sg_trailFrame from:inputActive ? CGRectZero : collapsed];
    // A focused controller temporarily covers Browse. Keep its original
    // top field suppressed until the bottom proxy can take over again.
    if (searchMode && searchPill.superview == host && CGRectGetWidth(sg_trailFrame) >= 40 && browseField)
        SGRLegacySetBrowseSearchHosted(browseField);
    else if (!inputActive)
        SGRLegacySetBrowseSearchHosted(nil);
    if (searchMode && searchPill.superview == host) [host bringSubviewToFront:searchPill];

    // The full bar rolls out of the leading circle and back into it: the capsule's glass and film show the whole way, cut by a
    // mask from the circle's place and size to the capsule's on the one spring the change moves on (the mask is a view, so it
    // takes that spring as it is), and the circle is only its glyph meanwhile, its own glass back once the capsule has become
    // it. A transform squeezed the capsule into an oval on the way, so it faded out under the circle's size while the circle
    // faded in and out beside it.
    // The capsule hugs its tabs and stands in the middle, so the circle at the screen's edge lies partly outside its
    // glass, which draws nothing past its own bounds: the shape stopped at the capsule's edge and the circle came in
    // further out once the roll ended. So the glass slides along on the same spring, minimizing, until its leading edge
    // is the circle's, and back as the bar expands; a pass in the middle of a roll keeps the slide its end wants.
    CGFloat slide = SGRTabRollShift(platter.origin.x, platter.size.height, CGRectGetMidX(quietCircle));
    CGAffineTransform slid = CGAffineTransformMakeTranslation(slide, 0);
    CGAffineTransform rest = compact && navGlass.maskView ? slid : CGAffineTransformIdentity;
    static NSUInteger sg_rollGeneration;
    BOOL compactChanged = compact != bar.compactApplied;
    BOOL changed = compactChanged || searchMode != bar.searchApplied;
    bar.compactApplied = compact;
    bar.searchApplied = searchMode;
    NSTimeInterval duration = UIView.inheritedAnimationDuration;
    BOOL roll = compactChanged && duration > 0 && !SGRReduceMotion() && lead && !CGRectIsEmpty(platter) && !CGRectIsEmpty(sg_leadFrame);
    if (!roll) {
        if (!CGAffineTransformEqualToTransform(navGlass.transform, rest)) navGlass.transform = rest;
        if (!CGAffineTransformEqualToTransform(navTint.transform, rest)) navTint.transform = rest;
        if (compact && navGlass.maskView) {
            CGRect dot = CGRectOffset(quietCircle, -platter.origin.x - slide, -platter.origin.y);
            UIView *mask1 = navGlass.maskView;
            if (!CGRectEqualToRect(mask1.frame, dot)) {
                mask1.frame = dot;
                mask1.layer.cornerRadius = dot.size.height / 2;
            }
            UIView *mask2 = navTint.maskView;
            if (mask2 && mask2 != mask1 && !CGRectEqualToRect(mask2.frame, dot)) {
                mask2.frame = dot;
                mask2.layer.cornerRadius = dot.size.height / 2;
            }
        }
    }
    UIViewAnimationOptions options = UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut;
    void (^tabsFade)(void) = ^{ bar.alpha = compact ? 0 : 1; };
    CGRect currentGlyphFrame = CGRectZero;
    if (bar.rollGlyph && (changed || bar.rollGlyphItem != leadItem)) {
        if (roll && bar.rollGlyphItem == leadItem) {
            CALayer *glyphLayer = bar.rollGlyph.layer;
            currentGlyphFrame = (glyphLayer.presentationLayer ?: glyphLayer).frame;
        }
        finishRollGlyph(bar, host, (SGRLegacyLens *)selPill);
    }
    if (roll) {
        BOOL bottomSearch = SGHidden(SGRKeyBottomSearch);
        NSUInteger generation = ++sg_rollGeneration;
        CALayer *movingGlass = bottomSearch && sg_rollRadius ? navGlass.layer.presentationLayer : nil;
        CALayer *movingMask = bottomSearch && sg_rollRadius ? navGlass.maskView.layer.presentationLayer : nil;
        BOOL retarget = movingGlass && movingMask && CATransform3DIsAffine(movingGlass.transform);
        CGRect movingFrame = retarget ? movingMask.frame : CGRectZero;
        CGAffineTransform movingTransform = retarget ? CATransform3DGetAffineTransform(movingGlass.transform) : CGAffineTransformIdentity;
        CGRect full = (CGRect){CGPointZero, platter.size};
        // The circle in the glass's own coordinates, with the glass slid to it.
        // Finish at the actual quiet-glass diameter (54pt), not the 62pt
        // interactive slot; otherwise it visibly shrinks at completion.
        CGRect dot = CGRectOffset(quietCircle, -platter.origin.x - slide, -platter.origin.y);
        UIView *glassMask = rollMask(navGlass, &kGlassMaskKey), *tintMask = rollMask(navTint, &kTintMaskKey);
        __block SGRRollRadius *follower;
        [UIView performWithoutAnimation:^{
            SGRShowGlass(navGlass, YES);
            navTint.alpha = 1;
            navGlass.transform = navTint.transform = retarget ? movingTransform : (compact ? CGAffineTransformIdentity : slid);
            CGRect start = retarget ? movingFrame : (compact ? full : dot);
            for (UIView *mask in @[glassMask, tintMask]) {
                mask.frame = start;
                mask.layer.cornerRadius = MIN(CGRectGetWidth(start), CGRectGetHeight(start)) / 2;
            }
            NSMutableArray<UIView *> *clipped = [NSMutableArray arrayWithArray:@[bar, selPill]];
            if (bar.selectedArtwork) [clipped addObject:bar.selectedArtwork];
            follower = [SGRRollRadius beginWithGlass:navGlass masks:@[glassMask, tintMask] clipping:clipped];
            [lead holdGlyphOnly:compact ? 0 : 1];
            [follower followRimOf:lead atDiameter:quietCircle.size.width];
        }];
        for (UIView *mask in @[glassMask, tintMask]) mask.frame = compact ? dot : full;
        navGlass.transform = navTint.transform = compact ? slid : CGAffineTransformIdentity;
        CGPoint glyphDestination = CGPointZero;
        CGRect glyphBounds = CGRectZero;
        UIImageView *moving = compact && searchMode ? nil : beginRollGlyph(bar, host, lead, leadItem,
            (SGRLegacyLens *)selPill, compact, currentGlyphFrame, &glyphDestination, &glyphBounds);
        if (moving) {
            // Inherit exactly the capsule's spring, including its endpoint.
            moving.center = glyphDestination;
            moving.bounds = glyphBounds;
        } else if (enteringSearch || leavingSearch) {
            lead.glyph.alpha = compact ? 1 : 0;
        } else {
            [UIView animateWithDuration:compact ? 0.16 : 0.12 delay:compact ? MAX(0, duration * 0.5) : 0 options:options
                             animations:^{ lead.glyph.alpha = compact ? 1 : 0; } completion:nil];
        }
        if (compact && enteringSearch) {
            selPill.alpha = 0;
            tabsFade();
        } else if (compact || !bottomSearch) {
            [UIView animateWithDuration:0.16 delay:0 options:options animations:^{ selPill.alpha = compact ? 0 : 1; } completion:nil];
            [UIView animateWithDuration:compact ? 0.1 : 0.22 delay:compact ? 0 : 0.1 options:options animations:tabsFade completion:nil];
        } else {
            // The moving mask reveals the tabs as the player rises. Starting
            // another delayed crossfade made the tabs lag behind the capsule.
            selPill.alpha = 1;
            tabsFade();
        }
        // Once the spring has carried the mask home: the masks off, and, minimized, the circle's own glass in the capsule's place.
        __weak SGRLegacyCircle *weakLead = lead;
        [follower followUntilSettled:^{
            if (generation != sg_rollGeneration) return;
            [UIView performWithoutAnimation:^{
                if (compact) {
                    // Keep the exact moving glass at rest. Swapping it to a
                    // different 54pt effect after the roll caused the flash.
                    [weakLead setCapsuleGlassBacking:YES];
                    [weakLead setShown:YES];
                    finishRollGlyph(bar, host, (SGRLegacyLens *)selPill);
                } else {
                    [weakLead setShown:NO];
                    finishRollGlyph(bar, host, (SGRLegacyLens *)selPill);
                    navGlass.maskView = nil;
                    navTint.maskView = nil;
                    navGlass.transform = navTint.transform = CGAffineTransformIdentity;
                    [weakLead setCapsuleGlassBacking:NO];
                }
            }];
        }];
    } else if (changed || !navGlass.maskView) {
        // A pass in the middle of a roll leaves it alone: the circle and the glass are the roll's until it ends.
        if (changed) {
            ++sg_rollGeneration;
            [sg_rollRadius stop];
            navGlass.maskView = nil;
            navTint.maskView = nil;
            navGlass.transform = navTint.transform = CGAffineTransformIdentity;
            // A Reduce Motion / interrupted roll must not strand the leading
            // circle in capsule-backed mode after the host mask is removed.
            [lead setCapsuleGlassBacking:NO];
        }
        [lead setShown:compact];
        // Outside a roll the glass and the tabs fade, the tabs a beat after the glass coming in and first going away.
        void (^glassFade)(void) = ^{
            SGRShowGlass(navGlass, !compact);
            navTint.alpha = compact ? 0 : 1;
            selPill.alpha = compact ? 0 : 1;
        };
        if (enteringSearch || leavingSearch) {
            // Geometry, glass and glyphs all belong to the same transition.
            glassFade();
            tabsFade();
        } else if (changed && duration > 0 && !SGRReduceMotion()) {
            [UIView animateWithDuration:compact ? 0.16 : 0.2 delay:compact ? 0.04 : 0 options:options animations:glassFade completion:nil];
            [UIView animateWithDuration:compact ? 0.1 : 0.22 delay:compact ? 0 : 0.1 options:options animations:tabsFade completion:nil];
        } else {
            glassFade();
            tabsFade();
        }
    }
    bar.userInteractionEnabled = !compact;
}

static void setMinimized(BOOL minimized, BOOL animated) {
    UIView *stockBar = sg_stockBar;
    if (minimized == sg_minimized || (minimized && SGRLegacySearchTransitionBlocksMinimize())) return;
    // Spotify's regular width bar is not this bar's row of tabs; it stays as it is. One tab has nothing to
    // shrink to.
    if (minimized && (!stockBar.window || stockBar.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassCompact || tabItems(stockBar).count < 2)) return;
    sg_minimized = minimized;
    if (!stockBar) return;
    UIView *host = objc_getAssociatedObject(stockBar, &kHostKey);
    animated &= host.window != nil;
    void (^apply)(void) = ^{
        syncBar(stockBar);
        [host layoutIfNeeded];
        SGRNowPlayingBarFollowTabBar();
    };
    if (!animated) {
        [UIView performWithoutAnimation:apply];
        return;
    }
    // Minimizing is SGRMotionBar's spring with no overshoot. The full bar coming back has a little: the capsule
    // grows out of the circle and settles, the card goes back above it on the same spring.
    if (minimized || SGRReduceMotion()) {
        SGRAnimate(SGRMotionBar, apply, nil);
        return;
    }
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0
        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
        animations:apply completion:nil];
}

BOOL SGRLegacyTabBarSearchMode(void) { return sg_searchMode && !sg_minimized; }

static BOOL canShowSearchRow(UIView *stockBar, NSUInteger count) {
    return SGHidden(SGRKeyBottomSearch) && count >= 2 && stockBar.window && !stockBar.hidden &&
        stockBar.alpha > 0.01 && stockBar.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassCompact;
}

BOOL SGRLegacySearchTabBarCanHost(UIView *view) {
    return view.window == sg_stockBar.window && canShowSearchRow(sg_stockBar, sg_searchTabCount);
}

CGRect SGRLegacySearchTabBarSlot(UIView *view) {
    UIView *stock = sg_stockBar;
    UIView *host = stock ? objc_getAssociatedObject(stock, &kHostKey) : nil;
    UIView *bar = stock ? objc_getAssociatedObject(stock, &kBarKey) : nil;
    UIWindow *window = [view isKindOfClass:UIWindow.class] ? (UIWindow *)view : view.window;
    if (!window || !host || host.window != window || !bar || bar.superview != host ||
        stock.hidden || stock.alpha < 0.01 || CGRectGetHeight(bar.frame) < 40) return CGRectNull;
    CGRect slot = wideSearchSlot(host, bar.frame);
    if (CGRectGetWidth(slot) < 80) return CGRectNull;
    CGRect windowSlot = [host convertRect:slot toView:window];
    if (CGRectGetMinY(windowSlot) < CGRectGetMidY(window.bounds) ||
        CGRectGetMaxY(windowSlot) > CGRectGetMaxY(window.bounds) + 1) return CGRectNull;
    return view == window ? windowSlot : [window convertRect:windowSlot toView:view];
}


BOOL SGRLegacyTabBarMinimized(void) {
    return sg_minimized;
}

// When the change is made, inside an animation of Spotify's or not, is SGRSetTabBarMinimized's (TabBar.x).
void SGRLegacyApplyTabBarMinimized(BOOL minimized, BOOL animated) {
    setMinimized(minimized, animated);
}

CGRect SGRLegacyTabBarInlineSlot(UIView *host, CGFloat height) {
    UIView *stockBar = sg_stockBar;
    UIView *barHost = stockBar ? objc_getAssociatedObject(stockBar, &kHostKey) : nil;
    UIView *bar = stockBar ? objc_getAssociatedObject(stockBar, &kBarKey) : nil;
    if (!sg_minimized || !host || !barHost || !bar.window || stockBar.hidden || stockBar.alpha < 0.01 || CGRectIsEmpty(sg_leadFrame)) return CGRectNull;
    // The circles' places, not what is on screen mid-spring.
    BOOL compactSizing = SGRIsMinimizedCircleCompact();
    CGRect lead = [barHost convertRect:sg_leadFrame toView:host];
    CGFloat left = CGRectGetMaxX(lead) + SGRGrid;
    CGFloat right;
    if (!CGRectIsEmpty(sg_trailFrame)) {
        right = CGRectGetMinX([barHost convertRect:sg_trailFrame toView:host]) - SGRGrid;
    } else {
        CGRect whole = [stockBar convertRect:stockBar.bounds toView:host];
        right = CGRectGetMaxX(whole) - (compactSizing ? kNavGlassMargin + 12 : kNavGlassMargin);
    }
    BOOL bottomSearch = SGHidden(SGRKeyBottomSearch);
    CGFloat slotHeight = bottomSearch ? CGRectGetHeight(lead) : height;
    CGFloat slotY = bottomSearch ? SGRTabCenteredOrigin(CGRectGetMidY(lead), slotHeight) : CGRectGetMidY(lead) - height / 2;
    CGRect slot = CGRectMake(left, slotY, right - left, slotHeight);
    // A bar Spotify has slid away for a page takes the slot off the screen with it.
    CGRect inWindow = [host convertRect:slot toView:nil];
    if (slot.size.width < 100 || CGRectGetMaxY(inWindow) > CGRectGetMaxY(bar.window.bounds)) return CGRectNull;
    return slot;
}

CGRect SGRLegacyTabBarMinimizedRow(UIView *host) {
    CGRect slot = SGRLegacyTabBarInlineSlot(host, kNavGlassMargin);
    UIView *barHost = sg_stockBar ? objc_getAssociatedObject(sg_stockBar, &kHostKey) : nil;
    if (CGRectIsNull(slot) || !barHost || sg_searchMode) return CGRectNull;
    CGRect row = CGRectUnion(slot, [barHost convertRect:sg_leadFrame toView:host]);
    return CGRectIsEmpty(sg_trailFrame) ? row : CGRectUnion(row, [barHost convertRect:sg_trailFrame toView:host]);
}

CGRect SGRLegacyTabBarExpandedGlassRow(UIView *host) {
    UIView *stock = sg_stockBar;
    SGRLegacyTabBar *bar = stock ? objc_getAssociatedObject(stock, &kBarKey) : nil;
    if (!host || !bar.window || !bar.pinnedSearch || stock.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassCompact)
        return CGRectNull;
    CGRect row = [stock convertRect:stock.bounds toView:host];
    return CGRectInset(row, (row.size.width - SGRTabPinnedCardWidth(row.size.width, bar.rowWidth)) / 2, 0);
}

CGRect SGRLegacyTabBarGlassRow(UIView *host) {
    UIView *stock = sg_stockBar;
    SGRLegacyTabBar *bar = stock ? objc_getAssociatedObject(stock, &kBarKey) : nil;
    if (!host || !bar.window || (!bar.pinnedSearch && !sg_searchMode) || stock.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassCompact)
        return CGRectNull;
    if (sg_searchMode) {
        UIView *barHost = objc_getAssociatedObject(stock, &kHostKey);
        if (!barHost || CGRectIsEmpty(sg_leadFrame) || CGRectIsEmpty(sg_trailFrame)) return CGRectNull;
        return [barHost convertRect:CGRectUnion(sg_leadFrame, sg_trailFrame) toView:host];
    }
    return SGRLegacyTabBarExpandedGlassRow(host);
}

// What the bar's layout is made of that moves it when it changes: how many tabs, which one is set apart, whether the
// labels are shown, whether it is minimized. A change of it that nothing else animates (the settings rebuilding the
// bar, Spotify adding or dropping the split tab) is laid out on the bar's own spring rather than cut in.
static char kLayoutSigKey;

// Search uses its own critically damped-ish spring, with no delayed component
// handoff. Keep the rest of the tab bar on its existing motion token.
static void animateSearchPresentation(void (^changes)(void)) {
    if (SGRReduceMotion() || !UIView.areAnimationsEnabled) { [UIView performWithoutAnimation:changes]; return; }
    [UIView animateWithDuration:0.38 delay:0 usingSpringWithDamping:0.95 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:changes completion:nil];
}

static void syncBar(UIView *stockBar) {
    NSArray<UIView *> *all = tabItems(stockBar);
    UIView *host = objc_getAssociatedObject(stockBar, &kHostKey);
    if (!all.count || !host) {
        syncBarCore(stockBar, NO);
        return;
    }
    SGRLegacyTabBar *bar = objc_getAssociatedObject(stockBar, &kBarKey);
    UIView *browse = nil;
    if (SGHidden(SGRKeyBottomSearch)) {
        if (SGRIsSearchTab(shownSource(bar, stockBar))) browse = SGRLegacyBrowseSearchField();
    }
    BOOL autoSplit = SGHidden(SGRKeyNavbarAutoSplit);
    UIView *trailSig = trailingSource(all) ?: (autoSplit ? autoSplitTrailingSource(all) : nil);
    NSString *sig = [NSString stringWithFormat:@"%lu|%p|%d|%d|%d|%d|%d|%p", (unsigned long)all.count, trailSig,
                     SGHidden(SGRKeyNavbarHideLabels) ? 1 : 0, sg_minimized ? 1 : 0, SGRIsMinimizedCircleCompact() ? 1 : 0, autoSplit ? 1 : 0,
                     SGRLegacyGroupsShortTabs(all.count) ? 1 : 0, browse];
    NSString *prev = objc_getAssociatedObject(stockBar, &kLayoutSigKey);
    if (![sig isEqualToString:prev]) objc_setAssociatedObject(stockBar, &kLayoutSigKey, sig, OBJC_ASSOCIATION_COPY_NONATOMIC);
    BOOL moves = prev && ![sig isEqualToString:prev] && host.window && !SGRReduceMotion()
        && UIView.areAnimationsEnabled && UIView.inheritedAnimationDuration <= 0;
    if (!moves) {
        syncBarCore(stockBar, NO);
        return;
    }
    void (^changes)(void) = ^{ syncBarCore(stockBar, NO); [host layoutIfNeeded]; };
    BOOL wantsSearch = SGHidden(SGRKeyBottomSearch) &&
        (searchInputOwnsBar(stockBar) || (SGRIsSearchTab(activeStockSource(stockBar)) && SGRLegacyBrowseSearchField()));
    if (wantsSearch != sg_searchMode) animateSearchPresentation(changes);
    else SGRAnimate(SGRMotionBar, changes, nil);
}

static void syncBarExternalChange(UIView *stockBar) {
    UIView *search = SGHidden(SGRKeyBottomSearch) ? searchSourceIn(tabItems(stockBar)) : nil;
    BOOL wantsSearch = SGHidden(SGRKeyBottomSearch) &&
        (searchInputOwnsBar(stockBar) || (search && isActive(search) && SGRLegacyBrowseSearchField()));
    if (wantsSearch != sg_searchMode && stockBar.window && UIView.areAnimationsEnabled && UIView.inheritedAnimationDuration <= 0 && !SGRReduceMotion()) {
        animateSearchPresentation(^{ syncBarCore(stockBar, YES); });
    } else syncBarCore(stockBar, YES);
}

void SGRLegacyRefreshSearchPresentation(void) {
    if (!SGRLegacyTabBarOn()) return;
    static BOOL pending;
    if (pending) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        pending = NO;
        UIView *stock = sg_stockBar;
        if (stock.window) syncBarExternalChange(stock);
        SGRRefreshTabBar();
    });
}

static void syncBarCore(UIView *stockBar, BOOL rescanSelection) {
    sg_stockBar = stockBar;

    SGRLegacyTabBar *bar = objc_getAssociatedObject(stockBar, &kBarKey);
    if (!bar) {
        bar = [[SGRLegacyTabBar alloc] initWithFrame:stockBar.bounds];
        // Outside the navigation stacks Spotify makes dark itself, so the glass would follow a light system.
        bar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        // Spotify's row is composed left to right in every language (placeRow, Navbar.x), and so are the slots, the
        // pill and the circles here. UIKit would mirror the names alone.
        bar.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        // The glass (navGlass) is the bar's only background.
        bar.backgroundColor = UIColor.clearColor;
        // White in every state but the open tab's, which Tabs in the accent may tint.
        applyTabColors(bar);
        bar.delegate = bar;
        bar.stockBar = stockBar;
        UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:bar action:@selector(held:)];
        hold.delegate = bar;
        [bar addGestureRecognizer:hold];
        bar.hold = hold;
        SGRLegacyTabDragRecognizer *drag = [[SGRLegacyTabDragRecognizer alloc] initWithTarget:bar action:@selector(dragged:)];
        drag.delegate = bar;
        [bar addGestureRecognizer:drag];
        bar.drag = drag;
        objc_setAssociatedObject(stockBar, &kBarKey, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGRLegacyTabBarHost *host = [SGRLegacyTabBarHost new];
        host.accessibilityIdentifier = @"Vitrine.LegacyTabBarHost";
        [host addSubview:bar];
        objc_setAssociatedObject(stockBar, &kHostKey, host, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // The active tab shows by its filled glyph and the pill. renderLayer makes every icon a template image, so the
    // tint decides its color.
    bar.tintColor = UIColor.whiteColor;
    bar.unselectedItemTintColor = UIColor.whiteColor;
    // Centered at a fixed itemWidth (set below), so the capsule hugs its items instead of the group filling the frame.
    bar.itemPositioning = UITabBarItemPositioningCentered;
    bar.itemSpacing = kNavItemSpacing;
    UIView *host = objc_getAssociatedObject(stockBar, &kHostKey);

    for (UIView *sub in stockBar.subviews) {
        if (sub == host) continue;
        sub.alpha = 0;
        sub.userInteractionEnabled = NO;
    }
    stockBar.superview.layer.backgroundColor = NULL;

    NSArray<UIView *> *allSources = tabItems(stockBar);
    sg_searchTabCount = allSources.count;
    if (!allSources.count) return;
    // The apart tab is on a button of its own, so the capsule holds the others.
    BOOL bottomSearch = SGHidden(SGRKeyBottomSearch);
    UIView *oldOpenSource = bottomSearch ? (bar.apartSelected ? bar.apartSource : sourceForItem(bar, bar.lastRealItem)) : nil;
    UIView *apartSource = trailingSource(allSources);
    BOOL autoSplitFold = !apartSource && SGHidden(SGRKeyNavbarAutoSplit) && allSources.count >= 2;
    if (autoSplitFold) apartSource = autoSplitTrailingSource(allSources);
    // With few tabs (or when auto-split is active only while minimized) the apart one stays inside the capsule
    // while expanded, and only the minimized bar gives it its round trailing button (placeCompact).
    BOOL fold = apartSource && (autoSplitFold || SGRLegacyGroupsShortTabs(allSources.count));
    bar.searchSource = bottomSearch ? searchSourceIn(allSources) : nil;
    BOOL pinnedSearch = canShowSearchRow(stockBar, allSources.count) && SGRIsSearchTab(apartSource) && !fold;
    bar.pinnedSearch = pinnedSearch;
    NSMutableArray<UIView *> *capsuleSources = [allSources mutableCopy];
    if (apartSource && !fold) [capsuleSources removeObject:apartSource];
    NSArray<UIView *> *sources = capsuleSources;
    BOOL apartChanged = apartSource != bar.apartSource || (apartSource && !fold && !bar.apartItem) || fold != bar.folded;
    if (apartChanged) {
        bar.apartSource = apartSource;
        // Folded, the item is the capsule's own, taken below once the capsule has its items.
        bar.apartItem = apartSource && !fold ? [[UITabBarItem alloc] initWithTitle:labelIn(apartSource).text image:nil tag:-1] : nil;
        if (!apartSource) bar.apartSelected = NO;
    }
    BOOL wasFolded = bar.folded;
    // An item with no title is drawn by UIKit as its glyph alone, centred, on a bar of the same height.
    BOOL hideLabels = SGHidden(SGRKeyNavbarHideLabels);

    BOOL itemsRebuilt = NO;
    if (![sources isEqualToArray:bar.sources]) {
        itemsRebuilt = YES;
        bar.rebuildingItems = YES;
        // The selection is carried over by source view, as indexes shift when a tab is removed.
        NSUInteger oldSelIndex = bar.selectedItem ? [bar.items indexOfObject:bar.selectedItem] : NSNotFound;
        UIView *oldSelSource = (oldSelIndex != NSNotFound && oldSelIndex < bar.sources.count) ? bar.sources[oldSelIndex] : nil;
        NSUInteger oldLastIndex = bar.lastRealItem ? [bar.items indexOfObject:bar.lastRealItem] : NSNotFound;
        UIView *oldLastSource = (oldLastIndex != NSNotFound && oldLastIndex < bar.sources.count) ? bar.sources[oldLastIndex] : nil;
        NSMutableArray<UITabBarItem *> *items = [NSMutableArray array];
        for (UIView *source in sources) [items addObject:[[UITabBarItem alloc] initWithTitle:hideLabels ? nil : labelIn(source).text image:nil tag:items.count]];
        // The old UIKit items cease to be valid at setItems:, even if a
        // pending Create completion or gesture still retains one.
        bar.gestureStartItem = nil;
        bar.lastRealItem = nil;
        bar.sources = sources;
        [bar setItems:items animated:NO];
        // setItems: rebuilds every item view; finish it now so renderedCenterXForItem does not read stale ones.
        [bar layoutIfNeeded];
        if (oldSelSource) {
            NSUInteger newSelIndex = [sources indexOfObject:oldSelSource];
            if (newSelIndex != NSNotFound) bar.selectedItem = items[newSelIndex];
        }
        if (oldLastSource) {
            NSUInteger newLastIndex = [sources indexOfObject:oldLastSource];
            if (newLastIndex != NSNotFound) bar.lastRealItem = items[newLastIndex];
        }
        if (!bottomSearch) {
            // The split tab changing between the capsule and its own button keeps its page open.
            if (wasFolded && !fold && oldSelSource && oldSelSource == apartSource) bar.apartSelected = YES;
            if (!wasFolded && fold && bar.apartSelected && items.count) {
                bar.apartSelected = NO;
                // The split tab is the capsule's own at whatever place the settings gave it.
                NSUInteger at = [sources indexOfObject:apartSource];
                UITabBarItem *own = at < items.count ? items[at] : items.lastObject;
                bar.selectedItem = own;
                bar.lastRealItem = own;
            }
        }
    }
    if (fold) {
        NSUInteger apartIndex = [sources indexOfObject:apartSource];
        bar.apartItem = apartIndex < bar.items.count ? bar.items[apartIndex] : nil;
    }
    bar.folded = fold;
    if (bottomSearch && (itemsRebuilt || apartChanged) && oldOpenSource && !bar.awaitingCreateClose) {
        // Preserve the actual page when a setting moves Search (or any split
        // tab) in/out of the capsule, rather than inheriting another tab's flag.
        UITabBarItem *openItem = itemForSource(bar, oldOpenSource);
        bar.apartSelected = !fold && apartSource && oldOpenSource == apartSource;
        if (bar.apartSelected) bar.selectedItem = nil;
        else if (openItem) {
            bar.selectedItem = openItem;
            bar.lastRealItem = openItem;
        } else {
            bar.lastRealItem = nil;
        }
    }

    BOOL missing = NO;
    NSArray<UITabBarItem *> *liveItems = bar.items;
    if (liveItems.count != sources.count) { bar.rebuildingItems = NO; return; } // transient UIKit rebuild
    for (NSUInteger i = 0; i < sources.count; i++) {
        UITabBarItem *item = liveItems[i];
        learnGlyphs(sources[i], item);
        missing |= glyphNeedsRetry(sources[i], item);
        NSString *title = hideLabels ? nil : labelIn(sources[i]).text;
        if (hideLabels ? item.title != nil : title.length && ![title isEqualToString:item.title]) item.title = title;
        NSString *name = labelIn(sources[i]).text;
        if (name && ![item.accessibilityLabel isEqualToString:name]) item.accessibilityLabel = name;
        // UIKit lays the icon out as if a label sat under it, so without labels it is nudged down to centre.
        UIEdgeInsets wantInsets = hideLabels && !nativeTabLayout(bar)
            ? UIEdgeInsetsMake(kNavIconOnlyImageShift, 0, -kNavIconOnlyImageShift, 0) : UIEdgeInsetsZero;
        if (!UIEdgeInsetsEqualToEdgeInsets(item.imageInsets, wantInsets)) item.imageInsets = wantInsets;
        UIOffset titleOffset = UIOffsetZero; // aligned with the 35pt native caption origin below
        if (item.titlePositionAdjustment.horizontal != titleOffset.horizontal ||
            item.titlePositionAdjustment.vertical != titleOffset.vertical) item.titlePositionAdjustment = titleOffset;
    }
    if (apartSource && !fold) {
        learnGlyphs(apartSource, bar.apartItem);
        missing |= glyphNeedsRetry(apartSource, bar.apartItem);
    }
    lightOpenTab(bar, stockBar);
    // Resolve presentation from the real selected source AND its live Browse
    // button. A modal results page or a missing control falls back to native.
    BOOL wasSearchMode = sg_searchMode;
    UIView *open = bottomSearch ? (bar.apartSelected ? apartSource : sourceForItem(bar, bar.lastRealItem)) : nil;
    if (open && !SGRIsSearchTab(open) && !isCreateSource(open) && !bar.awaitingCreateClose) bar.lastNonSearchSource = open;
    // Browse's controller can return while the item cache still points at the
    // previous presentation. The live selected stock tab is authoritative.
    UIView *active = bottomSearch && rescanSelection ? (activeStockSource(stockBar) ?: open) : open;
    BOOL canHostSearch = canShowSearchRow(stockBar, allSources.count);
    UIView *browse = canHostSearch && active && active == bar.searchSource && !bar.awaitingCreateClose ? SGRLegacyBrowseSearchField() : nil;
    BOOL inputActive = canHostSearch && searchInputOwnsBar(stockBar);
    sg_searchMode = inputActive || (browse && browse.window == stockBar.window);
    if (inputActive) sg_minimized = NO;
    // Glyphs of the selected and the other items are painted by paintGlyphs, from the bar's own layout.
    paintGlyphs(bar);
    // An icon view Spotify has not built yet is retried (40 times at most), counted per stock bar.
    NSNumber *retriesBox = objc_getAssociatedObject(stockBar, &kRetriesKey);
    NSUInteger retries = retriesBox.unsignedIntegerValue;
    static char kGlyphRetryPending;
    if (missing) {
        if (retries < 40 && !objc_getAssociatedObject(stockBar, &kGlyphRetryPending)) {
            objc_setAssociatedObject(stockBar, &kGlyphRetryPending, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(stockBar, &kRetriesKey, @(retries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            __weak UIView *weakStockBar = stockBar;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIView *liveBar = weakStockBar;
                if (!liveBar) return;
                objc_setAssociatedObject(liveBar, &kGlyphRetryPending, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (liveBar.window) syncBar(liveBar);
            });
        }
    } else if (retriesBox) {
        objc_setAssociatedObject(stockBar, &kRetriesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGRect bounds = stockBar.bounds;
    CGFloat width = bounds.size.width;
    // The host is as tall as the room (the bar asks for up to 83 pt, mostly home-indicator strip); only the bar and
    // its glass are pinned to the platter's height. It floats kNavGlassBottomMargin off the bottom edge.
    CGFloat height = MAX(bounds.size.height, SGRTabBarGlassHeight(bar, stockBar));
    CGRect frame = CGRectMake(0, CGRectGetMaxY(bounds) - height - kNavGlassBottomMargin, width, height);
    if (!CGRectEqualToRect(host.frame, frame)) host.frame = frame;

    // The capsule is as wide as its tabs; past the width that fits, each slot narrows to fit.
    CGFloat platterHeight = MIN(hideLabels ? kNavPlatterHeightIconOnly : kNavPlatterHeight, height);
    // The apart tab's button stands beside the capsule, as high as it is, and the two are centered together.
    BOOL separate = apartSource && !fold;
    CGFloat apartRoom = separate ? platterHeight + SGRGrid : 0;
    CGFloat naturalWidth = SGRTabPreferredPlatterWidth(sources.count);
    CGFloat contentWidth = pinnedSearch
        ? SGRTabPinnedSearchWidth(width, platterHeight, SGRGrid, sources.count == 3 ? 290 : naturalWidth)
        : SGRTabPlatterWidth(width, apartRoom, sources.count);
    if (contentWidth <= 8) { bar.rebuildingItems = NO; return; } // transient zero-width layout
    bar.rowWidth = contentWidth + apartRoom;
    CGFloat itemWidth = naturalWidth > contentWidth
        ? MAX(1, contentWidth / sources.count) : kNavItemWidth;
    if (bar.itemWidth != itemWidth) bar.itemWidth = itemWidth;
    // A gap under the now playing card, which ends at the host's top edge.
    CGFloat platterY = MIN(kNavGlassBottomMargin, MAX(0, height - platterHeight));
    CGFloat groupX = floor((width - contentWidth - apartRoom) / 2);
    CGRect platterFrame = CGRectMake(groupX, platterY, contentWidth, platterHeight);
    CGRect apartFrame = separate ? CGRectMake(groupX + contentWidth + SGRGrid, platterY, platterHeight, platterHeight) : CGRectZero;
    BOOL frameChanged = !CGRectEqualToRect(bar.frame, platterFrame);
    if (frameChanged) bar.frame = platterFrame;
    // UIKit lays the item buttons out lazily; a resize or a reorder is laid out now, or the pill reads stale positions.
    if (frameChanged || itemsRebuilt) [bar layoutIfNeeded];
    alignTabContent(bar);
    bar.rebuildingItems = NO;
    static BOOL spoke;
    if (spoke || SGTapAnySet()) {
        spoke = YES;
        NSArray<UIView *> *buttons = tabButtons(bar);
        for (NSUInteger i = 0; i < buttons.count && i < sources.count; i++) SGTapSpeak(buttons[i], SGBarTabID(sources[i]));
    }

    // A glass capsule behind the bar, as NowPlayingBar.x backs the mini player; radius half its height.
    UIView *navGlass = SGGlassFor(host, &kNavGlassKey);
    navGlass.accessibilityIdentifier = @"Vitrine.LegacyTabBarCapsule";
    navGlass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    CGRect glassFrame = platterFrame;
    // By bounds and center: placeCompact rolls the capsule out of the circle under a mask, and these passes come during it.
    CGPoint glassCenter = CGPointMake(CGRectGetMidX(glassFrame), CGRectGetMidY(glassFrame));
    if (!CGSizeEqualToSize(navGlass.bounds.size, glassFrame.size)) navGlass.bounds = (CGRect){CGPointZero, glassFrame.size};
    if (!CGPointEqualToPoint(navGlass.center, glassCenter)) navGlass.center = glassCenter;
    SGShapeGlass(navGlass, glassFrame.size.height / 2, NO);
    // Chrome matches the Now Playing card's 0.45 dim and 0.16 white film.
    // Legacy Glass retains its separate dark iOS 26-style platter material.
    SGRDarkenGlass(navGlass, &kNavDimKey, glassFrame.size.height / 2,
                  SGUseLegacyGlass() ? 0.63 : SGRBarDim);

    static UIColor *legacyTintColor;
    static dispatch_once_t legacyTintOnce;
    dispatch_once(&legacyTintOnce, ^{ legacyTintColor = [UIColor colorWithWhite:1 alpha:0.05]; });
    UIView *navTint = SGRGlassFilm(host, &kNavTintKey, navGlass, glassFrame.size.height / 2);
    UIColor *wantTintColor = SGUseLegacyGlass() ? legacyTintColor : SGRGlassFilmColor();
    if (![navTint.backgroundColor isEqual:wantTintColor]) navTint.backgroundColor = wantTintColor;
    // SGRGlassFilm sets the film's frame from the pane's; the film is given the pane's bounds and center as well.
    if (!CGSizeEqualToSize(navTint.bounds.size, glassFrame.size)) navTint.bounds = (CGRect){CGPointZero, glassFrame.size};
    if (!CGPointEqualToPoint(navTint.center, glassCenter)) navTint.center = glassCenter;

    SGRLegacyLens *selPill = (SGRLegacyLens *)SGLazyChild(host, &kSelPillKey, ^UIView *{ return [SGRLegacyLens new]; });
    if (selPill.superview != host) [host insertSubview:selPill aboveSubview:navTint];
    NSUInteger selIndex = bar.selectedItem ? [bar.items indexOfObject:bar.selectedItem] : NSNotFound;
    CGFloat pillInset = kSelPillInset;
    selPill.heldOutset = pillInset + kLensOverhang;
    // The pill follows bar.selectedItem, not Spotify's labels, which repaint late. syncBar is its only writer.
    if (selIndex != NSNotFound && selIndex < sources.count) {
        CGFloat pillWidth = restPillWidth(bar);
        CGFloat centerX = [bar renderedCenterXForItem:bar.selectedItem];
        if (isnan(centerX)) centerX = (selIndex + 0.5) * contentWidth / sources.count;
        CGFloat slotX = bar.frame.origin.x + centerX - pillWidth / 2;
        CGRect pillFrame = CGRectMake(slotX, bar.frame.origin.y + pillInset,
                                      pillWidth, bar.frame.size.height - pillInset * 2);
        BOOL wasVisible = !selPill.hidden;
        selPill.hidden = NO;
        // The lens moves the pill: a tap, a tab picked on release and a layout pass slide it to the new slot on the
        // bubble's springs, and a pill that was hidden appears where it belongs. While a finger has the bubble, the
        // slot is only remembered.
        if (!CGRectEqualToRect(selPill.restFrame, pillFrame)) [selPill setRestFrame:pillFrame animated:wasVisible && !itemsRebuilt && !frameChanged];
    } else {
        selPill.hidden = YES;
    }
    if (bottomSearch && (sg_minimized || sg_searchMode)) {
        if (selPill.refracting || selPill.touching) [selPill resetToRest];
        if (bar.heldGlyphCounterScale) setBarPressed(bar, NO);
    }
    placeCompact(stockBar, bar, host, sources, platterFrame, apartFrame, navGlass, navTint, selPill);
    syncLensAccent(bar, host, selPill);
    // The now playing card fills what the circles leave of the row, and follows them when they move.
    static CGRect lastLead, lastTrail;
    static BOOL following, lastInputActive, lastPinnedSearch;
    static CGFloat lastRowWidth;
    BOOL inputChanged = lastInputActive != inputActive;
    lastInputActive = inputActive;
    // The card over the expanded bar takes the row's width while search is pinned (SGRLegacyTabBarExpandedGlassRow).
    BOOL pinnedChanged = lastPinnedSearch != pinnedSearch || (pinnedSearch && fabs(lastRowWidth - bar.rowWidth) > 0.5);
    lastPinnedSearch = pinnedSearch;
    lastRowWidth = bar.rowWidth;
    BOOL circlesMoved = !CGRectEqualToRect(lastLead, sg_leadFrame) || !CGRectEqualToRect(lastTrail, sg_trailFrame);
    lastLead = sg_leadFrame;
    lastTrail = sg_trailFrame;
    if ((inputChanged || pinnedChanged || wasSearchMode != sg_searchMode || (circlesMoved && (sg_minimized || sg_searchMode))) && !following) {
        following = YES;
        SGRNowPlayingBarFollowTabBar();
        following = NO;
    }

    if (host.superview != stockBar) [stockBar addSubview:host];
    else if (stockBar.subviews.lastObject != host) [stockBar bringSubviewToFront:host];
    updateBottomFade(stockBar);
    makeRoom(containerOf(stockBar));
    if (bottomSearch) {
        UIView *liveSelection = activeStockSource(stockBar);
        SGRLegacyMainSearchTabBarDidLayout(!liveSelection || SGRIsSearchTab(liveSelection));
        SGRLocalSearchDockDidLayout();
    }
}


#pragma mark - hooks

// The bar in its own pass, and whether one of its items laid out during it.
static __weak UIView *sg_passBar;
static BOOL sg_itemsLaidOut;

// The bar's own pass runs before Spotify has filled the row; the items lay out as they arrive. Inside the bar's
// pass, the pass composes once after them; outside it, the item composes at once, so no frame shows Spotify's row.
static void itemDidLayOut(UIView *item) {
    UIView *bar = tabBarOf(item);
    if (!bar) return;
    if (bar == sg_passBar) {
        sg_itemsLaidOut = YES;
        return;
    }
    SGRComposeTabBar(bar);
    SGRHoldHomeForModSettings(bar);
    syncBar(bar);
}

%group LegacyTabBar

// UIKit recalculates the two selected/unselected caption baselines after its
// parent UITabBar layout. The traces show 35 -> 40.33pt for Search/Library,
// while the cloned green labels stay at 35pt. Keep the source and its mirror
// on the *same* measured iOS 26 baseline, including late UIKit passes.
%hook UITabBarButtonLabel
- (void)setFrame:(CGRect)frame {
    // Logos only forward-declares UITabBarButtonLabel. Treat it as the
    // UIView we actually see in UIKit rather than accessing unknown ivars.
    UIView *label = (UIView *)self;
    UIView *button = label.superview;
    if (SGClassIs(button.class, @"UITabBarButton") &&
        [button.superview isKindOfClass:SGRLegacyTabBar.class] && nativeTabLayout((UITabBar *)button.superview))
        frame.origin.y = kNativeTitleY;
    %orig(frame);
}
- (void)setCenter:(CGPoint)center {
    UIView *label = (UIView *)self;
    UIView *button = label.superview;
    if (SGClassIs(button.class, @"UITabBarButton") &&
        [button.superview isKindOfClass:SGRLegacyTabBar.class] && nativeTabLayout((UITabBar *)button.superview))
        center.y = kNativeTitleY + label.bounds.size.height / 2;
    %orig(center);
}
%end

%hook _TtC23NavigationUI_TabBarImpl10TabBarView
- (void)layoutSubviews {
    // A pass nested in another (an item's layoutIfNeeded) hands both back, so the outer one still composes.
    UIView *bar = (UIView *)self, *outer = sg_passBar;
    BOOL outerLaidOut = sg_itemsLaidOut;
    sg_passBar = bar;
    %orig;
    SGRComposeTabBar(bar);
    sg_itemsLaidOut = NO;
    for (UIView *sub in bar.subviews) {
        if (![sub isKindOfClass:SGRLegacyTabBarHost.class]) [sub layoutIfNeeded];
    }
    // Items the row's pass laid out are composed once, all together, rather than once each.
    if (sg_itemsLaidOut) SGRComposeTabBar(bar);
    sg_passBar = outer;
    sg_itemsLaidOut = outerLaidOut;
    SGRHoldHomeForModSettings(bar);
    SGRExpandInWideWindow(bar);
    syncBar(bar);
}
%end

%hook _TtC23NavigationUI_TabBarImpl21TabBarItemElementView
- (void)layoutSubviews {
    %orig;
    itemDidLayOut((UIView *)self);
}
%end

%hook _TtC25CreateMenu_TabBarItemImpl24CreateMenuTabBarItemView
- (void)layoutSubviews {
    %orig;
    itemDidLayOut((UIView *)self);
}
%end

// A tab changed from elsewhere (a link, the side drawer) repaints the labels without a layout pass.
%hook _TtC23NavigationUI_TabBarImpl19TabBarContainerImpl
- (void)setSelectedViewController:(UIViewController *)controller {
    %orig;
    // Spotify repaints its labels a moment later, so the second look is the one that sees the new tab.
    dispatch_async(dispatch_get_main_queue(), ^{
        // Another tab brings the minimized bar back (HIG, Tab bars). Create's menu stands under the compact bar
        // and hides nothing of it, so the bar stays while the menu is up (settleAfterCreate looks again after).
        UIView *bar = sg_stockBar;
        SGRLegacyTabBar *legacy = bar ? objc_getAssociatedObject(bar, &kBarKey) : nil;
        if (!(sg_minimized && bar && (legacy.awaitingCreateClose || createMenuIsUp(bar)))) SGRSetTabBarMinimized(NO, YES);
        if (bar) syncBarExternalChange(bar);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *bar = sg_stockBar;
        if (bar) syncBarExternalChange(bar);
    });
}
// The message bar coming or going changes the view's safe area before Spotify lays the bar out for it,
// so the room follows in that same pass, and inside the message bar's animation.
- (void)viewSafeAreaInsetsDidChange {
    %orig;
    makeRoom((UIViewController *)self);
}
%end

%end

// Spotify 9.1.90 adds its own full-width gradient below every tab bar.
// The iOS 26 bar clears it and the pre-iOS 26 custom bar needs the
// equivalent independently of the Legacy Liquid Glass appearance switch.
%group SGRLegacyTabBarGradient
%hook _TtC23NavigationUI_TabBarImpl18TabBarGradientView
- (void)didMoveToWindow {
    %orig;
    ((UIView *)self).alpha = 0;
}
- (void)setAlpha:(CGFloat)alpha {
    %orig(0);
}
%end
%end

BOOL SGRLegacyTabBarOn(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Below 26 the system draws no glass of its own, so the redesign's bar is this one whatever it is made
        // of; SGGlassFor makes the pane, a plain blur or legacy glass by the switch.
        if (@available(iOS 26.0, *)) return;
        on = SGRedesignedUI();
    });
    return on;
}

%ctor {
    if (!SGRLegacyTabBarOn()) return;
    %init(LegacyTabBar);
    // Spotify never paints a tab of the mod's own as selected, so no pass of the bar comes of it.
    SGStartPageOpened = ^{
        UIView *stockBar = sg_stockBar;
        if (stockBar && SGRNavbarLitTab()) [(SGRLegacyTabBar *)objc_getAssociatedObject(stockBar, &kBarKey) showOpenTab];
    };
    Class gradient = objc_getClass("_TtC23NavigationUI_TabBarImpl18TabBarGradientView");
    if (!gradient) gradient = NSClassFromString(@"NavigationUI_TabBarImpl.TabBarGradientView");
    if (gradient) %init(SGRLegacyTabBarGradient, _TtC23NavigationUI_TabBarImpl18TabBarGradientView = gradient);
    SGRequireClasses(@[
        @"_TtC23NavigationUI_TabBarImpl10TabBarView",
        @"_TtC23NavigationUI_TabBarImpl21TabBarItemElementView",
        @"_TtC25CreateMenu_TabBarItemImpl24CreateMenuTabBarItemView",
        @"_TtC23NavigationUI_TabBarImpl19TabBarContainerImpl",
    ]);
}
