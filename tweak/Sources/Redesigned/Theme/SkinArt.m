#import "SkinArt.h"
#import "Core/SGVitrineMark.h"
#import "Settings/SGMarquee.h"

UIColor *SGRHex(uint32_t rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0 green:((rgb >> 8) & 0xff) / 255.0 blue:(rgb & 0xff) / 255.0 alpha:alpha];
}

#pragma mark - paths

// An arc as SVG writes one, its two radii the same and unturned.
static void arc(CGMutablePathRef path, CGFloat radius, BOOL large, BOOL sweep, CGPoint to) {
    CGPoint from = CGPathGetCurrentPoint(path);
    CGFloat dx = (to.x - from.x) / 2, dy = (to.y - from.y) / 2, half = hypot(dx, dy);
    if (half <= 0) return;
    radius = MAX(radius, half);
    CGFloat away = sqrt(MAX(0, radius * radius - half * half)) * (large == sweep ? -1 : 1);
    CGPoint center = CGPointMake(from.x + dx - away * dy / half, from.y + dy + away * dx / half);
    CGPathAddArc(path, NULL, center.x, center.y, radius, atan2(from.y - center.y, from.x - center.x), atan2(to.y - center.y, to.x - center.x), !sweep);
}

CGPathRef SGRPathMake(NSString *text) {
    CGMutablePathRef path = CGPathCreateMutable();
    NSScanner *scanner = [NSScanner scannerWithString:text];
    scanner.charactersToBeSkipped = [NSCharacterSet characterSetWithCharactersInString:@" ,"];
    NSCharacterSet *letters = [NSCharacterSet characterSetWithCharactersInString:@"MLHVCQAZ"];
    NSString *run = nil;
    while ([scanner scanCharactersFromSet:letters intoString:&run]) {
        for (NSUInteger i = 0; i < run.length; i++) {
            unichar command = [run characterAtIndex:i];
            if (command == 'Z') { CGPathCloseSubpath(path); continue; }
            double n[7] = {0};
            int wanted = command == 'C' ? 6 : command == 'Q' ? 4 : command == 'A' ? 7 : command == 'H' || command == 'V' ? 1 : 2;
            for (int k = 0; k < wanted; k++) if (![scanner scanDouble:&n[k]]) return path;
            CGPoint at = CGPathIsEmpty(path) ? CGPointZero : CGPathGetCurrentPoint(path);
            switch (command) {
                case 'M': CGPathMoveToPoint(path, NULL, n[0], n[1]); break;
                case 'L': CGPathAddLineToPoint(path, NULL, n[0], n[1]); break;
                case 'H': CGPathAddLineToPoint(path, NULL, n[0], at.y); break;
                case 'V': CGPathAddLineToPoint(path, NULL, at.x, n[0]); break;
                case 'C': CGPathAddCurveToPoint(path, NULL, n[0], n[1], n[2], n[3], n[4], n[5]); break;
                case 'Q': CGPathAddQuadCurveToPoint(path, NULL, n[0], n[1], n[2], n[3]); break;
                case 'A': arc(path, n[0], n[3] != 0, n[4] != 0, CGPointMake(n[5], n[6])); break;
            }
        }
    }
    return path;
}

CGPathRef SGRCorners(CGRect r, CGFloat tl, CGFloat tr, CGFloat br, CGFloat bl) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGFloat x0 = CGRectGetMinX(r), y0 = CGRectGetMinY(r), x1 = CGRectGetMaxX(r), y1 = CGRectGetMaxY(r);
    CGPathMoveToPoint(path, NULL, x0 + tl, y0);
    CGPathAddArcToPoint(path, NULL, x1, y0, x1, y1, tr);
    CGPathAddArcToPoint(path, NULL, x1, y1, x0, y1, br);
    CGPathAddArcToPoint(path, NULL, x0, y1, x0, y0, bl);
    CGPathAddArcToPoint(path, NULL, x0, y0, x1, y0, tl);
    CGPathCloseSubpath(path);
    return path;
}

static CGPathRef rounded(CGRect rect, CGFloat radius) CF_RETURNS_RETAINED;
static CGPathRef rounded(CGRect rect, CGFloat radius) {
    radius = MAX(0, MIN(radius, MIN(rect.size.width, rect.size.height) / 2));
    return SGRCorners(rect, radius, radius, radius, radius);
}

#pragma mark - fills

void SGRFill(CGContextRef context, CGPathRef path, UIColor *color) {
    CGContextAddPath(context, path);
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextFillPath(context);
}

void SGRStroke(CGContextRef context, CGPathRef path, UIColor *color, CGFloat width) {
    CGContextAddPath(context, path);
    CGContextSetStrokeColorWithColor(context, color.CGColor);
    CGContextSetLineWidth(context, width);
    CGContextStrokePath(context);
}

void SGRBox(CGContextRef context, CGRect rect, CGFloat radius, UIColor *color) {
    CGPathRef path = rounded(rect, radius);
    SGRFill(context, path, color);
    CGPathRelease(path);
}

void SGREdge(CGContextRef context, CGRect rect, CGFloat radius, UIColor *color, CGFloat width) {
    CGPathRef path = rounded(rect, radius);
    SGRStroke(context, path, color, width);
    CGPathRelease(path);
}

static CGGradientRef gradient(const SGRStop *stops, int count) CF_RETURNS_RETAINED;
static CGGradientRef gradient(const SGRStop *stops, int count) {
    NSMutableArray *colors = [NSMutableArray array];
    CGFloat at[16];
    count = MIN(count, 16);
    for (int i = 0; i < count; i++) {
        [colors addObject:(id)SGRHex(stops[i].rgb, stops[i].alpha).CGColor];
        at[i] = stops[i].at;
    }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef made = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, at);
    CGColorSpaceRelease(space);
    return made;
}

void SGRShade(CGContextRef context, CGPathRef path, CGPoint from, CGPoint to, const SGRStop *stops, int count) {
    CGGradientRef shade = gradient(stops, count);
    CGContextSaveGState(context);
    CGContextAddPath(context, path);
    CGContextClip(context);
    CGContextDrawLinearGradient(context, shade, from, to, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(context);
    CGGradientRelease(shade);
}

void SGRShadeBox(CGContextRef context, CGRect rect, CGFloat radius, const SGRStop *stops, int count) {
    CGPathRef path = rounded(rect, radius);
    SGRShade(context, path, rect.origin, CGPointMake(rect.origin.x, CGRectGetMaxY(rect)), stops, count);
    CGPathRelease(path);
}

void SGRBall(CGContextRef context, CGPoint center, CGFloat radius, CGPoint focus, CGFloat reach, UIColor *inner, UIColor *outer) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef glow = CGGradientCreateWithColors(space, (__bridge CFArrayRef)@[(id)inner.CGColor, (id)outer.CGColor], NULL);
    CGContextSaveGState(context);
    CGContextAddEllipseInRect(context, CGRectMake(center.x - radius, center.y - radius, 2 * radius, 2 * radius));
    CGContextClip(context);
    CGContextDrawRadialGradient(context, glow, focus, 0, focus, reach, kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(context);
    CGGradientRelease(glow);
    CGColorSpaceRelease(space);
}

void SGRDot(CGContextRef context, CGFloat x, CGFloat y, CGFloat radius, UIColor *color) {
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(x - radius, y - radius, 2 * radius, 2 * radius));
}

#pragma mark - type

UIFont *SGRNarrowFont(CGFloat size, BOOL bold) {
    UIFont *font = [UIFont fontWithName:bold ? @"Verdana-Bold" : @"Verdana" size:size] ?: [UIFont systemFontOfSize:size];
    return [UIFont fontWithDescriptor:[font.fontDescriptor fontDescriptorWithMatrix:CGAffineTransformMakeScale(0.9, 1)] size:size];
}

void SGRText(NSString *text, CGFloat x, CGFloat y, UIFont *font, UIColor *color, int align, CGFloat most) {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *look = @{NSFontAttributeName: font, NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: style};
    CGFloat width = ceil([text sizeWithAttributes:look].width);
    if (most > 0) width = MIN(width, most);
    CGFloat left = align < 0 ? x : align > 0 ? x - width : x - width / 2;
    [text drawInRect:CGRectMake(left, y - font.lineHeight / 2, width + 1, font.lineHeight) withAttributes:look];
}

// The classic 5x7 table, space to underscore, then { | } ~: five columns a character, the lowest bit at the top.
static const uint8_t kPixels[][5] = {
    {0x00,0x00,0x00,0x00,0x00},{0x00,0x00,0x5F,0x00,0x00},{0x00,0x07,0x00,0x07,0x00},{0x14,0x7F,0x14,0x7F,0x14},{0x24,0x2A,0x7F,0x2A,0x12},
    {0x23,0x13,0x08,0x64,0x62},{0x36,0x49,0x55,0x22,0x50},{0x00,0x05,0x03,0x00,0x00},{0x00,0x1C,0x22,0x41,0x00},{0x00,0x41,0x22,0x1C,0x00},
    {0x08,0x2A,0x1C,0x2A,0x08},{0x08,0x08,0x3E,0x08,0x08},{0x00,0x50,0x30,0x00,0x00},{0x08,0x08,0x08,0x08,0x08},{0x00,0x60,0x60,0x00,0x00},
    {0x20,0x10,0x08,0x04,0x02},{0x3E,0x51,0x49,0x45,0x3E},{0x00,0x42,0x7F,0x40,0x00},{0x42,0x61,0x51,0x49,0x46},{0x21,0x41,0x45,0x4B,0x31},
    {0x18,0x14,0x12,0x7F,0x10},{0x27,0x45,0x45,0x45,0x39},{0x3C,0x4A,0x49,0x49,0x30},{0x01,0x71,0x09,0x05,0x03},{0x36,0x49,0x49,0x49,0x36},
    {0x06,0x49,0x49,0x29,0x1E},{0x00,0x36,0x36,0x00,0x00},{0x00,0x56,0x36,0x00,0x00},{0x00,0x08,0x14,0x22,0x41},{0x14,0x14,0x14,0x14,0x14},
    {0x41,0x22,0x14,0x08,0x00},{0x02,0x01,0x51,0x09,0x06},{0x32,0x49,0x79,0x41,0x3E},{0x7E,0x11,0x11,0x11,0x7E},{0x7F,0x49,0x49,0x49,0x36},
    {0x3E,0x41,0x41,0x41,0x22},{0x7F,0x41,0x41,0x22,0x1C},{0x7F,0x49,0x49,0x49,0x41},{0x7F,0x09,0x09,0x01,0x01},{0x3E,0x41,0x41,0x51,0x32},
    {0x7F,0x08,0x08,0x08,0x7F},{0x00,0x41,0x7F,0x41,0x00},{0x20,0x40,0x41,0x3F,0x01},{0x7F,0x08,0x14,0x22,0x41},{0x7F,0x40,0x40,0x40,0x40},
    {0x7F,0x02,0x04,0x02,0x7F},{0x7F,0x04,0x08,0x10,0x7F},{0x3E,0x41,0x41,0x41,0x3E},{0x7F,0x09,0x09,0x09,0x06},{0x3E,0x41,0x51,0x21,0x5E},
    {0x7F,0x09,0x19,0x29,0x46},{0x46,0x49,0x49,0x49,0x31},{0x01,0x01,0x7F,0x01,0x01},{0x3F,0x40,0x40,0x40,0x3F},{0x1F,0x20,0x40,0x20,0x1F},
    {0x7F,0x20,0x18,0x20,0x7F},{0x63,0x14,0x08,0x14,0x63},{0x03,0x04,0x78,0x04,0x03},{0x61,0x51,0x49,0x45,0x43},{0x00,0x00,0x7F,0x41,0x41},
    {0x02,0x04,0x08,0x10,0x20},{0x41,0x41,0x7F,0x00,0x00},{0x04,0x02,0x01,0x02,0x04},{0x40,0x40,0x40,0x40,0x40},
    {0x00,0x08,0x36,0x41,0x00},{0x00,0x00,0x7F,0x00,0x00},{0x00,0x41,0x36,0x08,0x00},{0x08,0x04,0x08,0x10,0x08},
};

static int pixelIndex(unichar c) {
    if (c >= 'a' && c <= 'z') c -= 'a' - 'A';
    if (c >= ' ' && c <= '_') return c - ' ';
    if (c >= '{' && c <= '~') return 64 + c - '{';
    return -1;
}

// Without the accents and the curly quotes the table has no dots for.
static NSString *plain(NSString *text) {
    NSString *folded = [text stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    return [[folded stringByReplacingOccurrencesOfString:@"’" withString:@"'"] stringByReplacingOccurrencesOfString:@"…" withString:@"..."];
}

BOOL SGRPixelCan(NSString *text) {
    NSString *folded = plain(text);
    for (NSUInteger i = 0; i < folded.length; i++) if (pixelIndex([folded characterAtIndex:i]) < 0) return NO;
    return YES;
}

static UIFont *fallback(CGFloat dot) {
    return [UIFont fontWithName:@"Menlo-Bold" size:dot * 8.6] ?: [UIFont monospacedSystemFontOfSize:dot * 8.6 weight:UIFontWeightBold];
}

CGFloat SGRPixelWidth(NSString *text, CGFloat dot) {
    if (!SGRPixelCan(text)) return ceil([text sizeWithAttributes:@{NSFontAttributeName: fallback(dot)}].width);
    return plain(text).length * 6 * dot - dot;
}

void SGRPixel(CGContextRef context, NSString *text, CGFloat x, CGFloat y, CGFloat dot, UIColor *color, int align) {
    CGFloat width = SGRPixelWidth(text, dot);
    CGFloat left = align < 0 ? x : align > 0 ? x - width : x - width / 2;
    if (!SGRPixelCan(text)) {
        SGRText(text, left, y + 3.5 * dot, fallback(dot), color, -1, 0);
        return;
    }
    NSString *folded = plain(text);
    CGContextSetFillColorWithColor(context, color.CGColor);
    for (NSUInteger i = 0; i < folded.length; i++, left += 6 * dot) {
        const uint8_t *columns = kPixels[MAX(0, pixelIndex([folded characterAtIndex:i]))];
        for (int column = 0; column < 5; column++) {
            for (int row = 0; row < 7; row++) {
                if (columns[column] >> row & 1) CGContextFillRect(context, CGRectMake(left + column * dot, y + row * dot, dot * 0.94, dot * 0.94));
            }
        }
    }
}

@implementation SGRSlidingLabel {
    SGMarqueeLabel *_run;   // there while the text does not fit
    NSString *_running;     // what it was made for
}

- (BOOL)slides { return _run != nil; }
- (CGFloat)textWidth { return [self.text sizeWithAttributes:@{NSFontAttributeName: self.font}].width; }
- (void)fill:(SGMarqueeLabel *)run {
    run.text = self.text;
    run.font = self.font;
    run.textColor = self.textColor;
}

// A new scroll for another text, type, color or room; none while the text fits, which the label then draws itself.
- (void)slide {
    CGSize size = self.bounds.size;
    // It would stand still there and end in "…", which the label itself does.
    BOOL still = UIAccessibilityIsReduceMotionEnabled() || NSProcessInfo.processInfo.lowPowerModeEnabled;
    // A clear label is there for VoiceOver alone, and a scroll no one sees costs as much as another.
    BOOL over = !still && self.text.length && size.width > 0 && CGColorGetAlpha(self.textColor.CGColor) > 0 && [self textWidth] > size.width + 0.5;
    NSString *what = over ? [NSString stringWithFormat:@"%@|%@|%.2f|%@|%@", self.text, self.font.fontName, self.font.pointSize, self.textColor, NSStringFromCGSize(size)] : nil;
    if (what == _running || [what isEqualToString:_running]) return;
    _running = what;
    [_run removeFromSuperview];
    _run = nil;
    if (over) {
        _run = [[SGMarqueeLabel alloc] initWithFrame:self.bounds];
        _run.userInteractionEnabled = NO;
        _run.held = _held;
        _run.rest = _hurried ? 0.5 : 0;
        _run.speed = _hurried ? 65 : 0;
        _run.accessibilityElementsHidden = YES;   // this label says it
        [self fill:_run];
        [self addSubview:_run];
    }
    [self setNeedsDisplay];
}

- (void)setHeld:(BOOL)held { _held = held; _run.held = held; [self slide]; }
- (void)scrollAgain { [_run scrollAgain]; }
- (void)setText:(NSString *)text { [super setText:text]; [self slide]; }
- (void)setFont:(UIFont *)font { [super setFont:font]; [self slide]; }
- (void)setTextColor:(UIColor *)color { [super setTextColor:color]; [self slide]; }
- (void)layoutSubviews { [super layoutSubviews]; [self slide]; }
- (void)drawTextInRect:(CGRect)rect { if (!_run) [super drawTextInRect:rect]; }
@end

@implementation SGRPixelLabel
- (CGFloat)textWidth {
    return SGRPixelCan(self.text) ? SGRPixelWidth(self.text, self.font.pointSize / 8) : [super textWidth];
}

// The pixel line goes in as one picture.
- (void)fill:(SGMarqueeLabel *)run {
    if (!SGRPixelCan(self.text)) {
        [super fill:run];
        return;
    }
    CGFloat dot = self.font.pointSize / 8;
    NSString *text = self.text;
    UIColor *color = self.textColor;
    NSTextAttachment *picture = [NSTextAttachment new];
    picture.image = SGRArtImage(CGSizeMake(ceil([self textWidth]) + 1, ceil(7 * dot)), 1, ^(CGContextRef context) {
        SGRPixel(context, text, 0, 0, dot, color, -1);
    });
    picture.bounds = CGRectMake(0, 0, picture.image.size.width, picture.image.size.height);
    run.attributedText = [NSAttributedString attributedStringWithAttachment:picture];
}

- (void)drawTextInRect:(CGRect)rect {
    NSString *text = self.text;
    if (!text.length) return;
    if ([self slides] || !SGRPixelCan(text)) {
        [super drawTextInRect:rect];   // which draws nothing while the text scrolls
        return;
    }
    CGFloat dot = self.font.pointSize / 8, room = self.bounds.size.width + 0.5;
    if ([self textWidth] > room) {
        NSUInteger fits = (NSUInteger)MAX(0, (room + dot) / (6 * dot) - 3);
        text = [[text substringToIndex:MIN(fits, text.length)] stringByAppendingString:@"..."];
    }
    NSTextAlignment align = self.textAlignment;
    CGFloat x = align == NSTextAlignmentRight ? CGRectGetMaxX(rect) : align == NSTextAlignmentCenter ? CGRectGetMidX(rect) : CGRectGetMinX(rect);
    SGRPixel(UIGraphicsGetCurrentContext(), text, x, CGRectGetMidY(rect) - 3.5 * dot, dot, self.textColor,
             align == NSTextAlignmentRight ? 1 : align == NSTextAlignmentCenter ? 0 : -1);
}
@end

#pragma mark - glyphs

void SGRTriangle(CGContextRef context, CGFloat x, CGFloat y, CGFloat size, int way, UIColor *color) {
    CGContextMoveToPoint(context, x - size * 0.5 * way, y - size * 0.62);
    CGContextAddLineToPoint(context, x + size * 0.62 * way, y);
    CGContextAddLineToPoint(context, x - size * 0.5 * way, y + size * 0.62);
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextFillPath(context);
}

void SGRPlayGlyph(CGContextRef context, CGFloat x, CGFloat y, CGFloat size, UIColor *color, BOOL playing) {
    if (!playing) {
        SGRTriangle(context, x + size * 0.06, y, size, 1, color);
        return;
    }
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextFillRect(context, CGRectMake(x - size * 0.45, y - size * 0.6, size * 0.32, size * 1.2));
    CGContextFillRect(context, CGRectMake(x + size * 0.13, y - size * 0.6, size * 0.32, size * 1.2));
}

void SGRSpeakerGlyph(CGContextRef context, CGFloat x, CGFloat y, UIColor *color) {
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextFillRect(context, CGRectMake(x - 7, y - 3, 5, 6));
    CGContextMoveToPoint(context, x - 2, y - 3);
    CGContextAddLineToPoint(context, x + 4, y - 8);
    CGContextAddLineToPoint(context, x + 4, y + 8);
    CGContextAddLineToPoint(context, x - 2, y + 3);
    CGContextFillPath(context);
}

void SGRHeartGlyph(CGContextRef context, CGFloat x, CGFloat y, CGFloat s, UIColor *color, BOOL filled) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, x, y + s * 0.8);
    CGPathAddCurveToPoint(path, NULL, x - s * 1.3, y - s * 0.05, x - s * 0.7, y - s * 1.05, x, y - s * 0.35);
    CGPathAddCurveToPoint(path, NULL, x + s * 0.7, y - s * 1.05, x + s * 1.3, y - s * 0.05, x, y + s * 0.8);
    if (filled) SGRFill(context, path, color);
    else SGRStroke(context, path, color, 2);
    CGPathRelease(path);
}

void SGRShuffleGlyph(CGContextRef context, CGFloat x, CGFloat y, UIColor *color) {
    CGPathRef path = SGRPathMake([NSString stringWithFormat:@"M%f %f H%f L%f %f H%f M%f %f H%f L%f %f H%f",
        x - 8, y - 5, x - 4, x + 3, y + 5, x + 6, x - 8, y + 5, x - 4, x + 3, y - 5, x + 6]);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    SGRStroke(context, path, color, 2);
    CGPathRelease(path);
    SGRTriangle(context, x + 8, y - 5, 5.5, 1, color);
    SGRTriangle(context, x + 8, y + 5, 5.5, 1, color);
}

void SGRRepeatGlyph(CGContextRef context, CGFloat x, CGFloat y, UIColor *color, BOOL one) {
    SGREdge(context, CGRectMake(x - 8, y - 5.5, 16, 11), 5, color, 2);
    SGRTriangle(context, x + 1, y - 5.5, 6.5, 1, color);
    if (one) SGRText(@"1", x, y + 0.5, [UIFont systemFontOfSize:8 weight:UIFontWeightHeavy], color, 0, 0);
}

#pragma mark - glass

void SGRGlossOrb(CGContextRef context, CGFloat x, CGFloat y, CGFloat r, uint32_t lit, uint32_t rim) {
    SGRDot(context, x, y, r + 2, SGRHex(0x08143c, 0.5));
    SGRBall(context, CGPointMake(x, y), r, CGPointMake(x, y + r * 0.5), r * 1.55, SGRHex(lit, 1), SGRHex(rim, 1));
    CGPathRef shine = CGPathCreateWithEllipseInRect(CGRectMake(x - r * 0.72, y - r * 0.9, r * 1.44, r * 0.9), NULL);
    SGRShade(context, shine, CGPointMake(x, y - r), CGPointMake(x, y), SGRStops({0, 0xffffff, 0.92}, {1, 0xffffff, 0.04}));
    CGPathRelease(shine);
}

void SGRAppMark(CGContextRef context, CGFloat x, CGFloat y) {
    SGVitrineMarkDraw(context, CGRectMake(x - 12, y - 12, 24, 24), UIColor.whiteColor);
}

void SGRWindowGlyphs(CGContextRef context, CGFloat top, BOOL maximized) {
    UIColor *white = UIColor.whiteColor;
    CGContextSetFillColorWithColor(context, white.CGColor);
    CGContextSetStrokeColorWithColor(context, white.CGColor);
    CGContextSetLineWidth(context, 2);
    CGContextFillRect(context, CGRectMake(320, top + 85, 12, 4));
    if (maximized) {
        CGContextStrokeRect(context, CGRectMake(367, top + 73, 10, 10));
        CGContextStrokeRect(context, CGRectMake(362, top + 79, 10, 10));
    } else {
        CGContextStrokeRect(context, CGRectMake(364, top + 75, 13, 12));
        CGContextFillRect(context, CGRectMake(363, top + 73, 15, 3.5));
    }
    CGPathRef cross = SGRPathMake([NSString stringWithFormat:@"M402.5 %f L415.5 %f M415.5 %f L402.5 %f", top + 73.5, top + 86.5, top + 73.5, top + 86.5]);
    SGRStroke(context, cross, white, 3);
    CGPathRelease(cross);
}

UIImage *SGRArtImage(CGSize size, CGFloat unit, void (^draw)(CGContextRef context)) {
    CGSize points = CGSizeMake(ceil(size.width * unit), ceil(size.height * unit));
    if (points.width <= 0 || points.height <= 0) return nil;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:points] imageWithActions:^(UIGraphicsImageRendererContext *renderer) {
        CGContextScaleCTM(renderer.CGContext, unit, unit);
        draw(renderer.CGContext);
    }];
}
