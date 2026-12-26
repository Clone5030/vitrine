// SPTEsperantoPlayer, the app's player, and the state it reports.
// The URIs are typed id: the runtime says only that they are objects, so a reader takes NSURL or NSString.
#import <Foundation/Foundation.h>

@interface SPTPlayerTrack : NSObject
@property (nonatomic, readonly) id URI;
@property (nonatomic, readonly) id artistURI;
@property (nonatomic, readonly) NSString *artistName;
@property (nonatomic, readonly) NSString *trackTitle;
// Every credited artist: artist_uri and artist_name, then artist_uri:1, artist_name:1 and on.
@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *metadata;
// Where the track came from in the tracks to come: the album or playlist, a hand queue, autoplay
// (Shared/Player/SleepTimer.m reads it).
@property (nonatomic, readonly, copy) NSString *provider;
// The core's id of the track's place in the list (Shared/Player/DJQueue.x tells the DJ's pages apart by it).
@property (nonatomic, readonly, copy) NSString *UID;
@end

@interface SPTPlayerOptions : NSObject
@property (nonatomic, readonly) BOOL shufflingContext;
@property (nonatomic, readonly) BOOL repeatingContext;
@property (nonatomic, readonly) BOOL repeatingTrack;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSString *> *modes;   // "jam" is "off" outside one
@end

// What Spotify refuses for what plays (a radio, a Free account, another device): the reasons, none where it allows the
// change. With Spoof Premium on, Shared/AdBlock/RadioModes.m leaves out those it gets around.
@interface SPTPlayerRestrictions : NSObject
@property (nonatomic, readonly, copy) NSSet<NSString *> *disallowTogglingShuffleReasons;
@property (nonatomic, readonly, copy) NSSet<NSString *> *disallowTogglingRepeatContextReasons;
@property (nonatomic, readonly, copy) NSSet<NSString *> *disallowTogglingRepeatTrackReasons;
@property (nonatomic, readonly) BOOL disallowSkippingToNextTrack, disallowSetQueue, disallowSeeking;
@end

// Spotify's own sleep timer as the player core reports it: es_sleep_timer.proto's oneof, which the state
// builder maps (hasSleepTimer, then setSleepTimer:) to type 0 none, 1 at `timestamp` (the proto's ms since
// 1970), 2 at the end of the track (Shared/Player/SpotifySleepTimer.m reads it).
@interface SPTSleepTimer : NSObject
@property (nonatomic, readonly) NSUInteger type;
@property (nonatomic, readonly) NSDate *timestamp;
@end

// Which page a play command came from.
@interface SPTPlayOrigin : NSObject
@property (nonatomic, readonly, copy) NSString *featureIdentifier;
@end

@interface SPTPlayerState : NSObject
@property (nonatomic, readonly) SPTPlayOrigin *playOrigin;
@property (nonatomic, readonly) SPTPlayerTrack *track;
// Nil while the core reports none.
@property (nonatomic, readonly) SPTSleepTimer *sleepTimer;
@property (nonatomic, readonly) id contextURI;
@property (nonatomic, readonly, copy) NSDictionary *contextMetadata;
@property (nonatomic, readonly) SPTPlayerOptions *options;
@property (nonatomic, readonly) SPTPlayerRestrictions *restrictions;
@property (nonatomic, readonly) BOOL isPaused;
@property (nonatomic, readonly) BOOL isPlaying;
@property (nonatomic, readonly) BOOL isLoading;
@property (nonatomic, readonly) BOOL isBuffering;   // not on every version: ask respondsToSelector: first
// Seconds. position runs on from positionAsOfTimestamp by the time elapsed since timestamp, when the player reported.
@property (nonatomic, readonly) double position;
@property (nonatomic, readonly) double positionAsOfTimestamp;
@property (nonatomic, readonly) NSDate *timestamp;
// What position runs on at: 1, or Speed and pitch's speed (Shared/Player/SpeedPitch.x hooks it).
@property (nonatomic, readonly) double playbackSpeed;
// The track's length, in the same unit as position.
@property (nonatomic, readonly) double duration;
// The tracks to come and the ones played, nearest first; SPTPlayerTrack each, read with a type check.
@property (nonatomic, readonly) NSArray *future;
@property (nonatomic, readonly) NSArray *reverse;
@end

@protocol SPTPlayer <NSObject>
@property (nonatomic, readonly) SPTPlayerState *state;
- (void)addPlayerObserver:(id)observer;
- (void)seekTo:(double)seconds;
// The commands below take Spotify's options object, nil for the defaults, and return the command's
// pending result.
- (id)pause:(id)options;
- (id)resume:(id)options;
- (id)skipToNextTrackWithOptions:(id)options;
- (id)skipToPreviousTrackWithOptions:(id)options;
// Skips ahead to `track`, one of the state's future tracks.
- (id)skipToNextTrackWithOptions:(id)options track:(SPTPlayerTrack *)track;
- (id)setShufflingContext:(BOOL)on;
- (id)setRepeatingContext:(BOOL)on;
- (id)setRepeatingTrack:(BOOL)on;
@end

@protocol SGPlayerSleepTimerControl
- (void)setSleepTimer:(NSUInteger)type durationSeconds:(id)seconds options:(id)options loggingParams:(id)logging;
@end
