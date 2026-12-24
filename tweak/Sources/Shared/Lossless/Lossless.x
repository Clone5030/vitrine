// Anchors the playing track's lossless file again whenever the anchor stops holding: a new track, a seek, a resume.
// Only at normal speed, with Karaoke off and Stage off or changing nothing; anything else leaves Spotify's own sound.
#import "Core/SGCore.h"
#import <objc/runtime.h>
#import "Shared/Player/PlayerState.h"
#import "Shared/Sing/Sing.h"
#import "Shared/Player/SpeedPitch.h"
#import "SGLossless.h"
#import "SGLosslessStore.h"
#import "LosslessQuality.h"
#import "Shared/SpotifyPrefs/SpotifyPrefs.h"

static const int kTries = 3;            // failed anchors in a row before waiting for the next change of source
static const double kRetrySeconds = 2;
// The store's lookups read the folder and open untagged files, so they run here, one at a time.
static dispatch_queue_t sg_storeQueue;

@interface SGLosslessCoordinator : NSObject <SGPlayerStateObserver>
@end

@implementation SGLosslessCoordinator {
    NSString *_track, *_path;
    BOOL _busy, _looked, _looking, _nextLooking;
    BOOL _lowers;   // the quality last asked for, which is set off main
    NSString *_next, *_nextPath;
    NSMutableDictionary<NSString *, NSString *> *_refused;   // track -> the file given up on for it, this session
    NSTimer *_ticker;
    NSDate *_folderChanged;
    double _folderCheckedAt;
    int _failures;
    uint64_t _gaveUpEpoch;
    double _retryAt;
}

// Position reports are not change callbacks, and a seek or resume shows only in the source's epoch: while
// Spotify plays, a tick each second catches those, and a file that arrives while the song before plays.
- (void)playerStateDidChange:(SPTPlayerState *)state {
    BOOL playing = state.isPlaying && !state.isPaused;
    if (playing && !_ticker) {
        _ticker = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) { [self tick]; }];
        _ticker.tolerance = 0.2;
    } else if (!playing) {
        [_ticker invalidate];
        _ticker = nil;
    }
    [self tick];
}

- (void)tick {
    SPTPlayerState *state = SGPlayerState();
    NSString *track = SGURIString(state.track.URI);
    if (![track isEqualToString:_track]) {
        if (_path) SGLosslessStop(YES);
        _track = track;
        _path = nil;
        _looked = NO;
        _failures = 0;
        _gaveUpEpoch = 0;
    }
    // A track's first report can come before its title and length: look again until both are known.
    if (track && !_looked && !_looking) {
        _looking = YES;
        NSString *title = state.track.trackTitle ?: @"";
        double duration = state.duration;
        dispatch_async(sg_storeQueue, ^{
            NSString *path = SGLosslessStoreFile(track, title, duration);
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_looking = NO;
                if ([track isEqualToString:self->_track]) {
                    self->_path = path;
                    self->_looked = path || (title.length && duration > 0);
                    // Not looked yet: the next tick looks again, not this one.
                    if (!self->_looked) return;
                    SGLog(@"lossless: %@ (%.1f s): %@", track, duration, path ? [NSString stringWithFormat:@"a .%@ file", path.pathExtension] : @"no file");
                }
                [self tick];
            });
        });
    }
    // Spotify fetches a song as it starts, so its quality is set while the one before plays.
    id future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    id upcoming = [future isKindOfClass:NSArray.class] ? [(NSArray *)future firstObject] : nil;
    SPTPlayerTrack *next = [upcoming isKindOfClass:objc_getClass("SPTPlayerTrack")] ? upcoming : nil;
    NSString *nextURI = SGURIString(next.URI);
    // Again when the next track or folder changes (off main): a file can arrive while the song before plays.
    BOOL trackChanged = (nextURI != _next && ![nextURI isEqualToString:_next]);
    double now = CFAbsoluteTimeGetCurrent();
    if (!_nextLooking && (trackChanged || (nextURI && now - _folderCheckedAt >= 2.5))) {
        _next = nextURI;
        _folderCheckedAt = now;
        if (trackChanged) _nextPath = nil;
        if (nextURI) {
            // Spotify's quality stays as it is until the answer is in; a tick then sets it.
            _nextLooking = YES;
            NSString *title = next.trackTitle ?: @"";
            // In milliseconds. Without it only a file proven before counts: a title alone can be another song's.
            id length = next.metadata[@"duration"];
            double duration = [length respondsToSelector:@selector(doubleValue)] && [length doubleValue] > 0 ? [length doubleValue] / 1000 : 0;
            NSDate *prevChanged = _folderChanged;
            NSString *prevPath = _nextPath;
            dispatch_async(sg_storeQueue, ^{
                NSDate *changed = [NSFileManager.defaultManager attributesOfItemAtPath:SGLosslessStoreDirectory() error:NULL].fileModificationDate;
                BOOL sameFolder = !trackChanged && (changed == prevChanged || [changed isEqualToDate:prevChanged]);
                NSString *path = sameFolder ? prevPath : SGLosslessStoreFile(nextURI, title, duration);
                dispatch_async(dispatch_get_main_queue(), ^{
                    self->_nextLooking = NO;
                    self->_folderCheckedAt = CFAbsoluteTimeGetCurrent();
                    if (!sameFolder) self->_folderChanged = changed;
                    if (nextURI == self->_next || [nextURI isEqualToString:self->_next]) {
                        self->_nextPath = path;
                    }
                    if (!sameFolder || trackChanged) [self tick];
                });
            });
        }
    }
    // Away from 1x or with Karaoke on no file plays, so Spotify's own sound keeps its quality. With Stage on a file may
    // play and stop in mid-song, at the first part dragged, so what is heard from there keeps it too.
    BOOL nextPlays = _nextPath && ![_refused[_next] isEqualToString:_nextPath];
    BOOL lower = nextPlays && SGPlayerSpeed() == 1 && !SGSingRuns();
    if (!_nextLooking && (lower != _lowers || lower != SGLosslessQualityLowered())) {
        _lowers = lower;
        dispatch_async(SGSpotifyPreferencesQueue(), ^{ SGLosslessLowerQuality(lower); });
    }

    if (!_path || _busy || SGLosslessPlaying()) return;
    if (!state.isPlaying || state.isPaused || fabs(state.playbackSpeed - 1) > 0.001 || SGSingChangesSound()) return;
    uint64_t epoch = SGPlayerSourceEpoch();
    if (_gaveUpEpoch && _gaveUpEpoch == epoch) return;
    if (now < _retryAt) return;

    _busy = YES;
    NSString *path = _path;
    double hint = state.position;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *error;
        NSDictionary *anchored = SGLosslessAnchor(path, hint, &error);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            if (![track isEqualToString:self->_track]) return;
            if (anchored) {
                self->_failures = 0;
                [self->_refused removeObjectForKey:track];
                dispatch_async(sg_storeQueue, ^{
                    SGLosslessStoreRemember(track, path);
                });
                SGLog(@"lossless: playing the file from %.2f s", [anchored[@"file_seconds"] doubleValue]);
                return;
            }
            self->_retryAt = CFAbsoluteTimeGetCurrent() + kRetrySeconds;
            // A seek or a pause cut the try short: it says nothing about the file.
            if (SGPlayerSourceEpoch() != epoch) {
                SGLog(@"lossless: no anchor, the source changed (%@)", error);
                return;
            }
            if (++self->_failures >= kTries) {
                self->_failures = 0;
                self->_gaveUpEpoch = SGPlayerSourceEpoch();
                if (!self->_refused) self->_refused = [NSMutableDictionary dictionary];
                self->_refused[track] = path;
                SGLog(@"lossless: gave up on the file until the source changes: %@", error);
            } else {
                SGLog(@"lossless: no anchor (%@)", error);
            }
        });
    });
}
@end

%ctor {
    if (!SGHidden(SGKeyLossless)) return;
    sg_storeQueue = dispatch_queue_create("spotifyglass.lossless.store", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    dispatch_async(dispatch_get_main_queue(), ^{
        static SGLosslessCoordinator *coordinator;
        coordinator = [SGLosslessCoordinator new];
        SGAddPlayerStateObserver(coordinator);
    });
}
