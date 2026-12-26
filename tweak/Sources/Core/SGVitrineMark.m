#import "SGVitrineMark.h"

// Each reed is a lens that turns its strip of the ball over, so its curve faces the middle. Four reeds, as more of them
// run together at this size.
void SGVitrineMarkDraw(CGContextRef context, CGRect rect, UIColor *color) {
    // The right half from the middle out, mirrored for the left: upright on the outside, and falling by `drop` in a
    // quarter ellipse toward the middle. Half heights, in points.
    static const struct { CGFloat tall, drop; } reeds[] = {{10.3, 4.2}, {7.4, 7.4}};
    // Whole pixels at 3x: reeds of 13 and gaps of 5, so the middle gap is centered on a half pixel.
    const CGFloat center = 12 + 1 / 6.0, width = 13 / 3.0, gap = 5 / 3.0, corner = 0.3;
    const int steps = 40;
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, rect.origin.x, rect.origin.y);
    CGContextScaleCTM(context, rect.size.width / 24, rect.size.height / 24);
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextSetStrokeColorWithColor(context, color.CGColor);
    CGContextSetLineWidth(context, corner * 2);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    for (int i = 0; i < 2; i++) {
        CGFloat left = gap / 2 + i * (width + gap);
        for (int half = -1; half <= 1; half += 2) {
            CGMutablePathRef reed = CGPathCreateMutable();
            for (int side = -1; side <= 1; side += 2) {
                for (int step = 0; step <= steps; step++) {
                    // Drawn smaller by the corner's radius, and a round stroke that wide brings the size back.
                    // Closer steps at the ends, where the curve is steep.
                    CGFloat along = (1 - cos(M_PI * (side < 0 ? step : steps - step) / steps)) / 2;
                    CGFloat x = corner + (width - 2 * corner) * along, inward = 1 - x / width;
                    CGFloat height = reeds[i].tall - reeds[i].drop * (1 - sqrt(1 - inward * inward)) - corner;
                    CGPoint point = CGPointMake(center + half * (left + x), 12 + side * height);
                    if (CGPathIsEmpty(reed)) CGPathMoveToPoint(reed, NULL, point.x, point.y);
                    else CGPathAddLineToPoint(reed, NULL, point.x, point.y);
                }
            }
            CGPathCloseSubpath(reed);
            CGContextAddPath(context, reed);
            CGContextDrawPath(context, kCGPathFillStroke);
            CGPathRelease(reed);
        }
    }
    CGContextRestoreGState(context);
}
