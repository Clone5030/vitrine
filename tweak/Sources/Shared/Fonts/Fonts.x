// One font for the whole app, under either look: Spotify's own (Circular and Spotify Mix, a file per
// script in SpotifyShared's Fonts.bundle), the system's in one of its designs, or a font file imported from
// Files (FontImport.m). Spotify asks for its fonts by name, so a name from its two families comes back as the
// system font at the same size, with the weight its name ends in. The rounded, serif and monospaced designs
// reach the system font too, so the mod's own text follows. An imported family and a family iOS carries
// take its place at the same size, each weight as the family's nearest face. Read at launch.
//
// The redesign's own text is the system's, so there "Default" is the system font for Spotify's text as well, and the
// text of a row (Spotify's 16) comes at Apple's body size, 17, whatever the font. Spotify measures its boxes with
// the font it is given here, so nothing of a row is cut.
#import <CoreText/CoreText.h>
#import "Core/SGCore.h"
#import "Shared/Fonts/Fonts.h"

static SGAppFont sg_font;
static BOOL sg_redesigned;
static NSString *sg_family;   // the chosen family iOS carries
static NSArray<UIFontDescriptor *> *sg_faces;   // or the faces of the imported one
static NSSet<NSString *> *sg_namesakes;   // the imported faces that carry a name of Spotify's, its old Circular for one
static NSCache<NSNumber *, UIFont *> *sg_weights;   // the imported face made for each weight, which stays good when its file is replaced
static NSCache<NSString *, UIFont *> *sg_made;   // the font made for each request of Spotify's: its name, size and weight

// A font name ("SpotifyMixUI-Bold") or family name ("Spotify Mix UI", which is how Spotify's text components ask) of
// Spotify's: the family name has spaces, and matching only the font name left most of the app in Spotify's font.
static BOOL spotifys(NSString *name) {
    if (!name.length) return NO;
    return [name hasPrefix:@"CircularSp"] || [name hasPrefix:@"Circular Sp"] || [name hasPrefix:@"SpotifyMix"] || [name hasPrefix:@"Spotify Mix"];
}

// The weight a descriptor's attributes ask for: its traits', else its variable font's weight axis ('wght', 100 to 900), else
// none, for the name to say.
static NSNumber *weightAsked(NSDictionary *attributes) {
    NSNumber *trait = attributes[UIFontDescriptorTraitsAttribute][UIFontWeightTrait];
    if ([trait isKindOfClass:NSNumber.class]) return trait;
    NSNumber *axis = attributes[(__bridge NSString *)kCTFontVariationAttribute][@(0x77676874)];   // 'wght'
    if (![axis isKindOfClass:NSNumber.class]) return nil;
    // CSS weights to UIFont's: 400 is regular (0), 700 bold (0.4), 900 black (0.62).
    double css = axis.doubleValue;
    return @(css <= 400 ? (css - 400) / 375 : css <= 700 ? (css - 400) / 750 : 0.4 + (css - 700) / 900);
}

// "CircularSp-Bold", "SpotifyMixUITitle-Arab-Extrabold": the weight is the last word.
static UIFontWeight weightOf(NSString *name) {
    NSString *last = [[name componentsSeparatedByString:@"-"].lastObject lowercaseString];
    if ([last containsString:@"black"] || [last containsString:@"extrabold"] || [last containsString:@"heavy"]) return UIFontWeightHeavy;
    if ([last containsString:@"bold"]) return UIFontWeightBold;
    if ([last containsString:@"medium"]) return UIFontWeightMedium;
    if ([last containsString:@"light"]) return UIFontWeightLight;
    return UIFontWeightRegular;
}

static UIFontDescriptorSystemDesign designOf(SGAppFont font) {
    switch (font) {
    case SGAppFontRounded: return UIFontDescriptorSystemDesignRounded;
    case SGAppFontSerif: return UIFontDescriptorSystemDesignSerif;
    case SGAppFontMono: return UIFontDescriptorSystemDesignMonospaced;
    default: return UIFontDescriptorSystemDesignDefault;
    }
}

// The family's upright face nearest the weight, so an italic file in the family never stands in for regular
// text. Its name is not Spotify's, so the descriptor hook passes it through.
static UIFont *family(CGFloat size, UIFontWeight weight) {
    if (sg_font == SGAppFontSpotifyMix) {
        // By name through Core Text, which answers another font until Spotify has registered its own.
        NSString *name = weight >= UIFontWeightSemibold ? @"SpotifyMixUI-Bold" : @"SpotifyMixUI-Regular";
        UIFont *font = CFBridgingRelease(CTFontCreateWithName((__bridge CFStringRef)name, size, NULL));
        return [font.fontName isEqualToString:name] ? font : nil;
    }
    if (sg_faces) {
        UIFont *face = [sg_weights objectForKey:@(weight)];
        if (!face) {
            face = CFBridgingRelease(CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)SGFontFaceNearest(sg_faces, weight), size, NULL));
            [sg_weights setObject:face forKey:@(weight)];
        }
        return CFBridgingRelease(CTFontCreateCopyWithAttributes((__bridge CTFontRef)face, size, NULL, NULL));
    }
    UIFontDescriptor *descriptor = [UIFontDescriptor fontDescriptorWithFontAttributes:@{
        UIFontDescriptorFamilyAttribute: sg_family,
        UIFontDescriptorTraitsAttribute: @{UIFontWeightTrait: @(weight), UIFontSlantTrait: @0},
    }];
    return [UIFont fontWithDescriptor:descriptor size:size];
}

static UIFont *designed(UIFont *font) {
    if (sg_font < SGAppFontRounded || !font) return font;
    // objectForKey:, since a system font's fontAttributes name a UI usage and no traits, and bold would read as regular.
    if (sg_font >= SGAppFontCustom) return family(font.pointSize, [[font.fontDescriptor objectForKey:UIFontDescriptorTraitsAttribute][UIFontWeightTrait] doubleValue]) ?: font;
    UIFontDescriptor *descriptor = [font.fontDescriptor fontDescriptorWithDesign:designOf(sg_font)];
    return descriptor ? [UIFont fontWithDescriptor:descriptor size:font.pointSize] : font;
}

// Spotify's row text for each text size and Apple's body beside it. Spotify asks for the size it has already scaled, and
// none of its other sizes lands on this one at the same text size (read off an album's rows at all twelve, 9.1.90). It
// stops growing at the third of the accessibility sizes, and so does this.
static CGFloat rowSize(CGFloat asked) {
    static const struct { CGFloat spotify, apple; } kRow[] = {
        {13, 14}, {14, 15}, {15, 16}, {16, 17}, {18, 19}, {20, 21}, {22, 23}, {26, 28}, {30, 33}, {38, 40}, {38, 40}, {38, 40},
    };
    static NSArray<UIContentSizeCategory> *categories;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        categories = @[
            UIContentSizeCategoryExtraSmall, UIContentSizeCategorySmall, UIContentSizeCategoryMedium, UIContentSizeCategoryLarge,
            UIContentSizeCategoryExtraLarge, UIContentSizeCategoryExtraExtraLarge, UIContentSizeCategoryExtraExtraExtraLarge,
            UIContentSizeCategoryAccessibilityMedium, UIContentSizeCategoryAccessibilityLarge, UIContentSizeCategoryAccessibilityExtraLarge,
            UIContentSizeCategoryAccessibilityExtraExtraLarge, UIContentSizeCategoryAccessibilityExtraExtraExtraLarge,
        ];
    });
    UIContentSizeCategory now = UIApplication.sharedApplication.preferredContentSizeCategory;
    NSUInteger row = now ? [categories indexOfObject:now] : NSNotFound;
    return row != NSNotFound && kRow[row].spotify == asked ? kRow[row].apple : asked;
}

static UIFont *systemFor(NSString *name, CGFloat size) {
    if (sg_font >= SGAppFontCustom) return family(size, weightOf(name));
    return designed([UIFont systemFontOfSize:size weight:weightOf(name)]);
}

// Spotify sizes its text boxes for Spotify Mix, so a wider font in its place breaks words mid-line ("BABYMONSTE" over
// "R" in Georgia's bold). Its text is set smaller by Spotify Mix's width over the chosen font's, measured once on a
// sample line for the regular and the bold face, each never above 1, so a font only as wide keeps its size.
// Georgia: regular 432 against 440, kept; bold 498 against 449, set at 90%.
static CGFloat fitScale(UIFontWeight weight) {
    static CGFloat regular = 1, bold = 1;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *sample = @"The quick brown fox jumps over the lazy dog 0123456789";
        NSMutableArray<NSString *> *seen = [NSMutableArray array];
        for (NSString *face in @[@"SpotifyMixUI-Regular", @"SpotifyMixUI-Bold"]) {
            // Core Text, which these hooks do not reach: Spotify's own face, once Spotify has registered it.
            CTFontRef spotify = CTFontCreateWithName((__bridge CFStringRef)face, 17, NULL);
            NSString *made = spotify ? (__bridge_transfer NSString *)CTFontCopyPostScriptName(spotify) : nil;
            UIFont *chosen = systemFor(face, 17);
            CGFloat scale = 1;
            if ([made isEqualToString:face] && chosen) {
                CGFloat theirs = [sample sizeWithAttributes:@{NSFontAttributeName: (__bridge UIFont *)spotify}].width;
                CGFloat ours = [sample sizeWithAttributes:@{NSFontAttributeName: chosen}].width;
                // The redesign's rows are San Francisco at Apple's own sizes, half a percent wider than Spotify's font.
                if (theirs > 0 && ours > theirs && !(sg_redesigned && sg_font == SGAppFontSystem && ours < theirs * 1.01)) scale = theirs / ours;
                [seen addObject:[NSString stringWithFormat:@"%@ %.0f against %.0f, %.0f%%", face, ours, theirs, scale * 100]];
            } else {
                [seen addObject:[NSString stringWithFormat:@"%@ not found (%@)", face, made]];
            }
            if (spotify) CFRelease(spotify);
            if ([face hasSuffix:@"Bold"]) bold = scale;
            else regular = scale;
        }
        SGLog(@"fonts: Spotify's text set to keep its width: %@", [seen componentsJoinedByString:@"; "]);
    });
    // Semibold and up take the bold face's measure.
    return weight >= UIFontWeightSemibold ? bold : regular;
}

%hook UIFont
+ (UIFont *)fontWithName:(NSString *)name size:(CGFloat)size {
    if (!spotifys(name)) return %orig;
    NSString *key = [NSString stringWithFormat:@"%@ %a", name, size];
    UIFont *font = [sg_made objectForKey:key];
    if (!font && (font = systemFor(name, size * fitScale(weightOf(name))))) [sg_made setObject:font forKey:key];
    return font ?: %orig;
}

// Every font made in the app comes through here, so its attributes are built once. objectForKey: would be no
// cheaper: it resolves the font, and answers a name, traits and weight axis the descriptor never asked for.
+ (UIFont *)fontWithDescriptor:(UIFontDescriptor *)descriptor size:(CGFloat)size {
    NSDictionary *attributes = descriptor.fontAttributes;
    NSString *name = attributes[UIFontDescriptorNameAttribute] ?: attributes[UIFontDescriptorFamilyAttribute];
    if (!spotifys(name)) return %orig;
    NSNumber *weight = weightAsked(attributes);
    // An imported face with a name of Spotify's is made again here for another size or other digits, and stays as it is.
    if (!weight && [sg_namesakes containsObject:name]) return %orig;
    CGFloat asked = size > 0 ? size : descriptor.pointSize;
    if (sg_redesigned && (weight ? weight.doubleValue : weightOf(name)) == UIFontWeightRegular) asked = rowSize(asked);
    NSString *key = [NSString stringWithFormat:@"%@ %a %@", name, asked, weight];
    UIFont *font = [sg_made objectForKey:key];
    if (!font) {
        CGFloat points = asked * fitScale(weight ? weight.doubleValue : weightOf(name));
        font = !weight ? systemFor(name, points)
            : sg_font >= SGAppFontCustom ? family(points, weight.doubleValue)
            : designed([UIFont systemFontOfSize:points weight:weight.doubleValue]);
        if (font) [sg_made setObject:font forKey:key];
    }
    return font ?: %orig;
}
%end

static UIFont *designedCached(UIFont *font, CGFloat size, UIFontWeight weight, NSInteger kind) {
    if (sg_font < SGAppFontRounded || !font) return font;
    NSString *key = [NSString stringWithFormat:@"design:%ld:%a:%g", (long)kind, size, weight];
    UIFont *cached = [sg_made objectForKey:key];
    if (cached) return cached;
    UIFont *made = designed(font);
    // The same font back is one that could not be made yet, so it is asked for again.
    if (made && made != font) [sg_made setObject:made forKey:key];
    return made;
}

%group Designs
%hook UIFont
+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
    UIFont *font = %orig;
    return designedCached(font, size, weight, 0);
}

+ (UIFont *)systemFontOfSize:(CGFloat)size {
    UIFont *font = %orig;
    return designedCached(font, size, 0, 1);
}

+ (UIFont *)boldSystemFontOfSize:(CGFloat)size {
    UIFont *font = %orig;
    return designedCached(font, size, 0, 2);
}
%end
%end

SGAppFont SGAppFontChosen(void) {
    NSInteger font = SGInt(SGKeyAppFont, SGAppFontSpotify);
    return font >= SGAppFontSpotify && font <= SGAppFontSpotifyMix ? font : SGAppFontSpotify;
}

NSArray<NSString *> *SGAppFontNames(void) {
    return @[@"Default", @"San Francisco", @"SF Rounded", @"New York", @"SF Mono"];
}

NSArray<NSString *> *SGAppFontFamilies(void) {
    NSArray<NSString *> *all = @[@"Avenir Next", @"Helvetica Neue", @"Futura", @"Gill Sans", @"Optima", @"Georgia", @"Charter", @"Palatino", @"American Typewriter"];
    return [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *name, NSDictionary *bindings) {
        return [UIFont fontNamesForFamilyName:name].count > 0;
    }]];
}

%ctor {
    sg_font = SGAppFontChosen();
    sg_redesigned = SGRedesignedUI();
    // Files that are gone (a restored backup, a reinstall) leave the default font and keep the choice, so importing again
    // is all it takes.
    if (sg_font == SGAppFontCustom) {
        sg_faces = SGCustomFontFaces();
        if (sg_faces.count) {
            sg_namesakes = [NSSet setWithArray:[[sg_faces valueForKey:@"postscriptName"] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *name, NSDictionary *bindings) {
                return spotifys(name);
            }]]];
            sg_weights = [NSCache new];
            SGRegisterCustomFont(sg_namesakes);
        } else {
            SGLog(@"fonts: the imported font is not there, the default stays");
            sg_font = SGAppFontSpotify;
        }
    }
    if (sg_font == SGAppFontFamily) {
        NSString *name = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyAppFontFamily];
        if ([SGAppFontFamilies() containsObject:name]) {
            sg_family = name;
        } else {
            SGLog(@"fonts: the family %@ is not on this iPhone, the default stays", name);
            sg_font = SGAppFontSpotify;
        }
    }
    // Spotify Mix in the redesign leaves Spotify's own requests alone and takes the place of the system font, which the
    // redesign's own text is made of. In the native look it is the default, with nothing to do.
    BOOL mix = sg_font == SGAppFontSpotifyMix;
    if (sg_font == SGAppFontSpotify && sg_redesigned) sg_font = SGAppFontSystem;
    if (sg_font == SGAppFontSpotify || (mix && !sg_redesigned)) return;
    sg_made = [NSCache new];
    if (!mix) %init;
    if (mix || sg_font >= SGAppFontRounded) %init(Designs);
    SGLog(@"fonts: %@ in place of Spotify's", sg_font == SGAppFontCustom ? @"an imported font" : mix ? @"Spotify Mix" : sg_family ?: SGAppFontNames()[sg_font]);
}
