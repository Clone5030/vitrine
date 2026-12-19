#import "SGMarquee.h"

// Points a second the text moves at, the rest at each end, and the fade over the edge it runs past.
static const CGFloat kSpeed = 30, kFade = 16;
static const CFTimeInterval kRest = 2;
static NSString *const kScroll = @"sg.marquee";

@implementation SGMarqueeLabel {
    UILabel *_label;
    CAGradientLayer *_fade;
    CGFloat _scrolled;        // how far the running animation travels, 0 while still
    CGFloat _measuredWidth;   // cached label width, -1 when text or font changed
    CGFloat _lastWidth;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.clipsToBounds = YES;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitStaticText;
    _label = [UILabel new];
    [self addSubview:_label];
    _fade = [CAGradientLayer layer];
    _fade.colors = @[(id)UIColor.blackColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.clearColor.CGColor];
    _fade.startPoint = CGPointMake(0, 0.5);
    _fade.endPoint = CGPointMake(1, 0.5);
    _measuredWidth = -1;
    _lastWidth = -1;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(setNeedsLayout)
                                               name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (NSString *)text { return _label.text; }
- (UIFont *)font { return _label.font; }
- (UIColor *)textColor { return _label.textColor; }

- (void)setText:(NSString *)text {
    if ([text isEqualToString:_label.text]) return;
    _label.text = text;
    self.accessibilityLabel = text;
    _measuredWidth = -1;
    _scrolled = -1;   // starts over from its start
    [self setNeedsLayout];
}

- (void)setFont:(UIFont *)font {
    _label.font = font;
    _measuredWidth = -1;
    _scrolled = -1;
    [self setNeedsLayout];
}

- (void)setTextColor:(UIColor *)textColor {
    _label.textColor = textColor;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    // A view out of its window loses its animations; back in one, it scrolls again.
    _scrolled = -1;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    if (_measuredWidth < 0) _measuredWidth = ceil([_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width);
    CGFloat textWidth = _measuredWidth;
    CGFloat overflow = textWidth - size.width;
    BOOL scrolls = overflow > 0.5 && !UIAccessibilityIsReduceMotionEnabled() && self.window;
    _label.lineBreakMode = scrolls ? NSLineBreakByClipping : NSLineBreakByTruncatingTail;
    CGRect frame = CGRectMake(0, 0, scrolls ? textWidth : size.width, size.height);
    if (!CGRectEqualToRect(_label.frame, frame)) _label.frame = frame;

    CALayer *wantMask = scrolls ? _fade : nil;
    if (self.layer.mask != wantMask) self.layer.mask = wantMask;
    if (scrolls) {
        if (!CGRectEqualToRect(_fade.frame, self.bounds)) _fade.frame = self.bounds;
        if (size.width != _lastWidth) {
            _lastWidth = size.width;
            CGFloat edge = size.width > 0 ? MIN(kFade / size.width, 0.2) : 0;
            // The trailing edge fades, where the text runs on; its start stays crisp at rest.
            _fade.locations = @[@0, @(1 - edge), @1];
        }
    }

    CGFloat travel = scrolls ? overflow + kFade : 0;
    if (travel == _scrolled && [_label.layer animationForKey:kScroll]) return;
    _scrolled = travel;
    [_label.layer removeAnimationForKey:kScroll];
    if (!scrolls) return;
    CFTimeInterval glide = travel / kSpeed, total = 2 * (kRest + glide);
    CAKeyframeAnimation *scroll = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    scroll.values = @[@0, @0, @(-travel), @(-travel), @0];
    scroll.keyTimes = @[@0, @(kRest / total), @((kRest + glide) / total), @((2 * kRest + glide) / total), @1];
    scroll.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
    ];
    scroll.duration = total;
    scroll.repeatCount = HUGE_VALF;
    // A text's glide needs no more than the display's base rate.
    if (@available(iOS 15.0, *)) scroll.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    [_label.layer addAnimation:scroll forKey:kScroll];
}

@end
