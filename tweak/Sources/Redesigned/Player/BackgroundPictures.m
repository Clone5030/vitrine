// The Background row on the redesign's Player page (PlayerSettings.m), and the small drawing of each background: alone
// on its swatch, and behind the Standard player on the Player style row (Theme/SkinPictures.m).
#import "Player.h"
#import "Settings/SGModPage.h"

static const CGFloat kSwatch = 56;

// Hundredths of the card's width, down as well as across: a swatch is 100 by 100 and a small player 100 by 133, so what
// tells a background from the others is in the upper 100.
static CGRect at(CGSize card, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGFloat unit = card.width / 100;
    return CGRectMake(x * unit, y * unit, w * unit, h * unit);
}
static UIColor *rgb(NSInteger value) { return SGColorRGB(value); }

static void fill(CGSize card, UIColor *color) {
    [color setFill];
    UIRectFill((CGRect){CGPointZero, card});
}
static void bar(CGRect frame, UIColor *color) {
    [color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:frame.size.height / 2] fill];
}
static void fade(CGSize card, UIColor *top, UIColor *bottom) {
    CGGradientRef drawn = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)@[(id)top.CGColor, (id)bottom.CGColor], NULL);
    CGContextDrawLinearGradient(UIGraphicsGetCurrentContext(), drawn, CGPointZero, CGPointMake(0, card.height), 0);
    CGGradientRelease(drawn);
}
// A soft spot of color, `stretch` times as wide as it is high and turned by `degrees`.
static void glow(CGSize card, CGFloat x, CGFloat y, CGFloat radius, CGFloat stretch, CGFloat degrees, UIColor *color) {
    CGFloat unit = card.width / 100;
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGGradientRef drawn = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)@[(id)color.CGColor, (id)[color colorWithAlphaComponent:0].CGColor], NULL);
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, x * unit, y * unit);
    CGContextRotateCTM(context, degrees * M_PI / 180);
    CGContextScaleCTM(context, stretch, 1);
    CGContextDrawRadialGradient(context, drawn, CGPointZero, 0, CGPointZero, radius * unit, 0);
    CGContextRestoreGState(context);
    CGGradientRelease(drawn);
}
// Everything under a line of waves around `y`.
static void hill(CGSize card, CGFloat y, CGFloat height, CGFloat waves, CGFloat shift, UIColor *color) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:at(card, 0, 134, 0, 0).origin];
    for (int x = 0; x <= 100; x += 2) [path addLineToPoint:at(card, x, y - height * sin((x / 100.0 * waves + shift) * 2 * M_PI), 0, 0).origin];
    [path addLineToPoint:at(card, 100, 134, 0, 0).origin];
    [path closePath];
    [color setFill];
    [path fill];
}
static void shape(CGSize card, const CGPoint *points, int count, UIColor *color) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    for (int i = 0; i < count; i++) {
        CGPoint point = at(card, points[i].x, points[i].y, 0, 0).origin;
        if (i) [path addLineToPoint:point];
        else [path moveToPoint:point];
    }
    [path closePath];
    [color setFill];
    [path fill];
}

// The cover blurred: its colors run into each other from top to bottom.
static void still(CGSize card) {
    fade(card, rgb(0x5A48A8), rgb(0x8E4A3C));
    glow(card, 50, 55, 70, 1.4, 0, [rgb(0xB0567A) colorWithAlphaComponent:0.7]);
}
// Its colors apart from each other.
static void colors(CGSize card) {
    fill(card, rgb(0x2C2260));
    glow(card, 12, 18, 58, 1, 0, rgb(0x6A55E0));
    glow(card, 92, 34, 56, 1, 0, rgb(0xE0508C));
    glow(card, 10, 84, 54, 1, 0, rgb(0x1F9AA8));
    glow(card, 92, 98, 52, 1, 0, rgb(0xEE7E3C));
}
// The cover turning: long streaks round the middle.
static void fluid(CGSize card) {
    fill(card, rgb(0x3A2468));
    for (int i = 0; i < 6; i++) {
        CGFloat angle = i * 60, radians = angle * M_PI / 180;
        NSInteger tints[] = {0xF08A5A, 0x6A55E0, 0xE0508C};
        glow(card, 50 + 38 * cos(radians), 50 + 38 * sin(radians), 20, 2.4, angle + 65, rgb(tints[i % 3]));
    }
    glow(card, 50, 50, 20, 1.6, 30, rgb(0x2A1650));
}
// A moving picture: a sunset over the sea, with a play sign.
static void animated(CGSize card) {
    fade(card, rgb(0x3B2A78), rgb(0xF0875A));
    glow(card, 50, 66, 40, 1, 0, rgb(0xFFD08A));
    bar(at(card, 34, 50, 32, 32), rgb(0xFFE2B0));
    [rgb(0x43285E) setFill];
    UIRectFill(at(card, 0, 70, 100, 64));
    for (int i = 0; i < 3; i++) bar(at(card, 36 + 4 * i, 73 + 4 * i, 28 - 8 * i, 1.6), rgb(0xFFC98C));
    bar(at(card, 36, 24, 28, 28), [UIColor colorWithWhite:0 alpha:0.5]);
    shape(card, (CGPoint[]){{46, 31.5}, {46, 44.5}, {57, 38}}, 3, UIColor.whiteColor);
}
static void visualizer(CGSize card) {
    fade(card, rgb(0x2A1C58), rgb(0x4A2450));
    hill(card, 48, 14, 1.3, 0.05, [rgb(0x6A55E0) colorWithAlphaComponent:0.75]);
    hill(card, 62, 11, 1.6, 0.45, [rgb(0xE0508C) colorWithAlphaComponent:0.7]);
    hill(card, 76, 8, 1.2, 0.8, [rgb(0xF08A5A) colorWithAlphaComponent:0.75]);
}
// A photo under the player's dark veil.
static void photo(CGSize card) {
    fade(card, rgb(0x6FA8D8), rgb(0xD8E4E8));
    bar(at(card, 66, 14, 18, 18), rgb(0xFFF0C0));
    shape(card, (CGPoint[]){{-10, 90}, {30, 34}, {70, 90}}, 3, rgb(0x5C7488));
    shape(card, (CGPoint[]){{30, 34}, {20.7, 47}, {27, 51}, {32, 46}, {39.3, 47}}, 5, UIColor.whiteColor);
    shape(card, (CGPoint[]){{34, 90}, {74, 50}, {114, 90}}, 3, rgb(0x46606C));
    hill(card, 82, 4, 0.8, 0.1, rgb(0x3E6A4A));
    [[UIColor colorWithWhite:0 alpha:0.25] setFill];
    UIRectFillUsingBlendMode((CGRect){CGPointZero, card}, kCGBlendModeNormal);
}

void SGRPlayerBackgroundDraw(SGRPlayerBackgroundKind kind, CGSize size) {
    switch (kind) {
        case SGRPlayerBackgroundStill: still(size); break;
        case SGRPlayerBackgroundColours: colors(size); break;
        case SGRPlayerBackgroundFluid: fluid(size); break;
        case SGRPlayerBackgroundAnimated: animated(size); break;
        case SGRPlayerBackgroundVisualiser: visualizer(size); break;
        case SGRPlayerBackgroundBlack: fill(size, UIColor.blackColor); break;
        case SGRPlayerBackgroundPhoto: photo(size); break;
    }
}

// What each background does, in SGRPlayerBackgroundKind's order.
static NSArray<NSString *> *backgroundNotes(void) {
    return @[
        @"The cover, blurred and held still.",
        @"The cover's colors, drifting slowly.",
        @"The cover itself, blurred and slowly turning. It rests while a song is paused.",
        @"The song's Canvas or the album's moving cover, else Fluid. The player's ⋯ menu switches between backgrounds.",
        @"The song's sound as gentle hills in the cover's colors, over Fluid held still. They settle while a song is paused.",
        @"Plain black, with nothing moving.",
        @"A picture from your photos, held still under a dark veil. Without one, the player is black.",
    ];
}

SGModRow *SGRPlayerBackgroundRow(void (^picked)(void)) {
    SGModRow *row = SGPictureRow(@"Background", SGRPlayerBackgroundNames(), ^NSInteger { return SGRPlayerBackground(); },
                                 ^(NSInteger index) {
                                     SGRPlayerMenuSetBackground((SGRPlayerBackgroundKind)index);
                                     picked();
                                 },
                                 ^UIImage *(NSInteger index, CGSize size) {
        return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
            SGRPlayerBackgroundDraw((SGRPlayerBackgroundKind)index, size);
        }];
    });
    row.pictureSize = CGSizeMake(kSwatch, kSwatch);
    row.choiceNotes = backgroundNotes();
    return row;
}
