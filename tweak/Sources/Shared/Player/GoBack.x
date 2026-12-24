// The notice offers the way back when a play command for one song of another album or playlist (a tapped row, not Play or
// shuffle) ended what played, and
//  - the listener had settled into it: 30 s played since they last chose something, and the song was not about to end;
//  - it played on this iPhone, outside a Jam, and the app was in front;
//  - the song is not from a search, which was looked for.
// Nothing here runs for a position report but two pointer writes.
#import "Core/SGCore.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "PlayerState.h"
#import "SGAccount.h"
#import "SGAlbumPlaces.h"
#import "SGFollowing.h"

static const double kAnswer = 15;   // seconds for Spotify to play what was tapped, on a slow connection

@interface SGPlaceKeeper : NSObject <SGPlayerStateObserver>
@end

static SGPlaceKeeper *sKeeper;
static SPTPlayerState *sLast, *sBefore;   // the last two reports: the song a change cut off is in the first of them
static SGFollowing *sFollowing;
static SGPlace *sCutOff;                  // what a tap ends, until the player says so
static BOOL sCutOffInOrder;               // whether that was an album played in order
static SGMoment *sAtLaunch;               // what Spotify came back with, until something else plays
static NSData *sCommand;                  // the play command that has not been answered yet
static CFTimeInterval sTapped;
static SGPlace *sOffered;                 // what the notice goes back to
static NSString *sContinues;              // the album that goes on from its page
static NSString *sOurs;                   // the context of a command this file sent, until it passes by
static __weak id sConnect;

#pragma mark - what plays

// Whether the album or playlist lists `track`: not one queued by hand, nor one from another album, which Spotify can play in
// an album and calls part of it all the same (seen on 9.1.90).
static BOOL listed(SPTPlayerTrack *track, NSString *context) {
    NSString *album = track.metadata[@"album_uri"];
    return [track.provider isEqualToString:@"context"] && !(album && [context hasPrefix:@"spotify:album:"] && ![album isEqualToString:context]);
}

// The song of the album or playlist that comes after this one.
static SPTPlayerTrack *nextOf(SPTPlayerState *state) {
    NSString *context = SGURIString(state.contextURI);
    for (SPTPlayerTrack *next in state.future) {
        // The end of the album or playlist. What the core lists after it is its next round (SleepTimer.m).
        if ([SGURIString(next.URI) isEqualToString:@"spotify:delimiter"]) return nil;
        if (listed(next, context)) return next;
    }
    return nil;
}

static SGMoment *momentOf(SPTPlayerState *state) {
    if (!state) return nil;
    SGMoment *moment = [SGMoment new];
    moment.context = SGURIString(state.contextURI);
    moment.track = SGURIString(state.track.URI);
    moment.title = state.track.trackTitle;
    // Not -position: that runs Speed and pitch's clock, which a state already replaced would set back (SpeedPitch.x).
    double since = state.isPaused || !state.isPlaying ? 0 : -state.timestamp.timeIntervalSinceNow * state.playbackSpeed;
    moment.position = MIN(state.positionAsOfTimestamp + since, state.duration);
    moment.duration = state.duration;
    moment.playing = state.isPlaying && !state.isPaused;
    moment.shuffled = state.options.shufflingContext;
    moment.fromContext = listed(state.track, moment.context);
    SPTPlayerTrack *next = nextOf(state);
    moment.nextTrack = SGURIString(next.URI);
    moment.nextTitle = next.trackTitle;
    return moment;
}

static BOOL playsElsewhere(void) {
    id connect = sConnect;
    return [connect respondsToSelector:@selector(isPlayingRemotely)] && ((BOOL (*)(id, SEL))objc_msgSend)(connect, @selector(isPlayingRemotely));
}

#pragma mark - albums left part way

static NSDictionary *places(void) { return [NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyAlbumPlaces]; }

static BOOL inJam(void) {
    NSString *jam = SGPlayerState().options.modes[@"jam"];
    return jam && ![jam isEqualToString:@"off"];
}

// On another device too: it is the same listener. Not in a Jam, where others choose.
static void keep(SGMoment *moment) {
    // Asked here and not at launch, where the account is not known yet.
    if (sAtLaunch && [SGAlbumPlaceIn(places(), SGAccount(), sAtLaunch.context, NSDate.date.timeIntervalSince1970)[@"track"] isEqualToString:sAtLaunch.track])
        sFollowing.inOrder = YES;
    if (!sFollowing.inOrder || inJam()) return;
    NSDictionary *before = places(), *after = SGAlbumPlacesLeft(before, SGAccount(), moment, NSDate.date.timeIntervalSince1970);
    if (after == before || [after isEqualToDictionary:before]) return;
    SGPrefsWriteUnmemoized(^{ [NSUserDefaults.standardUserDefaults setObject:after forKey:SGKeyAlbumPlaces]; });
}

SGPlace *SGAlbumPlace(NSString *album) {
    if (!album || [SGURIString(SGPlayerState().contextURI) isEqualToString:album]) return nil;
    NSDictionary *kept = SGAlbumPlaceIn(places(), SGAccount(), album, NSDate.date.timeIntervalSince1970);
    return kept ? [SGPlace placeInContext:album track:kept[@"track"] title:kept[@"title"] seconds:[kept[@"seconds"] doubleValue]] : nil;
}

// `inOrder`: the album was played in order and goes on being followed.
static void goTo(SGPlace *place, BOOL inOrder) {
    if (!SGPlayPlace(place)) return;
    sOurs = place.context;
    sContinues = inOrder ? place.context : nil;
}

void SGContinueAlbum(SGPlace *place) { goTo(place, YES); }

NSString *SGPlaceLine(SGPlace *place) {
    return [NSString stringWithFormat:@"%@, %@", place.title, SGPlaceTime(place.seconds)];
}

NSString *SGPlaceSpoken(SGPlace *place) {
    NSDateComponentsFormatter *formatter = [NSDateComponentsFormatter new];
    formatter.unitsStyle = NSDateComponentsFormatterUnitsStyleFull;
    formatter.allowedUnits = NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
    return [NSString stringWithFormat:@"%@, %@", place.title, [formatter stringFromTimeInterval:floor(place.seconds)]];
}

#pragma mark - the notice

static BOOL holds(NSData *command, NSString *text) {
    return command && text.length && [command rangeOfData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, command.length)].location != NSNotFound;
}

static BOOL names(NSData *command, SPTPlayerTrack *track) {
    return holds(command, SGURIString(track.URI)) || holds(command, track.UID);
}

static NSString *offerTitle(SGPlace *place) {
    if ([place.track hasPrefix:@"spotify:episode:"]) return SGL(@"Go back to episode");
    if ([place.context hasPrefix:@"spotify:album:"]) return SGL(@"Go back to album");
    if ([place.context hasPrefix:@"spotify:playlist:"]) return SGL(@"Go back to playlist");
    return SGL(@"Go back to song");
}

static void offer(SGPlace *place) {
    sOffered = place;
    [SGAlbumQueueNotice showTitle:offerTitle(place) detail:SGPlaceLine(place) spoken:SGPlaceSpoken(place) symbol:@"arrow.uturn.backward" action:^{
        sOffered = nil;
        goTo(place, sCutOffInOrder);
    }];
}

BOOL SGOffersGoBack(void) { return sOffered && [SGAlbumQueueNotice shows:offerTitle(sOffered)]; }

static void withdraw(void) {
    sCutOff = nil;
    if (SGOffersGoBack()) [SGAlbumQueueNotice hideTitled:offerTitle(sOffered)];
    sOffered = nil;
}

// A play command on its way, while the old song still plays. Main thread. Whether it was for one song is known when that
// song plays: a row's command names it, by its address or its id in the list. Play's names none, or all of a list it brings.
static void commanded(NSData *command) {
    BOOL ours = sOurs && holds(command, sOurs);
    sOurs = nil;
    sCutOff = nil;
    sCommand = ours ? nil : command;
    if (ours) return;
    sContinues = nil;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive || playsElsewhere() || inJam()) return;
    sTapped = CACurrentMediaTime();
    SPTPlayerState *state = SGPlayerState();
    // A second wrong tap keeps the way back to what was listened to.
    if (SGOffersGoBack()) sCutOff = sOffered;
    else {
        SGMoment *now = momentOf(state);
        if (now.fromContext && SGWasSettled(now, [sFollowing settledAt:sTapped])) {
            sCutOff = [SGPlace placeIn:state];
            sCutOffInOrder = sFollowing.inOrder;
        }
    }
}

// Another song plays. It answers the last command if the command names it. If not, it can be the answer to a tap before
// that one, and the command keeps waiting for its own.
static void answered(SPTPlayerState *state, SGMoment *after, CFTimeInterval now, BOOL moved) {
    SGPlace *place = sCutOff;
    if (place && [after.track hasPrefix:@"spotify:ad:"]) sTapped = now + after.duration;   // the tapped song comes after it
    BOOL named = names(sCommand, state.track);
    if (place && named && now - sTapped < kAnswer && ![place.context isEqualToString:after.context]
        && SGIsStrayTap(after, !names(sCommand, nextOf(state)), state.playOrigin.featureIdentifier) && !playsElsewhere()) {
        sCutOff = nil;
        sCommand = nil;
        offer(place);
    } else if (moved) {
        withdraw();
        if (!named) sCutOff = place;
    }
}

#pragma mark - the player

@implementation SGPlaceKeeper

- (void)playerStateDidReport:(SPTPlayerState *)state {
    sBefore = sLast;
    sLast = state;
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    CFTimeInterval now = CACurrentMediaTime();
    SGMoment *before = momentOf(sBefore), *after = momentOf(state);
    BOOL moved = ![before.context isEqualToString:after.context];
    if (moved || (before.playing && !after.playing && [before.track isEqualToString:after.track])) keep(before);
    [sFollowing went:before to:after at:now];
    if (moved) sAtLaunch = before.context ? nil : after;
    if ([after.context isEqualToString:sContinues]) {
        sFollowing.inOrder = YES;
        sContinues = nil;
    }
    BOOL next = moved || ![before.track isEqualToString:after.track];
    if (next && !moved) keep(after);
    if (next) answered(state, after, now, moved);
}


- (void)leavesFront {
    if (sLast) keep(momentOf(sLast));
}

- (void)accountChanged {
    // The first account of a launch is the one whose song Spotify came back with: nothing of another's to forget.
    static BOOL known;
    if (!known) {
        known = YES;
        return;
    }
    withdraw();
    sLast = sBefore = nil;
    sContinues = nil;
    sAtLaunch = nil;
    sFollowing = [SGFollowing new];
}

@end

// Every play command passes here on its way to the core (seen on 9.1.90 and 9.2.10: SPTEsperantoPlayer's for ContextPlayer, and a
// playlist's own for PlaylistPlayService, which reaches no method of the player). The core answers after the block has
// run, as the main queue takes them in order.
%hook SPTEsperantoCosmosTransport
- (id)callSingle:(NSString *)service method:(NSString *)method payload:(NSData *)payload onResponse:(id)response {
    if ([method isEqualToString:@"Play"]) dispatch_async(dispatch_get_main_queue(), ^{ commanded(payload); });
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
    SGRequireClasses(@[@"SPTEsperantoCosmosTransport", @"_TtC22Connect_AggregatorImpl24ConnectAggregatorService"]);
    sFollowing = [SGFollowing new];
    sKeeper = [SGPlaceKeeper new];
    SGAddPlayerStateObserver(sKeeper);
    [NSNotificationCenter.defaultCenter addObserver:sKeeper selector:@selector(accountChanged) name:SGAccountChanged object:nil];
    [NSNotificationCenter.defaultCenter addObserver:sKeeper selector:@selector(leavesFront) name:UIApplicationDidEnterBackgroundNotification object:nil];
}
