#import "Core/SGCore.h"
#import "PlayerState.h"
#import "SGPlace.h"

@interface SPTSkipToTrack : NSObject
@property (nonatomic, copy) NSURL *trackUri;
@property (nonatomic, copy) NSString *trackUid;
@end
@interface SPTPlayerOptionOverrides : NSObject
@property (nonatomic) NSNumber *shufflingContext, *repeatingContext, *repeatingTrack;
@property (nonatomic, copy) NSDictionary *modes;
@end
@interface SPTPlayOptions : NSObject
@property (nonatomic, copy) SPTSkipToTrack *skipTo;
@property (nonatomic, copy) NSNumber *seekTo;   // seconds: Spotify sends it times 1000
@property (nonatomic, copy) SPTPlayerOptionOverrides *playerOptionsOverride;
@end
@interface SPTPlayerContextPage : NSObject
@property (nonatomic, copy) NSArray<SPTPlayerTrack *> *tracks;
@end
@interface SPTPlayerContext : NSObject
+ (instancetype)contextForURI:(NSURL *)uri;
@property (nonatomic, copy) NSURL *URI;
@property (nonatomic, copy) NSArray<SPTPlayerContextPage *> *pages;
@end
@interface SPTPlayerTrack (SGPlace)
+ (instancetype)trackWithURI:(NSURL *)uri andUID:(NSString *)uid;
@end
@protocol SGPlacePlayer <SPTPlayer>
- (id)playContext:(SPTPlayerContext *)context options:(SPTPlayOptions *)options;
@end

@implementation SGPlace {
@public
    NSString *_uid;
    NSNumber *_repeatingContext, *_repeatingTrack;
    NSDictionary *_modes;
}

static BOOL startsAgain(NSString *context) {
    for (NSString *kind in @[@"album", @"playlist", @"artist", @"show", @"collection", @"list"])
        if ([context hasPrefix:[NSString stringWithFormat:@"spotify:%@:", kind]]) return YES;
    return [context hasPrefix:@"spotify:user:"] && [context containsString:@":collection"];   // Liked Songs
}

+ (instancetype)placeInContext:(NSString *)context track:(NSString *)track title:(NSString *)title seconds:(double)seconds {
    SGPlace *place = [self new];
    place->_context = [context copy];
    place->_track = [track copy];
    place->_title = [title copy];
    place->_seconds = MAX(0, seconds);
    return place;
}

+ (instancetype)placeIn:(SPTPlayerState *)state {
    NSString *context = SGURIString(state.contextURI), *track = SGURIString(state.track.URI);
    // A song queued by hand, or one of autoplay's, is not in the context to be started there.
    if (!startsAgain(context) || !track || [track hasPrefix:@"spotify:ad:"] || ![state.track.provider isEqualToString:@"context"]) return nil;
    SGPlace *place = [self placeInContext:context track:track title:state.track.trackTitle seconds:state.position];
    place->_uid = [state.track.UID copy];
    place->_shuffled = state.options.shufflingContext;
    place->_repeatingContext = @(state.options.repeatingContext);
    place->_repeatingTrack = @(state.options.repeatingTrack);
    place->_modes = [[(id)state.options valueForKey:@"modes"] copy];
    return place;
}

@end

BOOL SGPlayContext(NSString *address) {
    id<SGPlacePlayer> player = SGPlayer();
    SPTPlayerContext *context = [NSClassFromString(@"SPTPlayerContext") contextForURI:[NSURL URLWithString:address]];
    if (![player respondsToSelector:@selector(playContext:options:)] || !context) return NO;
    [player playContext:context options:[NSClassFromString(@"SPTPlayOptions") new]];
    return YES;
}

// The song goes along in the context, as Vitrine DJ's do (VitrineDJ.x), so the player need not ask the server what is in it.
BOOL SGPlaySong(NSString *address) {
    id<SGPlacePlayer> player = SGPlayer();
    NSURL *uri = [NSURL URLWithString:address];
    if (![player respondsToSelector:@selector(playContext:options:)] || !uri) return NO;
    SPTPlayerContextPage *page = [NSClassFromString(@"SPTPlayerContextPage") new];
    page.tracks = @[[NSClassFromString(@"SPTPlayerTrack") trackWithURI:uri andUID:NSUUID.UUID.UUIDString]];
    SPTPlayerContext *context = [NSClassFromString(@"SPTPlayerContext") new];
    context.URI = uri;
    context.pages = @[page];
    [player playContext:context options:[NSClassFromString(@"SPTPlayOptions") new]];
    return YES;
}

BOOL SGPlayPlace(SGPlace *place) {
    id<SGPlacePlayer> player = SGPlayer();
    SPTPlayerContext *context = [NSClassFromString(@"SPTPlayerContext") contextForURI:[NSURL URLWithString:place.context]];
    if (![player respondsToSelector:@selector(playContext:options:)] || !context) return NO;
    SPTSkipToTrack *song = [NSClassFromString(@"SPTSkipToTrack") new];
    song.trackUri = [NSURL URLWithString:place.track];
    song.trackUid = place->_uid;
    SPTPlayerOptionOverrides *as = [NSClassFromString(@"SPTPlayerOptionOverrides") new];
    as.shufflingContext = @(place.shuffled);
    as.repeatingContext = place->_repeatingContext;
    as.repeatingTrack = place->_repeatingTrack;
    as.modes = place->_modes;
    SPTPlayOptions *options = [NSClassFromString(@"SPTPlayOptions") new];
    options.skipTo = song;
    options.seekTo = @(place.seconds);
    options.playerOptionsOverride = as;
    [player playContext:context options:options];
    return YES;
}
