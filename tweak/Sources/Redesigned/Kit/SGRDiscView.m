#import "SGRDiscView.h"
#import "SGRTokens.h"

// Shares of the disc's diameter, near a real one's: 120 mm across, a 15 mm hole, printed from about 40 mm out.
static const CGFloat kHole = 0.125, kStackRing = 0.21, kSilver = 0.28, kPrint = 0.34, kRim = 0.975;
// How far the highlight turns each way with the phone's tilt, in radians.
static const CGFloat kTilt = 0.4;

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

static UIImage *face(CGRect bounds, UIImage *artwork) {
    return [[[UIGraphicsImageRenderer alloc] initWithBounds:bounds] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        fill(bounds, kSilver, kHole, 0.8, 0.3);     // clear plastic, the page showing through
        fill(bounds, kPrint, kSilver, 0.78, 0.9);   // the silver band
        fill(bounds, 1, kRim, 0.85, 0.85);          // the rim
        CGContextSaveGState(context.CGContext);
        [ring(bounds, kRim, kPrint) addClip];
        CGSize size = artwork.size;
        CGFloat scale = MAX(bounds.size.width / size.width, bounds.size.height / size.height);
        CGSize filled = CGSizeMake(size.width * scale, size.height * scale);
        [artwork drawInRect:CGRectMake((bounds.size.width - filled.width) / 2, (bounds.size.height - filled.height) / 2,
                                       filled.width, filled.height)];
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

@implementation SGRDiscView {
    UIImageView *_face, *_shine;
    UIMotionEffectGroup *_tilt;
    CGSize _drawn;   // the size the two pictures were drawn at, zero when they are to be drawn again
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.hidden = YES;
    _face = [UIImageView new];
    _shine = [UIImageView new];
    [self addSubview:_face];
    [self addSubview:_shine];
    NSMutableArray<UIMotionEffect *> *effects = [NSMutableArray array];
    for (NSNumber *type in @[@(UIInterpolatingMotionEffectTypeTiltAlongHorizontalAxis),
                             @(UIInterpolatingMotionEffectTypeTiltAlongVerticalAxis)]) {
        UIInterpolatingMotionEffect *effect = [[UIInterpolatingMotionEffect alloc] initWithKeyPath:@"layer.transform.rotation.z"
                                                                                             type:type.integerValue];
        effect.minimumRelativeValue = @(-kTilt);
        effect.maximumRelativeValue = @(kTilt);
        [effects addObject:effect];
    }
    _tilt = [UIMotionEffectGroup new];
    _tilt.motionEffects = effects;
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
    _drawn = CGSizeZero;
    [self setNeedsLayout];
}

- (void)setCovered:(BOOL)covered {
    if (_covered == covered) return;
    _covered = covered;
    [self update];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self update];
}

- (void)update {
    self.hidden = !_artwork || _covered;
    _shine.motionEffects = self.window && !self.hidden && !SGRReduceMotion() ? @[_tilt] : @[];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (!_artwork || bounds.size.width < 1 || CGSizeEqualToSize(bounds.size, _drawn)) return;
    _drawn = bounds.size;
    _face.frame = _shine.frame = bounds;
    _face.image = face(bounds, _artwork);
    _shine.image = shine(bounds);
    // A path, so the shadow takes no offscreen pass.
    self.layer.shadowPath = circle(bounds, 1).CGPath;
}

@end
