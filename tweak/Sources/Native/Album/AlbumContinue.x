// An album left part way (Shared/Player/SGAlbumPlaces.h): as its page opens, a notice offers to go on with it. Spotify's
// own header is left alone.
#import "Core/SGCore.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SGAlbumPlaces.h"

@interface SGAlbumQueuePage : NSObject
+ (NSString *)albumURI:(id)controller;
@end

static NSString *albumOf(UIView *page) {
    for (UIResponder *r = page.nextResponder; r; r = r.nextResponder) {
        NSString *uri = [r isKindOfClass:UIViewController.class] ? [SGAlbumQueuePage albumURI:r] : nil;
        if (uri) return uri;
    }
    return nil;
}

static char kOfferedKey;

// Takes the notice away when its album plays by the listener's own Play.
@interface SGAlbumContinueOffer : NSObject <SGPlayerStateObserver>
@property (nonatomic, copy) NSString *album;
@end
@implementation SGAlbumContinueOffer
- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (!_album || ![SGURIString(state.contextURI) isEqualToString:_album]) return;
    _album = nil;
    [SGAlbumQueueNotice hideTitled:SGL(@"Continue this album")];
}
@end
static SGAlbumContinueOffer *sOffer;

%hook _TtC28CreativeWorkPlatform_PageKit24CreativeWorkTemplateView
- (void)didMoveToWindow {
    %orig;
    UIView *page = (UIView *)self;
    if (!page.window) {
        if ([objc_getAssociatedObject(page, &kOfferedKey) boolValue]) [SGAlbumQueueNotice hideTitled:SGL(@"Continue this album")];
        return;
    }
    if (objc_getAssociatedObject(page, &kOfferedKey)) return;   // back from a page over it
    objc_setAssociatedObject(page, &kOfferedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakPage = page;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *page = weakPage;
        SGPlace *place = page.window && !SGOffersGoBack() && !SGAlbumQueueNotice.showsWork ? SGAlbumPlace(albumOf(page)) : nil;
        if (!place) return;
        objc_setAssociatedObject(page, &kOfferedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        sOffer.album = place.context;
        [SGAlbumQueueNotice showTitle:SGL(@"Continue this album") detail:SGPlaceLine(place) spoken:SGPlaceSpoken(place) symbol:@"play.circle" action:^{
            SGContinueAlbum(place);
        }];
    });
}
%end

%ctor {
    if (!SGNativeUI()) return;
    %init;
    sOffer = [SGAlbumContinueOffer new];
    SGAddPlayerStateObserver(sOffer);
    SGRequireClasses(@[@"_TtC28CreativeWorkPlatform_PageKit24CreativeWorkTemplateView"]);
}
