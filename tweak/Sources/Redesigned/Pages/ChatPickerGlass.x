// The chat's Add content sheet builds its SearchQueryElementUI apart from its
// filter chips. Both must be dressed after Spotify lays out each element.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"

static char kEntityField, kEntityCancel;

static void entitySearch(UIView *search) {
    SGRGlassPickerSearch(search, &kEntityField, &kEntityCancel);
}

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    Class search = SGRSwiftClass(@"Campfire_ChatEntityPickerPageImpl", @"SearchQueryElementUI");
    if (search) SGRPassView(search, ^(UIView *view) { entitySearch(view); });
    // The search element frequently changes its field without relaying out
    // itself. Follow UITextField's own layout, scoped to this exact picker.
    if (search) SGRPassView(UITextField.class, ^(UIView *v) {
        for (UIView *up = v.superview; up && ![up isKindOfClass:UIWindow.class]; up = up.superview) {
            if ([up isKindOfClass:search]) {
                entitySearch(up);
                return;
            }
        }
    });
    SGRPassSwiftController(@"Campfire_ChatEntityPickerPageImpl", @"ChatEntityPickerViewController", ^(UIViewController *c) {
        if (c.viewIfLoaded.window) {
            SGRGlassChipsIn(c.viewIfLoaded);
            static char kSearchRootKey;
            UIView *searchRoot = SGFindRemembered(c.viewIfLoaded, &kSearchRootKey, ^BOOL(UIView *view) {
                return search && [view isKindOfClass:search];
            });
            if (searchRoot) entitySearch(searchRoot);
        }
    });
}
