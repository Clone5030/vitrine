#import "Settings/SGPageStyle.h"
#import "SGBarsChart.h"

static const CGFloat kPlotHeight = 150, kMostWide = 36;

@interface SGBarsPlot : SGChartPlot
@property (nonatomic, copy) NSArray<NSNumber *> *bars;
@property (nonatomic) NSUInteger bar;   // the chosen one
@property (nonatomic, copy) NSString *(^axis)(NSUInteger bar), *(^name)(NSUInteger bar), *(^spoken)(int64_t value);
@property (nonatomic, copy) void (^chosen)(void);
@end

@implementation SGBarsPlot

- (void)choose:(NSUInteger)bar {
    if (bar == _bar) return;
    _bar = bar;
    [self setNeedsDisplay];
    if (self.chosen) self.chosen();
}

#pragma mark - where things are

- (CGFloat)labelHeight { return ceil(SGChartLabelFont().lineHeight); }

- (CGFloat)slot { return self.bounds.size.width / MAX(_bars.count, 1); }

- (void)touchedAt:(CGPoint)at tap:(BOOL)tap {
    CGFloat bar = floor(at.x / self.slot);
    [self choose:(NSUInteger)MAX(0, MIN(bar, _bars.count - 1.0))];
}

#pragma mark - VoiceOver

- (BOOL)isAccessibilityElement { return YES; }
- (UIAccessibilityTraits)accessibilityTraits { return UIAccessibilityTraitAdjustable; }
- (NSString *)accessibilityValue { return [NSString stringWithFormat:@"%@, %@", self.name(_bar), self.spoken(_bars[_bar].longLongValue)]; }
- (void)accessibilityIncrement { if (_bar + 1 < _bars.count) [self choose:_bar + 1]; }
- (void)accessibilityDecrement { if (_bar) [self choose:_bar - 1]; }

#pragma mark - drawing

- (void)drawRect:(CGRect)rect {
    if (!_bars.count) return;
    UIFont *font = SGChartLabelFont();
    CGFloat slot = self.slot, foot = self.bounds.size.height - self.labelHeight - 6, wide = MIN(kMostWide, slot - MIN(4, slot * 0.25));
    int64_t most = 1;
    for (NSNumber *bar in _bars) most = MAX(most, bar.longLongValue);
    CGFloat (^middle)(NSUInteger) = ^CGFloat(NSUInteger i) { return slot * (i + 0.5); };

    [[UIColor colorWithWhite:1 alpha:0.08] setFill];
    UIRectFillUsingBlendMode(CGRectMake(0, foot, self.bounds.size.width, 1), kCGBlendModeNormal);
    for (NSUInteger i = 0; i < _bars.count; i++) {
        int64_t value = _bars[i].longLongValue;
        // The least is still to be seen, and to be told from none.
        CGFloat high = value > 0 ? MAX(2, (foot - 4) * value / most) : 0;
        if (i == _bar) {
            // The chosen one is marked by more than its color, also where it has no height.
            [[UIColor colorWithWhite:1 alpha:0.3] setFill];
            UIRectFillUsingBlendMode(CGRectMake(middle(i) - 0.5, 0, 1, foot - high), kCGBlendModeNormal);
        }
        if (!high) continue;
        CGFloat round = MIN(3, MIN(wide, high) / 2);
        [i == _bar ? SGAccentMark() : SGChartRest() setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(middle(i) - wide / 2, foot - high, wide, high)
                               byRoundingCorners:UIRectCornerTopLeft | UIRectCornerTopRight cornerRadii:CGSizeMake(round, round)] fill];
    }

    // Every label, or every second or third back from the last, so that none touch and the gaps are even.
    NSDictionary *gray = @{NSFontAttributeName: font, NSForegroundColorAttributeName: SGGrey()};
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSMutableArray<NSValue *> *places = [NSMutableArray array];
    for (NSUInteger i = _bars.count; i-- > 0;) {
        NSString *text = self.axis(i);
        if (!text.length) continue;
        CGSize size = [text sizeWithAttributes:gray];
        CGFloat x = MAX(0, MIN(middle(i) - size.width / 2, self.bounds.size.width - size.width));
        [texts addObject:text];
        [places addObject:[NSValue valueWithCGRect:CGRectMake(x, foot + 6, size.width, size.height)]];
    }
    BOOL (^touch)(NSUInteger) = ^BOOL(NSUInteger step) {
        for (NSUInteger i = step; i < places.count; i += step) if (CGRectGetMaxX(places[i].CGRectValue) + 5 > CGRectGetMinX(places[i - step].CGRectValue)) return YES;
        return NO;
    };
    NSUInteger step = 1;
    while (touch(step)) step++;
    for (NSUInteger i = 0; i < texts.count; i += step) [texts[i] drawInRect:places[i].CGRectValue withAttributes:gray];
}

@end

@implementation SGBarsChart {
    SGBarsPlot *_plot;
    NSString *(^_written)(int64_t value);
}

- (instancetype)init {
    SGBarsPlot *plot = [SGBarsPlot new];
    if (!(self = [super initWithPlot:plot height:kPlotHeight])) return nil;
    _plot = plot;
    __weak SGBarsChart *weakSelf = self;
    _plot.chosen = ^{ [weakSelf readOut]; };
    return self;
}

- (void)readOut {
    self.name.text = _plot.name(_plot.bar);
    self.readout.text = _written(_plot.bars[_plot.bar].longLongValue);
}

- (void)showBars:(NSArray<NSNumber *> *)bars label:(NSString *)label axis:(NSString *(^)(NSUInteger bar))axis
            name:(NSString *(^)(NSUInteger bar))name written:(NSString *(^)(int64_t value))written spoken:(NSString *(^)(int64_t value))spoken {
    [self fitText];
    _written = [written copy];
    _plot.axis = axis;
    _plot.name = name;
    _plot.spoken = spoken;
    // The cell is asked for again as the page reloads: the bar chosen on it stays.
    if (![_plot.bars isEqualToArray:bars] || ![_plot.accessibilityLabel isEqualToString:label]) {
        _plot.bars = bars;
        NSUInteger most = 0;
        for (NSUInteger i = 1; i < bars.count; i++) if (bars[i].longLongValue > bars[most].longLongValue) most = i;
        _plot.bar = most;
    }
    _plot.accessibilityLabel = label;
    [_plot setNeedsDisplay];
    [self readOut];
}

@end
