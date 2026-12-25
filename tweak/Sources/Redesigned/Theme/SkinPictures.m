// The player styles' row on the Player page, and the small drawing of each on its card.
#import "PlayerSkin.h"
#import "Redesigned/Player/Player.h"
#import "Core/SGCore.h"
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

UIImage *SGRPlayerStylePicture(SGRPlayerStyle style, CGSize size) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        switch (style) {
            case SGRPlayerStyleStandard: standard(size); break;
            case SGRPlayerStylePrint: print(size); break;
            case SGRPlayerStyleRecord: record(size); break;
            case SGRPlayerStyleHandheld: handheld(size); break;
            case SGRPlayerStyleWater: water(size); break;
        }
    }];
}

// A narrow window on an iPad is upright too, and has none of an iPhone's proportions.
BOOL SGRPlayerStylesFitDevice(void) {
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

SGRPlayerStyle SGRPlayerStylePicked(void) {
    NSInteger style = SGRPlayerStylesFitDevice() ? SGInt(SGRKeyPlayerStyle, SGRPlayerStyleStandard) : SGRPlayerStyleStandard;
    return style > SGRPlayerStyleStandard && style <= SGRPlayerStyleWater ? style : SGRPlayerStyleStandard;
}

SGModRow *SGRPlayerStyleRow(void) {
    SGModRow *row = SGPictureRow(@"Player style", @[@"Standard", @"Print", @"Record", @"Handheld", @"Deep water"],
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
