// The player styles' row on the Player page, and the small drawing of each on its card.
#import "PlayerSkin.h"
#import "Redesigned/Player/Player.h"
#import "Core/SGCore.h"
#import "Core/SGVitrineMark.h"
#import "Settings/SGModPage.h"

static UIColor *rgb(NSInteger value) { return SGColorRGB(value); }

// Hundredths of the card's width, down as well as across.
static CGRect at(CGSize card, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGFloat unit = card.width / 100;
    return CGRectMake(x * unit, y * unit, w * unit, h * unit);
}
static void block(CGRect frame, UIColor *color, CGFloat corner) {
    [color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:corner] fill];
}
static void bar(CGRect frame, UIColor *color) { block(frame, color, frame.size.height / 2); }
static void oval(CGRect frame, UIColor *color) { block(frame, color, frame.size.width / 2); }
static void arc(CGSize card, CGFloat x, CGFloat y, CGFloat radius, CGFloat from, CGFloat to, CGFloat width, UIColor *color) {
    CGFloat unit = card.width / 100;
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(x * unit, y * unit) radius:radius * unit
                                                    startAngle:from * M_PI / 180 endAngle:to * M_PI / 180 clockwise:to > from];
    path.lineWidth = width * unit;
    path.lineCapStyle = kCGLineCapRound;
    [color setStroke];
    [path stroke];
}
static void fade(CGRect frame, UIColor *top, UIColor *bottom) {
    NSArray *colors = @[(id)top.CGColor, (id)bottom.CGColor];
    CGGradientRef drawn = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)colors, NULL);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    CGContextClipToRect(context, frame);
    CGContextDrawLinearGradient(context, drawn, frame.origin, CGPointMake(frame.origin.x, CGRectGetMaxY(frame)), 0);
    CGContextRestoreGState(context);
    CGGradientRelease(drawn);
}

// Over the background picked, which it is the only style to show. A clip hides the cover, as in the player.
static void standard(CGSize card) {
    SGRPlayerBackgroundKind background = SGRPlayerBackground();
    SGRPlayerBackgroundDraw(background, card);
    if (background != SGRPlayerBackgroundAnimated) fade(at(card, 14, 14, 72, 62), rgb(0x6A55C8), rgb(0xEE7E5C));
    UIColor *white = UIColor.whiteColor;
    bar(at(card, 14, 84, 44, 6), white);
    bar(at(card, 14, 97, 72, 3), [white colorWithAlphaComponent:0.4]);
    bar(at(card, 14, 97, 30, 3), white);
    for (int i = 0; i < 3; i++) oval(at(card, 27 + 19 * i, i == 1 ? 108 : 110, i == 1 ? 12 : 8, i == 1 ? 12 : 8), white);
}

static void print(CGSize card) {
    UIColor *paper = rgb(0xF6F6EF), *coral = rgb(0xFF5840), *blue = rgb(0x0E39A5);
    block(at(card, 0, 0, 100, 134), paper, 0);
    for (int y = 0; y < 14; y++) for (int x = 0; x < 21; x++) {
        CGFloat dx = x * 5 - 50, dy = y * 5 - 36, radius = dx * dx / 700 + dy * dy / 560 < 1 ? 2.7 : 1.7;
        oval(at(card, x * 5 - radius + (y % 2) * 2.5, y * 5 + 4 - radius, 2 * radius, 2 * radius), radius > 2 ? blue : coral);
    }
    bar(at(card, 9, 80, 58, 9), blue);
    UIBezierPath *box = [UIBezierPath bezierPathWithRect:at(card, 9, 96, 82, 8)];
    [blue setStroke];
    [box stroke];
    block(at(card, 9, 96, 36, 8), blue, 0);
    block(at(card, 44, 93.5, 2.5, 13), coral, 0);
    oval(at(card, 9, 112, 16, 16), coral);
    arc(card, 18.5, 121, 8, 0, 359.9, 1.4, blue);
    oval(at(card, 34, 117, 7, 7), blue);
    oval(at(card, 49, 117, 7, 7), blue);
}

static void record(CGSize card) {
    UIColor *black = rgb(0x101010);
    block(at(card, 0, 0, 100, 134), rgb(0xFCA26F), 0);
    oval(at(card, 8, 6, 84, 84), black);
    for (int i = 0; i < 4; i++) arc(card, 50, 48, 22 + 5.5 * i, 0, 359.9, 0.5, [UIColor colorWithWhite:1 alpha:0.22]);
    oval(at(card, 33, 31, 34, 34), rgb(0xF0701E));
    oval(at(card, 48, 46, 4, 4), black);
    arc(card, 50, 48, 47, 129, 51, 3, [UIColor colorWithWhite:0 alpha:0.22]);
    arc(card, 50, 48, 47, 129, 96, 3, black);
    UIBezierPath *arm = [UIBezierPath bezierPath];
    [arm moveToPoint:at(card, 101, 34, 0, 0).origin];
    [arm addLineToPoint:at(card, 78, 68, 0, 0).origin];
    arm.lineWidth = card.width * 0.03;
    [UIColor.whiteColor setStroke];
    [arm stroke];
    bar(at(card, 9, 104, 52, 8), black);
    oval(at(card, 9, 117, 13, 13), black);
    for (int i = 0; i < 2; i++) oval(at(card, 27 + 13 * i, 119, 9, 9), [UIColor colorWithWhite:0 alpha:0.25]);
}

static void handheld(CGSize card) {
    UIColor *ink = rgb(0x191919);
    block(at(card, 0, 0, 100, 134), rgb(0xD9D9D9), 0);
    CGFloat corner = card.width * 0.06;
    block(at(card, 5, 5, 90, 74), rgb(0xF0F0F0), corner);
    block(at(card, 5, 82, 90, 48), rgb(0xF0F0F0), corner);
    arc(card, 50, 42, 32, 130, 410, 3, rgb(0xC2C2C2));
    arc(card, 50, 42, 32, 130, 240, 3, ink);
    oval(at(card, 24, 16, 52, 52), rgb(0x0C0C0C));
    for (int y = 0; y < 11; y++) for (int x = 0; x < 11; x++) {
        CGFloat dx = x - 5, dy = y - 5;
        if (dx * dx + dy * dy > 27) continue;
        CGFloat light = dx * dx + (dy + 1) * (dy + 1) < 8 ? 0.95 : 0.35;
        block(at(card, 26.8 + x * 4.4, 18.8 + y * 4.4, 2.6, 2.6), [UIColor colorWithWhite:light alpha:1], 0.5);
    }
    block(at(card, 82, 11, 5, 5), rgb(0xCC2220), 0);
    bar(at(card, 11, 88, 40, 5), ink);
    block(at(card, 11, 98, 22, 13), UIColor.whiteColor, corner / 2);
    block(at(card, 36, 98, 28, 13), ink, corner / 2);
    block(at(card, 67, 98, 22, 13), UIColor.whiteColor, corner / 2);
    bar(at(card, 11, 119, 78, 3), rgb(0xC2C2C2));
    bar(at(card, 11, 119, 46, 3), ink);
    oval(at(card, 53, 116.5, 8, 8), UIColor.whiteColor);
}

static void water(CGSize card) {
    fade(at(card, 0, 0, 100, 60), rgb(0x2FB4C9), rgb(0x17606F));
    fade(at(card, 0, 60, 100, 74), rgb(0x17606F), rgb(0x01101B));
    UIColor *white = UIColor.whiteColor;
    for (int i = 0; i < 9; i++) arc(card, 8 + (i % 3) * 38 + (i / 3) * 9, 10 + (i / 3) * 15, 11, 20 + 40 * i, 130 + 40 * i, 1, [white colorWithAlphaComponent:0.35 - 0.08 * (i / 3)]);
    bar(at(card, 9, 66, 56, 4), [white colorWithAlphaComponent:0.45]);
    bar(at(card, 9, 74, 66, 4), white);
    bar(at(card, 9, 86, 46, 6), white);
    UIBezierPath *wave = [UIBezierPath bezierPath];
    for (int i = 0; i <= 82; i++) {
        CGPoint point = at(card, 9 + i, 101 - 2.4 * sin(i * 6 * 2 * M_PI / 82), 0, 0).origin;
        if (i) [wave addLineToPoint:point];
        else [wave moveToPoint:point];
    }
    wave.lineWidth = card.width * 0.018;
    [white setStroke];
    [wave stroke];
    oval(at(card, 38, 98, 6, 6), white);
    oval(at(card, 41, 110, 18, 18), [white colorWithAlphaComponent:0.4]);
    for (int i = 0; i < 2; i++) oval(at(card, 21 + 46 * i, 113, 12, 12), [white colorWithAlphaComponent:0.25]);
}

// A title bar with its three buttons, for the two Windows cards.
static void titleBar(CGSize card, UIColor *bar_, UIColor *close) {
    block(at(card, 0, 0, 100, 15), bar_, 0);
    SGVitrineMarkDraw(UIGraphicsGetCurrentContext(), at(card, 4, 3, 9, 9), UIColor.whiteColor);
    bar(at(card, 15, 6, 36, 3), UIColor.whiteColor);
    for (int i = 0; i < 3; i++) block(at(card, 68 + 10 * i, 4, 8, 8), i == 2 ? close : rgb(0x5A86D8), 1);
}

static void amp(CGSize card) {
    block(at(card, 0, 0, 100, 134), rgb(0x12121C), 0);
    UIColor *face = rgb(0x30304C), *green = rgb(0x2BEF2B), *key = rgb(0xC4C5D0);
    block(at(card, 4, 4, 92, 56), face, 0);
    block(at(card, 8, 11, 84, 22), UIColor.blackColor, 0);
    for (int i = 0; i < 4; i++) block(at(card, 13 + 8 * i + (i > 1 ? 3 : 0), 15, 5, 10), green, 0);
    for (int i = 0; i < 9; i++) block(at(card, 52 + 4.2 * i, 25 - (3 + (i * 5) % 9), 3, 3 + (i * 5) % 9), green, 0);
    block(at(card, 24, 37, 14, 4), rgb(0xD9C27A), 0);
    for (int i = 0; i < 4; i++) block(at(card, 8 + 22 * i, 45, 19, 11), key, 0);
    block(at(card, 4, 64, 92, 46), face, 0);
    fade(at(card, 26, 69, 48, 38), rgb(0xB0306E), rgb(0xFF8A4C));
    block(at(card, 4, 113, 92, 17), face, 0);
    block(at(card, 8, 118, 84, 6), rgb(0x1414C4), 0);
}

static void media9(CGSize card) {
    block(at(card, 0, 0, 100, 134), rgb(0x0A50D8), 0);
    titleBar(card, rgb(0x0560EE), rgb(0xE0522A));
    block(at(card, 0, 15, 100, 7), rgb(0xECE9D8), 0);
    block(at(card, 3, 24, 94, 86), rgb(0x6A7CC4), 3);
    block(at(card, 5, 29, 24, 79), rgb(0xDCE4F8), 3);
    block(at(card, 31, 29, 64, 58), rgb(0x06124A), 0);
    oval(at(card, 45, 40, 36, 24), [rgb(0x46A0FF) colorWithAlphaComponent:0.55]);
    bar(at(card, 33, 50, 60, 4), UIColor.whiteColor);
    block(at(card, 31, 87, 64, 21), rgb(0x5A6AB6), 0);
    block(at(card, 80, 90, 12, 12), rgb(0xFF8A4C), 0);
    block(at(card, 3, 110, 94, 19), rgb(0xE6F1FD), 4);
    oval(at(card, 7, 112, 15, 15), rgb(0xEC7A22));
    for (int i = 0; i < 3; i++) oval(at(card, 25 + 11 * i, 115, 9, 9), rgb(0x9FB4DC));
}

static void media11(CGSize card) {
    block(at(card, 0, 0, 100, 134), UIColor.blackColor, 0);
    titleBar(card, rgb(0x2C3854), rgb(0xC0331A));
    block(at(card, 0, 15, 100, 10), rgb(0x3A4664), 0);
    block(at(card, 22, 16, 24, 9), rgb(0x2158BC), 1);
    for (int i = 0; i < 7; i++) {
        CGFloat angle = (i - 3) * 22 - 90;
        arc(card, 50 + 16 * cos(angle * M_PI / 180), 54 + 16 * sin(angle * M_PI / 180), 9, angle - 4, angle + 4, 4, rgb(0xC45CFF));
    }
    oval(at(card, 43, 46, 14, 14), rgb(0xFFD1F0));
    block(at(card, 0, 76, 100, 34), rgb(0xE4EAF4), 0);
    fade(at(card, 6, 80, 20, 20), rgb(0xB0306E), rgb(0xFF8A4C));
    bar(at(card, 31, 83, 40, 4), rgb(0x1D55A6));
    oval(at(card, 31, 92, 6, 6), rgb(0xE3202C));
    block(at(card, 0, 110, 100, 24), rgb(0x1A2032), 0);
    bar(at(card, 18, 116, 64, 12), rgb(0x0A0D18));
    oval(at(card, 41, 113, 18, 18), rgb(0x1757C2));
}

UIImage *SGRPlayerStylePicture(SGRPlayerStyle style, CGSize size) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        switch (style) {
            case SGRPlayerStyleStandard: standard(size); break;
            case SGRPlayerStylePrint: print(size); break;
            case SGRPlayerStyleRecord: record(size); break;
            case SGRPlayerStyleHandheld: handheld(size); break;
            case SGRPlayerStyleWater: water(size); break;
            case SGRPlayerStyleAmp: amp(size); break;
            case SGRPlayerStyleMedia9: media9(size); break;
            case SGRPlayerStyleMedia11: media11(size); break;
        }
    }];
}

// A narrow window on an iPad is upright too, and has none of an iPhone's proportions.
BOOL SGRPlayerStylesFitDevice(void) {
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

SGRPlayerStyle SGRPlayerStylePicked(void) {
    NSInteger style = SGRPlayerStylesFitDevice() ? SGInt(SGRKeyPlayerStyle, SGRPlayerStyleStandard) : SGRPlayerStyleStandard;
    return style > SGRPlayerStyleStandard && style <= SGRPlayerStyleMedia11 ? style : SGRPlayerStyleStandard;
}

SGModRow *SGRPlayerStyleRow(void) {
    SGModRow *row = SGPictureRow(@"Player style", @[@"Standard", @"Print", @"Record", @"Handheld", @"Deep water", @"Classic Amp", @"Media 9", @"Media 11"],
                                 ^NSInteger { return SGRPlayerStylePicked(); },
                                 ^(NSInteger index) {
                                     SGSetInt(SGRKeyPlayerStyle, index);
                                     SGRPlayerSkinFollowStyle();
                                 },
                                 ^UIImage *(NSInteger index, CGSize size) { return SGRPlayerStylePicture((SGRPlayerStyle)index, size); });
    row.subtitle = @"For songs on an upright iPhone. The lyrics page and everything else keep the Standard player";
    row.visible = ^BOOL { return SGRPlayerStylesFitDevice(); };
    row.pictureState = ^NSString * { return @(SGRPlayerBackground()).stringValue; };
    return row;
}
