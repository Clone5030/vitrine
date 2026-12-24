#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Native/Appearance/SGSwatchCell.h"
#import "Home.h"

static void store(NSInteger index) {
    if (index != SGHomeChoiceValue(SGHomeChoiceTint)) SGSetInt(SGHomeChoiceKey(SGHomeChoiceTint), index);
}

SGModRow *SGHomeGradientColorRow(void) {
    SGSwatches *swatches = [SGSwatches new];
    swatches.title = @"Color";
    swatches.names = SGHomeChoiceNames(SGHomeChoiceTint);
    swatches.color = ^NSInteger(NSInteger index) { return SGHomeTintSwatch(index); };
    swatches.chosen = ^NSInteger { return SGHomeChoiceValue(SGHomeChoiceTint); };
    swatches.pick = ^(NSInteger index) { store(index); };
    swatches.pickCustom = ^(void (^picked)(void)) {
        SGPickColor(SGL(@"Color"), SGHomeTintSwatch(SGHomeTintCustom), ^(NSInteger rgb) {
            SGSetInt(SGKeyHomeGradientCustom, rgb);
            store(SGHomeTintCustom);
            picked();
        });
    };
    SGModRow *row = [SGModRow new];
    row.title = swatches.title;
    row.searchTerms = swatches.names;
    row.cell = ^UITableViewCell *(UITableView *table) { return SGSwatchCellFor(table, swatches); };
    return row;
}
