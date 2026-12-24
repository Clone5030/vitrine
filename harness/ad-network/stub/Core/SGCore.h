// What AdNetwork.x takes from the tweak's core.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#define SGLog(...) ((void)[NSString stringWithFormat:__VA_ARGS__])
BOOL SGHidden(NSString *key);
void SGRequireClasses(NSArray<NSString *> *names);
