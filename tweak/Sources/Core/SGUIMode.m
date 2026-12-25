#import <UIKit/UIKit.h>
#import "SGUIMode.h"
#import "SGLog.h"
#import "SGPrefs.h"

BOOL SGRedesignAvailable(void) {
    if (@available(iOS 26.0, *)) return YES;
    return NO;
}

static const NSTimeInterval kStarted = 15;
BOOL SGRedesignFellBack(void) {
    return SGFlag(SGKeyRedesignFellBack, NO) && !SGRedesignedUIStored();
}

// Below iOS 26 a launch with the redesign leaves a mark that the main queue takes off once it has run
// for a while, or as Spotify first leaves the front, which only a main thread that answers is told of. A
// launch that hung (the watchdog of #37) gets to neither, so the next one finds the mark and starts
// native. A launch in the background (a push, a background refresh, the Live Activity) is not the hang:
// iOS suspends it within seconds, before the 15 s are up, and may then end it to free memory, which on a
// phone with little of it (an iPhone 11) happened often enough that the redesign kept turning itself
// off. So the mark goes as soon as the launch turns out to be in the background, and whenever Spotify
// enters it. ponytail: a force quit from the switcher in the first 15 s, with Spotify still in front until
// then, counts as a hang; a hang later on is not caught.
static void markStart(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    // How far the launch with the mark got: "loaded", "launched" (didFinishLaunching, in front) or "active", so the
    // log of the next one tells a hang before the first frame from one later, or from a crash.
    [store setObject:@"loaded" forKey:SGKeyRedesignStarting];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kStarted * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [store removeObjectForKey:SGKeyRedesignStarting];
    });
    NSMutableArray *tokens = [NSMutableArray array];
    void (^started)(NSNotification *) = ^(NSNotification *note) {
        // No Spotify up to 9.2.10 has a scene manifest. With one, every launch is in the background here (iOS 27.0 simulator): keep
        // dropping the mark, and set it again at the first UISceneWillEnterForegroundNotification.
        if ([note.name isEqualToString:UIApplicationDidFinishLaunchingNotification]
            && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) {
            if ([store objectForKey:SGKeyRedesignStarting]) [store setObject:@"launched" forKey:SGKeyRedesignStarting];
            return;
        }
        if ([note.name isEqualToString:UIApplicationDidBecomeActiveNotification]) {
            if ([store objectForKey:SGKeyRedesignStarting]) [store setObject:@"active" forKey:SGKeyRedesignStarting];
            return;
        }
        for (id token in tokens) [NSNotificationCenter.defaultCenter removeObserver:token];
        [tokens removeAllObjects];
        [store removeObjectForKey:SGKeyRedesignStarting];
    };
    for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification, UIApplicationDidBecomeActiveNotification, UIApplicationWillResignActiveNotification,
                                      UIApplicationDidEnterBackgroundNotification]) {
        [tokens addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:started]];
    }
}

// iOS may prewarm Spotify: it makes the process, loads the libraries, and either goes on with the launch much later or ends
// the process, which is no hang (UIKit, "About the app launch sequence"). That page says no code of the app runs until
// then, but Firebase's +load finds ActivePrewarm=1 in the environment of such a launch, which Apple does not document. Such
// a launch gets its mark, and its 15 s, as the main run loop starts: UIApplicationMain runs it before it hands Spotify the
// launch, so only a hang before that, in a constructor or in main(), goes unseen, and only in a prewarmed launch.
// Without the variable the mark is made at once.
static void markStartOnceGoing(void) {
    if (![NSProcessInfo.processInfo.environment[@"ActivePrewarm"] isEqualToString:@"1"]) {
        markStart();
        return;
    }
    CFRunLoopObserverRef going = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopEntry, false, 0, ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
        markStart();
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), going, kCFRunLoopCommonModes);
    CFRelease(going);
}

static BOOL startsUntested(void) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    id reached = [store objectForKey:SGKeyRedesignStarting];
    if (reached) {
        [store removeObjectForKey:SGKeyRedesignStarting];
        SGSetEnabled(SGKeyRedesign, NO);
        SGSetEnabled(SGKeyRedesignUntested, NO);
        SGSetEnabled(SGKeyRedesignFellBack, YES);
        SGLog(@"ui: the last launch with the redesign on iOS %@ did not get going (it got as far as %@), so this one is native",
              NSProcessInfo.processInfo.operatingSystemVersionString, [reached isKindOfClass:NSString.class] ? reached : @"loaded");
        return NO;
    }
    markStartOnceGoing();
    return YES;
}

BOOL SGRedesignedUI(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        on = SGRedesignedUIStored() && (SGRedesignAvailable() || startsUntested());
        SGLog(@"ui: %@%@", on ? @"redesigned" : @"native", SGRedesignAvailable() ? @"" : on ? @" (untested below iOS 26)" : @" (the redesign needs iOS 26)");
    });
    return on;
}

BOOL SGNativeUI(void) {
    return !SGRedesignedUI();
}

BOOL SGRedesignedUIStored(void) {
    // The stored switch is left alone rather than turned off: a phone updated to iOS 26 gets the
    // redesign it was last asked for back. Below 26 it counts only with the warning accepted.
    return SGFlag(SGKeyRedesign, NO) && (SGRedesignAvailable() || SGFlag(SGKeyRedesignUntested, NO));
}
