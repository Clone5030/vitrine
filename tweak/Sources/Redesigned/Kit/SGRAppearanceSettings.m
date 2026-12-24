#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "SGRAccent.h"
#import "SGRAccentSwatches.h"
#import "SGRGlassLook.h"
#import "SGRHeaderInfo.h"
#import "SGRMiniatures.h"
#import "SGRSideways.h"
#import "Redesigned/Theme/AppLook.h"

// A switch where the device has the private APIs legacy glass leans on (SGLegacyGlassAvailable()); where
// it has not, a row that says so, and panes stay a plain blur.
static SGModRow *legacyGlassRow(void) {
    if (SGLegacyGlassAvailable()) {
        NSString *subtitle = [NSString stringWithFormat:SGL(@"An approximation of iOS 26's glass for the navbar and round buttons, on iOS %@."),
                              UIDevice.currentDevice.systemVersion];
        SGModRow *row = SGFormerly(SGOptionRow(@"Liquid Glass", subtitle, SGKeyLegacyGlass), @"Legacy Liquid Glass");
        row.subtitleTranslated = YES;
        // Every pane is made one way or the other at launch (SGUseLegacyGlass), so a change waits for the restart.
        return SGWithSymbol(SGNeedsRestart(row), @"cube.transparent");
    }
    NSString *reason = [NSString stringWithFormat:SGL(@"This phone (iOS %@) doesn't have the private APIs it leans on, so glass panes stay a plain blur."), UIDevice.currentDevice.systemVersion];
    SGModRow *row = SGStatActionRow(@"Liquid Glass", nil, ^NSString *{ return @"Unavailable"; }, ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Liquid Glass") message:reason preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
    return SGWithStyle(SGWithSymbol(SGFormerly(row, @"Legacy Liquid Glass"), @"cube.transparent"), SGActionStylePlain);
}

// Full bleed covers (SGRHeaderInfo.h) as the two looks it chooses between: index 0 is off, the square cover.
static SGModRow *coverRow(void) {
    SGModRow *row = SGPictureRow(@"Album and playlist covers", @[@"Square", @"Full width"], ^NSInteger { return SGEnabled(SGRKeyFullBleedCovers); },
                                 ^(NSInteger index) { SGSetEnabled(SGRKeyFullBleedCovers, index == 1); },
                                 ^UIImage *(NSInteger index, CGSize size) {
        return SGRMiniatureImage(index == 1 ? SGRMiniatureFullCover : SGRMiniatureSquareCover, size);
    });
    row.pictureSize = CGSizeMake(72, 96);
    row.picturesLead = YES;
    row.subtitle = @"An animated cover still fills the top";
    row.searchTerms = @[@"Cover", @"Full bleed covers"];   // its names before
    return row;
}

// The redesign's rows of the Appearance page (App/Pages.m): the accent's color circles (SGRAccentSwatches.m) first.
// AMOLED has no row: the redesign is always black.
NSArray<SGModRow *> *SGRAppearanceRows(void) {
    NSMutableArray<SGModRow *> *rows = [@[
        SGRAccentRow(),
        SGRWithLooks(SGWithSymbol(SGOptionRow(@"Plain checkmark", @"No circles: a plus to add a song, a checkmark in the accent once saved", SGRKeyPlainCheck), @"checkmark"),
                     SGRMiniatureCircledTick, SGRMiniaturePlainTick),
        coverRow(),
        SGRLookRow(),
    ] mutableCopy];
    // An iPad's Spotify turns by itself.
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
        [rows addObject:SGWithSymbol(SGNeedsRestart(SGOptionRow(@"Landscape app", @"Every page turns with the phone, not only the player", SGRKeyAppLandscape)), @"rotate.right")];
    }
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
    ], @"Clear lets more of the page through. It can make text harder to read. The tab bar keeps the system's glass. Its color is on the Tab bar & mini player page.");
}
