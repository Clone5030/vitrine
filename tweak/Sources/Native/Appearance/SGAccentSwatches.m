#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Appearance.h"
#import "SGAccentSwatches.h"
#import "SGSwatchCell.h"

// The preset is read off the color stored, so the hooks keep the one key they read and a color set before stays in
// effect: -1 is Spotify's own green, any color not listed here is a custom one. The custom color is put aside while
// a preset is in place, so the picker opens on it again.
static const NSInteger kColors[] = {-1, SGAppleMusicBlue, SGAppleMusicRed, 0x37F200, 0xFF9F0A, 0xBF5AF2};
static const NSInteger kCustom = sizeof(kColors) / sizeof(kColors[0]);   // the circle after the presets

static NSArray<NSString *> *names(void) {
    return @[@"Spotify", @"Apple Music", @"Apple Music (Classic)", @"Vitrine", @"Orange", @"Purple", @"Custom"];
}

static NSInteger stored(void) {
    return SGInt(SGKeyAccent, -1);
}

static NSInteger chosenIndex(void) {
    NSInteger rgb = stored();
    if (rgb < 0 || rgb > 0xFFFFFF) return 0;
    for (NSInteger i = 1; i < kCustom; i++) if (kColors[i] == rgb) return i;
    return kCustom;
}

static void setAccent(NSInteger rgb) {
    SGRestartWillChange(SGKeyAccent, ^id { return @(stored()); });
    SGSetInt(SGKeyAccent, rgb);
}

static void choosePreset(NSInteger index) {
    NSInteger current = stored(), next = kColors[index];
    if (next == current) return;
    if (chosenIndex() == kCustom) SGSetInt(SGKeyAccentCustom, current);
    setAccent(next);
}

static void pickCustom(void (^picked)(void)) {
    NSInteger aside = SGInt(SGKeyAccentCustom, -1);
    NSInteger initial = chosenIndex() == kCustom || aside < 0 || aside > 0xFFFFFF ? SGAccentRGB() : aside;
    SGPickColor(SGL(@"Accent color"), initial, ^(NSInteger rgb) {
        setAccent(rgb);
        SGSetInt(SGKeyAccentCustom, rgb);
        picked();
    });
}

static SGSwatches *swatches(void) {
    SGSwatches *swatches = [SGSwatches new];
    swatches.title = @"Accent color";
    swatches.names = names();
    swatches.color = ^NSInteger(NSInteger index) {
        return index == kCustom ? SGAccentRGB() : kColors[index] < 0 ? SGSpotifyGreen : kColors[index];
    };
    swatches.chosen = ^NSInteger { return chosenIndex(); };
    swatches.pick = ^(NSInteger index) { choosePreset(index); };
    swatches.pickCustom = ^(void (^picked)(void)) { pickCustom(picked); };
    swatches.recolorsPage = YES;
    return swatches;
}

SGModRow *SGAccentRow(void) {
    SGModRow *row = [SGModRow new];
    row.title = @"Accent color";
    row.searchTerms = [names() arrayByAddingObject:@"Preset"];
    SGFormerly(row, @"Accent color preset");
    SGSwatches *colors = swatches();
    row.cell = ^UITableViewCell *(UITableView *table) { return SGSwatchCellFor(table, colors); };
    return SGWithSymbol(row, @"paintpalette");
}
