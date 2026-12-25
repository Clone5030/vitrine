// SleepTimer.m on the Mac, over a player stood in for: the fade's curve and its length (the Fade out choice,
// per mode), which track ends the album, and the timer itself in real time (a 2 s timer fades, pauses and
// gives the gain back a second later). Fails
// with the checks that did not hold.
//
//     ./build.sh
#import <Foundation/Foundation.h>
#import "Headers/SPTPlayer.h"
#import "Shared/Player/PodcastChapters.h"
#import "Shared/Player/EpisodeStep.h"
#import "Shared/Player/SleepTimer.h"
#import "Shared/Player/PlayerState.h"
#import "Core/SGPrefs.h"

@interface SPTPlayerTrack ()
@property (nonatomic, readwrite) id URI;
@property (nonatomic, readwrite, copy) NSString *provider;
@property (nonatomic, readwrite) NSDictionary<NSString *, NSString *> *metadata;
@property (nonatomic, readwrite) NSString *trackTitle;
@end
@implementation SPTPlayerTrack
@end

@interface SPTPlayerOptions ()
@property (nonatomic, readwrite) BOOL repeatingContext;
@property (nonatomic, readwrite) BOOL repeatingTrack;
@end
@implementation SPTPlayerOptions
@end

@interface SPTSleepTimer ()
@property (nonatomic, readwrite) NSUInteger type;
@property (nonatomic, readwrite) NSDate *timestamp;
@end
@implementation SPTSleepTimer
@end

@interface SPTPlayerState ()
@property (nonatomic, readwrite) SPTPlayerTrack *track;
@property (nonatomic, readwrite) id contextURI;
@property (nonatomic, readwrite) SPTPlayerOptions *options;
@property (nonatomic, readwrite) BOOL isPaused;
@property (nonatomic, readwrite) BOOL isPlaying;
@property (nonatomic, readwrite) SPTSleepTimer *sleepTimer;
@property (nonatomic, readwrite) double playbackSpeed;
@property (nonatomic, readwrite) double duration;
@property (nonatomic, readwrite) double position;
@property (nonatomic, readwrite) double positionAsOfTimestamp;
@property (nonatomic, readwrite) NSArray *future;
@property (nonatomic, readwrite) NSArray *reverse;
@end
static NSInteger sg_positionMs = -1;
@implementation SPTPlayerState
- (double)position { return sg_positionMs >= 0 ? sg_positionMs / 1000.0 : _position; }
- (double)positionAsOfTimestamp { return sg_positionMs >= 0 ? sg_positionMs / 1000.0 : _positionAsOfTimestamp; }
@end

// The player: its state, and the pauses asked of it.
@interface MockPlayer : NSObject
@property (nonatomic) SPTPlayerState *state;
@property (nonatomic) NSInteger pauses;
@end
@implementation MockPlayer
- (id)pause:(id)options {
    self.pauses++;
    self.state.isPaused = YES;
    self.state.isPlaying = NO;
    return nil;
}
- (id)setRepeatingContext:(BOOL)on {
    self.state.options.repeatingContext = on;
    return nil;
}
@end

// The timers' player state observers (SpotifySleepTimer.m's, and SleepTimer.m's that brings a check back), and Spotify's own Fade out flag as forced (nil for not).
static NSMutableArray<id<SGPlayerStateObserver>> *sg_observers;
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {
    if (!sg_observers) sg_observers = [NSMutableArray array];
    [sg_observers addObject:observer];
}
static NSNumber *sg_spotifyFadeForced;
id SGForcedFlagValue(NSString *key) {
    return [key isEqualToString:@"ios-feature-sleeptimer.enable_fade_out"] ? sg_spotifyFadeForced : nil;
}

// EpisodeStep.m's, checked with the timers in harness/episode-step.
void SGEpisodeTimerSet(SPTPlayerState *state) {}
void SGEpisodeTimerEnded(void) {}

static MockPlayer *sg_player;
NSString *const SGDJMark = @"spotify:internal:vitrine-dj:";
static float sg_gain = 1;
// The Fade out choice as stored, nil for none picked.
static NSNumber *sg_fadeChoice;

NSInteger SGInt(NSString *key, NSInteger fallback) {
    return [key isEqualToString:SGKeySleepTimerFade] && sg_fadeChoice ? sg_fadeChoice.integerValue : fallback;
}
// The curve over a one minute fade, the one the timer checks below run with.
static float SGSleepTimerGainAt(NSTimeInterval left) {
    return SGSleepTimerGain(left, 60);
}

NSNotificationName const SGPodcastChaptersDidLoadNotification = @"SGPodcastChaptersDidLoadNotification";
@implementation SGPodcastChapter
@end
static NSMutableDictionary<NSString *, NSArray<SGPodcastChapter *> *> *sg_chaptersByURI;
static NSMutableSet<NSString *> *sg_failedChapters;
NSArray<SGPodcastChapter *> *SGPodcastChaptersForURI(NSString *episodeURI) {
    return sg_chaptersByURI[episodeURI];
}
BOOL SGPodcastChaptersFailedForURI(NSString *episodeURI) {
    return [sg_failedChapters containsObject:episodeURI];
}
void SGPodcastChaptersPrefetch(NSString *episodeURI) { (void)episodeURI; }
SGPodcastChapter *SGPodcastChapterAt(SPTPlayerState *state, NSInteger positionMs) {
    NSString *uri = SGURIString(state.track.URI);
    NSArray<SGPodcastChapter *> *chapters = sg_chaptersByURI[uri];
    for (SGPodcastChapter *ch in chapters ?: @[]) {
        if (ch.startMs <= positionMs && positionMs < ch.endMs) return ch;
    }
    return nil;
}
void SGPodcastChapterTrace(NSString *format, ...) { (void)format; }
static SGPodcastChapter *chapter(NSString *title, NSInteger startMs, NSInteger endMs) {
    SGPodcastChapter *ch = [SGPodcastChapter new];
    ch.title = title;
    ch.startMs = startMs;
    ch.endMs = endMs;
    return ch;
}

NSInteger SGKaraokePositionMs(void) { return sg_positionMs; }
// How often the player or its state was asked for: SpotifySleepTimer.m's check asks four times a second.
static NSInteger sg_playerAsks;
static BOOL sg_hideKaraokePlayer;
static SPTPlayerState *sg_reportedState;
id SGKaraokePlayer(void) { sg_playerAsks++; return sg_hideKaraokePlayer ? nil : sg_player; }
id SGPlayer(void) { return sg_player; }
SPTPlayerState *SGPlayerState(void) { sg_playerAsks++; return sg_reportedState ?: sg_player.state; }
void SGPlayerSetGain(float gain) { sg_gain = gain; }
NSString *SGURIString(id uri) {
    if ([uri isKindOfClass:NSString.class]) return uri;
    if ([uri isKindOfClass:NSURL.class]) return ((NSURL *)uri).absoluteString;
    return nil;
}

static int sg_failures;
#define CHECK(condition, what) do { \
    BOOL held = (condition); \
    if (!held) sg_failures++; \
    printf("%s  %s\n", held ? "ok  " : "FAIL", what); \
} while (0)

static SPTPlayerTrack *track(NSString *name, NSString *provider, NSDictionary *metadata) {
    SPTPlayerTrack *track = [SPTPlayerTrack new];
    track.URI = [NSURL URLWithString:[@"spotify:track:" stringByAppendingString:name]];
    track.trackTitle = name;
    track.provider = provider;
    track.metadata = metadata ?: @{};
    return track;
}

static SPTPlayerState *state(SPTPlayerTrack *playing, NSArray *future, NSArray *reverse, BOOL repeating) {
    SPTPlayerState *state = [SPTPlayerState new];
    state.track = playing;
    state.contextURI = @"spotify:album:one";
    state.options = [SPTPlayerOptions new];
    state.options.repeatingContext = repeating;
    state.duration = 100;
    state.future = future;
    state.reverse = reverse;
    return state;
}

// Spotify's own timer as its state reports it: type 1 at `seconds` from now, 2 at the end of the track.
static SPTSleepTimer *spotifyTimer(NSUInteger type, NSTimeInterval seconds) {
    SPTSleepTimer *timer = [SPTSleepTimer new];
    timer.type = type;
    if (type == 1) timer.timestamp = [NSDate dateWithTimeIntervalSinceNow:seconds];
    return timer;
}

// The core reports a new state with every change, the timer's too: told to the observer before the wait.
static void runFor(NSTimeInterval seconds) {
    for (id<SGPlayerStateObserver> observer in sg_observers.copy) [observer playerStateDidReport:sg_player.state];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static BOOL near(float a, float b) {
    return fabsf(a - b) < 0.0005f;
}

int main(void) {
    @autoreleasepool {
        // The fade.
        CHECK(SGSleepTimerGainAt(120) == 1 && SGSleepTimerGainAt(60) == 1, "gain is 1 until the last minute");
        CHECK(near(SGSleepTimerGainAt(30), 0.0316f), "halfway through the minute it is 30 dB down");
        CHECK(near(SGSleepTimerGainAt(0), 0.001f) && near(SGSleepTimerGainAt(-3), 0.001f), "at the end it is 60 dB down");
        BOOL falls = YES;
        for (int left = 59; left > 0; left--) falls = falls && SGSleepTimerGainAt(left) < SGSleepTimerGainAt(left + 1);
        CHECK(falls, "it falls every second of the minute");
        BOOL ends = YES;
        for (NSNumber *fade in @[@10, @30, @60, @120]) {
            NSTimeInterval f = fade.doubleValue;
            ends = ends && SGSleepTimerGain(f, f) == 1 && SGSleepTimerGain(f + 5, f) == 1 && near(SGSleepTimerGain(0, f), 0.001f)
                && near(SGSleepTimerGain(f / 2, f), 0.0316f);
        }
        CHECK(ends, "each fade length: 1 at its start, 30 dB down halfway, 60 dB at the end");
        CHECK(SGSleepTimerGain(0, 0) == 1 && SGSleepTimerGain(5, 0) == 1, "fade Off: 1 all the way");

        // How long the next check waits.
        CHECK(SGSleepTimerWait(20, 30, NO) == 0.25 && SGSleepTimerWait(30.9, 30, YES) == 0.25, "in the fade, or a second from it: checked four times a second");
        CHECK(SGSleepTimerWait(60, 30, NO) == 5 && SGSleepTimerWait(60, 30, YES) == 5 && SGSleepTimerWait(-1, 30, YES) == 5, "nearing it, or not in sight: every 5 s");
        CHECK(SGSleepTimerWait(3600, 30, NO) == 3600 - 130 && SGSleepTimerWait(3600, 30, YES) == 5, "a time an hour off: not before the longest fade could start");

        // The choice.
        CHECK(SGSleepTimerFadeChoice() == 2 && SGSleepTimerFade() == 30, "none picked: 30 s");
        NSArray *lengths = @[@0, @10, @30, @60, @120];
        BOOL picks = SGSleepTimerFadeNames().count == lengths.count;
        for (NSInteger i = 0; i < (NSInteger)lengths.count; i++) {
            sg_fadeChoice = @(i);
            picks = picks && SGSleepTimerFade() == [lengths[i] doubleValue];
        }
        CHECK(picks, "Off, 10 s, 30 s, 1 minute, 2 minutes read as 0, 10, 30, 60, 120 s");
        sg_fadeChoice = @9;
        CHECK(SGSleepTimerFade() == 30, "a choice out of range: 30 s");
        sg_fadeChoice = @3;

        // Which track ends the album.
        SPTPlayerTrack *a = track(@"a", @"context", nil), *b = track(@"b", @"context", nil), *c = track(@"c", @"context", nil);
        SPTPlayerTrack *queued = track(@"q", @"queue", nil), *queuedByKey = track(@"k", nil, @{@"is_queued": @"true"});
        SPTPlayerTrack *autoplay = track(@"r", @"autoplay", nil), *autoplayByKey = track(@"s", nil, @{@"autoplay.is_autoplay": @"true"});
        SPTPlayerTrack *unknown = track(@"u", nil, nil);
        CHECK(!SGSleepTimerOnLastOfContext(state(b, @[c], @[a], NO)), "a track of the album to come: not the last");
        CHECK(SGSleepTimerOnLastOfContext(state(c, @[], @[a, b], NO)), "nothing to come: the last");
        CHECK(SGSleepTimerOnLastOfContext(state(c, @[queued, queuedByKey], @[a, b], NO)), "only tracks queued by hand to come: the last");
        CHECK(SGSleepTimerOnLastOfContext(state(c, @[autoplay, autoplayByKey], @[a, b], NO)), "only autoplay's to come: the last");
        CHECK(!SGSleepTimerOnLastOfContext(state(b, @[queued, c, autoplay], @[a], NO)), "a queued track, then the album's: not the last");
        CHECK(!SGSleepTimerOnLastOfContext(state(b, @[unknown], @[a], NO)), "a track that names no provider counts as the album's");
        CHECK(!SGSleepTimerOnLastOfContext(state(a, @[b, c, a], @[c, b, a], YES)), "repeating, tracks not yet played listed before this one: not the last");
        SPTPlayerState *one = state(b, @[c], @[a], YES);
        one.options.repeatingTrack = YES;
        CHECK(SGSleepTimerOnLastOfContext(one), "the track itself repeating: the last");
        CHECK(!SGSleepTimerOnLastOfContext(state(c, @[a, b], @[b, a], NO)), "not repeating, a track played before to come: not the last");
        CHECK(!SGSleepTimerOnLastOfContext(state(b, @[@"not a track", c], @[a], NO)), "what is not a track is skipped");
        SPTPlayerTrack *delimiter = track(@"x", @"context", @{@"hidden": @"true"});
        delimiter.URI = [NSURL URLWithString:@"spotify:delimiter"];
        CHECK(SGSleepTimerOnLastOfContext(state(c, @[delimiter, a, b], @[a, b], NO)), "the context's delimiter, the album again past it: the last");
        CHECK(SGSleepTimerOnLastOfContext(state(c, @[delimiter, autoplay], @[a, b], NO)), "the delimiter, then autoplay's: the last");
        CHECK(!SGSleepTimerOnLastOfContext(state(b, @[c, delimiter, a], @[a], NO)), "a track of the album before the delimiter: not the last");

        // The timer, in real time.
        sg_player = [MockPlayer new];
        sg_player.state = state(a, @[b, c], @[], NO);
        sg_positionMs = 10000;
        SGSetSleepTimer(SGSleepTimerAtTime, 2);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerAtTime && SGSleepTimerEnd() != nil, "a 2 s timer is set");
        CHECK(sg_gain < SGSleepTimerGainAt(2.1) && sg_gain > SGSleepTimerGainAt(1.9), "a timer inside the last minute starts faded");
        runFor(1);
        CHECK(sg_player.pauses == 0 && sg_gain < 0.002f, "a second on, still playing, quieter");
        runFor(1.4);
        CHECK(sg_player.pauses == 1 && SGSleepTimerCurrentMode() == SGSleepTimerOff && !SGSleepTimerEnd(), "at its end it paused and is off");
        CHECK(sg_gain < 0.002f, "the gain stays down while the pause lands");
        runFor(1.2);
        CHECK(sg_gain == 1, "a second after the pause the gain is back");

        sg_player.state = state(a, @[b, c], @[], NO);
        SGSetSleepTimer(SGSleepTimerAtTime, 30);
        CHECK(near(sg_gain, SGSleepTimerGainAt(30)), "30 s to go: 30 dB down");
        SGSleepTimerAdd(15 * 60);
        CHECK(fabs(SGSleepTimerEnd().timeIntervalSinceNow - 930) < 1 && sg_gain == 1, "15 minutes more: the end moves on and the gain is back");
        SGSetSleepTimer(SGSleepTimerOff, 0);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerOff && sg_gain == 1, "canceled");
        SGSleepTimerAdd(15 * 60);
        CHECK(fabs(SGSleepTimerEnd().timeIntervalSinceNow - 900) < 1, "15 minutes more with none set: 15 minutes from now");
        SGSetSleepTimer(SGSleepTimerOff, 0);

        // The end of the track.
        sg_positionMs = 70000;
        SGSetSleepTimer(SGSleepTimerEndOfTrack, 0);
        CHECK(!SGSleepTimerEnd() && near(sg_gain, SGSleepTimerGainAt(30)), "end of track, 30 s left: 30 dB down");
        sg_positionMs = 99700;
        runFor(0.4);
        CHECK(sg_player.pauses == 2 && SGSleepTimerCurrentMode() == SGSleepTimerOff, "end of track: paused just before the end");
        sg_player.state = state(a, @[b, c], @[], NO);
        sg_positionMs = 5000;
        SGSetSleepTimer(SGSleepTimerEndOfTrack, 0);
        CHECK(sg_gain == 1, "end of track, more than a minute left: full volume");
        sg_player.state = state(b, @[c], @[a], NO);
        runFor(0.4);
        CHECK(sg_player.pauses == 3, "end of track, the next track already on: paused at once");
        sg_player.state = state(a, @[b, c], @[], NO);
        sg_player.state.isPaused = YES;
        sg_positionMs = 99900;
        SGSetSleepTimer(SGSleepTimerEndOfTrack, 0);
        CHECK(sg_player.pauses == 3 && SGSleepTimerCurrentMode() == SGSleepTimerOff, "up while paused: no pause sent, and off");
        runFor(1.2);

        // The end of the album.
        sg_player.state = state(b, @[c, autoplay], @[a], NO);
        sg_positionMs = 99800;
        SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfAlbum && sg_gain == 1 && sg_player.pauses == 3,
              "end of album, a track still to come: plays on at full volume past this track's end");
        sg_player.state = state(c, @[autoplay], @[a, b], NO);
        sg_positionMs = 70000;
        runFor(0.4);
        CHECK(sg_player.pauses == 3 && near(sg_gain, SGSleepTimerGainAt(30)), "on the last track, 30 s left: 30 dB down");
        sg_positionMs = 99700;
        runFor(0.4);
        CHECK(sg_player.pauses == 4 && SGSleepTimerCurrentMode() == SGSleepTimerOff, "end of album: paused just before the last track's end");
        sg_player.state = state(a, @[b, c], @[], NO);
        sg_positionMs = 1000;
        SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
        sg_player.state = state(autoplay, @[autoplayByKey], @[a, b, c], NO);
        runFor(0.4);
        CHECK(sg_player.pauses == 5, "end of album, autoplay playing already: paused at once");
        sg_player.state = state(a, @[b, c], @[], NO);
        SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
        sg_player.state = state(b, @[c], @[a], NO);
        sg_player.state.contextURI = @"spotify:playlist:other";
        runFor(0.4);
        CHECK(sg_player.pauses == 6, "end of album, another album or playlist on: paused at once");
        runFor(1.2);
        CHECK(sg_gain == 1, "and the gain is back after");

        // Repeat on: off while the timer waits, and on again once it is done, the pick canceled or changed.
        NSInteger paused = sg_player.pauses;
        sg_player.state = state(a, @[b, c, a], @[c, b, a], YES);
        sg_positionMs = 99900;
        SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
        CHECK(!sg_player.state.options.repeatingContext && sg_player.pauses == paused, "end of album, repeating: repeat is off and the first track plays on");
        sg_player.state = state(c, @[], @[b, a], NO);
        runFor(0.4);
        CHECK(sg_player.pauses == paused + 1 && sg_player.state.options.repeatingContext, "paused at the end of the round, repeat back on");
        for (NSNumber *next in @[@(SGSleepTimerOff), @(SGSleepTimerEndOfTrack)]) {
            sg_player.state = state(a, @[b, c, a], @[c, b, a], YES);
            sg_positionMs = 10000;
            SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
            SGSetSleepTimer(next.integerValue, 0);
            CHECK(sg_player.state.options.repeatingContext, next.integerValue ? "changed to end of track: repeat back on" : "canceled: repeat back on");
        }
        SGSetSleepTimer(SGSleepTimerOff, 0);
        sg_player.state = state(a, @[b, c, a], @[c, b, a], YES);
        SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
        NSString *stored = @"spotifyglass.sleepTimer.repeatHeld";
        CHECK([NSUserDefaults.standardUserDefaults boolForKey:stored], "while it waits, the next launch is told to turn repeat on");
        sg_player.state = state(a, @[b, c], @[], NO);
        sg_player.state.contextURI = @"spotify:internal:vitrine-dj:one";
        runFor(0.4);
        CHECK(!sg_player.state.options.repeatingContext && ![NSUserDefaults.standardUserDefaults boolForKey:stored], "the DJ started meanwhile: it stays without repeat");
        SGSetSleepTimer(SGSleepTimerOff, 0);
        sg_player.state = state(a, @[b, c], @[], NO);
        SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
        SGSetSleepTimer(SGSleepTimerOff, 0);
        CHECK(!sg_player.state.options.repeatingContext, "repeat off before: still off after");

        // The player's state lost for a moment, then back: no pause, and no jump in the sound.
        NSInteger before = sg_player.pauses;
        SPTPlayerState *(^lost)(NSString *) = ^SPTPlayerState *(NSString *what) {
            SPTPlayerState *known = state(c, @[], @[a, b], NO);
            if ([what isEqualToString:@"track"]) known.track = nil;
            if ([what isEqualToString:@"context"]) known.contextURI = nil;
            return [what isEqualToString:@"state"] ? nil : known;
        };
        for (NSNumber *mode in @[@(SGSleepTimerEndOfTrack), @(SGSleepTimerEndOfAlbum)]) {
            for (NSString *what in @[@"state", @"track", @"context"]) {
                NSString *name = [NSString stringWithFormat:@"end of %@, the %@ lost", mode.integerValue == SGSleepTimerEndOfTrack ? @"track" : @"album", what];
                sg_player.state = state(c, @[], @[a, b], NO);
                sg_positionMs = 70000;
                SGSetSleepTimer(mode.integerValue, 0);
                sg_player.state = lost(what);
                runFor(0.6);
                CHECK(sg_player.pauses == before && SGSleepTimerCurrentMode() == mode.integerValue && near(sg_gain, SGSleepTimerGainAt(30)),
                      [name stringByAppendingString:@" mid fade: plays on, the fade where it was"].UTF8String);
                sg_player.state = state(c, @[], @[a, b], NO);
                sg_positionMs = 99700;
                runFor(0.4);
                CHECK(sg_player.pauses == ++before && SGSleepTimerCurrentMode() == SGSleepTimerOff, [name stringByAppendingString:@", then back: paused at the end"].UTF8String);
                before = sg_player.pauses;
            }
            sg_player.state = nil;
            SGSetSleepTimer(mode.integerValue, 0);
            sg_player.state = state(c, @[], @[a, b], NO);
            sg_positionMs = 70000;
            runFor(0.4);
            CHECK(sg_player.pauses == before && SGSleepTimerCurrentMode() == mode.integerValue, "set while the state is lost: goes by the track and album that come back");
            SGSetSleepTimer(SGSleepTimerOff, 0);
            before = sg_player.pauses;
        }

        // The fade's length, per mode.
        sg_fadeChoice = @1;   // 10 s
        sg_player.state = state(a, @[b, c], @[], NO);
        sg_positionMs = 80000;
        SGSetSleepTimer(SGSleepTimerEndOfTrack, 0);
        CHECK(sg_gain == 1, "end of track, 10 s fade, 20 s left: full volume");
        sg_positionMs = 95000;
        runFor(0.4);
        CHECK(near(sg_gain, SGSleepTimerGain(5, 10)), "end of track, 10 s fade, 5 s left: 30 dB down");
        sg_fadeChoice = @4;   // 2 minutes, picked while it runs
        runFor(0.4);
        CHECK(near(sg_gain, SGSleepTimerGain(5, 100)), "2 minutes picked while it runs, on a 100 s track: the fade spans the track");
        sg_fadeChoice = @0;   // Off
        runFor(0.4);
        CHECK(sg_gain == 1, "Off picked while it runs: full volume");
        sg_positionMs = 99700;
        runFor(0.4);
        CHECK(sg_player.pauses == before + 1 && sg_gain == 1, "fade Off: paused at the end at full volume");
        runFor(1.2);

        sg_fadeChoice = @3;   // 1 minute
        sg_player.state = state(a, @[b, c], @[], NO);
        sg_player.state.duration = 20;
        sg_positionMs = 0;
        SGSetSleepTimer(SGSleepTimerEndOfTrack, 0);
        CHECK(sg_gain == 1, "end of track, a 20 s track and a 1 minute fade: full volume at its start");
        sg_positionMs = 10000;
        runFor(0.4);
        CHECK(near(sg_gain, SGSleepTimerGain(10, 20)) && near(sg_gain, 0.0316f), "halfway through it: 30 dB down, the fade spanning the track");
        SGSetSleepTimer(SGSleepTimerOff, 0);

        sg_player.state = state(c, @[], @[a, b], NO);
        sg_player.state.duration = 20;
        sg_positionMs = 10000;
        SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
        CHECK(near(sg_gain, 0.0316f), "end of album, its last track 20 s long, halfway: 30 dB down");
        SGSetSleepTimer(SGSleepTimerOff, 0);

        sg_fadeChoice = @2;   // 30 s
        SGSetSleepTimer(SGSleepTimerAtTime, 45);
        CHECK(sg_gain == 1, "a time, 30 s fade, 45 s to go: full volume");
        SGSetSleepTimer(SGSleepTimerAtTime, 15);
        CHECK(near(sg_gain, SGSleepTimerGain(15, 30)) && near(sg_gain, 0.0316f), "a time, 30 s fade, 15 s to go: 30 dB down");
        SGSetSleepTimer(SGSleepTimerOff, 0);
        CHECK(sg_gain == 1, "canceled: full volume");

        // Spotify's own timer (SpotifySleepTimer.m), read off the state; the core pauses, never the mod.
        CHECK(sg_observers.count > 0, "Spotify's timer: an observer of the player's state is added at load");
        sg_fadeChoice = @2;   // 30 s
        NSInteger pauses = sg_player.pauses;
        sg_player.state = state(a, @[b, c], @[], NO);
        sg_player.state.isPlaying = YES;
        for (id<SGPlayerStateObserver> observer in sg_observers.copy) [observer playerStateDidChange:sg_player.state];
        NSInteger asks = sg_playerAsks;
        runFor(0.6);
        CHECK(sg_gain == 1, "Spotify's: playing with no timer, full volume");
        CHECK(sg_playerAsks == asks, "Spotify's: playing with no timer, no check runs");
        sg_player.state.sleepTimer = spotifyTimer(1, 20);
        runFor(0.4);
        CHECK(sg_gain < SGSleepTimerGain(20.5, 30) && sg_gain > SGSleepTimerGain(19, 30), "Spotify's, at a time 20 s on: faded as 20 s into a 30 s fade");
        sg_player.state.sleepTimer = spotifyTimer(1, 15 * 60);
        runFor(0.4);
        CHECK(sg_gain == 1, "Spotify's moved 15 minutes on: the gain is back");
        sg_player.state.sleepTimer = spotifyTimer(1, 15);
        runFor(0.4);
        CHECK(sg_gain < 0.1f, "Spotify's 15 s on: 30 dB down or so");
        sg_player.state.sleepTimer = nil;
        runFor(0.4);
        CHECK(sg_gain == 1, "Spotify's canceled mid fade: the gain is back at once");

        sg_player.state.sleepTimer = spotifyTimer(1, 1.5);
        runFor(0.4);
        CHECK(sg_gain < 0.01f, "Spotify's 1.5 s on: nearly silent");
        runFor(1.5);
        CHECK(sg_gain < 0.002f && sg_player.pauses == pauses, "its time came: held down, and no pause from the mod");
        sg_player.state.isPaused = YES;   // the core pauses, the expired timer still in its state
        sg_player.state.isPlaying = NO;
        runFor(0.4);
        CHECK(sg_gain < 0.002f, "Spotify paused: still down while the pause lands");
        runFor(1.2);
        CHECK(sg_gain == 1, "a second after Spotify's pause the gain is back");
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        for (id<SGPlayerStateObserver> observer in sg_observers.copy) [observer playerStateDidChange:sg_player.state];
        runFor(0.4);
        CHECK(sg_gain == 1, "played again with the expired timer still reported: not faded again");
        sg_player.state.sleepTimer = nil;
        runFor(0.4);

        sg_player.state.sleepTimer = spotifyTimer(1, 1);
        runFor(0.5);
        sg_player.state.sleepTimer = nil;   // dropped at its end, before the pause
        runFor(0.4);
        CHECK(sg_gain < 0.002f, "Spotify's dropped at its end while still playing: held down");
        sg_player.state.isPaused = YES;
        sg_player.state.isPlaying = NO;
        runFor(1.6);
        CHECK(sg_gain == 1, "then paused: the gain is back a second later");

        sg_player.state = state(a, @[b, c], @[], NO);
        sg_player.state.isPlaying = YES;
        for (id<SGPlayerStateObserver> observer in sg_observers.copy) [observer playerStateDidChange:sg_player.state];
        sg_positionMs = 85000;
        sg_player.state.sleepTimer = spotifyTimer(2, 0);
        runFor(0.4);
        CHECK(near(sg_gain, SGSleepTimerGain(15, 30)), "Spotify's end of track, 15 s left of a 30 s fade: 30 dB down");
        sg_player.state = state(b, @[c], @[a], NO);
        sg_player.state.isPlaying = YES;
        sg_player.state.sleepTimer = spotifyTimer(2, 0);
        sg_positionMs = 1000;
        runFor(0.4);
        CHECK(sg_gain == 1, "skipped to another track with time to go: its end is the one now, full volume");
        sg_positionMs = 99500;
        runFor(0.4);
        CHECK(sg_gain < 0.002f, "half a second before that track's end: nearly silent");
        sg_player.state = state(c, @[], @[a, b], NO);   // the next track, the timer still reported
        sg_player.state.isPlaying = YES;
        sg_player.state.sleepTimer = spotifyTimer(2, 0);
        sg_positionMs = 0;
        runFor(0.4);
        CHECK(sg_gain < 0.002f && sg_player.pauses == pauses, "the track ended into the next: held down, no pause from the mod");
        sg_player.state.isPaused = YES;
        sg_player.state.isPlaying = NO;
        runFor(1.6);
        CHECK(sg_gain == 1, "Spotify paused: the gain is back");
        sg_player.state.sleepTimer = nil;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        for (id<SGPlayerStateObserver> observer in sg_observers.copy) [observer playerStateDidChange:sg_player.state];
        runFor(0.4);

        sg_player.state.duration = 20;
        sg_positionMs = 10000;
        sg_player.state.sleepTimer = spotifyTimer(2, 0);
        runFor(0.4);
        CHECK(near(sg_gain, 0.0316f), "Spotify's end of a 20 s track, halfway: the fade spans the track, 30 dB down");
        sg_player.state.sleepTimer = nil;
        runFor(0.4);

        sg_fadeChoice = @0;   // Off
        sg_player.state.sleepTimer = spotifyTimer(1, 5);
        runFor(0.4);
        CHECK(sg_gain == 1, "Spotify's with fade Off: full volume");
        sg_fadeChoice = @2;
        runFor(0.4);
        CHECK(sg_gain < 0.1f, "30 s picked while it runs: faded");
        sg_spotifyFadeForced = @YES;
        runFor(0.4);
        CHECK(sg_gain == 1, "Spotify's own Fade out forced on: the mod stands aside, full volume");
        sg_spotifyFadeForced = nil;
        sg_player.state.sleepTimer = nil;
        runFor(0.4);

        SGSetSleepTimer(SGSleepTimerAtTime, 300);
        sg_player.state.sleepTimer = spotifyTimer(1, 10);
        runFor(0.4);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerOff && sg_gain < 0.1f,
              "Spotify's timer started while the mod's ran: the mod's stops and Spotify's fades");
        sg_player.state.sleepTimer = nil;
        runFor(0.4);
        CHECK(sg_gain == 1 && sg_player.pauses == pauses, "and canceled: full volume; the mod sent no pause for Spotify's");

        // End of chapter (podcast episodes).
        sg_fadeChoice = @3; // 1 minute
        sg_chaptersByURI = [NSMutableDictionary dictionary];
        SPTPlayerTrack *ep = track(@"ep1", @"context", nil);
        ep.URI = [NSURL URLWithString:@"spotify:episode:ep1"];
        sg_chaptersByURI[@"spotify:episode:ep1"] = @[chapter(@"Intro", 0, 20000), chapter(@"Main", 20000, 120000)];
        sg_player.state = state(ep, @[], @[], NO);
        sg_player.state.duration = 120;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        sg_positionMs = 10000;
        NSInteger epPauses = sg_player.pauses;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter && near(sg_gain, SGSleepTimerGain(10, 20)),
              "end of chapter, halfway through 20 s chapter with 1 min fade: 30 dB down");
        sg_positionMs = 19700;
        runFor(0.4);
        CHECK(sg_player.pauses == epPauses + 1 && SGSleepTimerCurrentMode() == SGSleepTimerOff,
              "end of chapter: paused just before chapter boundary");
        runFor(1.2);

        // Chapter metadata overshooting episode duration clamps to track end instead of leaking into next episode.
        sg_chaptersByURI[@"spotify:episode:ep1"] = @[chapter(@"Intro", 0, 20000), chapter(@"Outro", 20000, 125000)];
        sg_player.state = state(ep, @[], @[], NO);
        sg_player.state.duration = 120;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        sg_positionMs = 119000;
        epPauses = sg_player.pauses;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter && near(sg_gain, SGSleepTimerGain(1, 60)),
              "end of chapter: overshooting chapter end clamps to episode duration");
        sg_positionMs = 119600;
        runFor(0.4);
        CHECK(sg_player.pauses == epPauses + 1 && SGSleepTimerCurrentMode() == SGSleepTimerOff,
              "end of chapter: paused at clamped episode end");
        runFor(1.2);

        // Delayed chapter resolution: notification wakes timer immediately to begin fade.
        SPTPlayerTrack *ep2 = track(@"ep2", @"context", nil);
        ep2.URI = [NSURL URLWithString:@"spotify:episode:ep2"];
        sg_player.state = state(ep2, @[], @[], NO);
        sg_player.state.duration = 300;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        sg_positionMs = 10000;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        CHECK(sg_gain == 1, "end of chapter before chapters load: full volume");
        sg_chaptersByURI[@"spotify:episode:ep2"] = @[chapter(@"Part 1", 0, 30000), chapter(@"Part 2", 30000, 300000)];
        [NSNotificationCenter.defaultCenter postNotificationName:SGPodcastChaptersDidLoadNotification object:@"spotify:episode:ep2"];
        runFor(0.1);
        CHECK(near(sg_gain, SGSleepTimerGain(20, 30)), "end of chapter loaded mid-timer: faded to chapter end");
        SGSetSleepTimer(SGSleepTimerOff, 0);
        runFor(0.1);

        // Confirmed chapterless episode downgrades EndOfChapter to EndOfTrack.
        SPTPlayerTrack *ep3 = track(@"ep3", @"context", nil);
        ep3.URI = [NSURL URLWithString:@"spotify:episode:ep3"];
        sg_player.state = state(ep3, @[], @[], NO);
        sg_player.state.duration = 300;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        sg_positionMs = 10000;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter, "end of chapter pending before metadata arrives");
        sg_chaptersByURI[@"spotify:episode:ep3"] = @[];
        [NSNotificationCenter.defaultCenter postNotificationName:SGPodcastChaptersDidLoadNotification object:@"spotify:episode:ep3"];
        runFor(0.1);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfTrack, "confirmed chapterless episode downgrades to end of episode");
        SGSetSleepTimer(SGSleepTimerOff, 0);
        runFor(0.1);

        // High playback speed scales pre-end pause margin so fast podcasts do not bleed into the next chapter.
        SPTPlayerTrack *ep4 = track(@"ep4", @"context", nil);
        ep4.URI = [NSURL URLWithString:@"spotify:episode:ep4"];
        sg_chaptersByURI[@"spotify:episode:ep4"] = @[chapter(@"One", 0, 20000), chapter(@"Two", 20000, 120000)];
        sg_player.state = state(ep4, @[], @[], NO);
        sg_player.state.duration = 120;
        sg_player.state.playbackSpeed = 2.5;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        sg_positionMs = 15000;
        epPauses = sg_player.pauses;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        sg_positionMs = 19200;
        runFor(0.4);
        CHECK(sg_player.pauses == epPauses + 1 && SGSleepTimerCurrentMode() == SGSleepTimerOff,
              "2.5x playback pauses cleanly within scaled margin before chapter boundary");
        sg_player.state.playbackSpeed = 1.0;
        runFor(0.1);

        // Native mode fallback: SGKaraokePlayer() nil and SGKaraokePositionMs() -1 still lock and pause via SGPlayer()/state.position.
        sg_hideKaraokePlayer = YES;
        sg_positionMs = -1;
        sg_player.state = state(ep4, @[], @[], NO);
        sg_player.state.duration = 120;
        sg_player.state.position = 18;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        epPauses = sg_player.pauses;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter && sg_player.pauses == epPauses,
              "end of chapter stays armed when SGKaraokePlayer is nil and uses state.position");
        sg_player.state.position = 19.7;
        runFor(0.4);
        CHECK(sg_player.pauses == epPauses + 1 && SGSleepTimerCurrentMode() == SGSleepTimerOff,
              "end of chapter pauses via SGPlayer() fallback when SGKaraokePlayer is nil");
        sg_hideKaraokePlayer = NO;
        sg_positionMs = 10000;
        runFor(1.2);

        // Spotify's own timer in the native look with nothing reading the lyrics: no lyrics' player, and it fades all the same.
        sg_hideKaraokePlayer = YES;
        sg_fadeChoice = @2;   // 30 s
        sg_player.state = state(a, @[b, c], @[], NO);
        sg_player.state.isPlaying = YES;
        sg_player.state.sleepTimer = spotifyTimer(1, 15);
        runFor(0.4);
        CHECK(sg_gain < 0.05f, "Spotify's: fades with no lyrics' player");
        sg_player.state.sleepTimer = nil;
        runFor(0.4);
        CHECK(sg_gain == 1, "Spotify's: canceled with no lyrics' player, full volume");
        sg_hideKaraokePlayer = NO;

        // Transient nil state must not silently cancel an armed End of Chapter timer.
        sg_player.state = state(ep4, @[], @[], NO);
        sg_player.state.duration = 120;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        sg_positionMs = 10000;
        epPauses = sg_player.pauses;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        sg_player.state = nil;
        sg_reportedState = nil;
        runFor(0.4);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter && sg_player.pauses == epPauses,
              "transient nil player state does not cancel End of Chapter");
        SGSetSleepTimer(SGSleepTimerOff, 0);
        runFor(0.1);

        // Seek past locked chapter's end follows the new chapter instead of pausing at once, and backward seek follows the earlier chapter.
        sg_fadeChoice = @3; // 1 minute
        sg_chaptersByURI[@"spotify:episode:ep5"] = @[chapter(@"Ch 1", 0, 20000), chapter(@"Ch 2", 20000, 120000)];
        SPTPlayerTrack *ep5 = track(@"ep5", @"context", nil);
        ep5.URI = [NSURL URLWithString:@"spotify:episode:ep5"];
        sg_player.state = state(ep5, @[], @[], NO);
        sg_player.state.duration = 120;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        sg_positionMs = 10000;
        epPauses = sg_player.pauses;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        sg_positionMs = 30000;
        runFor(0.4);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter && sg_player.pauses == epPauses && sg_gain == 1,
              "seek past chapter end follows the new chapter instead of pausing");
        sg_positionMs = 10000;
        runFor(0.4);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter && near(sg_gain, SGSleepTimerGain(10, 20)),
              "seek back before chapter start follows the earlier chapter");
        sg_positionMs = 19700;
        runFor(0.4);
        CHECK(sg_player.pauses == epPauses + 1 && SGSleepTimerCurrentMode() == SGSleepTimerOff,
              "natural arrival at chapter end still pauses");
        runFor(1.2);

        // Set again where it paused, as the next evening: the chapter after is the one whose end it is.
        epPauses = sg_player.pauses;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        CHECK(sg_player.state.isPaused && SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter && sg_gain == 1,
              "set where the last one paused: stays on, for the next chapter");
        sg_player.state.isPaused = NO;
        sg_positionMs = 20500;
        runFor(0.4);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter && sg_player.pauses == epPauses, "and plays on into it");
        sg_positionMs = 119600;
        runFor(0.4);
        CHECK(sg_player.pauses == epPauses + 1, "and pauses at its end");
        runFor(1.2);

        // A segment skipped by the mod past the chapter's end pauses there, where the listener's seek is followed.
        sg_player.state.isPaused = NO;
        sg_positionMs = 10000;
        epPauses = sg_player.pauses;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        SGSleepTimerNoteSkip();
        sg_positionMs = 30000;
        runFor(0.4);
        CHECK(sg_player.pauses == epPauses + 1 && SGSleepTimerCurrentMode() == SGSleepTimerOff,
              "a segment skipped past the chapter's end: paused");
        runFor(1.2);

        // Failed chapter fetch downgrades EndOfChapter so "End of chapter" does not stay shown.
        sg_failedChapters = [NSMutableSet set];
        SPTPlayerTrack *ep6 = track(@"ep6", @"context", nil);
        ep6.URI = [NSURL URLWithString:@"spotify:episode:ep6"];
        sg_player.state = state(ep6, @[], @[], NO);
        sg_player.state.duration = 300;
        sg_player.state.isPaused = NO;
        sg_player.state.isPlaying = YES;
        sg_positionMs = 10000;
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
        [sg_failedChapters addObject:@"spotify:episode:ep6"];
        [NSNotificationCenter.defaultCenter postNotificationName:SGPodcastChaptersDidLoadNotification
                                                          object:@"spotify:episode:ep6"
                                                        userInfo:@{@"failed": @YES}];
        runFor(0.1);
        CHECK(SGSleepTimerCurrentMode() == SGSleepTimerEndOfTrack, "failed chapter fetch downgrades EndOfChapter to EndOfTrack");
        SGSetSleepTimer(SGSleepTimerOff, 0);
        [sg_failedChapters removeAllObjects];
    }
    printf("%s\n", sg_failures ? "FAILED" : "all held");
    return sg_failures ? 1 : 0;
}
