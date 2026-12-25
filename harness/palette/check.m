// The field color a page takes from its cover: the main color, not the bottom edge. A blue cover with a
// pale scanner border along its foot, which read by the edge turned the album page gray (device, 2026-09-18).
#import <UIKit/UIKit.h>
#import "Redesigned/Kit/SGRPalette.h"
#import "Redesigned/Kit/SGRTokens.h"

// SGRTokens.m's accent comes from SGRAccent.x, which this does not compile: green picked since the launch, red before it.
UIColor *SGRAccentColor(void) { return UIColor.greenColor; }
BOOL SGRAccentSwap(CGFloat *r, CGFloat *g, CGFloat *b) {
    *r = 1; *g = 0; *b = 0;
    return YES;
}

static UIImage *cover(void) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(300, 300)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor colorWithRed:0.1 green:0.3 blue:0.9 alpha:1] setFill];
        UIRectFill(CGRectMake(0, 0, 300, 300));
        [[UIColor colorWithWhite:0.85 alpha:1] setFill];
        UIRectFill(CGRectMake(0, 255, 300, 45));
    }];
}

static CGFloat linear(CGFloat c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }
static CGFloat luminance(CGFloat r, CGFloat g, CGFloat b) { return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b); }

// The contrast of `text`, whose alpha lets some of the field through, on `field`.
static CGFloat contrast(UIColor *text, UIColor *field) {
    CGFloat r, g, b, a, fr, fg, fb, fa;
    [text getRed:&r green:&g blue:&b alpha:&a];
    [field getRed:&fr green:&fg blue:&fb alpha:&fa];
    CGFloat on = luminance(r * a + fr * (1 - a), g * a + fg * (1 - a), b * a + fb * (1 - a)), under = luminance(fr, fg, fb);
    return (MAX(on, under) + 0.05) / (MIN(on, under) + 0.05);
}

static CGFloat luminanceOf(UIColor *color) {
    CGFloat r, g, b, a;
    [color getRed:&r green:&g blue:&b alpha:&a];
    return luminance(r, g, b);
}

// The playing row's title, which Spotify drew in the accent of the launch: it takes a blue field's color, and a gray
// field gives it that accent back, not the one picked since. On a page as light as they get it can still be read.
static int checkPlayingRow(void) {
    UIView *row = [UIView new];
    UILabel *title = [UILabel new];
    title.textColor = [UIColor colorWithRed:1 green:0 blue:0 alpha:1];
    [row addSubview:title];
    CGFloat r, g, b, a;
    UIColor *blue = SGRPageColorFor([UIColor colorWithRed:0.1 green:0.2 blue:0.9 alpha:1]), *gray = SGRPageColorFor(UIColor.whiteColor);
    SGRTintPlayingRow(row, blue);
    [title.textColor getRed:&r green:&g blue:&b alpha:&a];
    BOOL tinted = b > r + 0.05, readable = contrast(title.textColor, blue) > 4.49;
    SGRTintPlayingRow(row, gray);
    [title.textColor getRed:&r green:&g blue:&b alpha:&a];
    BOOL back = r > 0.99 && fabs(g - b) < 0.01 && g < 0.8;
    readable = readable && contrast(title.textColor, gray) > 4.49;
    SGRTintPlayingRow(row, UIColor.blackColor);
    [title.textColor getRed:&r green:&g blue:&b alpha:&a];
    BOOL exact = r > 0.99 && g < 0.01 && b < 0.01;
    // Handed its title and its indicator, the row is tinted the same; without an indicator the title is still found.
    UIView *dots = [UIView new];
    dots.accessibilityIdentifier = @"Components.UI.PlayIndicator";
    for (NSInteger i = 0; i < 2; i++) {
        SGRTintPlayingSong(row, title, i ? nil : dots, blue);
        [title.textColor getRed:&r green:&g blue:&b alpha:&a];
        tinted = tinted && b > r + 0.05;
        SGRTintPlayingSong(row, i ? nil : title, dots, UIColor.blackColor);
        [title.textColor getRed:&r green:&g blue:&b alpha:&a];
        exact = exact && r > 0.99 && g < 0.01 && b < 0.01;
    }
    printf("playing row: %s, then %s, %s, %s on black\n", tinted ? "the field's color" : "not tinted", back ? "the launch's accent" : "another color",
           readable ? "readable" : "too dark", exact ? "as it was" : "changed");
    return !tinted + !back + !readable + !exact;
}

// A page's color on covers of every hue and of no hue: never black, never too light for the text under a title, and the
// player's own limit where it was.
static int checkPage(void) {
    int fails = 0;
    CGFloat worst = 99, dark = 1, light = 0, player = 0;
    for (int i = 0; i < 24 * 3 * 4; i++) {
        UIColor *cover = [UIColor colorWithHue:(i % 24) / 24.0 saturation:(i / 24 % 3) / 2.0 brightness:(i / 72) / 3.0 alpha:1];
        UIColor *page = SGRPageColorFor(cover);
        worst = MIN(worst, contrast(SGRPageSecondary(), page));
        dark = MIN(dark, luminanceOf(page)), light = MAX(light, luminanceOf(page));
        player = MAX(player, luminanceOf(SGRFieldColorFor(cover)));
    }
    if (worst < 4.5 || dark < 0.0199 || light > 0.0801 || player > 0.0701 || luminanceOf(SGRFieldColorFor(UIColor.blackColor)) > 0) fails++;
    // The gray Spotify writes on black, and a white beside it that stays.
    UIView *row = [UIView new];
    UILabel *gray = [UILabel new], *white = [UILabel new];
    gray.textColor = [UIColor colorWithRed:0xB3 / 255.0 green:0xB3 / 255.0 blue:0xB3 / 255.0 alpha:1];
    white.textColor = UIColor.whiteColor;
    [row addSubview:gray], [row addSubview:white];
    SGRLiftGrays(row);
    if (contrast(gray.textColor, SGRPageColorFor(UIColor.magentaColor)) < 4.5 || ![white.textColor isEqual:UIColor.whiteColor]) fails++;
    // Black's last trace of blue is not a blue page.
    CGFloat r, g, b, a;
    [SGRPageColorFor([UIColor colorWithRed:0 green:0 blue:0.03 alpha:1]) getRed:&r green:&g blue:&b alpha:&a];
    if (b - r > 0.02) fails++;
    printf("page: luminance %.3f to %.3f, text under a title %.2f:1 or better; the player's at most %.3f\n", dark, light, worst, player);
    return fails;
}

int main(void) {
    @autoreleasepool {
        __block int done = 0, fails = checkPlayingRow() + checkPage();
        for (int main = 0; main < 2; main++) {
            SGRPaletteRequest request = {CGSizeZero, NO, YES, NO, main, main};
            [SGRPalette paletteForImage:cover() request:request completion:^(SGRPalette *palette) {
                CGFloat r, g, b, a;
                [palette.fieldColor getRed:&r green:&g blue:&b alpha:&a];
                BOOL blue = b > r + 0.05 && b > g;
                printf("%s: field %.3f %.3f %.3f, %s\n", main ? "main color" : "bottom edge", r, g, b, blue ? "blue" : "gray");
                if (blue != (BOOL)main) fails++;
                if (fabs(luminanceOf(palette.fieldColor) - (main ? 0.08 : 0.07)) > 0.001) fails++;
                done++;
            }];
        }
        for (int i = 0; i < 1200 && done < 2; i++) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        if (done < 2) { puts("FAIL: no palette in 60 s"); return 1; }
        printf(fails ? "FAIL\n" : "PASS\n");
        return fails;
    }
}
