// The redesign's accent color in place of Spotify's green (SGRAccent.x), chosen apart from the native
// look's and stored under its own key; unset is #37F200, negative keeps Spotify's own green.
#import <UIKit/UIKit.h>

#define SGRKeyAccent @"spotifyglass.redesign.accent"   // 0xRRGGBB
// The last color picked, kept while a preset is in place so Custom brings it back.
#define SGRKeyAccentCustom @"spotifyglass.redesign.accent.custom"
// The redesign's own green until another is picked; Spotify's is a pick of its own, stored as -1.
#define SGRDefaultAccent 0x37F200

UIColor *SGRAccentColor(void);   // nil while Spotify's own green is kept
NSInteger SGRAccentRGB(void);    // the color in effect, 0xRRGGBB, Spotify's green included
// Black or white, whichever reads on `accent`: the redesign's green is bright, and white text on it is lost.
UIColor *SGRInkOnAccent(UIColor *accent);

// Tabs in the accent (Redesigned/Navbar/TabBarLegacy.x): every tab's icon and name on the capsule tab bar below iOS 26
// in the accent, Create's plus and the minimized bar's circles too, the open one told by its filled icon as in white;
// white, as the bar had it, until switched on. Applies as the bar lays out again.
#define SGRKeyTabAccent @"spotifyglass.redesign.tabbar.accent"

// What a UIColor made from these components comes out as: one of Spotify's greens turns into the accent while it is
// swapped. NO, and the components untouched, for any other color.
BOOL SGRAccentSwap(CGFloat *r, CGFloat *g, CGFloat *b);

// Save button (SGRPlainCheck.x): what adds a song, an album or a playlist, and says that it is saved. Spotify's circled
// plus and tick, a plus and a checkmark without circles, or a star, outlined and then filled; the saved one in the accent.
// Read at launch. The key was a switch, Plain checkmark, whose stored on and off read as the first two looks.
#define SGRKeySaveLook @"spotifyglass.redesign.plainCheck"
typedef NS_ENUM(NSInteger, SGRSaveLook) { SGRSaveLookCircle, SGRSaveLookPlain, SGRSaveLookStar };
SGRSaveLook SGRSaveLookPicked(void);       // as stored now (SGRAppearanceSettings.m)
BOOL SGRPlainCheckOn(void);                // since launch, a look without Spotify's circles: Plain or Star
NSString *SGRSaveSymbol(BOOL saved);       // without a circle: the star's in its look, else plus and checkmark
void SGRBounceCheck(UIImageView *check);   // a song or album just saved; nothing with Reduce Motion
// An Add button put on a glass circle, or taken off it: there its plus is drawn without Spotify's circle in every look.
void SGRPlainCheckOnGlass(UIButton *button, BOOL on);
// A saved song's checkmark or star, a template image: Follow the cover (Player/PlayerCoverAccent.x) sets its tint.
#define SGRPlainCheckIdentifier @"spotifyglass.plainCheck"

@class SGModRow;
NSArray<SGModRow *> *SGRAppearanceRows(void);   // the accent color, for the Appearance page
