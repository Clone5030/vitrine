#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "SGRAccent.h"
#import "SGRGlassLook.h"
#import "SGRHeaderInfo.h"
#import "SGRMiniatures.h"

// The preset is read off the color stored, so the hooks keep the one key they read and a color set before
// presets existed stays in effect: Apple Music's current blue reads as Apple Music, its classic red as Apple
// Music (Classic), Spotify's own (-1) as Spotify, and any other color as Custom, the redesign's own green when
// nothing is stored among them. The custom color is put aside while a preset is in place, so Custom brings it back.
static NSArray<NSString *> *presets(void) {
    return @[@"Spotify", @"Apple Music", @"Apple Music (Classic)", @"Custom"];
}

// A switch where the device has the private APIs legacy glass leans on (SGLegacyGlassAvailable()); where
// it has not, a row that says so, and panes stay a plain blur.
static SGModRow *legacyGlassRow(void) {
    if (SGLegacyGlassAvailable()) {
        NSString *subtitle = [NSString stringWithFormat:SGL(@"An approximation of iOS 26's glass for the navbar and round buttons, on iOS %@."),
                              UIDevice.currentDevice.systemVersion];
        SGModRow *row = SGOptionRow(@"Legacy Liquid Glass", subtitle, SGKeyLegacyGlass);
        row.subtitleTranslated = YES;
        // Every pane is made one way or the other at launch (SGUseLegacyGlass), so a change waits for the restart, as
        // Redesigned UI's does.
        row.changed = ^(BOOL on) {
            SGOfferRestart(on ? @"The glass takes over when Spotify starts again. Spotify closes now; open it again to see it."
                              : @"The plain blur comes back when Spotify starts again. Spotify closes now; open it again to see it.");
        };
        return SGWithSymbol(row, @"cube.transparent");
    }
    NSString *reason = [NSString stringWithFormat:SGL(@"This phone (iOS %@) doesn't have the private APIs it leans on, so glass panes stay a plain blur."), UIDevice.currentDevice.systemVersion];
    SGModRow *row = SGStatActionRow(@"Legacy Liquid Glass", nil, ^NSString *{ return @"Unavailable"; }, ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Legacy Liquid Glass") message:reason preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
    return SGWithSymbol(row, @"cube.transparent");
}

static NSInteger preset(void) {
    NSInteger rgb = SGInt(SGRKeyAccent, SGRDefaultAccent);
    if (rgb < 0 || rgb > 0xFFFFFF) return 0;
    if (rgb == SGAppleMusicBlue) return 1;
    if (rgb == SGAppleMusicRed) return 2;
    return 3;
}

// Either row stores the color through this.
static void setAccent(NSInteger rgb) {
    SGRestartWillChange(SGRKeyAccent, ^id { return @(SGInt(SGRKeyAccent, SGRDefaultAccent)); });
    SGSetInt(SGRKeyAccent, rgb);
}

static void choosePreset(NSInteger index) {
    NSInteger current = SGInt(SGRKeyAccent, SGRDefaultAccent);
    NSInteger currentPreset = preset();
    if (index == 3 && currentPreset == 3) return;
    if (currentPreset == 3 && SGInt(SGRKeyAccentCustom, -1) != current) SGSetInt(SGRKeyAccentCustom, current);
    NSInteger custom = SGInt(SGRKeyAccentCustom, SGRDefaultAccent);
    if (custom < 0 || custom > 0xFFFFFF) custom = SGRDefaultAccent;
    NSInteger next = (index == 0) ? -1 : (index == 1) ? SGAppleMusicBlue : (index == 2) ? SGAppleMusicRed : custom;
    if (next != current) setAccent(next);
}

// Full bleed covers (SGRHeaderInfo.h) as the two looks it chooses between: index 0 is off, the square cover.
static SGModRow *coverRow(void) {
    SGModRow *row = SGPictureRow(@"Cover", @[@"Square", @"Full width"], ^NSInteger { return SGEnabled(SGRKeyFullBleedCovers); },
                                 ^(NSInteger index) { SGSetEnabled(SGRKeyFullBleedCovers, index == 1); },
                                 ^UIImage *(NSInteger index, CGSize size) {
        return SGRMiniatureImage(index == 1 ? SGRMiniatureFullCover : SGRMiniatureSquareCover, size);
    });
    row.subtitle = @"An animated cover still fills the top";
    row.searchTerms = @[@"Full bleed covers"];   // the setting's name while it was a switch
    return row;
}

// The redesign's rows of the Appearance page (App/Pages.m): the preset from a menu, then the color in effect,
// which opens the picker; a color stored from there is Custom. AMOLED has no row: the redesign is always black.
NSArray<SGModRow *> *SGRAppearanceRows(void) {
    SGModRow *menu = SGMenuRow(@"Accent color preset", presets(), ^NSString *{ return presets()[(NSUInteger)preset()]; },
                               ^(NSInteger index) { choosePreset(index); });
    SGModRow *colour = SGStatActionRow(@"Accent color", nil, ^NSString *{ return [NSString stringWithFormat:@"#%06lX", (long)SGRAccentRGB()]; }, ^{
        SGPickColor(SGL(@"Accent color"), SGRAccentRGB(), ^(NSInteger rgb) {
            setAccent(rgb);
            SGSetInt(SGRKeyAccentCustom, rgb);
        });
    });
    colour.swatch = ^UIColor *{ return SGColorRGB(SGRAccentRGB()); };
    NSMutableArray<SGModRow *> *rows = [@[
        SGWithSymbol(menu, @"paintpalette"),
        SGWithSymbol(colour, @"eyedropper"),
        SGWithSymbol(SGOptionRow(@"Plain checkmark", @"A saved song's tick without its circle, in the accent", SGRKeyPlainCheck), @"checkmark"),
        coverRow(),
    ] mutableCopy];
    // From iOS 26 the system draws the glass itself, so the switch gets no row.
    if (SGBelowiOS26()) [rows addObject:legacyGlassRow()];
    return rows;
}

SGModSection *SGRGlassSection(void) {
    if (SGBelowiOS26()) return nil;
    NSArray<NSString *> *styles = @[@"Regular", @"Clear"];
    SGModRow *style = SGMenuRow(@"Glass", styles, ^NSString *{ return styles[SGRGlassStyle()]; },
                                ^(NSInteger index) {
        SGRestartWillChange(SGRKeyGlassStyle, ^id { return @(SGRGlassStyle()); });
        SGSetInt(SGRKeyGlassStyle, index);
    });
    return SGNotedSection(@"Liquid Glass", @[
        SGWithSymbol(style, @"circle.lefthalf.filled"),
        SGWithSymbol(SGOptionRow(@"Tint glass", @"A light tint of the accent color", SGRKeyGlassTint), @"drop"),
        SGWithSymbol(SGOptionRow(@"Glass reacts to touch", @"The skip and Add to Queue notices swell and shimmer under a finger", SGRKeyGlassTouch), @"hand.tap"),
    ], @"Clear lets more of the page through. It can make text harder to read. The tab bar keeps the system's glass. These apply after Spotify is restarted.");
}
