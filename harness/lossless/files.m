// Shared/Lossless on the Mac, with Spotify's player and preferences stood in for: Spotify's streaming quality lowered
// and given back (LosslessQuality.x), and which files it is lowered for (Lossless.x, SGLosslessStore.m).
#import <Foundation/Foundation.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Shared/Lossless/LosslessQuality.h"
#import "Shared/Lossless/SGLossless.h"
#import "Shared/Lossless/SGLosslessStore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/Sing/Sing.h"
#import "Shared/SpotifyPrefs/SpotifyPrefs.h"

static int sg_failures;
#define CHECK(ok, ...) do { bool _ok = (ok); if (!_ok) sg_failures++; printf("%s ", _ok ? "  ok  " : "FAILED"); printf(__VA_ARGS__); printf("\n"); } while (0)

#pragma mark - stand-ins

@interface Preferences : NSObject
@property (nonatomic) NSInteger audioPlayBitrate, audioPlayBitrateNonMetered;
@end
@implementation Preferences
@end

static Preferences *sg_preferences;
SPTPreferences *SGSpotifyPreferences(void) { return (id)sg_preferences; }
dispatch_queue_t SGSpotifyPreferencesQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("preferences", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

@interface SPTPlayerTrack ()
@property (nonatomic, readwrite) id URI;
@property (nonatomic, readwrite) NSString *trackTitle;
@property (nonatomic, readwrite) NSDictionary<NSString *, NSString *> *metadata;
@end
@implementation SPTPlayerTrack
@end

@interface State : NSObject
@property (nonatomic) SPTPlayerTrack *track;
@property (nonatomic) NSArray *future;
@property (nonatomic) BOOL isPlaying, isPaused;
@property (nonatomic) double position, duration, playbackSpeed;
@end
@implementation State
@end

static State *sg_state;
static id<SGPlayerStateObserver> sg_observer;
static uint64_t sg_epoch = 1;
static BOOL sg_matches;            // whether the file is the song Spotify plays
static BOOL sg_seeks;              // the user seeks during each try
static atomic_int sg_anchors;      // tries to anchor

BOOL SGHidden(NSString *key) { return YES; }
SPTPlayerState *SGPlayerState(void) { return (id)sg_state; }
NSString *SGURIString(id uri) { return uri; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) { sg_observer = observer; }
double SGPlayerSpeed(void) { return 1; }
uint64_t SGPlayerSourceEpoch(void) { return sg_epoch; }
BOOL SGSingRuns(void) { return NO; }
BOOL SGSingChangesSound(void) { return NO; }
void SGLosslessStop(BOOL release) {}
BOOL SGLosslessPlaying(void) { return NO; }
NSDictionary *SGLosslessAnchor(NSString *path, double hint, NSString **error) {
    atomic_fetch_add(&sg_anchors, 1);
    if (sg_matches) return @{@"file_seconds": @0};
    if (sg_seeks) sg_epoch++;
    *error = @"no match (0.100)";
    return nil;
}

#pragma mark - the checks

static void setQuality(NSInteger metered, NSInteger nonMetered) {
    sg_preferences.audioPlayBitrate = metered;
    sg_preferences.audioPlayBitrateNonMetered = nonMetered;
}

static BOOL quality(NSInteger metered, NSInteger nonMetered) {
    return sg_preferences.audioPlayBitrate == metered && sg_preferences.audioPlayBitrateNonMetered == nonMetered;
}

static void checkQuality(void) {
    // Cellular, Wi-Fi: the user's before, what they pick while it is lowered (0 for nothing), and what is right after.
    static const NSInteger cases[][6] = {{3, 4, 0, 0, 3, 4}, {3, 4, 2, 0, 2, 4}, {3, 4, 0, 5, 3, 5}, {3, 4, 2, 5, 2, 5}, {1, 4, 0, 0, 1, 4}};
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        const NSInteger *c = cases[i];
        setQuality(c[0], c[1]);
        SGLosslessLowerQuality(YES);
        BOOL lowered = quality(1, 1);
        if (c[2]) sg_preferences.audioPlayBitrate = c[2];
        if (c[3]) sg_preferences.audioPlayBitrateNonMetered = c[3];
        SGLosslessLowerQuality(NO);
        CHECK(lowered && quality(c[4], c[5]), "quality %ld/%ld, then %ld/%ld picked while lowered: back to %ld/%ld", (long)c[0], (long)c[1], (long)c[2], (long)c[3],
              (long)sg_preferences.audioPlayBitrate, (long)sg_preferences.audioPlayBitrateNonMetered);
    }
}

static void spin(double seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static SPTPlayerTrack *track(NSString *title, double seconds) {
    SPTPlayerTrack *track = [SPTPlayerTrack new];
    track.URI = [NSString stringWithFormat:@"spotify:track:%@%.0f", title, seconds];
    track.trackTitle = title;
    track.metadata = seconds ? @{@"duration": @(seconds * 1000).stringValue} : @{};
    return track;
}

// Puts `next` up next and waits, 10 s at most, for Spotify's quality to be lowered or the user's again.
static BOOL becomes(SPTPlayerTrack *next, BOOL lowered) {
    sg_state.future = @[next];
    [sg_observer playerStateDidChange:(id)sg_state];
    for (int i = 0; i < 1000 && quality(1, 1) != lowered; i++) spin(0.01);
    return quality(1, 1) == lowered;
}

// Whether Spotify's quality is lowered with `next` up next. Each starts from the other answer, so it is this song's.
static BOOL lowersFor(SPTPlayerTrack *next) { return becomes(track(@"nothing", 12), NO) && becomes(next, YES); }
static BOOL leavesFor(SPTPlayerTrack *next) {
    if (!becomes(track(@"flac", 12), YES) || !becomes(next, NO)) return NO;
    spin(0.3);   // and nothing found out later lowers it
    return !quality(1, 1);
}

static void checkFiles(NSString *fixtures) {
    setQuality(3, 4);
    for (NSString *name in @[@"flac.flac", @"alac.m4a", @"aac.m4a", @"other.flac"]) {
        [NSFileManager.defaultManager copyItemAtPath:[fixtures stringByAppendingPathComponent:name]
                                              toPath:[SGLosslessStoreDirectory() stringByAppendingPathComponent:name] error:NULL];
    }
    sg_state = [State new];
    sg_state.track = track(@"nothing", 12);
    sg_state.isPlaying = YES;
    sg_state.playbackSpeed = 1;
    sg_state.duration = 12;
    spin(0.1);   // Lossless.x starts on the main queue
    CHECK(lowersFor(track(@"flac", 12)), "a FLAC of the next song: lowered");
    CHECK(leavesFor(track(@"nothing", 12)), "no file: the user's quality");
    CHECK(lowersFor(track(@"alac", 12)), "an ALAC .m4a: lowered");
    CHECK(leavesFor(track(@"aac", 12)), "an AAC .m4a, which cannot take over: not lowered");
    CHECK(leavesFor(track(@"flac", 40)), "a FLAC of another length: not lowered");
    CHECK(leavesFor(track(@"flac", 0)), "a FLAC of the same title with the song's length not known: not lowered");

    // Another master of the song: it plays, the file never matches, and the song comes up again later.
    SPTPlayerTrack *other = track(@"other", 12);
    CHECK(lowersFor(other), "a FLAC of another master, not tried yet: lowered");
    sg_state.track = other;
    becomes(track(@"nothing", 12), NO);
    for (int i = 0; i < 1000 && atomic_load(&sg_anchors) < 3; i++) spin(0.02);
    spin(0.5);
    CHECK(atomic_load(&sg_anchors) == 3 && leavesFor(other), "after %d tries that did not match: not lowered for it again", atomic_load(&sg_anchors));
    sg_matches = YES;
    sg_epoch++;
    spin(3);
    CHECK(lowersFor(other), "matched after a seek: lowered again");

    // Tries cut short by the user's seeks say nothing about the file.
    SPTPlayerTrack *seeked = track(@"alac", 12);
    sg_matches = NO;
    sg_seeks = YES;
    atomic_store(&sg_anchors, 0);
    sg_state.track = seeked;
    becomes(track(@"nothing", 12), NO);
    for (int i = 0; i < 1000 && atomic_load(&sg_anchors) < 3; i++) spin(0.02);
    spin(0.5);
    sg_seeks = NO;
    CHECK(atomic_load(&sg_anchors) >= 3 && lowersFor(seeked), "after %d tries cut short by seeks: the file still counts", atomic_load(&sg_anchors));
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        sg_preferences = [Preferences new];
        // The last check ends with the quality lowered, so the run before left its saved one.
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.lossless.savedQuality"];
        checkQuality();
        checkFiles(@(argv[1]));
        printf("RESULT failures=%d\n", sg_failures);
        return sg_failures ? 1 : 0;
    }
}
