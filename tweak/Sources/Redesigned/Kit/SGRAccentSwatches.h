// The redesign's accent color as a row of color circles on the Appearance page: the presets, a few more
// colors that read on black, and a rainbow circle that opens the color picker.
#import "Settings/SGModPage.h"

SGModRow *SGRAccentRow(void);

// What a glass color's key holds besides a color (0xRRGGBB): the system's own glass, and the accent whatever it is.
enum { SGRGlassColorNone = -1, SGRGlassColorAccent = -2 };
// The same circles for a pane of glass: None, the accent color, four colors and a custom one, stored under `key`, the
// custom one put aside under `asideKey`. `changed` runs once a pick is stored.
SGModRow *SGRGlassColorRow(NSString *title, NSString *key, NSString *asideKey, void (^changed)(void));
