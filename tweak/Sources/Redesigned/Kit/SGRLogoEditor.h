// The sheet that sets how a logo looks: its trim, color, size and place. The page's own header behind it shows every
// change as it is made; nothing is stored here.
//
// Threading: main thread only.
#import <UIKit/UIKit.h>
#import "SGRLogoPicture.h"
@class SGRHeaderInfo;

// Presented once whatever menu it was picked from has gone: a sheet that leaves the header in sight on an iPhone, a
// popover from the name on an iPad and on a phone on its side. `files` nil shows a wait until SGRLogoEditorTake brings
// them. `closed` runs once, with the look and whether to keep it.
UIViewController *SGRPresentLogoEditor(SGRHeaderInfo *info, SGRLogoFiles *files, SGRLogoLook look, void (^closed)(SGRLogoLook look, BOOL keep));
// The files a waiting editor is for, or nil and what to tell the user: the editor then closes and nothing is kept.
void SGRLogoEditorTake(UIViewController *editor, SGRLogoFiles *files, NSString *fault);
