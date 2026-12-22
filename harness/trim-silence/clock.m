// The position with silence left out, on SpeedPitch.x itself: its chain pulls made-up speech from a stand-in for
// Spotify's mixer, a stand-in for the player's state reports as rarely as Spotify's does, and after every buffer
// -[SPTPlayerState position] has to be the place in the episode that played last. Runs on the Mac as a Catalyst tool,
// on a clock of its own, with no sound. Built and run by build.sh and `build/clock`.
#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import "Headers/SPTPlayer.h"

static double sg_now = 1000;
static OSStatus render(AudioUnit unit, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *data);
#define CFAbsoluteTimeGetCurrent() sg_now
#define AudioUnitRender render
#include "build/gen/SpeedPitch.m"
#undef CFAbsoluteTimeGetCurrent

static const double kRate = 44100;
static float *sg_sound;
static size_t sg_frames, sg_at;     // what the mixer handed over so far

static OSStatus render(AudioUnit unit, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *data) {
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) memcpy(data->mBuffers[b].mData, sg_sound + sg_at, frames * sizeof(float));
    sg_at += frames;
    return noErr;
}

@implementation SPTPlayerTrack
- (id)URI { return @"spotify:episode:test"; }
@end

@interface SPTPlayerState ()
@property (nonatomic) double asOf, speed;
@property (nonatomic) BOOL paused;
@property (nonatomic, strong) NSDate *stamp;
@end
static SPTPlayerTrack *sg_track;
@implementation SPTPlayerState
- (SPTPlayerTrack *)track { return sg_track; }
- (BOOL)isPaused { return self.paused; }
- (BOOL)isPlaying { return YES; }
- (NSDate *)timestamp { return self.stamp; }
- (double)playbackSpeed { return self.paused ? 0 : self.speed; }
- (double)positionAsOfTimestamp { return self.asOf; }
- (double)position { return self.asOf + (sg_now - self.stamp.timeIntervalSinceReferenceDate) * self.playbackSpeed; }
@end
@interface SPTEsperantoPlayer : NSObject
@end
@implementation SPTEsperantoPlayer
- (id)seekTo:(double)position relative:(long long)relative options:(id)options creatorTimestampPositionMs:(double)creator { return nil; }
- (id)skipToNextTrackWithOptions:(id)options track:(id)track loggingParams:(id)params { return nil; }
- (id)skipToPreviousTrackWithOptions:(id)options track:(id)track loggingParams:(id)params { return nil; }
- (id)stop { return nil; }
@end

static SPTPlayerState *sg_state;
SPTPlayerState *SGPlayerState(void) { return sg_state; }
void SGAddPlayerStateObserver(id observer) {}
static double sg_ownSpeed = 1;      // the episode's, applied before the mixer
static void reportAt(double position, BOOL paused) {
    sg_state = [SPTPlayerState new];
    sg_state.asOf = position;
    sg_state.speed = sg_ownSpeed;
    sg_state.paused = paused;
    sg_state.stamp = [NSDate dateWithTimeIntervalSinceReferenceDate:sg_now];
}

static int sg_failed;
static Output *sg_output;
static double sg_place, sg_from;    // the episode's second at frame sg_from, as the speed last changed

// Plays `seconds`, and answers the most the position was off, and how far off Spotify's own was at the end.
static double playFor(double seconds, double *spotify) {
    static float left[8192], right[8192];
    double worst = 0;
    for (double end = sg_now + seconds; sg_now < end;) {
        UInt32 frames = (UInt32)(1024 * SGPlayerSpeed());
        struct { AudioBufferList list; AudioBuffer more; } data = {{2, {{1, frames * 4, left}}}, {1, frames * 4, right}};
        pullChain(sg_output, atomic_load(&sg_output->source), NULL, frames, &data.list);
        sg_now += 1024 / kRate;
        double position = sg_state.position;
        size_t playing = sg_at - (size_t)llround(SGTrimSilenceHeld(atomic_load(&sg_trim)) * kRate);
        if (left[frames - 1] != sg_sound[playing - 1]) continue;    // in a crossfade
        double truth = sg_place + (playing - sg_from) / kRate * sg_ownSpeed;
        worst = MAX(worst, fabs(position - truth));
        if (spotify) *spotify = sg_spotifyPosition - truth;
    }
    return worst;
}

static void expect(NSString *what, double off, double most) {
    printf("  %-62s %6.1f ms off at most%s\n", what.UTF8String, off * 1000, off <= most ? "" : "   FAILED");
    if (off > most) sg_failed++;
}

static void test(double ours, double own) {
    printf("the mod's speed %.2fx, the episode's own %.2fx\n", ours, own);
    // As it is at a launch.
    sg_clock = (typeof(sg_clock)){0};
    memset(&sg_lastReport, 0, sizeof sg_lastReport);
    sg_at = 0;
    sg_place = 100;
    sg_from = 0;
    sg_ownSpeed = own;
    sg_now += 100;
    reportAt(100, NO);
    if (atomic_load(&sg_trim)) SGTrimSilenceReset(atomic_load(&sg_trim));
    SGPlayerSetTrimsSilence(YES);
    SGSetPlayerSpeed(ours);
    double spotify = 0, before = SGPlayerSilenceLeftOut();
    expect(@"a minute with one report, at its start", playFor(60, &spotify), 0.002);
    double left = SGPlayerSilenceLeftOut() - before;
    printf("  (%.1f s left out; Spotify's own clock is %.1f s behind by then)\n", left, -spotify);
    if (ours < 2 && (left < 3 || spotify > -3 * own)) { puts("  FAILED: silence is left out and Spotify's clock lacks it"); sg_failed++; }

    double at = sg_state.position;
    reportAt(sg_place + (sg_at - sg_from) / kRate * own, YES);
    double paused = 0;
    for (int i = 0; i < 100; i++, sg_now += 0.1) paused = MAX(paused, fabs(sg_state.position - at));
    expect(@"paused for 10 s", paused, 0.002);
    reportAt(sg_place + (sg_at - sg_from) / kRate * own, NO);
    expect(@"played on", playFor(20, NULL), 0.002);

    [[SPTEsperantoPlayer new] seekTo:900 relative:0 options:nil creatorTimestampPositionMs:0];
    sg_place = 900;
    sg_from = sg_at;
    sg_now += 0.05;
    reportAt(900, NO);
    expect(@"after a seek", playFor(30, NULL), 0.002);

    // The episode's own speed changed: Spotify reports it with the place it handed over.
    size_t held = (size_t)llround(SGTrimSilenceHeld(atomic_load(&sg_trim)) * kRate);
    sg_place += (sg_at - held - sg_from) / kRate * sg_ownSpeed;
    sg_from = sg_at - held;
    sg_ownSpeed = own * 1.2;
    reportAt(sg_place + held / kRate * own, NO);
    // What is held was made at the old speed and is counted at the new one: a sixth of a second of it at most here.
    double old = 0.17 * 0.2 * own;
    expect(@"after the episode's own speed changed", playFor(30, NULL), old);

    SGPlayerSetTrimsSilence(NO);
    expect(@"after Trim silence was switched off", playFor(30, NULL), old);
    SGPlayerSetTrimsSilence(YES);
    expect(@"after it was switched on again", playFor(30, NULL), old);

    // Another device takes over: nothing more is pulled, and Spotify's reports are the truth.
    reportAt(2000, NO);
    double start = sg_now, late = 0;
    for (; sg_now < start + 30; sg_now += 0.1) {
        double off = fabs(sg_state.position - (2000 + (sg_now - start) * sg_state.playbackSpeed));
        if (sg_now > start + 2.2) late = MAX(late, off);
    }
    expect(@"on another device, from 2 s on", late, 0.002);
    // And it comes back where that one had got, which is no seek.
    double back = sg_state.asOf + (sg_now - start) * sg_state.playbackSpeed;
    sg_ownSpeed = own;
    sg_place = back;
    sg_from = sg_at;
    if (atomic_load(&sg_trim)) SGTrimSilenceReset(atomic_load(&sg_trim));
    reportAt(back, NO);
    expect(@"back on this one", playFor(20, NULL), 0.002);
    SGPlayerSetTrimsSilence(NO);
    SGSetPlayerSpeed(1);
}

// `seconds` in which nothing is pulled; answers the most the position moved away from `place`.
static double quietFor(double seconds, double place) {
    double worst = 0;
    for (double end = sg_now + seconds; sg_now < end; sg_now += 0.1) worst = MAX(worst, fabs(sg_state.position - place));
    return worst;
}

// Music at 1.5x with Trim silence off, as on a slow Bluetooth connection: the sound stops or starts late, and Spotify
// says nothing about it.
static void testLateSound(void) {
    puts("the mod's speed 1.50x, Trim silence off, sound that comes late");
    sg_clock = (typeof(sg_clock)){0};
    memset(&sg_lastReport, 0, sizeof sg_lastReport);
    if (atomic_load(&sg_trim)) SGTrimSilenceReset(atomic_load(&sg_trim));
    sg_at = 0;
    sg_place = 100;
    sg_from = 0;
    sg_ownSpeed = 1;
    sg_now += 100;
    reportAt(100, NO);
    playFor(60, NULL);
    SGSetPlayerSpeed(1.5);
    expect(@"a minute at 1x, then one at 1.5x", playFor(60, NULL), 0.002);
    expect(@"5 s without sound, with no report", quietFor(5, sg_state.position), 0.002);
    expect(@"the sound is back", playFor(20, NULL), 0.002);

    double place = sg_place + sg_at / kRate;
    reportAt(place, YES);
    quietFor(10, place);
    reportAt(place, NO);
    quietFor(5, place);
    expect(@"played on after a pause, the sound 5 s late", playFor(20, NULL), 0.002);

    reportAt(sg_place + sg_at / kRate, YES);
    quietFor(1, 0);
    [[SPTEsperantoPlayer new] seekTo:900 relative:0 options:nil creatorTimestampPositionMs:0];
    sg_place = 900;
    sg_from = sg_at;
    sg_now += 0.05;
    reportAt(900, YES);
    expect(@"a seek while paused", quietFor(3, 900), 0.002);
    reportAt(900, NO);
    expect(@"played on after it, the sound 1 s late", MAX(quietFor(1, 900), playFor(20, NULL)), 0.002);
    SGSetPlayerSpeed(1);
}

// At 1x and with Trim silence just switched off, the own clock still counts. Spotify then waits for the network: the
// mixer hands over silence, which is no part of the episode.
static void testStall(void) {
    puts("the mod's speed 1.00x, Trim silence switched off, Spotify buffering");
    sg_clock = (typeof(sg_clock)){0};
    memset(&sg_lastReport, 0, sizeof sg_lastReport);
    sg_at = 0;
    sg_place = 100;
    sg_from = 0;
    sg_now += 100;
    reportAt(100, NO);
    SGPlayerSetTrimsSilence(YES);
    playFor(30, NULL);
    SGPlayerSetTrimsSilence(NO);
    playFor(5, NULL);
    double place = sg_place + sg_at / kRate, worst = 0;
    reportAt(place, NO);
    sg_state.speed = 0;
    [[SGSpeedObserver new] playerStateDidReport:sg_state];
    for (int i = 0; i < 130; i++) {
        playFor(1024 / kRate, NULL);
        worst = MAX(worst, fabs(sg_state.position - place));
    }
    expect(@"3 s of it", worst, 0.002);
}

// A seek that loads, on a busy phone: Spotify reports that it buffers and that it plays on, and both reach the mod
// after the second one was made. No more reports come.
static void testLateReports(double late) {
    printf("a seek while silence is left out, its reports %.1f s late\n", late);
    sg_clock = (typeof(sg_clock)){0};
    memset(&sg_lastReport, 0, sizeof sg_lastReport);
    if (atomic_load(&sg_trim)) SGTrimSilenceReset(atomic_load(&sg_trim));
    sg_at = 0;
    sg_place = 100;
    sg_from = 0;
    sg_ownSpeed = 1;
    sg_now += 100;
    reportAt(100, NO);
    SGPlayerSetTrimsSilence(YES);
    playFor(20, NULL);
    [[SPTEsperantoPlayer new] seekTo:900 relative:0 options:nil creatorTimestampPositionMs:0];
    sg_place = 900;
    sg_from = sg_at;
    sg_now += 0.05;
    reportAt(900, NO);
    SPTPlayerState *buffers = sg_state;
    buffers.speed = 0;
    sg_now += 0.3;
    reportAt(900, NO);
    SPTPlayerState *plays = sg_state;
    sg_now += late;
    // What was played before the reports arrived is not the point here: the sound starts as they do.
    plays.stamp = [NSDate dateWithTimeIntervalSinceReferenceDate:sg_now - late];
    plays.asOf = 900 - late;
    SGSpeedObserver *observer = [SGSpeedObserver new];
    sg_state = buffers;
    [observer playerStateDidReport:buffers];
    sg_state = plays;
    [observer playerStateDidReport:plays];
    expect(@"played on for a minute", playFor(60, NULL), 0.002);
    SGPlayerSetTrimsSilence(NO);
}

int main(void) {
    @autoreleasepool {
        sg_track = [SPTPlayerTrack new];
        sg_frames = (size_t)(900 * kRate);
        sg_sound = calloc(sg_frames, sizeof(float));
        // Two seconds of voice as loud as speech, then a pause of 0.4 to 2 s of room noise.
        srand48(3);
        for (size_t i = 0; i < sg_frames;) {
            size_t voice = i + (size_t)(2 * kRate), pause = voice + (size_t)((0.4 + 1.6 * drand48()) * kRate);
            for (; i < voice && i < sg_frames; i++) sg_sound[i] = (float)((drand48() - 0.5) * 0.4);
            for (; i < pause && i < sg_frames; i++) sg_sound[i] = (float)((drand48() - 0.5) * 0.002);
        }
        sg_output = &sg_outputs[0];
        double rate = kRate;
        uint64_t bits;
        memcpy(&bits, &rate, sizeof bits);
        atomic_store(&sg_output->client.rateBits, bits);
        atomic_store(&sg_output->client.channels, 2);
        atomic_store(&sg_output->source, (AudioUnit)1);
        atomic_store(&sg_output->chunk, 4096);
        atomic_store(&sg_output->taken, true);
        atomic_store(&sg_music, sg_output);
        test(1, 1);
        test(1.5, 1);
        test(1, 1.5);
        test(1, 3);
        test(2, 1);
        testLateSound();
        testStall();
        testLateReports(0);
        testLateReports(0.5);
        puts(sg_failed ? "FAILED" : "all passed");
    }
    return sg_failed ? 1 : 0;
}
