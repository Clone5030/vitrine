// Google's Cast SDK looks through the Cast devices it has found every two seconds and connects to those it wants to ask
// again (GCKCastDeviceDatabaseScanner's timer). In front that is each device every 16 s. In the background, with a song
// playing, it was each device every two seconds, a TLS connection on the main thread every time, and nobody sees the
// list there. So the scan is left out in the background, and the timer's next turn in front does it again; the devices
// found stay listed, also one that has gone since. With a live Cast session it is left alone; a saved one the SDK wants to
// resume while Spotify starts in the background may have to wait for the front. Spotify 9.2.10 did not start the SDK when
// this was tried.
// The timer is the scan's only caller and always on the main thread: the SDK raises when discovery is started off it.
// The context is nil until the SDK is set up, and the three getters read below check and raise nothing (9.1.90, 9.2.10).
#import "Core/SGCore.h"

@interface GCKSessionManager : NSObject
- (id)currentSession;
@end
@interface GCKCastContext : NSObject
+ (GCKCastContext *)sharedInstance;
- (GCKSessionManager *)sessionManager;
@end

%hook GCKCastDeviceDatabaseScanner
- (void)scanDatabaseForOnlineDevices {
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground &&
        ![[%c(GCKCastContext) sharedInstance] sessionManager].currentSession) return;
    %orig;
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"GCKCastDeviceDatabaseScanner", @"GCKCastContext"]);
}
