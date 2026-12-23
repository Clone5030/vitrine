#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Appearance.h"

// The preset is read off the color stored, so the hooks keep the one key they read and a color set before
// presets existed stays in effect: Apple Music's current blue reads as Apple Music, its classic red as Apple
// Music (Classic), any other color as Custom, none as Spotify. The custom color is put aside while a preset
// is in place, so Custom brings it back.
static NSArray<NSString *> *presets(void) {
    return @[@"Spotify", @"Apple Music", @"Apple Music (Classic)", @"Custom"];
}

static NSInteger preset(void) {
    NSInteger rgb = SGInt(SGKeyAccent, -1);
    if (rgb < 0 || rgb > 0xFFFFFF) return 0;
    if (rgb == SGAppleMusicBlue) return 1;
    if (rgb == SGAppleMusicRed) return 2;
    return 3;
}

// Either row stores the color through this.
static void setAccent(NSInteger rgb) {
    SGRestartWillChange(SGKeyAccent, ^id { return @(SGInt(SGKeyAccent, -1)); });
    SGSetInt(SGKeyAccent, rgb);
}

static void choosePreset(NSInteger index) {
    NSInteger current = SGInt(SGKeyAccent, -1);
    NSInteger currentPreset = preset();
    if (index == 3 && currentPreset == 3) return;
    if (currentPreset == 3 && SGInt(SGKeyAccentCustom, -1) != current) SGSetInt(SGKeyAccentCustom, current);
    NSInteger custom = SGInt(SGKeyAccentCustom, SGSpotifyGreen);
    if (custom < 0 || custom > 0xFFFFFF) custom = SGSpotifyGreen;
    NSInteger next = (index == 0) ? -1 : (index == 1) ? SGAppleMusicBlue : (index == 2) ? SGAppleMusicRed : custom;
    if (next != current) setAccent(next);
}

// The native look's rows of the Appearance page (App/Pages.m): the preset from a menu, then the color in
// effect, which opens the picker; a color stored from there is Custom.
NSArray<SGModRow *> *SGNativeAppearanceRows(void) {
    SGModRow *menu = SGMenuRow(@"Accent color preset", presets(), ^NSString *{ return presets()[(NSUInteger)preset()]; },
                               ^(NSInteger index) { choosePreset(index); });
    SGModRow *colour = SGStatActionRow(@"Accent color", nil, ^NSString *{ return [NSString stringWithFormat:@"#%06lX", (long)SGAccentRGB()]; }, ^{
        SGPickColor(@"Accent color", SGAccentRGB(), ^(NSInteger rgb) {
            setAccent(rgb);
            SGSetInt(SGKeyAccentCustom, rgb);
        });
    });
    colour.swatch = ^UIColor *{ return SGColorRGB(SGAccentRGB()); };
    return @[
        SGWithSymbol(SGOptionRow(@"AMOLED background", nil, SGKeyAmoled), @"moon"),
        SGWithSymbol(menu, @"paintpalette"),
        SGWithSymbol(colour, @"eyedropper"),
    ];
}
