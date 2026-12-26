#import <objc/message.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SGReplay.h"
#import "Shared/Player/SleepTimer.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/SpotifyPrefs/SpotifyPrefs.h"
#import "Player.h"
#import "PlayerQueue.h"
#import "PlayerReplay.h"

@interface SPTPlayerQueueImplementation : NSObject <NSCopying>
@property (nonatomic, readonly) SPTPlayerTrack *track;
@property (nonatomic, copy) NSArray<SPTPlayerTrack *> *nextTracks;
@end
@interface SPTask : NSObject
- (id)addCallback:(void (^)(id value))callback;
- (id)addErrorCallback:(void (^)(NSError *error))callback;
@end
@protocol SGRReplayedPlayer <SPTPlayer>
- (void)getQueueWithCallback:(void (^)(SPTPlayerQueueImplementation *queue))callback;
- (SPTask *)setQueue:(SPTPlayerQueueImplementation *)queue;
- (void)addPlayerQueueObserver:(id)observer;
- (void)removePlayerQueueObserver:(id)observer;
@end

static id<SGRReplayedPlayer> player(void) { return SGPlayer(); }

// `restrictions`, `playbackId` and the like are not in Headers/SPTPlayer.h; 9.1.78, 9.1.90 and 9.2.10 have them.
static id stateValue(NSString *key) {
    id state = SGPlayerState();
    return [state respondsToSelector:NSSelectorFromString(key)] ? [state valueForKey:key] : nil;
}

NSString *SGRReplayBlocked(void) {
    SPTPlayerState *state = SGPlayerState();
    NSString *song = SGURIString(state.track.URI);
    if (![song hasPrefix:@"spotify:track:"]) return @"not a song";
    if ([state.track.metadata[@"media.type"] isEqual:@"video"]) return @"a video";
    id file = stateValue(@"playbackQuality");
    SEL origin = NSSelectorFromString(@"fileOrigin"), name = NSSelectorFromString(@"fileOriginToString:");
    if (![file respondsToSelector:origin] || ![file respondsToSelector:name]) return @"nothing tells where the file is from";
    NSString *from = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(file, name, ((NSUInteger (*)(id, SEL))objc_msgSend)(file, origin));
    // Spotify plays a downloaded file whatever the setting.
    if ([@[@"offlined_file", @"local_file"] containsObject:from]) return @"a file of the phone's own";
    if (SGRPlayerPlaysElsewhere()) return @"on another device";
    NSString *taken = SGRPlayerQueueTaken();
    if (taken) return taken;
    SGSleepTimerMode sleep = SGSleepTimerCurrentMode();
    if ((sleep != SGSleepTimerOff && sleep != SGSleepTimerAtTime) || state.sleepTimer.type == 2) return @"a sleep timer waits for a song's end";
    SPTPlayerRestrictions *restrictions = stateValue(@"restrictions");
    if (!restrictions || restrictions.disallowSkippingToNextTrack || restrictions.disallowSetQueue || restrictions.disallowSeeking) return @"Spotify does not allow it";
    static BOOL has;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class queue = NSClassFromString(@"SPTPlayerQueueImplementation"), task = NSClassFromString(@"SPTask"), track = NSClassFromString(@"SPTPlayerTrack");
        has = [queue instancesRespondToSelector:@selector(copyWithZone:)] && [queue instancesRespondToSelector:@selector(setNextTracks:)]
           && [task instancesRespondToSelector:@selector(addCallback:)] && [task instancesRespondToSelector:@selector(addErrorCallback:)]
           && [track respondsToSelector:NSSelectorFromString(@"trackWithURI:andUID:")] && [track instancesRespondToSelector:NSSelectorFromString(@"setProvider:")]
           && [track instancesRespondToSelector:NSSelectorFromString(@"setMetadata:")];
        for (NSString *selector in @[@"getQueueWithCallback:", @"setQueue:", @"addPlayerQueueObserver:", @"removePlayerQueueObserver:",
                                     @"skipToNextTrackWithOptions:track:", @"seekTo:", @"setRepeatingTrack:"])
            has = has && [player() respondsToSelector:NSSelectorFromString(selector)];
    });
    return has ? nil : @"this Spotify lacks a call";
}

@interface SGRReplayPlayer : NSObject <SGReplayPlayer, SGPlayerStateObserver>
@end

@implementation SGRReplayPlayer {
    void (^_changed)(NSArray<SPTPlayerTrack *> *);
    NSString *_seekIn;   // the entry whose place is not taken up yet
    double _seekTo, _soughtAt;
@public
    int64_t _skippedAt;
}

static void answer(SPTask *task, NSString *what, void (^done)(BOOL)) {
    [task addCallback:^(id value) { dispatch_async(dispatch_get_main_queue(), ^{ done(YES); }); }];
    [task addErrorCallback:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SGLog(@"redesign replay: Spotify refused the %@: %@", what, SGErrorCode(error));
            done(NO);
        });
    }];
}

- (NSString *)playback { return stateValue(@"playbackId"); }
- (NSString *)playingUID { return SGPlayerState().track.UID; }
- (BOOL)paused { return SGPlayerState().isPaused; }
// A level picked right after another comes before Spotify has reported the seek.
- (double)position {
    double now = SGPlayerState().position;
    return _seekIn || CACurrentMediaTime() - _soughtAt < 1 ? MAX(now, _seekTo) : now;
}
- (double)left {
    SPTPlayerState *state = SGPlayerState();
    // With Crossfade the next song begins that much sooner.
    SGSpotifyBlends blends = SGSpotifyKeptBlends();
    return (state.duration - state.position) / MAX(SGPlayerSpeed(), 0.1) - (blends.crossfade ? blends.milliseconds / 1000.0 : 0);
}
- (BOOL)repeatsSong { return SGPlayerState().options.repeatingTrack; }

- (SPTPlayerTrack *)entry {
    id entry = ((id (*)(id, SEL, id, id))objc_msgSend)(NSClassFromString(@"SPTPlayerTrack"), NSSelectorFromString(@"trackWithURI:andUID:"), SGPlayerState().track.URI, nil);
    // What Add to queue gives a song. The core makes its uid.
    [entry setValue:@"queue" forKey:@"provider"];
    [entry setValue:@{@"is_queued" : @"true"} forKey:@"metadata"];
    return entry;
}

- (void)readQueue:(void (^)(id, NSArray<SPTPlayerTrack *> *))done {
    [player() getQueueWithCallback:^(SPTPlayerQueueImplementation *queue) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *playing = SGPlayerState().track.UID;
            done(playing && [queue.track.UID isEqualToString:playing] ? queue : nil, queue.nextTracks ?: @[]);
        });
    }];
}

- (void)write:(NSArray<SPTPlayerTrack *> *)next in:(SPTPlayerQueueImplementation *)queue done:(void (^)(BOOL))done {
    SPTPlayerQueueImplementation *edited = [queue copy];
    edited.nextTracks = next;
    SGLog(@"redesign replay: the queue goes from %lu to %lu songs", (unsigned long)queue.nextTracks.count, (unsigned long)next.count);
    answer([player() setQueue:edited], @"queue", done);
}

- (void)watchQueue:(void (^)(NSArray<SPTPlayerTrack *> *))changed {
    if (!_changed == !changed) return;
    _changed = [changed copy];
    if (changed) [player() addPlayerQueueObserver:self];
    else [player() removePlayerQueueObserver:self];
}

- (void)player:(id)player queueDidChange:(SPTPlayerQueueImplementation *)queue {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_changed) self->_changed(queue.nextTracks ?: @[]);
    });
}

- (void)skipTo:(SPTPlayerTrack *)song at:(double)position done:(void (^)(BOOL))done {
    SGLog(@"redesign replay: skips at %.1f s, %.0f s left", position, self.left);
    _skippedAt = (int64_t)time(NULL);
    _seekIn = song.UID;
    _seekTo = position;
    answer([player() skipToNextTrackWithOptions:nil track:song], @"skip", ^(BOOL went) {
        if (!went) self->_seekIn = nil;
        done(went);
    });
}

// Once Spotify plays the entry: a seek sent right behind the skip came before it on 9.1.90, and the song began at 0.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (!_seekIn || ![state.track.UID isEqualToString:_seekIn]) return;
    _seekIn = nil;
    _soughtAt = CACurrentMediaTime();
    [player() seekTo:_seekTo];
}
- (void)playerStateDidChange:(SPTPlayerState *)state {}

- (void)forgetSeek { _seekIn = nil; }
- (void)entryStayed { SGLog(@"redesign replay: the song could not be taken out of the queue again"); }
- (void)repeatSong { [player() setRepeatingTrack:YES]; }

- (void)after:(double)seconds do:(dispatch_block_t)block {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}
@end

void SGRReplay(void (^done)(NSString *)) {
    static SGRReplayPlayer *replayed;
    if (!replayed) SGAddPlayerStateObserver(replayed = [SGRReplayPlayer new]);
    SGReplay(replayed, ^(NSString *why) {
        if (why) [replayed forgetSeek];   // the entry goes out again
        else SGListeningReplayed(replayed->_skippedAt);
        done(why);
    });
}
