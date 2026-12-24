// Host check for Redesigned/Kit/SGRTokens.m's SGRFont: the same inputs give the one kept font, each input is part
// of what tells fonts apart, and the kept font is the one the uncached computation gives. And SGRSquareCoverSide's sides.
#import <UIKit/UIKit.h>
#import "Redesigned/Kit/SGRTokens.h"

// SGRTokens.m's accent comes from SGRAccent.x, which this does not compile.
UIColor *SGRAccentColor(void) { return nil; }

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

static UIFont *uncached(UIFontTextStyle style, UIFontWeight weight, UIContentSizeCategory largest) {
    UIContentSizeCategory current = UIApplication.sharedApplication.preferredContentSizeCategory;
    if (largest && UIContentSizeCategoryCompareToCategory(current, largest) == NSOrderedDescending) current = largest;
    UITraitCollection *traits = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:current];
    return [UIFont systemFontOfSize:[UIFont preferredFontForTextStyle:style compatibleWithTraitCollection:traits].pointSize weight:weight];
}

int main(void) {
    @autoreleasepool {
        printf("current category: %s\n", UIApplication.sharedApplication.preferredContentSizeCategory.UTF8String ?: "(none)");
        UIFont *title = SGRFont(UIFontTextStyleTitle2, UIFontWeightBold, UIContentSizeCategoryLarge);
        CHECK(title == SGRFont(UIFontTextStyleTitle2, UIFontWeightBold, UIContentSizeCategoryLarge));
        CHECK([title isEqual:uncached(UIFontTextStyleTitle2, UIFontWeightBold, UIContentSizeCategoryLarge)]);

        // Mac Catalyst scales no text style by category, so only the style and the weight can be told apart here; the
        // cap and the live category are in the key by construction (SGRTokens.m).
        UIFont *body = SGRFont(UIFontTextStyleBody, UIFontWeightBold, UIContentSizeCategoryLarge);
        UIFont *regular = SGRFont(UIFontTextStyleTitle2, UIFontWeightRegular, UIContentSizeCategoryLarge);
        UIFont *capped = SGRFont(UIFontTextStyleTitle2, UIFontWeightBold, UIContentSizeCategoryExtraSmall);
        CHECK(![body isEqual:title] && ![regular isEqual:title]);
        CHECK(body == SGRFont(UIFontTextStyleBody, UIFontWeightBold, UIContentSizeCategoryLarge));
        CHECK([body isEqual:uncached(UIFontTextStyleBody, UIFontWeightBold, UIContentSizeCategoryLarge)]);
        CHECK([regular isEqual:uncached(UIFontTextStyleTitle2, UIFontWeightRegular, UIContentSizeCategoryLarge)]);
        CHECK([capped isEqual:uncached(UIFontTextStyleTitle2, UIFontWeightBold, UIContentSizeCategoryExtraSmall)]);
        printf("title %.1f, body %.1f, capped %.1f\n", title.pointSize, body.pointSize, capped.pointSize);

        // Upright iPhones have the Music app's square, 68pt in from each side.
        for (NSNumber *phone in @[@320, @375, @390, @393, @402, @420, @430, @440]) {
            CHECK(SGRSquareCoverSide(phone.doubleValue) == phone.doubleValue - 136 && SGRSquareCoverTop(phone.doubleValue) == 114);
        }
        // An iPad's page, upright and on its side, 744pt of it the least there is. The square starts 68pt down with the
        // title 24pt under it (AlbumHeader.x); 200pt more is the name, two lines and Play, over 130pt of tab and playing bars.
        for (NSNumber *pad in @[@744, @820, @834, @1024, @1133, @1194, @1376]) {
            CGFloat side = SGRSquareCoverSide(pad.doubleValue);
            CHECK(side == 304 && SGRSquareCoverTop(pad.doubleValue) == 68 && 68 + side + 24 + 200 + 130 <= 744);
        }
        // A drawn cover across the page keeps the room it had (PlaylistLiked.x): 215pt at 402, 260 at most.
        CHECK(215 + SGRSpotifyCoverSide(440) - SGRSpotifyCoverSide(402) == 253);
        CHECK(215 + SGRSpotifyCoverSide(834) - SGRSpotifyCoverSide(402) == 260);
        puts("tokens: ok");
    }
    return 0;
}
