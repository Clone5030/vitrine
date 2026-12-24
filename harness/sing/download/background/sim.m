// The same download with iOS doing its part: SGModelBackground.x as the tweak builds it, on an app delegate with the name of
// Spotify's and no method of its own for background sessions, as in 9.1.90, or with one (OWN), as in 9.2.10. Launched with `leave <repo> <how much>`, it starts both models
// and ends by _exit partway. iOS then starts it in the background once both are in. What happens goes to
// Documents/log.txt, which sim.sh reads.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "store.h"

static void note(NSString *text) {
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/log.txt"];
    FILE *file = fopen(path.fileSystemRepresentation, "a");
    fprintf(file, "%.1f %d %s\n", CFAbsoluteTimeGetCurrent(), getpid(), text.UTF8String);
    fclose(file);
}

void SGHarnessLog(NSString *text) { note(text); }
BOOL SGIsLiveContainer(void) { return NO; }

@interface _TtC24MusicApp_ContainerWiring18SpotifyAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation _TtC24MusicApp_ContainerWiring18SpotifyAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSArray *arguments = NSProcessInfo.processInfo.arguments;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    note([NSString stringWithFormat:@"launched %@", application.applicationState == UIApplicationStateBackground ? @"in the background" : @"on screen"]);
    if (arguments.count > 2) [defaults setObject:arguments[2] forKey:@"harness.repo"];
    sg_repo = [defaults stringForKey:@"harness.repo"];
    SGModelRegister(@"Background", store);
    if (arguments.count > 3 && [arguments[1] isEqualToString:@"leave"]) {
        double until = [arguments[3] doubleValue];
        store().chosen = 2;
        [[NSNotificationCenter defaultCenter] addObserverForName:@"harness" object:nil queue:nil usingBlock:^(NSNotification *change) {
            if (store().progress < until) return;
            note([NSString stringWithFormat:@"left at %.0f%%", store().progress * 100]);
            _exit(0);
        }];
        [store() downloadOverCellular];
    }
    // As UIKit asks it: whose events are not a store's reach the end of the chain, and are answered.
    [(id<UIApplicationDelegate>)self application:application handleEventsForBackgroundURLSession:@"com.spotify.other" completionHandler:^{ note(@"another session's events are answered"); }];
    return YES;
}
#ifdef OWN
- (void)application:(UIApplication *)application handleEventsForBackgroundURLSession:(NSString *)identifier completionHandler:(void (^)(void))done {
    note([NSString stringWithFormat:@"the app's own method gets %@", identifier]);
    done();
}
#endif
@end

// UIKit ends an app built with this SDK that has no scene.
@interface Scene : UIResponder <UIWindowSceneDelegate>
@end
@implementation Scene
@end

@interface NSObject (Done)
- (void)setEventsDone:(void (^)(void))done;
@end

// iOS's completion handler, seen as the store runs it.
static void (*sg_setDone)(id, SEL, void (^)(void));
static void setDone(id self, SEL _cmd, void (^done)(void)) {
    sg_setDone(self, _cmd, !done ? nil : ^{
        note([NSString stringWithFormat:@"told iOS it is done: one %@, two %@, %@", exists(@"one/weights/big") ? @"in" : @"missing",
              exists(@"two/big") ? @"in" : @"missing", store().downloading ? @"downloading" : @"nothing running"]);
        done();
    });
}

int main(int argc, char **argv) {
    @autoreleasepool {
        Method method = class_getInstanceMethod(objc_getClass("SGModelSession"), @selector(setEventsDone:));
        sg_setDone = (void *)method_setImplementation(method, (IMP)setDone);
        return UIApplicationMain(argc, argv, nil, @"_TtC24MusicApp_ContainerWiring18SpotifyAppDelegate");
    }
}
