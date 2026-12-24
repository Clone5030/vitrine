#import "SGRDiscView.h"
#import "Core/SGCore.h"
#import "SGRHeaderInfo.h"
#import "SGRTokens.h"

// Shares of the disc's diameter, near a real one's: 120 mm across, a 15 mm hole, printed from about 40 mm out.
static const CGFloat kRecordHole = 0.04, kLabel = 0.36;
static const CGFloat kHole = 0.125, kStackRing = 0.21, kSilver = 0.28, kPrint = 0.34, kRim = 0.975;
// How far the highlight and the reflections turn each way with the phone's tilt, in radians: against each other, so the
// light shimmers where they cross.
static const CGFloat kShineTilt = 0.7, kSheenTilt = -1.1;
// The reflections' turn for each point scrolled, in radians, and the smallest turn written.
static const CGFloat kTurn = 0.012, kTurnStep = M_PI / 360;
// The disc's diameter against the square's side, how much of the disc shows beside the square, and the least left
// to the page's sides.
static const CGFloat kDiscSize = 0.92, kDiscShows = 0.52, kDiscMargin = 16;

CGFloat SGRDiscCoverSide(CGFloat width, CGFloat safeTop) {
    return SGRSpotifyCoverSide(width) - MAX(0, safeTop - 29);
}

CGRect SGRDiscBeside(CGRect *square, CGFloat width) {
    CGFloat across = square->size.width * kDiscSize;
    CGFloat shows = MAX(0, MIN(across * kDiscShows, width - square->size.width - 2 * kDiscMargin));
    square->origin.x -= shows / 2;
    return CGRectMake(CGRectGetMaxX(*square) + shows - across, CGRectGetMidY(*square) - across / 2, across, across);
}

static UIBezierPath *circle(CGRect bounds, CGFloat share) {
    CGFloat inset = bounds.size.width * (1 - share) / 2;
    return [UIBezierPath bezierPathWithOvalInRect:CGRectInset(bounds, inset, inset)];
}

static UIBezierPath *ring(CGRect bounds, CGFloat outer, CGFloat inner) {
    UIBezierPath *path = circle(bounds, outer);
    [path appendPath:circle(bounds, inner)];
    path.usesEvenOddFillRule = YES;
    return path;
}

static void fill(CGRect bounds, CGFloat outer, CGFloat inner, CGFloat white, CGFloat alpha) {
    [[UIColor colorWithWhite:white alpha:alpha] setFill];
    [ring(bounds, outer, inner) fill];
}

static void line(CGRect bounds, CGFloat share, CGFloat alpha) {
    [[UIColor colorWithWhite:1 alpha:alpha] setStroke];
    UIBezierPath *path = circle(CGRectInset(bounds, 0.5, 0.5), share);
    path.lineWidth = 1;
    [path stroke];
}

// A record: black and its grooves, open where the label lies.
static UIImage *record(CGRect bounds) {
    static UIImage *drawn;
    if (CGSizeEqualToSize(drawn.size, bounds.size)) return drawn;
    return drawn = [[[UIGraphicsImageRenderer alloc] initWithBounds:bounds] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        fill(bounds, 1, kLabel, 0.07, 1);
        for (CGFloat share = kLabel + 0.05; share < 0.96; share += 0.028) line(bounds, share, 0.09);
        line(bounds, 1, 0.3);
    }];
}

// Its label: the cover, round the spindle's hole. A picture of its own, so another cover, which Spotify hands over
// time after time as the page scrolls, draws only this.
static UIImage *label(CGRect bounds, UIImage *artwork) {
    return [[[UIGraphicsImageRenderer alloc] initWithBounds:bounds] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextSaveGState(context.CGContext);
        [ring(bounds, 1, kRecordHole / kLabel) addClip];
        CGSize size = artwork.size;
        CGFloat scale = MAX(bounds.size.width / size.width, bounds.size.height / size.height);
        CGSize filled = CGSizeMake(size.width * scale, size.height * scale);
        [artwork drawInRect:CGRectMake(CGRectGetMidX(bounds) - filled.width / 2, CGRectGetMidY(bounds) - filled.height / 2,
                                       filled.width, filled.height)];
        CGContextRestoreGState(context.CGContext);
        line(bounds, 1, 0.25);
    }];
}

// White light along a record's grooves, in two narrow lobes.
static UIImage *gloss(CGRect bounds) {
    static UIImage *drawn;
    if (CGSizeEqualToSize(drawn.size, bounds.size)) return drawn;
    return drawn = [[[UIGraphicsImageRenderer alloc] initWithBounds:bounds] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [ring(bounds, kRim, kLabel) addClip];
        CGContextSetBlendMode(context.CGContext, kCGBlendModeCopy);
        CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
        for (int degree = 0; degree < 360; degree++) {
            CGFloat from = degree * M_PI / 180, to = (degree + 2) * M_PI / 180;
            UIBezierPath *wedge = [UIBezierPath bezierPath];
            [wedge moveToPoint:center];
            [wedge addArcWithCenter:center radius:bounds.size.width / 2 startAngle:from endAngle:to clockwise:YES];
            [[UIColor colorWithWhite:1 alpha:0.24 * pow(fabs(cos(from - 1.8 * M_PI)), 24)] setFill];
            [wedge fill];
        }
    }];
}

static UIImage *face(CGRect bounds) {
    static UIImage *drawn;
    if (CGSizeEqualToSize(drawn.size, bounds.size)) return drawn;
    return drawn = [[[UIGraphicsImageRenderer alloc] initWithBounds:bounds] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        fill(bounds, kSilver, kHole, 0.8, 0.3);     // clear plastic, the page showing through
        fill(bounds, kPrint, kSilver, 0.78, 0.9);   // the silver band
        fill(bounds, 1, kRim, 0.85, 0.85);          // the rim
        CGContextSaveGState(context.CGContext);
        [ring(bounds, kRim, kPrint) addClip];
        // Bare silver where a disc has its print, lighter toward the top left.
        CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
        const CGFloat colors[] = {0.82, 1, 0.52, 1, 0.68, 1};
        CGGradientRef silver = CGGradientCreateWithColorComponents(gray, colors, NULL, 3);
        CGContextDrawLinearGradient(context.CGContext, silver, bounds.origin, CGPointMake(CGRectGetMaxX(bounds), CGRectGetMaxY(bounds)), 0);
        CGGradientRelease(silver);
        CGColorSpaceRelease(gray);
        CGContextRestoreGState(context.CGContext);
        line(bounds, kHole, 0.55);
        line(bounds, kStackRing, 0.35);
        line(bounds, kPrint, 0.5);
        line(bounds, 1, 0.5);
    }];
}

// Two soft lobes of light across the disc from each other, top left and bottom right, one degree at a time.
static UIImage *shine(CGRect bounds) {
    static UIImage *drawn;   // the last size's: every album's disc has the same
    if (CGSizeEqualToSize(drawn.size, bounds.size)) return drawn;
    return drawn = [[[UIGraphicsImageRenderer alloc] initWithBounds:bounds] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [ring(bounds, 1, kHole) addClip];
        // Each wedge replaces the half of the one before that it lies over, so no seam shows between them.
        CGContextSetBlendMode(context.CGContext, kCGBlendModeCopy);
        CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
        for (int degree = 0; degree < 360; degree++) {
            CGFloat from = degree * M_PI / 180, to = (degree + 2) * M_PI / 180;
            UIBezierPath *wedge = [UIBezierPath bezierPath];
            [wedge moveToPoint:center];
            [wedge addArcWithCenter:center radius:bounds.size.width / 2 startAngle:from endAngle:to clockwise:YES];
            [[UIColor colorWithWhite:1 alpha:0.34 * pow(fabs(cos(from - 1.25 * M_PI)), 10)] setFill];
            [wedge fill];
        }
    }];
}

// The colors a disc's grooves split light into, fanned out in the same two lobes and a narrower pair across them.
static UIImage *rainbow(CGRect bounds) {
    static UIImage *drawn;
    if (CGSizeEqualToSize(drawn.size, bounds.size)) return drawn;
    return drawn = [[[UIGraphicsImageRenderer alloc] initWithBounds:bounds] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [ring(bounds, kRim, kSilver) addClip];
        CGContextSetBlendMode(context.CGContext, kCGBlendModeCopy);
        CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
        for (int degree = 0; degree < 360; degree++) {
            CGFloat from = degree * M_PI / 180, to = (degree + 2) * M_PI / 180;
            UIBezierPath *wedge = [UIBezierPath bezierPath];
            [wedge moveToPoint:center];
            [wedge addArcWithCenter:center radius:bounds.size.width / 2 startAngle:from endAngle:to clockwise:YES];
            CGFloat light = 0.42 * pow(fabs(cos(from - 1.25 * M_PI)), 6) + 0.22 * pow(fabs(cos(from - 1.75 * M_PI)), 14);
            [[UIColor colorWithHue:(degree % 60) / 60.0 saturation:0.75 brightness:1 alpha:light] setFill];
            [wedge fill];
        }
    }];
}

// Turns a layer with the phone's tilt, either way. The system's own, so it needs no motion permission and runs nothing
// of ours.
static UIMotionEffectGroup *turning(CGFloat most) {
    NSMutableArray<UIMotionEffect *> *effects = [NSMutableArray array];
    for (NSNumber *type in @[@(UIInterpolatingMotionEffectTypeTiltAlongHorizontalAxis),
                             @(UIInterpolatingMotionEffectTypeTiltAlongVerticalAxis)]) {
        UIInterpolatingMotionEffect *effect = [[UIInterpolatingMotionEffect alloc] initWithKeyPath:@"layer.transform.rotation.z"
                                                                                             type:type.integerValue];
        effect.minimumRelativeValue = @(-most);
        effect.maximumRelativeValue = @(most);
        [effects addObject:effect];
    }
    UIMotionEffectGroup *group = [UIMotionEffectGroup new];
    group.motionEffects = effects;
    return group;
}

@implementation SGRDiscView {
    UIView *_sheen;   // holds the reflections: the tilt turns it, the scroll turns them inside it
    UIImageView *_face, *_label, *_rainbow, *_shine;   // _label: a record's
    BOOL _slid, _vinyl, _away;   // scrolled off the screen
    CGFloat _turn;
    UIMotionEffectGroup *_shineTilt, *_sheenTilt;
    CGSize _drawn;   // the size the two pictures were drawn at, zero when they are to be drawn again
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.hidden = YES;
    _vinyl = SGHidden(SGRKeyDiscVinyl);
    _face = [UIImageView new];
    _rainbow = [UIImageView new];
    _shine = [UIImageView new];
    [self addSubview:_face];
    _label = [UIImageView new];
    [self addSubview:_label];
    _sheen = [UIView new];
    [self addSubview:_sheen];
    [_sheen addSubview:_rainbow];
    [self addSubview:_shine];
    _shineTilt = turning(kShineTilt);
    _sheenTilt = turning(kSheenTilt);
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.35;
    self.layer.shadowRadius = 10;
    self.layer.shadowOffset = CGSizeMake(0, 6);
    return self;
}

- (void)setArtwork:(UIImage *)artwork {
    if (_artwork == artwork) return;
    _artwork = artwork;
    [self update];
    if (_vinyl && _drawn.width > 0) _label.image = label(_label.bounds, artwork);
    [self setNeedsLayout];
}

- (void)turnForScroll:(CGFloat)scrolled {
    if (self.hidden || !self.window || SGRReduceMotion()) return;
    CGRect shown = [self convertRect:self.bounds toView:nil];
    BOOL away = CGRectGetMaxY(shown) <= 0 || CGRectGetMinY(shown) >= self.window.bounds.size.height;
    if (away != _away) {
        _away = away;
        [self update];
    }
    if (away) return;
    CGFloat turn = round(scrolled * kTurn / kTurnStep) * kTurnStep;
    if (turn == _turn) return;
    _turn = turn;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _rainbow.transform = CGAffineTransformMakeRotation(turn);
    // A record's grooves are circles, so only its label shows a turn.
    _label.transform = CGAffineTransformMakeRotation(turn);
    [CATransaction commit];
}

- (void)setCovered:(BOOL)covered {
    if (_covered == covered) return;
    _covered = covered;
    [self update];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    _away = NO;   // the next scroll says
    [self update];
}

- (void)update {
    self.hidden = !_artwork || _covered;
    BOOL moves = self.window && !self.hidden && !_away && !SGRReduceMotion();
    _shine.motionEffects = moves ? @[_shineTilt] : @[];
    _sheen.motionEffects = moves ? @[_sheenTilt] : @[];
}

- (void)slideOutFrom:(CGFloat)x {
    if (_slid || !_artwork || !self.window || self.bounds.size.width < 1) return;
    _slid = YES;
    if (SGRReduceMotion()) return;
    CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
    slide.fromValue = @(x - self.center.x);
    slide.toValue = @0;
    slide.duration = 0.7;
    // After the page has come in.
    slide.beginTime = [self.layer convertTime:CACurrentMediaTime() fromLayer:nil] + 0.25;
    slide.fillMode = kCAFillModeBackwards;
    slide.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.23 :1 :0.32 :1];
    [self.layer addAnimation:slide forKey:@"slide"];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (!_artwork || bounds.size.width < 1 || CGSizeEqualToSize(bounds.size, _drawn)) return;
    _drawn = bounds.size;
    _shine.frame = bounds;
    _face.bounds = bounds;
    _face.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    // By bounds and center: they are turned.
    _sheen.bounds = bounds;
    _sheen.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    _rainbow.bounds = bounds;
    _rainbow.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    _rainbow.image = _vinyl ? gloss(bounds) : rainbow(bounds);
    _face.image = _vinyl ? record(bounds) : face(bounds);
    if (_vinyl) {
        CGFloat across = bounds.size.width * kLabel;
        _label.bounds = CGRectMake(0, 0, across, across);
        _label.center = _face.center;
        _label.image = label(_label.bounds, _artwork);
    }
    _shine.image = shine(bounds);
    _shine.alpha = _vinyl ? 0.35 : 1;   // a record takes less of the light
    // A path, so the shadow takes no offscreen pass.
    self.layer.shadowPath = circle(bounds, 1).CGPath;
}

@end
