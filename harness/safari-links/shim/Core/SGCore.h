// What Links.x takes from SGCore.h and UIKit, on the Mac.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
void SGLog(NSString *format, ...);
void SGRequireClasses(NSArray<NSString *> *names);
@protocol UIApplicationDelegate
@end
@interface UIResponder : NSObject
@end
@interface UIOpenURLContext : NSObject
@end
