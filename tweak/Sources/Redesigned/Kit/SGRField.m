#import "Core/SGCore.h"
#import "Settings/SGMotion.h"
#import "SGRField.h"
#import "SGRFlow.h"
#import "SGRFluid.h"
#import "SGRBridges.h"
#import "SGRPalette.h"
#import "SGRTokens.h"

static const CGFloat kFallbackHeight = 874;   // a window-less field sizes for an iPhone 17 Pro

// Where the color starts fading to black and where it is black, as shares of the window's height:
// the redesign is AMOLED throughout (SGRAmoled.x).
static const CGFloat kBlackFrom = 0.55, kBlackTo = 1;

// A page's fade instead (mainColor): it starts at the middle of the screen and stops at this much black, which takes a
// luminance of 0.08 to 0.05.
static const CGFloat kPageShadeFrom = 0.5, kPageShade = 0.21;

static CGFloat windowHeight(UIView *view) {
    CGFloat height = view.window.bounds.size.height;
    return height > 0 ? height : kFallbackHeight;
}

// The field paints on sublayers of its own rather than on the view's layer: a repaint hook only clears
// the paint of a view's own layer, so the neutral color cannot be taken for Spotify's base surface.
static NSDictionary *noActions(void) {
    static NSDictionary *none;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNull *off = NSNull.null;
        none = @{@"bounds": off, @"position": off, @"frame": off, @"contents": off, @"backgroundColor": off, @"hidden": off, @"locations": off};
    });
    return none;
}

const NSTimeInterval SGRFieldHoldLimit = 1.0;

// The veil over a held page: black, the redesign's field before a color arrives (SGRAmoled.x), painted on a
// sublayer for the reason the field is, so the repaint hook does not take it for Spotify's base surface.
@interface SGRFieldVeil : UIView
@end

@implementation SGRFieldVeil {
    CALayer *_paint;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    _paint = [CALayer layer];
    _paint.actions = noActions();
    _paint.backgroundColor = UIColor.blackColor.CGColor;
    [self.layer addSublayer:_paint];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _paint.frame = self.bounds;
}

@end

@implementation SGRArtworkField {
    SGRFieldVeil *_veil;
    CFTimeInterval _heldSince;
    BOOL _shown;   // the page has been shown once, and is never held again
    CALayer *_solid;
    CAGradientLayer *_black;
    CALayer *_backdrop;
    SGRFlowLayer *_flow;
    SGRFluidLayer *_fluidLayer;
    BOOL _watching;
    UIColor *_color;
    UIImage *_image;
    NSString *_identity;
    NSUInteger _generation;
    BOOL _read;
    BOOL _solidBlack;
    CALayer *_photoLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = NO;
    self.accessibilityElementsHidden = YES;
    _color = SGRNeutralField();

    _solid = [CALayer layer];
    _solid.actions = noActions();
    _solid.backgroundColor = _color.CGColor;
    [self.layer addSublayer:_solid];

    _black = [CAGradientLayer layer];
    _black.actions = noActions();
    _black.colors = @[(id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)UIColor.blackColor.CGColor];
    [self.layer addSublayer:_black];

    _backdrop = [CALayer layer];
    _backdrop.actions = noActions();
    _backdrop.contentsGravity = kCAGravityResize;
    _backdrop.hidden = YES;
    [self.layer addSublayer:_backdrop];
    return self;
}

- (void)setMainColor:(BOOL)mainColor {
    if (mainColor == _mainColor) return;
    _mainColor = mainColor;
    if (mainColor) _color = SGRPageColorFor(nil);
    _solid.backgroundColor = _color.CGColor;
    _black.colors = @[(id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)[UIColor colorWithWhite:0 alpha:mainColor ? kPageShade : 1].CGColor];
    [self setNeedsLayout];
}

- (UIColor *)fieldColor {
    return _solidBlack ? UIColor.blackColor : _color;
}

- (CGFloat)backdropHeightNow {
    return _backdropHeight > 0 ? _backdropHeight : windowHeight(self);
}

- (void)setBleed:(UIEdgeInsets)bleed {
    _bleed = bleed;
    [self setNeedsLayout];
}

- (void)setBackdropHeight:(CGFloat)height {
    _backdropHeight = height;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    UIEdgeInsets bleed = _bleed;
    CGRect painted = CGRectMake(-bleed.left, -bleed.top, bounds.size.width + bleed.left + bleed.right, bounds.size.height + bleed.top + bleed.bottom);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _solid.frame = painted;
    CGFloat height = windowHeight(self), total = MAX(1, painted.size.height);
    CGFloat from = height * (_mainColor ? kPageShadeFrom : kBlackFrom) + bleed.top;
    CGFloat to = MAX(from + 1, height * kBlackTo + bleed.top);
    _black.frame = painted;
    _black.locations = @[@(MIN(1, from / total)), @(MIN(1, to / total))];
    _backdrop.frame = CGRectMake(0, 0, bounds.size.width, [self backdropHeightNow]);
    _flow.frame = CGRectMake(0, 0, bounds.size.width, [self backdropHeightNow]);
    _fluidLayer.frame = painted;
    // The screen's part of it, so the copies turn about it and the shade ends at the screen's foot.
    _fluidLayer.visibleRect = CGRectMake(bleed.left, bleed.top, bounds.size.width, height);
    // The photo fills the screen's part only, the same rectangle, so neither the bleed nor a plane that grows as
    // the list scrolls enlarges it; the black field shows past it.
    _photoLayer.frame = CGRectMake(0, 0, bounds.size.width, height);
    _photoLayer.sublayers.firstObject.frame = _photoLayer.bounds;
    [CATransaction commit];
}

#pragma mark - the moving field

- (void)reloadArtworkIfNeeded {
    if (_solidBlack || !_image) return;
    UIImage *image = _image;
    NSString *identity = _identity;
    _image = nil;
    _identity = nil;
    [self setArtwork:image identity:identity animated:NO];
}

- (void)setFluid:(BOOL)fluid {
    if (fluid == _fluid) return;
    _fluid = fluid;
    _generation++;
    if (fluid) self.flows = NO;
    if (fluid && !_fluidLayer) {
        _fluidLayer = [SGRFluidLayer layer];
        [self.layer insertSublayer:_fluidLayer above:_solid];
    }
    // The fluid field is the whole picture, as the moving one is.
    _fluidLayer.hidden = !fluid || _covered;
    _black.hidden = fluid || _flows || _solidBlack;
    if (fluid) _backdrop.hidden = YES;
    if (fluid && _image) [_fluidLayer setArtwork:_image animated:NO];
    else if (!fluid && !_flows) [self reloadArtworkIfNeeded];
    [self watch];
    [self updateMotion];
    [self setNeedsLayout];
}

- (void)setFlows:(BOOL)flows {
    if (flows == _flows) return;
    _flows = flows;
    _generation++;
    if (flows) self.fluid = NO;
    if (flows && !_flow) {
        _flow = [SGRFlowLayer layer];
        _flow.hidden = YES;
        [self.layer insertSublayer:_flow above:_solid];
    }
    // The moving field is the whole picture: no still backdrop over it, no fade to black under it.
    _black.hidden = flows || _fluid || _solidBlack;
    if (flows) _backdrop.hidden = YES;
    else _flow.hidden = YES;
    if (flows || !_fluid) [self reloadArtworkIfNeeded];
    [self watch];
    [self updateMotion];
    [self setNeedsLayout];
}

- (void)setSolidBlack:(BOOL)black {
    if (black == _solidBlack) return;
    _solidBlack = black;
    if (black) {
        self.flows = NO;
        self.fluid = NO;
    }
    // A palette still being read lands on a field that no longer wants it.
    _generation++;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    // A color still fading in would show over the black.
    if (black) [_solid removeAnimationForKey:@"backgroundColor"];
    _solid.backgroundColor = black ? UIColor.blackColor.CGColor : _color.CGColor;
    _black.hidden = black || _fluid || _flows;
    if (black) _backdrop.hidden = YES;
    [CATransaction commit];
    [NSNotificationCenter.defaultCenter postNotificationName:SGRFieldColorChangedNotification object:self];
    [self reloadArtworkIfNeeded];
}

- (void)setPhoto:(UIImage *)photo {
    if (photo == _photo) return;
    _photo = photo;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (photo && !_photoLayer) {
        _photoLayer = [CALayer layer];
        _photoLayer.actions = noActions();
        _photoLayer.contentsGravity = kCAGravityResizeAspectFill;
        _photoLayer.masksToBounds = YES;
        // 50 % black: white text over a pure white picture then has 4:1, above the 3:1 of large and bold text.
        CALayer *veil = [CALayer layer];
        veil.actions = noActions();
        veil.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5].CGColor;
        [_photoLayer addSublayer:veil];
        [self.layer insertSublayer:_photoLayer above:_solid];
    }
    _photoLayer.contents = (__bridge id)photo.CGImage;
    _photoLayer.hidden = !photo;
    [CATransaction commit];
    [self setNeedsLayout];
}

- (void)setMotionHeld:(BOOL)held {
    if (held == _motionHeld) return;
    _motionHeld = held;
    [self updateMotion];
}

- (void)setCovered:(BOOL)covered {
    if (covered == _covered) return;
    _covered = covered;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fluidLayer.hidden = !_fluid || covered;
    [CATransaction commit];
    [self updateMotion];   // a hidden layer's endless turn is still run by the render server
}

- (void)watch {
    if (_watching || (!_flows && !_fluid)) return;
    _watching = YES;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationWillResignActiveNotification,
                                      NSProcessInfoPowerStateDidChangeNotification, UIAccessibilityReduceMotionStatusDidChangeNotification,
                                      SGRCoveringWindowDidChangeNotification]) {
        [center addObserver:self selector:@selector(updateMotionSoon) name:name object:nil];
    }
    [center addObserver:self selector:@selector(frameRateChanged) name:SGMotionChangedNotification object:nil];
    SGRObservePlayerTransition(self, ^(id owner) { [owner updateMotion]; }, ^(id owner) { [owner updateMotion]; });
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

// The power state is reported off the main thread.
- (void)updateMotionSoon {
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateMotion]; });
}

// The discs go on from where they are at the new rate (SGRKeyFlowSmooth).
- (void)frameRateChanged {
    _flow.moving = NO;
    [self updateMotion];
}

- (void)updateMotion {
    if (!_flow && !_fluidLayer) return;
    // A locked phone keeps the player in its window, so being in front counts as much as being in one.
    BOOL front = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    BOOL may = self.window && front && !SGRPlayerIsTransitioning() && !SGRReduceMotion()
            && !NSProcessInfo.processInfo.lowPowerModeEnabled && !_motionHeld && !_covered && !SGRCoveredByWindow(self);
    _fluidLayer.moving = may && _fluid;
    BOOL moving = may && _flows && !_flow.hidden;
    if (!_flow || moving == _flow.moving) return;
    _flow.moving = moving;
    static NSUInteger logged;
    if (logged++ < 6) SGLog(@"redesign kit: moving field %@", moving ? @"moves" : @"holds still");
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self updateMotion];
}

- (void)applyColor:(UIColor *)color animated:(BOOL)animated {
    if (!color || _solidBlack || CGColorEqualToColor(color.CGColor, _color.CGColor)) return;
    CALayer *shown = _solid.presentationLayer ?: _solid;
    id from = (__bridge id)shown.backgroundColor;
    _color = color;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _solid.backgroundColor = color.CGColor;
    [CATransaction commit];
    if (animated && from) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"backgroundColor"];
        fade.fromValue = from;
        // Read back rather than the color asked for: SGRAmoled.x may have swapped it for black.
        fade.toValue = (__bridge id)_solid.backgroundColor;
        fade.duration = SGRCrossfade;
        fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_solid addAnimation:fade forKey:@"backgroundColor"];
    }
    [NSNotificationCenter.defaultCenter postNotificationName:SGRFieldColorChangedNotification object:self];
}

- (void)setProvisionalColor:(UIColor *)color {
    if (_read || !color) return;
    [self applyColor:_mainColor ? SGRPageColorFor(color) : SGRFieldColorFor(color) animated:self.window != nil];
}

- (void)setArtwork:(UIImage *)image identity:(NSString *)identity animated:(BOOL)animated {
    if (!image || image == _image || (identity && [identity isEqualToString:_identity])) return;
    _image = image;
    _identity = [identity copy];
    if (_solidBlack) return;
    if (_fluid) [_fluidLayer setArtwork:image animated:animated && self.window != nil];
    NSUInteger generation = ++_generation;
    SGRPaletteRequest request = {CGSizeZero, NO, YES, _flows, _mainColor, _mainColor};
    if (_showsBackdrop && !_flows && !_fluid) request.backdropSize = CGSizeMake(self.bounds.size.width > 0 ? self.bounds.size.width : 402, [self backdropHeightNow]);
    __weak SGRArtworkField *weakSelf = self;
    [SGRPalette paletteForImage:image request:request completion:^(SGRPalette *palette) {
        SGRArtworkField *field = weakSelf;
        if (!field || !palette || generation != field->_generation) return;
        [field applyPalette:palette animated:animated && field.window != nil];
    }];
}

#pragma mark - holding a page

- (void)holdPage:(UIView *)page {
    if (_shown || _read || !page) return;
    if (!_veil) {
        _veil = [[SGRFieldVeil alloc] initWithFrame:page.bounds];
        _heldSince = CACurrentMediaTime();
        __weak SGRArtworkField *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(SGRFieldHoldLimit * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf sgr_showPage:@"the artwork took too long"];
        });
    }
    if (!CGRectEqualToRect(_veil.frame, page.bounds)) _veil.frame = page.bounds;
    // On top of everything the page holds but its pinned ⋯, which brings itself to the front on the header's
    // passes. Moved only when out of place: a move lays the page out again. The class is looked up by name so a
    // screen that has a field and no action row (the player) does not have to link SGRActionRow.m.
    static Class pinned;
    if (!pinned) pinned = NSClassFromString(@"SGRMirrorButton");
    NSArray<UIView *> *subviews = page.subviews;
    UIView *top = subviews.lastObject;
    if (pinned && [top isKindOfClass:pinned]) {
        if (subviews.count < 2 || subviews[subviews.count - 2] != _veil) [page insertSubview:_veil belowSubview:top];
    } else if (top != _veil) {
        [page addSubview:_veil];
    }
}

- (void)showPage {
    [self sgr_showPage:@"it has no artwork"];
}

- (void)sgr_showPage:(NSString *)why {
    if (_shown) return;
    _shown = YES;
    SGRFieldVeil *veil = _veil;
    _veil = nil;
    if (!veil) return;
    static NSUInteger logged;
    if (logged++ < 4) SGLog(@"redesign kit: page shown whole after %.0f ms, %@", (CACurrentMediaTime() - _heldSince) * 1000, why);
    SGRAnimate(SGRMotionFade, ^{ veil.alpha = 0; }, ^(BOOL finished) { [veil removeFromSuperview]; });
}

- (void)applyPalette:(SGRPalette *)palette animated:(BOOL)animated {
    _read = YES;
    // Under the veil the color goes in at once, and the page fades in with it.
    if (_veil) animated = NO;
    if (_flows && palette.flowColors) {
        [_flow setColors:palette.flowColors animated:animated && !_flow.hidden];
        _flow.hidden = NO;
        [self updateMotion];
        // Past the moving field's edges (the pull that dismisses the player) the color under it goes on.
        [self applyColor:_flow.baseColor animated:animated];
        return;
    }
    if (_showsBackdrop && !_flows && !_fluid && palette.backdrop) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (animated) {
            CATransition *fade = [CATransition animation];
            fade.type = kCATransitionFade;
            fade.duration = SGRCrossfade;
            [_backdrop addAnimation:fade forKey:@"contents"];
        }
        _backdrop.contents = (__bridge id)palette.backdrop.CGImage;
        _backdrop.hidden = NO;
        [CATransaction commit];
    }
    [self applyColor:palette.fieldColor animated:animated];
    [self sgr_showPage:@"its artwork was read"];
}

@end
