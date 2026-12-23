#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Settings/SGModPage.h"
#import "AppLook.h"
#import "LookTextures.h"

@interface SGRLook ()
@property (nonatomic) SGRLookKind kind;
@property (nonatomic) UIColor *ink, *dimInk, *shelfDim, *ground, *barInk, *barDim, *chosenGlyph, *chosenInk, *divider, *progress, *addGround;
@property (nonatomic) BOOL light, square, pixels, round, nameless;
@property (nonatomic, copy) UIImage *(^coverBackdrop)(UIImage *cover, CGSize page);
@property (nonatomic, copy) UIFont *(^type)(UIFont *font);
@property (nonatomic, copy) UIColor *(^tile)(UIColor *color);
@property (nonatomic, copy) UIImage *(^backdrop)(CGSize page, BOOL home);
@property (nonatomic, copy) CGFloat (^travel)(CGSize page);
@property (nonatomic, copy) UIImage *(^overCover)(CGSize size, CGFloat radius);
@property (nonatomic, copy) UIImage *(^plate)(CGSize size, CGFloat radius);
@property (nonatomic, copy) UIImage *(^chosen)(CGSize size);
@property (nonatomic, copy) UIImage *(^playDisc)(CGFloat side);
@end

@implementation SGRLook
@end

static UIColor *rgb(NSInteger value) { return SGColorRGB(value); }

static UIFontWeight weightOf(UIFont *font) {
    NSDictionary *traits = [font.fontDescriptor objectForKey:UIFontDescriptorTraitsAttribute];
    return [traits[UIFontWeightTrait] doubleValue];
}

static SGRLook *glossy(BOOL night) {
    SGRLook *look = [SGRLook new];
    look.kind = night ? SGRLookGlossyNight : SGRLookGlossyDay;
    look.ink = night ? nil : rgb(0x08233F);
    look.dimInk = rgb(night ? 0xDCE8F2 : 0x0E2D4B);
    look.shelfDim = rgb(night ? 0xDCE8F2 : 0xF0F9FF);
    look.light = !night;
    if (!night) look.tile = ^UIColor *(UIColor *color) {
        CGFloat r = 0, g = 0, b = 0;
        [color getRed:&r green:&g blue:&b alpha:NULL];
        return [UIColor colorWithRed:0.86 + 0.14 * r green:0.92 + 0.08 * g blue:0.97 + 0.03 * b alpha:1];
    };
    look.ground = rgb(night ? 0x0C2136 : 0x4FB9E6);
    CGFloat (^horizon)(CGSize) = ^CGFloat(CGSize page) { return round(page.height * 0.392); };
    // Down to where only water is left.
    CGFloat (^travel)(CGSize) = ^CGFloat(CGSize page) { return round(horizon(page) + page.width * 0.12); };
    look.travel = travel;
    look.backdrop = ^UIImage *(CGSize page, BOOL home) {
        return SGRTextureBay(CGSizeMake(page.width, page.height + (home ? travel(page) : 0)), horizon(page), night, home);
    };
    look.overCover = ^UIImage *(CGSize size, CGFloat radius) { return SGRTextureGlossCover(size, radius); };
    look.plate = ^UIImage *(CGSize size, CGFloat radius) { return SGRTextureGlossPlate(size, radius, night); };
    look.chosen = ^UIImage *(CGSize size) { return SGRTextureGlossChosen(size, night); };
    look.barInk = night ? UIColor.whiteColor : rgb(0x0B2740);
    look.barDim = night ? rgb(0xB4C6D8) : rgb(0x47637D);
    look.chosenGlyph = night ? rgb(0x04121F) : rgb(0x0B2740);
    look.chosenInk = look.chosenGlyph;
    look.addGround = rgb(night ? 0x14304A : 0xD9F2FF);
    if (!night) look.progress = rgb(0x0B6FC2);
    look.playDisc = ^UIImage *(CGFloat side) { return SGRTextureGlossDisc(side); };
    return look;
}

static SGRLook *pixel(void) {
    SGRLook *look = [SGRLook new];
    look.kind = SGRLookPixel;
    look.dimInk = look.shelfDim = rgb(0xCDCBD6);
    look.ground = rgb(0x0A0C17);
    look.pixels = look.square = YES;
    CGFloat (^travel)(CGSize) = ^CGFloat(CGSize page) { return round(page.height * 0.42); };
    look.travel = travel;
    look.backdrop = ^UIImage *(CGSize page, BOOL home) {
        return SGRTextureCity(CGSizeMake(page.width, page.height + (home ? travel(page) : 0)), page.height * 0.27, MAX(1, page.width / 146));
    };
    look.plate = ^UIImage *(CGSize size, CGFloat radius) { return SGRTexturePixelPlate(size); };
    look.chosen = ^UIImage *(CGSize size) { return SGRTexturePixelFill(size); };
    look.barInk = UIColor.whiteColor;
    look.barDim = rgb(0xB9BCCB);
    look.chosenGlyph = look.chosenInk = rgb(0x11141F);
    look.divider = rgb(0xF3E9C9);
    look.progress = rgb(0xFFC83D);
    look.type = ^UIFont *(UIFont *font) {
        // Its letters are wider: a little smaller, a line stays about as long.
        UIFontDescriptor *mono = [[UIFont systemFontOfSize:font.pointSize weight:weightOf(font)].fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignMonospaced];
        return mono ? [UIFont fontWithDescriptor:mono size:round(font.pointSize * 0.9 * 2) / 2] : font;
    };
    return look;
}

static SGRLook *bubbles(void) {
    SGRLook *look = [SGRLook new];
    look.kind = SGRLookBubbles;
    look.dimInk = look.shelfDim = rgb(0xE2D9DE);
    look.ground = rgb(0x1A0E14);
    look.backdrop = ^UIImage *(CGSize page, BOOL home) { return SGRTextureSubmerged(nil, page); };
    look.coverBackdrop = ^UIImage *(UIImage *cover, CGSize page) { return SGRTextureSubmerged(cover, page); };
    look.round = look.nameless = YES;
    look.overCover = ^UIImage *(CGSize size, CGFloat radius) {
        return radius < size.width / 2 - 1 ? SGRTextureSoftCover(size, radius) : SGRTextureBubble(size);
    };
    look.plate = ^UIImage *(CGSize size, CGFloat radius) { return SGRTextureInkPlate(size, radius); };
    look.chosen = ^UIImage *(CGSize size) { return SGRTextureInkChosen(size); };
    look.barInk = look.chosenGlyph = look.chosenInk = UIColor.whiteColor;
    look.barDim = rgb(0xC2CBD0);
    look.type = ^UIFont *(UIFont *font) {
        UIFontDescriptor *round = [[UIFont systemFontOfSize:font.pointSize weight:weightOf(font)].fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
        return round ? [UIFont fontWithDescriptor:round size:font.pointSize] : font;
    };
    return look;
}

SGRLook *SGRLookOfKind(SGRLookKind kind) {
    switch (kind) {
        case SGRLookGlossyDay: return glossy(NO);
        case SGRLookGlossyNight: return glossy(YES);
        case SGRLookPixel: return pixel();
        case SGRLookBubbles: return bubbles();
        default: return nil;
    }
}

SGRLook *SGRLookNow(void) {
    static SGRLook *look;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (SGRedesignedUI()) look = SGRLookOfKind((SGRLookKind)SGInt(SGRKeyLook, SGRLookStandard));
    });
    return look;
}
