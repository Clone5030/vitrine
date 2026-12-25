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

// Full bleed covers and the CD cover (SGRHeaderInfo.h) as the three looks it chooses between: the square cover, the
// full width one, and the square with a CD or a vinyl record beside it.
static NSInteger coverLook(void) {
    if (SGHidden(SGRKeyAlbumDisc)) return SGHidden(SGRKeyDiscVinyl) ? 3 : 2;
    return SGEnabled(SGRKeyFullBleedCovers) ? 1 : 0;
}

static SGModRow *coverRow(void) {
    SGModRow *row = SGPictureRow(@"Album and playlist covers", @[@"Square", @"Full width", @"CD cover", @"Vinyl"], ^NSInteger { return coverLook(); },
                                 ^(NSInteger index) {
        BOOL disc = index >= 2, vinyl = index == 3, fullBleed = index == 1;
        if (SGHidden(SGRKeyDiscVinyl) != vinyl) SGSetEnabled(SGRKeyDiscVinyl, vinyl);
        if (SGHidden(SGRKeyAlbumDisc) != disc) SGSetEnabled(SGRKeyAlbumDisc, disc);
        if (SGEnabled(SGRKeyFullBleedCovers) != fullBleed) SGSetEnabled(SGRKeyFullBleedCovers, fullBleed);
    }, ^UIImage *(NSInteger index, CGSize size) {
        SGRMiniature looks[] = {SGRMiniatureSquareCover, SGRMiniatureFullCover, SGRMiniatureDiscCover, SGRMiniatureVinylCover};
        return SGRMiniatureImage(looks[index], size);
    });
    row.pictureSize = CGSizeMake(72, 96);
    row.picturesLead = YES;
    row.subtitle = @"An animated cover still fills the top";
    row.searchTerms = @[@"Cover", @"Full bleed covers", @"CD cover", @"Vinyl"];   // its names before
    return row;
}

// An imported file can hold any number.
SGRSaveLook SGRSaveLookPicked(void) {
    NSInteger look = SGInt(SGRKeySaveLook, SGRSaveLookCircle);
    return look == SGRSaveLookPlain || look == SGRSaveLookStar ? look : SGRSaveLookCircle;
}

static SGModRow *saveRow(void) {
    SGModRow *row = SGPictureRow(@"Save button", @[@"Circle", @"No circle", @"Star"], ^NSInteger { return SGRSaveLookPicked(); },
                                 ^(NSInteger index) { SGSetInt(SGRKeySaveLook, index); }, ^UIImage *(NSInteger index, CGSize size) {
        SGRMiniature looks[] = {SGRMiniatureCircledTick, SGRMiniaturePlainTick, SGRMiniatureStarTick};
        return SGRMiniatureImage(looks[index], size);
    });
    row.pictureSize = CGSizeMake(72, 96);
    row.picturesLead = YES;
    row.subtitle = @"On songs, albums and playlists, before and after you save them";
    row.searchTerms = @[@"Like"];
    return SGNeedsRestart(SGFormerly(row, @"Plain checkmark"));
}

// The redesign's rows of the Appearance page (App/Pages.m): the accent's color circles (SGRAccentSwatches.m) first.
// AMOLED has no row: the redesign is always black.
NSArray<SGModRow *> *SGRAppearanceRows(void) {
    NSMutableArray<SGModRow *> *rows = [@[
        SGRAccentRow(),
        saveRow(),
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
