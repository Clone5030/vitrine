#import "SafariLinks.h"
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"

// SafariServices from iOS 26.2 on, declared here because older SDKs the mod is built with do not have it.
@interface NSObject (SGSafariExtensions)
+ (void)getStateOfExtensionWithIdentifier:(NSString *)identifier completionHandler:(void (^)(id state, NSError *error))completion;
+ (void)openExtensionsSettingsForIdentifiers:(NSArray<NSString *> *)identifiers completionHandler:(void (^)(NSError *error))completion;
@end

static NSString *extensionIdentifier(void) {
    static NSString *identifier;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = [NSBundle.mainBundle.builtInPlugInsURL URLByAppendingPathComponent:@"VitrineSafariLinks.appex"];
        identifier = [NSBundle bundleWithURL:url].bundleIdentifier;
    });
    return identifier;
}

BOOL SGSafariLinksInstalled(void) {
    return extensionIdentifier() != nil;
}

static NSNumber *sOn;   // main thread only

static void askSafari(void) {
    if (@available(iOS 26.2, *)) {
        [NSClassFromString(@"SFSafariExtensionManager") getStateOfExtensionWithIdentifier:extensionIdentifier() completionHandler:^(id state, NSError *error) {
            if (error) SGLog(@"safari links: no state from Safari: %@ %ld", error.domain, (long)error.code);
            NSNumber *on = state ? [state valueForKey:@"enabled"] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ sOn = on; });
        }];
    }
}

NSString *SGSafariLinksSummary(void) {
    // Safari is asked once as settings open and once each time the app comes back, which is where a change is made.
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        askSafari();
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) { askSafari(); }];
    });
    return sOn ? (sOn.boolValue ? @"On" : @"Off") : nil;
}

static void openSettings(void) {
    if (@available(iOS 26.2, *)) {
        [NSClassFromString(@"SFSafariSettings") openExtensionsSettingsForIdentifiers:@[extensionIdentifier()] completionHandler:^(NSError *error) {
            if (error) SGLog(@"safari links: Settings did not open: %@ %ld", error.domain, (long)error.code);
        }];
    }
}

UIViewController *SGSafariLinksPage(void) {
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];
    if (@available(iOS 26.2, *)) {
        [sections addObject:SGSection(nil, @[
            SGStatActionRow(@"Open Settings", nil, ^NSString *{ return SGSafariLinksSummary() ?: @""; }, ^{ openSettings(); }),
        ])];
    }
    return [[SGModPage alloc] initWithTitle:@"Safari links"
                                      intro:@"Opens Spotify links you tap in Safari here instead of on the web page.\n\n1. In the Settings app, open Safari (under Apps on iOS 18 and later), then Extensions, then Vitrine.\n2. Turn on Allow Extension.\n3. Under Permissions, set open.spotify.com to Allow.\n\nSafari asks before it opens Spotify. Tap Cancel to stay on the web page."
                                   sections:sections
                                     footer:nil];
}
