// This is the recording: PlayerState's observer is told
// when the track or playing changes, never the position, so a play's length is the wall-clock time it
// spent playing, and it is written down when the next track takes over.
//
// ponytail: a track on repeat one never changes the state's track, so its replays are not counted, and a
// play cut off by Spotify being killed is lost; position polling would catch both.
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/EpisodeStep.h"
#import "ListeningStats.h"
#import "SGPlayLog.h"
#import "SGOtherPlays.h"

SGPlayLog *SGListeningLog(void) {
    static SGPlayLog *log;
    if (!log) {
        NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        log = [[SGPlayLog alloc] initWithPath:[support stringByAppendingPathComponent:@"Vitrine/Listening.tsv"]];
        log.others = [[SGOtherPlays alloc] initWithPath:[support stringByAppendingPathComponent:@"Vitrine/OtherDevices.tsv"]];
        log.countsOthers = ^{ return SGListeningCountsOthers(); };
        // Read once for the stats page, the whole history (an imported export can be years of plays) would stay
        // in memory for the rest of the launch. In the background, or when iOS runs low, it goes; the page reads
        // the file again when it next asks. Both are posted on main, where the log is used.
        for (NSNotificationName name in @[UIApplicationDidEnterBackgroundNotification, UIApplicationDidReceiveMemoryWarningNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                dispatch_async(dispatch_get_main_queue(), ^{ [log forget]; });
            }];
        }
    }
    return log;
}

SGPlayLog *SGListeningChosenLog(void) {
    static SGPlayLog *log;
    if (!log) {
        NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        log = [[SGPlayLog alloc] initWithPath:[support stringByAppendingPathComponent:@"Vitrine/Chosen.tsv"]];
    }
    return log;
}

static NSString *stringIn(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

@interface SGPlayRecorder : NSObject <SGPlayerStateObserver>
@end

@implementation SGPlayRecorder {
    SGPlay *_play;
    double _duration, _listened, _speed;
    CFAbsoluteTime _since;   // when it started playing, 0 while it is not
    BOOL _here;              // it sounded with no other device playing
}

// Songs and local files; not ads, episodes or the silence between.
static BOOL isMusic(NSString *uri) {
    return [uri hasPrefix:@"spotify:track:"] || [uri hasPrefix:@"spotify:local:"];
}

// The metadata can come after the track does, so what is missing is filled in on every report.
- (void)fill:(SPTPlayerState *)state {
    SPTPlayerTrack *track = state.track;
    NSDictionary *metadata = [track respondsToSelector:@selector(metadata)] ? track.metadata : nil;
    if (!_play.title.length) _play.title = stringIn(track.trackTitle) ?: stringIn(metadata[@"title"]) ?: @"";
    if (!_play.artist.length) _play.artist = stringIn(metadata[@"artist_name"]) ?: stringIn(track.artistName) ?: @"";
    if (!_play.album.length) _play.album = stringIn(metadata[@"album_title"]) ?: @"";
    if (_duration <= 0) _duration = state.duration;
}

// The play ends when its sound last stopped, not when the next track takes over, which after a pause can be days
// later, and would put it in the wrong week and past the 90 s by which an import knows it.
- (void)count:(CFAbsoluteTime)now {
    if (_since) {
        double elapsed = now - _since, heard = SGPlayHeard(elapsed, _duration, _speed);
        _listened += heard;
        _play.end = (int64_t)time(NULL) - (int64_t)(elapsed - heard);
    }
    _since = 0;
}

static void leftAt(int64_t at) {
    [SGListeningLog() withOthers:^BOOL(SGOtherPlays *others) {
        [others leftAt:at];
        return NO;
    } then:nil];
}

// Another song takes over now, or Spotify exits. Spotify's list will have this song at this moment. A play that ended now
// is known by its end; for one that did not count here, or was paused last, the moment is kept. Not for a song that only
// played on another device: that one is the list's to tell of, however little of it was seen here.
- (void)finish {
    int64_t now = (int64_t)time(NULL);
    BOOL counts = _play && _play.title.length && _play.artist.length && SGPlayCounts(_listened, _duration) && SGEnabled(SGKeyListeningStats);
    if (_play && SGListeningCountsOthers() && (!counts || now > _play.end + 1) && _here) {
        leftAt(now);
    }
    if (counts) {
        _play.ms = (int64_t)(_listened * 1000);
        [SGListeningLog() record:_play];
    }
    _play = nil;
}

// Whether the song is heard. One that Spotify does not get to play stays "playing", and buffers.
static BOOL sounds(SPTPlayerState *state) {
    if (!state.isPlaying || state.isPaused) return NO;
    if ([state respondsToSelector:@selector(isLoading)] && state.isLoading) return NO;
    return ![state respondsToSelector:@selector(isBuffering)] || !state.isBuffering;
}

- (void)start:(SPTPlayerState *)state at:(CFAbsoluteTime)now {
    if (!SGPlaysElsewhere()) _here = YES;
    _since = now;
    _speed = state.playbackSpeed;
}

// A seek back or a repeat starts a new stretch, so the cap on one does not cut a song heard more than once through.
// That buffering begins or ends is told only here.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (![SGURIString(state.track.URI) isEqualToString:_play.uri]) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    [self count:now];
    if (sounds(state)) [self start:state at:now];
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (!SGEnabled(SGKeyListeningStats)) {
        _play = nil;
        _since = 0;
        return;
    }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    [self count:now];
    NSString *uri = SGURIString(state.track.URI);
    if (![uri isEqualToString:_play.uri]) {
        [self finish];
        if (isMusic(uri)) {
            _play = [SGPlay new];
            _play.uri = uri;
            _duration = _listened = 0;
            _here = NO;
        }
    }
    if (!_play) return;
    [self fill:state];
    if (sounds(state)) [self start:state at:now];
}

- (void)forget {
    _play = nil;
    _since = 0;
    [self playerStateDidChange:SGPlayerState()];
}

- (void)terminate {
    [self count:CFAbsoluteTimeGetCurrent()];
    [self finish];
    // The process exits when this returns, before a queued write would run.
    [SGListeningLog() flush];
}

@end

static SGPlayRecorder *sg_recorder;

void SGListeningForgetPlay(void) {
    [sg_recorder forget];
}

void SGListeningReplayed(int64_t at) {
    if (SGEnabled(SGKeyListeningStats) && SGListeningCountsOthers()) leftAt(at);
}

%ctor {
    SGPlayRecorder *recorder = sg_recorder = [SGPlayRecorder new];
    SGAddPlayerStateObserver(recorder);
    for (NSNotificationName name in @[UIApplicationWillTerminateNotification, SGWillRestartNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:recorder selector:@selector(terminate) name:name object:nil];
    }
}
