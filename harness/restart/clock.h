// The clock of the files under test is main.m's.
#undef CFAbsoluteTimeGetCurrent
#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif
CFAbsoluteTime SGHarnessNow(void);
#define CFAbsoluteTimeGetCurrent SGHarnessNow
