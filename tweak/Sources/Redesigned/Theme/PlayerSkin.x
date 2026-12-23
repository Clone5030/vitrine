#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Player/Player.h"
#import "Shared/Gestures/Gestures.h"
#import "Shared/Player/PlayerState.h"
#import "PlayerSkin.h"
#import "SkinStyles.h"

static NSString *const kListIdentifier = @"scrolling_npv_collection_view_accessibility_identifier";
// The pages were laid out for an upright iPhone.
static const CGFloat kWidest = 500;
static char kSkinKey;

static SGRPlayerStyle sg_style;   // set once, at launch
static __weak SGRSkinView *sg_skin;

BOOL SGRPlayerSkinShowing(void) {
    return sg_skin.showing;
}

static UIView *spotifyControl(UIView *list, NSString *identifier) {
    static NSMutableDictionary<NSString *, NSMutableData *> *keys;   // a cache key each, SGRFindByIdentifier's
    if (!keys) keys = [NSMutableDictionary dictionary];
    NSMutableData *key = keys[identifier] ?: (keys[identifier] = [NSMutableData dataWithLength:1]);
    if ([identifier isEqualToString:@"now-playing-minimize-button"]) {
        return SGRFindByIdentifier(list, identifier, key.bytes) ?: spotifyControl(list, @"mobile-nowplaying-close-button");
    }
    return SGRFindByIdentifier(list, identifier, key.bytes);
}

// Sideways the player is a window of its own (Player/PlayerLandscape.x) with its own look, which no style changes. The list
// under it stays upright, so the style is still in place, its motion and clocks held, when the phone turns back.
static BOOL wanted(UIView *list) {
    NSString *playing = SGURIString(SGPlayerState().track.URI);
    CGSize size = list.bounds.size;
    // A narrow window on an iPad is upright too, and has none of an iPhone's proportions.
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone
        && ([playing hasPrefix:@"spotify:track:"] || [playing hasPrefix:@"spotify:local:"])
        && size.width > 0 && size.width < kWidest && size.width < size.height
        && !SGRPlayerLyricsOpen() && !SGRPlayerVideoShowing()
        && spotifyControl(list, @"QueueButtonNowPlaying");   // the AI DJ's player has none
}

static UIViewController *presentedOver(UIView *view) {
    Class container = NSClassFromString(@"_TtC23NowPlaying_ViewPageImpl26NowPlayingOverlayContainer");
    for (UIResponder *owner = view; owner; owner = owner.nextResponder) {
        if ([owner isKindOfClass:container]) return (UIViewController *)owner;
    }
    return nil;
}

// Spotify's own page of controls is still under a style. VoiceOver passes it by while the style shows; the cards below it
// stay in the list for it.
static void silence(SGRSkinView *skin) {
    for (UIView *view in skin.superview.subviews) {
        if (SGClassEndsWith(view.class, @"SupplementaryItemView") && view.accessibilityElementsHidden != skin.showing) view.accessibilityElementsHidden = skin.showing;
    }
}

static void show(SGRSkinView *skin, BOOL shown) {
    if (skin.showing == shown) return;
    BOOL animated = skin.window && !SGRPlayerIsTransitioning();
    if (shown) {
        if (skin.hidden) skin.alpha = animated ? 0 : 1;
        skin.hidden = NO;
    }
    skin.showing = shown;
    silence(skin);
    void (^change)(void) = ^{ skin.alpha = shown ? 1 : 0; };
    void (^done)(BOOL) = ^(BOOL finished) { if (!skin.showing) skin.hidden = YES; };
    if (animated) SGRAnimate(SGRMotionFade, change, done);
    else { change(); done(YES); }
    // What moves behind the player stops under it: the field, and the clip and the visualizer, which ask again when
    // this is posted (they already do for a window that covers them).
    SGRPlayerHoldField();
    [NSNotificationCenter.defaultCenter postNotificationName:SGRCoveringWindowDidChangeNotification object:nil];
    [presentedOver(skin) setNeedsStatusBarAppearanceUpdate];
    if (animated && !SGRCoveredByWindow(skin)) UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, nil);
}

void SGRPlayerSkinUpdate(void) {
    SGRSkinView *skin = sg_skin;
    if (!skin.superview) return;
    show(skin, wanted(skin.superview));
    if (skin.showing) [skin refresh];
}

UIAction *SGRPlayerSkinDeviceItem(void) {
    // The sideways player opens the same menu and has a button for it.
    if (!sg_skin.showing || SGRCoveredByWindow(sg_skin) || (sg_style != SGRPlayerStylePrint && sg_style != SGRPlayerStyleRecord)) return nil;
    return [UIAction actionWithTitle:SGL(@"Devices") image:[UIImage systemImageNamed:@"hifispeaker"] identifier:nil handler:^(UIAction *action) {
        [sg_skin fire:@"Components.ConnectButtonOutputSwitcher"];
    }];
}

static SGRSkinView *make(void) {
    switch (sg_style) {
        case SGRPlayerStylePrint: return [SGRSkinPrint new];
        case SGRPlayerStyleRecord: return [SGRSkinRecord new];
        case SGRPlayerStyleHandheld: return [SGRSkinHandheld new];
        case SGRPlayerStyleWater: return [SGRSkinWater new];
        case SGRPlayerStyleStandard: break;
    }
    return nil;
}

static void place(UIView *root) {
    static char kListKey;
    UIScrollView *list = (UIScrollView *)SGRFindByIdentifier(root, kListIdentifier, &kListKey);
    if (![list isKindOfClass:UIScrollView.class]) return;
    SGRSkinView *skin = objc_getAssociatedObject(list, &kSkinKey);
    if (!skin) {
        skin = make();
        skin.hidden = YES;
        __weak UIView *weakList = list;
        skin.spotify = ^UIView *(NSString *identifier) {
            UIView *strong = weakList;
            return strong ? spotifyControl(strong, identifier) : nil;
        };
        objc_setAssociatedObject(list, &kSkinKey, skin, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGLog(@"redesign player style: %@ made", skin.class);
    }
    sg_skin = skin;
    CGRect frame = {{0, -list.adjustedContentInset.top}, list.bounds.size};
    if (!CGRectEqualToRect(skin.frame, frame)) skin.frame = frame;
    if (skin.superview != list) [list addSubview:skin];
    else if (list.subviews.lastObject != skin) [list bringSubviewToFront:skin];
    SGGestureAttach(skin);   // the double tap is on the cover, which is under a style
    show(skin, wanted(list));
    silence(skin);
}

@interface SGRSkinWatcher : NSObject <SGPlayerStateObserver>
@end
@implementation SGRSkinWatcher
- (void)playerStateDidChange:(SPTPlayerState *)state { SGRPlayerSkinUpdate(); }
@end

%group SGRPlayerSkinHooks
%hook _TtC21NowPlaying_ScrollImpl23NPVScrollViewController
- (void)viewDidLayoutSubviews {
    %orig;
    place(((UIViewController *)self).view);
}
%end

// Saving a song changes the button and tells nobody the mod listens to.
%hook UIButton
- (void)setSelected:(BOOL)selected {
    %orig;
    SGRSkinView *skin = sg_skin;
    if (skin.showing && [self.accessibilityIdentifier isEqualToString:@"Components.UI.AddToButton"] && [self isDescendantOfView:skin.superview]) [skin likeChanged];
}
%end

%hook _TtC23NowPlaying_ViewPageImpl26NowPlayingOverlayContainer
// Spotify presents the player over the app, whose own controllers keep deciding the status bar without this.
- (BOOL)modalPresentationCapturesStatusBarAppearance {
    return YES;
}
- (UIStatusBarStyle)preferredStatusBarStyle {
    SGRSkinView *skin = sg_skin;
    // While the player is on its way the app shows behind the status bar.
    return skin.showing && skin.isLight && !SGRPlayerIsTransitioning() ? UIStatusBarStyleDarkContent : UIStatusBarStyleLightContent;
}
- (UIViewController *)childViewControllerForStatusBarStyle {
    return nil;
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    sg_style = SGInt(SGRKeyPlayerStyle, SGRPlayerStyleStandard);
    if (sg_style <= SGRPlayerStyleStandard || sg_style > SGRPlayerStyleWater) return;
    static SGRSkinWatcher *watcher;
    watcher = [SGRSkinWatcher new];
    SGAddPlayerStateObserver(watcher);
    void (^statusBar)(id) = ^(id owner) { [presentedOver(sg_skin) setNeedsStatusBarAppearanceUpdate]; };
    SGRObservePlayerTransition(watcher, statusBar, statusBar);
    %init(SGRPlayerSkinHooks);
    SGRequireClasses(@[@"_TtC21NowPlaying_ScrollImpl23NPVScrollViewController", @"_TtC23NowPlaying_ViewPageImpl26NowPlayingOverlayContainer"]);
}
