// Harness for the Cast scan (Shared/Connect/CastScan.x), run in the simulator without an app: the scanner, the Cast
// context and the application under their own names, and the state the application is in set by hand.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static UIApplicationState sg_state;
static BOOL sg_context, sg_session;
static NSUInteger sg_scans, sg_asked;   // sg_asked: times the Cast context was asked for

@interface GCKCastDeviceDatabaseScanner : NSObject
- (void)scanDatabaseForOnlineDevices;
@end
@implementation GCKCastDeviceDatabaseScanner
- (void)scanDatabaseForOnlineDevices { sg_scans++; }
@end

@interface GCKSessionManager : NSObject @end
@implementation GCKSessionManager
- (id)currentSession { return sg_session ? self : nil; }
@end
@interface GCKCastContext : NSObject @end
@implementation GCKCastContext
+ (GCKCastContext *)sharedInstance {
    sg_asked++;
    static GCKCastContext *context;
    if (!context) context = [self new];
    return sg_context ? context : nil;   // the SDK's own is nil until it is set up
}
- (GCKSessionManager *)sessionManager {
    static GCKSessionManager *manager;
    return manager ?: (manager = [GCKSessionManager new]);
}
@end

@interface HarnessApplication : NSObject @end
@implementation HarnessApplication
- (UIApplicationState)applicationState { return sg_state; }
@end

int main(void) {
    @autoreleasepool {
        HarnessApplication *application = [HarnessApplication new];
        method_setImplementation(class_getClassMethod(UIApplication.class, @selector(sharedApplication)),
                                 imp_implementationWithBlock(^id(id me) { return application; }));
        GCKCastDeviceDatabaseScanner *scanner = [GCKCastDeviceDatabaseScanner new];
        struct { const char *name; UIApplicationState state; BOOL context, session, scans; } cases[] = {
            {"in front", UIApplicationStateActive, YES, NO, YES},
            {"in front, under a system sheet", UIApplicationStateInactive, YES, NO, YES},
            {"in the background", UIApplicationStateBackground, YES, NO, NO},
            {"in the background while casting", UIApplicationStateBackground, YES, YES, YES},
            {"in the background, no Cast context", UIApplicationStateBackground, NO, NO, NO},
            {"in front while casting", UIApplicationStateActive, YES, YES, YES},
            {"in front again", UIApplicationStateActive, YES, NO, YES},
        };
        int right = 0, count = sizeof(cases) / sizeof(cases[0]);
        for (int i = 0; i < count; i++) {
            sg_state = cases[i].state, sg_context = cases[i].context, sg_session = cases[i].session, sg_scans = sg_asked = 0;
            [scanner scanDatabaseForOnlineDevices];
            // The SDK is asked for a session only in the background.
            BOOL ok = sg_scans == cases[i].scans && sg_asked == (sg_state == UIApplicationStateBackground);
            right += ok;
            printf("%s: %s, Cast context %s -- %s\n", cases[i].name, sg_scans ? "scanned" : "left out", sg_asked ? "asked" : "not asked", ok ? "ok" : "WRONG");
        }
        printf("cast scan checks: %d of %d right -- %s\n", right, count, right == count ? "PASS" : "FAIL");
        return right != count;
    }
}
