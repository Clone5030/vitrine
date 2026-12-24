// The user's own logo for one artist or album, in place of the name in its page's header.
//
// Threading: main thread; the pick is read, cut out and written off it, and the logo is drawn off it.
#import <UIKit/UIKit.h>
#import "SGRLogoPicture.h"
@class SGRHeaderInfo;

// `itemID` is the base-62 id of the artist's or the album's URI, checked by SGRPlainID. `done` gets nil without a logo, or
// with one that cannot be read.
BOOL SGRHasLogo(NSString *itemID);
void SGRLoadLogo(NSString *itemID, void (^done)(SGRLogo *logo));
// Puts a logo in the header in place of the name, at its size and place, and plays a moving one. nil: the name.
// Nothing while the editor draws in that header.
void SGRShowLogo(SGRHeaderInfo *info, SGRLogo *logo);
// The same for the editor itself.
void SGRDrawLogo(SGRHeaderInfo *info, SGRLogo *logo);
// The menu of the name or the logo (SGRHeaderInfo's titleMenu): choose a logo from Photos or from Files and, with one
// chosen, Edit logo and Remove logo. A pick opens the editor (SGRLogoEditor.h), which draws in `info` as it goes.
// `changed` runs when `info` has to show the stored logo again: after a removal, and after the editor, whichever way it
// was closed. nil while the editor is open.
UIMenu *SGRLogoMenu(NSString *itemID, SGRHeaderInfo *info, void (^changed)(void));
