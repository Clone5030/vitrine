#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "SGPlacesChart.h"

enum { kLines = 5, kPlaces = 10 };   // the lines drawn, and the places with a level of their own: all below them share one
static const CGFloat kSide = 16, kPlotHeight = 220, kAxis = 28, kNameGap = 10, kDot = 4;

NSString *SGPlacesDay(int64_t day, NSArray<NSNumber *> *days) {
    static NSDateFormatter *formatter;
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:SGLanguageInUse()];
    }
    BOOL years = days.lastObject.longLongValue - days.firstObject.longLongValue > 300 * 86400;
    [formatter setLocalizedDateFormatFromTemplate:years ? @"dMMMy" : @"dMMM"];
    return [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:day]];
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

@interface SGPlacesPlot : UIView <UIGestureRecognizerDelegate>
@property (nonatomic, copy) NSArray<SGStatEntry *> *entries;
@property (nonatomic, copy) NSArray<NSNumber *> *days;
@property (nonatomic) NSUInteger line, day;   // the chosen ones
@property (nonatomic, copy) void (^chosen)(void);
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
    UIPanGestureRecognizer *_drag;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentMode = UIViewContentModeRedraw;
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
    _drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
    _drag.maximumNumberOfTouches = 1;
    _drag.delegate = self;
    [self addGestureRecognizer:_drag];
    return self;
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
    unsigned long place = entry.places[_day].unsignedLongValue, plays = entry.playsThen[_day].unsignedLongValue;
    NSString *when = _day + 1 == _days.count ? SGL(@"Now") : SGPlacesDay(_days[_day].longLongValue, _days);
    if (!place) return [@[SGL(@"No plays"), when] componentsJoinedByString:@" · "];
    return [@[[NSString stringWithFormat:SGL(@"No. %lu"), place],
              [NSString stringWithFormat:SGL(plays == 1 ? @"%lu play" : @"%lu plays"), plays], when] componentsJoinedByString:@" · "];
}

#pragma mark - where things are

static UIFont *labelFont(void) { return SGCappedFont(SGSubtitleFont(), 15); }

// The lines' own room: the places' numbers left of it, the names right of it, the days under it.
- (CGRect)field {
    CGFloat names = MIN(170, floor(self.bounds.size.width * 0.36));
    CGFloat under = ceil(labelFont().lineHeight) + 6;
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

- (void)tapped:(UITapGestureRecognizer *)tap {
    CGPoint at = [tap locationInView:self];
    CGRect field = self.field;
    NSUInteger day = [self dayAt:at.x], nearest = _line;
    CGFloat least = CGFLOAT_MAX;
    // From the line after the chosen one, so that of lines on one level another tap takes the next.
    for (NSUInteger n = 1; n <= _entries.count; n++) {
        NSUInteger i = (_line + n) % _entries.count, place = _entries[i].places[day].unsignedIntegerValue;
        if (!place) continue;
        CGFloat away = fabs([self yOf:place in:field] - at.y);
        if (away >= least) continue;
        least = away;
        nearest = i;
    }
    [self choose:nearest day:day];
}

- (void)dragged:(UIPanGestureRecognizer *)drag {
    if (drag.state == UIGestureRecognizerStateBegan || drag.state == UIGestureRecognizerStateChanged) {
        [self choose:_line day:[self dayAt:[drag locationInView:self].x]];
    }
}

// Sideways only: up and down is the page's. UIKit asks the touched view for the recognizers of the views around it too,
// the page's scrolling among them.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (recognizer != _drag) return YES;
    CGPoint speed = [_drag velocityInView:self];
    return fabs(speed.x) > fabs(speed.y);
}

// iOS 26 goes back from a drag that starts anywhere on the page; from one on the chart it does not. The one from the
// screen's edge still does.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return [other isKindOfClass:UIPanGestureRecognizer.class] && ![other isKindOfClass:UIScreenEdgePanGestureRecognizer.class]
        && ![other.view isKindOfClass:UIScrollView.class];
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
    UIFont *font = labelFont();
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

    UIColor *rest = [UIColor colorWithWhite:UIAccessibilityDarkerSystemColorsEnabled() ? 0.6 : 0.42 alpha:1];
    for (NSUInteger i = 0; i < _entries.count; i++) if (i != _line) [self strokeLine:i in:field color:rest width:1.5];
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
    UILabel *_name, *_readout;
    SGPlacesPlot *_plot;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = SGCardBackground();
    _name = [UILabel new];
    _name.textColor = UIColor.whiteColor;
    _readout = [UILabel new];
    _readout.textColor = SGGrey();
    _readout.numberOfLines = 2;
    // The plot's elements read the same out.
    _name.isAccessibilityElement = _readout.isAccessibilityElement = NO;
    _plot = [SGPlacesPlot new];
    __weak SGPlacesChart *weakSelf = self;
    _plot.chosen = ^{ [weakSelf readOut]; };
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_name, _readout, _plot]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 2;
    [stack setCustomSpacing:12 afterView:_readout];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:stack];
    NSLayoutConstraint *foot = [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-11];
    foot.priority = UILayoutPriorityRequired - 1;   // against the height the table gives a cell before it has measured it
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11],
        [stack.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:kSide],
        [stack.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-kSide],
        foot,
        [_plot.heightAnchor constraintEqualToConstant:kPlotHeight],
    ]];
    return self;
}

- (void)readOut {
    SGStatEntry *entry = _plot.entries[_plot.line];
    _name.text = entry.detail.length ? [NSString stringWithFormat:@"%@ · %@", entry.name, entry.detail] : entry.name;
    // The day on a line of its own where the text is large, so it is not what gets cut off.
    NSString *text = _plot.readout;
    NSRange last = [text rangeOfString:@" · " options:NSBackwardsSearch];
    _readout.text = SGAccessibilityTextSize() ? [text stringByReplacingCharactersInRange:last withString:@"\n"] : text;
}

- (void)showEntries:(NSArray<SGStatEntry *> *)entries days:(NSArray<NSNumber *> *)days {
    // Read again with each showing, as the text size can change with the page open.
    _name.font = SGTitleFont();
    _readout.font = SGSubtitleFont();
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
