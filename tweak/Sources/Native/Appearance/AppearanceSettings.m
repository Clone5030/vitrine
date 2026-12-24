#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Appearance.h"
#import "SGAccentSwatches.h"

// The native look's rows of the Appearance page (App/Pages.m).
NSArray<SGModRow *> *SGNativeAppearanceRows(void) {
    return @[
        SGWithSymbol(SGFormerly(SGOptionRow(@"Black background", nil, SGKeyAmoled), @"AMOLED background"), @"moon"),
        SGAccentRow(),
    ];
}
