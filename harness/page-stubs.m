// What the album, artist, library and playlist harnesses all leave out of the tweak.
#import <UIKit/UIKit.h>

// SGRBridges.x: no window of the mod's covers the harness's.
#import "Redesigned/Kit/SGRBridges.h"
NSNotificationName const SGRCoveringWindowDidChangeNotification = @"SGRCoveringWindowDidChange";
BOOL SGRCoveredByWindow(UIView *view) { return NO; }

// SGRRepaint.x.
#import "Redesigned/Kit/SGRRepaint.h"
void SGRSetSheetPaintRoot(UIView *root) {}

// Settings/SGPage.m: the action row only asks whether a page is one of the mod's, and none here is.
#import "Settings/SGPage.h"
@implementation SGPage
@end

// Kit/SGRPlainCheck.x: Plain checkmark is off, as it is by default.
BOOL SGRPlainCheckOn(void) { return NO; }
void SGRBounceCheck(UIImageView *check) {}
