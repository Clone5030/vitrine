#import <UIKit/UIKit.h>

typedef BOOL (*SGDeskBackingCueReader)(void);
void SGDeskDisplaySetBackingCueReader(SGDeskBackingCueReader reader);
UIViewController *SGDeskDisplaySettingsPage(void);
