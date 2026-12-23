// Closes "DJ is not available in your country" while Vitrine DJ is on. Spotify shows it at each start of its DJ whose
// playlist its server refuses (DJMRegionUnavailableDialogEffectHandler, pure Swift), and here a set plays all the same.
#import "Core/SGCore.h"
#import "Shared/Navigation/StockTabs.h"
#import "VitrineDJ.h"

@interface SPTEncorePopUpPresenter : NSObject
- (void)dismissPopupWithAnimate:(BOOL)animate clearQueue:(BOOL)clearQueue completion:(id)completion;
@end

// The region dialog's title as Spotify words it, in English and in the app's language. Read once, at the first pop-up.
static NSSet<NSString *> *regionTitles(void) {
    static NSSet<NSString *> *titles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *keys = SGSpotifyStrings(@"KEYS");
        NSDictionary *files = SGSpotifyStrings(@"INDEX");
        NSUInteger at = [keys isKindOfClass:NSArray.class] ? [keys indexOfObject:@"SPTEndless_DJMusicImpl:sDJMRegionUnavailableDialogTitle"] : NSNotFound;
        NSMutableSet<NSString *> *found = [NSMutableSet set];
        for (NSString *language in [NSSet setWithArray:[NSBundle.mainBundle.preferredLocalizations arrayByAddingObject:@"en"]]) {
            if (at == NSNotFound) break;
            NSString *file = [files isKindOfClass:NSDictionary.class] && [files[language] isKindOfClass:NSString.class] ? files[language] : language;
            NSArray *values = SGSpotifyStrings(file);
            id value = [values isKindOfClass:NSArray.class] && at < values.count ? values[at] : nil;
            if ([value isKindOfClass:NSString.class]) [found addObject:value];
        }
        SGLog(@"vitrine dj: the region dialog's titles in Spotify's strings: %@", found.count ? [found.allObjects componentsJoinedByString:@" | "] : @"none, so it stays");
        titles = found;
    });
    return titles;
}

// The dialog comes in a window of its own, with no SPTEncorePopUpPresenter call to catch, and its title is set only
// by its first layout.
%hook PopUpContainer
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *container = (UIViewController *)self;
    if (container.view.window.hidden) return;
    static char kTitleKey;
    NSString *title = ((UILabel *)SGFindIdentifier(container.view, @"PopUp.Dialog.Title-internal", &kTitleKey)).text;
    if (!title || ![regionTitles() containsObject:title]) return;
    container.view.window.hidden = YES;
    id presenter = [(id)%c(SPTEncorePopUpPresenter) valueForKey:@"shared"];
    [presenter dismissPopupWithAnimate:NO clearQueue:NO completion:nil];
    SGLog(@"vitrine dj: closed \"%@\"", title);
}
%end

%ctor {
    if (!SGVitrineDJOn()) return;
    // Without these the dialog stays: hidden and not dismissed, it would hold back the next one.
    Class presenter = objc_getClass("SPTEncorePopUpPresenter");
    if (![presenter respondsToSelector:NSSelectorFromString(@"shared")] || ![presenter instancesRespondToSelector:@selector(dismissPopupWithAnimate:clearQueue:completion:)]) {
        SGLog(@"vitrine dj: Spotify's pop-up presenter is another one, so its region dialog stays");
        return;
    }
    %init(PopUpContainer = objc_getClass("_TtC29EncoreConsumerMobile_Wrappers25PopUpPresentableContainer"));
    SGRequireClasses(@[@"_TtC29EncoreConsumerMobile_Wrappers25PopUpPresentableContainer"]);
}
