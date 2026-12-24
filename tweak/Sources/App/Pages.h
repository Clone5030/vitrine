// The pages of Mod Settings that bring the layers together: what each look offers is its own
// (Shared/, Native/, Redesigned/), and which of it a page shows is decided here, from the stored
// Redesigned UI switch, so a page opened after flipping it shows what the restart will bring.
#import <UIKit/UIKit.h>

@class SGModRow;

#define SGLookTile 0x5E5CE6   // the tiles of the main page's Look group

// Redesigned UI, the one switch between the two looks.
void SGSetRedesignedUI(BOOL on);
// Below iOS 26: what turning the redesign on risks there, for the switch's alert and the tour.
NSString *SGRedesignUntestedWarning(void);

// Redesigned UI as a glowing switch with its ⓘ (RedesignHelp.h), offering to restart Spotify when flipped; below iOS 26 it
// warns first. It leads Mod Settings' main page.
SGModRow *SGRedesignedUIRow(void);
UIViewController *SGAppearancePage(void);   // the stored look's accent and AMOLED, the font and the app icon
UIViewController *SGPlayerSettingsPage(void);
UIViewController *SGDJSettingsPage(void);
UIViewController *SGLyricsSettingsPage(void);   // with Sing (Shared/Sing) on it
UIViewController *SGAPIKeysPage(void);          // every key the user brings, whatever uses it
UIViewController *SGNavbarPage(void);       // the tab editor of whichever look is stored
// Settings language: the language of the mod's settings pages (Core/SGLanguage.h), and the name of the one chosen.
UIViewController *SGLanguagePage(void);
NSString *SGLanguageSummary(void);
// Mod Settings' main page marks the pages a release added something to with a "New" capsule until they are
// opened. The list and the opened ones are kept per version; a fresh install starts with every page opened.
BOOL SGSettingsPageIsNew(NSString *title);
void SGSettingsPageOpened(NSString *title);
// Said once per launch, with whether this launch follows an update (App/Onboarding/Onboarding.x knows).
void SGSettingsNewVersionStarted(BOOL updated);
