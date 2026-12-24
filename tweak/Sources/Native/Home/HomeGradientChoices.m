// What the Gradient page offers and what the hooks read back, one entry per setting: the names, the
// key it is stored under and the index it falls back to. HomeGradient.x carries the numbers behind
// the names, in the same order as the names themselves.
#import "Core/SGCore.h"
#import "Home.h"

static NSDictionary *choiceDef(SGHomeChoice choice) {
    static NSDictionary<NSNumber *, NSDictionary *> *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @{
            // The names of kTints below, and the custom color's. Eight rotations of the green the wash was born as, at the same depth and saturation
            // around the wheel, so each of them sits behind white text the way the green does.
            @(SGHomeChoiceTint): @{
                @"key": @"spotifyglass.homeGradientTint",
                @"default": @0,
                @"names": @[@"Spotify green", @"Teal", @"Blue", @"Indigo", @"Purple", @"Pink",
                            @"Red", @"Amber", @"Custom"],
            },
            @(SGHomeChoiceStrength): @{
                @"key": @"spotifyglass.homeGradientStrength",
                @"default": @1,
                @"names": @[@"Subtle", @"Medium", @"Bold"],
            },
            @(SGHomeChoiceHeight): @{
                @"key": @"spotifyglass.homeGradientHeight",
                @"default": @1,
                @"names": @[@"Short", @"Medium", @"Tall", @"The whole screen"],
            },
        };
    });
    return table[@(choice)] ?: table[@(SGHomeChoiceTint)];
}

NSArray<NSString *> *SGHomeChoiceNames(SGHomeChoice choice) {
    return choiceDef(choice)[@"names"];
}

NSString *SGHomeChoiceKey(SGHomeChoice choice) {
    return choiceDef(choice)[@"key"];
}

NSInteger SGHomeChoiceDefault(SGHomeChoice choice) {
    return [choiceDef(choice)[@"default"] integerValue];
}

NSInteger SGHomeChoiceValue(SGHomeChoice choice) {
    NSDictionary *def = choiceDef(choice);
    NSInteger fallback = [def[@"default"] integerValue];
    NSInteger index = SGInt(def[@"key"], fallback);
    return index >= 0 && index < (NSInteger)[def[@"names"] count] ? index : fallback;
}

static const uint32_t kTints[SGHomeTintCustom] = {0x0B4110, 0x0B4138, 0x0B2B41, 0x160B41, 0x330B41, 0x410B2E, 0x410B10, 0x412A0B};

// The strongest channel taken to `top`, and the others with it, so the hue stays.
static uint32_t scaledTo(uint32_t rgb, CGFloat top) {
    uint32_t strongest = MAX(MAX((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF), rgb & 0xFF), out = 0;
    if (!strongest) return rgb;
    for (int shift = 16; shift >= 0; shift -= 8) out |= (uint32_t)round(((rgb >> shift) & 0xFF) * top / strongest) << shift;
    return out;
}

static uint32_t customColor(void) {
    NSInteger rgb = SGInt(SGKeyHomeGradientCustom, -1);
    return rgb < 0 || rgb > 0xFFFFFF ? (uint32_t)SGHomeTintSwatch(0) : (uint32_t)rgb;
}

uint32_t SGHomeTint(NSInteger index) {
    if (index >= 0 && index < SGHomeTintCustom) return kTints[index];
    // As deep as the presets, however bright the color picked; a darker one stays as it is.
    uint32_t rgb = customColor();
    return MAX(MAX((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF), rgb & 0xFF) > 0x41 ? scaledTo(rgb, 0x41) : rgb;
}

NSInteger SGHomeTintSwatch(NSInteger index) {
    return index >= 0 && index < SGHomeTintCustom ? scaledTo(kTints[index], 0xD8) : customColor();
}
