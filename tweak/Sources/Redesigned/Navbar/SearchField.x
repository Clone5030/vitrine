// The redesign's search page: the white search field becomes a glass capsule with white text.
//
// Tree (trees/search.txt): SearchHeaderFind.SearchBar, a 370x48 Encore tertiary button painted
// white, r=6, holding SearchHeaderFind.SearchBarIcon and the placeholder label. The button class is
// shared app-wide, so the identifier names the one instance the page owns, with a wide light button
// as the fallback for a build that stops setting it.
//
// Two things about the colors. The glyph is an SPTEncoreIconView, which bakes its color into what
// it draws, so tintColor never reaches it and setForegroundColor: is the way in. And coming back
// from the full screen search (trees/search opened.txt, a page of its own that this leaves alone)
// Spotify configures the field for a white background again, black glyph and black text, after the
// layout pass that styled it: both are then invisible on the glass until the next pass, a second or
// so later. So the two setters are refused for as long as the field is a capsule.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Diagnostics/Diagnostics.h"
#import "Navbar.h"
#import "TabBarColor.h"
#import "Shared/Navigation/TabItems.h"

// Spotify's glyph view, resolved at runtime; declared on UIView so the call and the hook below
// share one declaration.
@interface UIView (SGEncoreIcon)
- (void)setForegroundColor:(UIColor *)color;
@end

static char kStyledKey, kMainSearchDim;
static __weak UIView *sg_searchField;
static __weak UIView *sg_browseField;
static __weak UIView *sg_hostedBrowseField;
static CGFloat sg_browseOriginalAlpha;

UIView *SGRLegacyBrowseSearchField(void) {
    if (!SGHidden(SGRKeyBottomSearch)) return nil;
    UIView *field = sg_browseField;
    if (!field.window || field.hidden || field.bounds.size.width < 100) return nil;
    // The source is intentionally transparent while hosted. Spotify can also leave
    // its own alpha at zero during the return transition. Its ancestors and the
    // selected stock tab, not this presentation alpha, establish eligibility.
    for (UIView *v = field.superview; v; v = v.superview) {
        if (v.hidden || v.alpha < 0.01) return nil;
    }
    return field;
}

BOOL SGRLegacyBrowseSearchIsHosted(UIView *field) { return field && field == sg_hostedBrowseField; }

static void invalidateBrowseLayout(UIView *field) {
    for (UIResponder *r = field; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            [((UIViewController *)r).viewIfLoaded setNeedsLayout];
            break;
        }
    }
}

void SGRLegacySetBrowseSearchHosted(UIView *field) {
    UIView *old = sg_hostedBrowseField;
    if (old != field) {
        sg_hostedBrowseField = field;
        if (old && old.alpha == 0) old.alpha = sg_browseOriginalAlpha;
        sg_browseOriginalAlpha = field.alpha;
        invalidateBrowseLayout(old);
        invalidateBrowseLayout(field);
    }
    if (field && field.alpha != 0) {
        [UIView performWithoutAnimation:^{ field.alpha = 0; }];
        [field.layer removeAnimationForKey:@"opacity"];
    }
}

static void registerBrowseField(UIView *field) {
    if (![field.accessibilityIdentifier isEqualToString:@"SearchHeaderFind.SearchBar"]) return;
    UIView *previous = sg_browseField;
    if (field.window) sg_browseField = field;
    else if (previous == field) sg_browseField = nil;
    static BOOL wasEligible;
    BOOL eligible = SGRLegacyBrowseSearchField() != nil;
    if (previous != sg_browseField || eligible != wasEligible) {
        wasEligible = eligible;
        if (sg_browseField && sg_hostedBrowseField && sg_hostedBrowseField != sg_browseField)
            SGRLegacySetBrowseSearchHosted(sg_browseField);
        SGRRefreshSearchPresentation();
    }
    // Spotify can repaint the source on a later pass. Its underlying action
    // remains intact; only the presentation is owned by the proxy.
    if (field == sg_hostedBrowseField && field.alpha != 0) field.alpha = 0;
}

static BOOL isSearchField(UIView *button) {
    if ([button.accessibilityIdentifier isEqualToString:@"SearchHeaderFind.SearchBar"]) return YES;
    return SGIsLightColor(button.layer.backgroundColor);
}

static void whiten(UIView *view) {
    if ([view isKindOfClass:UILabel.class]) {
        ((UILabel *)view).textColor = UIColor.whiteColor;
    } else if (SGClassNamed(view.class, @"IconView")) {
        if ([view respondsToSelector:@selector(setForegroundColor:)]) [view setForegroundColor:UIColor.whiteColor];
        else view.tintColor = UIColor.whiteColor;
    }
}

// Debug builds only. The second the field stays invisible after the full screen search closes is
// too short to catch in a tree, so every pass over the field says what it looked like, and the
// silence before the first line says the field did not exist yet.
static void traceField(UIView *button, NSString *when) {
    if (!SGIsDebugBuild()) return;
    UIView *pane = nil, *dim = nil;
    for (UIView *sub in button.subviews) {
        if ([sub isKindOfClass:UIVisualEffectView.class]) pane = sub;
    }
    for (UIView *v = button; v && !dim; v = v.superview) {
        if (v.hidden || v.alpha < 0.99) dim = v;
    }
    SGLog(@"search field %@: window %d, %@, pane %@, hidden by %@", when, button.window != nil,
          NSStringFromCGSize(button.bounds.size), pane ? @"attached" : @"missing",
          dim ? NSStringFromClass(dim.class) : @"nothing");
}

// traceField only says what the field looked like at a layout pass, and the second it is invisible
// for holds no layout pass at all: coming back from the full screen search the last pass before it
// lands is 1077ms earlier (a log of three trips in and out). So the field is put on a clock of its
// own as well, sampled every 50ms for the two seconds after it comes back into a window, which is
// the window the glitch lives in. Debug builds only, like the rest of the tracing.
static void sampleField(__weak UIView *weakButton, int step) {
    UIView *button = weakButton;
    if (!button || step > 40) return;
    UIWindow *window = button.window;
    UIView *dim = nil;
    for (UIView *v = button; v && !dim; v = v.superview) {
        if (v.hidden || v.alpha < 0.99) dim = v;
    }
    UIView *pane = nil;
    for (UIView *sub in button.subviews) {
        if ([sub isKindOfClass:UIVisualEffectView.class]) pane = sub;
    }
    CGColorRef fill = button.layer.backgroundColor;
    SGLog(@"search field +%4dms: window %d, in window %@, alpha %.2f hidden %d, dimmed by %@, pane %@ alpha %.2f, fill alpha %.2f, radius %.1f",
          step * 50, window != nil,
          NSStringFromCGRect([button convertRect:button.bounds toView:window]),
          button.alpha, button.hidden, dim ? NSStringFromClass(dim.class) : @"nothing",
          pane ? @"attached" : @"missing", pane ? pane.alpha : -1,
          fill ? CGColorGetAlpha(fill) : -1, button.layer.cornerRadius);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        sampleField(weakButton, step + 1);
    });
}

// One burst per arrival, so three trips in and out read as three bursts rather than three overlaid.
static void traceFieldArriving(UIView *button) {
    if (!SGIsDebugBuild() || !button.window) return;
    static NSTimeInterval last;
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    if (now - last < 2.5) return;
    last = now;
    sampleField(button, 0);
}

// A capsule on one line of text. At the accessibility text sizes the field has two or three, and keeps a one-line field's corners.
static const CGFloat kMostRadius = 26;

static UIView *glassIn(UIView *host) {
    CGFloat radius = MIN(host.bounds.size.height / 2, kMostRadius);
    UIView *glass = SGGlassAt(host, 0);
    // Dark like every glass of the redesign's, rather than by grace of the navigation stack Spotify hosts
    // the page in (TabBar.x).
    if (glass.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    glass.frame = host.bounds;
    SGShapeGlass(glass, radius, host.bounds.size.height / 2 <= kMostRadius);
    // Match the playlist Find pill's shading only in the pre-26 fallback.
    if (SGBelowiOS26()) SGRDarkenGlass(glass, &kMainSearchDim, radius, SGRBarDim);
    return glass;
}

static void styleSearchField(UIView *button) {
    CGSize size = button.bounds.size;
    if (size.width < 200 || size.height < 40) return;
    if (size.height > 60 && ![button.accessibilityIdentifier isEqualToString:@"SearchHeaderFind.SearchBar"]) return;
    BOOL styled = [objc_getAssociatedObject(button, &kStyledKey) boolValue];
    if (!styled && !isSearchField(button)) return;
    objc_setAssociatedObject(button, &kStyledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (sg_searchField != button) sg_searchField = button;

    button.layer.backgroundColor = NULL;
    button.layer.cornerRadius = MIN(size.height / 2, kMostRadius);
    button.layer.cornerCurve = kCACornerCurveContinuous;
    // The legacy glass grows and stretches under a finger (SGGlassInteractive) and the pane has the corners itself, but
    // Spotify's button clips to its bounds (r=24 clips), which cut the grown capsule off at its edges.
    if (SGUseLegacyGlass() && button.layer.masksToBounds) button.layer.masksToBounds = NO;

    SGGlassInteractive(button, glassIn(button));

    SGForEachView(button, ^(UIView *v) { whiten(v); });
    traceField(button, @"styled");
}

// Opening and closing the full screen search, Spotify moves stand-ins for the field: a white view under a snapshot on the
// way in, and a picture of the field, which holds no glass, on the way out.
static void glassStandIns(UIView *view, int depth) {
    CGFloat tallest = MAX(60, sg_searchField.bounds.size.height);
    for (UIView *part in view.subviews.copy) {
        CGSize size = part.bounds.size;
        BOOL shaped = part.clipsToBounds && size.width >= 200 && size.height >= 30 && size.height <= tallest && !part.subviews.count;
        UIImageView *picture = shaped && [part isKindOfClass:UIImageView.class] && ((UIImageView *)part).image ? (UIImageView *)part : nil;
        if (picture) {
            UIImageView *ink = [[UIImageView alloc] initWithImage:picture.image];
            ink.contentMode = picture.contentMode;
            ink.frame = picture.bounds;
            ink.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            picture.image = nil;
            [picture addSubview:ink];
        } else if (shaped && [part isMemberOfClass:UIView.class] && [part.backgroundColor isEqual:UIColor.whiteColor]) {
            part.backgroundColor = UIColor.clearColor;
        } else {
            if (depth) glassStandIns(part, depth - 1);
            continue;
        }
        glassIn(part).autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        SGLog(@"redesign search: glass on a %@", picture ? @"picture" : @"backing");
    }
}

// The animator is built once and kept: asked for before %orig starts it, the stand-ins are up and their glass moves along.
// Without a page to go to, building it ends the transition instead, which %orig is then left to do.
static void glassTransition(id<UIViewControllerAnimatedTransitioning> transition, id<UIViewControllerContextTransitioning> context, int depth) {
    if (![context viewControllerForKey:UITransitionContextToViewControllerKey]) return;
    [transition interruptibleAnimatorForTransition:context];
    glassStandIns(context.containerView, depth);
}

%group SGRSearchTransition
%hook SGRSearchPush
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
    glassTransition(self, context, 1);
    %orig;
}
%end
%hook SGRSearchPop
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
    glassTransition(self, context, 2);
    %orig;
}
%end
%end

%group SGRBottomSearchBrowseField
%hook _TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button8Tertiary
- (void)setAlpha:(CGFloat)alpha {
    if ((UIView *)self == sg_hostedBrowseField) {
        if (alpha > 0) sg_browseOriginalAlpha = alpha;
        %orig(0);
        return;
    }
    %orig;
}
%end
%end

%hook _TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button8Tertiary
- (void)layoutSubviews {
    %orig;
    styleSearchField((UIView *)self);
    registerBrowseField((UIView *)self);
}
// Back from the full screen search the field is styled before it draws, not a layout pass later.
- (void)didMoveToWindow {
    %orig;
    if (isSearchField((UIView *)self)) {
        traceField((UIView *)self, @"moved");
        traceFieldArriving((UIView *)self);
    }
    styleSearchField((UIView *)self);
    registerBrowseField((UIView *)self);
}
// Spotify builds the field's content again when the page comes back, which can take the pane out
// with it; waiting for the next layout pass to put it back would leave the capsule blank.
- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (![subview isKindOfClass:UIVisualEffectView.class]) styleSearchField((UIView *)self);
}
%end

%hook UILabel
- (void)setTextColor:(UIColor *)color {
    UIView *field = sg_searchField;
    if (field && color != UIColor.whiteColor && ((UIView *)self).window == field.window && SGIsInside((UIView *)self, field)) {
        color = UIColor.whiteColor;
    }
    %orig(color);
}
%end

%hook SPTEncoreIconView
- (void)setForegroundColor:(UIColor *)color {
    UIView *field = sg_searchField;
    if (field && color != UIColor.whiteColor && ((UIView *)self).window == field.window && SGIsInside((UIView *)self, field)) {
        color = UIColor.whiteColor;
    }
    %orig(color);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    if (SGHidden(SGRKeyBottomSearch)) { %init(SGRBottomSearchBrowseField); }
    NSString *push = @"_TtC18Search_FeatureImplP33_559EC12468D116245D704246CB34AE0729BrowseToSearchBarPushAnimator";
    NSString *pop = @"_TtC18Search_FeatureImplP33_559EC12468D116245D704246CB34AE0728SearchToBrowseBarPopAnimator";
    // With the search field in the tab bar the page's own is see-through, and its stand-ins stay so.
    if (!SGHidden(SGRKeyBottomSearch) && NSClassFromString(push) && NSClassFromString(pop)) {
        %init(SGRSearchTransition, SGRSearchPush = NSClassFromString(push), SGRSearchPop = NSClassFromString(pop));
    }
    SGRequireClasses(@[@"_TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button8Tertiary", @"SPTEncoreIconView", push, pop]);
}

// The field is a proxy for the existing native Browse button. Focus, query,
// results and keyboard remain Spotify's own; no alternate data path.
static char kSearchPillGlassKey, kSearchPillDimKey, kSearchPillFilmKey;
@implementation SGRBrowseSearchPill {
    UIImageView *_icon;
    UILabel *_prompt;
    UIView *_glass;
    BOOL _presented;
    NSUInteger _presentationEpoch;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    _icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"]];
    _icon.isAccessibilityElement = NO;
    _icon.tintColor = UIColor.whiteColor;
    _icon.contentMode = UIViewContentModeScaleAspectFit;
    _icon.userInteractionEnabled = NO;
    [self addSubview:_icon];
    _prompt = [UILabel new];
    _prompt.font = [UIFont systemFontOfSize:15];
    _prompt.textColor = [UIColor colorWithWhite:1 alpha:0.70];
    _prompt.lineBreakMode = NSLineBreakByTruncatingTail;
    _prompt.userInteractionEnabled = NO;
    [self addSubview:_prompt];
    [self addTarget:self action:@selector(openSearch) forControlEvents:UIControlEventTouchUpInside];
    self.hidden = YES;
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    // Match the card's material rather than the generic prominent button film.
    _glass = SGGlassFor(self, &kSearchPillGlassKey);
    SGRTintBarGlass(_glass);
    _glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    _glass.frame = self.bounds;
    CGFloat radius = MIN(CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds)) / 2;
    SGShapeGlass(_glass, radius, YES);
    _glass.layer.cornerCurve = kCACornerCurveCircular;
    if (SGBelowiOS26()) {
        SGRDarkenGlass(_glass, &kSearchPillDimKey, radius, SGUseLegacyGlass() ? 0.63 : SGRBarDim);
        UIView *film = SGRGlassFilm(self, &kSearchPillFilmKey, _glass, radius);
        film.layer.cornerCurve = kCACornerCurveCircular;
        film.backgroundColor = SGUseLegacyGlass() ? [UIColor colorWithWhite:1 alpha:0.05] : SGRGlassFilmColor();
    }
    [self bringSubviewToFront:_icon];
    [self bringSubviewToFront:_prompt];
    CGFloat height = CGRectGetHeight(self.bounds), width = CGRectGetWidth(self.bounds);
    BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _icon.frame = CGRectMake(width < 100 ? (width-20)/2 : rtl ? width-34 : 14, (height - 20)/2, 20, 20);
    _prompt.frame = CGRectMake(rtl ? 16 : 42, 0, MAX(0, width - 58), height);
}
- (void)openSearch {
    UIView *source = self.source;
    if (!source || source != SGRLegacyBrowseSearchField()) return;
    SGRLegacyBeginSearchInputTransition(self);
    // Forward the existing target/action directly; no need to flash the
    // hidden stock Browse button just to trigger navigation.
    forwardTap(source);
}
- (void)showGlyph:(BOOL)show { _icon.alpha = show ? 1 : 0; }
- (void)showPrompt:(BOOL)show {
    // The borrowed capsule remains the focused field's glass and magnifier.
    _icon.alpha = 1;
    _prompt.alpha = show ? 1 : 0;
}
- (void)updateSource:(UIView *)source frame:(CGRect)frame from:(CGRect)collapsed {
    if (SGRLegacySearchTransitionOwnsPill(self)) return;
    self.source = source;
    if (!source) {
        if (!_presented) return;
        _presented = NO;
        NSUInteger epoch = ++_presentationEpoch;
        self.userInteractionEnabled = NO;
        void (^finish)(void) = ^{
            if (self->_presentationEpoch != epoch) return;
            SGRShowGlass(self->_glass, NO);
            self.hidden = YES;
        };
        NSTimeInterval duration = UIView.inheritedAnimationDuration;
        if (duration > 0 && !SGRReduceMotion() && !CGRectIsEmpty(collapsed)) {
            // Inherit the row's spring. A nested 250ms animator used to finish
            // before the leading circle and player reached their destination.
            self.frame = collapsed;
            [self setNeedsLayout];
            self->_prompt.alpha = 0;
            self.alpha = 0;
            [self layoutIfNeeded];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), finish);
        } else {
            _prompt.alpha = 0;
            finish();
        }
        return;
    }
    NSString *title = labelIn(source).text ?: source.accessibilityLabel;
    _prompt.text = title.length ? title : NSLocalizedString(@"Search", nil);
    self.accessibilityLabel = _prompt.text;
    if (!_presented) {
        _presented = YES;
        ++_presentationEpoch;
        BOOL wasHidden = self.hidden;
        [UIView performWithoutAnimation:^{
            self.hidden = NO;
            if (wasHidden) self.frame = CGRectIsEmpty(collapsed) ? frame : collapsed;
            self->_prompt.alpha = 0;
            [self layoutIfNeeded];
            SGRShowGlass(self->_glass, YES);
        }];
    }
    self.userInteractionEnabled = YES;
    self.alpha = 1;
    if (!CGRectEqualToRect(self.frame, frame)) self.frame = frame;
    _prompt.alpha = CGRectGetWidth(frame) >= 100 ? 1 : 0;
    [self setNeedsLayout];
    [self layoutIfNeeded];
}
@end

void SGRLegacySearchPillShowsPrompt(UIView *pill, BOOL show) {
    if ([pill isKindOfClass:SGRBrowseSearchPill.class]) [(SGRBrowseSearchPill *)pill showPrompt:show];
}

void SGRLegacySearchPillShowsGlyph(UIView *pill, BOOL show) {
    if ([pill isKindOfClass:SGRBrowseSearchPill.class]) [(SGRBrowseSearchPill *)pill showGlyph:show];
}
