// Lets the downloads of SGModelStore.m go on while Spotify is suspended or closed: iOS runs their requests and, as they are
// done, starts Spotify in the background and tells the app's delegate, which is where a store picks its download up again.
// Spotify's delegate has that method in 9.2.10 and not in 9.1.90, where Google's libraries may still add one, so the events
// of any other session go on to whatever was there.
//
// Under LiveContainer the app iOS would start is LiveContainer, without Spotify in it, so the downloads stay the app's own.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/Haptics/Haptics.h"
#import "SGModelStore.h"

static void (*sg_orig)(id, SEL, UIApplication *, NSString *, void (^)(void));

static void handleEvents(id self, SEL _cmd, UIApplication *application, NSString *identifier, void (^done)(void)) {
    if (SGModelBackgroundEvents(identifier, done)) return;
    if (sg_orig) sg_orig(self, _cmd, application, identifier, done);
    else done();
}

%ctor {
    // Once Spotify is on screen. Started by iOS for a session, it picks the download up in handleEvents, which has to
    // come before the session is made: that session's end is told once.
    __block id active = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        [NSNotificationCenter.defaultCenter removeObserver:active];
        active = nil;
        SGModelCarryOn();
    }];
    Class delegate = objc_getClass("_TtC24MusicApp_ContainerWiring18SpotifyAppDelegate");
    if (!delegate || SGIsLiveContainer()) {
        SGLog(@"model downloads: they stop with the app (%@)", delegate ? @"LiveContainer" : @"no app delegate found");
        return;
    }
    SEL selector = @selector(application:handleEventsForBackgroundURLSession:completionHandler:);
    Method method = class_getInstanceMethod(delegate, selector);
    if (method) sg_orig = (void *)method_setImplementation(method, (IMP)handleEvents);
    else class_addMethod(delegate, selector, (IMP)handleEvents, "v@:@@@?");
    SGModelInBackground = YES;
}
