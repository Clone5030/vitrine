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

// Kit/SGRPlainCheck.x: Save button is Circle, as it is by default. HARNESS_SAVE=plain or star is another look.
static NSString *saveLook(void) { return NSProcessInfo.processInfo.environment[@"HARNESS_SAVE"]; }
BOOL SGRPlainCheckOn(void) { return saveLook() != nil; }
NSString *SGRSaveSymbol(BOOL saved) {
    if ([saveLook() isEqualToString:@"star"]) return saved ? @"star.fill" : @"star";
    return saved ? @"checkmark" : @"plus";
}
void SGRBounceCheck(UIImageView *check) {}
