#import "SGStageArt.h"
#import "Settings/SGPageStyle.h"
#import "Core/SGCore.h"

const CGFloat SGStageArtSize = 64;

static UIColor *white(CGFloat alpha) { return [UIColor colorWithWhite:1 alpha:alpha]; }

#pragma mark - the parts

static UIBezierPath *circle(CGFloat x, CGFloat y, CGFloat r) {
    return [UIBezierPath bezierPathWithArcCenter:CGPointMake(x, y) radius:r startAngle:0 endAngle:2 * M_PI clockwise:YES];
}

static UIBezierPath *line(CGFloat x, CGFloat y, CGFloat toX, CGFloat toY) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(x, y)];
    [path addLineToPoint:CGPointMake(toX, toY)];
    return path;
}

static UIBezierPath *box(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat r) {
    return [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, w, h) cornerRadius:r];
}

static const CGFloat kLine = 1.5;

// A thing: dark, with a white edge, over what was drawn before it.
static void thing(UIBezierPath *path) {
    path.lineWidth = kLine;
    path.lineJoinStyle = kCGLineJoinRound;
    [[UIColor colorWithWhite:0.07 alpha:1] setFill];
    [path fill];
    [white(1) setStroke];
    [path stroke];
}

static void detail(UIBezierPath *path) {
    path.lineWidth = 1;
    path.lineCapStyle = kCGLineCapRound;
    [white(0.75) setStroke];
    [path stroke];
}

static void dot(CGFloat x, CGFloat y, CGFloat r) {
    [white(1) setFill];
    [circle(x, y, r) fill];
}

static void drawKit(void) {
    thing(circle(0, -15, 5));                                       // the stool
    thing(box(-7.5, 2, 15, 15, 3));                                 // the kick, lying on its side
    detail(line(-7.5, 6, 7.5, 6));
    thing(circle(-13, -6, 6.5));                                    // the snare
    detail(circle(-13, -6, 4));
    thing(circle(13.5, -6.5, 7.5));                                 // the floor tom
    detail(circle(13.5, -6.5, 5));
    thing(circle(-5.6, 0.5, 5.3));                                  // the two toms on the kick
    thing(circle(5.6, 0.5, 5.3));
    for (int side = -1; side <= 1; side += 2) {                     // the cymbals
        thing(circle(side * 15.5, 8.5, 7));
        dot(side * 15.5, 8.5, 1.4);
    }
}

static void drawBass(void) {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextRotateCTM(context, 38 * M_PI / 180);
    CGContextTranslateCTM(context, 0, 1);
    thing(box(-2, -20, 4, 25, 0));
    thing(box(-3.2, -26, 6.4, 7, 1.6));
    for (int side = -1; side <= 1; side += 2) for (int peg = 0; peg < 2; peg++) dot(side * 5, -24.2 + peg * 3.6, 1.1);
    UIBezierPath *body = [UIBezierPath bezierPath];
    [body moveToPoint:CGPointMake(-2.5, 4)];
    [body addCurveToPoint:CGPointMake(-9.5, -0.5) controlPoint1:CGPointMake(-4, 1.5) controlPoint2:CGPointMake(-8, -3.5)];
    [body addCurveToPoint:CGPointMake(-8.2, 9) controlPoint1:CGPointMake(-11, 3) controlPoint2:CGPointMake(-8.2, 6)];
    [body addCurveToPoint:CGPointMake(-10.5, 17.5) controlPoint1:CGPointMake(-8.2, 12) controlPoint2:CGPointMake(-11.5, 14)];
    [body addCurveToPoint:CGPointMake(0, 22.5) controlPoint1:CGPointMake(-9.5, 22) controlPoint2:CGPointMake(-4, 22.5)];
    [body addCurveToPoint:CGPointMake(10.5, 17) controlPoint1:CGPointMake(5, 22.5) controlPoint2:CGPointMake(10, 21.5)];
    [body addCurveToPoint:CGPointMake(7.6, 9) controlPoint1:CGPointMake(11, 13.5) controlPoint2:CGPointMake(7.6, 12)];
    [body addCurveToPoint:CGPointMake(8.5, 2) controlPoint1:CGPointMake(7.6, 6) controlPoint2:CGPointMake(9.8, 4.5)];
    [body addCurveToPoint:CGPointMake(2.5, 4) controlPoint1:CGPointMake(7.5, 0) controlPoint2:CGPointMake(4, 1.5)];
    [body closePath];
    thing(body);
    detail(line(-1, -18, -1, 17));
    detail(line(1, -18, 1, 17));
    detail(line(-4, 10, 4, 10));
    detail(line(-4, 17, 4, 17));
    CGContextRestoreGState(context);
}

static void drawKeys(CGFloat x, CGFloat y, CGFloat width, CGFloat height, int keys) {
    thing(box(x, y, width, height, 2.5));
    CGFloat top = y + height * 0.32, key = width / keys;
    detail(line(x, top, x + width, top));
    for (int k = 1; k < keys; k++) {
        detail(line(x + k * key, top, x + k * key, y + height));
        // Two black keys and three, as on every keyboard.
        if (k % 7 == 3 || k % 7 == 0) continue;
        [white(1) setFill];
        [[UIBezierPath bezierPathWithRect:CGRectMake(x + k * key - key * 0.3, top, key * 0.6, height * 0.4)] fill];
    }
}

static void drawMic(void) {
    // The stand's three legs with their feet, then the mic on it, turned to the singer behind it.
    for (int leg = 0; leg < 3; leg++) {
        double angle = (90 + 120 * leg) * M_PI / 180;
        UIBezierPath *path = line(0, 4, 17 * cos(angle), 4 + 17 * sin(angle));
        path.lineWidth = kLine;
        [white(1) setStroke];
        [path stroke];
        dot(17 * cos(angle), 4 + 17 * sin(angle), 2.2);
    }
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextRotateCTM(context, 28 * M_PI / 180);
    UIBezierPath *grip = [UIBezierPath bezierPath];
    [grip moveToPoint:CGPointMake(-4.6, -6)];
    [grip addLineToPoint:CGPointMake(-3, 11)];
    [grip addQuadCurveToPoint:CGPointMake(3, 11) controlPoint:CGPointMake(0, 13.5)];
    [grip addLineToPoint:CGPointMake(4.6, -6)];
    [grip closePath];
    thing(grip);
    thing(circle(0, -11.5, 7.5));
    detail(line(-7, -9, 7, -9));
    dot(0, 1, 1.3);
    CGContextRestoreGState(context);
}

static void drawBand(void) {
    drawKeys(-22, 7, 26, 13, 7);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, -3, -10);
    CGContextScaleCTM(context, 0.72, 0.72);
    drawKit();
    CGContextRestoreGState(context);
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, 12, 6);
    CGContextScaleCTM(context, 0.66, 0.66);
    drawBass();
    CGContextRestoreGState(context);
}

UIImage *SGStagePartImage(SGStagePlace place) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = MAX(format.scale, 3) * 1.2;   // a part in the hand is drawn larger
    CGSize size = CGSizeMake(SGStageArtSize, SGStageArtSize);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *renderer) {
        CGContextRef context = renderer.CGContext;
        CGContextTranslateCTM(context, size.width / 2, size.height / 2);
        // One shadow under all of it, on the lit floor.
        CGContextSetShadowWithColor(context, CGSizeMake(0, 3), 6, [UIColor colorWithWhite:0 alpha:0.7].CGColor);
        CGContextBeginTransparencyLayer(context, NULL);
        switch (place) {
            case SGStageDrums: drawKit(); break;
            case SGStageBass: drawBass(); break;
            case SGStageOther: drawKeys(-22, -9, 44, 18, 14); break;
            case SGStageBand: drawBand(); break;
            default: drawMic();
        }
        CGContextEndTransparencyLayer(context);
    }];
}

UIImage *SGStageLightImage(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        enum { kSide = 256 };
        NSMutableData *pixels = [NSMutableData dataWithLength:kSide * kSide * 4];
        uint8_t *p = pixels.mutableBytes;
        uint32_t noise = 1;
        for (int y = 0; y < kSide; y++) for (int x = 0; x < kSide; x++, p += 4) {
            double r = hypot(x - 127.5, y - 127.5) / 127.5, t = fmax(0, 1 - r * r);
            // A flat, bright middle, a soft edge, and a hair of noise, or the falloff shows as rings.
            noise = noise * 1664525u + 1013904223u;
            double a = 255 * t * t * (0.72 + 0.28 * t) + (t > 0 ? (noise >> 24) / 255.0 : 0);
            p[0] = p[1] = p[2] = p[3] = (uint8_t)fmin(255, a);
        }
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, kSide, kSide, 8, kSide * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGImageRef made = CGBitmapContextCreateImage(context);
        image = [UIImage imageWithCGImage:made];
        CGImageRelease(made);
        CGContextRelease(context);
        CGColorSpaceRelease(space);
    });
    return image;
}

#pragma mark - the listener

static UIView *drawn(CGSize size, void (^draw)(void)) {
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextTranslateCTM(context.CGContext, size.width / 2, size.height / 2);
        draw();
    }];
    return [[UIImageView alloc] initWithImage:image];
}

UIView *SGStageListenerBody(void) {
    return drawn(CGSizeMake(56, 28), ^{ thing(box(-24, -6.5, 48, 13, 6.5)); });
}

UIView *SGStageListenerHead(void) {
    return drawn(CGSizeMake(36, 36), ^{
        UIBezierPath *nose = [UIBezierPath bezierPath];
        [nose moveToPoint:CGPointMake(-3, -8.5)];
        [nose addQuadCurveToPoint:CGPointMake(3, -8.5) controlPoint:CGPointMake(0, -17)];
        thing(nose);
        thing(circle(0, 0, 9.5));
        // The headphones: the band over the head, and a cup at each ear.
        [white(1) set];
        UIBezierPath *band = line(-10, 0, 10, 0);
        band.lineWidth = 2.5;
        [band stroke];
        [box(-13, -5, 4.5, 10, 2) fill];
        [box(8.5, -5, 4.5, 10, 2) fill];
    });
}

#pragma mark - the rooms

static const CGFloat kApron = 26;   // the floor past the farthest place, and past the listener

CGFloat SGStageZoom(SGStageVenue venue) {
    switch (venue) {
        case SGStageVenueClub: return 0.95;
        case SGStageVenueHall: return 0.80;
        case SGStageVenueOpenAir: return 0.84;
        default: return 1;
    }
}

BOOL SGStageHasWalls(SGStageVenue venue) {
    return venue == SGStageVenueStudio || venue == SGStageVenueClub || venue == SGStageVenueHall;
}

UIBezierPath *SGStageFloor(SGStagePlan plan) {
    CGFloat r = plan.reach + kApron, corner = 14;
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(-r, 0)];
    [path addArcWithCenter:CGPointZero radius:r startAngle:M_PI endAngle:2 * M_PI clockwise:YES];
    [path addLineToPoint:CGPointMake(r, kApron - corner)];
    [path addArcWithCenter:CGPointMake(r - corner, kApron - corner) radius:corner startAngle:0 endAngle:M_PI_2 clockwise:YES];
    [path addLineToPoint:CGPointMake(corner - r, kApron)];
    [path addArcWithCenter:CGPointMake(corner - r, kApron - corner) radius:corner startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [path closePath];
    return path;
}

// The seams between the boards: black, so only light shows them.
UIBezierPath *SGStageBoards(SGStagePlan plan) {
    CGFloat r = plan.reach + kApron, board = 11;
    UIBezierPath *path = [UIBezierPath bezierPath];
    int k = 0;
    for (CGFloat x = board / 2; x < r; x += board, k++) for (int side = -1; side <= 1; side += 2) {
        CGFloat top = -sqrt(r * r - x * x);
        [path moveToPoint:CGPointMake(side * x, top)];
        [path addLineToPoint:CGPointMake(side * x, kApron)];
        // The boards' ends, no two beside each other.
        for (CGFloat y = kApron - 20 - ((k * 5 + (side > 0 ? 3 : 0)) % 7) * 11; y > top; y -= 78) {
            [path moveToPoint:CGPointMake(side * x, y)];
            [path addLineToPoint:CGPointMake(side * MIN(x + board, sqrt(r * r - MIN(0, y) * MIN(0, y))), y)];
        }
    }
    return path;
}

UIBezierPath *SGStageWalls(SGStageVenue venue, SGStagePlan plan) {
    CGFloat w = plan.half - 2, t = plan.over - 2, u = plan.under - 2, f = plan.reach + kApron;
    CGPoint right[5];
    switch (venue) {
        case SGStageVenueStudio: {
            CGFloat bottom = MIN(u, 44);
            CGPoint p[] = {{w - 30, -t}, {w, -t + 30}, {w, 0}, {w, bottom}, {w - 1, bottom}};
            memcpy(right, p, sizeof p);
            break;
        }
        case SGStageVenueClub: {
            CGPoint p[] = {{w - 1, -t}, {w, -t}, {w, 0}, {w, u}, {w - 1, u}};
            memcpy(right, p, sizeof p);
            break;
        }
        case SGStageVenueHall: {
            CGPoint p[] = {{f * 0.45, -t}, {f * 0.86, -f * 0.76}, {f + 8, -f * 0.36}, {w + 26, u + 6}, {w + 30, u + 30}};
            memcpy(right, p, sizeof p);
            break;
        }
        case SGStageVenueOpenAir: {   // far off, on their way out of sight
            CGPoint p[] = {{w * 1.4, -t * 1.6}, {w * 1.7, -t * 1.4}, {w * 1.8, 0}, {w * 1.7, u * 2}, {w * 1.5, u * 2.4}};
            memcpy(right, p, sizeof p);
            break;
        }
        default: {   // down on the stage's edge
            CGPoint p[] = {{f * 0.4, -f * 0.9}, {f * 0.8, -f * 0.6}, {f, 0}, {f, kApron}, {f - 6, kApron}};
            memcpy(right, p, sizeof p);
        }
    }
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:right[0]];
    for (int k = 1; k < 5; k++) [path addLineToPoint:right[k]];
    for (int k = 4; k >= 0; k--) [path addLineToPoint:CGPointMake(-right[k].x, right[k].y)];
    [path closePath];
    return path;
}

static void add(UIBezierPath *to, UIBezierPath *path) { [to appendPath:path]; }

static void furnishStudio(SGStagePlan plan, UIBezierPath *lines, UIBezierPath *solids) {
    CGFloat w = plan.half - 2, t = plan.over - 2, bottom = MIN(plan.under - 2, 44), f = plan.reach + kApron;
    // Absorbers on the walls where the stage leaves room, and a bass trap across each far corner.
    for (int side = -1; side <= 1; side += 2) {
        for (CGFloat y = -t + 36; y < -f * 0.42; y += 25) add(solids, box(side > 0 ? w - 9 : 5 - w, y, 4, 21, 1));
        for (CGFloat x = w - 58; x > f * 0.36; x -= 25) add(solids, box(side > 0 ? x : -x - 21, -t + 5, 21, 4, 1));
        for (CGFloat x = 44; x < w - 30; x += 25) add(solids, box(side > 0 ? x : -x - 21, bottom - 9, 21, 4, 1));
    }
    // The control room's window, behind the listener.
    add(lines, line(-34, bottom - 4, 34, bottom - 4));
}

static void furnishClub(SGStagePlan plan, UIBezierPath *lines, UIBezierPath *solids) {
    CGFloat w = plan.half - 2, t = plan.over - 2, u = plan.under - 2;
    int rows = MAX(1, (int)((u - kApron) / 34)), across = MAX(2, (int)((w - 47) / 46));
    // Small tables close to the stage, stools around them.
    for (int row = 0; row < rows; row++) for (int side = -1; side <= 1; side += 2) for (int k = 0; k < across; k++) {
        CGFloat x = 31 + (k + 0.5) * (w - 47) / across;
        CGFloat y = kApron + (row + 0.5) * (u - kApron) / rows + 1;
        add(lines, circle(side * x, y, 6));
        for (int stool = 0; stool < 4; stool++) {
            double angle = M_PI_4 + stool * M_PI_2 + (x > 60 ? 0.5 : 0);
            add(solids, circle(side * x + 11 * cos(angle), y + 11 * sin(angle), 2.4));
        }
    }
    // A column in one far corner, the bar in the other.
    add(lines, box(-w + 9, -t + 9, 14, 14, 1));
    add(lines, line(-w + 9, -t + 9, -w + 23, -t + 23));
    add(lines, line(-w + 23, -t + 9, -w + 9, -t + 23));
    // The counter's own thickness, and stools along it.
    UIBezierPath *bar = [UIBezierPath bezierPath];
    CGPoint corner[] = {{w - 52, -t + 2}, {w - 52, -t + 12}, {w - 12, -t + 12}, {w - 12, -t + 52}, {w - 2, -t + 52}};
    [bar moveToPoint:corner[0]];
    for (int k = 1; k < 5; k++) [bar addLineToPoint:corner[k]];
    add(lines, bar);
    for (int k = 0; k < 3; k++) {
        add(solids, circle(w - 46 + k * 10, -t + 18, 2.4));
        add(solids, circle(w - 18, -t + 26 + k * 10, 2.4));
    }
}

static void furnishHall(SGStagePlan plan, UIBezierPath *lines, UIBezierPath *solids) {
    CGFloat f = plan.reach + kApron, w = plan.bleed, u = plan.under - 2;
    // Rows about the stage's middle, with two aisles, from the stage's front to past the frame.
    CGFloat middle = -f * 0.62;
    for (CGFloat r = kApron + 11 - middle; r < hypot(w, u - middle); r += 10.5) {
        for (int seat = 0; seat * 7.6 < 1.75 * r; seat++) for (int side = seat ? -1 : 1; side <= 1; side += 2) {
            double angle = side * (seat + 0.5) * 7.6 / r, across = fabs(angle);
            if (fabs(across - 0.42) < 0.035 || across > 1.75) continue;
            CGFloat x = r * sin(angle), y = middle + r * cos(angle);
            if (fabs(x) > w + 4 || y > u + 4 || y < -f * 0.3) continue;
            // Not on the stage, nor through the walls.
            if (y < kApron + 6 && fabs(x) < sqrt(fmax(0, f * f - fmin(0, y) * fmin(0, y))) + 7) continue;
            if (fabs(x) > f + 2 + (y + f * 0.36) * (plan.half + 16 - f) / (u + 6 + f * 0.36)) continue;
            UIBezierPath *chair = box(-2.6, -2, 5.2, 4, 1.4);
            [chair applyTransform:CGAffineTransformRotate(CGAffineTransformMakeTranslation(x, y), -angle)];
            add(solids, chair);
        }
    }
}

static void furnishOpenAir(SGStagePlan plan, UIBezierPath *lines, UIBezierPath *solids) {
    CGFloat f = plan.reach + kApron, w = plan.bleed, t = plan.over - 2, u = plan.under - 2;
    // The roof's truss over the back of the stage, on two towers.
    CGFloat reach = f * 0.78, top = -t + 3, deep = 7;
    add(lines, line(-reach, top, reach, top));
    add(lines, line(-reach, top + deep, reach, top + deep));
    int bays = 2 * (int)(reach / 9);
    for (int k = 0; k < bays; k++) {
        CGFloat x = -reach + k * 2 * reach / bays, next = x + 2 * reach / bays;
        add(lines, k % 2 ? line(x, top, next, top + deep) : line(x, top + deep, next, top));
    }
    for (int side = -1; side <= 1; side += 2) {
        CGFloat x = side * (reach + 7);
        add(lines, box(x - 7, top - 3, 14, 14, 1));
        add(lines, line(x - 7, top - 3, x + 7, top + 11));
        add(lines, line(x + 7, top - 3, x - 7, top + 11));
    }
    // The crowd on the grass, thinner the farther off.
    uint32_t noise = 7;
    for (CGFloat y = -f * 0.55; y < u + 6; y += 8) for (CGFloat x = -w; x < w; x += 8) {
        noise = noise * 1664525u + 1013904223u;
        double chance = (noise >> 24) / 255.0, slipX = ((noise >> 12) & 63) / 63.0 - 0.5, slipY = ((noise >> 4) & 63) / 63.0 - 0.5;
        CGFloat atX = x + slipX * 6, atY = y + slipY * 6;
        double edge = atY > 0 ? fmax(fabs(atX) - f, atY - kApron) : hypot(atX, atY) - f;
        if (edge < 6 || chance > 1.05 - edge / 46) continue;
        add(solids, circle(atX, atY, 1.9));
    }
}

void SGStageFurnish(SGStageVenue venue, SGStagePlan plan, UIBezierPath *lines, UIBezierPath *solids) {
    if (venue == SGStageVenueStudio) furnishStudio(plan, lines, solids);
    if (venue == SGStageVenueClub) furnishClub(plan, lines, solids);
    if (venue == SGStageVenueHall) furnishHall(plan, lines, solids);
    if (venue == SGStageVenueOpenAir) furnishOpenAir(plan, lines, solids);
}

UIImage *SGStageVenuePicture(SGStageVenue venue, CGSize size) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *renderer) {
        CGContextRef context = renderer.CGContext;
        [UIColor.blackColor setFill];
        UIRectFill((CGRect){CGPointZero, size});
        // The page's drawing at a small phone's size, seen from farther up, so its lines are drawn that much wider.
        CGFloat half = 105, scale = (size.width - 10) / 2 / half, wide = 1 / scale;
        SGStagePlan plan = {half, 0, 0, (half - kApron - 4) * SGStageZoom(venue), half + 5};
        plan.over = plan.reach + kApron + 12;
        // A room that goes on behind the listener fills the card; the others stand in its middle.
        BOOL deep = venue == SGStageVenueHall || venue == SGStageVenueOpenAir;
        plan.under = deep ? size.height / scale - plan.over - 10 : venue == SGStageVenueClub ? 62 : 46;
        CGContextTranslateCTM(context, size.width / 2, (size.height - (plan.over + plan.under) * scale) / 2 + plan.over * scale);
        CGContextScaleCTM(context, scale, scale);
        [[UIColor colorWithWhite:0.2 alpha:1] setFill];
        [SGStageFloor(plan) fill];
        CGFloat light = plan.reach * 1.5;
        [SGStageLightImage() drawInRect:CGRectMake(-light / 2, -plan.reach * 0.6 - light / 2, light, light) blendMode:kCGBlendModeNormal alpha:0.55];
        UIBezierPath *lines = [UIBezierPath bezierPath], *solids = [UIBezierPath bezierPath];
        SGStageFurnish(venue, plan, lines, solids);
        [white(0.6) set];
        lines.lineWidth = wide * 0.75;
        [lines stroke];
        [solids fill];
        if (SGStageHasWalls(venue)) {
            UIBezierPath *walls = SGStageWalls(venue, plan);
            walls.lineWidth = 2 * wide;
            [white(0.85) setStroke];
            [walls stroke];
        }
        if (venue == SGStageVenueVoice) {
            UIBezierPath *booth = box(-26, -plan.reach * 0.6 - 26, 52, 52, 8);
            booth.lineWidth = 2 * wide;
            [white(0.85) setStroke];
            [booth stroke];
        }
        [white(1) setFill];
        [circle(0, 6, 9) fill];
    }];
}
