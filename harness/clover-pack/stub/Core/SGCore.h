#import <Foundation/Foundation.h>
void SGTestLog(NSString *line);
#define SGLog(...) SGTestLog([NSString stringWithFormat:__VA_ARGS__])
BOOL SGFlag(NSString *key, BOOL fallback);
NSString *SGString(NSString *key);
void SGPrefsChanged(void);
