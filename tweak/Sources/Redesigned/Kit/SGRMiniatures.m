#import "SGRMiniatures.h"

static UIColor *white(CGFloat alpha) { return [UIColor colorWithWhite:1 alpha:alpha]; }

// Every shape is given in hundredths of the page: x and width of its width, y and height of its height.
static CGRect part(CGSize page, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    return CGRectMake(page.width * x / 100, page.height * y / 100, page.width * w / 100, page.height * h / 100);
}

static void bar(CGRect frame, CGFloat alpha) {
    [white(alpha) setFill];
    [[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:frame.size.height / 2] fill];
}

static void gradient(UIColor *from, UIColor *to, CGFloat top, CGFloat bottom) {
    NSArray *colors = @[(id)from.CGColor, (id)to.CGColor];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef drawn = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(UIGraphicsGetCurrentContext(), drawn, CGPointMake(0, top), CGPointMake(0, bottom), kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(drawn);
    CGColorSpaceRelease(space);
}

// The cover: a violet-to-orange evening, a pale sun and two dark hills.
static void art(CGRect r, CGFloat corner) {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    [[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:corner] addClip];
    gradient([UIColor colorWithRed:0.20 green:0.16 blue:0.48 alpha:1], [UIColor colorWithRed:0.93 green:0.47 blue:0.36 alpha:1],
             r.origin.y, CGRectGetMaxY(r));
    CGFloat w = r.size.width, h = r.size.height, x = r.origin.x, y = r.origin.y;
    [[UIColor colorWithRed:1 green:0.86 blue:0.62 alpha:1] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x + w * 0.52, y + h * 0.16, w * 0.3, w * 0.3)] fill];
    [[UIColor colorWithRed:0.14 green:0.10 blue:0.30 alpha:1] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x - w * 0.45, y + h * 0.58, w * 1.3, h * 0.9)] fill];
    [[UIColor colorWithRed:0.09 green:0.07 blue:0.20 alpha:1] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x + w * 0.3, y + h * 0.72, w * 1.2, h * 0.9)] fill];
    CGContextRestoreGState(context);
}

// The title, the artist and the row of buttons both kinds of page head show in the same place.
static void head(CGSize page) {
    bar(part(page, 22, 58, 56, 4.5), 0.92);
    bar(part(page, 32, 65, 36, 3), 0.45);
    bar(part(page, 33, 73, 34, 8), 0.92);
    [white(0.25) setFill];
    CGFloat side = page.height * 0.08;
    for (NSNumber *x in @[@19, @81]) {
        CGRect dot = CGRectMake(page.width * x.doubleValue / 100 - side / 2, page.height * 0.73, side, side);
        [[UIBezierPath bezierPathWithOvalInRect:dot] fill];
    }
    bar(part(page, 10, 88, 60, 3), 0.22);
}

static void draw(SGRMiniature kind, CGSize page) {
    switch (kind) {
        case SGRMiniatureSquareCover:
            art(part(page, 22, 9, 56, 56 * page.width / page.height), page.width * 0.04);
            head(page);
            break;
        case SGRMiniatureFullCover:
            art(part(page, 0, 0, 100, 68), 0);
            // Into the page's black under the title, as the real header fades.
            gradient([UIColor colorWithWhite:0 alpha:0], UIColor.blackColor, page.height * 0.42, page.height * 0.68);
            head(page);
            break;
        case SGRMiniatureTrackNumbers:
            for (int i = 0; i < 4; i++) {
                CGFloat y = 11 + i * 21;
                NSDictionary *look = @{NSFontAttributeName: [UIFont systemFontOfSize:page.height * 0.14 weight:UIFontWeightBold],
                                       NSForegroundColorAttributeName: white(0.95)};
                [[NSString stringWithFormat:@"%d", i + 1] drawAtPoint:CGPointMake(page.width * 0.12, page.height * (y - 3) / 100)
                                                       withAttributes:look];
                bar(part(page, 36, y + 2, i % 2 ? 38 : 52, 5), 0.45);
            }
            break;
        case SGRMiniaturePlayCounts:
            for (int i = 0; i < 4; i++) {
                CGFloat y = 11 + i * 21;
                bar(part(page, 12, y, i % 2 ? 50 : 68, 5), 0.45);
                // A play mark and the count after it.
                CGRect mark = part(page, 12, y + 8, 9, 6);
                UIBezierPath *play = [UIBezierPath bezierPath];
                [play moveToPoint:mark.origin];
                [play addLineToPoint:CGPointMake(CGRectGetMaxX(mark), CGRectGetMidY(mark))];
                [play addLineToPoint:CGPointMake(mark.origin.x, CGRectGetMaxY(mark))];
                [white(0.95) setFill];
                [play fill];
                bar(part(page, 26, y + 8.5, i % 2 ? 24 : 32, 5), 0.95);
            }
            break;
        case SGRMiniatureNote:
            art(part(page, 30, 8, 40, 40 * page.width / page.height), page.width * 0.04);
            for (int i = 0; i < 3; i++) bar(part(page, 12, 44 + i * 7, 76, 3), 0.25);
            // The note: a paragraph, brighter than the tracks above it.
            for (int i = 0; i < 4; i++) bar(part(page, 12, 70 + i * 6, i == 3 ? 46 : 76, 3), 0.95);
            break;
    }
}

UIImage *SGRMiniatureImage(SGRMiniature kind, CGSize size) {
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGRect page = {CGPointZero, size};
        UIBezierPath *edge = [UIBezierPath bezierPathWithRoundedRect:page cornerRadius:size.width * 0.12];
        [edge addClip];
        [UIColor.blackColor setFill];
        [edge fill];
        draw(kind, size);
        // A hairline, so the black page shows its shape on a dark card: half of it falls outside the clip.
        [white(0.3) setStroke];
        edge.lineWidth = 1.5;
        [edge stroke];
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}
