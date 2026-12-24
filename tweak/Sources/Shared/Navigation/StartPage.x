// Opening the start page: a tap on its tab as soon as the bar has it, the same tap a finger makes. That comes in the
// layout pass before the bar is first drawn, or right after it. A tab the user added opens a link, so it waits for
// Spotify's link dispatcher as well.
#import "Core/SGCore.h"
#import "BarTabs.h"
#import "StartPage.h"
#import "TabItems.h"

// The bar fills up over a few passes. A tab that is not on it this long after the first of them was hidden or removed,
// and Spotify stays on Home.
static const CFTimeInterval kWait = 5;

BOOL SGStartPagePending;
void (^SGStartPageOpened)(void);
static CFTimeInterval sg_firstPlaced;
static BOOL sg_linksReady;

static void openTab(void) {
    if (!SGStartPagePending) return;
    if (SGBarTabOpen) {
        NSString *ident = SGString(SGKeyStartPage);
        if (!sg_linksReady && ![ident hasPrefix:@"tab:"]) return;
        SGStartPagePending = NO;
        [UIView performWithoutAnimation:^{
            if (SGBarTabOpen(ident)) SGLog(@"start page: opened on the system's bar");
            else SGStartPagePending = YES;
        }];
        return;
    }
    UIView *item = SGBarTab(SGString(SGKeyStartPage));
    if (!item || item.hidden) return;
    if ([item isKindOfClass:UIControl.class] && !sg_linksReady) return;
    SGStartPagePending = NO;
    if (isActive(item)) return;
    SGLog(@"start page: opening %@", labelIn(item).text);
    [UIView performWithoutAnimation:^{
        // An item whose tap is not wired up yet is tried again on the bar's next pass.
        if (!forwardTap(item)) SGStartPagePending = YES;
        else if (SGStartPageOpened) SGStartPageOpened();
    }];
}

void SGStartPageTabsPlaced(void) {
    if (!SGStartPagePending) return;
    if (!sg_firstPlaced) sg_firstPlaced = CACurrentMediaTime();
    if (CACurrentMediaTime() - sg_firstPlaced > kWait) {
        SGStartPagePending = NO;
        SGLog(@"start page: the tab is not on the bar, staying on Home");
        return;
    }
    // Out of the layout pass this is called from: the tap changes the page under it.
    dispatch_async(dispatch_get_main_queue(), ^{ openTab(); });
}

static void giveUp(void) {
    if (!SGStartPagePending) return;
    SGStartPagePending = NO;
    SGLog(@"start page: this launch has a page of its own, or the user went first");
}

%hook _TtC24MusicApp_ContainerWiring20SpotifySceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    if (options.URLContexts.count || options.userActivities.count || options.notificationResponse
        || options.shortcutItem || options.handoffUserActivityType) giveUp();
    %orig;
}

// The same arriving after the scene connected and before the start page opened.
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    giveUp();
    %orig;
}

- (void)scene:(UIScene *)scene continueUserActivity:(NSUserActivity *)activity {
    giveUp();
    %orig;
}

- (void)windowScene:(UIWindowScene *)scene performActionForShortcutItem:(UIApplicationShortcutItem *)item completionHandler:(void (^)(BOOL))done {
    giveUp();
    %orig;
}
%end

// A notification tapped after the scene connected.
%hook _TtC24MusicApp_ContainerWiring18SpotifyAppDelegate
- (void)userNotificationCenter:(id)center didReceiveNotificationResponse:(id)response withCompletionHandler:(void (^)(void))done {
    giveUp();
    %orig;
}
%end

// Who has touched the screen once the bar is up is using Home, and would lose the page under the finger.
%hook UIApplication
- (void)sendEvent:(UIEvent *)event {
    if (SGStartPagePending && sg_firstPlaced) {
        for (UITouch *touch in event.allTouches) if (touch.phase == UITouchPhaseBegan) giveUp();
    }
    %orig;
}
%end

%hook SPTLinkDispatcherImplementation
- (void)setMainUILoaded:(BOOL)loaded {
    %orig;
    sg_linksReady = loaded;
    if (loaded && SGStartPagePending) dispatch_async(dispatch_get_main_queue(), ^{ openTab(); });
}
%end

%ctor {
    NSString *tab = SGString(SGKeyStartPage);
    if (!tab || [tab isEqualToString:@"tab:home"]) return;
    SGStartPagePending = YES;
    %init;
    SGRequireClasses(@[
        @"_TtC24MusicApp_ContainerWiring20SpotifySceneDelegate",
        @"_TtC24MusicApp_ContainerWiring18SpotifyAppDelegate",
        @"SPTLinkDispatcherImplementation",
    ]);
}
