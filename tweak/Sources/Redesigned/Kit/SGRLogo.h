// The user's own logo for one artist or album, in place of the name in its page's header.
//
// Threading: main thread; the pick is scaled, cut out and written on the picker's queue, the file decoded on a global queue.
#import <UIKit/UIKit.h>

// `itemID` is the base-62 id of the artist's or the album's URI, checked by SGRPlainID. `done` gets nil without a logo, or
// with one that cannot be read.
BOOL SGRHasLogo(NSString *itemID);
void SGRLoadLogo(NSString *itemID, void (^done)(UIImage *logo));
// The menu of the name or the logo (SGRHeaderInfo's titleMenu): Choose logo and, with one chosen, White logo and Remove
// logo. `changed` runs after each, and not when a pick could not be read or written.
UIMenu *SGRLogoMenu(NSString *itemID, void (^changed)(void));
