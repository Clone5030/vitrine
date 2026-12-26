#import "SkinControls.h"
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Player/PlayerChorus.h"
#import "Shared/Haptics/Haptics.h"

static const CGFloat kLeastTouch = 44;

@implementation SGRSkinButton {
    UIImageView *_glyph;
    void (^_tapped)(void);
    UIImageView *_picture;
}

- (void)setBare:(BOOL)bare {
    _bare = bare;
    _glyph.hidden = bare;
}

- (void)setFace:(UIImage *)face {
    _face = face;
    if (!_picture && face) {
        _picture = [UIImageView new];
        _picture.contentMode = UIViewContentModeScaleAspectFit;
        _picture.frame = self.bounds;
        [self addSubview:_picture];
    }
    _picture.image = face;
}

+ (instancetype)buttonWithSymbol:(NSString *)symbol label:(NSString *)label onTap:(void (^)(void))tapped {
    SGRSkinButton *button = [self new];
    button.symbol = symbol;
    button.accessibilityLabel = button.largeContentTitle = label;
    button->_tapped = [tapped copy];
    return button;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _glyphSize = 20;
    _glyphWeight = UIImageSymbolWeightBold;
    _corner = -1;
    _plate = [CALayer layer];
    _plate.cornerCurve = kCACornerCurveContinuous;
    [self.layer addSublayer:_plate];
    _glyph = [UIImageView new];
    _glyph.contentMode = UIViewContentModeCenter;
    [self addSubview:_glyph];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.showsLargeContentViewer = YES;
    [self addInteraction:[UILargeContentViewerInteraction new]];
    [self addTarget:self action:@selector(tap) forControlEvents:UIControlEventTouchUpInside];
    return self;
}

- (void)tap { if (_tapped) _tapped(); }

- (BOOL)accessibilityActivate {
    if (!self.enabled) return NO;
    [self tap];
    return YES;
}

- (void)setSymbol:(NSString *)symbol {
    if ([symbol isEqualToString:_symbol]) return;
    _symbol = [symbol copy];
    [self drawGlyph];
}
- (void)setGlyphSize:(CGFloat)size { if (_glyphSize != size) { _glyphSize = size; [self drawGlyph]; } }
- (void)setGlyphWeight:(UIImageSymbolWeight)weight { _glyphWeight = weight; [self drawGlyph]; }
- (void)drawGlyph {
    _glyph.image = _symbol ? [UIImage systemImageNamed:_symbol withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:_glyphSize weight:_glyphWeight]] : nil;
    self.largeContentImage = _glyph.image;
}

- (void)setInk:(UIColor *)ink { _ink = ink; _glyph.tintColor = ink; }

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    self.alpha = enabled ? 1 : 0.35;
}

- (void)setPlateColor:(UIColor *)color { _plateColor = color; [self setNeedsLayout]; }

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat corner = _corner < 0 ? bounds.size.height / 2 : _corner;
    _plate.frame = bounds;
    _plate.cornerRadius = corner;
    _plate.backgroundColor = _plateColor.CGColor;
    _plate.borderColor = _borderColor.CGColor;
    _plate.borderWidth = _borderWidth;
    if (_shadow > 0) {
        _plate.shadowPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:corner].CGPath;
        _plate.shadowOpacity = 0.28;
        _plate.shadowRadius = _shadow;
        _plate.shadowOffset = CGSizeMake(0, _shadow * 0.7);
    }
    [CATransaction commit];
    _glyph.frame = _picture.frame = bounds;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat x = _crowded ? 0 : MAX(0, (kLeastTouch - self.bounds.size.width) / 2), y = MAX(0, (kLeastTouch - self.bounds.size.height) / 2);
    return CGRectContainsPoint(CGRectInset(self.bounds, -x, -y), point);
}

- (void)setHighlighted:(BOOL)highlighted {
    if (highlighted == self.highlighted) return;
    [super setHighlighted:highlighted];
    CGFloat down = _shadow;
    if (_pressColor) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _plate.backgroundColor = (highlighted ? _pressColor : _plateColor).CGColor;
        [CATransaction commit];
    }
    SGRAnimate(SGRMotionPress, ^{
        // A key goes down; a disc shrinks.
        self.transform = !highlighted ? CGAffineTransformIdentity
                       : down > 0 ? CGAffineTransformMakeTranslation(0, down * 0.6) : CGAffineTransformMakeScale(0.92, 0.92);
        if (down > 0) self->_plate.shadowOpacity = highlighted ? 0.12 : 0.28;
    }, nil);
}
@end

#pragma mark - the progress

enum { kSteps = 200 };
// How far off the line a finger still takes it, and how much of the song one move may cross: a ring's two ends lie
// close together, and a finger passing from one to the other must not throw the song from end to start.
static const CGFloat kReach = 24, kFarthestMove = 0.3;
// A mark's soft ends are the same stretch drawn this many times, each a little shorter than the last.
enum { kMarkLayers = 5 };

@implementation SGRSkinProgress {
    CAShapeLayer *_track, *_fill;
    NSMutableArray<CAShapeLayer *> *_marks;
    float _markedAt;
    CGPoint _points[kSteps + 1];
    CGFloat _lengths[kSteps + 1];
    CGSize _drawn;
    CGFloat _grab;
    NSInteger _tenth;
    NSMutableArray<UIGestureRecognizer *> *_held;
    BOOL _holding;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _cap = kCALineCapRound;
    _track = [CAShapeLayer layer];
    _fill = [CAShapeLayer layer];
    _knob = [CALayer layer];
    _marks = [NSMutableArray array];
    for (int i = 0; i < kMarkLayers; i++) [_marks addObject:[CAShapeLayer layer]];
    // The marks lie over the empty line and under the played one.
    for (CAShapeLayer *line in [[@[_track] arrayByAddingObjectsFromArray:_marks] arrayByAddingObject:_fill]) {
        line.fillColor = nil;
        line.lineJoin = kCALineJoinRound;
        [self.layer addSublayer:line];
    }
    [self.layer addSublayer:_knob];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(drawMarks) name:SGRChorusDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(drawMarks) name:UIAccessibilityDarkerSystemColorsStatusDidChangeNotification object:nil];
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = SGL(@"Track position");
    self.accessibilityTraits = UIAccessibilityTraitAdjustable | UIAccessibilityTraitUpdatesFrequently;
    // The player's list keeps a touch from a control for a moment, long enough for a quick pull down a ring to close the
    // player instead: a recognizer gets the touch at once.
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(holding:)];
    hold.minimumPressDuration = 0;
    [self addGestureRecognizer:hold];
    return self;
}

- (BOOL)isTracking { return _holding; }

- (void)holding:(UILongPressGestureRecognizer *)hold {
    CGPoint at = [hold locationInView:self];
    switch (hold.state) {
        case UIGestureRecognizerStateBegan: [self takeAt:at]; break;
        case UIGestureRecognizerStateChanged: [self moveTo:at]; break;
        case UIGestureRecognizerStateEnded: if (_holding) [self seek]; break;
        default: if (_holding) [self putBack]; break;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CAShapeLayer *line in @[_track, _fill]) {
        line.frame = bounds;
        line.lineWidth = _lineWidth;
        line.lineCap = _cap;
    }
    _track.strokeColor = _trackColor.CGColor;
    _fill.strokeColor = _fillColor.CGColor;
    if (!CGSizeEqualToSize(_drawn, bounds.size) && _point && bounds.size.width > 0) {
        _drawn = bounds.size;
        UIBezierPath *path = [UIBezierPath bezierPath];
        for (int i = 0; i <= kSteps; i++) {
            _points[i] = _point((CGFloat)i / kSteps, bounds);
            _lengths[i] = i ? _lengths[i - 1] + hypot(_points[i].x - _points[i - 1].x, _points[i].y - _points[i - 1].y) : 0;
            if (i) [path addLineToPoint:_points[i]];
            else [path moveToPoint:_points[i]];
        }
        _track.path = _fill.path = path.CGPath;
    }
    [CATransaction commit];
    [self drawMarks];
    [self show:self.tracking ? _heldShare : _share];
}

// The point `length` along the line, `after` the step it lies in.
- (CGPoint)pointAt:(CGFloat)length step:(int *)after {
    int i = 0;
    while (i < kSteps - 1 && _lengths[i + 1] < length) i++;
    CGFloat step = _lengths[i + 1] - _lengths[i], part = step > 0 ? (length - _lengths[i]) / step : 0;
    if (after) *after = i;
    return CGPointMake(_points[i].x + (_points[i + 1].x - _points[i].x) * part, _points[i].y + (_points[i + 1].y - _points[i].y) * part);
}

- (void)drawMarks {
    NSArray<NSValue *> *stretches = _drawn.width > 0 ? SGRChorusStretches(_lengths[kSteps]) : nil;
    CGFloat alpha = UIAccessibilityDarkerSystemColorsEnabled() ? _markContrastAlpha : _markAlpha;
    int layers = _markHard ? 1 : kMarkLayers;
    // All of them over each other come to the mark's own strength.
    UIColor *color = [_markColor colorWithAlphaComponent:1 - pow(1 - alpha, 1.0 / layers)];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (int n = 0; n < kMarkLayers; n++) {
        UIBezierPath *path = stretches.count && n < layers ? [UIBezierPath bezierPath] : nil;
        CGFloat in = _markHard ? 0 : SGRChorusSoftEdge * (n + 0.5) / layers;
        for (NSValue *stretch in path ? stretches : nil) {
            int first, last;
            CGPoint start = [self pointAt:stretch.CGPointValue.x + in step:&first], end = [self pointAt:stretch.CGPointValue.y - in step:&last];
            [path moveToPoint:start];
            for (int i = first + 1; i <= last; i++) [path addLineToPoint:_points[i]];
            [path addLineToPoint:end];
        }
        CAShapeLayer *mark = _marks[n];
        mark.frame = self.bounds;
        mark.lineWidth = _lineWidth;
        mark.strokeColor = color.CGColor;
        mark.path = path.CGPath;
    }
    [CATransaction commit];
}

- (void)setTrackColor:(UIColor *)color { _trackColor = color; [self setNeedsLayout]; }
- (void)setFillColor:(UIColor *)color { _fillColor = color; [self setNeedsLayout]; }

- (void)show:(CGFloat)share {
    if (_drawn.width <= 0) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fill.strokeEnd = share;
    _knob.position = [self pointAt:share * _lengths[kSteps] step:NULL];
    [CATransaction commit];
}

- (void)setShare:(CGFloat)share {
    share = isfinite(share) ? MIN(1, MAX(0, share)) : 0;
    if (share == _share) return;
    _share = share;
    if (!self.tracking) [self show:share];
}

// The place on the line nearest `point`, looked for only within `window` of `around`.
- (CGFloat)shareNear:(CGPoint)point around:(CGFloat)around window:(CGFloat)window distance:(CGFloat *)distance {
    CGFloat best = CGFLOAT_MAX, share = around, whole = _lengths[kSteps];
    for (int i = 0; i <= kSteps && whole > 0; i++) {
        CGFloat at = _lengths[i] / whole;
        if (fabs(at - around) > window) continue;
        CGFloat away = hypot(_points[i].x - point.x, _points[i].y - point.y);
        if (away < best) { best = away; share = at; }
    }
    if (distance) *distance = best;
    return share;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat distance = CGFLOAT_MAX;
    [self shareNear:point around:0 window:1 distance:&distance];
    return distance <= MAX(kReach, _lineWidth / 2 + 8);
}

- (void)takeAt:(CGPoint)at {
    _holding = YES;
    CGFloat share = [self shareNear:at around:0 window:1 distance:NULL];
    // Taken by the knob, it stays where it is under the finger; taken elsewhere, it comes to the finger.
    BOOL byKnob = hypot(at.x - _knob.position.x, at.y - _knob.position.y) < kReach;
    _grab = byKnob ? _share - share : 0;
    _heldShare = share + _grab;
    _tenth = (NSInteger)(_heldShare * 10);
    _markedAt = _heldShare;
    // The pull that closes the player may run beside this.
    _held = [NSMutableArray array];
    for (UIView *view = self.superview; view; view = view.superview) {
        for (UIGestureRecognizer *recognizer in view.gestureRecognizers) {
            if (![recognizer isKindOfClass:UIPanGestureRecognizer.class] || !recognizer.enabled) continue;
            recognizer.enabled = NO;
            [_held addObject:recognizer];
        }
    }
    SGPlayFeedback(SGFeedbackGrab);
    [self move];
    SGRAnimate(SGRMotionPress, ^{ self->_knob.transform = CATransform3DMakeScale(1.25, 1.25, 1); }, nil);
}

- (void)move {
    [self show:_heldShare];
    if (_scrubbed) _scrubbed(_heldShare);
}

- (void)moveTo:(CGPoint)at {
    if (!_holding) return;
    CGFloat was = _heldShare;
    _heldShare = MIN(1, MAX(0, [self shareNear:at around:was - _grab window:kFarthestMove distance:NULL] + _grab));
    if (_heldShare == was) return;
    NSInteger tenth = (NSInteger)(_heldShare * 10);
    BOOL marked = SGScrubPassedMark(&_markedAt, _heldShare);
    if (_heldShare <= 0 || _heldShare >= 1) SGPlayFeedback(SGFeedbackEdge);
    else if (marked) SGPlayFeedback(SGFeedbackMark);
    else if (tenth != _tenth) SGPlayFeedback(SGFeedbackDetent);
    _tenth = tenth;
    [self move];
}

- (void)letGo {
    _holding = NO;
    for (UIGestureRecognizer *recognizer in _held) recognizer.enabled = YES;
    _held = nil;
    SGRAnimate(SGRMotionPress, ^{ self->_knob.transform = CATransform3DIdentity; }, nil);
}

- (void)seek {
    [self letGo];
    _share = _heldShare;
    SGPlayFeedback(SGFeedbackRelease);
    if (_sought) _sought(_share);
}

- (void)putBack {
    [self letGo];
    [self show:_share];
    if (_scrubbed) _scrubbed(_share);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window && _held) [self letGo];   // a lock or a call can take it away mid-scrub with none of the above
}

- (NSString *)accessibilityValue { return _spoken ? _spoken() : nil; }
// A double tap would land in the middle of a ring, which is not on the line.
- (BOOL)accessibilityActivate { return YES; }
- (void)step:(CGFloat)by {
    self.share = _share + by;
    if (_sought) _sought(_share);
}
- (void)accessibilityIncrement { [self step:0.05]; }
- (void)accessibilityDecrement { [self step:-0.05]; }
@end

#pragma mark - text

CGFloat SGRSkinTextSize(CGFloat size, CGFloat most) {
    return MIN(size * most, [UIFontMetrics.defaultMetrics scaledValueForValue:size]);
}

static BOOL isHangul(unichar character) {
    return character >= 0xAC00 && character <= 0xD7A3;
}

// The pieces of the text a line should not end inside: the words of English and Korean, near enough each character of Japanese.
static NSArray<NSString *> *unbroken(NSString *text) {
    NSMutableArray<NSString *> *pieces = [NSMutableArray array];
    CFStringTokenizerRef breaks = CFStringTokenizerCreate(NULL, (__bridge CFStringRef)text, CFRangeMake(0, (CFIndex)text.length), kCFStringTokenizerUnitLineBreak, NULL);
    while (CFStringTokenizerAdvanceToNextToken(breaks) != kCFStringTokenizerTokenNone) {
        CFRange at = CFStringTokenizerGetCurrentTokenRange(breaks);
        NSString *piece = [[text substringWithRange:NSMakeRange((NSUInteger)at.location, (NSUInteger)at.length)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        // A line may end inside a Korean word by the tokenizer's rules, which Korean does not do where it has spaces.
        BOOL within = at.location > 0 && isHangul([text characterAtIndex:(NSUInteger)at.location]) && isHangul([text characterAtIndex:(NSUInteger)at.location - 1]);
        if (within && pieces.count) pieces[pieces.count - 1] = [pieces.lastObject stringByAppendingString:piece];
        else [pieces addObject:piece];
    }
    CFRelease(breaks);
    return pieces;
}

CGFloat SGRSkinFit(UILabel *label, NSString *text, UIFont *font, CGFloat kern, CGFloat width, CGFloat most, CGFloat least) {
    NSArray<NSString *> *words = unbroken(text);
    NSDictionary *look = nil;
    CGFloat height = 0, lineHeight = 0;
    for (CGFloat share = 1; ; share = MAX(least, share - 0.04)) {
        UIFont *sized = [font fontWithSize:floor(font.pointSize * share)];
        NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
        style.alignment = NSTextAlignmentLeft;   // the styles are not mirrored
        lineHeight = ceil(sized.pointSize * 1.04);
        style.minimumLineHeight = style.maximumLineHeight = lineHeight;
        look = @{NSFontAttributeName: sized, NSKernAttributeName: @(kern * sized.pointSize), NSParagraphStyleAttributeName: style};
        CGFloat widest = 0;
        for (NSString *word in words) widest = MAX(widest, [word sizeWithAttributes:look].width);
        height = ceil([text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:look context:nil].size.height);
        if ((widest <= width && height <= most) || share <= least) break;
    }
    NSInteger lines = MAX(1, (NSInteger)(most / lineHeight));
    label.numberOfLines = lines;
    label.attributedText = [[NSAttributedString alloc] initWithString:text attributes:look];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    return MIN(height, lineHeight * lines);
}
