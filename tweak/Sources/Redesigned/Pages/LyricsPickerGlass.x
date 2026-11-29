// Lyrics stickers' search is a raw UITextField with an 8pt rectangle and the
// categories are Encore ChipsKit pills. Dress only this picker.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"

static char kLyricsSearch, kLyricsCancel;

static void lyricsSearch(UIView *search) {
    SGRGlassPickerSearch(search, &kLyricsSearch, &kLyricsCancel);
}

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    Class field = SGRSwiftClass(@"Stickers_LyricsStickersPageImpl", @"LyricsStickerSearchElementUI");
    if (field) SGRPassView(field, ^(UIView *view) { lyricsSearch(view); });
    // The sticker picker is a separate child of the content picker; the
    // search and chips appear after the hosting navigation page has settled.
    SGRPassSwiftController(@"Stickers_LyricsStickersPageImpl", @"LyricsStickersViewController", ^(UIViewController *c) {
        UIView *root = c.viewIfLoaded;
        if (!root.window) return;
        SGRGlassChipsIn(root);
        static char kSearchRootKey;
        UIView *search = SGFindRemembered(root, &kSearchRootKey, ^BOOL(UIView *view) {
            return field && [view isKindOfClass:field];
        });
        if (search) lyricsSearch(search);
    });
    if (field) SGRPassView(UITextField.class, ^(UIView *v) {
        for (UIView *up = v.superview; up && ![up isKindOfClass:UIWindow.class]; up = up.superview) {
            if ([up isKindOfClass:field]) {
                lyricsSearch(up);
                return;
            }
        }
    });
    Class chips = SGRSwiftClass(@"Stickers_LyricsStickersPageImpl", @"FilterChipsView");
    if (chips) SGRPassView(chips, ^(UIView *view) {
        // The first layout happens before presentation. Do not wait for
        // didMoveToWindow or for the user to scroll the horizontal strip.
        SGRGlassChipsIn(view);
    });
    // Spotify creates and updates individual filters after FilterChipsView's
    // own layout. Dress every newly inserted chip immediately, including its
    // selected (green) pill, so SGRRepaint can follow later color changes.
    Class chip = NSClassFromString(@"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8ChipView");
    if (chip && chips) SGRPassView(chip, ^(UIView *view) {
        for (UIView *parent = view.superview; parent && ![parent isKindOfClass:UIWindow.class]; parent = parent.superview) {
            if ([parent isKindOfClass:chips]) {
                SGRGlassChipsIn(view);
                break;
            }
        }
    });
}
