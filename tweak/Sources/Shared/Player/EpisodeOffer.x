// The offer after a sleep timer ended an episode, in the notice that also goes back after a stray tap. When the episode
// plays on with Spotify out of sight (headphones, the Lock Screen, a car), the offer waits ten minutes for it to come to
// the front. What decides about the step and the offer is EpisodeStep.m.
#import "Core/SGCore.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "EpisodeStep.h"
#import "SGAlbumPlaces.h"
#import "SGFollowing.h"

static const double kWaits = 600;

static __weak id sConnect;
static NSDictionary *sWaiting;
static CFAbsoluteTime sWaitsUntil;

BOOL SGPlaysElsewhere(void) {
    id connect = sConnect;
    return [connect respondsToSelector:@selector(isPlayingRemotely)] && ((BOOL (*)(id, SEL))objc_msgSend)(connect, @selector(isPlayingRemotely));
}

static void goTo(NSDictionary *place) {
    double seconds = [place[@"seconds"] doubleValue];
    if ([SGURIString(SGPlayerState().track.URI) isEqualToString:place[@"episode"]]) [(id<SPTPlayer>)SGPlayer() seekTo:seconds];
    else {
        SGPlace *to = [SGPlace placeInContext:place[@"context"] track:place[@"episode"] title:nil seconds:seconds];
        [to setValue:@(SGPlayerState().options.shufflingContext) forKey:@"shuffled"];   // as it is
        SGGoToPlace(to);
    }
}

static BOOL inFront(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if ([scene isKindOfClass:UIWindowScene.class] && scene.activationState == UISceneActivationStateForegroundActive) return YES;
    return NO;
}

// Once more, unless a song plays by now.
static void offerAgain(NSDictionary *place) {
    if ([SGURIString(SGPlayerState().track.URI) hasPrefix:@"spotify:episode:"]) SGOfferTimerPlace(place);
    else SGEpisodeTimerKept(place);
}

void SGOfferTimerPlace(NSDictionary *place) {
    if (!inFront()) {
        sWaiting = place;
        sWaitsUntil = CFAbsoluteTimeGetCurrent() + kWaits;
        return;
    }
    // The way back after a stray tap has only its few seconds, and this can wait for them.
    if ([SGAlbumQueueNotice whenOfferLeaves:^(NSString *title) { offerAgain(place); }]) return;
    double seconds = [place[@"seconds"] doubleValue];
    NSString *title = [NSString stringWithFormat:SGL(@"Go back to %@"), SGPlaceTime(seconds)], *detail = SGL(@"Where you set the timer");
    NSString *label = [NSString stringWithFormat:@"%@, %@", [NSString stringWithFormat:SGL(@"Go back to %@"), SGSpokenTime(seconds)], detail];
    [SGAlbumQueueNotice showTitle:title detail:detail label:label symbol:@"arrow.uturn.backward" action:^{ goTo(place); }];
    [SGAlbumQueueNotice whenOfferLeaves:^(NSString *last) {
        if (![last isEqualToString:title]) offerAgain(place);   // another notice took its place
    }];
}

%hook SPTEsperantoPlayer
- (id)seekTo:(double)position relative:(long long)relative options:(id)options creatorTimestampPositionMs:(double)creator {
    if (NSThread.isMainThread) SGEpisodeSeeked();
    else dispatch_async(dispatch_get_main_queue(), ^{ SGEpisodeSeeked(); });
    return %orig;
}
%end

%hook _TtC22Connect_AggregatorImpl24ConnectAggregatorService
- (id)provideConnectAggregatorLegacyAPI {
    id connect = %orig;
    sConnect = connect;
    return connect;
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"SPTEsperantoPlayer", @"_TtC22Connect_AggregatorImpl24ConnectAggregatorService"]);
    [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (!sWaiting || ![note.object isKindOfClass:UIWindowScene.class]) return;
        NSDictionary *place = sWaiting;
        sWaiting = nil;
        if (CFAbsoluteTimeGetCurrent() < sWaitsUntil) offerAgain(place);
    }];
}
