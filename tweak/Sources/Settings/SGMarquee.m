#import <CoreText/CoreText.h>
#import "SGMarquee.h"

// Points a second the text moves at, the rest at each end, and the fade over the edge it runs past.
static const CGFloat kSpeed = 30, kFade = 16;
static const CFTimeInterval kRest = 2;
// How long the start's fade takes to come as the text leaves and to go as it returns: under half of the shortest glide.
static const CFTimeInterval kStartFade = 0.25;
static NSString *const kScroll = @"sg.marquee";

// Whether the text reads right to left, by its own letters as the label lays it out and not by the phone's language. A mark
// put before it takes the line's direction, where a number would stay left to right.
static BOOL readsRightToLeft(NSString *text) {
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)
        [[NSAttributedString alloc] initWithString:[@"!" stringByAppendingString:text ?: @""]]);
    BOOL reversed = NO;
    for (id run in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
        if (CTRunGetStringRange((__bridge CTRunRef)run).location == 0) reversed = CTRunGetStatus((__bridge CTRunRef)run) & kCTRunStatusRightToLeft;
    }
    CFRelease(line);
    return reversed;
}

@implementation SGMarqueeLabel {
    UILabel *_label;
    CAGradientLayer *_fade;
    CGFloat _scrolled;        // how far the running animation travels, 0 while still
    CGFloat _measuredWidth;   // cached label width, -1 when text or font changed
    BOOL _rightToLeft;        // read along with it
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.clipsToBounds = YES;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitStaticText;
    _label = [UILabel new];
    [self addSubview:_label];
    _fade = [CAGradientLayer layer];
    id opaque = (id)UIColor.blackColor.CGColor, clear = (id)UIColor.clearColor.CGColor;
    _fade.colors = @[clear, opaque, opaque, clear];
    _fade.startPoint = CGPointMake(0, 0.5);
    _fade.endPoint = CGPointMake(1, 0.5);
    _measuredWidth = -1;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(setNeedsLayout)
                                               name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    // The app going to the background drops layer animations; a layout pass starts them again.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(setNeedsLayout)
                                               name:UIApplicationWillEnterForegroundNotification object:nil];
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
    if (_measuredWidth < 0) {
        _measuredWidth = ceil([_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width);
        _rightToLeft = readsRightToLeft(_label.text);
    }
    CGFloat textWidth = _measuredWidth;
    CGFloat overflow = textWidth - size.width;
    BOOL scrolls = overflow > 0.5 && !UIAccessibilityIsReduceMotionEnabled() && self.window;
    _label.lineBreakMode = scrolls ? NSLineBreakByClipping : NSLineBreakByTruncatingTail;
    CGRect frame = CGRectMake(scrolls && _rightToLeft ? -overflow : 0, 0, scrolls ? textWidth : size.width, size.height);
    if (!CGRectEqualToRect(_label.frame, frame)) _label.frame = frame;

    CALayer *wantMask = scrolls ? _fade : nil;
    if (self.layer.mask != wantMask) self.layer.mask = wantMask;
    if (scrolls && !CGRectEqualToRect(_fade.frame, self.bounds)) _fade.frame = self.bounds;

    CGFloat travel = scrolls ? overflow + kFade : 0;
    if (travel == _scrolled && [_label.layer animationForKey:kScroll]) return;
    _scrolled = travel;
    [_label.layer removeAnimationForKey:kScroll];
    [_fade removeAnimationForKey:kScroll];
    if (!scrolls) return;
    CGFloat edge = MIN(kFade / size.width, 0.2);
    // The edge the text runs on past fades; its start stays crisp at rest.
    NSArray<NSNumber *> *atStart = _rightToLeft ? @[@0, @(edge), @1, @1] : @[@0, @0, @(1 - edge), @1], *away = @[@0, @(edge), @(1 - edge), @1];
    _fade.locations = atStart;
    CFTimeInterval glide = travel / kSpeed, total = 2 * (kRest + glide);
    CAKeyframeAnimation *scroll = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    CGFloat end = _rightToLeft ? travel : -travel;
    scroll.values = @[@0, @0, @(end), @(end), @0];
    scroll.keyTimes = @[@0, @(kRest / total), @((kRest + glide) / total), @((2 * kRest + glide) / total), @1];
    scroll.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
    ];
    // While the text is away from its start it fades out there too, rather than being cut.
    CAKeyframeAnimation *start = [CAKeyframeAnimation animationWithKeyPath:@"locations"];
    start.values = @[atStart, atStart, away, away, atStart];
    start.keyTimes = @[@0, @(kRest / total), @((kRest + kStartFade) / total), @(1 - kStartFade / total), @1];
    for (CAKeyframeAnimation *animation in @[scroll, start]) {
        animation.duration = total;
        animation.repeatCount = HUGE_VALF;
        // A text's glide needs no more than the display's base rate.
        if (@available(iOS 15.0, *)) animation.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    }
    [_label.layer addAnimation:scroll forKey:kScroll];
    [_fade addAnimation:start forKey:kScroll];
}

@end
