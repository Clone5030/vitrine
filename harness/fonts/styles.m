// styles, with the launch's settings (styles.sh): every player style laid out, every app look's type and the Live Activity
// page's lock screen, with the hooks of Fonts.x in. Exits 1 when a font is missing, or when text that asks for a design of the
// system's (rounded, monospaced) is not in the font that was chosen; a style that throws ends the run.
#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Redesigned/Theme/AppLook.h"
#import "Redesigned/Theme/SkinStyles.h"
#import "Shared/Fonts/Fonts.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/LiveActivity/SGLiveActivityPreview.h"

void SGRHarnessSetTrack(NSString *uri, NSString *imageURI, BOOL paused);

@implementation UIFontDescriptor (SGCheckMatrix)
- (UIFontDescriptor *)sg_withMatrix:(CGAffineTransform)matrix { return self; }
@end

static int failed;

static void expect(BOOL ok, NSString *what, UIFont *font) {
    if (!ok) failed = 1;
    printf("  %s %s: %s %.1f\n", ok ? "ok    " : "FAILED", what.UTF8String, font.fontName.UTF8String ?: "no font", font.pointSize);
}

// Whether `font` is what `design` of the system's font comes to: a font of the listener's own has no designs and stays itself.
static BOOL follows(UIFont *font, UIFontDescriptorSystemDesign design) {
    if (SGAppFontChosen() >= SGAppFontCustom) return [font.familyName isEqualToString:[UIFont systemFontOfSize:12].familyName];
    UIFontDescriptor *system = [[UIFont systemFontOfSize:12].fontDescriptor fontDescriptorWithDesign:design];
    return font && [font.familyName isEqualToString:[UIFont fontWithDescriptor:system size:12].familyName];
}

static UILabel *largest(UIView *view) {
    UILabel *found = [view isKindOfClass:UILabel.class] ? (UILabel *)view : nil;
    for (UIView *part in view.subviews) {
        UILabel *label = largest(part);
        if (label.font.pointSize > found.font.pointSize) found = label;
    }
    return found;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        // Spotify registers its own font after the hooks are in; a face under its name stands in for it.
        for (int i = 1; i < argc && argv[i][0] == '/'; i++) {
            if (!CTFontManagerRegisterFontsForURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(argv[i])], kCTFontManagerScopeProcess, NULL)) failed = 1;
        }
        UIFont *system = [UIFont systemFontOfSize:20];
        expect(SGAppFontChosen() < SGAppFontCustom || ![system.fontName hasPrefix:@"."], @"the system font", system);

        SGRHarnessSetTrack(@"spotify:track:harness", nil, YES);
        [(id)SGPlayerState().track setValue:@"A Song With a Name" forKey:@"trackTitle"];
        for (Class style in @[SGRSkinPrint.class, SGRSkinRecord.class, SGRSkinHandheld.class, SGRSkinWater.class, SGRSkinAmp.class, SGRSkinMedia9.class, SGRSkinMedia11.class]) {
            printf("  %s\n", class_getName(style));
            fflush(stdout);
            SGRSkinView *skin = [[style alloc] initWithFrame:CGRectMake(0, 0, 393, 852)];
            [skin refresh];
            [skin setNeedsLayout];
            [skin layoutIfNeeded];
            if (style == SGRSkinWater.class) {
                expect(skin.title.text.length && follows(skin.title.font, UIFontDescriptorSystemDesignRounded), @"the title under water", skin.title.font);
                expect(follows(skin.artist.font, UIFontDescriptorSystemDesignRounded), @"the artist under water", skin.artist.font);
            }
        }
        for (NSNumber *kind in @[@(SGRLookPixel), @(SGRLookBubbles)]) {
            BOOL pixel = kind.integerValue == SGRLookPixel;
            UIFont *font = SGRLookOfKind(kind.integerValue).type([UIFont systemFontOfSize:17 weight:UIFontWeightBold]);
            expect(follows(font, pixel ? UIFontDescriptorSystemDesignMonospaced : UIFontDescriptorSystemDesignRounded), pixel ? @"the pixel look" : @"the bubbles look", font);
        }
        UIFont *clock = largest([[SGLiveActivityPreview alloc] initWithFrame:CGRectMake(0, 0, 393, 300)]).font;
        expect(clock.pointSize == 72 && follows(clock, UIFontDescriptorSystemDesignRounded), @"the lock screen's clock", clock);
    }
    return failed;
}
