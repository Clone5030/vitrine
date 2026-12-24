// Stands in for tweak/Sources/Core/SGCore.h in sim.m: the log goes to the app's own file.
#import <UIKit/UIKit.h>
void SGHarnessLog(NSString *text);
#define SGLog(fmt, ...) SGHarnessLog([NSString stringWithFormat:(fmt), ##__VA_ARGS__])
