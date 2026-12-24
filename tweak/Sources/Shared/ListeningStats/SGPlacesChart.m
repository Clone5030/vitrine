#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "SGPlacesChart.h"
#import "StatsPages.h"

enum { kLines = 5, kPlaces = 10 };   // the lines drawn, and the places with a level of their own: all below them share one
static const CGFloat kPlotHeight = 220, kAxis = 28, kNameGap = 10, kDot = 4;

NSString *SGPlacesDay(int64_t day, NSArray<NSNumber *> *days) {
    BOOL years = days.lastObject.longLongValue - days.firstObject.longLongValue > 300 * 86400;
    return SGStatsDate(day, years ? @"dMMMy" : @"dMMM");
}

NSString *SGPlacesMove(SGStatEntry *entry) {
    NSUInteger was = entry.places.firstObject.unsignedIntegerValue, is = entry.places.lastObject.unsignedIntegerValue;
    if (was == is) return nil;
    if (!was) return SGL(@"New");
    return [NSString stringWithFormat:SGL(was > is ? @"up from number %lu" : @"down from number %lu"), (unsigned long)was];
}

@class SGPlacesPlot;

@interface SGPlacesLine : UIAccessibilityElement
@property (nonatomic) NSUInteger line;
@end

@interface SGPlacesPlot : SGChartPlot
@property (nonatomic, copy) NSArray<SGStatEntry *> *entries;
@property (nonatomic, copy) NSArray<NSNumber *> *days;
@property (nonatomic) NSUInteger line, day;   // the chosen ones
@property (nonatomic, copy) void (^chosen)(void);
@property (nonatomic, copy) NSString *(^written)(int64_t value);   // one of SGStatEntry's valuesThen
- (void)choose:(NSUInteger)line day:(NSUInteger)day;
- (NSString *)readout;
@end

@implementation SGPlacesLine

- (SGPlacesPlot *)plot { return self.accessibilityContainer; }

- (NSString *)accessibilityValue {
    SGPlacesPlot *plot = self.plot;
    return plot.line == self.line ? plot.readout : SGPlacesMove(plot.entries[self.line]);
}

- (UIAccessibilityTraits)accessibilityTraits {
    return UIAccessibilityTraitAdjustable | (self.plot.line == self.line ? UIAccessibilityTraitSelected : 0);
}

- (BOOL)accessibilityActivate {
    [self.plot choose:self.line day:self.plot.days.count - 1];
    return YES;
}

- (void)step:(NSInteger)by {
    SGPlacesPlot *plot = self.plot;
    NSInteger last = (NSInteger)plot.days.count - 1, from = plot.line == self.line ? (NSInteger)plot.day : last;
    [plot choose:self.line day:(NSUInteger)MAX(0, MIN(last, from + by))];
}

- (void)accessibilityIncrement { [self step:1]; }
- (void)accessibilityDecrement { [self step:-1]; }

@end

@implementation SGPlacesPlot {
    NSUInteger _levels;   // of the places drawn, the shared one for those past kPlaces among them
    BOOL _past;           // whether that one is there
}

- (void)setEntries:(NSArray<SGStatEntry *> *)entries {
    _entries = [entries copy];
    NSUInteger lowest = entries.count;
    _past = NO;
    for (SGStatEntry *entry in entries) for (NSNumber *place in entry.places) {
        if (place.unsignedIntegerValue > kPlaces) _past = YES;
        else lowest = MAX(lowest, place.unsignedIntegerValue);
    }
    _levels = _past ? kPlaces + 1 : lowest;
    NSMutableArray<SGPlacesLine *> *lines = [NSMutableArray array];
    [entries enumerateObjectsUsingBlock:^(SGStatEntry *entry, NSUInteger i, BOOL *stop) {
        SGPlacesLine *line = [[SGPlacesLine alloc] initWithAccessibilityContainer:self];
        line.line = i;
        line.accessibilityLabel = entry.detail.length ? [NSString stringWithFormat:@"%@, %@", entry.name, entry.detail] : entry.name;
        [lines addObject:line];
    }];
    self.accessibilityElements = lines;
    [self setNeedsLayout];
    [self setNeedsDisplay];
}

- (void)choose:(NSUInteger)line day:(NSUInteger)day {
    if (line == _line && day == _day) return;
    _line = line;
    _day = day;
    [self setNeedsDisplay];
    if (self.chosen) self.chosen();
}

// "No. 3 · 12 plays · 23 Nov"
- (NSString *)readout {
    SGStatEntry *entry = _entries[_line];
    unsigned long place = entry.places[_day].unsignedLongValue;
    NSString *when = _day + 1 == _days.count ? SGL(@"Now") : SGPlacesDay(_days[_day].longLongValue, _days);
    if (!place) return [@[SGL(@"No plays"), when] componentsJoinedByString:@" · "];
    return [@[[NSString stringWithFormat:SGL(@"No. %lu"), place],
              self.written(entry.valuesThen[_day].longLongValue), when] componentsJoinedByString:@" · "];
}

#pragma mark - where things are

// The lines' own room: the places' numbers left of it, the names right of it, the days under it.
- (CGRect)field {
    CGFloat names = MIN(170, floor(self.bounds.size.width * 0.36));
    CGFloat under = ceil(SGChartLabelFont().lineHeight) + 6;
    return CGRectMake(kAxis, 0, self.bounds.size.width - kAxis - names - kNameGap, self.bounds.size.height - under);
}

- (CGFloat)yOf:(NSUInteger)place in:(CGRect)field {
    NSUInteger level = MIN(place, _levels);
    return CGRectGetMinY(field) + field.size.height * (level - 0.5) / _levels;
}

- (CGFloat)xOf:(NSUInteger)day in:(CGRect)field {
    return CGRectGetMinX(field) + field.size.width * day / MAX(_days.count - 1, 1);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect field = self.field;
    CGFloat height = field.size.height / MAX(_levels, 1);
    for (SGPlacesLine *line in self.accessibilityElements) {
        line.accessibilityFrameInContainerSpace = CGRectMake(0, [self yOf:line.line + 1 in:field] - height / 2, self.bounds.size.width, height);
    }
}

#pragma mark - touch

- (NSUInteger)dayAt:(CGFloat)x {
    CGRect field = self.field;
    CGFloat at = (x - CGRectGetMinX(field)) / field.size.width * (_days.count - 1);
    return (NSUInteger)lround(MAX(0, MIN(at, _days.count - 1.0)));
}

- (void)touchedAt:(CGPoint)at tap:(BOOL)tap {
    CGRect field = self.field;
    NSUInteger day = [self dayAt:at.x], nearest = _line;
    CGFloat least = CGFLOAT_MAX;
    // From the line after the chosen one, so that of lines on one level another tap takes the next.
    for (NSUInteger n = 1; tap && n <= _entries.count; n++) {
        NSUInteger i = (_line + n) % _entries.count, place = _entries[i].places[day].unsignedIntegerValue;
        if (!place) continue;
        CGFloat away = fabs([self yOf:place in:field] - at.y);
        if (away >= least) continue;
        least = away;
        nearest = i;
    }
    [self choose:nearest day:day];
}

#pragma mark - drawing

- (void)strokeLine:(NSUInteger)line in:(CGRect)field color:(UIColor *)color width:(CGFloat)width {
    NSArray<NSNumber *> *places = _entries[line].places;
    UIBezierPath *path = [UIBezierPath bezierPath], *points = [UIBezierPath bezierPath];
    for (NSUInteger day = 0; day < places.count; day++) {
        NSUInteger place = places[day].unsignedIntegerValue;
        if (!place) continue;
        CGPoint at = CGPointMake([self xOf:day in:field], [self yOf:place in:field]);
        BOOL joined = day && places[day - 1].unsignedIntegerValue, goesOn = day + 1 < places.count && places[day + 1].unsignedIntegerValue;
        if (joined) {
            // Level at both days, so a line leaves and reaches a place without passing it.
            CGPoint from = path.currentPoint;
            CGFloat middle = (from.x + at.x) / 2;
            [path addCurveToPoint:at controlPoint1:CGPointMake(middle, from.y) controlPoint2:CGPointMake(middle, at.y)];
        } else {
            [path moveToPoint:at];
        }
        // Where a line begins, and its end now, or a day between two without plays.
        if (!joined || !goesOn) [points appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(at.x - kDot / 2 - width / 2, at.y - kDot / 2 - width / 2, kDot + width, kDot + width)]];
    }
    // The line is cut out of what it crosses.
    path.lineCapStyle = kCGLineCapRound;
    path.lineWidth = width + 4;
    [SGCardBackground() setStroke];
    [path stroke];
    path.lineWidth = width;
    [color setStroke];
    [path stroke];
    [color setFill];
    [points fill];
}

- (void)drawRect:(CGRect)rect {
    if (!_entries.count) return;
    CGRect field = self.field;
    UIFont *font = SGChartLabelFont();
    CGFloat half = font.lineHeight / 2;
    NSMutableParagraphStyle *right = [NSMutableParagraphStyle new], *cut = [NSMutableParagraphStyle new];
    right.alignment = NSTextAlignmentRight;
    cut.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *gray = @{NSFontAttributeName: font, NSForegroundColorAttributeName: SGGrey(), NSParagraphStyleAttributeName: cut};
    NSDictionary *number = @{NSFontAttributeName: font, NSForegroundColorAttributeName: SGGrey(), NSParagraphStyleAttributeName: right};

    void (^level)(NSUInteger, NSString *) = ^(NSUInteger place, NSString *text) {
        CGFloat y = [self yOf:place in:field];
        [[UIColor colorWithWhite:1 alpha:0.08] setFill];
        UIRectFillUsingBlendMode(CGRectMake(CGRectGetMinX(field), y - 0.5, field.size.width, 1), kCGBlendModeNormal);
        [text drawInRect:CGRectMake(-12, y - half, kAxis + 4, font.lineHeight) withAttributes:number];
    };
    for (NSUInteger place = 1; place <= MIN(_levels, (NSUInteger)kPlaces); place++) {
        if (place == 1 || place == 5 || place == kPlaces || (place == _levels && place != 6)) level(place, [NSString stringWithFormat:@"%lu", (unsigned long)place]);
    }
    if (_past) level(kPlaces + 1, [NSString stringWithFormat:@"%d+", kPlaces + 1]);

    // The day read out, behind the lines.
    CGFloat x = [self xOf:_day in:field];
    [[UIColor colorWithWhite:1 alpha:0.3] setFill];
    UIRectFillUsingBlendMode(CGRectMake(x - 0.5, 0, 1, field.size.height), kCGBlendModeNormal);
    CGFloat under = CGRectGetMaxY(field) + 6;
    NSString *first = SGPlacesDay(_days.firstObject.longLongValue, _days), *now = SGL(@"Now");
    [first drawAtPoint:CGPointMake(CGRectGetMinX(field), under) withAttributes:gray];
    CGFloat room = field.size.width - [first sizeWithAttributes:gray].width - 8;
    if ([now sizeWithAttributes:gray].width <= room) [now drawAtPoint:CGPointMake(CGRectGetMaxX(field) - [now sizeWithAttributes:gray].width, under) withAttributes:gray];

    for (NSUInteger i = 0; i < _entries.count; i++) if (i != _line) [self strokeLine:i in:field color:SGChartRest() width:1.5];
    [self strokeLine:_line in:field color:SGAccentMark() width:3];
    NSUInteger place = _entries[_line].places[_day].unsignedIntegerValue;
    if (place) {
        CGPoint at = CGPointMake(x, [self yOf:place in:field]);
        [SGCardBackground() setFill];
        [[UIBezierPath bezierPathWithArcCenter:at radius:8 startAngle:0 endAngle:2 * M_PI clockwise:YES] fill];
        [UIColor.whiteColor setFill];
        [[UIBezierPath bezierPathWithArcCenter:at radius:5.5 startAngle:0 endAngle:2 * M_PI clockwise:YES] fill];
    }

    CGFloat names = CGRectGetMaxX(field) + kNameGap;
    for (NSUInteger i = 0; i < _entries.count; i++) {
        NSMutableDictionary *look = [gray mutableCopy];
        if (i == _line) look[NSForegroundColorAttributeName] = UIColor.whiteColor;
        [_entries[i].name drawInRect:CGRectMake(names, [self yOf:i + 1 in:field] - half, self.bounds.size.width - names, font.lineHeight) withAttributes:look];
    }
}

@end

@implementation SGPlacesChart {
    SGPlacesPlot *_plot;
}

- (instancetype)init {
    SGPlacesPlot *plot = [SGPlacesPlot new];
    if (!(self = [super initWithPlot:plot height:kPlotHeight])) return nil;
    _plot = plot;
    __weak SGPlacesChart *weakSelf = self;
    _plot.chosen = ^{ [weakSelf readOut]; };
    return self;
}

- (void)readOut {
    SGStatEntry *entry = _plot.entries[_plot.line];
    self.name.text = entry.detail.length ? [NSString stringWithFormat:@"%@ · %@", entry.name, entry.detail] : entry.name;
    // The day on a line of its own where the text is large, so it is not what gets cut off.
    NSString *text = _plot.readout;
    NSRange last = [text rangeOfString:@" · " options:NSBackwardsSearch];
    self.readout.text = SGAccessibilityTextSize() ? [text stringByReplacingCharactersInRange:last withString:@"\n"] : text;
}

- (void)showEntries:(NSArray<SGStatEntry *> *)entries days:(NSArray<NSNumber *> *)days written:(NSString *(^)(int64_t value))written {
    [self fitText];
    _plot.written = written;
    NSArray<SGStatEntry *> *drawn = [entries subarrayWithRange:NSMakeRange(0, MIN(entries.count, (NSUInteger)kLines))];
    if (![_plot.entries isEqualToArray:drawn]) {
        _plot.line = 0;
        _plot.day = days.count - 1;
        _plot.days = days;
        _plot.entries = drawn;
    }
    [_plot setNeedsDisplay];
    [self readOut];
}

@end
