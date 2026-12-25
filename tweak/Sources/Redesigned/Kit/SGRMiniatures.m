#import "SGRMiniatures.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"

static UIColor *white(CGFloat alpha) { return [UIColor colorWithWhite:1 alpha:alpha]; }

// Every shape is given in hundredths of the page: x and width of its width, y and height of its height.
static CGRect part(CGSize page, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    return CGRectMake(page.width * x / 100, page.height * y / 100, page.width * w / 100, page.height * h / 100);
}

static void bar(CGRect frame, CGFloat alpha) {
    [white(alpha) setFill];
    [[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:frame.size.height / 2] fill];
}

static void oval(CGRect frame, UIColor *color) {
    [color setFill];
    [[UIBezierPath bezierPathWithOvalInRect:frame] fill];
}

static void gradient(UIColor *from, UIColor *to, CGFloat top, CGFloat bottom) {
    NSArray *colors = @[(id)from.CGColor, (id)to.CGColor];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef drawn = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(UIGraphicsGetCurrentContext(), drawn, CGPointMake(0, top), CGPointMake(0, bottom), kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(drawn);
    CGColorSpaceRelease(space);
}

static void evening(CGFloat top, CGFloat bottom) {
    gradient([UIColor colorWithRed:0.20 green:0.16 blue:0.48 alpha:1], [UIColor colorWithRed:0.93 green:0.47 blue:0.36 alpha:1], top, bottom);
}

static UIColor *dusk(void) { return [UIColor colorWithRed:0.14 green:0.10 blue:0.30 alpha:1]; }

// The cover: a violet-to-orange evening, a pale sun and two dark hills.
static void art(CGRect r, CGFloat corner) {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    [[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:corner] addClip];
    evening(r.origin.y, CGRectGetMaxY(r));
    CGFloat w = r.size.width, h = r.size.height, x = r.origin.x, y = r.origin.y;
    oval(CGRectMake(x + w * 0.52, y + h * 0.16, w * 0.3, w * 0.3), [UIColor colorWithRed:1 green:0.86 blue:0.62 alpha:1]);
    oval(CGRectMake(x - w * 0.45, y + h * 0.58, w * 1.3, h * 0.9), dusk());
    oval(CGRectMake(x + w * 0.3, y + h * 0.72, w * 1.2, h * 0.9), [UIColor colorWithRed:0.09 green:0.07 blue:0.20 alpha:1]);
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

static void symbol(NSString *name, CGPoint center, CGFloat points, UIColor *color) {
    UIImage *image = [[UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:points weight:UIImageSymbolWeightBold]]
        imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
    [image drawAtPoint:CGPointMake(center.x - image.size.width / 2, center.y - image.size.height / 2)];
}

static void words(NSString *text, UIFont *font, UIColor *color, CGPoint center) {
    NSDictionary *look = @{NSFontAttributeName: font, NSForegroundColorAttributeName: color};
    CGSize size = [text sizeWithAttributes:look];
    [text drawAtPoint:CGPointMake(center.x - size.width / 2, center.y - size.height / 2) withAttributes:look];
}

static void artist(CGSize page, BOOL logo) {
    CGFloat width = page.width, foot = page.height * 0.62;
    evening(0, foot);
    oval(CGRectMake(width * 0.36, page.height * 0.09, width * 0.28, width * 0.32), dusk());
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(width * 0.2, page.height * 0.35, width * 0.6, page.height * 0.5)] fill];
    gradient([UIColor colorWithWhite:0 alpha:0], UIColor.blackColor, page.height * 0.36, foot);
    // The same name twice, so only its lettering differs.
    UIFont *font = logo ? [UIFont fontWithName:@"SnellRoundhand-Black" size:width * 0.29] : [UIFont systemFontOfSize:width * 0.2 weight:UIFontWeightBold];
    words(@"Nova", font, UIColor.whiteColor, CGPointMake(width / 2, page.height * 0.58));
    bar(part(page, 33, 73, 34, 8), 0.92);
    bar(part(page, 10, 88, 60, 3), 0.22);
}

static void artists(CGSize page, BOOL badge) {
    for (int i = 0; i < 4; i++) {
        CGFloat y = 9 + i * 22, side = page.width * 0.2;
        BOOL marked = i == 1;
        CGRect face = part(page, 10, y, 20, 0);
        face.size.height = side;
        if (marked) art(face, side / 2);
        else {
            oval(face, white(0.2));
        }
        CGFloat middle = CGRectGetMidY(face) / page.height * 100;
        bar(part(page, 38, middle - 2.5, marked ? 26 : i == 2 ? 46 : 36, 5), marked ? 0.95 : 0.35);
        if (!marked || !badge) continue;
        CGRect tag = part(page, 69, middle - 6.5, 22, 13);
        [white(0.95) setFill];
        [[UIBezierPath bezierPathWithRoundedRect:tag cornerRadius:tag.size.height * 0.3] fill];
        words(@"AI", [UIFont systemFontOfSize:tag.size.height * 0.68 weight:UIFontWeightHeavy], UIColor.blackColor, CGPointMake(CGRectGetMidX(tag), CGRectGetMidY(tag)));
    }
}

static void ticks(CGSize page, BOOL circled, BOOL star) {
    for (int i = 0; i < 4; i++) {
        CGFloat y = 12 + i * 22;
        bar(part(page, 10, y, i % 2 ? 38 : 50, 5), 0.7);
        bar(part(page, 10, y + 8, i % 2 ? 28 : 24, 3.5), 0.25);
        CGPoint center = CGPointMake(page.width * 0.81, page.height * (y + 5.5) / 100);
        CGFloat side = page.width * 0.2;
        if (i == 1) {   // one song that is not saved
            symbol(circled ? @"plus.circle" : star ? @"star" : @"plus", center, side * 0.8, white(0.6));
            continue;
        }
        if (circled) {
            oval(CGRectMake(center.x - side / 2, center.y - side / 2, side, side), SGAccentMark());
        }
        symbol(star ? @"star.fill" : @"checkmark", center, side * (circled ? 0.52 : 0.8), circled ? UIColor.blackColor : SGAccentMark());
    }
}

static void library(CGSize page, BOOL colored) {
    if (colored) gradient([UIColor colorWithRed:0.80 green:0.38 blue:0.32 alpha:1], UIColor.blackColor, 0, page.height * 0.7);
    bar(part(page, 10, 9, 46, 7), 0.95);
    for (int i = 0; i < 3; i++) bar(part(page, 10 + i * 27, 22, 23, 6.5), 0.25);
    for (int i = 0; i < 3; i++) {
        CGFloat y = 35 + i * 14.5;
        [white(0.3) setFill];
        CGRect cover = part(page, 10, y, 14, 14 * page.width / page.height);
        [[UIBezierPath bezierPathWithRoundedRect:cover cornerRadius:cover.size.width * 0.15] fill];
        bar(part(page, 30, y + 3.5, i % 2 ? 34 : 48, 4), 0.55);
    }
    // The playing song, whose cover the color is from.
    bar(part(page, 6, 80, 88, 14), 0.22);
    art(part(page, 12, 82.6, 12, 12 * page.width / page.height), page.width * 0.02);
    bar(part(page, 30, 85, 36, 4), 0.9);
}

static void playerBar(CGSize page, SGRMiniature kind) {
    BOOL next = kind == SGRMiniatureBarNext, compact = kind == SGRMiniatureBarCompact;
    for (int i = 0; i < 3; i++) bar(part(page, 10, 9 + i * 11, i % 2 ? 46 : 66, 4), 0.2);
    CGFloat high = compact ? 17 : 25, middle = 74 - high / 2;
    CGRect pill = part(page, 5, middle - high / 2, 90, high);
    bar(pill, 0.24);
    CGFloat side = pill.size.height * 0.62, inset = (pill.size.height - side) / 2;
    CGRect cover = CGRectMake(pill.origin.x + inset * 1.5, pill.origin.y + inset, side, side);
    art(cover, side * 0.2);
    CGFloat text = CGRectGetMaxX(cover) / page.width * 100 + 6;
    bar(part(page, text, middle - 5, (next ? 58 : 72) - text, 4), 0.95);
    bar(part(page, text, middle + 1.5, (next ? 52 : 62) - text, 3.5), 0.45);
    symbol(@"play.fill", CGPointMake(page.width * (next ? 0.68 : 0.82), page.height * middle / 100), page.width * 0.11, UIColor.whiteColor);
    if (next) symbol(@"forward.fill", CGPointMake(page.width * 0.835, page.height * middle / 100), page.width * 0.1, UIColor.whiteColor);
    if (kind == SGRMiniatureBarProgress) {
        CGFloat y = middle + high / 2 - 3.2;
        bar(part(page, 16, y, 68, 1.8), 0.35);
        bar(part(page, 16, y, 38, 1.8), 1);
    }
    bar(part(page, 5, 79, 90, 14), 0.14);
    [white(0.5) setFill];
    CGFloat dot = page.width * 0.075;
    for (int i = 0; i < 4; i++) {
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(page.width * (0.18 + i * 0.213) - dot / 2, page.height * 0.86 - dot / 2, dot, dot)] fill];
    }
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
        case SGRMiniatureTracks:
            for (int i = 0; i < 4; i++) bar(part(page, 12, 13 + i * 21, i % 2 ? 50 : 68, 5), 0.45);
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
        case SGRMiniatureNoNote:
        case SGRMiniatureNote: {
            BOOL note = kind == SGRMiniatureNote;
            art(part(page, 30, 8, 40, 40 * page.width / page.height), page.width * 0.04);
            // The note: a paragraph, brighter than the tracks under it.
            if (note) for (int i = 0; i < 4; i++) bar(part(page, 12, 44 + i * 6, i == 3 ? 46 : 76, 3), 0.95);
            for (int i = note ? 4 : 0; i < 7; i++) bar(part(page, 12, 44 + i * 7, 76, 3), 0.25);
            break;
        }
        case SGRMiniatureDiscCover:
        case SGRMiniatureVinylCover: {
            CGFloat side = 47 * page.width / page.height;
            CGRect disc = part(page, 48, 12, 47, side);
            if (kind == SGRMiniatureVinylCover) {
                // Black with a groove, its label and the spindle's hole.
                oval(disc, white(0.1));
                [white(0.3) setStroke];
                [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(disc, disc.size.width * 0.14, disc.size.width * 0.14)] stroke];
                CGRect label = CGRectInset(disc, disc.size.width * 0.29, disc.size.width * 0.29);
                art(label, label.size.width / 2);
                oval(CGRectInset(disc, disc.size.width * 0.47, disc.size.width * 0.47), UIColor.blackColor);
                [white(0.6) setStroke];
                [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(disc, 0.5, 0.5)] stroke];
            } else {
                // Bare silver with a rainbow across it, the clear ring round a disc's hole and an edge of light.
                oval(disc, white(0.6));
                CGPoint middle = CGPointMake(CGRectGetMidX(disc), CGRectGetMidY(disc));
                for (int i = 0; i < 12; i++) {
                    for (CGFloat at = 1.1 * M_PI; at < 3 * M_PI; at += M_PI) {
                        UIBezierPath *wedge = [UIBezierPath bezierPath];
                        [wedge moveToPoint:middle];
                        [wedge addArcWithCenter:middle radius:disc.size.width / 2 startAngle:at + i * 0.05 endAngle:at + (i + 1) * 0.05 clockwise:YES];
                        [[UIColor colorWithHue:i / 12.0 saturation:0.6 brightness:1 alpha:0.8] setFill];
                        [wedge fill];
                    }
                }
                oval(CGRectInset(disc, disc.size.width * 0.36, disc.size.width * 0.36), white(0.75));
                oval(CGRectInset(disc, disc.size.width * 0.43, disc.size.width * 0.43), UIColor.blackColor);
                [white(0.6) setStroke];
                [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(disc, 0.5, 0.5)] stroke];
            }
            // The cover's shadow parts it from the disc.
            CGContextRef context = UIGraphicsGetCurrentContext();
            CGContextSaveGState(context);
            CGContextSetShadowWithColor(context, CGSizeMake(1, 0), page.width * 0.05, UIColor.blackColor.CGColor);
            CGContextBeginTransparencyLayer(context, NULL);
            art(part(page, 7, 12, 47, side), page.width * 0.04);
            CGContextEndTransparencyLayer(context);
            CGContextRestoreGState(context);
            head(page);
            break;
        }
        case SGRMiniatureArtistName:
        case SGRMiniatureArtistLogo: artist(page, kind == SGRMiniatureArtistLogo); break;
        case SGRMiniatureArtists:
        case SGRMiniatureAIBadge: artists(page, kind == SGRMiniatureAIBadge); break;
        case SGRMiniatureCircledTick:
        case SGRMiniaturePlainTick:
        case SGRMiniatureStarTick: ticks(page, kind == SGRMiniatureCircledTick, kind == SGRMiniatureStarTick); break;
        case SGRMiniatureLibrary:
        case SGRMiniatureLibraryColor: library(page, kind == SGRMiniatureLibraryColor); break;
        case SGRMiniatureBar:
        case SGRMiniatureBarNext:
        case SGRMiniatureBarProgress:
        case SGRMiniatureBarCompact: playerBar(page, kind); break;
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

SGModRow *SGRWithLooks(SGModRow *row, SGRMiniature off, SGRMiniature on) {
    row.looks = ^UIImage *(BOOL isOn, CGSize size) { return SGRMiniatureImage(isOn ? on : off, size); };
    return row;
}
