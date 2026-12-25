// The app looks' row on the Appearance page, and the small drawing of each on its card.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "AppLook.h"

// Hundredths of the card's width, down as well as across.
static CGRect at(CGSize card, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGFloat unit = card.width / 100;
    return CGRectMake(x * unit, y * unit, w * unit, h * unit);
}
static void block(CGRect frame, UIColor *color, CGFloat corner) {
    [color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:corner] fill];
}

// Library in the look: its own backdrop and bars, drawn small.
static UIImage *lookPicture(SGRLookKind kind, CGSize size) {
    SGRLook *look = SGRLookOfKind(kind);
    CGFloat foot = size.height / size.width * 100;
    UIImage *backdrop = look ? look.backdrop(size, NO) : nil;
    // The bars' drawings have rims in points: they are drawn at a phone's size and shrunk.
    UIImage *plate = look ? look.plate(CGSizeMake(300, 48), 24) : nil, *chosen = look ? look.chosen(look.nameless ? CGSizeMake(40, 40) : CGSizeMake(90, 40)) : nil;
    UIColor *ink = look.ink ?: UIColor.whiteColor, *dim = look.dimInk ?: [UIColor colorWithWhite:1 alpha:0.55];
    NSArray<NSNumber *> *covers = @[@0x7A5CF0, @0xE0564E, @0x2F9E8F, @0xE8A33C];
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        block((CGRect){CGPointZero, size}, look.ground ?: UIColor.blackColor, 0);
        if (look.pixels) CGContextSetInterpolationQuality(context.CGContext, kCGInterpolationNone);
        [backdrop drawInRect:(CGRect){CGPointZero, size}];
        CGContextSetInterpolationQuality(context.CGContext, kCGInterpolationDefault);
        block(at(size, 8, 10, 46, 7), ink, size.width * 0.02);
        for (int i = 0; i < 4; i++) {
            CGFloat y = 26 + i * 19;
            CGRect cover = at(size, 8, y, 15, 15);
            block(cover, SGColorRGB(covers[i].integerValue), look.round ? cover.size.width / 2 : size.width * 0.02);
            if (look.round) [look.overCover(cover.size, 0) drawInRect:cover];
            block(at(size, 29, y + 3, i % 2 ? 34 : 44, 3.5), ink, 1);
            block(at(size, 29, y + 9, i % 2 ? 26 : 22, 2.5), dim, 1);
        }
        CGRect bar = at(size, 6, foot - 20, 88, 14), tab = at(size, 8, foot - 18.4, 24, 10.8);
        if (look) {
            [plate drawInRect:bar];
            [chosen drawInRect:look.nameless ? CGRectMake(CGRectGetMidX(tab) - tab.size.height / 2, tab.origin.y, tab.size.height, tab.size.height) : tab];
        } else {
            block(bar, [UIColor colorWithWhite:0.16 alpha:1], bar.size.height / 2);
            block(tab, [UIColor colorWithWhite:0.28 alpha:1], tab.size.height / 2);
        }
        for (int i = 0; i < 4; i++) {
            UIColor *glyph = i == 0 ? look.chosenGlyph ?: SGColorRGB(0x1ED760) : look.barInk ?: UIColor.whiteColor;
            block(at(size, 17.5 + i * 20.6, foot - 15.5, 5, 5), glyph, size.width * 0.012);
        }
    }];
}

SGModRow *SGRLookRow(void) {
    SGModRow *row = SGPictureRow(@"Theme", @[@"Standard", @"Glossy day", @"Glossy night", @"Pixel night", @"Bubbles"],
                                 ^NSInteger { return SGInt(SGRKeyLook, SGRLookStandard); },
                                 ^(NSInteger index) { SGSetInt(SGRKeyLook, index); },
                                 ^UIImage *(NSInteger index, CGSize size) { return lookPicture((SGRLookKind)index, size); });
    row.slowPicture = YES;
    // Below iOS 26 the tab bar (TabBarLegacy.x) has one look.
    row.subtitle = SGBelowiOS26() ? @"For Home, Library and the mini player" : @"For Home, Library, the tab bar and the mini player";
    return SGNeedsRestart(SGFormerly(row, @"App look"));
}
