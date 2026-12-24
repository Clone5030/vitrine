// EpisodeOffer.x beside the notice of a stray tap: which of the two is up, and that the way back to the timer is never
// lost to the other. The notice is stood in for by the rules in AlbumQueue.h: one at a time, the last one shown.
#import "Core/SGCore.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "EpisodeStep.h"
#import "SGAlbumPlaces.h"
#import "SGFollowing.h"
#import <UIKit/UIKit.h>

static int failed, checks;
static void check(BOOL holds, NSString *what) {
    checks++;
    if (!holds) failed++, printf("FAILED: %s\n", what.UTF8String);
}

static NSString *sTitle, *sLabel;   // nil while no notice is up
static void (^sAction)(void);
static NSMutableArray<void (^)(NSString *)> *sWhenLeft;

@implementation SGAlbumQueueNotice
+ (void)showTitle:(NSString *)title detail:(NSString *)detail label:(NSString *)label symbol:(NSString *)symbol action:(void (^)(void))action {
    sTitle = title;
    sLabel = label;
    sAction = action;
}
+ (BOOL)whenOfferLeaves:(void (^)(NSString *))block {
    if (!sAction) return NO;
    [sWhenLeft addObject:block];
    return YES;
}
@end
static void other(NSString *title, BOOL offers) { [SGAlbumQueueNotice showTitle:title detail:nil label:nil symbol:nil action:offers ? ^{} : nil]; }
static void leaves(void) {
    NSString *title = sTitle;
    NSArray *blocks = sWhenLeft;
    sWhenLeft = [NSMutableArray array];
    sTitle = nil;
    sAction = nil;
    for (void (^block)(NSString *) in blocks) block(title);
}

@implementation SPTPlayerTrack { @public id _uri; }
- (id)URI { return _uri; }
@end
@implementation SPTPlayerOptions
@end
@implementation SPTPlayerState { @public SPTPlayerTrack *_playing; }
- (SPTPlayerTrack *)track { return _playing; }
- (SPTPlayerOptions *)options { return nil; }
@end
static SPTPlayerState *sState;
static void plays(NSString *uri) {
    sState = [SPTPlayerState new];
    sState->_playing = [SPTPlayerTrack new];
    sState->_playing->_uri = uri;
}
SPTPlayerState *SGPlayerState(void) { return sState; }
static double sSought;
@interface Player : NSObject
@end
@implementation Player
- (void)seekTo:(double)to { sSought = to; }
@end
id SGPlayer(void) { return [Player new]; }
NSString *SGURIString(id uri) { return uri; }
void SGRequireClasses(NSArray *names) {}
void SGEpisodeSeeked(void) {}
static NSDictionary *sKept;
void SGEpisodeTimerKept(NSDictionary *place) { sKept = place; }

@implementation SGPlace
+ (instancetype)placeIn:(SPTPlayerState *)state { return nil; }
+ (instancetype)placeInContext:(NSString *)context track:(NSString *)track title:(NSString *)title seconds:(double)seconds {
    SGPlace *place = [SGPlace new];
    place->_track = track;
    place->_seconds = seconds;
    return place;
}
@end
static SGPlace *sWent;
void SGGoToPlace(SGPlace *place) { sWent = place; }
NSString *SGSpokenTime(double seconds) { return @"some time"; }

NSNotificationName const UISceneDidActivateNotification = @"activated";
static UISceneActivationState sActivation = UISceneActivationStateForegroundActive;
@implementation UIScene
- (UISceneActivationState)activationState { return sActivation; }
@end
@implementation UIWindowScene
@end
@implementation UIApplication
+ (UIApplication *)sharedApplication { return [UIApplication new]; }
- (UIApplicationState)applicationState { return UIApplicationStateActive; }
- (NSSet *)connectedScenes { return [NSSet setWithObject:[UIWindowScene new]]; }
@end
static void front(BOOL front) {
    sActivation = front ? UISceneActivationStateForegroundActive : UISceneActivationStateBackground;
    if (front) [NSNotificationCenter.defaultCenter postNotificationName:UISceneDidActivateNotification object:[UIWindowScene new]];
}

int main(void) {
    @autoreleasepool {
        sWhenLeft = [NSMutableArray array];
        NSDictionary *place = @{@"episode": @"spotify:episode:a", @"seconds": @754, @"context": @"spotify:show:s"};
        NSString *mine = @"Go back to 12:34", *stray = @"Go back to song", *song = @"spotify:track:t";

        plays(@"spotify:episode:a");
        SGOfferTimerPlace(place);
        check([sTitle isEqualToString:mine] && [sLabel isEqualToString:@"Go back to some time, Where you set the timer"], @"shown at once, its time in words");
        sAction();
        check(sSought == 754, @"a tap seeks in the same episode");
        leaves();
        check(!sTitle && !sKept, @"and it is not offered again");

        other(stray, YES);
        SGOfferTimerPlace(place);
        check([sTitle isEqualToString:stray], @"it waits for a stray tap's notice");
        leaves();
        check([sTitle isEqualToString:mine], @"and comes after it");
        other(stray, YES);
        leaves();
        check([sTitle isEqualToString:mine], @"it comes back after a stray tap's notice took its place");
        other(@"Added", NO);
        leaves();
        check([sTitle isEqualToString:mine], @"and after any other");
        plays(@"spotify:episode:b");
        sAction();
        check([sWent.track isEqualToString:@"spotify:episode:a"] && sWent.seconds == 754, @"a tap in another episode plays the one of the timer");
        leaves();

        other(stray, YES);
        SGOfferTimerPlace(place);
        plays(song);
        leaves();
        check(!sTitle && sKept == place, @"back at a song, it is kept for the next episode");
        sKept = nil;

        plays(@"spotify:episode:a");
        front(NO);
        SGOfferTimerPlace(place);
        check(!sTitle, @"nothing is shown out of sight");
        front(YES);
        check([sTitle isEqualToString:mine], @"but once Spotify is in front");
        leaves();
        front(YES);
        check(!sTitle, @"once");
        front(NO);
        SGOfferTimerPlace(place);
        plays(song);
        front(YES);
        check(!sTitle && sKept == place, @"or is kept when a song plays by then");
        printf("%d checks, %d failed\n", checks, failed);
        return failed || checks != 13;
    }
}
