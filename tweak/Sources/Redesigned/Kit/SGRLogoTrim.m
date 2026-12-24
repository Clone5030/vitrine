#import "Core/SGCore.h"
#import "Core/SGLanguage.h"
#import "SGRLogoTrim.h"

static const CGFloat kInset = 14, kReach = 30, kCornerLength = 18;
static const CGFloat kLeast = 0.05;   // of a side, that stays shown
static const CGFloat kStep = 0.02;    // of VoiceOver's

typedef NS_OPTIONS(NSUInteger, Edge) { EdgeLeft = 1, EdgeRight = 2, EdgeTop = 4, EdgeBottom = 8 };

static CGRect movedEdges(CGRect trim, NSUInteger edges, CGFloat dx, CGFloat dy) {
    CGFloat left = CGRectGetMinX(trim), right = CGRectGetMaxX(trim), top = CGRectGetMinY(trim), bottom = CGRectGetMaxY(trim);
    if (edges & EdgeLeft) left = MIN(right - kLeast, MAX(0, left + dx));
    if (edges & EdgeRight) right = MAX(left + kLeast, MIN(1, right + dx));
    if (edges & EdgeTop) top = MIN(bottom - kLeast, MAX(0, top + dy));
    if (edges & EdgeBottom) bottom = MAX(top + kLeast, MIN(1, bottom + dy));
    return CGRectMake(left, top, right - left, bottom - top);
}

// One edge for VoiceOver: a swipe up shows more of the picture there, one down less.
@interface SGRLogoEdge : UIAccessibilityElement
@property (nonatomic, copy) void (^moved)(CGFloat outward);
@end
@implementation SGRLogoEdge
- (void)accessibilityIncrement { self.moved(kStep); }
- (void)accessibilityDecrement { self.moved(-kStep); }
@end

@interface SGRLogoTrimView () <UIGestureRecognizerDelegate>
@end

@implementation SGRLogoTrimView {
    UIImageView *_image;
    CAShapeLayer *_shade, *_frame, *_corners;
    NSUInteger _held;    // the edges under the finger; all four move the frame
    CGRect _from;        // the trim as the finger went down
    NSArray<SGRLogoEdge *> *_edges;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    // Halfway, so that a black logo and a white one both read.
    self.backgroundColor = [UIColor colorWithWhite:0.38 alpha:1];
    self.clipsToBounds = YES;
    _image = [UIImageView new];
    [self addSubview:_image];
    _shade = [CAShapeLayer layer];
    _shade.fillRule = kCAFillRuleEvenOdd;
    _shade.fillColor = [UIColor colorWithWhite:0 alpha:0.6].CGColor;
    _frame = [CAShapeLayer layer];
    _corners = [CAShapeLayer layer];
    for (CAShapeLayer *line in @[_frame, _corners]) {
        line.fillColor = nil;
        line.strokeColor = UIColor.whiteColor.CGColor;
    }
    _frame.lineWidth = 1;
    _corners.lineWidth = 4;
    _corners.lineCap = kCALineCapRound;
    for (CAShapeLayer *layer in @[_shade, _frame, _corners]) {
        layer.actions = @{@"path": NSNull.null};
        [self.layer addSublayer:layer];
    }
    _trim = CGRectMake(0, 0, 1, 1);
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
    pan.delegate = self;
    pan.maximumNumberOfTouches = 1;
    [self addGestureRecognizer:pan];
    return self;
}

- (void)setPicture:(UIImage *)picture {
    _picture = picture;
    _image.image = picture;
    [self setNeedsLayout];
}

- (void)setTrim:(CGRect)trim {
    _trim = trim;
    [self setNeedsLayout];
}

- (CGRect)shown {
    CGRect all = _image.frame;
    return CGRectMake(all.origin.x + _trim.origin.x * all.size.width, all.origin.y + _trim.origin.y * all.size.height,
                      _trim.size.width * all.size.width, _trim.size.height * all.size.height);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = _picture.size;
    CGRect room = CGRectInset(self.bounds, kInset, kInset);
    if (size.width <= 0 || size.height <= 0 || CGRectIsEmpty(room)) return;
    CGFloat scale = MIN(room.size.width / size.width, room.size.height / size.height);
    size = CGSizeMake(size.width * scale, size.height * scale);
    _image.frame = CGRectMake(CGRectGetMidX(room) - size.width / 2, CGRectGetMidY(room) - size.height / 2, size.width, size.height);

    CGRect shown = [self shown];
    UIBezierPath *shade = [UIBezierPath bezierPathWithRect:self.bounds];
    [shade appendPath:[UIBezierPath bezierPathWithRect:shown]];
    _shade.path = shade.CGPath;
    _frame.path = [UIBezierPath bezierPathWithRect:shown].CGPath;
    UIBezierPath *corners = [UIBezierPath bezierPath];
    CGFloat across = MIN(kCornerLength, shown.size.width / 3), down = MIN(kCornerLength, shown.size.height / 3);
    for (int i = 0; i < 4; i++) {
        CGFloat x = i % 2 ? CGRectGetMaxX(shown) : CGRectGetMinX(shown), y = i / 2 ? CGRectGetMaxY(shown) : CGRectGetMinY(shown);
        [corners moveToPoint:CGPointMake(x + (i % 2 ? -across : across), y)];
        [corners addLineToPoint:CGPointMake(x, y)];
        [corners addLineToPoint:CGPointMake(x, y + (i / 2 ? -down : down))];
    }
    _corners.path = corners.CGPath;
}

#pragma mark - a finger

// The edges within reach of the point, the nearer one of two; inside the frame and near none, all of them.
- (NSUInteger)edgesAt:(CGPoint)point {
    CGRect shown = [self shown];
    if (!CGRectContainsPoint(CGRectInset(shown, -kReach, -kReach), point)) return 0;
    CGFloat left = fabs(point.x - CGRectGetMinX(shown)), right = fabs(point.x - CGRectGetMaxX(shown));
    CGFloat top = fabs(point.y - CGRectGetMinY(shown)), bottom = fabs(point.y - CGRectGetMaxY(shown));
    // Inside a small frame the reach is a third of it, so that its middle still moves it.
    BOOL inside = CGRectContainsPoint(shown, point);
    CGFloat across = inside ? MIN(kReach, shown.size.width / 3) : kReach, down = inside ? MIN(kReach, shown.size.height / 3) : kReach;
    NSUInteger edges = 0;
    if (MIN(left, right) <= across) edges |= left < right ? EdgeLeft : EdgeRight;
    if (MIN(top, bottom) <= down) edges |= top < bottom ? EdgeTop : EdgeBottom;
    return edges ?: EdgeLeft | EdgeRight | EdgeTop | EdgeBottom;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (![recognizer isKindOfClass:UIPanGestureRecognizer.class] || recognizer.view != self) return [super gestureRecognizerShouldBegin:recognizer];
    CGPoint moved = [(UIPanGestureRecognizer *)recognizer translationInView:self], now = [recognizer locationInView:self];
    return [self edgesAt:CGPointMake(now.x - moved.x, now.y - moved.y)] != 0;
}

// The list and the sheet around this view wait for it: a finger on the frame moves neither.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return [other isKindOfClass:UIPanGestureRecognizer.class];
}

- (void)panned:(UIPanGestureRecognizer *)pan {
    CGPoint moved = [pan translationInView:self];
    CGSize all = _image.frame.size;
    if (all.width <= 0 || all.height <= 0) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        CGPoint now = [pan locationInView:self];
        _held = [self edgesAt:CGPointMake(now.x - moved.x, now.y - moved.y)];
        _from = _trim;
    }
    CGFloat dx = moved.x / all.width, dy = moved.y / all.height;
    if (_held == (EdgeLeft | EdgeRight | EdgeTop | EdgeBottom)) {
        CGRect trim = _from;
        trim.origin.x = MIN(1 - trim.size.width, MAX(0, trim.origin.x + dx));
        trim.origin.y = MIN(1 - trim.size.height, MAX(0, trim.origin.y + dy));
        self.trim = trim;
    } else {
        self.trim = movedEdges(_from, _held, dx, dy);
    }
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        if (self.changed) self.changed(_trim);
    }
}

#pragma mark - VoiceOver

- (NSArray *)accessibilityElements {
    if (!_edges) {
        NSMutableArray *edges = [NSMutableArray array];
        NSArray<NSString *> *names = @[SGL(@"Left edge"), SGL(@"Right edge"), SGL(@"Top edge"), SGL(@"Bottom edge")];
        for (NSUInteger i = 0; i < 4; i++) {
            SGRLogoEdge *edge = [[SGRLogoEdge alloc] initWithAccessibilityContainer:self];
            edge.accessibilityLabel = names[i];
            edge.accessibilityTraits = UIAccessibilityTraitAdjustable;
            __weak SGRLogoTrimView *weakSelf = self;
            edge.moved = ^(CGFloat outward) {
                SGRLogoTrimView *view = weakSelf;
                if (!view) return;
                CGFloat by = i % 2 ? outward : -outward;
                view.trim = movedEdges(view.trim, 1 << i, by, by);
                [view placeEdges];
                if (view.changed) view.changed(view.trim);
            };
            [edges addObject:edge];
        }
        _edges = edges;
    }
    [self placeEdges];
    return _edges;
}

- (void)placeEdges {
    CGRect shown = [self shown];
    CGFloat cut[] = {CGRectGetMinX(_trim), 1 - CGRectGetMaxX(_trim), CGRectGetMinY(_trim), 1 - CGRectGetMaxY(_trim)};
    for (NSUInteger i = 0; i < 4; i++) {
        CGRect frame = CGRectInset(shown, -8, -8);
        if (i < 2) frame = CGRectMake((i ? CGRectGetMaxX(shown) : CGRectGetMinX(shown)) - 12, shown.origin.y, 24, shown.size.height);
        else frame = CGRectMake(shown.origin.x, (i == 3 ? CGRectGetMaxY(shown) : CGRectGetMinY(shown)) - 12, shown.size.width, 24);
        _edges[i].accessibilityFrameInContainerSpace = frame;
        _edges[i].accessibilityValue = [NSString stringWithFormat:SGL(@"%.0f%% cut off"), cut[i] * 100];
    }
}

@end
