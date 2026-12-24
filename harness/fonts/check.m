// check <regular face> <bold face> and the launch's settings: asks for Spotify's font and the system's with the hooks of Fonts.x in, and
// exits 1 when one does not come back from the imported files ("any": whatever the face is called). "default <native|redesigned>": the font no
// one chose. Without arguments: which face of a family stands for a weight.
#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Shared/Fonts/Fonts.h"

static int failed;

static void expect(NSString *what, UIFont *font, NSString *face, CGFloat size) {
    NSURL *file = CFBridgingRelease(CTFontCopyAttribute((__bridge CTFontRef)font, kCTFontURLAttribute));
    BOOL ok = ([face isEqualToString:@"any"] || [font.fontName isEqualToString:face]) && [file.path containsString:@"/Vitrine/Font/"] && (!size || fabs(font.pointSize - size) < 0.01);
    if (!ok) failed = 1;
    printf("  %s %s: %s %.1f from %s\n", ok ? "ok    " : "FAILED", what.UTF8String, font.fontName.UTF8String, font.pointSize, file.lastPathComponent.UTF8String);
}

// The text size a launch has, which the row sizes are read by; a command line has no application of its own.
@interface SGCheckApp : NSObject
@end
@implementation SGCheckApp
- (UIContentSizeCategory)preferredContentSizeCategory { return [NSUserDefaults.standardUserDefaults stringForKey:@"size"]; }
@end

static id checkApp(id self, SEL _cmd) {
    static SGCheckApp *app;
    return app ?: (app = [SGCheckApp new]);
}

static void sized(NSString *what, CGFloat asked, UIFontWeight weight, CGFloat size) {
    UIFont *font = [UIFont fontWithDescriptor:[UIFontDescriptor fontDescriptorWithFontAttributes:@{UIFontDescriptorNameAttribute: @"SpotifyMixUI-Regular",
        UIFontDescriptorTraitsAttribute: @{UIFontWeightTrait: @(weight)}}] size:asked];
    BOOL ok = [font.familyName isEqualToString:[UIFont systemFontOfSize:12].familyName] && fabs(font.pointSize - size) < 0.01;
    if (!ok) failed = 1;
    printf("  %s %s: %s %.1f\n", ok ? "ok    " : "FAILED", what.UTF8String, font.fontName.UTF8String, font.pointSize);
}

static void nearest(NSString *family, NSArray<NSString *> *only, UIFontWeight weight, NSString *face) {
    NSMutableArray<UIFontDescriptor *> *faces = [NSMutableArray array];
    for (NSString *name in only ?: [UIFont fontNamesForFamilyName:family]) [faces addObject:[UIFontDescriptor fontDescriptorWithName:name size:0]];
    NSString *got = SGFontFaceNearest(faces, weight).postscriptName;
    BOOL ok = [got isEqualToString:face];
    if (!ok) failed = 1;
    printf("  %s %s at %.2f: %s\n", ok ? "ok    " : "FAILED", family.UTF8String, weight, got.UTF8String);
}

int main(void) {
    @autoreleasepool {
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        if (args.count == 1) {
            nearest(@"Helvetica Neue", nil, UIFontWeightRegular, @"HelveticaNeue");
            nearest(@"Helvetica Neue", nil, UIFontWeightBold, @"HelveticaNeue-Bold");   // not HelveticaNeue-CondensedBold
            nearest(@"Helvetica Neue", nil, UIFontWeightHeavy, @"HelveticaNeue-Bold");   // nor its CondensedBlack, nearer in weight
            nearest(@"Helvetica Neue", nil, UIFontWeightLight, @"HelveticaNeue-Light");
            nearest(@"Georgia", nil, UIFontWeightRegular, @"Georgia");   // not Georgia-Italic
            nearest(@"Georgia", nil, UIFontWeightSemibold, @"Georgia-Bold");
            nearest(@"Georgia", @[@"Georgia-Italic"], UIFontWeightRegular, @"Georgia-Italic");   // better than another font
            return failed;
        }
        NSString *regular = args[1], *bold = args[2];
        if ([regular isEqualToString:@"default"]) {
            method_setImplementation(class_getClassMethod(UIApplication.class, @selector(sharedApplication)), (IMP)checkApp);
            if ([bold isEqualToString:@"native"]) {
                UIFont *font = [UIFont fontWithDescriptor:[UIFontDescriptor fontDescriptorWithName:@"SpotifyMixUI-Regular" size:16] size:16];
                BOOL ok = ![font.familyName isEqualToString:[UIFont systemFontOfSize:12].familyName] && font.pointSize == 16;
                if (!ok) failed = 1;
                printf("  %s left to Spotify: %s %.1f\n", ok ? "ok    " : "FAILED", font.fontName.UTF8String, font.pointSize);
                return failed;
            }
            BOOL big = [[UIApplication.sharedApplication preferredContentSizeCategory] isEqualToString:UIContentSizeCategoryAccessibilityMedium];
            sized(@"a row's title", big ? 26 : 16, UIFontWeightRegular, big ? 28 : 17);
            sized(@"a row's second line", big ? 23 : 13, UIFontWeightRegular, big ? 23 : 13);
            sized(@"a heading of the row's size", big ? 26 : 16, UIFontWeightBold, big ? 26 : 16);
            return failed;
        }
        // As Spotify's code asks: by the font's name, and by the family's with a weight.
        expect(@"by name", [UIFont fontWithName:@"SpotifyMixUI-Regular" size:17], regular, 0);
        expect(@"by name, bold", [UIFont fontWithName:@"SpotifyMixUI-Bold" size:17], bold, 0);
        UIFontDescriptor *asked = [UIFontDescriptor fontDescriptorWithFontAttributes:@{UIFontDescriptorFamilyAttribute: @"Spotify Mix UI",
            UIFontDescriptorTraitsAttribute: @{UIFontWeightTrait: @(UIFontWeightBold)}}];
        if ([regular isEqualToString:@"Skia-Regular"]) expect(@"by name, extra bold", [UIFont fontWithName:@"SpotifyMixUITitle-Extrabold" size:17], @"Skia-Regular_Bold", 0);   // not Black-Condensed
        expect(@"by family, bold", [UIFont fontWithDescriptor:asked size:17], bold, 0);
        asked = [UIFontDescriptor fontDescriptorWithFontAttributes:@{UIFontDescriptorNameAttribute: @"SpotifyMixUI-Regular",
            UIFontDescriptorTraitsAttribute: @{UIFontWeightTrait: @(UIFontWeightBold)}}];
        expect(@"by name with a weight", [UIFont fontWithDescriptor:asked size:17], bold, 0);
        UIFont *system = [UIFont systemFontOfSize:20 weight:UIFontWeightRegular];
        expect(@"the system font", system, regular, 20);
        expect(@"the system font, bold", [UIFont boldSystemFontOfSize:20], bold, 20);
        // Spotify registers its own fonts after the hooks are in, and ends the app when that fails: a name of its own is still free.
        if ([regular hasPrefix:@"SpotifyMixUI"]) {
            NSURL *file = CFBridgingRelease(CTFontCopyAttribute((__bridge CTFontRef)system, kCTFontURLAttribute));
            BOOL ok = CTFontManagerRegisterFontsForURL((__bridge CFURLRef)file, kCTFontManagerScopeProcess, NULL);
            if (!ok) failed = 1;
            printf("  %s Spotify can still register its own font\n", ok ? "ok    " : "FAILED");
        }
        // The same font made again: another size, other digits, Dynamic Type.
        expect(@"another size", [system fontWithSize:30], regular, 30);
        UIFontDescriptor *digits = [system.fontDescriptor fontDescriptorByAddingAttributes:@{UIFontDescriptorFeatureSettingsAttribute:
            @[@{UIFontFeatureTypeIdentifierKey: @(kNumberSpacingType), UIFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)}]}];
        UIFont *even = [UIFont fontWithDescriptor:digits size:20];
        expect(@"other digits", even, regular, 20);
        if ([args containsObject:@"digits"] && fabs([@"1" sizeWithAttributes:@{NSFontAttributeName: even}].width - [@"8" sizeWithAttributes:@{NSFontAttributeName: even}].width) > 0.01) {
            failed = 1;
            printf("  FAILED the digits are not of one width\n");
        }
        expect(@"Dynamic Type", [[UIFontMetrics defaultMetrics] scaledFontForFont:system], regular, 0);
    }
    return failed;
}
