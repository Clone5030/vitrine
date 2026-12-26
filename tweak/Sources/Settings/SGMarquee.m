#import <CoreText/CoreText.h>
#import "SGMarquee.h"
#import "SGMotion.h"

// Points a second the text moves at, the fade over an edge it runs past, the room between its end and the copy that
// follows it, and the rest at its start before each turn.
static const CGFloat kSpeed = 30, kFade = 16, kGap = 40;
static const CFTimeInterval kRest = 3;
// A line that moves keeps the screen drawing, so it goes round this often and then rests at its start.
static const int kTurns = 2;
// How long the start's fade takes to come as the text leaves and to go as it returns: under half of the shortest turn.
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

static BOOL endless(void) {
    return SGFlag(SGKeyMotionTitles, NO);
}

@implementation SGMarqueeLabel {
    UIView *_strip;           // what moves: the text, and the copy that follows it
    UILabel *_label, *_copy;
    CAGradientLayer *_fade;
    CGFloat _scrolled;        // how far the running animation travels, 0 while still
    CGFloat _measuredWidth;   // cached label width, -1 when text or font changed
    BOOL _rightToLeft;        // read along with it
    NSAttributedString *_given;
    BOOL _endless, _stills;   // the switches it moves by, as they were last (SGMotion.h)
    int _turns;               // given since it last started again
    CFTimeInterval _begins, _ends;   // the turn that was given last, in CACurrentMediaTime
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.clipsToBounds = YES;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitStaticText;
    _strip = [UIView new];
    _label = [UILabel new];
    _copy = [UILabel new];
    [_strip addSubview:_label];
    [_strip addSubview:_copy];
    [self addSubview:_strip];
    _fade = [CAGradientLayer layer];
    id opaque = (id)UIColor.blackColor.CGColor, clear = (id)UIColor.clearColor.CGColor;
    _fade.colors = @[clear, opaque, opaque, clear];
    _fade.startPoint = CGPointMake(0, 0.5);
    _fade.endPoint = CGPointMake(1, 0.5);
    _measuredWidth = -1;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scrollAgain)
                                               name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    // The app going to the background drops layer animations; a layout pass starts them again.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scrollAgain)
                                               name:UIApplicationWillEnterForegroundNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scrollAgainSoon) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(motionChanged) name:SGMotionChangedNotification object:nil];
    _endless = endless();
    _stills = SGLowPowerStills();
    return self;
}

// The power state is reported off the main thread.
- (void)scrollAgainSoon {
    dispatch_async(dispatch_get_main_queue(), ^{ [self scrollAgain]; });
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (NSString *)text { return _label.text; }
- (NSAttributedString *)attributedText { return _label.attributedText; }
- (UIFont *)font { return _label.font; }
- (UIColor *)textColor { return _label.textColor; }

// Back to its start, with a whole rest before it moves.
- (void)rewind {
    _scrolled = -1;
    _begins = _ends = 0;
    _turns = 0;
    [self setNeedsLayout];
}

- (void)motionChanged {
    BOOL on = endless(), stills = SGLowPowerStills();
    if (on == _endless && stills == _stills) return;   // another of the switches
    _endless = on;
    _stills = stills;
    [self rewind];
}

- (void)scrollAgain {
    _stills = SGLowPowerStills();   // Low Power Mode or Reduce Motion may be what changed
    if (endless()) {   // it goes on by itself, unless the app went to the background
        [self setNeedsLayout];
        return;
    }
    [self rewind];
    [self.partner rewind];
}

// Measures again, and starts over from its start.
- (void)startOver {
    _measuredWidth = -1;
    [self rewind];
    if (!endless()) [self.partner rewind];
}

- (BOOL)rests {
    return _held || (_paused && !endless()) || (_turns >= kTurns && !endless());
}

- (void)setHeld:(BOOL)held {
    if (held == _held) return;
    _held = held;
    [self holdOrGoOn:held];
}

- (void)setPaused:(BOOL)paused {
    if (paused == _paused) return;
    _paused = paused;
    if (!endless()) [self holdOrGoOn:paused];
}

- (void)holdOrGoOn:(BOOL)hold {
    if (hold && _begins > CACurrentMediaTime()) {   // a turn that has not begun is a new one
        [_strip.layer removeAnimationForKey:kScroll];
        [_fade removeAnimationForKey:kScroll];
        _begins = _ends = 0;
        _turns--;
    }
    [self setNeedsLayout];
}

- (void)setText:(NSString *)text {
    if ([text isEqualToString:_label.text]) return;
    _label.text = _copy.text = text;
    self.accessibilityLabel = text;
    [self startOver];
}

- (void)setAttributedText:(NSAttributedString *)text {
    if ([text isEqualToAttributedString:_given]) return;
    _given = [text copy];
    // A new color alone, or the same text written again, leaves a scroll where it is.
    BOOL same = [text.string isEqualToString:_label.text]
        && [[text attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] isEqual:_label.font];
    _label.attributedText = _copy.attributedText = text;
    self.accessibilityLabel = text.string;
    if (same) [self setNeedsLayout];
    else [self startOver];
}

- (void)setFont:(UIFont *)font {
    _label.font = _copy.font = font;
    [self startOver];
}

- (void)setTextColor:(UIColor *)textColor {
    _label.textColor = _copy.textColor = textColor;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    // A view out of its window loses its animations; back in one, it scrolls again.
    [self rewind];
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
    BOOL scrolls = overflow > 0.5 && !UIAccessibilityIsReduceMotionEnabled() && !SGLowPowerStills() && self.window;
    NSLineBreakMode breaks = scrolls ? NSLineBreakByClipping : NSLineBreakByTruncatingTail;
    if (_label.lineBreakMode != breaks) _label.lineBreakMode = _copy.lineBreakMode = breaks;
    CGFloat width = scrolls ? textWidth : size.width;
    CGRect frame = CGRectMake(scrolls && _rightToLeft ? size.width - width : 0, 0, width, size.height);
    if (!CGRectEqualToRect(_label.frame, frame)) _label.frame = frame;
    CGFloat turn = textWidth + kGap;
    CGRect after = CGRectOffset(frame, _rightToLeft ? -turn : turn, 0);
    if (!CGRectEqualToRect(_copy.frame, after)) _copy.frame = after;
    _copy.hidden = !scrolls;
    // Its own bounds are never used: the labels are placed in this view's coordinates.
    if (!CGRectEqualToRect(_strip.frame, self.bounds)) _strip.frame = self.bounds;

    CALayer *wantMask = scrolls ? _fade : nil;
    if (self.layer.mask != wantMask) self.layer.mask = wantMask;
    if (scrolls && !CGRectEqualToRect(_fade.frame, self.bounds)) _fade.frame = self.bounds;

    CGFloat travel = scrolls ? (_rightToLeft ? -turn : turn) : 0;
    if (travel == _scrolled && (!scrolls || [self rests] || [_strip.layer animationForKey:kScroll])) return;
    _scrolled = travel;
    if (_begins > CACurrentMediaTime()) _turns--;   // never seen
    [_strip.layer removeAnimationForKey:kScroll];
    [_fade removeAnimationForKey:kScroll];
    _begins = _ends = 0;
    if (!scrolls) return;
    CGFloat edge = MIN(kFade / size.width, 0.2);
    // At rest only the edge the text runs past fades, and its start stays crisp; moving, both do.
    NSArray<NSNumber *> *away = @[@0, @(edge), @(1 - edge), @1];
    NSArray<NSNumber *> *atStart = _rightToLeft ? @[@0, @(edge), @1, @1] : @[@0, @0, @(1 - edge), @1];
    _fade.locations = atStart;
    if ([self rests]) return;
    _turns++;
    CFTimeInterval glide = turn / (_speed > 0 ? _speed : kSpeed);
    // One way round: the copy arrives where the text began, so the jump back shows nothing.
    CABasicAnimation *scroll = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
    scroll.fromValue = @0;
    scroll.toValue = @(-travel);
    CAKeyframeAnimation *start = [CAKeyframeAnimation animationWithKeyPath:@"locations"];
    start.values = @[atStart, away, away, atStart];
    start.keyTimes = @[@0, @(kStartFade / glide), @(1 - kStartFade / glide), @1];
    // Nothing is drawn during the rest: each turn is an animation of its own that begins after it, and its end asks for
    // the next one.
    __weak UIView *weakSelf = self;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) [weakSelf setNeedsLayout];
    }];
    // The rest begins once the partner is back at its start too, so nothing is drawn until both leave again. One faded out counts for nothing.
    CFTimeInterval now = CACurrentMediaTime(), rest = _rest > 0 ? _rest : kRest;
    SGMarqueeLabel *partner = endless() ? nil : self.partner;
    CFTimeInterval partnerRests = partner.alpha > 0 ? (partner->_begins > now ? partner->_begins - kRest : partner->_ends) : 0;
    _begins = MAX(now, partnerRests) + rest;
    _ends = _begins + glide;
    CFTimeInterval begin = [self.layer convertTime:_begins fromLayer:nil];
    for (CAAnimation *animation in @[scroll, start]) {
        animation.beginTime = begin;
        animation.duration = glide;
        // A text's scroll needs no more than the display's base rate.
        if (@available(iOS 15.0, *)) animation.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    }
    [_strip.layer addAnimation:scroll forKey:kScroll];
    [_fade addAnimation:start forKey:kScroll];
    [CATransaction commit];
}

@end
