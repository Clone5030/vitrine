// The field color a page takes from its cover: the main color, not the bottom edge. A blue cover with a
// pale scanner border along its foot, which read by the edge turned the album page gray (device, 2026-09-18).
#import <UIKit/UIKit.h>
#import "Redesigned/Kit/SGRPalette.h"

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

// The playing row's title, which Spotify drew in the accent of the launch: it takes a blue field's color, and a gray
// field gives it that accent back, not the one picked since.
static int checkPlayingRow(void) {
    UIView *row = [UIView new];
    UILabel *title = [UILabel new];
    title.textColor = [UIColor colorWithRed:1 green:0 blue:0 alpha:1];
    [row addSubview:title];
    CGFloat r, g, b, a;
    SGRTintPlayingRow(row, [UIColor colorWithRed:0.1 green:0.2 blue:0.6 alpha:1]);
    [title.textColor getRed:&r green:&g blue:&b alpha:&a];
    BOOL tinted = b > r + 0.05;
    SGRTintPlayingRow(row, [UIColor colorWithWhite:0.3 alpha:1]);
    [title.textColor getRed:&r green:&g blue:&b alpha:&a];
    BOOL back = r > 0.99 && g < 0.01 && b < 0.01;
    printf("playing row: %s, then %s\n", tinted ? "the field's color" : "not tinted", back ? "the launch's accent" : "another color");
    return !tinted + !back;
}

int main(void) {
    @autoreleasepool {
        __block int done = 0, fails = checkPlayingRow();
        for (int main = 0; main < 2; main++) {
            SGRPaletteRequest request = {CGSizeZero, NO, YES, NO, main};
            [SGRPalette paletteForImage:cover() request:request completion:^(SGRPalette *palette) {
                CGFloat r, g, b, a;
                [palette.fieldColor getRed:&r green:&g blue:&b alpha:&a];
                BOOL blue = b > r + 0.05 && b > g;
                printf("%s: field %.3f %.3f %.3f, %s\n", main ? "main color" : "bottom edge", r, g, b, blue ? "blue" : "gray");
                if (blue != (BOOL)main) fails++;
                done++;
            }];
        }
        while (done < 2) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        printf(fails ? "FAIL\n" : "PASS\n");
        return fails;
    }
}
