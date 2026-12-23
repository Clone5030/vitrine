#import <Foundation/Foundation.h>
#define SGLog(...) ((void)0)
BOOL SGFlag(NSString *key, BOOL fallback);
NSString *SGString(NSString *key);
void SGPrefsChanged(void);
