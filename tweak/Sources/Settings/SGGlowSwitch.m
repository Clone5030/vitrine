#import "SGGlowSwitch.h"
#import "SGMotion.h"
#import "Core/SGLanguage.h"
#import "Core/SGViewTree.h"

static const CGFloat kWidth = 56, kHeight = 32, kKnobInset = 3, kKnobStretch = 5;
static const CGFloat kRimWidth = 2, kGlowWidth = 5, kGlowRadius = 6, kGlowBleed = 14;
static const CFTimeInterval kTurn = 4;   // seconds for the rainbow to go round once
static NSString *const kTurnKey = @"turn";
// The last turn asked for. A page puts a new switch in the place of the old one as it reloads, and the new one goes on with it.
static CFTimeInterval sg_turnBegan = -kTurn;

@interface CAFilter : NSObject
+ (instancetype)filterWithType:(NSString *)type;
@end

// Around the capsule the way a conic gradient runs, starting and ending on the same pink so the turn
// has no seam.
static NSArray *rainbow(void) {
    static NSArray *colors;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *list = [NSMutableArray array];
        for (NSNumber *rgb in @[@0xFF375F, @0xFF9F0A, @0xFFD60A, @0x30D158, @0x64D2FF, @0x0A84FF, @0xBF5AF2, @0xFF375F]) {
            uint32_t v = rgb.unsignedIntValue;
            [list addObject:(id)[UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0 blue:(v & 0xFF) / 255.0 alpha:1].CGColor];
        }
        colors = list;
    });
    return colors;
}

static CAGradientLayer *newRainbow(void) {
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.type = kCAGradientLayerConic;
    gradient.colors = rainbow();
    gradient.startPoint = CGPointMake(0.5, 0.5);
    gradient.endPoint = CGPointMake(0.5, 0);
    return gradient;
}

static CAShapeLayer *newStroke(CGFloat width) {
    CAShapeLayer *stroke = [CAShapeLayer layer];
    stroke.fillColor = UIColor.clearColor.CGColor;
    stroke.strokeColor = UIColor.blackColor.CGColor;
    stroke.lineWidth = width;
    return stroke;
}

// nil where the system has no such filter.
static CAFilter *newBlur(CGFloat radius) {
    Class filter = NSClassFromString(@"CAFilter");
    CAFilter *blur = [filter respondsToSelector:@selector(filterWithType:)] ? [filter filterWithType:@"gaussianBlur"] : nil;
    [blur setValue:@(radius) forKey:@"inputRadius"];
    return blur;
}

@implementation SGGlowRing {
    CALayer *_rim, *_glow, *_glowShape, *_wash;
    CAShapeLayer *_rimMask, *_glowMask, *_washMask;
    CAGradientLayer *_rimColors, *_glowColors, *_washColors;
    CGRect _lastBounds;
}

+ (void)turnOnce {
    if (CACurrentMediaTime() < sg_turnBegan + kTurn) return;   // the one under way is this one, or the colors would jump
    sg_turnBegan = CACurrentMediaTime();
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;

    // The rainbow washed faintly over the inside.
    _wash = [CALayer layer];
    _washMask = [CAShapeLayer layer];
    _wash.mask = _washMask;
    _washColors = newRainbow();
    [_wash addSublayer:_washColors];
    [self.layer addSublayer:_wash];

    // The glow: the rainbow cut to a wide stroke, blurred as a whole, in a layer larger than the view
    // so the blur has room to spread.
    _glow = [CALayer layer];
    _glowShape = [CALayer layer];
    _glowMask = newStroke(kGlowWidth);
    _glowShape.mask = _glowMask;
    _glowColors = newRainbow();
    [_glowShape addSublayer:_glowColors];
    [_glow addSublayer:_glowShape];
    CAFilter *blur = newBlur(kGlowRadius);
    if (blur) _glow.filters = @[blur];
    [self.layer addSublayer:_glow];

    _rim = [CALayer layer];
    _rimMask = newStroke(kRimWidth);
    _rim.mask = _rimMask;
    _rimColors = newRainbow();
    [_rim addSublayer:_rimColors];
    [self.layer addSublayer:_rim];

    [self paint];
    return self;
}

- (void)setCornerRadius:(CGFloat)radius {
    if (radius == _cornerRadius) return;
    _cornerRadius = radius;
    _lastBounds = CGRectNull;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (CGRectEqualToRect(bounds, _lastBounds)) return;
    _lastBounds = bounds;
    UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, kRimWidth / 2, kRimWidth / 2) cornerRadius:self.cornerRadius];
    // A square the outline's diagonal across, so the colors cover the rim at every angle of the turn.
    CGFloat side = ceil(hypot(bounds.size.width, bounds.size.height)) + 2;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _rim.frame = bounds;
    _rimMask.frame = bounds;
    _rimMask.path = outline.CGPath;
    // The turning layers are placed by bounds and position: their frame means nothing mid-turn.
    _rimColors.bounds = CGRectMake(0, 0, side, side);
    _rimColors.position = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    _wash.frame = bounds;
    _washMask.frame = bounds;
    _washMask.path = outline.CGPath;
    // Larger by what the blur fades at its edges.
    _washColors.bounds = CGRectMake(0, 0, side + self.washBlur * 6, side + self.washBlur * 6);
    _washColors.position = _rimColors.position;

    _glow.frame = CGRectInset(bounds, -kGlowBleed, -kGlowBleed);
    _glowShape.frame = _glow.bounds;
    _glowMask.frame = _glow.bounds;
    UIBezierPath *glowPath = [outline copy];
    [glowPath applyTransform:CGAffineTransformMakeTranslation(kGlowBleed, kGlowBleed)];
    _glowMask.path = glowPath.CGPath;
    _glowColors.bounds = _rimColors.bounds;
    _glowColors.position = CGPointMake(_rimColors.position.x + kGlowBleed, _rimColors.position.y + kGlowBleed);
    [CATransaction commit];
}

- (void)setBright:(BOOL)bright {
    _bright = bright;
    [self paint];
}

// On the colors and not on the wash, so its mask keeps a sharp edge.
- (void)setWashBlur:(CGFloat)radius {
    if (radius == _washBlur) return;
    _washBlur = radius;
    CAFilter *blur = radius > 0 ? newBlur(radius) : nil;
    _washColors.filters = blur ? @[blur] : nil;
    _lastBounds = CGRectNull;
    [self setNeedsLayout];
}

- (void)setStill:(BOOL)still {
    _still = still;
    [self updateMotion];
}

- (void)paint {
    BOOL bright = self.bright;
    _wash.opacity = bright ? 0.3 : 0.16;
    _rim.opacity = bright ? 1 : 0.6;
    _glow.opacity = UIAccessibilityIsReduceTransparencyEnabled() ? 0 : bright ? 0.9 : 0.45;
    [self updateMotion];
}

- (void)updateMotion {
    BOOL endless = SGFlag(SGKeyMotionRainbow, NO);
    BOOL moving = (endless || CACurrentMediaTime() < sg_turnBegan + kTurn) && self.window && !self.still && !UIAccessibilityIsReduceMotionEnabled() && !SGLowPowerStills();
    for (CAGradientLayer *colors in @[_rimColors, _glowColors, _washColors]) {
        CAAnimation *running = [colors animationForKey:kTurnKey];
        CFTimeInterval began = [colors convertTime:sg_turnBegan fromLayer:nil];
        if (moving && running && (endless ? running.repeatCount > 1 : running.repeatCount <= 1 && fabs(running.beginTime - began) < 0.01)) continue;
        [colors removeAnimationForKey:kTurnKey];
        if (!moving) continue;
        // It ends where it began, so the colors rest as they were.
        CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        turn.fromValue = @0;
        turn.toValue = @(M_PI * 2);
        turn.duration = kTurn;
        if (endless) {
            turn.repeatCount = HUGE_VALF;
            turn.removedOnCompletion = NO;   // it goes on after the background
        } else {
            turn.beginTime = began;
            turn.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        }
        // A turn this slow needs no more than the display's base rate (SGMarquee does the same): each frame of it
        // is the blur and three masks drawn again.
        turn.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
        [colors addAnimation:turn forKey:kTurnKey];
    }
}

// Painted on the way back to the app, for a Reduce Transparency changed meanwhile.
- (void)didMoveToWindow {
    [super didMoveToWindow];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[UIApplicationWillEnterForegroundNotification, NSProcessInfoPowerStateDidChangeNotification, SGMotionChangedNotification]) [center removeObserver:self name:name object:nil];
    if (self.window) {
        [center addObserver:self selector:@selector(paint) name:UIApplicationWillEnterForegroundNotification object:nil];
        [center addObserver:self selector:@selector(updateMotionSoon) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(updateMotion) name:SGMotionChangedNotification object:nil];
    }
    [self updateMotion];
}

// The power state is reported off the main thread.
- (void)updateMotionSoon {
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateMotion]; });
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

@end

@implementation SGGlowSwitch {
    CAShapeLayer *_track;
    SGGlowRing *_ring;
    UIView *_knob;
    UIImpactFeedbackGenerator *_haptic;
    BOOL _pressed;
    CGRect _lastBounds;
    CGRect _lastKnobBounds;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:CGRectMake(frame.origin.x, frame.origin.y, kWidth, kHeight)])) return nil;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    if (@available(iOS 17.0, *)) self.accessibilityTraits = UIAccessibilityTraitToggleButton;

    _track = [CAShapeLayer layer];
    [self.layer addSublayer:_track];

    _ring = [[SGGlowRing alloc] initWithFrame:self.bounds];
    [self addSubview:_ring];
    _ring.alpha = 0;

    _knob = [UIView new];
    _knob.userInteractionEnabled = NO;
    _knob.backgroundColor = UIColor.whiteColor;
    _knob.layer.shadowColor = UIColor.blackColor.CGColor;
    _knob.layer.shadowOpacity = 0.3;
    _knob.layer.shadowRadius = 3;
    _knob.layer.shadowOffset = CGSizeMake(0, 1);
    [self addSubview:_knob];

    _haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [self paint];
    return self;
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(kWidth, kHeight);
}

- (CGSize)sizeThatFits:(CGSize)size {
    return CGSizeMake(kWidth, kHeight);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (!CGRectEqualToRect(bounds, _lastBounds)) {
        _lastBounds = bounds;
        UIBezierPath *capsule = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, kRimWidth / 2, kRimWidth / 2) cornerRadius:bounds.size.height / 2];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _track.frame = bounds;
        _track.path = capsule.CGPath;
        [CATransaction commit];
        _ring.cornerRadius = bounds.size.height / 2;
        _ring.frame = bounds;
    }

    [self placeKnob];
}

- (void)placeKnob {
    CGFloat side = self.bounds.size.height - kKnobInset * 2;
    CGFloat width = side + (_pressed ? kKnobStretch : 0);
    CGFloat x = self.on ? self.bounds.size.width - kKnobInset - width : kKnobInset;
    CGRect frame = SGMirrored(self, CGRectMake(x, kKnobInset, width, side));
    if (!CGRectEqualToRect(_knob.frame, frame)) _knob.frame = frame;
    _knob.layer.cornerRadius = side / 2;
    CGRect knobBounds = _knob.bounds;
    if (!CGRectEqualToRect(knobBounds, _lastKnobBounds)) {
        _lastKnobBounds = knobBounds;
        _knob.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:knobBounds cornerRadius:side / 2].CGPath;
    }
}

// Colors for the state. Off it is a plain grey rim with no color, so it reads as off; on the rainbow comes in full,
// glow and all.
- (void)paint {
    BOOL on = self.on;
    _track.fillColor = [UIColor colorWithWhite:on ? 0.08 : 0.12 alpha:1].CGColor;
    _track.lineWidth = kRimWidth;
    _track.strokeColor = on ? UIColor.clearColor.CGColor : [UIColor colorWithWhite:0.5 alpha:1].CGColor;
    _ring.bright = on;
    _ring.still = !on;   // not seen off, so nothing turns
    _knob.alpha = self.enabled ? 1 : 0.5;
    self.alpha = self.enabled ? 1 : 0.4;
    self.accessibilityValue = SGL(on ? @"On" : @"Off");
}

- (void)setOn:(BOOL)on {
    [self setOn:on animated:NO];
}

- (void)setOn:(BOOL)on animated:(BOOL)animated {
    _on = on;
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        [CATransaction begin];
        [CATransaction setDisableActions:!animated];
        [self paint];
        [CATransaction commit];
        _ring.alpha = on;
        [self placeKnob];
        return;
    }
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.3];
    [self paint];
    [CATransaction commit];
    [UIView animateWithDuration:0.3 animations:^{ self->_ring.alpha = on; }];
    [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        [self placeKnob];
    } completion:nil];
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    [self paint];
}

- (void)setPressed:(BOOL)pressed {
    if (pressed == _pressed) return;
    _pressed = pressed;
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut animations:^{
        [self placeKnob];
    } completion:nil];
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [_haptic prepare];
    [self setPressed:YES];
    return YES;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self setPressed:NO];
    if (touch && CGRectContainsPoint(CGRectInset(self.bounds, -16, -16), [touch locationInView:self])) [self flip];
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [self setPressed:NO];
}

- (BOOL)accessibilityActivate {
    [self flip];
    return YES;
}

- (void)flip {
    if (!self.on) [SGGlowRing turnOnce];
    [self setOn:!self.on animated:YES];
    [_haptic impactOccurred];
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

@end
