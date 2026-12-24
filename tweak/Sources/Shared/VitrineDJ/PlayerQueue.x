// The player behind SGDJKeeper, on Spotify's classes. With Vitrine DJ off this does nothing, unless a session
// was not over when it was switched off: the listener's songs are put back then, and the DJ's taken out.
#import <CommonCrypto/CommonDigest.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "PlayerQueue.h"
#import "VitrineDJ.h"

NSString *const SGDJMark = @"spotify:internal:vitrine-dj:";

@interface SPTPlayerQueueImplementation : NSObject <NSCopying>
@property (nonatomic, readonly) SPTPlayerTrack *track;
@property (nonatomic, copy) NSArray<SPTPlayerTrack *> *prevTracks, *nextTracks;
@property (nonatomic, readonly) NSString *revision;
@end
@interface SPTask : NSObject
- (id)addCallback:(void (^)(id value))callback;
- (id)addErrorCallback:(void (^)(NSError *error))callback;
@end
@protocol SGDJQueuePlayer <SPTPlayer>
- (void)getQueueWithCallback:(void (^)(SPTPlayerQueueImplementation *queue))callback;
- (SPTask *)setQueue:(SPTPlayerQueueImplementation *)queue;
- (SPTask *)addToQueue:(SPTPlayerTrack *)track;
- (void)addPlayerQueueObserver:(id)observer;
@end

@interface SGDJPlayerQueue : NSObject <SGDJPlayer, SGPlayerStateObserver>
@end

static SGDJPlayerQueue *sPlayerQueue;
static SGDJKeeper *sKeeper;
static NSString *sAccount;   // Main queue.
static BOOL sWriting;   // the call to -setQueue: under way is the DJ's own. Main queue.

NSString *SGDJAccount(void) { return sAccount; }

SGDJKeeper *SGDJQueueKeeper(void) { return sKeeper.off ? nil : sKeeper; }

NSSet<NSString *> *SGDJPlayed(void) {
    SPTPlayerState *state = SGPlayerState();
    NSMutableSet *uids = [NSMutableSet setWithArray:[state.reverse valueForKey:@"UID"] ?: @[]];
    if (state.track.UID) [uids addObject:state.track.UID];
    return uids;
}

BOOL SGVitrineDJOn(void) { return SGHidden(SGKeyVitrineDJ) && SGDJSpotifyFits(); }

BOOL SGDJSpotifyFits(void) {
    static BOOL fits;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary<NSString *, NSArray<NSString *> *> *needed = @{
            @"SPTEsperantoPlayer": @[@"state", @"playContext:options:", @"getQueueWithCallback:", @"setQueue:", @"addToQueue:", @"addPlayerQueueObserver:"],
            @"ESPContextPlayerClientImpl": @[@"setQueue:onResponse:"],
            @"ESPSetQueueRequest": @[@"nextTracksArray", @"queueRevision"],
            @"ESPProvidedTrack": @[@"contextTrack"],
            @"ESPContextTrack": @[@"uri", @"uid"],
            @"SPTPlayerQueueImplementation": @[@"copyWithZone:", @"track", @"prevTracks", @"nextTracks", @"setNextTracks:", @"revision"],
            @"SPTPlayerTrack": @[@"UID", @"URI", @"provider", @"setProvider:", @"metadata"],
            @"SPTPlayerState": @[@"track", @"contextURI", @"future", @"reverse", @"isPlaying", @"isPaused", @"isEndless", @"position", @"duration"],
            @"SPTAuthSessionImplementation": @[@"canonicalUsername", @"setDelegate:on:", @"productStateUpdated:", @"logoutWithReason:"],
            @"SPTask": @[@"addCallback:", @"addErrorCallback:"],
            @"SPTPlayerContext": @[@"setURI:", @"setPages:", @"setMetadata:"],
            @"SPTPlayerContextPage": @[@"setTracks:"],
            @"SPTPlayOptions": @[@"setPlayerOptionsOverride:"],
            @"SPTPlayerOptionOverrides": @[@"setRepeatingContext:", @"setRepeatingTrack:", @"setShufflingContext:"],
            @"SPTEsperantoCosmosTransport": @[@"callSingle:method:payload:onResponse:", @"callStream:method:payload:onResponse:"],
            @"SPTEsperantoLifetimeImpl": @[@"initWithCancelBlock:"],
            @"_TtC16Endless_AIDJImpl18AIDJPredicatesImpl": @[@"isFromAIDJWithState:"],
            @"_TtC16Endless_AIDJImpl17CompositeJumpable": @[@"findJumpWithCompletion:"],
        };
        NSMutableArray<NSString *> *missing = [NSMutableArray array];
        for (NSString *name in needed) for (NSString *selector in needed[name])
            if (![NSClassFromString(name) instancesRespondToSelector:NSSelectorFromString(selector)]) [missing addObject:[NSString stringWithFormat:@"-[%@ %@]", name, selector]];
        if (![NSClassFromString(@"SPTPlayerTrack") respondsToSelector:@selector(trackWithURI:andUID:)]) [missing addObject:@"+[SPTPlayerTrack trackWithURI:andUID:]"];
        if (missing.count) SGLog(@"vitrine dj: stays off, this Spotify has no %@", [missing componentsJoinedByString:@", "]);
        fits = !missing.count;
    });
    return fits;
}

// Nil when `queue` is still the one of an earlier song, or Spotify has not said what plays. Main queue.
static SGDJQueueNow *nowOf(SPTPlayerQueueImplementation *queue) {
    SPTPlayerState *state = ((id<SGDJQueuePlayer>)SGPlayer()).state;
    if (!state || (state.track && ![queue.track.UID isEqualToString:state.track.UID])) return nil;
    SGDJQueueNow *now = [SGDJQueueNow new];
    now.queue = queue;
    now.revision = queue.revision;
    now.next = queue.nextTracks ?: @[];
    if (!state.track) return now;
    now.context = SGURIString(state.contextURI);
    now.current = state.track;
    NSMutableDictionary<NSString *, SPTPlayerTrack *> *before = [NSMutableDictionary dictionaryWithObject:state.track forKey:state.track.UID];
    for (NSArray<SPTPlayerTrack *> *tracks in @[queue.prevTracks ?: @[], state.reverse ?: @[]])
        for (SPTPlayerTrack *track in tracks) if (track.UID) before[track.UID] = track;
    now.before = before.allValues;
    return now;
}

static void answer(SPTask *task, void (^done)(NSError *)) {
    [task addCallback:^(id value) { dispatch_async(dispatch_get_main_queue(), ^{ done(nil); }); }];
    [task addErrorCallback:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SGLog(@"vitrine dj: Spotify refused a change of the queue: %@", SGErrorCode(error));
            done(error ?: [NSError errorWithDomain:@"VitrineDJ" code:0 userInfo:nil]);
        });
    }];
}

static void queueFrom(NSArray<NSString *> *songs, NSUInteger at, NSString *account, void (^done)(NSUInteger)) {
    id<SGDJQueuePlayer> player = SGPlayer();
    if (at == songs.count || !player || ![account isEqualToString:sAccount]) { done(at); return; }
    __block BOOL over = NO;
    void (^once)(BOOL) = ^(BOOL added) {
        if (over) return;
        over = YES;
        if (added) queueFrom(songs, at + 1, account, done);
        else done(at);
    };
    answer([player addToQueue:[NSClassFromString(@"SPTPlayerTrack") trackWithURI:[NSURL URLWithString:songs[at]] andUID:nil]], ^(NSError *error) { once(!error); });
    // Spotify can leave a command without an answer, as SGDJKeeper knows it.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ once(NO); });
}
void SGDJQueueSongs(NSArray<NSString *> *songs, void (^done)(NSUInteger)) { queueFrom(songs, 0, sAccount, done); }

@implementation SGDJPlayerQueue {
    __weak id _observed;
    SPTPlayerQueueImplementation *_reported;   // until the player's state has come to its song
}

- (NSString *)account { return sAccount; }
- (void)readQueue:(void (^)(SGDJQueueNow *))done {
    [(id<SGDJQueuePlayer>)SGPlayer() getQueueWithCallback:^(SPTPlayerQueueImplementation *queue) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(nowOf(queue)); });
    }];
}
- (void)write:(NSArray *)next in:(SGDJQueueNow *)now done:(void (^)(NSError *))done {
    SPTPlayerQueueImplementation *queue = [now.queue copy];
    queue.nextTracks = next;
    SGLog(@"vitrine dj: the queue goes from %lu to %lu songs", (unsigned long)now.next.count, (unsigned long)next.count);
    sWriting = YES;
    SPTask *task = [(id<SGDJQueuePlayer>)SGPlayer() setQueue:queue];
    sWriting = NO;
    answer(task, done);
}
- (void)queueSong:(NSString *)uri done:(void (^)(NSError *))done {
    SGLog(@"vitrine dj: a song of the listener's goes back in the queue");
    answer([(id<SGDJQueuePlayer>)SGPlayer() addToQueue:[NSClassFromString(@"SPTPlayerTrack") trackWithURI:[NSURL URLWithString:uri] andUID:nil]], done);
}
- (id<SGDJQueued>)song:(NSString *)uri uid:(NSString *)uid {
    SPTPlayerTrack *track = [NSClassFromString(@"SPTPlayerTrack") trackWithURI:[NSURL URLWithString:uri] andUID:uid];
    track.provider = @"context";
    return track;
}
- (void)after:(double)seconds do:(dispatch_block_t)block {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

- (void)tellReported {
    SGDJQueueNow *now = _reported ? nowOf(_reported) : nil;
    if (!now) return;
    _reported = nil;
    [sKeeper queueIs:now];
}
- (void)playerStateDidChange:(SPTPlayerState *)state {
    id<SGDJQueuePlayer> player = SGPlayer();
    if (!sKeeper.off && player && player != _observed) {
        _observed = player;
        [player addPlayerQueueObserver:self];
    }
    [sKeeper plays:SGURIString(state.contextURI)];
    [self tellReported];
    if (!sKeeper.done) return;
    SGLog(@"vitrine dj: is off, and the listener's songs are back in the queue");
    [NSNotificationCenter.defaultCenter removeObserver:self];
    sKeeper = nil;
    sPlayerQueue = nil;
}
- (void)cameToFront { [sKeeper woke]; }
- (void)player:(id)player queueDidChange:(SPTPlayerQueueImplementation *)queue {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_reported = queue;
        [self tellReported];
    });
}
@end

// The account is stored with the listener's songs as a part of its hash, never its name.
static void signedIn(NSString *name) {
    if (!name.length) return;
    NSData *data = [name dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hash = [NSMutableString string];
    for (int i = 0; i < 8; i++) [hash appendFormat:@"%02x", digest[i]];
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([sAccount isEqualToString:hash]) return;
        sAccount = hash;
        SGDJAccountTurned();
        SGLog(@"vitrine dj: Spotify said which account is signed in");
        if (SGPlayerState()) [sPlayerQueue playerStateDidChange:SGPlayerState()];
    });
}

%group Account
%hook SPTAuthSessionImplementation
- (void)setDelegate:(id)delegate on:(id)scheduler {
    %orig;
    signedIn([(id)self valueForKey:@"canonicalUsername"]);
}
- (void)productStateUpdated:(id)state {
    %orig;
    signedIn([(id)self valueForKey:@"canonicalUsername"]);
}
// The queue of the next account can be reported before its name.
- (void)logoutWithReason:(NSInteger)reason {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        sAccount = nil;
        SGDJAccountTurned();
    });
}
%end
%end

// Each edit in Spotify's queue page comes here with the whole queue after it.
%group Edits
%hook ESPContextPlayerClientImpl
- (void)setQueue:(id)request onResponse:(id)onResponse {
    %orig;
    if (NSThread.isMainThread && sWriting) return;
    NSMutableArray<NSArray<NSString *> *> *songs = [NSMutableArray array];
    for (id track in [[request valueForKey:@"nextTracksArray"] valueForKey:@"contextTrack"]) [songs addObject:@[[track valueForKey:@"uri"], [track valueForKey:@"uid"]]];
    NSString *revision = [[request valueForKey:@"queueRevision"] stringValue];
    dispatch_async(dispatch_get_main_queue(), ^{ [sKeeper listenerSet:songs revision:revision]; });
}
%end
%end

%ctor {
    NSDictionary *kept = [NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyVitrineDJQueues];
    BOOL on = SGHidden(SGKeyVitrineDJ);
    if ((!on && ![SGDJKeeper isNeeded:kept]) || !SGDJSpotifyFits()) return;
    %init(Account);
    if (on) { %init(Edits); }
    sPlayerQueue = [SGDJPlayerQueue new];
    sKeeper = [[SGDJKeeper alloc] initWithPlayer:sPlayerQueue mark:SGDJMark kept:kept save:^(NSDictionary *songs) {
        SGPrefsWriteUnmemoized(^{ [NSUserDefaults.standardUserDefaults setObject:songs forKey:SGKeyVitrineDJQueues]; });
    }];
    sKeeper.off = !on;
    SGAddPlayerStateObserver(sPlayerQueue);
    [NSNotificationCenter.defaultCenter addObserver:sPlayerQueue selector:@selector(cameToFront) name:UIApplicationWillEnterForegroundNotification object:nil];
}
