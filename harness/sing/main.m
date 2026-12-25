// Runs Sing's separator and engine (tweak/Sources/Shared/Sing) on the Mac the way the tweak runs them. Each
// check prints a line.
//
// - the STFT: a sine's peak bin at the size torch.stft gives it (amplitude times the window's sum over two), and
//   noise through the STFT and back unchanged;
// - the loader (SGSingLoader.m): the CPU copy loaded and warmed first, then the Neural Engine copy of the same model
//   beside it (`cpu` for none); a second want joining the load in flight; a load past its deadline abandoned, Sing
//   Failed, and a fresh load working while the abandoned one still runs, which is let go when it comes back; a purge
//   during a load dropping its result; the copies kept over a quick off and on, and dropped after the time kept; every
//   window on the Neural Engine copy once it is in; a window it fails done again on the CPU's, and it not used again;
//   a Neural Engine copy past its deadline leaving Sing Ready on the CPU's, and dropped, as Sing.x drops it;
// - the model: its shapes, the time a window takes, and a voice mixed over chords taken apart: the vocals it finds
//   against the voice, beside the mix's own score;
// - the engine: Spotify's mixer stood in for by the mix, pulled through SGSingEngineRender in IO buffers on a
//   thread that keeps real time, while the engine's worker separates ahead: the lead it builds, every frame
//   out in order, the vocals level applied, a flush, the lead kept and played on when Sing is switched off, and
//   no allocation on the render thread.
// - the lead, without the model: the lead reported is the frames pulled and not played, to the frame; held (the
//   heat, resting), given up or switched off, it is kept and played on as it is, nothing skipped and none built; a
//   flush (a pause, a seek) drops it at once; and the lead to take off a position Spotify counted at a moment is the
//   lead held then, less what was dropped since.
// - the lead's cap, without the model: a lead held past it drains at half speed, every frame played and none of the
//   budget spent, is built again once it is lifted, and drains with Sing switched off too.
// - reading ahead of a slow decoder, without the model: past what Spotify has decoded its mixer marks the sound silent;
//   that is never taken into the lead, reading ahead tries again at the next render, and a stall of the decoder plays
//   through on the lead, so what plays is the song with no gap, every frame in order.
// - a track reached as the last one ends, without the model: Spotify reports it a moment after its first frame is
//   handed over; its position (Sing.x's -position: Spotify's run on less the lead held at the report, never below 0)
//   starts where its first frame plays, not at the report.
// - the stage in the engine, without the model: a separator that hands the whole window back as vocals, so what plays is
//   the vocals placed (a tone louder in the near ear by the pan's 7.7 dB at the same power, late in the far one,
//   mirrored at the other side, exact ahead), and one that splits four tones, each part placed on its own; off, and on
//   with every part home, the song exactly. Then the front the head is read off: a turned head has the stage off to the
//   side, the front catching up over 20 s, across +-180 degrees without a jump, and ahead again after a gap in the
//   motion. The stage's own sound is stage.m's.
// - the start, without the model: how long after a seek the vocals go, and that they stay gone, for a model at the Neural
//   Engine's pace, the CPU's and one that barely keeps up, and for a decoder at 1.5 times the song.
// - a break, without the model: the windows inside it pass without the model, the song whole, and none around it does.
// - the instruments, without the model: a stand-in that splits four tones, so the drums', the bass's and the rest's levels
//   each move their own tone, at 44.1 and 48 kHz, and none of them anything with a model that gives the vocals alone.
// - Combined, without the models: two stand-ins that split the spectrum by bands, one after the other; noise through either
//   comes back in place, each part alone is its own tone, the four add up to the song at 44.1 and 48 kHz, none of the
//   first model's vocals is left with them at 0, and a window's time and a failed copy are both models'.
// - the Neural Engine copy loading, without the model: copies that take a set time a window; the CPU's falling behind
//   while the budget is held spends none of it, and the budget starts full once the copy is in or has failed. A Neural
//   Engine copy that only falls behind reads unfailed; one that fails a window reads failed after CPU windows too.
//
//     ./build.sh && build/sing <separator-ane.mlmodelc> <voice> <out dir> [ane|cpu]   (with or without the Neural Engine copy)
//     ./build.sh && build/sing spatial        (the checks without the model: the lead, the stage, falling behind)
//     ./build.sh && build/sing instruments    (one of them alone, by its name in sg_modelless)
//     ./build.sh && build/sing stems <separator-stems.mlmodelc> <song> <out dir> [ane|cpu]   (the Instruments model's stems of a song)
//     ./build.sh && build/sing both <separator-ane.mlmodelc> <separator-stems.mlmodelc> <folder with vocals.wav, drums.wav, bass.wav and other.wav> [ane|cpu]
//                                             (Combined on a song with known parts, beside Instruments alone)
//     ./build.sh && build/sing page <the same>   (its voice model alone, and Instruments in as the Karaoke page opens)
#import <Foundation/Foundation.h>
#import <Accelerate/Accelerate.h>
#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreML/CoreML.h>
#import <libproc.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdatomic.h>
#import <sys/resource.h>
#import "Shared/Sing/SGSingLoader.h"
#import "Shared/Sing/SGSingSeparator.h"
#import "Shared/Sing/SGSingEngine.h"
#import "Shared/Sing/SGSingCache.h"
#import "bands.h"

static int sg_failures;
static NSString *sg_outDir;

#define CHECK(ok, ...) do { bool _ok = (ok); if (!_ok) sg_failures++; printf("%s ", _ok ? "  ok  " : "FAILED"); printf(__VA_ARGS__); printf("\n"); } while (0)

#pragma mark - audio

typedef struct {
    float *left, *right;
    size_t frames;
} Audio;

static Audio makeAudio(size_t frames) {
    return (Audio){calloc(frames, sizeof(float)), calloc(frames, sizeof(float)), frames};
}

static AudioStreamBasicDescription floatFormat(double rate, UInt32 channels, bool interleaved) {
    UInt32 bytes = interleaved ? 4 * channels : 4;
    return (AudioStreamBasicDescription){rate, kAudioFormatLinearPCM,
        kAudioFormatFlagsNativeFloatPacked | (interleaved ? 0 : kAudioFormatFlagIsNonInterleaved), bytes, 1, bytes, channels, 32, 0};
}

static Audio readAudio(NSString *path) {
    ExtAudioFileRef file;
    if (ExtAudioFileOpenURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], &file)) {
        printf("cannot open %s\n", path.UTF8String);
        exit(1);
    }
    AudioStreamBasicDescription format = floatFormat(kSGSingRate, 2, false);
    ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, sizeof format, &format);
    Audio audio = makeAudio(kSGSingRate * 60);
    size_t done = 0;
    while (done < audio.frames) {
        UInt32 frames = (UInt32)MIN((size_t)8192, audio.frames - done);
        struct { AudioBufferList list; AudioBuffer second; } buffers = {{2, {{1, frames * 4, audio.left + done}}}, {1, frames * 4, audio.right + done}};
        if (ExtAudioFileRead(file, &frames, &buffers.list) || !frames) break;
        done += frames;
    }
    ExtAudioFileDispose(file);
    audio.frames = done;
    return audio;
}

static void writeWAV(NSString *name, Audio audio) {
    NSString *path = [sg_outDir stringByAppendingPathComponent:name];
    AudioStreamBasicDescription stored = floatFormat(kSGSingRate, 2, true);
    ExtAudioFileRef file;
    if (ExtAudioFileCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], kAudioFileWAVEType, &stored, NULL, kAudioFileFlags_EraseFile, &file)) return;
    AudioStreamBasicDescription client = floatFormat(kSGSingRate, 2, false);
    ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, sizeof client, &client);
    struct { AudioBufferList list; AudioBuffer second; } buffers = {{2, {{1, (UInt32)audio.frames * 4, audio.left}}}, {1, (UInt32)audio.frames * 4, audio.right}};
    ExtAudioFileWrite(file, (UInt32)audio.frames, &buffers.list);
    ExtAudioFileDispose(file);
}

// Signal to error in dB of `estimate` against `truth` over [from, to).
static double snr(Audio truth, Audio estimate, size_t from, size_t to) {
    double signal = 0, noise = 0;
    for (size_t i = from; i < to; i++) {
        double l = truth.left[i], r = truth.right[i];
        double el = estimate.left[i] - l, er = estimate.right[i] - r;
        signal += l * l + r * r;
        noise += el * el + er * er;
    }
    return 10 * log10(signal / fmax(noise, 1e-20));
}

// Block chords with a decay, a note every half second, in a fifth of the stereo field each side.
static Audio chords(size_t frames) {
    Audio audio = makeAudio(frames);
    static const double roots[] = {130.81, 174.61, 196.00, 110.00};
    size_t beat = kSGSingRate / 2;
    for (size_t i = 0; i < frames; i++) {
        size_t bar = i / (beat * 4), within = i % beat;
        double root = roots[bar % 4], env = exp(-3.0 * within / beat), t = (double)i / kSGSingRate;
        double l = 0, r = 0;
        static const double ratios[] = {1, 1.26, 1.5, 2};
        for (int n = 0; n < 4; n++) {
            double f = root * ratios[n];
            double tone = sin(2 * M_PI * f * t) + 0.4 * sin(4 * M_PI * f * t) + 0.2 * sin(6 * M_PI * f * t);
            l += tone * (n % 2 ? 0.6 : 1.0);
            r += tone * (n % 2 ? 1.0 : 0.6);
        }
        audio.left[i] = (float)(0.06 * env * l);
        audio.right[i] = (float)(0.06 * env * r);
    }
    return audio;
}

#pragma mark - the STFT

static void checkSTFT(void) {
    SGSingSeparator *stft = [[SGSingSeparator alloc] initWithModel:nil];
    float *spectrum = calloc(kSGSingSpectrumFloats, sizeof(float));
    Audio in = makeAudio(kSGSingWindowFrames), out = makeAudio(kSGSingWindowFrames);
    int bin = 100;
    double frequency = bin * (double)kSGSingRate / kSGSingFFT;
    for (int i = 0; i < kSGSingWindowFrames; i++) {
        in.left[i] = (float)(0.5 * cos(2 * M_PI * frequency * i / kSGSingRate));
        in.right[i] = (float)(0.25 * cos(2 * M_PI * frequency * i / kSGSingRate));
    }
    [stft analyzeLeft:in.left right:in.right into:spectrum];
    int frame = 100;
    const float *left = spectrum + ((size_t)(2 * bin) * kSGSingSTFTFrames + frame) * 2;
    const float *right = spectrum + ((size_t)(2 * bin + 1) * kSGSingSTFTFrames + frame) * 2;
    double magnitude = hypot(left[0], left[1]), rightMagnitude = hypot(right[0], right[1]);
    // The periodic Hann window of 2048 sums to 1024, so a cosine of amplitude A peaks at A * 1024 / 2.
    CHECK(fabs(magnitude - 256) < 1 && fabs(rightMagnitude - 128) < 0.5, "a 0.5 cosine on bin %d peaks at %.2f (256 expected), 0.25 at %.2f in the right channel's slot",
          bin, magnitude, rightMagnitude);
    srand48(7);
    for (int i = 0; i < kSGSingWindowFrames; i++) {
        in.left[i] = (float)(drand48() * 2 - 1) * 0.5f;
        in.right[i] = (float)(0.3 * sin(i * 0.01) + (drand48() - 0.5) * 0.1);
    }
    [stft analyzeLeft:in.left right:in.right into:spectrum];
    [stft synthesize:spectrum left:out.left right:out.right];
    float worst = 0;
    for (int i = 0; i < kSGSingWindowFrames; i++) worst = fmaxf(worst, fmaxf(fabsf(out.left[i] - in.left[i]), fabsf(out.right[i] - in.right[i])));
    CHECK(worst < 1e-5, "noise through the STFT and back, edges included, within %.2g", worst);
    free(spectrum);
}

#pragma mark - the model

static double now(void) {
    return CFAbsoluteTimeGetCurrent();
}

// The offline pass the engine makes as it plays: windows a hop apart, their overlaps crossfaded.
// Each stem of the separator's goes into `stems`; the time is the model's window with every stem read.
static int separateOffline(SGSingSeparator *separator, Audio mix, Audio *stems, double *slowest, double *average) {
    for (int s = 0; s < separator.stems; s++) stems[s] = makeAudio(mix.frames);
    Audio window = makeAudio(kSGSingWindowFrames);
    int count = 0;
    double total = 0;
    *slowest = 0;
    size_t previousEnd = 0;
    for (size_t start = 0; start + kSGSingWindowFrames <= mix.frames; start += kSGSingEngineHop) {
        double took = 0;
        for (int s = 0; s < separator.stems; s++) {
            double began = now();
            NSError *error;
            if (s) [separator readStem:s left:window.left right:window.right];
            else if (![separator separateLeft:mix.left + start right:mix.right + start vocalsLeft:window.left vocalsRight:window.right error:&error]) {
                printf("the model failed: %s\n", error.localizedDescription.UTF8String);
                exit(1);
            }
            took += now() - began;
            for (size_t i = 0; i < kSGSingWindowFrames; i++) {
                size_t p = start + i;
                float a = p < previousEnd ? (float)(p - start) / (float)(previousEnd - start) : 1;
                stems[s].left[p] = stems[s].left[p] * (1 - a) + window.left[i] * a;
                stems[s].right[p] = stems[s].right[p] * (1 - a) + window.right[i] * a;
            }
        }
        total += took;
        *slowest = fmax(*slowest, took);
        count++;
        previousEnd = start + kSGSingWindowFrames;
    }
    *average = total / count;
    return count;
}

// The main run loop turned until `done` holds or `seconds` pass; the loader hands back on the main queue.
static bool waitFor(double seconds, bool (^done)(void)) {
    double until = now() + seconds;
    while (!done() && now() < until) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
    return done();
}

// An MLModel whose every prediction fails, standing in for a Neural Engine copy whose window Core ML fails.
@interface SGFailingModel : MLModel
@end

@implementation SGFailingModel
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input error:(NSError **)error {
    if (error) *error = [NSError errorWithDomain:@"harness" code:1 userInfo:@{NSLocalizedDescriptionKey: @"refused, as Core ML can refuse a window"}];
    return nil;
}
@end

// The loader through its cases; hands back the separator it leaves Ready, both copies in it. With `neural`, the
// model's Neural Engine copy loads beside its CPU copy, as Sing.x has it on Automatic.
static SGSingSeparator *checkLoader(NSString *path, bool neural) {
    NSURL *url = [NSURL fileURLWithPath:path];
    SGSingLoaderSetForeground(YES);

    // A load past its deadline is abandoned and Sing is Failed; the mic off and on starts a fresh one at once,
    // which works while the first is still out, and the first is let go when it comes back.
    SGSingLoaderCPUDeadline = 0.2;
    SGSingLoaderWant(@[url], NO);
    waitFor(5, ^bool { return SGSingLoaderCurrentState() != SGSingLoaderLoading; });
    CHECK(SGSingLoaderCurrentState() == SGSingLoaderFailed && [SGSingLoaderError() containsString:@"did not load in"],
          "a load past its deadline is abandoned, and Sing is Failed: %s", SGSingLoaderError().UTF8String ?: "(no reason)");
    SGSingLoaderCPUDeadline = 120;
    SGSingLoaderWant(@[url], NO);
    CHECK(SGSingLoaderCurrentState() == SGSingLoaderFailed && SGSingLoaderAttempts() == 1, "Failed stays Failed until the mic is switched off and on");
    SGSingLoaderRelease();
    double began = now();
    SGSingLoaderWant(@[url], neural);
    SGSingLoaderWant(@[url], neural);
    CHECK(SGSingLoaderAttempts() == 2 && SGSingLoaderOutstanding() == 2, "off and on starts a fresh load beside the abandoned one, and a second want joins it (%u loads, %u out)",
          SGSingLoaderAttempts(), SGSingLoaderOutstanding());
    waitFor(300, ^bool { return SGSingLoaderCurrentState() != SGSingLoaderLoading; });
    double ready = now() - began;
    SGSingSeparator *separator = SGSingLoaderSeparator();
    CHECK(SGSingLoaderCurrentState() == SGSingLoaderReady && separator, "the CPU copy loads and warms in %.1f s, and Sing is Ready", ready);
    waitFor(300, ^bool { return SGSingLoaderOutstanding() == 0 && SGSingLoaderFastState() != SGSingFastLoading; });
    CHECK(SGSingLoaderSeparator() == separator, "the abandoned load came back and was let go: the separator is still the fresh load's");
    if (neural) {
        CHECK(SGSingLoaderFastState() == SGSingFastReady, "then the Neural Engine copy loads and warms beside it, %.1f s after the want (state %ld)",
              now() - began, (long)SGSingLoaderFastState());
    } else {
        CHECK(SGSingLoaderFastState() == SGSingFastNone, "and no Neural Engine copy loads (state %ld)", (long)SGSingLoaderFastState());
    }

    // Kept over a quick off and on, dropped once the time kept has passed.
    SGSingLoaderKeepSeconds = 1.5;
    SGSingLoaderRelease();
    waitFor(0.5, ^bool { return false; });
    SGSingLoaderWant(@[url], neural);
    waitFor(2, ^bool { return false; });
    CHECK(SGSingLoaderSeparator() == separator && SGSingLoaderAttempts() == 2 + neural,
          "switched off and on within the time kept, the copies are still there and nothing loads (%u loads)", SGSingLoaderAttempts());
    SGSingLoaderRelease();
    waitFor(3, ^bool { return SGSingLoaderCurrentState() == SGSingLoaderIdle; });
    CHECK(SGSingLoaderCurrentState() == SGSingLoaderIdle && !SGSingLoaderSeparator(), "left off past the time kept, the copies are dropped");

    // A purge during a load: what the load brings back is let go.
    SGSingLoaderWant(@[url], NO);
    SGSingLoaderPurge(@"the harness purges during the load");
    waitFor(300, ^bool { return SGSingLoaderOutstanding() == 0; });
    waitFor(0.5, ^bool { return false; });
    CHECK(SGSingLoaderCurrentState() == SGSingLoaderIdle && !SGSingLoaderSeparator(), "a load purged on its way is let go when it comes back");

    // Another model wanted (the update in place of the old one), here the same files through a link: the first model's
    // copies go at once and the other loads.
    SGSingLoaderKeepSeconds = 60;
    NSString *link = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"sing-other-%d.mlmodelc", getpid()]];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:link withDestinationPath:path error:nil];
    SGSingLoaderWant(@[url], NO);
    waitFor(300, ^bool { return SGSingLoaderCurrentState() != SGSingLoaderLoading; });
    SGSingSeparator *first = SGSingLoaderSeparator();
    SGSingLoaderWant(@[[NSURL fileURLWithPath:link]], NO);
    CHECK(first && SGSingLoaderCurrentState() == SGSingLoaderLoading && !SGSingLoaderSeparator(), "another model wanted: the first's copies go at once and it loads");
    waitFor(300, ^bool { return SGSingLoaderCurrentState() != SGSingLoaderLoading; });
    CHECK(SGSingLoaderSeparator() && SGSingLoaderSeparator() != first && [SGSingLoaderURLs().firstObject.path isEqualToString:link], "and Sing is Ready on it");
    [NSFileManager.defaultManager removeItemAtPath:link error:nil];

    // The separator for the rest of the run, both copies in it, as Sing.x has it (the first model again).
    SGSingLoaderWant(@[url], neural);
    waitFor(300, ^bool { return SGSingLoaderCurrentState() != SGSingLoaderLoading && SGSingLoaderFastState() != SGSingFastLoading; });
    separator = SGSingLoaderSeparator();
    CHECK(separator != nil && [SGSingLoaderURLs() isEqual:@[url]], "loaded again for the rest of the run");
    return separator;
}

// `sing skipped <model.mlmodelc>`: too little memory for the Neural Engine copy as the CPU's comes in, and enough later. Each
// return to Spotify looks again, and a want alone does not.
static int runSkipped(NSString *path) {
    NSArray<NSURL *> *urls = @[[NSURL fileURLWithPath:path]];
    __block int told = 0;
    SGSingLoaderSetChanged(^{ told++; });
    SGSingLoaderSetForeground(YES);
    SGSingLoaderMemoryLeft = 100ull * 1000 * 1000;
    SGSingLoaderWant(urls, YES);
    CHECK(SGSingLoaderCurrentState() == SGSingLoaderFailed, "with 0.1 GB left no copy loads");
    SGSingLoaderRelease();
    SGSingLoaderMemoryLeft = 0;
    SGSingLoaderWant(urls, YES);
    SGSingLoaderMemoryLeft = 100ull * 1000 * 1000;
    waitFor(300, ^bool { return SGSingLoaderCurrentState() != SGSingLoaderLoading; });
    waitFor(0.5, ^bool { return false; });
    CHECK(SGSingLoaderCurrentState() == SGSingLoaderReady && SGSingLoaderFastState() == SGSingFastSkipped, "with too little left after the CPU copy, no Neural Engine copy loads");
    int before = told;
    for (int i = 0; i < 5; i++) SGSingLoaderWant(urls, YES);
    waitFor(0.5, ^bool { return false; });
    CHECK(told == before && SGSingLoaderFastState() == SGSingFastSkipped, "wanted again, nothing loads and nobody is told (%d times)", told - before);
    SGSingLoaderSetForeground(NO);
    SGSingLoaderSetForeground(YES);
    waitFor(0.5, ^bool { return false; });
    CHECK(SGSingLoaderFastState() == SGSingFastSkipped && SGSingLoaderOutstanding() == 0, "back in Spotify with as little, nothing loads");
    SGSingLoaderMemoryLeft = 4000ull * 1000 * 1000;
    SGSingLoaderSetForeground(NO);
    SGSingLoaderSetForeground(YES);
    waitFor(600, ^bool { return SGSingLoaderFastState() != SGSingFastLoading; });
    CHECK(SGSingLoaderFastState() == SGSingFastReady, "with the memory back, the return to Spotify loads the Neural Engine copy (state %ld)", (long)SGSingLoaderFastState());
    SGSingLoaderPurge(nil);
    return sg_failures ? 1 : 0;
}

// One load of a copy at a time, without a model: Core ML's first load hangs and the rest fail. What is wanted meanwhile waits, one
// abandoned as it waits never begins, and the last begins once the hung one is past its deadline and Spotify is in front, with a
// whole deadline of its own.
static void checkLoadsInTurn(void) {
    Method method = class_getClassMethod(MLModel.class, @selector(modelWithContentsOfURL:configuration:error:));
    dispatch_semaphore_t hung = dispatch_semaphore_create(0);
    __block atomic_int begun = 0;
    IMP original = method_setImplementation(method, imp_implementationWithBlock(^id(id self, NSURL *url, id configuration, NSError **error) {
        if (atomic_fetch_add(&begun, 1) == 0) dispatch_semaphore_wait(hung, DISPATCH_TIME_FOREVER);
        else usleep(700000);
        *error = [NSError errorWithDomain:@"harness" code:1 userInfo:@{NSLocalizedDescriptionKey: @"refused"}];
        return nil;
    }));
    NSArray<NSURL *> *(^model)(int) = ^(int i) { return @[[NSURL fileURLWithPath:[NSString stringWithFormat:@"/model-%d", i]]]; };
    SGSingLoaderSetForeground(YES);
    SGSingLoaderCPUDeadline = 1;
    for (int i = 0; i < 4; i++) {
        SGSingLoaderWant(model(i), NO);
        waitFor(0.15, ^bool { return false; });
    }
    CHECK(atomic_load(&begun) == 1 && SGSingLoaderOutstanding() == 2, "four models wanted while the first hangs: one load runs and the last waits (%d begun, %u out)",
          atomic_load(&begun), SGSingLoaderOutstanding());
    SGSingLoaderSetForeground(NO);
    waitFor(1, ^bool { return false; });
    CHECK(atomic_load(&begun) == 1, "past the hung one's deadline behind Spotify, nothing begins (%d begun)", atomic_load(&begun));
    SGSingLoaderSetForeground(YES);
    waitFor(5, ^bool { return SGSingLoaderCurrentState() != SGSingLoaderLoading; });
    CHECK(atomic_load(&begun) == 2 && [SGSingLoaderError() containsString:@"refused"],
          "back in front the last begins, and what Core ML says of it counts (%d begun: %s)", atomic_load(&begun), SGSingLoaderError().UTF8String);
    dispatch_semaphore_signal(hung);
    waitFor(1, ^bool { return SGSingLoaderOutstanding() == 0; });
    CHECK(SGSingLoaderOutstanding() == 0 && atomic_load(&begun) == 2, "the hung one back at last begins nothing (%u out)", SGSingLoaderOutstanding());
    SGSingLoaderRelease();
    SGSingLoaderCPUDeadline = 120;
    method_setImplementation(method, original);
}

// The Neural Engine copy compiles ahead of the mic, which goes on with room for a first CPU copy and none for one beside a
// load: the CPU copy waits for the compile and then loads, in front of Spotify only and only while the mic is on.
static void checkWaitsForCompile(void) {
    Method method = class_getClassMethod(MLModel.class, @selector(modelWithContentsOfURL:configuration:error:));
    dispatch_semaphore_t compile = dispatch_semaphore_create(0);
    __block atomic_int cpu = 0;
    IMP original = method_setImplementation(method, imp_implementationWithBlock(^id(id self, NSURL *url, MLModelConfiguration *configuration, NSError **error) {
        if (configuration.computeUnits == MLComputeUnitsCPUOnly) atomic_fetch_add(&cpu, 1);
        else dispatch_semaphore_wait(compile, DISPATCH_TIME_FOREVER);
        *error = [NSError errorWithDomain:@"harness" code:1 userInfo:@{NSLocalizedDescriptionKey: @"refused"}];
        return nil;
    }));
    NSArray<NSURL *> *model = @[[NSURL fileURLWithPath:@"/model"]];
    SGSingLoaderMemoryLeft = 1200ull * 1000 * 1000;
    for (int round = 0; round < 3; round++) {
        atomic_store(&cpu, 0);
        SGSingLoaderSetForeground(YES);
        CHECK(SGSingLoaderPrepareNeural(model, nil), "round %d: the compile ahead starts", round);
        SGSingLoaderWant(model, NO);
        waitFor(0.2, ^bool { return false; });
        CHECK(SGSingLoaderCurrentState() == SGSingLoaderLoading && !SGSingLoaderError() && !atomic_load(&cpu),
              "the mic on during the compile: Sing is loading, not failed, and no CPU copy loads beside it (%s)", SGSingLoaderError().UTF8String ?: "no error");
        if (round == 1) SGSingLoaderSetForeground(NO);
        if (round == 2) SGSingLoaderRelease();
        dispatch_semaphore_signal(compile);
        waitFor(1, ^bool { return SGSingLoaderCurrentState() == SGSingLoaderFailed; });
        if (round == 1) {
            CHECK(!atomic_load(&cpu) && SGSingLoaderCurrentState() == SGSingLoaderLoading, "the compile back behind Spotify: no load starts there");
            SGSingLoaderSetForeground(YES);
            waitFor(1, ^bool { return SGSingLoaderCurrentState() == SGSingLoaderFailed; });
        }
        if (round == 2) {
            CHECK(!atomic_load(&cpu) && SGSingLoaderCurrentState() == SGSingLoaderIdle, "the mic off before the compile is back: nothing loads");
            continue;
        }
        CHECK(atomic_load(&cpu) == 1 && [SGSingLoaderError() containsString:@"refused"], "the compile back and Spotify in front: the CPU copy loads (%d, %s)",
              atomic_load(&cpu), SGSingLoaderError().UTF8String ?: "no error");
        SGSingLoaderRelease();
    }
    SGSingLoaderMemoryLeft = 0;
    method_setImplementation(method, original);
}

static double footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS ? info.phys_footprint / 1e6 : NAN;
}

// What malloc holds, the engine's and the separator's buffers with it; the rest of the footprint is Core ML's.
static double heap(void) {
    malloc_statistics_t held;
    malloc_zone_statistics(NULL, &held);
    return held.size_in_use / 1e6;
}

static double cpuSeconds(void) {
    struct rusage usage;
    getrusage(RUSAGE_SELF, &usage);
    return usage.ru_utime.tv_sec + usage.ru_stime.tv_sec + (usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6;
}

// `sing memory <model.mlmodelc> <another> ...`: what the models leave behind. Ten rounds of each in turn and then the first two
// together (as Combined), both copies loaded each time; ten changes that each come while the CPU copy loads, ten while the Neural
// Engine's does; then off, and dropped once the time kept has passed.
static int runMemory(int count, char **paths) {
    NSMutableArray<NSArray<NSURL *> *> *picks = [NSMutableArray array];
    for (int i = 0; i < count; i++) [picks addObject:@[[NSURL fileURLWithPath:@(paths[i])]]];
    if (count > 1) [picks addObject:@[picks[0][0], picks[1][0]]];
    SGSingLoaderSetForeground(YES);
    __block double most = 0;
    __block unsigned out = 0;
    bool (^settled)(void) = ^bool {
        most = fmax(most, footprint());
        out = MAX(out, SGSingLoaderOutstanding());
        return SGSingLoaderOutstanding() == 0 && SGSingLoaderCurrentState() != SGSingLoaderLoading && SGSingLoaderFastState() != SGSingFastLoading;
    };
    void (^print)(const char *) = ^(const char *when) {
        printf("%-34s footprint %6.1f MB (at most %6.1f), malloc %5.1f MB, %u loads started, %u out at most, %.1f s of CPU\n", when, footprint(), most, heap(),
               SGSingLoaderAttempts(), out, cpuSeconds());
        fflush(stdout);
        most = 0, out = 0;
    };
    print("at the start");
    for (int round = 1; round <= 10; round++) {
        for (NSArray<NSURL *> *pick in picks) @autoreleasepool {
            SGSingLoaderWant(pick, YES);
            waitFor(300, settled);
        }
        print([NSString stringWithFormat:@"round %d", round].UTF8String);
    }
    for (int neural = 0; neural < 2; neural++) {
        for (int i = 0; i < 10; i++) @autoreleasepool {
            SGSingLoaderWant(picks[i % picks.count], YES);
            waitFor(neural ? 300 : 0.05, ^bool { settled(); return neural && SGSingLoaderFastState() != SGSingFastNone; });
        }
        waitFor(300, settled);
        print(neural ? "ten changes in Neural Engine loads" : "ten changes in CPU loads");
    }
    SGSingLoaderKeepSeconds = 2;
    SGSingLoaderRelease();
    waitFor(5, ^bool { return false; });
    CHECK(!SGSingLoaderSeparator() && SGSingLoaderOutstanding() == 0, "off, both copies are dropped and no load is out");
    print("off, past the time kept");
    SGSingEngine *engine = SGSingEngineCreate();
    print("an engine made, nothing played");
    SGSingEngineDestroy(engine);
    print("the engine gone");
    return sg_failures ? 1 : 0;
}

// Each window on the faster copy while it is in; a failed one done again on the CPU's, which keeps the rest until
// another faster copy is handed over.
static void checkCopies(SGSingSeparator *separator, Audio mix, bool hasFast) {
    float *vl = calloc(kSGSingWindowFrames, sizeof(float)), *vr = calloc(kSGSingWindowFrames, sizeof(float));
    NSError *error;
    SGSingSeparatorStats before = [separator stats];
    if (hasFast) {
        [separator separateLeft:mix.left right:mix.right vocalsLeft:vl vocalsRight:vr error:&error];
        SGSingSeparatorStats stats = [separator stats];
        CHECK(stats.fast && stats.windows[1] == before.windows[1] + 1, "a window goes to the Neural Engine copy");
        before = stats;
    }
    // The fast copy swapped for one that fails, then for a working one.
    SGFailingModel *failing = [SGFailingModel alloc];
    [separator setFastModels:@[failing] named:@"failing"];
    BOOL ok = [separator separateLeft:mix.left right:mix.right vocalsLeft:vl vocalsRight:vr error:&error];
    SGSingSeparatorStats stats = [separator stats];
    CHECK(ok && stats.fallbacks == before.fallbacks + 1 && stats.windows[0] == before.windows[0] + 1 && !stats.fast && stats.fastFailed,
          "a window the faster copy fails is done again on the CPU's (%s)", ok ? "separated" : error.localizedDescription.UTF8String);
    [separator separateLeft:mix.left right:mix.right vocalsLeft:vl vocalsRight:vr error:&error];
    stats = [separator stats];
    CHECK(stats.fallbacks == before.fallbacks + 1 && stats.windows[0] == before.windows[0] + 2, "and the failed copy is not tried again");
    [separator setFastModels:nil named:nil];
    free(vl);
    free(vr);
}

// The model's Neural Engine copy against its CPU copy on the same window: the vocals they find alike. The CPU's window
// is had with the Neural Engine copy dropped, which is then loaded again (from Core ML's cache).
static void checkNeuralMatches(SGSingSeparator *separator, Audio mix, NSString *path) {
    size_t at = (size_t)kSGSingRate * 5;
    Audio cpu = makeAudio(kSGSingWindowFrames), neural = makeAudio(kSGSingWindowFrames);
    NSError *error;
    SGSingLoaderDropFast(nil);
    BOOL cpuOK = [separator separateLeft:mix.left + at right:mix.right + at vocalsLeft:cpu.left vocalsRight:cpu.right error:&error];
    bool onCPU = ![separator stats].fast;
    SGSingLoaderWant(@[[NSURL fileURLWithPath:path]], YES);
    waitFor(300, ^bool { return SGSingLoaderFastState() != SGSingFastLoading; });
    double began = now();
    BOOL neuralOK = [separator separateLeft:mix.left + at right:mix.right + at vocalsLeft:neural.left vocalsRight:neural.right error:&error];
    double took = now() - began;
    bool onNeural = [separator stats].fast;
    double alike = snr(cpu, neural, kSGSingWindowFrames / 8, kSGSingWindowFrames * 7 / 8);
    CHECK(cpuOK && neuralOK && onCPU && onNeural && alike > 25,
          "on the same window the Neural Engine copy (%.0f ms) finds the vocals the CPU copy does, %.1f dB apart", took * 1000, alike);
}

// The Neural Engine copy past its deadline: it times out and the CPU's carries on; asked for no Neural Engine copy then,
// as Sing.x does once it has failed, the windows stay on the CPU's.
static void checkNeuralFallback(NSString *path) {
    NSURL *url = [NSURL fileURLWithPath:path];
    SGSingSeparator *separator = SGSingLoaderSeparator();
    SGSingLoaderWant(@[url], NO);
    CHECK(SGSingLoaderFastState() == SGSingFastNone && ![separator stats].fast, "asked for none, the Neural Engine copy is dropped");
    SGSingLoaderNeuralDeadline = 0.001;
    SGSingLoaderWant(@[url], YES);
    waitFor(60, ^bool { return SGSingLoaderFastState() != SGSingFastLoading; });
    CHECK(SGSingLoaderFastState() == SGSingFastTimedOut && SGSingLoaderSeparator() == separator && SGSingLoaderCurrentState() == SGSingLoaderReady,
          "the Neural Engine copy past its deadline times out, and Sing stays Ready on the CPU's");
    SGSingLoaderNeuralDeadline = 600;
    SGSingLoaderWant(@[url], NO);
    float *vl = calloc(kSGSingWindowFrames, sizeof(float)), *vr = calloc(kSGSingWindowFrames, sizeof(float));
    float *silence = calloc(kSGSingWindowFrames, sizeof(float));
    NSError *error;
    BOOL ok = [separator separateLeft:silence right:silence vocalsLeft:vl vocalsRight:vr error:&error];
    CHECK(ok && ![separator stats].fast && SGSingLoaderFastState() == SGSingFastNone, "then asked for none, nothing loads and the windows go to the CPU's");
    waitFor(300, ^bool { return SGSingLoaderOutstanding() == 0; });
    free(vl);
    free(vr);
    free(silence);
}

// Which device Core ML means to run each operation on, counted, where the OS can tell.
static void describePlan(NSString *path, bool neural) {
    if (@available(macOS 14.4, *)) {
        MLModelConfiguration *configuration = [MLModelConfiguration new];
        configuration.computeUnits = neural ? MLComputeUnitsCPUAndNeuralEngine : MLComputeUnitsCPUOnly;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [MLComputePlan loadContentsOfURL:[NSURL fileURLWithPath:path] configuration:configuration completionHandler:^(MLComputePlan *plan, NSError *error) {
            NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
            MLModelStructureProgramFunction *main = plan.modelStructure.program.functions[@"main"];
            for (MLModelStructureProgramOperation *operation in main.block.operations) {
                MLComputePlanDeviceUsage *usage = [plan computeDeviceUsageForMLProgramOperation:operation];
                if (!usage) continue;
                id<MLComputeDeviceProtocol> device = usage.preferredComputeDevice;
                NSString *name = [device isKindOfClass:MLNeuralEngineComputeDevice.class] ? @"Neural Engine"
                               : [device isKindOfClass:MLGPUComputeDevice.class] ? @"GPU" : @"CPU";
                counts[name] = @(counts[name].intValue + 1);
            }
            printf("  info  the plan on %s: %s\n", neural ? "the CPU and Neural Engine" : "the CPU", counts.description.UTF8String);
            dispatch_semaphore_signal(done);
        }];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    }
}

#pragma mark - the engine

typedef struct {
    Audio source;
    size_t pulled;
    bool limited;      // Spotify has decoded only up to `decoded`
    size_t decoded;
} Source;

// As Spotify's mixer: past what is decoded the sound is marked silent and does not move on, and a pull asked to stop
// there (`sounding`) does.
static OSStatus pullSource(void *context, UInt32 frames, float *left, float *right, UInt32 *sounding) {
    Source *source = context;
    size_t has = !source->limited ? frames : source->decoded > source->pulled ? MIN(frames, source->decoded - source->pulled) : 0;
    if (sounding) *sounding = (UInt32)has;
    for (UInt32 i = 0; i < frames; i++) {
        size_t at = source->pulled + i;
        left[i] = i < has && at < source->source.frames ? source->source.left[at] : 0;
        right[i] = i < has && at < source->source.frames ? source->source.right[at] : 0;
    }
    source->pulled += has;
    return noErr;
}

typedef void(malloc_logger_t)(uint32_t type, uintptr_t arg1, uintptr_t arg2, uintptr_t arg3, uintptr_t result, uint32_t skip);
extern malloc_logger_t *malloc_logger;
static pthread_t sg_renderThread;
static atomic_bool sg_inRender;
static atomic_uint sg_renderAllocations;

static void countAllocation(uint32_t type, uintptr_t a, uintptr_t b, uintptr_t c, uintptr_t result, uint32_t skip) {
    if (atomic_load_explicit(&sg_inRender, memory_order_relaxed) && pthread_equal(pthread_self(), sg_renderThread)) {
        atomic_fetch_add_explicit(&sg_renderAllocations, 1, memory_order_relaxed);
    }
}

// Plays `mix` through the engine in real time, in buffers of `slice`; `script` is called once a buffer with the
// seconds played, for the test to switch things.
static Audio play(SGSingEngine *engine, Audio mix, Source *source, UInt32 slice, double seconds, void (^script)(double played)) {
    Audio out = makeAudio((size_t)(seconds * kSGSingRate));
    sg_renderThread = pthread_self();
    double began = now();
    for (size_t done = 0; done + slice <= out.frames; done += slice) {
        script((double)done / kSGSingRate);
        atomic_store(&sg_inRender, true);
        SGSingEngineRender(engine, slice, out.left + done, out.right + done, pullSource, source);
        atomic_store(&sg_inRender, false);
        double due = began + (double)(done + slice) / kSGSingRate;
        double wait = due - now();
        if (wait > 0) usleep((useconds_t)(wait * 1e6));
    }
    return out;
}

static void checkEngine(SGSingSeparator *separator, Audio mix, Audio voice, Audio offlineVocals) {
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetLevel(engine, 0);
    Source source = {mix, 0};
    // On from the first buffer, so the engine's windows fall where the offline pass's do; off at 17 s.
    SGSingEngineSetOn(engine, true);
    __block double leadAtOn = 0, leadAtOff = 0, leadMax = 0;
    malloc_logger = countAllocation;
    Audio out = play(engine, mix, &source, 1024, fmin(mix.frames / (double)kSGSingRate, 28), ^(double played) {
        double lead = SGSingEngineLead(engine);
        leadMax = fmax(leadMax, lead);
        if (played >= 12 && leadAtOn == 0) leadAtOn = lead;
        if (played >= 17 && SGSingEngineOn(engine)) SGSingEngineSetOn(engine, false);
        if (played >= 27) leadAtOff = lead;
    });
    malloc_logger = NULL;
    CHECK(atomic_load(&sg_renderAllocations) == 0, "no allocation on the render thread (%u)", atomic_load(&sg_renderAllocations));
    SGSingEngineStats stats = SGSingEngineReadStats(engine);
    printf("  info  lead at 12 s %.2f s (at most %.2f s, target %.2f s), %llu windows at %.0f ms average, %llu frames played dry while on\n",
           leadAtOn, leadMax, stats.targetLead, stats.windows, stats.averageMS, stats.dryFrames);
    CHECK(leadAtOn > 2 && leadAtOn < 7, "with Sing on the engine pulls ahead of what plays (%.2f s)", leadAtOn);
    CHECK(leadAtOff > 2, "switched off it keeps the lead and plays it on (%.2f s)", leadAtOff);
    size_t skipped = (size_t)llround(stats.dropped * kSGSingRate);
    // What plays is the mixer's frames in order, from 6 s to 16 s the mix less the vocals the offline pass finds,
    // with the vocals at 0.
    size_t from = 6 * kSGSingRate, to = 16 * kSGSingRate;
    Audio expected = makeAudio(out.frames), instrumental = makeAudio(out.frames);
    for (size_t i = 0; i < out.frames; i++) {
        expected.left[i] = mix.left[i] - offlineVocals.left[i];
        expected.right[i] = mix.right[i] - offlineVocals.right[i];
        instrumental.left[i] = mix.left[i] - voice.left[i];
        instrumental.right[i] = mix.right[i] - voice.right[i];
    }
    double first = 0;
    for (size_t i = 0; i < kSGSingRate; i++) first = fmax(first, fabs(out.left[i] - mix.left[i]) + fabs(out.right[i] - mix.right[i]));
    CHECK(first == 0, "while the lead fills the mix plays dry (%.2g)", first);
    double match = snr(expected, out, from, to);
    CHECK(match > 25, "then what plays is the mix less the vocals the offline pass finds (%.1f dB)", match);
    printf("  info  the karaoke against the true instrumental: %.1f dB; the mix's own: %.1f dB\n", snr(instrumental, out, from, to), snr(instrumental, mix, from, to));
    double after = 0;
    size_t firstOff = 0;
    for (size_t i = 26 * kSGSingRate; i < out.frames / 1024 * 1024 && i + skipped < mix.frames; i++) {
        double d = fabs(out.left[i] - mix.left[i + skipped]) + fabs(out.right[i] - mix.right[i + skipped]);
        if (d > 1e-6 && !firstOff) firstOff = i;
        after = fmax(after, d);
    }
    if (firstOff) printf("  info  first difference at %.4f s: out %g, mix %g, mix a frame on %g\n", firstOff / (double)kSGSingRate, out.left[firstOff], mix.left[firstOff], mix.left[firstOff + 1]);
    CHECK(after < 1e-6 && skipped == 0, "off again, the mix plays on where it was, nothing skipped (%.2g, %.2f s dropped)", after, stats.dropped);
    writeWAV(@"engine.wav", out);

    // The level: at 2 only the vocals play.
    SGSingEngine *loud = SGSingEngineCreate();
    SGSingEngineSetSeparator(loud, separator);
    SGSingEngineSetLevel(loud, 2);
    SGSingEngineSetOn(loud, true);
    Source third = {mix, 0};
    __block double inAt = -1;
    __block int switches = 0;
    __block bool was = false;
    Audio alone = play(loud, mix, &third, 1024, 10, ^(double played) {
        bool mixing = SGSingEngineReadStats(loud).mixing;
        if (mixing && inAt < 0) inAt = played;
        switches += mixing != was;
        was = mixing;
    });
    printf("  info  at the top of the slider the vocals came in at %.2f s and switched %d times\n", inAt, switches);
    double vocalsOnly = snr(offlineVocals, alone, 6 * kSGSingRate, 9 * kSGSingRate);
    CHECK(vocalsOnly > 30, "at the top of the slider the vocals play alone (%.1f dB against the offline vocals)", vocalsOnly);
    SGSingEngineDestroy(loud);

    // A flush drops what was pulled ahead: the next frame out is the one the mixer hands over next.
    SGSingEngine *flushing = SGSingEngineCreate();
    SGSingEngineSetSeparator(flushing, separator);
    Source second = {mix, 0}, *secondSource = &second;
    __block size_t pulledAtFlush = 0;
    __block bool flushed = false;
    Audio afterFlush = play(flushing, mix, &second, 512, 8, ^(double played) {
        if (!SGSingEngineOn(flushing)) SGSingEngineSetOn(flushing, true);
        if (played >= 5 && !flushed) {
            flushed = true;
            pulledAtFlush = secondSource->pulled;
            SGSingEngineFlush(flushing);
        }
    });
    size_t at = (size_t)(5 * kSGSingRate / 512 + 1) * 512;
    CHECK(fabsf(afterFlush.left[at] - mix.left[pulledAtFlush]) < 1e-6 && fabsf(afterFlush.left[at + 100] - mix.left[pulledAtFlush + 100]) < 1e-6,
          "after a flush the mixer's next frame plays next (%.0f s of lead dropped)", (pulledAtFlush - (size_t)(5 * kSGSingRate)) / (double)kSGSingRate);
    SGSingEngineDestroy(flushing);
    SGSingEngineDestroy(engine);
}

#pragma mark - the stage

// Every window is all vocals.
@interface SGWholeSeparator : SGSingSeparator
@end

@implementation SGWholeSeparator
- (BOOL)separateLeft:(const float *)left right:(const float *)right vocalsLeft:(float *)vocalsLeft vocalsRight:(float *)vocalsRight error:(NSError **)error {
    memcpy(vocalsLeft, left, kSGSingWindowFrames * sizeof(float));
    memcpy(vocalsRight, right, kSGSingWindowFrames * sizeof(float));
    return YES;
}
@end

// Whole windows back as vocals, as fast as asked: the first `fastWindows` at once, then `slow` seconds each; with a
// NaN in every window when `poison` is set.
@interface SGPacedSeparator : SGWholeSeparator
@property (nonatomic) int fastWindows;
@property double slow;   // atomic: changed while the worker runs a window
@property (nonatomic) bool poison;
@end

@implementation SGPacedSeparator {
    int _done;
}
- (BOOL)separateLeft:(const float *)left right:(const float *)right vocalsLeft:(float *)vocalsLeft vocalsRight:(float *)vocalsRight error:(NSError **)error {
    [super separateLeft:left right:right vocalsLeft:vocalsLeft vocalsRight:vocalsRight error:error];
    if (_poison) vocalsLeft[1000] = vocalsRight[2000] = NAN;
    if (_done++ >= _fastWindows) usleep((useconds_t)(self.slow * 1e6));
    return YES;
}
@end

// The lead without the model: what is reported against what was pulled and played, kept and played on when not
// separating, dropped by a flush, and the lead to take off a position counted at a moment.
static void checkHold(void) {
    size_t frames = 40 * kSGSingRate;
    Audio tone = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) tone.left[i] = tone.right[i] = (float)(0.5 * sin(2 * M_PI * 440 * i / kSGSingRate));
    SGSingEngine *engine = SGSingEngineCreate();
    SGPacedSeparator *steady = [[SGPacedSeparator alloc] initWithModel:nil];
    steady.fastWindows = INT_MAX;
    SGSingEngineSetSeparator(engine, steady);
    SGSingEngineSetLevel(engine, 1);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0}, *pulled = &source;
    __block double worst = 0, at1 = 0, leadAt1 = 0, leadAt8 = 0, heldLeast = 100, heldMost = 0, takeOffHeld = -1, leadAt12 = 0;
    __block double afterFlush = -1, takeOffFlushed = 0, leadAt19 = 0, leadAt21 = 0, droppedAt12 = -1;
    malloc_logger = countAllocation;
    Audio out = play(engine, tone, &source, 1024, 22, ^(double played) {
        // Between renders: what was pulled less what was played out, less what was dropped.
        double held = ((double)pulled->pulled - played * kSGSingRate) / kSGSingRate - SGSingEngineReadStats(engine).dropped;
        if (!SGSingEngineReadStats(engine).dropped || played > 12.1) worst = fmax(worst, fabs(SGSingEngineLead(engine) - held));
        // While the lead fills.
        if (played >= 1 && !at1) {
            at1 = CFAbsoluteTimeGetCurrent();
            leadAt1 = SGSingEngineLead(engine);
        }
        if (played >= 8 && !leadAt8) leadAt8 = SGSingEngineLead(engine);
        // Held (the heat, resting) from 8 s to 12 s, then separating again; off at 20 s.
        SGSingEngineSetPaused(engine, played >= 8 && played < 12);
        if (played >= 8.5 && played < 12) {
            heldLeast = fmin(heldLeast, SGSingEngineLead(engine));
            heldMost = fmax(heldMost, SGSingEngineLead(engine));
        }
        if (played >= 11 && takeOffHeld < 0) takeOffHeld = SGSingEngineLeadAt(engine, at1);
        // A pause or a seek: the flush drops the lead, read as dropped at once.
        if (played >= 12 && droppedAt12 < 0) {
            leadAt12 = SGSingEngineLead(engine);
            SGSingEngineFlush(engine);
            afterFlush = SGSingEngineLead(engine);
            takeOffFlushed = SGSingEngineLeadAt(engine, at1);
            droppedAt12 = SGSingEngineReadStats(engine).dropped;
        }
        if (played >= 19 && !leadAt19) leadAt19 = SGSingEngineLead(engine);
        if (played >= 20 && SGSingEngineOn(engine)) SGSingEngineSetOn(engine, false);
        if (played >= 21 && !leadAt21) leadAt21 = SGSingEngineLead(engine);
    });
    malloc_logger = NULL;
    double dropped = SGSingEngineReadStats(engine).dropped;
    CHECK(atomic_load(&sg_renderAllocations) == 0, "the lead: no allocation on the render thread (%u)", atomic_load(&sg_renderAllocations));
    CHECK(worst < 0.5 / kSGSingRate, "the lead reported is the frames pulled and not yet played, to the frame (off by %.0f at most)", worst * kSGSingRate);
    CHECK(heldLeast == leadAt8 && heldMost == leadAt8 && leadAt8 > leadAt1 + 1,
          "held at 8 s (the heat, resting), the %.2f s held are kept as they are (%.2f to %.2f s), none dropped or built", leadAt8, heldLeast, heldMost);
    CHECK(fabs(takeOffHeld - leadAt1) < 1100.0 / kSGSingRate,
          "a position counted at 1 s, as the lead filled, has the %.2f s held then taken off (%.2f s), not the %.2f s held later", leadAt1, takeOffHeld, leadAt8);
    double skippedBefore = 0;
    for (size_t i = 0; i < 12 * kSGSingRate; i++) skippedBefore = fmax(skippedBefore, fabsf(out.left[i] - tone.left[i]));
    CHECK(skippedBefore < 1e-6, "until the flush every frame plays in order, held or not: nothing skipped (%.2g)", skippedBefore);
    CHECK(afterFlush == 0 && droppedAt12 >= 0 && fabs(takeOffFlushed - (leadAt1 - leadAt12)) < 1100.0 / kSGSingRate,
          "a flush (a pause, a seek) drops the %.2f s at once: the lead reads %.2f s, and a position counted at 1 s has %.2f s taken off (%.2f less %.2f)",
          leadAt12, afterFlush, takeOffFlushed, leadAt1, leadAt12);
    size_t skipped = (size_t)llround(dropped * kSGSingRate);
    double after = 0;
    for (size_t i = 12.1 * kSGSingRate; i < 13 * kSGSingRate; i++) after = fmax(after, fabsf(out.left[i] - tone.left[i + skipped]));
    CHECK(after < 1e-6, "after it, the tone plays on from the mixer's next frame, %.2f s on (%.2g)", dropped, after);
    CHECK(leadAt19 > 2, "separating again from 12 s, the lead is built again (%.2f s at 19 s)", leadAt19);
    CHECK(fabs(leadAt21 - leadAt19) < 0.6, "switched off at 20 s, the lead is kept and plays on (%.2f s at 21 s)", leadAt21);
    SGSingEngineDestroy(engine);
}

// Spotify's output at 48 kHz (9.2.4 on takes the audio session's rate): the engine told so reports every second in
// 48000 frames, a cap in seconds holds that many, and each window goes to the model converted to 44.1 kHz and its
// vocals come back converted to 48: with every window all vocals and the vocals at 0, what plays is near silence only
// if the round trip lines up with the song.
static double energy(const float *samples, size_t from, size_t to);

// `played` is in the harness's seconds, kSGSingRate frames each.
static void checkRate(void) {
    size_t frames = 17 * kSGSingRate;
    Audio tone = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) tone.left[i] = tone.right[i] = (float)(0.5 * sin(2 * M_PI * 440.0 * i / kSGSingEngineRate48));
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetRate(engine, 96000);
    CHECK(SGSingEngineRate(engine) == kSGSingRate, "a rate the engine does not take leaves it at %.0f Hz", SGSingEngineRate(engine));
    SGSingEngineSetRate(engine, kSGSingEngineRate48);
    SGPacedSeparator *steady = [[SGPacedSeparator alloc] initWithModel:nil];
    steady.fastWindows = INT_MAX;
    SGSingEngineSetSeparator(engine, steady);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0}, *pulled = &source;
    __block double worst = 0, leadAt8 = 0, leadAt16 = 0;
    Audio out = play(engine, tone, &source, 1024, 16, ^(double played) {
        double lead = SGSingEngineLead(engine), held = ((double)pulled->pulled - llround(played * kSGSingRate)) / kSGSingEngineRate48;
        worst = fmax(worst, fabs(lead - held));
        if (played >= 8 && !leadAt8) {
            leadAt8 = lead;
            SGSingEngineSetLeadCap(engine, 1);
        }
        if (played >= 16 - 0.05 && !leadAt16) leadAt16 = lead;
    });
    CHECK(SGSingEngineRate(engine) == kSGSingEngineRate48 && worst < 1e-9, "at 48 kHz the lead is read in 48000 frames a second (off by %.2g s at worst)", worst);
    CHECK(leadAt8 > 2, "at 48 kHz the lead is built (%.2f s at 8 s)", leadAt8);
    CHECK(fabs(leadAt16 - 1) < 0.05, "capped at 1 s at 8 s, it drains to 48000 frames (%.2f s at 16 s)", leadAt16);
    size_t from = 4 * kSGSingEngineRate48, to = 8 * kSGSingEngineRate48;
    double removed = 10 * log10(energy(tone.left, from, to) / (energy(out.left, from, to) + 1e-20));
    CHECK(removed > 50, "at 48 kHz a window all vocals, converted for the model and back, takes the tone out (%.1f dB down from 4 s to 8 s)", removed);
    SGSingEngineDestroy(engine);
}

// The lead's cap (Sing.x: 0 while a seek or a skip is on its way, the time left on the queue's last track): a lead held
// past it drains at half speed with every frame played, the mixer then pulled as it plays, none of the budget spent
// however long it lasts; lifted, the lead is built again; and switched off, the lead kept drains to it too.
static void checkCap(void) {
    size_t frames = 32 * kSGSingRate;
    Audio tone = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) tone.left[i] = tone.right[i] = (float)(0.5 * sin(2 * M_PI * 440 * i / kSGSingRate));
    SGSingEngine *engine = SGSingEngineCreate();
    SGPacedSeparator *steady = [[SGPacedSeparator alloc] initWithModel:nil];
    steady.fastWindows = INT_MAX;
    SGSingEngineSetSeparator(engine, steady);
    SGSingEngineSetLevel(engine, 1);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0}, *pulled = &source;
    __block double leadAt6 = 0, emptyAt = 0, pulledAt6 = 0, pulledEmpty = 0, mostAfter = 0, leadAt25 = 0, leadAt30 = 0;
    __block bool gaveUp = false;
    malloc_logger = countAllocation;
    Audio out = play(engine, tone, &source, 1024, 30, ^(double played) {
        double lead = SGSingEngineLead(engine);
        if (played >= 6 && !leadAt6) {
            leadAt6 = lead;
            pulledAt6 = pulled->pulled;
            SGSingEngineSetLeadCap(engine, 0);
        }
        if (leadAt6 && !emptyAt && lead == 0) {
            emptyAt = played;
            pulledEmpty = pulled->pulled;
        }
        if (emptyAt && played < 18) mostAfter = fmax(mostAfter, lead);
        gaveUp |= SGSingEngineGaveUp(engine);
        if (played >= 18 && played < 25) SGSingEngineSetLeadCap(engine, INFINITY);
        if (played >= 25 && !leadAt25) {
            leadAt25 = lead;
            SGSingEngineSetOn(engine, false);
            SGSingEngineSetLeadCap(engine, 1);
        }
        if (played >= 30 - 0.05 && !leadAt30) leadAt30 = lead;
    });
    malloc_logger = NULL;
    double drained = emptyAt - 6, rate = (pulledEmpty - pulledAt6) / (drained * kSGSingRate);
    CHECK(emptyAt && fabs(drained - 2 * leadAt6) < 0.05 && fabs(rate - 0.5) < 0.02,
          "capped at 0 at 6 s, the %.2f s held drain in %.2f s, the mixer pulled at %.2fx", leadAt6, drained, rate);
    CHECK(mostAfter < 1100.0 / kSGSingRate, "then the mixer is pulled as it plays, the lead at most %.0f frames", mostAfter * kSGSingRate);
    CHECK(!gaveUp, "12 s capped while separating spends none of the 8 s budget");
    CHECK(leadAt25 > 2, "the cap lifted at 18 s, the lead is built again (%.2f s at 25 s)", leadAt25);
    CHECK(fabs(leadAt30 - 1) < 0.05, "switched off at 25 s with a cap of 1 s, the lead kept drains to it (%.2f s at 30 s)", leadAt30);
    double worst = 0;
    // play() renders whole buffers: the tail short of one is not played.
    for (size_t i = 0; i < out.frames / 1024 * 1024; i++) worst = fmax(worst, fabsf(out.left[i] - tone.left[i]));
    CHECK(worst < 1e-6, "through it all every frame plays in order, nothing skipped (%.2g)", worst);
    CHECK(atomic_load(&sg_renderAllocations) == 0, "the cap: no allocation on the render thread (%u)", atomic_load(&sg_renderAllocations));
    SGSingEngineDestroy(engine);
}

// A decoder slower than the lead fills (Spotify on a slow network): its mixer marks what it has not decoded silent, and
// none of that is taken into the lead; reading ahead stops there and tries again at the next render, so the lead fills
// as fast as the decoder lets it. A stall of the decoder plays through on the lead, which is read again after it.
static void checkStarved(void) {
    size_t frames = 14 * kSGSingRate;
    Audio tone = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) tone.left[i] = tone.right[i] = (float)(0.5 * sin(2 * M_PI * 440 * i / kSGSingRate));
    SGSingEngine *engine = SGSingEngineCreate();
    SGPacedSeparator *steady = [[SGPacedSeparator alloc] initWithModel:nil];
    steady.fastWindows = INT_MAX;
    SGSingEngineSetSeparator(engine, steady);
    SGSingEngineSetLevel(engine, 1);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0, true, 0}, *pulled = &source;
    __block double worst = 0, leadAt6 = 0, leastInStall = 100, leadAt12 = 0;
    __block unsigned long long stopsAt6 = 0, stopsAt12 = 0, windowsAt8 = 0, windowsAt12 = 0;
    malloc_logger = countAllocation;
    Audio out = play(engine, tone, &source, 1024, 12.5, ^(double played) {
        // Decoded at 1.5 times what plays from a quarter second in, stalled from 6 s to 8 s.
        double decoding = played - fmin(fmax(played - 6, 0), 2);
        pulled->decoded = (size_t)((0.25 + 1.5 * decoding) * kSGSingRate);
        worst = fmax(worst, fabs(SGSingEngineLead(engine) - ((double)pulled->pulled - played * kSGSingRate) / kSGSingRate));
        if (played >= 6 && !leadAt6) {
            leadAt6 = SGSingEngineLead(engine);
            stopsAt6 = SGSingEngineReadStats(engine).aheadStops;
        }
        if (played >= 6 && played < 8.1) leastInStall = fmin(leastInStall, SGSingEngineLead(engine));
        if (played >= 8 && !windowsAt8) windowsAt8 = SGSingEngineReadStats(engine).windows;
        if (played >= 12 && !leadAt12) {
            leadAt12 = SGSingEngineLead(engine);
            stopsAt12 = SGSingEngineReadStats(engine).aheadStops;
            windowsAt12 = SGSingEngineReadStats(engine).windows;
        }
    });
    malloc_logger = NULL;
    CHECK(worst < 0.5 / kSGSingRate, "a slow decoder: the lead is the frames the decoder handed over and not yet played, to the frame (off by %.0f at most): "
          "none marked silent is taken in", worst * kSGSingRate);
    CHECK(stopsAt6 > 100 && leadAt6 > 2, "reading ahead stopped at the decoder %llu times by 6 s and tried again each next render, the lead "
          "filling as the decoder let it (%.2f s at 6 s)", stopsAt6, leadAt6);
    CHECK(leastInStall > 0.5 && leastInStall < leadAt6 - 1, "a 2 s stall of the decoder at 6 s plays through on the lead (down to %.2f s)", leastInStall);
    CHECK(leadAt12 > 2 && stopsAt12 > stopsAt6, "after it the lead is read again (%.2f s at 12 s, %llu stops)", leadAt12, stopsAt12);
    CHECK(windowsAt12 > windowsAt8, "and the model runs windows again, the worker asleep through the stall woken (%llu by 8 s, %llu by 12 s)",
          windowsAt8, windowsAt12);
    double gap = 0;
    for (size_t i = 0; i < 12 * kSGSingRate; i++) gap = fmax(gap, fabsf(out.left[i] - tone.left[i]));
    CHECK(gap < 1e-6, "what plays is the song with no gap and every frame in order, the stall included (%.2g)", gap);
    CHECK(atomic_load(&sg_renderAllocations) == 0, "a slow decoder: no allocation on the render thread (%u)", atomic_load(&sg_renderAllocations));
    SGSingEngineDestroy(engine);
}

// A track reached as the last one ends: Spotify reports it 0.1 s after its first frame is handed over, the last one's
// end still in the lead. Its position as Sing.x's -position takes it, Spotify's own run on from the report less the lead
// held then and never below 0, starts at the frame where its audio starts; with the lead taken off before running on,
// as it was, it ran from the report.
static void checkBoundary(void) {
    size_t frames = 14 * kSGSingRate, boundary = 8 * kSGSingRate;
    Audio tone = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) tone.left[i] = tone.right[i] = (float)(0.5 * sin(2 * M_PI * (i < boundary ? 440 : 660) * i / kSGSingRate));
    SGSingEngine *engine = SGSingEngineCreate();
    SGPacedSeparator *steady = [[SGPacedSeparator alloc] initWithModel:nil];
    steady.fastWindows = INT_MAX;
    SGSingEngineSetSeparator(engine, steady);
    SGSingEngineSetLevel(engine, 1);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0}, *pulled = &source;
    __block CFAbsoluteTime reported = 0;
    __block double handed = 0, leadThen = 0, starts = -1, startedBefore = -1, at2 = -1;
    play(engine, tone, &source, 1024, 12, ^(double played) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (!reported && pulled->pulled >= boundary + kSGSingRate / 10) {
            reported = now;
            handed = (double)(pulled->pulled - boundary) / kSGSingRate;
            // Read soon after the report, as Sing.x's tick reads it.
            leadThen = SGSingEngineLeadAt(engine, reported);
        }
        if (!reported) return;
        double lead = SGSingEngineLeadAt(engine, reported), since = now - reported;
        double heard = fmax(0, handed + since - lead), before = fmax(0, handed - lead) + since;
        if (heard > 0 && starts < 0) starts = played;
        if (before > 0 && startedBefore < 0) startedBefore = played;
        if (played >= 10 && at2 < 0) at2 = heard;
    });
    double edge = (double)boundary / kSGSingRate;
    CHECK(fabs(starts - edge) < 0.05, "the next track reported %.2f s into it with %.2f s held: its position starts with %.3f s played, where its "
          "first frame plays (%.3f s)", handed, leadThen, starts, edge);
    CHECK(fabs(at2 - 2) < 0.05, "and reads %.3f s as 2 s of it have played", at2);
    CHECK(startedBefore >= 0 && startedBefore < edge - 2, "with the lead taken off before running on, it started at the report, %.2f s played, "
          "%.2f s early", startedBefore, edge - startedBefore);
    SGSingEngineDestroy(engine);
}

// The seconds from a seek to the vocals going, for a model that takes `model` seconds a window and a decoder `pace` times
// as fast as the song (0 for one with all of it decoded), and how often they come back after.
static double startAfterSeek(double model, double pace, int *back) {
    SGSingEngine *engine = SGSingEngineCreate();
    SGPacedSeparator *separator = [[SGPacedSeparator alloc] initWithModel:nil];
    separator.slow = model;
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetOn(engine, true);
    Source source = {makeAudio(40 * kSGSingRate), 0}, *decoder = &source;
    __block double seekAt = -1, inAt = -1;
    __block int outs = 0;
    __block bool was = false;
    play(engine, source.source, &source, 1024, 18, ^(double played) {
        if (seekAt < 0 && played >= 8) {
            seekAt = played;
            SGSingEngineFlush(engine);
            decoder->limited = pace > 0;
            decoder->decoded = decoder->pulled;
        } else if (seekAt >= 0) {
            decoder->decoded += (size_t)(1024 * pace);
            bool mixing = SGSingEngineReadStats(engine).mixing;
            if (mixing && inAt < 0) inAt = played - seekAt;
            outs += was && !mixing;
            was = mixing;
        }
    });
    SGSingEngineDestroy(engine);
    free(source.source.left);
    free(source.source.right);
    *back = outs;
    return inAt;
}

static void checkStarts(void) {
    static const struct { double model, pace, most; } cases[] = {{0.28, 0, 2.5}, {0.33, 0, 2.9}, {0.7, 0, 4}, {1.2, 0, 9.5}, {0.28, 1.5, 5.6}};
    enum { kCases = sizeof cases / sizeof *cases };
    double inAt[kCases], *in = inAt;
    int backs[kCases], *back = backs;
    // Side by side: each has an engine of its own and mostly sleeps.
    dispatch_apply(kCases, DISPATCH_APPLY_AUTO, ^(size_t i) { in[i] = startAfterSeek(cases[i].model, cases[i].pace, &back[i]); });
    for (int i = 0; i < kCases; i++) {
        CHECK(in[i] > 0 && in[i] <= cases[i].most && !back[i], "after a seek, a model at %.2f s a window and a decoder at %.1fx (0: all decoded): the vocals go %.2f s on (%.2f at most) and come back %d times",
              cases[i].model, cases[i].pace, in[i], cases[i].most, back[i]);
    }
}

// A break from 6 to 16 s of a tone the model calls all vocals: the windows inside it run no model and leave the song in,
// the ones around it take it out, and a flush ends the break.
static void checkBreak(void) {
    Audio tone = makeAudio(40 * kSGSingRate);
    for (size_t i = 0; i < tone.frames; i++) tone.left[i] = tone.right[i] = (float)(0.5 * sin(2 * M_PI * 440 * i / kSGSingRate));
    SGSingEngine *engine = SGSingEngineCreate();
    SGPacedSeparator *separator = [[SGPacedSeparator alloc] initWithModel:nil];
    separator.slow = 0.28;
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0};
    __block unsigned long long windows = 0, rested = 0;
    __block bool flushed = false, out = false;
    __block unsigned long long restedAtFlush = 0;
    Audio played = play(engine, tone, &source, 1024, 30, ^(double at) {
        SGSingEngineStats stats = SGSingEngineReadStats(engine);
        if (at < 20 && at > 2) SGSingEngineSetBreak(engine, 6 - at, 16 - at);   // told again and again, as Sing.x does
        if (at < 20) windows = stats.windows, rested = stats.rested;
        if (at > 5 && at < 20) out |= !stats.mixing;
        if (at >= 20 && !flushed) {
            flushed = true;
            SGSingEngineSetBreak(engine, 0, 10);
            SGSingEngineFlush(engine);
            restedAtFlush = SGSingEngineReadStats(engine).rested;
        }
    });
    double in = energy(played.left, 8 * kSGSingRate, 14 * kSGSingRate), before = energy(played.left, 4 * kSGSingRate, 5.9 * kSGSingRate);
    double after = energy(played.left, 16.1 * kSGSingRate, 19 * kSGSingRate), whole = energy(tone.left, 8 * kSGSingRate, 14 * kSGSingRate);
    CHECK(rested >= 5 && !out, "a break of 10 s: %llu windows passed without the model beside %llu with it, and the vocals never fell short", rested, windows);
    CHECK(before < 1e-6 && after < 1e-6 && fabs(in / whole - 1) < 1e-3, "the song plays whole inside it and the vocals are gone up to it and from its end");
    CHECK(SGSingEngineReadStats(engine).rested == restedAtFlush, "a flush ends the break");
    SGSingEngineDestroy(engine);
}

// A 440 Hz tone, 40 s of it.
static Audio longTone(void) {
    Audio tone = makeAudio(40 * kSGSingRate);
    for (size_t i = 0; i < tone.frames; i++) tone.left[i] = tone.right[i] = (float)(0.5 * sin(2 * M_PI * 440 * i / kSGSingRate));
    return tone;
}

// A model that keeps up for a while and then falls behind: the vocals fade out once, not at every window, and
// after 8 s short of them the engine gives up and gives the lead back.
static void checkFallingBehind(void) {
    Audio tone = longTone();
    size_t frames = tone.frames;
    SGSingEngine *engine = SGSingEngineCreate();
    SGPacedSeparator *separator = [[SGPacedSeparator alloc] initWithModel:nil];
    separator.fastWindows = 6;
    separator.slow = 2.2;
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0};
    __block int switches = 0;
    __block bool was = false, everIn = false;
    __block double gaveUpAt = 0;
    Audio out = play(engine, tone, &source, 1024, 40, ^(double played) {
        bool mixing = SGSingEngineReadStats(engine).mixing;
        if (mixing != was) switches++;
        was = mixing;
        everIn |= mixing;
        if (!gaveUpAt && SGSingEngineGaveUp(engine)) gaveUpAt = played;
    });
    CHECK(everIn && switches <= 2, "a model falling behind: the vocals came in and went out %d times (at most once each)", switches);
    CHECK(gaveUpAt > 0 && SGSingEngineLead(engine) > 1, "and after 8 s short of them the engine gave up (at %.1f s) and kept the lead (%.2f s)",
          gaveUpAt, SGSingEngineLead(engine));
    size_t skipped = (size_t)llround(SGSingEngineReadStats(engine).dropped * kSGSingRate);
    double last = 0;
    // Past the tone's end the source hands over silence.
    for (size_t i = 38 * kSGSingRate; i < 40 * kSGSingRate - 1024; i++) last = fmax(last, fabsf(out.left[i] - (i + skipped < frames ? tone.left[i + skipped] : 0)));
    CHECK(last == 0, "then the song plays as it is (%.2g)", last);
    // Sing.x tries again at the next track by switching the engine off and on: a fresh budget, and the vocals back.
    separator.slow = 0;
    SGSingEngineSetOn(engine, false);
    SGSingEngineSetOn(engine, true);
    Source next = {tone, 0};
    __block bool again = false;
    play(engine, tone, &next, 1024, 12, ^(double played) { again |= SGSingEngineReadStats(engine).mixing; });
    CHECK(again && !SGSingEngineGaveUp(engine), "switched off and on after giving up, it tries again and the vocals come back");
    SGSingEngineDestroy(engine);
}

// Held for the heat for 10 s and let go: a start again, which the budget does not count.
static void checkHeat(void) {
    Audio tone = longTone();
    SGSingEngine *held = SGSingEngineCreate();
    SGPacedSeparator *steady = [[SGPacedSeparator alloc] initWithModel:nil];
    steady.fastWindows = INT_MAX;
    SGSingEngineSetSeparator(held, steady);
    SGSingEngineSetOn(held, true);
    Source third = {tone, 0};
    __block bool backIn = false;
    __block double spentAfter = -1;
    __block unsigned long long windowsAt8 = 0, windowsAt15 = 0;
    Audio heldOut = play(held, tone, &third, 1024, 30, ^(double played) {
        SGSingEngineSetPaused(held, played >= 6 && played < 16);
        if (played >= 17 && spentAfter < 0) spentAfter = SGSingEngineReadStats(held).budgetSpent;
        if (played >= 20) backIn |= SGSingEngineReadStats(held).mixing;
        if (played < 8) windowsAt8 = SGSingEngineReadStats(held).windows;
        if (played < 15) windowsAt15 = SGSingEngineReadStats(held).windows;
    });
    CHECK(spentAfter == 0 && !SGSingEngineGaveUp(held) && backIn,
          "held for 10 s and let go, the wait for the vocals is a start (%.1f s of the budget spent 1 s on), they come back, and the engine does not give up", spentAfter);
    // Sing.x rests the same way at the vocals as sung: no window runs, and the song plays exactly as it is.
    double heldDiff = 0;
    size_t skipped = (size_t)llround(SGSingEngineReadStats(held).dropped * kSGSingRate);
    for (size_t i = 8 * kSGSingRate; i < 15 * kSGSingRate; i++) heldDiff = fmax(heldDiff, fabsf(heldOut.left[i] - tone.left[i + skipped]));
    CHECK(windowsAt15 == windowsAt8 && heldDiff == 0, "held, the model runs no window (%llu then %llu) and the song plays exactly as it is (%.2g)",
          windowsAt8, windowsAt15, heldDiff);
    SGSingEngineDestroy(held);
}

static void checkNaN(void) {
    Audio tone = longTone();
    SGSingEngine *poisoned = SGSingEngineCreate();
    SGPacedSeparator *bad = [[SGPacedSeparator alloc] initWithModel:nil];
    bad.poison = true;
    bad.fastWindows = INT_MAX;
    SGSingEngineSetSeparator(poisoned, bad);
    SGSingEngineSetLevel(poisoned, 2);
    SGSingEngineSetOn(poisoned, true);
    Source second = {tone, 0};
    Audio sung = play(poisoned, tone, &second, 1024, 8, ^(double played) {});
    bool finite = true;
    for (size_t i = 0; i < sung.frames; i++) finite &= isfinite(sung.left[i]) && isfinite(sung.right[i]);
    CHECK(finite && SGSingEngineReadStats(poisoned).mixing, "a NaN from the model plays as silence, never as a NaN");
    SGSingEngineDestroy(poisoned);
}

// A copy of the model without the model, on the compute units it is given: each prediction takes `seconds` and hands
// back silence as the vocals, or fails.
@interface SGMockModel : MLModel
@property double seconds;   // atomic: changed while the worker runs a window
@property (nonatomic) bool fails;
@property (nonatomic) MLComputeUnits units;
@end

@implementation SGMockModel
- (MLModelConfiguration *)configuration {
    MLModelConfiguration *configuration = [MLModelConfiguration new];
    configuration.computeUnits = _units;
    return configuration;
}
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)input error:(NSError **)error {
    usleep((useconds_t)(self.seconds * 1e6));
    if (_fails) {
        if (error) *error = [NSError errorWithDomain:@"harness" code:2 userInfo:@{NSLocalizedDescriptionKey: @"the mock copy fails every window"}];
        return nil;
    }
    MLMultiArray *vocals = [[MLMultiArray alloc] initWithShape:@[@1, @(2 * kSGSingBins), @(kSGSingSTFTFrames), @2] dataType:MLMultiArrayDataTypeFloat32 error:error];
    [vocals getMutableBytesWithHandler:^(void *bytes, NSInteger size, NSArray<NSNumber *> *strides) { memset(bytes, 0, (size_t)size); }];
    return vocals ? [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"vocals_spectrum": vocals} error:error] : nil;
}
@end

static SGMockModel *mockCopy(MLComputeUnits units, double seconds) {
    SGMockModel *model = [SGMockModel alloc];
    model.units = units;
    model.seconds = seconds;
    return model;
}

// The Neural Engine copy loading while the CPU's falls behind (Sing.x holds the budget while the loader reads
// Loading): a Neural Engine copy keeps up, is dropped at 6 s and another loads until 24 s (a first compile), the CPU's
// taking 2.2 s a window meanwhile. Held, the engine never gives up; let go with the copy in, the vocals come back; let
// go with the load failed, the budget starts then, full, and the engine gives up 8 s on, as before.
static void checkLoad(bool loads) {
    Audio tone = longTone();
    SGSingSeparator *separator = [[SGSingSeparator alloc] initWithModel:mockCopy(MLComputeUnitsCPUOnly, 2.2)];
    [separator setFastModels:@[mockCopy(MLComputeUnitsCPUAndNeuralEngine, 0.25)] named:@"Neural Engine (mock)"];
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0};
    __block bool inBefore = false, outWhileHeld = false, backAfter = false;
    __block double gaveUpAt = 0, spentWhileHeld = 0;
    play(engine, tone, &source, 1024, loads ? 32 : 36, ^(double played) {
        SGSingEngineStats stats = SGSingEngineReadStats(engine);
        if (played < 6) inBefore |= stats.mixing;
        if (played >= 6 && !stats.budgetHeld && played < 24) {
            [separator setFastModels:nil named:nil];
            SGSingEngineHoldBudget(engine, true);
        }
        if (played >= 10 && played < 24) {
            outWhileHeld |= !stats.mixing;
            spentWhileHeld = fmax(spentWhileHeld, stats.budgetSpent);
        }
        if (played >= 24 && stats.budgetHeld) {
            if (loads) [separator setFastModels:@[mockCopy(MLComputeUnitsCPUAndNeuralEngine, 0.3)] named:@"Neural Engine (mock, compiled)"];
            SGSingEngineHoldBudget(engine, false);
        }
        if (played >= 24) backAfter |= stats.mixing;
        if (!gaveUpAt && SGSingEngineGaveUp(engine)) gaveUpAt = played;
    });
    if (loads) {
        CHECK(inBefore && outWhileHeld && spentWhileHeld == 0 && (!gaveUpAt || gaveUpAt >= 24),
              "a Neural Engine copy loading from 6 s to 24 s while the CPU's falls behind: the vocals went out, none of the 8 s was spent (%.1f s) and the engine did not give up",
              spentWhileHeld);
        CHECK(backAfter && !gaveUpAt && [separator stats].fast, "with the Neural Engine copy in at 24 s the vocals come back and the windows go to it");
    } else {
        CHECK(gaveUpAt >= 31.9 && gaveUpAt < 33,
              "with that load failed at 24 s, the budget starts then, full: the engine gives up at %.1f s (8 s on), as a copy that cannot keep up does", gaveUpAt);
    }
    SGSingEngineDestroy(engine);
}

static void checkFasterCopyLoading(void) { checkLoad(true); }
static void checkFasterCopyFailing(void) { checkLoad(false); }

// What Sing.x drops a Neural Engine copy on (`fastFailed`): a failed window, not a slow one. A copy that falls behind
// until the engine gives up still reads unfailed, the last window on it; one that fails a window reads failed after the
// CPU's has run the windows since; a fresh copy reads unfailed again.
static void checkNeuralFaults(void) {
    size_t frames = 30 * kSGSingRate;
    Audio tone = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) tone.left[i] = tone.right[i] = (float)(0.5 * sin(2 * M_PI * 440 * i / kSGSingRate));
    SGSingSeparator *separator = [[SGSingSeparator alloc] initWithModel:mockCopy(MLComputeUnitsCPUOnly, 2.2)];
    SGMockModel *slow = mockCopy(MLComputeUnitsCPUAndNeuralEngine, 0.25);
    [separator setFastModels:@[slow] named:@"Neural Engine (mock)"];
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0};
    __block double gaveUpAt = 0;
    play(engine, tone, &source, 1024, 24, ^(double played) {
        if (played >= 6) slow.seconds = 2.2;
        if (!gaveUpAt && SGSingEngineGaveUp(engine)) gaveUpAt = played;
    });
    SGSingEngineDestroy(engine);
    SGSingSeparatorStats stats = [separator stats];
    CHECK(gaveUpAt > 0 && stats.fast && !stats.fastFailed && stats.fallbacks == 0,
          "a Neural Engine copy slowed to 2.2 s a window: the engine gives up (%.1f s), and the copy reads unfailed, so Sing.x keeps it", gaveUpAt);

    float *vl = calloc(kSGSingWindowFrames, sizeof(float)), *vr = calloc(kSGSingWindowFrames, sizeof(float));
    NSError *error;
    SGSingSeparator *quick = [[SGSingSeparator alloc] initWithModel:mockCopy(MLComputeUnitsCPUOnly, 0)];
    SGMockModel *failing = mockCopy(MLComputeUnitsCPUAndNeuralEngine, 0);
    failing.fails = true;
    [quick setFastModels:@[failing] named:@"Neural Engine (mock, failing)"];
    BOOL first = [quick separateLeft:tone.left right:tone.right vocalsLeft:vl vocalsRight:vr error:&error];
    BOOL second = [quick separateLeft:tone.left right:tone.right vocalsLeft:vl vocalsRight:vr error:&error];
    stats = [quick stats];
    CHECK(first && second && stats.fallbacks == 1 && stats.windows[0] == 2 && !stats.fast && stats.fastFailed,
          "a Neural Engine copy that fails a window: the window done on the CPU's, and after a second window on the CPU's "
          "it still reads failed, so Sing.x drops it");
    [quick setFastModels:@[mockCopy(MLComputeUnitsCPUAndNeuralEngine, 0)] named:@"Neural Engine (mock, fresh)"];
    [quick separateLeft:tone.left right:tone.right vocalsLeft:vl vocalsRight:vr error:&error];
    stats = [quick stats];
    CHECK(stats.fast && !stats.fastFailed, "a fresh Neural Engine copy put in its place reads unfailed and takes the window");
    free(vl);
    free(vr);
}

static double energy(const float *samples, size_t from, size_t to) {
    double sum = 0;
    for (size_t i = from; i < to; i++) sum += (double)samples[i] * samples[i];
    return sum;
}

// The lag in frames by which the left channel follows the right, the best of +-45 (the tone's period is 100).
static int leftLag(Audio audio, size_t from, size_t to) {
    int best = 0;
    double bestSum = -INFINITY;
    for (int lag = -45; lag <= 45; lag++) {
        double sum = 0;
        for (size_t i = from; i < to; i++) sum += (double)audio.right[i] * audio.left[i + lag];
        if (sum > bestSum) bestSum = sum, best = lag;
    }
    return best;
}

static void checkSpatial(void) {
    size_t frames = 14 * kSGSingRate;
    Audio tone = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) tone.left[i] = tone.right[i] = (float)(0.5 * sin(2 * M_PI * 440 * i / kSGSingRate));
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetSeparator(engine, [[SGWholeSeparator alloc] initWithModel:nil]);
    SGSingEngineSetLevel(engine, 1);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0};
    atomic_store(&sg_renderAllocations, 0);
    malloc_logger = countAllocation;
    Audio out = play(engine, tone, &source, 1024, 14, ^(double played) {
        if (played >= 5 && played < 8) SGSingStageSetHead(SGSingEngineStage(engine), (float)M_PI_2);
        if (played >= 8 && played < 11) SGSingStageSetHead(SGSingEngineStage(engine), -(float)M_PI_2);
        if (played >= 11) SGSingStageSetHead(SGSingEngineStage(engine), 0);
    });
    malloc_logger = NULL;
    CHECK(atomic_load(&sg_renderAllocations) == 0, "spatial voice: no allocation on the render thread (%u)", atomic_load(&sg_renderAllocations));
    // The loudness the Sing page draws: all of the tone is vocals here, a sine of 0.5 at an RMS of 0.354.
    float vocalsLevel[5], restLevel[5];
    SGSingEngineReadLevels(engine, vocalsLevel, restLevel, 5);
    CHECK(fabsf(vocalsLevel[0] - 0.3536f) < 0.01f && fabsf(vocalsLevel[4] - 0.3536f) < 0.01f && restLevel[0] < 0.001f,
          "the loudness of what plays now: vocals %.3f (a 0.5 sine's 0.354), the rest %.3f", vocalsLevel[4], restLevel[4]);
    SGSingEngineStats stats = SGSingEngineReadStats(engine);
    CHECK(stats.ready > 0 && stats.dryFrames < 4 * kSGSingRate, "spatial voice: the vocals are in (%.2f s separated ahead, %.2f s played dry)",
          stats.ready, stats.dryFrames / (double)kSGSingRate);

    double ahead = 0;
    for (size_t i = 3 * kSGSingRate; i < 5 * kSGSingRate; i++) ahead = fmax(ahead, fmax(fabsf(out.left[i] - tone.left[i]), fabsf(out.right[i] - tone.right[i])));
    CHECK(ahead == 0, "straight ahead the vocals play exactly as they came (%.2g)", ahead);

    // Expected at 90 degrees: the pan's gains, sqrt 2 times the cosine and sine of (0.5 + 1) * 45 degrees.
    double panDB = 20 * log10(sin(1.5 * M_PI_4) / cos(1.5 * M_PI_4));
    size_t rightFrom = (size_t)(6.5 * kSGSingRate), rightTo = (size_t)(7.5 * kSGSingRate);
    size_t leftFrom = (size_t)(9.5 * kSGSingRate), leftTo = (size_t)(10.5 * kSGSingRate);
    double toneEnergy = energy(tone.left, rightFrom, rightTo);
    double rightDB = 10 * log10(energy(out.right, rightFrom, rightTo) / energy(out.left, rightFrom, rightTo));
    double rightPower = 10 * log10((energy(out.left, rightFrom, rightTo) + energy(out.right, rightFrom, rightTo)) / (2 * toneEnergy));
    int rightLag = leftLag(out, rightFrom, rightTo);
    CHECK(fabs(rightDB - panDB) < 0.5 && fabs(rightPower) < 0.5,
          "at 90 degrees right the right ear is %.2f dB louder (the pan's %.2f), at %+.2f dB of the power ahead", rightDB, panDB, rightPower);
    // The delay around the head, 28.7 frames, and the low-pass's own lag at 440 Hz, about 2.
    CHECK(rightLag >= 27 && rightLag <= 33, "and the left ear hears it %d frames later (%.2f ms)", rightLag, rightLag * 1000.0 / kSGSingRate);
    double leftDB = 10 * log10(energy(out.left, leftFrom, leftTo) / energy(out.right, leftFrom, leftTo));
    int leftLagFrames = leftLag(out, leftFrom, leftTo);
    CHECK(fabs(leftDB - panDB) < 0.5 && leftLagFrames <= -27 && leftLagFrames >= -33,
          "at 90 degrees left the left ear is %.2f dB louder and the right ear %d frames later", leftDB, -leftLagFrames);

    double back = 0;
    for (size_t i = 12 * kSGSingRate; i < 14 * kSGSingRate - 1024; i++) back = fmax(back, fmax(fabsf(out.left[i] - tone.left[i]), fabsf(out.right[i] - tone.right[i])));
    CHECK(back == 0, "back straight ahead, exactly as they came again (%.2g)", back);

    // No click: from one frame to the next the output moves no further than the tone at its loudest placement.
    double toneStep = 0, step = 0;
    for (size_t i = 3 * kSGSingRate; i < 14 * kSGSingRate - 1024; i++) {
        toneStep = fmax(toneStep, fabsf(tone.left[i] - tone.left[i - 1]));
        step = fmax(step, fmax(fabsf(out.left[i] - out.left[i - 1]), fabsf(out.right[i] - out.right[i - 1])));
    }
    double loudest = M_SQRT2 * sin(1.5 * M_PI_4);
    CHECK(step <= toneStep * loudest * 1.02, "no click through the turns: the largest step is %.4f, the tone's %.4f times the louder gain %.3f",
          step, toneStep, loudest);
    writeWAV(@"spatial.wav", out);
    SGSingEngineDestroy(engine);

    // Distance: at 4 m, straight ahead, the voice is at the square root of 1/4 of its level, -6.02 dB. The studio adds to it.
    double levels[2];
    size_t from = 5 * kSGSingRate, to = 7 * kSGSingRate;
    for (int roomy = 0; roomy < 2; roomy++) {
        engine = SGSingEngineCreate();
        SGSingEngineSetSeparator(engine, [[SGWholeSeparator alloc] initWithModel:nil]);
        SGSingStageSetPlace(SGSingEngineStage(engine), SGStageVoice, (SGStageSpot){0, 4});
        SGSingStageSetVenue(SGSingEngineStage(engine), SGStageVenueVoice, roomy);
        SGSingEngineSetOn(engine, true);
        source = (Source){tone, 0};
        Audio far = play(engine, tone, &source, 1024, 8, ^(double played) {});
        levels[roomy] = 10 * log10(energy(far.left, from, to) / energy(tone.left, from, to));
        SGSingEngineDestroy(engine);
    }
    CHECK(fabs(levels[0] + 6.02) < 0.2, "at 4 m the voice is %.2f dB (the square root of 1/4: -6.02)", levels[0]);
    CHECK(levels[1] != levels[0], "in the voice's room it is %.2f dB", levels[1]);
}

// The front the stage is held off (SGStageHeadAngle), fed at 25 Hz as AirPods send their motion.
static void checkFront(void) {
    SGStageFront front = {0};
    double angle = SGStageHeadAngle(&front, 0.3, 10, 20);
    CHECK(angle == 0, "the first motion is the front: the voice straight ahead (%.3f)", angle);
    // The head turned 60 degrees left (yaw grows) at once, then held there.
    double turned = SGStageHeadAngle(&front, 0.3 + M_PI / 3, 10.04, 20), held = turned;
    double time = 10.04;
    for (; time < 30.04 - 1e-9; time += 0.04) held = SGStageHeadAngle(&front, 0.3 + M_PI / 3, time + 0.04, 20);
    CHECK(fabs(turned - M_PI / 3) < 0.01 && fabs(held - M_PI / 3 * exp(-3)) < 0.01,
          "a head turned 60 degrees left has the voice %.1f degrees right, and 20 s on %.1f (5%% of the turn left: %.1f)",
          turned * 180 / M_PI, held * 180 / M_PI, 60 * exp(-3));
    // Across the back: yaw wraps from +179 to -179 degrees, which is 2 degrees further left, not 358 right.
    SGStageFront back = {0};
    SGStageHeadAngle(&back, M_PI - 0.01, 0, 20);
    double wrapped = SGStageHeadAngle(&back, -M_PI + 0.01, 0.04, 20);
    CHECK(fabs(wrapped - 0.02) < 0.001, "across +-180 degrees the voice moves %.2f degrees", wrapped * 180 / M_PI);
    // Headphones out for 2 s and in again: the front starts over where the head points.
    double again = SGStageHeadAngle(&front, -1, time + 2, 20);
    CHECK(again == 0, "after a gap in the motion the voice is ahead again (%.3f)", again);
}

#pragma mark - the instruments

// A song of four tones, and a stand-in for the Instruments model that finds the first three in any window: each tone is
// a whole number of cycles in two seconds, so projecting the window onto it gives exactly that tone.
enum { kTones = 4 };
static const double kToneHz[kTones] = {440, 2000, 100, 5000};   // the vocals, the drums, the bass, the rest
static const char *const kToneNames[kTones] = {"vocals", "drums", "bass", "other"};

// The tone of `hz` in `count` samples at `rate`: its amplitude, and the tone itself into `into` unless NULL.
static double toneIn(const float *samples, size_t count, double hz, double rate, float *into) {
    double c = 0, s = 0, step = 2 * M_PI * hz / rate;
    for (size_t i = 0; i < count; i++) c += samples[i] * cos(step * i), s += samples[i] * sin(step * i);
    c *= 2.0 / count, s *= 2.0 / count;
    for (size_t i = 0; into && i < count; i++) into[i] = (float)(c * cos(step * i) + s * sin(step * i));
    return hypot(c, s);
}

@interface SGToneSeparator : SGWholeSeparator
@property (nonatomic) bool vocalsOnly;   // as the voice models
@end

@implementation SGToneSeparator {
    float _window[2][kSGSingWindowFrames];
}
- (int)stems {
    return _vocalsOnly ? 1 : kSGSingMostStems;
}
- (void)readStem:(int)stem left:(float *)left right:(float *)right {
    toneIn(_window[0], kSGSingWindowFrames, kToneHz[stem], kSGSingRate, left);
    toneIn(_window[1], kSGSingWindowFrames, kToneHz[stem], kSGSingRate, right);
}
- (BOOL)separateLeft:(const float *)left right:(const float *)right vocalsLeft:(float *)vocalsLeft vocalsRight:(float *)vocalsRight error:(NSError **)error {
    memcpy(_window[0], left, sizeof _window[0]);
    memcpy(_window[1], right, sizeof _window[1]);
    [self readStem:0 left:vocalsLeft right:vocalsRight];
    return YES;
}
@end

// The drums, the bass and the rest at levels of their own: as the song has them it plays exactly the song, each level
// moves its own tone alone, the vocals' level still works over them, and with a model that gives the vocals alone the
// drums' and the bass's levels do nothing. `rate` is Spotify's; the harness plays kSGSingRate frames a second of it.
static void checkInstrumentsAt(double rate) {
    size_t frames = 26 * kSGSingRate;
    Audio song = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) {
        for (int t = 0; t < kTones; t++) {
            float x = (float)(0.2 * sin(2 * M_PI * kToneHz[t] * i / rate));
            song.left[i] += x;
            song.right[i] += 0.5f * x;
        }
    }
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetRate(engine, rate);
    SGSingEngineSetSeparator(engine, [[SGToneSeparator alloc] initWithModel:nil]);
    SGSingEngineSetLevel(engine, 1);
    SGSingEngineSetOn(engine, true);
    Source source = {song, 0};
    atomic_store(&sg_renderAllocations, 0);
    malloc_logger = countAllocation;
    __block float vocalsLevel = 0, restLevel = 0;
    // The four parts' loudness as the Stage page reads it: before a window is in, with every level at 1, and with the levels moved.
    static float early[4], whole[4], moved[4];
    __block BOOL readEarly = YES, readWhole = NO, readMoved = NO;
    __block bool swapped = false;
    Audio out = play(engine, song, &source, 1024, 24, ^(double played) {
        if (played == 0) readEarly = SGSingEngineReadParts(engine, early);
        if (played >= 6 && !readWhole) readWhole = SGSingEngineReadParts(engine, whole);
        if (played >= 15.5 && !readMoved) readMoved = SGSingEngineReadParts(engine, moved);
        if (played >= 7) SGSingEngineSetInstruments(engine, 0, 1, 1);
        if (played >= 10) SGSingEngineSetInstruments(engine, 1, 0, 0.5f);
        if (played >= 13) SGSingEngineSetInstruments(engine, 0, 0.5f, 0);
        SGSingEngineSetLevel(engine, played >= 13 && played < 16 ? 0 : 1);
        if (played >= 15.5 && !restLevel) SGSingEngineReadLevels(engine, &vocalsLevel, &restLevel, 1);
        if (played >= 16) SGSingEngineSetInstruments(engine, 0, 0, 1);
        if (played >= 16 && !swapped) {
            swapped = true;
            SGToneSeparator *voice = [[SGToneSeparator alloc] initWithModel:nil];
            voice.vocalsOnly = true;
            SGSingEngineSetSeparator(engine, voice);
        }
    });
    malloc_logger = NULL;
    CHECK(atomic_load(&sg_renderAllocations) == 0, "instruments at %.0f Hz: no allocation on the render thread (%u)", rate, atomic_load(&sg_renderAllocations));
    double exact = 0;
    for (size_t i = 5 * kSGSingRate; i < 7 * kSGSingRate; i++) exact = fmax(exact, fabsf(out.left[i] - song.left[i]));
    CHECK(SGSingEngineReadStats(engine).windows > 5 && exact == 0, "with every level at 1 the song plays exactly as it came (%.2g)", exact);
    const struct { double from; double gain[kTones]; const char *what; } parts[] = {
        {5, {1, 1, 1, 1}, "all at 1"}, {8, {1, 0, 1, 1}, "the drums at 0"}, {11, {1, 1, 0, 0.5}, "the bass at 0, the rest at a half"},
        {14, {0, 0, 0.5, 0}, "the vocals, the drums and the rest at 0, the bass at a half"},
        {22, {1, 1, 1, 1}, "a model that gives the vocals alone, the drums and the bass at 0"},
    };
    size_t count = (size_t)rate;   // whole cycles of every tone
    for (size_t p = 0; p < sizeof parts / sizeof parts[0]; p++) {
        double worst = 0;
        char found[120] = "";
        for (int t = 0; t < kTones; t++) {
            double gain = toneIn(out.left + (size_t)(parts[p].from * kSGSingRate), count, kToneHz[t], rate, NULL) / 0.2;
            worst = fmax(worst, fabs(gain - parts[p].gain[t]));
            snprintf(found + strlen(found), sizeof found - strlen(found), "%s%s %.3f", t ? ", " : "", kToneNames[t], gain);
        }
        CHECK(worst < 0.01, "%s: %s", parts[p].what, found);
    }
    // The bass alone, a 0.2 sine at a half on the left and half that on the right.
    double expected = 0.2 * 0.5 / sqrt(2) * sqrt((1 + 0.25) / 2);
    CHECK(fabs(restLevel - expected) < 0.005, "the loudness drawn for the rest follows the levels: %.3f (%.3f expected)", restLevel, expected);
    double part = 0.2 / sqrt(2) * sqrt((1 + 0.25) / 2), worst = 0;
    const double at[4] = {1, 0, 0.5, 0};
    for (int k = 0; k < 4; k++) worst = fmax(worst, fmax(fabs(whole[k] - part), fabs(moved[k] - part * at[k])));
    CHECK(!readEarly && readWhole && readMoved && worst < 0.005,
          "each part's loudness for the stage's lights: none before a window is in, then %.3f, %.3f, %.3f, %.3f (%.3f expected), and %.3f, %.3f, %.3f, %.3f with the bass at a half and the drums and the rest at 0",
          whole[0], whole[1], whole[2], whole[3], part, moved[0], moved[1], moved[2], moved[3]);
    SGSingEngineDestroy(engine);
}

static void checkInstruments44(void) { checkInstrumentsAt(kSGSingRate); }
static void checkInstruments48(void) { checkInstrumentsAt(kSGSingEngineRate48); }

// The whole stage in the engine: never on, and on with everything home, the song to the bit; the four parts placed, each
// goes its own way; the model stopping, the song as it is again, the venue rung out.
static void checkStageAt(double rate) {
    Audio song = makeAudio(20 * kSGSingRate);
    for (size_t i = 0; i < song.frames; i++) {
        for (int t = 0; t < kTones; t++) song.left[i] = song.right[i] += (float)(0.1 * sin(2 * M_PI * kToneHz[t] * i / rate));
    }
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetRate(engine, rate);
    SGSingStage *stage = SGSingEngineStage(engine);
    SGSingEngineSetSeparator(engine, [[SGToneSeparator alloc] initWithModel:nil]);
    Source source = {song, 0};
    atomic_store(&sg_renderAllocations, 0);
    malloc_logger = countAllocation;
    Audio out = play(engine, song, &source, 512, 19, ^(double played) {
        SGSingEngineSetOn(engine, played >= 1);
        if (played >= 7) {
            SGSingStageSetPlace(stage, SGStageVoice, (SGStageSpot){-90, 1});
            SGSingStageSetPlace(stage, SGStageDrums, (SGStageSpot){90, 4.5});
            SGSingStageSetPlace(stage, SGStageBass, (SGStageSpot){0, 2.5});
            SGSingStageSetPlace(stage, SGStageOther, (SGStageSpot){-90, 2.5});
        }
        SGSingStageSetVenue(stage, played >= 11 ? SGStageVenueHall : SGStageVenueOff, 0.5);
        SGSingEngineSetPaused(engine, played >= 13);
    });
    malloc_logger = NULL;
    CHECK(atomic_load(&sg_renderAllocations) == 0, "the stage at %.0f Hz: no allocation on the render thread (%u)", rate, atomic_load(&sg_renderAllocations));
    // What plays runs behind what is pulled by the lead, but every frame plays: compared where it was pulled.
    double off = 0, home = 0, stopped = 0;
    for (size_t i = 0; i < kSGSingRate; i++) off = fmax(off, fmax(fabsf(out.left[i] - song.left[i]), fabsf(out.right[i] - song.right[i])));
    for (size_t i = kSGSingRate; i < 7 * kSGSingRate; i++) home = fmax(home, fmax(fabsf(out.left[i] - song.left[i]), fabsf(out.right[i] - song.right[i])));
    for (size_t i = 18 * kSGSingRate; i < 19 * kSGSingRate - 512; i++) stopped = fmax(stopped, fmax(fabsf(out.left[i] - song.left[i]), fabsf(out.right[i] - song.right[i])));
    CHECK(off == 0, "off, the song to the bit (%.2g)", off);
    CHECK(home == 0 && SGSingEngineReadStats(engine).windows > 2, "on with everything home, the song to the bit (%.2g)", home);
    CHECK(stopped == 0, "the model stopped with everything placed, the song to the bit once the hall has rung out (%.2g)", stopped);
    size_t at = 9 * kSGSingRate, count = (size_t)rate;
    double lean[kTones];
    for (int t = 0; t < kTones; t++) lean[t] = 20 * log10(toneIn(out.right + at, count, kToneHz[t], rate, NULL) / toneIn(out.left + at, count, kToneHz[t], rate, NULL));
    CHECK(lean[0] < -6 && lean[1] > 6 && fabs(lean[2]) < 0.1 && lean[3] < -6, "placed: the voice %.1f dB to the right, the drums %.1f, the bass %.1f, the rest %.1f", lean[0], lean[1], lean[2], lean[3]);
    SGSingEngineDestroy(engine);
}

static void checkStage44(void) { checkStageAt(kSGSingRate); }
static void checkStage48(void) { checkStageAt(kSGSingEngineRate48); }

// The loudness the Stage page's lights read as a real song plays through the engine, against the same tenths of the stems
// written offline. The other parts' stems, and the right one three tenths late, are the control: they must fit worse.
static void checkPartsLoudness(SGSingSeparator *separator, Audio song, Audio *stems) {
    enum { kTenth = kSGSingRate / 10, kMost = 300 };
    static float read[kMost][4], expected[kMost][4];
    static bool got[kMost];
    int tenths = (int)fmin(kMost, song.frames / kTenth);
    for (int t = 0; t < tenths; t++) {
        double power[4] = {0};
        for (size_t i = (size_t)t * kTenth; i < (size_t)(t + 1) * kTenth; i++) {
            float l = song.left[i], r = song.right[i];
            for (int s = 0; s < kSGSingMostStems; s++) {
                float x = stems[s].left[i], y = stems[s].right[i];
                power[s] += x * x + y * y, l -= x, r -= y;
            }
            power[3] += l * l + r * r;
        }
        for (int p = 0; p < 4; p++) expected[t][p] = (float)sqrt(power[p] / (2 * kTenth));
    }
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetOn(engine, true);
    Source source = {song, 0};
    play(engine, song, &source, 512, tenths / 10.0, ^(double played) {
        int t = (int)(played * kSGSingRate) / kTenth;
        if (t < tenths && !got[t]) got[t] = SGSingEngineReadParts(engine, read[t]);
    });
    // From 6 s, once the windows land ahead of what plays; the last window may be cut short.
    double off[4] = {0}, late[4] = {0}, other[4] = {0}, loud[4] = {0};
    int count = 0;
    for (int t = 60; t < tenths - 30; t++) {
        if (!got[t]) continue;
        count++;
        for (int p = 0; p < 4; p++) {
            off[p] += pow(read[t][p] - expected[t][p], 2), late[p] += pow(read[t][p] - expected[t - 3][p], 2);
            other[p] += pow(read[t][p] - expected[t][(p + 1) % 4], 2), loud[p] += pow(expected[t][p], 2);
        }
    }
    CHECK(count > (tenths - 90) * 9 / 10, "the parts' loudness is known in %d of %d tenths", count, tenths - 90);
    for (int p = 0; p < 4; p++) {
        double fit = sqrt(off[p] / loud[p]), shifted = sqrt(late[p] / loud[p]), wrong = sqrt(other[p] / loud[p]);
        CHECK(fit < 0.1 && shifted > 2 * fit && wrong > 2 * fit, "%s: the light's loudness is within %.1f%% of the stem's (%.0f%% against it three tenths late, %.0f%% against the next part's)",
              kToneNames[p], fit * 100, shifted * 100, wrong * 100);
    }
    SGSingEngineDestroy(engine);
}

// The Instruments model through the loader and the separator, a song in, its stems written to the out dir: the same
// windows as the engine makes, the time of each, and what the stems leave of the song.
static int runStems(NSString *path, NSString *songPath, bool neural) {
    SGSingLoaderSetForeground(YES);
    SGSingLoaderWant(@[[NSURL fileURLWithPath:path]], neural);
    waitFor(600, ^bool { return SGSingLoaderCurrentState() != SGSingLoaderLoading && SGSingLoaderFastState() != SGSingFastLoading; });
    SGSingSeparator *separator = SGSingLoaderSeparator();
    CHECK(separator.stems == kSGSingMostStems && (!neural || SGSingLoaderFastState() == SGSingFastReady), "the Instruments model loads, %d stems", separator.stems);
    if (!separator) return 1;
    Audio stems[kSGSingMostStems];
    double slowest, average;
    Audio song = readAudio(songPath);
    int count = separateOffline(separator, song, stems, &slowest, &average);
    SGSingSeparatorStats stats = [separator stats];
    CHECK(count > 0 && stats.fallbacks == 0 && stats.fast == neural, "%d windows on the %s copy, %.0f ms on average, %.0f ms at most", count,
          neural ? "Neural Engine" : "CPU", average * 1000, slowest * 1000);
    for (int s = 0; s < kSGSingMostStems; s++) writeWAV([NSString stringWithFormat:@"%s.wav", kToneNames[s]], stems[s]);
    checkPartsLoudness(separator, song, stems);
    // Its channels cancelling out, which leaves no middle to level a window by.
    for (size_t i = 0; i < song.frames; i++) song.right[i] = -song.left[i];
    separateOffline(separator, song, stems, &slowest, &average);
    float loudest[kSGSingMostStems];
    for (int s = 0; s < kSGSingMostStems; s++) vDSP_rmsqv(stems[s].left, 1, &loudest[s], song.frames);
    CHECK(isfinite(loudest[0] + loudest[1] + loudest[2]) && loudest[0] > 0, "out of phase, the stems are sound: %.3f, %.3f, %.3f", loudest[0], loudest[1], loudest[2]);
    return sg_failures ? 1 : 0;
}

#pragma mark - Combined

// Combined's two models in one separator, then in the engine at `rate`: each part alone is its own tone, and the four add
// up to the song.
static void checkCombinedAt(double rate) {
    size_t frames = 14 * kSGSingRate;
    Audio song = makeAudio(frames), sum = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) {
        for (int t = 0; t <= kTones; t++) {
            float x = (float)(0.1 * sin(2 * M_PI * (t < kTones ? kToneHz[t] : kMissedHz) * i / rate));
            song.left[i] += x;
            song.right[i] += 0.5f * x;
        }
    }
    size_t from = 7 * kSGSingRate, count = (size_t)rate;
    for (int part = 0; part < kTones; part++) {
        SGSingEngine *engine = SGSingEngineCreate();
        SGSingEngineSetRate(engine, rate);
        SGSingEngineSetSeparator(engine, [[SGSingSeparator alloc] initWithModels:@[voiceBands(0.02), stemBands(0.03)]]);
        // The vocals alone are the slider's top; an instrument alone has them at 0.
        SGSingEngineSetLevel(engine, part ? 0 : 2);
        SGSingEngineSetInstruments(engine, part == 1, part == 2, part == 3);
        SGSingEngineSetOn(engine, true);
        Source source = {song, 0};
        atomic_store(&sg_renderAllocations, 0);
        malloc_logger = countAllocation;
        Audio out = play(engine, song, &source, 1024, 9, ^(double played) {});
        malloc_logger = NULL;
        double worst = 0, gains[kTones + 1];
        for (int t = 0; t <= kTones; t++) {
            gains[t] = toneIn(out.left + from, count, t < kTones ? kToneHz[t] : kMissedHz, rate, NULL) / 0.1;
            worst = fmax(worst, fabs(gains[t] - (t == part || (t == kTones && part == 3))));
        }
        CHECK(worst < 0.02 && !atomic_load(&sg_renderAllocations),
              "Combined at %.0f Hz, the %s alone: vocals %.3f, drums %.3f, bass %.3f, other %.3f, voice the first model missed %.3f; %u allocations on the render thread",
              rate, kToneNames[part], gains[0], gains[1], gains[2], gains[3], gains[4], atomic_load(&sg_renderAllocations));
        if (part) CHECK(gains[0] < 0.001, "with the vocals at 0 none of the first model's are left (%.5f)", gains[0]);
        for (size_t i = from; i < from + count; i++) sum.left[i] += out.left[i], sum.right[i] += out.right[i];
        SGSingEngineDestroy(engine);
    }
    double off = 0;
    for (size_t i = from; i < from + count; i++) off = fmax(off, fmax(fabsf(sum.left[i] - song.left[i]), fabsf(sum.right[i] - song.right[i])));
    CHECK(off < 1e-5, "and the four parts add up to the song (%.2g off at most)", off);
}

static void checkCombined(void) {
    // Sample for sample: noise that the first model takes none of comes back from the second in place, and all of it
    // from the first in place, which leaves the second nothing.
    static float in[2][kSGSingWindowFrames], out[2][kSGSingWindowFrames], stem[2][kSGSingWindowFrames];
    for (int i = 0; i < kSGSingWindowFrames; i++) in[0][i] = arc4random() / (float)UINT32_MAX - 0.5f, in[1][i] = arc4random() / (float)UINT32_MAX - 0.5f;
    NSArray *none = @[@-2, @-1], *all = @[@0, @30000];
    NSError *error;
    for (int first = 0; first < 2; first++) {
        SGSingSeparator *separator = [[SGSingSeparator alloc] initWithModels:@[bandModel(@[first ? all : none], 0), bandModel(@[none, all, none], 0)]];
        BOOL ok = [separator separateLeft:in[0] right:in[1] vocalsLeft:out[0] vocalsRight:out[1] error:&error];
        [separator readStem:1 left:stem[0] right:stem[1]];
        double vocalsOff = 0, stemOff = 0;
        for (int c = 0; c < 2; c++) {
            for (int i = 0; i < kSGSingWindowFrames; i++) {
                vocalsOff = fmax(vocalsOff, fabsf(out[c][i] - (first ? in[c][i] : 0)));
                stemOff = fmax(stemOff, fabsf(stem[c][i] - (first ? 0 : in[c][i])));
            }
        }
        CHECK(ok && separator.stems == kSGSingMostStems && vocalsOff < 1e-5 && stemOff < 1e-5,
              "noise the %s model takes whole comes back in place, sample for sample (%.2g and %.2g off)", first ? "first" : "second", vocalsOff, stemOff);
    }

    // One value that is not finite in the first model's window leaves the second its window.
    SGBandModel *bad = bandModel(@[none], 0);
    bad.poison = true;
    SGSingSeparator *poisoned = [[SGSingSeparator alloc] initWithModels:@[bad, bandModel(@[none, all, none], 0)]];
    [poisoned separateLeft:in[0] right:in[1] vocalsLeft:out[0] vocalsRight:out[1] error:&error];
    [poisoned readStem:1 left:stem[0] right:stem[1]];
    bool finite = true;
    for (int i = 0; i < kSGSingWindowFrames; i++) finite &= isfinite(out[0][i]) && isfinite(stem[0][i]);
    CHECK(finite, "a NaN from the first model does not reach the second");

    // The faster copies are a pair: Instruments' failing a window reads as failed, the window done on its CPU copy.
    SGSingSeparator *pair = [[SGSingSeparator alloc] initWithModels:@[voiceBands(0), stemBands(0)]];
    SGBandModel *failing = stemBands(0);
    failing.fails = true;
    [pair setFastModels:@[voiceBands(0), stemBands(0)] named:@"Neural Engine (mock)"];
    [pair separateLeft:in[0] right:in[1] vocalsLeft:out[0] vocalsRight:out[1] error:&error];
    SGSingSeparatorStats before = [pair stats];
    [pair setFastModels:@[voiceBands(0), failing] named:@"Neural Engine (mock, failing)"];
    BOOL ok = [pair separateLeft:in[0] right:in[1] vocalsLeft:out[0] vocalsRight:out[1] error:&error];
    SGSingSeparatorStats after = [pair stats];
    CHECK(before.fast && !before.fastFailed && ok && after.fastFailed && !after.fast && after.fallbacks == 1,
          "both models' windows go to the faster copies, and Instruments' failing one is done on the CPU's and reads failed for both");

}

static void checkCombined44(void) { checkCombinedAt(kSGSingRate); }
static void checkCombined48(void) { checkCombinedAt(kSGSingEngineRate48); }

// Combined's voice model alone, and Instruments beside it while the drums and the bass are needed (Sing.x's sg_apart).
typedef struct { Audio out; double alone; unsigned long long dry; } Switched;   // `alone`: how long after both were in the drums and the bass came; `dry`: frames after the start

// `song` with the vocals at `level`, the voice model alone but from `in` to `out` with Instruments beside it, and the drums at `drums` from `moved`
// until `out`. All in seconds heard.
static Switched switching(Audio song, double rate, double level, double in, double out, double moved, float drums, double seconds, double voiceTime, double stemsTime, double first) {
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetRate(engine, rate);
    SGBandModel *stems = stemBands(stemsTime);
    stems.first = first;
    SGSingSeparator *voice = [[SGSingSeparator alloc] initWithModel:voiceBands(voiceTime)];
    SGSingSeparator *both = [[SGSingSeparator alloc] initWithVoice:voice instruments:[[SGSingSeparator alloc] initWithModel:stems]];
    __block int now = in <= 0 ? 1 : 0;
    __block float level1 = 1;
    __block double late = -1;
    __block unsigned long long started = 0;
    SGSingEngineSetSeparator(engine, now ? both : voice);
    SGSingEngineSetLevel(engine, level);
    SGSingEngineSetOn(engine, true);
    Source source = {song, 0};
    atomic_store(&sg_renderAllocations, 0);
    malloc_logger = countAllocation;
    Switched made = {0};
    made.out = play(engine, song, &source, 1024, seconds, ^(double played) {
        malloc_logger = NULL;
        double at = played * kSGSingRate / rate;
        int wants = at >= in && at < out;
        if (at < 3) started = SGSingEngineReadStats(engine).dryFrames;
        if (wants != now) SGSingEngineSetSeparator(engine, wants ? both : voice), now = wants;
        if (wants && late < 0 && !SGSingEngineVocalsAlone(engine)) late = at - in;
        float gain = at >= moved && at < out ? drums : 1;
        if (gain != level1) SGSingEngineSetInstruments(engine, gain, 1, 1), level1 = gain;
        malloc_logger = countAllocation;
    });
    malloc_logger = NULL;
    made.dry = SGSingEngineReadStats(engine).dryFrames - started;
    made.alone = late;
    CHECK(!atomic_load(&sg_renderAllocations), "no allocation on the render thread (%u)", atomic_load(&sg_renderAllocations));
    SGSingEngineDestroy(engine);
    return made;
}

static double farthest(Audio a, Audio b, size_t from, size_t to) {
    double most = 0;
    for (size_t i = from; i < to; i++) most = fmax(most, fmax(fabsf(a.left[i] - b.left[i]), fabsf(a.right[i] - b.right[i])));
    return most;
}

static void checkSwitchAt(double rate) {
    double seconds = 16;
    size_t frames = (size_t)(24 * rate);
    Audio song = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) {
        for (int t = 0; t < kTones; t++) {
            float x = (float)(0.1 * sin(2 * M_PI * kToneHz[t] * i / rate));
            song.left[i] += x;
            song.right[i] += 0.5f * x;
        }
    }
    size_t start = (size_t)(3 * rate), end = (size_t)(seconds * kSGSingRate) / 1024 * 1024;   // the vocals are in by then
    Switched voice = switching(song, rate, 0, 1e9, 1e9, 1e9, 1, seconds, 0.05, 0.05, 0);
    Switched both = switching(song, rate, 0, 0, 1e9, 1e9, 1, seconds, 0.05, 0.05, 0);
    double off = farthest(voice.out, both.out, start, end);
    CHECK(off == 0, "at %.0f Hz with every level at 100%%, Combined without Instruments plays what it plays with it, sample for sample (%.2g off)", rate, off);
    // In at 5.3 s, out at 10 s: whatever window it falls in.
    Switched there = switching(song, rate, 0, 5.3, 10, 1e9, 1, seconds, 0.05, 0.05, 0);
    off = farthest(voice.out, there.out, start, end);
    CHECK(off < 0.0005 && !there.dry, "Instruments in and out as it plays: at most %.2g off (-%.0f dB), and none of it dry (%llu frames)",
          off, -20 * log10(off / 0.4), there.dry);
    CHECK(there.alone > 0 && there.alone < 1.2, "the drums and the bass are apart in what plays %.2f s after it is in", there.alone);
    // The drums gone, with Instruments there from the start (what Combined did before), and with it in at 5.3 s, before the slider moves and after.
    double bends[3];
    for (int k = 0; k < 3; k++) {
        double moved = k == 2 ? 5 : 8, heard = -1;
        Switched cut = switching(song, rate, 0, k ? 5.3 : 0, 1e9, moved, 0, seconds, 0.05, 0.05, 0);
        size_t block = (size_t)(0.05 * rate);
        for (size_t at = (size_t)(moved * rate); at + block <= end && heard < 0; at += block / 5) {
            if (toneIn(cut.out.left + at, block, kToneHz[1], rate, NULL) < 0.1 * 0.05) heard = at / rate;
        }
        // How far each sample is off the line through the ones beside it: a jump stands out of the tones.
        bends[k] = 0;
        for (size_t i = start; i + 2 < end; i++) bends[k] = fmax(bends[k], fabs(cut.out.left[i] - 2 * cut.out.left[i + 1] + cut.out.left[i + 2]));
        if (!k) continue;
        double late = heard - fmax(moved, 5.3);
        off = 0;
        for (int t = 2; t < kTones; t++) off = fmax(off, fabs(toneIn(cut.out.left + (size_t)(moved * rate) + block, (size_t)(3 * rate), kToneHz[t], rate, NULL) / 0.1 - 1));
        CHECK(heard >= 0 && late < (k == 1 ? 0.1 : 1.2) && off < 0.01 && !cut.dry,
              "Instruments in at 5.3 s, the drums' slider to 0 at %.0f s: they are gone %.2f s after both, the bass and the rest as they were (%.3f off), none of it dry", moved, late, off);
        CHECK(bends[k] <= bends[0] * 1.02, "with no jump on the way (%.4f, %.4f with Instruments from the start)", bends[k], bends[0]);
    }
}
static void checkSwitch44(void) { checkSwitchAt(kSGSingRate); }
static void checkSwitch48(void) { checkSwitchAt(kSGSingEngineRate48); }

// Instruments in with a slow model: what is held is written no nearer to what plays than the engine may, and nothing goes dry.
static void checkSwitchSlow(void) {
    size_t frames = 30 * kSGSingRate;
    Audio song = makeAudio(frames);
    for (size_t i = 0; i < frames; i++) for (int t = 0; t < kTones; t++) song.left[i] = song.right[i] += (float)(0.1 * sin(2 * M_PI * kToneHz[t] * i / kSGSingRate));
    // As it is, then with a first window late for part of what it was for, and for all of it: longer than is held, so some is dry.
    static const double kTimes[][3] = {{0.6, 0.5, 0}, {0.3, 0.2, 0.7}, {0.3, 0.2, 1.8}};
    for (int k = 0; k < 3; k++) {
        const double *times = kTimes[k];
        Switched voice = switching(song, kSGSingRate, 0, 1e9, 1e9, 1e9, 1, 20, times[0], times[1], 0);
        Switched there = switching(song, kSGSingRate, 0, 8.4, 14, 1e9, 1, 20, times[0], times[1], times[2]);
        double off = farthest(voice.out, there.out, (k == 2 ? 12 : 5) * kSGSingRate, 20 * kSGSingRate / 1024 * 1024);
        CHECK(off < 0.0005 && there.dry <= (k == 2 ? kSGSingRate : 0) && there.alone > 0, "%.1f s and %.1f s a window, the first %.1f s more, in and out: at most %.2g off, %llu frames dry, apart after %.2f s",
              times[0], times[1], times[2], off, there.dry, there.alone);
    }
    // The drums at 0 as Instruments comes in: where the way through what is held has to end early, they fade back and out again.
    static const double kFirst[] = {0, 0.4, 0.7, 1, 1.3, 1.8};
    double bends[6];
    for (int k = 0; k < 6; k++) {
        Switched cut = switching(song, kSGSingRate, 0, k ? 8.4 : 0, 1e9, 8.4, 0, 20, 0.3, 0.2, kFirst[k]);
        bends[k] = 0;
        for (size_t i = 5 * kSGSingRate; i + 2 < 19 * kSGSingRate; i++) bends[k] = fmax(bends[k], fabs(cut.out.left[i] - 2 * cut.out.left[i + 1] + cut.out.left[i + 2]));
        if (k) CHECK(bends[k] <= bends[0] * 1.02, "the first %.1f s more, the drums at 0: no jump (%.4f, %.4f with Instruments from the start), apart after %.2f s, %llu frames dry", kFirst[k], bends[k], bends[0], cut.alone, cut.dry);
    }
}

// Combined's second model comes and goes beside the voice model, which nothing of it touches.
static void checkParts(void) {
    standInModels(0.2);
    NSURL *voice = [NSURL fileURLWithPath:@"/separator-ane.mlmodelc"], *stems = [NSURL fileURLWithPath:@"/separator-stems.mlmodelc"];
    NSArray<NSURL *> *alone = @[voice], *both = @[voice, stems];
    bool (^settled)(void) = ^bool { return SGSingLoaderOutstanding() == 0; };
    SGSingLoaderKeepSeconds = 1.5;
    SGSingLoaderSetForeground(YES);
    SGSingLoaderWant(alone, YES);
    waitFor(5, ^bool { return SGSingLoaderFastState() == SGSingFastReady; });
    SGSingSeparator *first = SGSingLoaderSeparator();
    CHECK(first.stems == 1 && atomic_load(&sg_voiceLoads) == 2 && !atomic_load(&sg_stemsLoads), "the voice model alone: both its copies, and nothing of Instruments");
    SGSingLoaderWant(both, YES);
    CHECK(SGSingLoaderCurrentState() == SGSingLoaderReady && SGSingLoaderSeparator() == first && SGSingLoaderPartsSeconds() >= 0, "Instruments wanted: it loads, and the voice model goes on");
    waitFor(5, ^bool { return SGSingLoaderSeparator().stems > 1; });
    SGSingSeparator *pair = SGSingLoaderSeparator();
    CHECK(pair.stems == 3 && SGSingLoaderPartsSeconds() < 0, "its CPU copy in, both separate");
    waitFor(5, ^bool { return SGSingLoaderPartsFastState() == SGSingFastReady; });
    CHECK(SGSingLoaderPartsFastState() == SGSingFastReady && atomic_load(&sg_voiceLoads) == 2 && atomic_load(&sg_stemsLoads) == 2, "then its Neural Engine copy, the voice model's loaded once each");

    SGSingLoaderReleaseParts();
    CHECK(SGSingLoaderSeparator() == first, "nobody needs it: the voice model alone at once");
    waitFor(0.5, ^bool { return false; });
    SGSingLoaderWant(alone, YES);
    SGSingLoaderWant(both, YES);
    CHECK(SGSingLoaderSeparator() == pair && atomic_load(&sg_stemsLoads) == 2, "needed again within the time kept: there at once, nothing loads");
    waitFor(2, ^bool { return false; });
    CHECK(SGSingLoaderSeparator() == pair, "and the time of before drops nothing");
    SGSingLoaderWant(alone, YES);
    waitFor(1, ^bool { return false; });
    SGSingLoaderWant(alone, YES);   // wanted over and over, which puts nothing off
    waitFor(1, ^bool { return SGSingLoaderPartsFastState() == SGSingFastNone; });
    CHECK(SGSingLoaderPartsFastState() == SGSingFastNone && SGSingLoaderSeparator() == first && SGSingLoaderFastState() == SGSingFastReady, "past it Instruments is dropped, the voice model stays");

    SGSingLoaderSetForeground(NO);
    SGSingLoaderWant(both, YES);
    waitFor(0.5, ^bool { return false; });
    CHECK(SGSingLoaderSeparator() == first && atomic_load(&sg_stemsLoads) == 2, "behind Spotify it does not load");
    SGSingLoaderSetForeground(YES);
    waitFor(5, ^bool { return SGSingLoaderSeparator().stems > 1; });
    CHECK(SGSingLoaderSeparator().stems == 3, "in front again it does");
    SGSingLoaderWant(both, NO);
    waitFor(5, settled);
    CHECK(SGSingLoaderPartsFastState() == SGSingFastNone && SGSingLoaderFastState() == SGSingFastNone && SGSingLoaderSeparator().stems == 3, "on the CPU alone, both on the CPU");
    SGSingLoaderPurge(@"the harness");
    CHECK(!SGSingLoaderSeparator() && SGSingLoaderCurrentState() == SGSingLoaderIdle, "a purge drops both");
    int loads = atomic_load(&sg_stemsLoads);
    SGSingLoaderWant(both, YES);
    SGSingLoaderPurge(@"the harness, on the way");
    waitFor(5, settled);
    waitFor(0.3, ^bool { return false; });
    CHECK(!SGSingLoaderSeparator() && atomic_load(&sg_stemsLoads) == loads, "and on the way in, Instruments never begins");

    // Refused, or no room: the voice model works, and it is tried again when it is needed anew, or with the next return to Spotify.
    sg_stemsFail = true;
    SGSingLoaderWant(both, YES);
    waitFor(5, ^bool { return SGSingLoaderPartsError() != nil; });
    CHECK(SGSingLoaderSeparator().stems == 1 && SGSingLoaderCurrentState() == SGSingLoaderReady && [SGSingLoaderPartsError() containsString:@"refused"], "Instruments refused: the voice model works, and why is told: %s", SGSingLoaderPartsError().UTF8String);
    loads = atomic_load(&sg_stemsLoads);
    for (int i = 0; i < 5; i++) SGSingLoaderWant(both, YES);
    waitFor(0.5, ^bool { return false; });
    CHECK(atomic_load(&sg_stemsLoads) == loads, "wanted on, it is not tried over and over");
    sg_stemsFail = false;
    SGSingLoaderReleaseParts();
    SGSingLoaderMemoryLeft = 300ull * 1000 * 1000;
    SGSingLoaderWant(both, YES);
    waitFor(0.3, ^bool { return false; });
    CHECK(SGSingLoaderSeparator().stems == 1 && [SGSingLoaderPartsError() containsString:@"too little memory"], "too little memory for it: the voice model works");
    SGSingLoaderMemoryLeft = 0;
    SGSingLoaderSetForeground(NO);
    SGSingLoaderSetForeground(YES);
    waitFor(5, ^bool { return SGSingLoaderSeparator().stems > 1; });
    CHECK(SGSingLoaderSeparator().stems == 3 && !SGSingLoaderPartsError(), "with the memory back, the return to Spotify brings it");

    // The compile ahead of the mic is of both; a want of the voice model alone takes it over.
    SGSingLoaderPurge(@"the harness");
    waitFor(5, settled);
    CHECK(SGSingLoaderPrepareNeural(both, nil), "the compile ahead of both starts");
    SGSingLoaderWant(alone, YES);
    waitFor(5, ^bool { return SGSingLoaderFastState() == SGSingFastReady; });
    CHECK(SGSingLoaderFastState() == SGSingFastReady && SGSingLoaderSeparator().stems == 1, "and the voice model wanted meanwhile takes its copy");
    waitFor(5, settled);
    // Only Instruments fails there, and then alone with nobody needing it any more.
    SGSingLoaderPurge(@"the harness");
    sg_stemsFail = true;
    CHECK(SGSingLoaderPrepareNeural(both, nil), "the compile ahead of both, Instruments refused");
    SGSingLoaderWant(alone, YES);
    waitFor(5, ^bool { return SGSingLoaderFastState() == SGSingFastReady; });
    CHECK(SGSingLoaderFastState() == SGSingFastReady, "the voice model's copy comes in all the same");
    waitFor(5, settled);
    SGSingLoaderWant(both, YES);
    SGSingLoaderRelease();
    waitFor(5, settled);
    sg_stemsFail = false;
    CHECK(!SGSingLoaderPartsError(), "refused with nobody needing it: no word of it");
    SGSingLoaderWant(both, YES);
    waitFor(5, ^bool { return SGSingLoaderSeparator().stems > 1; });
    CHECK(SGSingLoaderSeparator().stems == 3, "and it is tried again when it is needed");
    waitFor(5, settled);
    SGSingLoaderPurge(nil);
    SGSingLoaderKeepSeconds = 60;
    method_setImplementation(class_getClassMethod(MLModel.class, @selector(modelWithContentsOfURL:configuration:error:)), sg_modelLoader);
}

// Each model keeps up alone, 1.1 s of the 1.75 s; one after the other they do not, and the engine gives up as for one.
static void checkCombinedBehind(void) {
    size_t frames = 24 * kSGSingRate;
    Audio tone = makeAudio(frames);
    SGSingEngine *engine = SGSingEngineCreate();
    SGBandModel *voice = voiceBands(0.1), *stems = stemBands(0.1);
    SGSingEngineSetSeparator(engine, [[SGSingSeparator alloc] initWithModels:@[voice, stems]]);
    SGSingEngineSetOn(engine, true);
    Source source = {tone, 0};
    __block double gaveUpAt = 0, quick = 0;
    play(engine, tone, &source, 1024, 24, ^(double played) {
        if (played >= 6 && !quick) quick = SGSingEngineReadStats(engine).averageMS, voice.seconds = stems.seconds = 1.1;
        if (!gaveUpAt && SGSingEngineGaveUp(engine)) gaveUpAt = played;
    });
    CHECK(quick >= 200 && SGSingEngineReadStats(engine).averageMS > 1750 && gaveUpAt > 0,
          "a window's time is both models' (%.0f ms for two of 100 ms), and two of 1.1 s give up at %.1f s", quick, gaveUpAt);
    SGSingEngineDestroy(engine);
}

// Combined's two models on a real song, against its stems: the four parts by themselves and the song without each, beside
// Instruments alone on the same windows. `stemsDir` has drums.wav, bass.wav, other.wav and vocals.wav, the song their sum.
static int runCombined(NSString *voicePath, NSString *stemsPath, NSString *stemsDir, bool neural) {
    static const char *const kFiles[kTones] = {"vocals", "drums", "bass", "other"};
    Audio truth[kTones], song = {0};
    for (int p = 0; p < kTones; p++) {
        truth[p] = readAudio([stemsDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%s.wav", kFiles[p]]]);
        if (!p) song = makeAudio(truth[p].frames);
        for (size_t i = 0; i < song.frames; i++) song.left[i] += truth[p].left[i], song.right[i] += truth[p].right[i];
    }
    NSURL *voice = [NSURL fileURLWithPath:voicePath], *instruments = [NSURL fileURLWithPath:stemsPath];
    double scores[2][kTones];
    SGSingLoaderSetForeground(YES);
    for (int both = 0; both < 2; both++) {
        SGSingLoaderWant(both ? @[voice, instruments] : @[instruments], neural);
        waitFor(900, ^bool { return SGSingLoaderSeparator().stems > 1 && SGSingLoaderFastState() != SGSingFastLoading && (!both || !neural || SGSingLoaderPartsFastState() == SGSingFastReady); });
        SGSingSeparator *separator = SGSingLoaderSeparator();
        CHECK(separator.stems == kSGSingMostStems && (!neural || SGSingLoaderFastState() == SGSingFastReady), "%s loads", both ? "Combined" : "Instruments");
        if (!separator) return 1;
        Audio parts[kTones];
        double slowest, average;
        int count = separateOffline(separator, song, parts, &slowest, &average);
        size_t covered = (size_t)(count - 1) * kSGSingEngineHop + kSGSingWindowFrames;
        parts[3] = makeAudio(song.frames);
        for (size_t i = 0; i < covered; i++) {
            parts[3].left[i] = song.left[i] - parts[0].left[i] - parts[1].left[i] - parts[2].left[i];
            parts[3].right[i] = song.right[i] - parts[0].right[i] - parts[1].right[i] - parts[2].right[i];
        }
        SGSingSeparatorStats stats = [separator stats];
        CHECK(stats.fallbacks == 0 && stats.fast == neural, "%d windows, %.0f ms on average, %.0f ms at most, stems read with them", count, average * 1000, slowest * 1000);
        for (int p = 0; p < kTones; p++) {
            Audio without = makeAudio(song.frames), found = makeAudio(song.frames);
            for (size_t i = 0; i < covered; i++) {
                without.left[i] = song.left[i] - truth[p].left[i], without.right[i] = song.right[i] - truth[p].right[i];
                found.left[i] = song.left[i] - parts[p].left[i], found.right[i] = song.right[i] - parts[p].right[i];
            }
            scores[both][p] = snr(without, found, 0, covered);
            printf("  info  %s: %.2f dB alone, %.2f dB the song without it\n", kFiles[p], snr(truth[p], parts[p], 0, covered), scores[both][p]);
        }
    }
    CHECK(scores[1][0] > scores[0][0], "the song without its vocals: %.2f dB with Combined, %.2f dB with Instruments", scores[1][0], scores[0][0]);
    return sg_failures ? 1 : 0;
}

// The Karaoke page opened as a song sings with Combined's voice model alone, and closed again: from the page to a slider that
// works, what of it is heard at 100% and what it takes in memory. `folder` as for runCombined.
static int runPage(NSString *voicePath, NSString *stemsPath, NSString *folder, bool neural) {
    static const double opens = 8;
    Audio song = {0};
    for (NSString *name in @[@"vocals", @"drums", @"bass", @"other"]) {
        Audio part = readAudio([folder stringByAppendingPathComponent:[name stringByAppendingString:@".wav"]]);
        if (!song.frames) song = makeAudio(part.frames);
        for (size_t i = 0; i < song.frames; i++) song.left[i] += part.left[i], song.right[i] += part.right[i];
    }
    double seconds = floor((double)song.frames / kSGSingRate) - 5;
    NSArray<NSURL *> *alone = @[[NSURL fileURLWithPath:voicePath]], *both = @[alone[0], [NSURL fileURLWithPath:stemsPath]];
    SGSingLoaderSetForeground(YES);
    SGSingLoaderKeepSeconds = 2;
    SGSingLoaderWant(alone, neural);
    waitFor(900, ^bool { return SGSingLoaderSeparator() && SGSingLoaderFastState() != SGSingFastLoading; });
    CHECK(SGSingLoaderSeparator().stems == 1 && (!neural || SGSingLoaderFastState() == SGSingFastReady), "the voice model alone is in: %s", SGSingMemoryText().UTF8String);
    Audio outs[2];
    for (int page = 0; page < 2; page++) {
        SGSingEngine *engine = SGSingEngineCreate();
        SGSingEngineSetSeparator(engine, SGSingLoaderSeparator());
        SGSingEngineSetLevel(engine, 0);
        SGSingEngineSetOn(engine, true);
        Source source = {song, 0};
        __block double in = -1, apart = -1;
        __block unsigned long long started = 0;
        outs[page] = play(engine, song, &source, 1024, seconds, ^(double played) {
            if (played < 5) started = SGSingEngineReadStats(engine).dryFrames;
            if (!page || played < opens) return;
            static bool asked;
            if (!asked) SGSingLoaderWant(both, neural), asked = true;
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true);
            SGSingSeparator *separator = SGSingLoaderSeparator();
            if (in < 0 && separator.stems > 1) in = played - opens;
            SGSingEngineSetSeparator(engine, separator);
            if (in >= 0 && apart < 0 && !SGSingEngineVocalsAlone(engine)) apart = played - opens;
        });
        SGSingEngineStats stats = SGSingEngineReadStats(engine);
        if (page) CHECK(apart > 0, "Instruments is in %.2f s after the page opens, and its sliders are heard %.2f s after it", in, apart);
        CHECK(stats.dryFrames == started, "%llu windows at %.0f ms, none of it dry", stats.windows, stats.averageMS);
        SGSingEngineDestroy(engine);
    }
    size_t from = 5 * kSGSingRate, to = (size_t)(seconds * kSGSingRate) / 1024 * 1024;
    printf("  info  at 100%%, the page opened or not: %.1f dB alike\n", snr(outs[0], outs[1], from, to));
    waitFor(60, ^bool { return !neural || SGSingLoaderPartsFastState() == SGSingFastReady; });
    printf("  info  with Instruments: %s\n", SGSingMemoryText().UTF8String);
    SGSingLoaderReleaseParts();
    waitFor(3, ^bool { return false; });
    printf("  info  let go of again: %s\n", SGSingMemoryText().UTF8String);
    // On the same window the vocals are the voice model's own, whichever separates.
    Audio vocals[2][kSGSingMostStems];
    double slowest, average;
    separateOffline(SGSingLoaderSeparator(), song, vocals[0], &slowest, &average);
    SGSingLoaderWant(both, neural);
    waitFor(60, ^bool { return SGSingLoaderSeparator().stems > 1 && (!neural || SGSingLoaderPartsFastState() == SGSingFastReady); });
    separateOffline(SGSingLoaderSeparator(), song, vocals[1], &slowest, &average);
    CHECK(!memcmp(vocals[0][0].left, vocals[1][0].left, song.frames * sizeof(float)) && !memcmp(vocals[0][0].right, vocals[1][0].right, song.frames * sizeof(float)),
          "the vocals of the whole song, with Instruments and without, are the same to the bit");
    return sg_failures ? 1 : 0;
}

#pragma mark - what is kept

// A song to know again: a note of noise and tones every eighth of a second or so, each at a level of its own.
static Audio melody(double seconds, double rate, long seed) {
    Audio audio = makeAudio((size_t)(seconds * rate));
    srand48(seed);
    double at = 0;
    while (at < seconds) {
        double length = 0.09 + 0.1 * drand48(), level = 0.02 + 0.14 * drand48() * drand48(), hiss = 0.05 * drand48(), side = 0.3 + 0.7 * drand48();
        double tones[4] = {60 + 200 * drand48(), 320 + 260 * drand48(), 1300 + 1500 * drand48(), 4000 + 3000 * drand48()};
        for (size_t i = (size_t)(at * rate); i < audio.frames && i < (size_t)((at + length + 0.2) * rate); i++) {
            double t = i / rate - at, shape = fmin(1, t * 200) * exp(-6 * t), x = 0;
            if (t < 0) continue;
            for (int k = 0; k < 4; k++) x += sin(2 * M_PI * tones[k] * t);
            x = level * shape * (x + hiss * 8 * sin(6283 * t * t * 40));
            audio.left[i] += (float)x;
            audio.right[i] += (float)(x * side);
        }
        at += length;
    }
    return audio;
}

static NSURL *cacheFolder(NSString *name, long long limit) {
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"sing-cache-%@-%d", name, getpid()]]];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    SGSingCacheUse(url, limit);
    return url;
}

static SGSingSong *openSong(NSString *track, int stems) {
    __block SGSingSong *song;
    SGSingCacheOpen(track, @"model", stems, nil, ^(SGSingSong *opened) { song = opened; });
    waitFor(5, ^bool { return song != nil; });
    return song;
}

// Frames that say which they are.
static void fillSong(SGSingSong *song, int segment, int first, int count) {
    size_t bytes = (size_t)song.stems * kSGSingMaskBands * 2;
    uint8_t prints[kSGSingMostRecordFrames * kSGSingPrintBytes], *masks = malloc(kSGSingMostRecordFrames * bytes);
    for (int at = first; at < first + count; at += 75) {
        int n = MIN(75, first + count - at);
        for (int i = 0; i < n; i++) {
            memset(prints + i * kSGSingPrintBytes, (at + i) % 200, kSGSingPrintBytes);
            for (size_t b = 0; b < bytes; b++) masks[i * bytes + b] = (uint8_t)((at + i) * 7 + b * 31 % 97);
        }
        [song addFrames:n from:at to:segment prints:prints masks:masks];
    }
    free(masks);
}

static bool readsBack(SGSingSong *song, int segment, int first, int count) {
    size_t bytes = (size_t)song.stems * kSGSingMaskBands * 2;
    if (segment >= song.segmentCount) return false;
    for (int k = first; k < first + count; k++) {
        const uint8_t *masks = [song masksOf:segment frame:k];
        if (!masks || [song printsOf:segment][k * kSGSingPrintBytes + 3] != k % 200) return false;
        for (size_t b = 0; b < bytes; b += 13) if (masks[b] != (uint8_t)(k * 7 + b * 31 % 97)) return false;
    }
    return true;
}

static NSArray<NSURL *> *cacheFiles(NSURL *folder) {
    return [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil];
}

// The store alone: back as written, with a gap, cut short, damaged, of another version, and too large.
static void checkStore(void) {
    NSURL *folder = cacheFolder(@"store", 1LL << 40);
    static const double second = (double)kSGSingRate / kSGSingMaskHop;
    @autoreleasepool {
        SGSingSong *song = openSong(@"spotify:track:one", 3);
        CHECK(song.segmentCount == 0 && [song gapAfter:0] == 0 && song.savedSeconds == 0, "a song not sung before is empty");
        fillSong(song, [song addSegmentAt:10], 0, 1000);
        fillSong(song, 0, 1300, 700);
        fillSong(song, [song addSegmentAt:56], 0, 500);
        CHECK(openSong(@"spotify:track:one", 3) == song, "opened again while held, it is the same song");
        CHECK(readsBack(song, 0, 0, 1000) && readsBack(song, 1, 0, 500), "read before it is written");
    }
    SGSingCacheWait();
    NSURL *file = cacheFiles(folder).firstObject;
    CHECK(cacheFiles(folder).count == 1 && ![file.lastPathComponent containsString:@"track"], "one file, whose name says nothing of the song: %s", file.lastPathComponent.UTF8String);
    @autoreleasepool {
        SGSingSong *song = openSong(@"spotify:track:one", 3);
        CHECK(readsBack(song, 0, 0, 1000) && readsBack(song, 0, 1300, 700) && readsBack(song, 1, 0, 500) && ![song masksOf:0 frame:1100], "read back from disk, the gap a gap");
        CHECK([song gapAfter:2] == 2 && fabs([song gapAfter:11] - (10 + 1000 / second)) < 0.01 && fabs([song gapAfter:41] - (56 + 500 / second)) < 0.01,
              "the next gap: %.1f s from 2, %.1f from 11, and %.1f from 41, across two stretches", [song gapAfter:2], [song gapAfter:11], [song gapAfter:41]);
        CHECK(fabs(song.savedSeconds - 2200 / second) < 0.1, "%.1f s kept", song.savedSeconds);
    }
    NSMutableData *whole = [NSMutableData dataWithContentsOfURL:file];
    // Cut in a record: the records before it stay, and the file goes on from there.
    [[whole subdataWithRange:NSMakeRange(0, whole.length - 100)] writeToURL:file atomically:YES];
    @autoreleasepool {
        SGSingSong *song = openSong(@"spotify:track:one", 3);
        CHECK(readsBack(song, 1, 0, 450) && ![song masksOf:1 frame:450], "cut short: what is before the cut reads");
        fillSong(song, 1, 450, 50);
    }
    SGSingCacheWait();
    @autoreleasepool { CHECK(readsBack(openSong(@"spotify:track:one", 3), 1, 0, 500), "and what was lost is written again after it"); }
    // Every byte of the record headers and a few of the rest damaged in turn: nothing wrong is ever read, nothing crashes.
    srand48(3);
    int wrong = 0;
    for (int i = 0; i < 300; i++) @autoreleasepool {
        NSMutableData *bad = [whole mutableCopy];
        size_t at = i < 60 ? (size_t)i + 44 : (size_t)(drand48() * whole.length);
        ((uint8_t *)bad.mutableBytes)[at] ^= (uint8_t)(1 + drand48() * 254);
        [bad writeToURL:file atomically:YES];
        SGSingSong *song = openSong(@"spotify:track:one", 3);
        for (int s = 0; s < song.segmentCount; s++) for (int k = 0; k < [song framesOf:s]; k++) if ([song has:k of:s] && !readsBack(song, s, k, 1)) wrong++;
    }
    CHECK(!wrong, "a byte damaged in 300 places: no frame reads wrong (%d)", wrong);
    [whole replaceBytesInRange:NSMakeRange(4, 1) withBytes:"\x63"];
    [whole writeToURL:file atomically:YES];
    @autoreleasepool { CHECK(openSong(@"spotify:track:one", 3).segmentCount == 0, "a file of another version is not read"); }
    SGSingCacheWait();
    CHECK(cacheFiles(folder).count == 0, "and deleted");
    @autoreleasepool { fillSong(openSong(@"a", 3), [openSong(@"a", 3) addSegmentAt:0], 0, 75); }

    // Room for three songs of the size: the one played longest ago goes, the open one stays however old.
    folder = cacheFolder(@"room", 1LL << 40);
    @autoreleasepool { fillSong(openSong(@"0", 1), [openSong(@"0", 1) addSegmentAt:0], 0, 2000); }
    SGSingCacheWait();
    long long size = (long long)[NSData dataWithContentsOfURL:cacheFiles(folder).firstObject].length;
    SGSingCacheUse(folder, size * 7 / 2);
    @autoreleasepool {
        SGSingSong *held = openSong(@"0", 1);
        for (NSString *track in @[@"1", @"2"]) @autoreleasepool { usleep(20000); fillSong(openSong(track, 1), [openSong(track, 1) addSegmentAt:0], 0, 2000); }
        SGSingCacheWait();
        usleep(20000);
        @autoreleasepool { openSong(@"1", 1); }
        usleep(20000);
        @autoreleasepool { fillSong(openSong(@"3", 1), [openSong(@"3", 1) addSegmentAt:0], 0, 2000); }
        SGSingCacheWait();
        bool there[4];
        for (int i = 0; i < 4; i++) @autoreleasepool { there[i] = i ? openSong([NSString stringWithFormat:@"%d", i], 1).segmentCount == 1 : cacheFiles(folder).count == 3; }
        CHECK(held && there[0] && there[1] && !there[2] && there[3], "past the limit the song played longest ago goes, not the open one nor one opened since");
    }
    CHECK([SGSingCacheSummary() hasPrefix:@"3 · "], "the summary: %s", SGSingCacheSummary().UTF8String);
    SGSingCacheDelete();
    SGSingCacheWait();
    waitFor(0.2, ^bool { return false; });
    CHECK([SGSingCacheSummary() isEqualToString:@"None"], "and deleted, None");
}

// Combined's two files of a song: from the voice model alone, and with the drums and the bass.
static SGSingSong *openAlone(NSString *track) {
    __block SGSingSong *song;
    SGSingCacheOpen(track, @"voice", 1, @"model", ^(SGSingSong *opened) { song = opened; });
    waitFor(5, ^bool { return song != nil; });
    return song;
}

static bool vocalsReadBack(SGSingSong *song, SGSingSong *full, int segment, int fullSegment, int count) {
    for (int k = 0; k < count; k++) {
        const uint8_t *bytes = [song masksOf:segment frame:k];
        if (!bytes) return false;
        uint8_t held[kSGSingMaskBands * 2];
        memcpy(held, bytes, sizeof held);
        const uint8_t *whole = [full masksOf:fullSegment frame:k];
        if (!whole || memcmp(held, whole, sizeof held)) return false;
    }
    return true;
}

static void checkStoreParts(void) {
    NSURL *folder = cacheFolder(@"parts", 1LL << 40);
    static const double second = (double)kSGSingRate / kSGSingMaskHop;
    // As every version so far kept Combined's songs.
    @autoreleasepool { SGSingSong *full = openSong(@"a", 3); fillSong(full, [full addSegmentAt:10], 0, 1000); [full flush]; }
    SGSingCacheWait();
    NSURL *file = cacheFiles(folder).firstObject;
    NSData *was = [NSData dataWithContentsOfURL:file];
    @autoreleasepool {
        SGSingSong *song = openAlone(@"a"), *full = openSong(@"a", 3);
        CHECK(song.stems == 1 && fabs(song.savedSeconds - 1000 / second) < 0.1 && fabs([song gapAfter:11] - (10 + 1000 / second)) < 0.01, "a song kept with the drums and the bass is kept for the voice alone too, %.1f s", song.savedSeconds);
        CHECK(vocalsReadBack(song, full, song.segmentCount - 1, 0, 1000), "its vocals read as they are there");
        CHECK(![song takes:song.segmentCount - 1], "and that stretch takes nothing more");
        int own = [song addSegmentAt:50];
        fillSong(song, own, 0, 500);
        CHECK([song takes:own] && readsBack(song, own, 0, 500), "a new one does");
        [song flush];
    }
    SGSingCacheWait();
    CHECK(cacheFiles(folder).count == 2 && [[NSData dataWithContentsOfURL:file] isEqualToData:was], "in a file of its own, the other as it was");
    @autoreleasepool {
        SGSingSong *song = openAlone(@"a"), *full = openSong(@"a", 3);
        CHECK(readsBack(song, 0, 0, 500) && vocalsReadBack(song, full, song.segmentCount - 1, 0, 1000), "both read back from disk");
        CHECK(fabs(full.savedSeconds - 1000 / second) < 0.1 && [full gapAfter:51] == 51, "with the drums and the bass wanted, only what has them counts");
    }
    NSMutableData *bad = [was mutableCopy];
    ((uint8_t *)bad.mutableBytes)[bad.length / 2] ^= 0x55;
    [bad writeToURL:file atomically:YES];
    @autoreleasepool { CHECK(openAlone(@"a").savedSeconds > 1, "a damaged one gives what is before the damage"); }
    SGSingCacheWait();
    CHECK([[NSData dataWithContentsOfURL:file] isEqualToData:bad], "and is not touched for the voice alone");
    SGSingCacheDelete();
    SGSingCacheWait();
}

typedef struct { SGSingSong *song; double begins, off; } Part;   // where in the source it begins, and how wrong its position is told

// `source` played for `seconds` from `from`, told the songs in it, with the model or without; what plays.
static Audio sing(Audio source, double from, double seconds, SGSingSeparator *separator, double rate, const Part *parts, int count, SGSingEngineStats *stats,
                  double *in, void (^script)(SGSingEngine *engine, Source *source, double at)) {
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetRate(engine, rate);
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetInstruments(engine, 0.3, 0.6, 1);
    Source pulled = {source, (size_t)(from * rate)}, *reader = &pulled;
    atomic_store(&sg_renderAllocations, 0);
    SGSingEngineSetOn(engine, true);
    __block int told = -1;
    __block double first = -1;
    Audio out = play(engine, source, &pulled, 1024, seconds, ^(double played) {
        malloc_logger = NULL;
        double at = played * kSGSingRate / rate;
        if (script) script(engine, reader, at);
        if ((int)(at * 5) != told) {
            told = (int)(at * 5);
            SGSingPlace places[kSGSingMostPlaces];
            double heard = reader->pulled / rate - SGSingEngineLead(engine);
            for (int i = 0; i < count; i++) places[i] = (SGSingPlace){parts[i].song, heard - parts[i].begins + parts[i].off, (unsigned)i + 1};
            SGSingEngineSetSongs(engine, places, count);
        }
        if (first < 0 && SGSingEngineReadStats(engine).mixing) first = at;
        malloc_logger = countAllocation;
    });
    malloc_logger = NULL;
    *stats = SGSingEngineReadStats(engine);
    if (in) *in = first;
    CHECK(!atomic_load(&sg_renderAllocations), "no allocation on the render thread (%u)", atomic_load(&sg_renderAllocations));
    SGSingEngineDestroy(engine);
    return out;
}

static SGSingSeparator *bandSeparator(bool stems) {
    SGSingSeparator *separator = [[SGSingSeparator alloc] initWithModel:stems ? stemBands(0.15) : voiceBands(0.15)];
    separator.identity = @"model";
    return separator;
}

static Audio later(Audio audio, size_t frames) {
    return (Audio){audio.left + frames, audio.right + frames, audio.frames - frames};
}

static size_t frame(double seconds) { return (size_t)(seconds * kSGSingRate); }

// A song sung to 18 s, then again without the model, softer, from a little later and told 0.6 s wrong; then on past what is
// kept with the model; and another song under its name.
static void checkKeptOf(int stems) {
    cacheFolder([NSString stringWithFormat:@"kept%d", stems], 1LL << 40);
    Audio song = melody(40, kSGSingRate, 11), other = melody(30, kSGSingRate, 12);
    SGSingEngineStats stats;
    double in;
    Audio first, again;
    @autoreleasepool {
        first = sing(song, 0, 18, bandSeparator(stems > 1), kSGSingRate, (Part[]){{openSong(@"a", stems), 0, 0.2}}, 1, &stats, &in, nil);
        CHECK(!stats.fromCache && stats.fromModel > 18, "%d stems: the first time the model separates %.0f s; the vocals go at %.1f s", stems, stats.fromModel, in);
    }
    SGSingCacheWait();
    size_t offset = 30000;
    double from = (double)offset / kSGSingRate;
    Audio soft = makeAudio(song.frames);
    for (size_t i = 0; i < song.frames; i++) soft.left[i] = 0.6f * song.left[i], soft.right[i] = 0.6f * song.right[i];
    @autoreleasepool {
        SGSingSong *kept = openSong(@"a", stems);
        double gap = [kept gapAfter:0];
        CHECK(kept.segmentCount == 1 && gap > 18, "%.1f s of it are kept, in one stretch", gap);
        __block bool wanted = false;
        again = sing(soft, from, 15, nil, kSGSingRate, (Part[]){{kept, 0, -0.6}}, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) {
            wanted |= SGSingEngineWantsModel(engine);
        });
        for (size_t i = 0; i < again.frames; i++) again.left[i] /= 0.6f, again.right[i] /= 0.6f;
        double close = snr(later(first, offset), again, frame(5), frame(14.9));
        CHECK(!wanted && !stats.windows && stats.fromCache > 15, "again without the model: %.1f s come from what is kept, and it is not asked for", stats.fromCache);
        CHECK(close > 22, "what plays is what played the first time, softer (%.1f dB)", close);
        CHECK(in > 0 && in < 2, "and the vocals go at %.1f s", in);
        wanted = false;
        sing(song, 14, 9, nil, kSGSingRate, (Part[]){{kept, 0, 0}}, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) { wanted |= SGSingEngineWantsModel(engine); });
        CHECK(wanted && stats.fromCache > 4 && stats.fromCache < 7, "where what is kept ends (%.1f s in) the model is asked for", stats.fromCache);
        sing(song, 10, 18, bandSeparator(stems > 1), kSGSingRate, (Part[]){{kept, 0, 0.5}}, 1, &stats, &in, nil);
        CHECK(kept.segmentCount == 1 && [kept gapAfter:0] > 27 && stats.fromCache > 7.5 && stats.fromModel < 15, "with it, %.1f s are kept ones and %.1f s are separated, which carry on the stretch to %.1f s",
              stats.fromCache, stats.fromModel, [kept gapAfter:0]);
        double before = kept.savedSeconds;
        Audio dry = sing(other, 0, 8, nil, kSGSingRate, (Part[]){{kept, 0, 0}}, 1, &stats, &in, nil);
        CHECK(!stats.fromCache && in < 0 && snr(other, dry, 0, frame(7.9)) > 100, "another song under its name: nothing kept is used, and it plays as it is without the model");
        sing(other, 0, 8, bandSeparator(stems > 1), kSGSingRate, (Part[]){{kept, 0, 0}}, 1, &stats, &in, nil);
        CHECK(!stats.fromCache && stats.fromModel > 8 && kept.savedSeconds > before + 7, "with it, the model separates all of it, kept beside the first (%.0f s)", kept.savedSeconds - before);
        sing(other, 0, 8, nil, kSGSingRate, (Part[]){{kept, 0, 0}}, 1, &stats, &in, nil);
        CHECK(stats.fromCache > 8, "so that it is known the next time (%.1f s)", stats.fromCache);
    }
    SGSingCacheDelete();
    SGSingCacheWait();
}

static void checkKept(void) {
    checkKeptOf(1);
    checkKeptOf(3);
}

// A song with a break in it, rested through as it is separated, then sung again without the model: from another place, so that the
// windows fall elsewhere, and with the position told a little wrong. SING_BREAK="0.4 -0.2 48000" is one such
// playing of one's own, at a rate.
static void checkKeptBreak(void) {
    cacheFolder(@"break", 1LL << 40);
    const double from = 5, to = 12;
    double plays[2][2] = {{0.7, -0.3}, {0.9, 0.2}};
    const char *own = getenv("SING_BREAK");
    double rate = kSGSingRate;
    int count = own && sscanf(own, "%lf %lf %lf", &plays[0][0], &plays[0][1], &rate) >= 2 ? 1 : 2;
    double scale = rate / kSGSingRate;   // `sing` counts its frames at 44.1 kHz
    Audio song = melody(24, rate, 31);
    size_t (^frame)(double) = ^(double seconds) { return (size_t)(seconds * rate); };
    void (^tell)(SGSingEngine *, Source *, double) = ^(SGSingEngine *engine, Source *source, double off) {
        double heard = (double)source->pulled / rate - SGSingEngineLead(engine) + off;
        SGSingEngineSetBreak(engine, from - heard, to - heard);
    };
    @autoreleasepool {
        SGSingSong *kept = openSong(@"a", 1);
        SGSingEngineStats stats;
        double in;
        Audio first = sing(song, 0, 17 * scale, bandSeparator(false), rate, (Part[]){{kept, 0, 0}}, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) { tell(engine, source, 0); });
        double gap = [kept gapAfter:0];
        CHECK(stats.rested >= 3 && gap > from && gap < from + 2, "a break of %.0f s: %llu windows rested, %llu separated, and what is kept ends at %.1f s", to - from, stats.rested, stats.windows, gap);
        for (int i = 0; i < count; i++) {
            double offset = plays[i][0], off = plays[i][1];
            __block bool wanted = false;
            Audio again = sing(song, offset, (16 - offset) * scale, nil, rate, (Part[]){{kept, 0, off}}, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) {
                tell(engine, source, off);
                wanted |= SGSingEngineWantsModel(engine);
            });
            Audio same = later(first, frame(offset));
            double before = snr(same, again, frame(fmax(3 - offset, 1.5)), frame(from - 0.1 - offset)), within = snr(later(song, frame(offset)), again, frame(8 - offset), frame(9.5 - offset));
            double after = snr(same, again, frame(to + 0.6 - offset), frame(15.9 - offset));
            CHECK(!wanted && !stats.windows && stats.rested >= 3, "again from %.1f s, told %+.1f s wrong, without the model: it is not asked for, and %llu windows rest", offset, off, stats.rested);
            CHECK(before > 22 && after > 22 && within > 60, "what plays is what played the first time before the break (%.1f dB) and after it (%.1f dB), and the song in it (%.0f dB)", before, after, within);
        }
        __block bool wanted = false;
        sing(song, 1, 9 * scale, nil, rate, (Part[]){{kept, 0, 0}}, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) {
            if (at < 4) tell(engine, source, 0);
            else SGSingEngineSetBreak(engine, 0, 0);
            wanted |= SGSingEngineWantsModel(engine);
        });
        CHECK(wanted, "the break taken back while it nears: the model is asked for");
    }
    SGSingCacheDelete();
    SGSingCacheWait();
}

// Seeks on and back, and a part begun in the middle that another meets.
static void checkKeptSeek(void) {
    cacheFolder(@"seek", 1LL << 40);
    Audio song = melody(50, kSGSingRate, 21);
    SGSingEngineStats stats;
    double in;
    @autoreleasepool {
        SGSingSong *kept = openSong(@"a", 1);
        sing(song, 20, 14, bandSeparator(false), kSGSingRate, (Part[]){{kept, 0, 0.4}}, 1, &stats, &in, nil);
        sing(song, 0, 24, bandSeparator(false), kSGSingRate, (Part[]){{kept, 0, -0.4}}, 1, &stats, &in, nil);
        CHECK(kept.segmentCount == 2 && stats.fromCache > 1 && [kept gapAfter:0] > 34, "begun at 20 s and then sung from the start up to it: %.1f s without a gap, in %d stretches", [kept gapAfter:0], kept.segmentCount);
        __block int sought = 0;
        __block bool wanted = false;
        Audio out = sing(song, 2, 20, nil, kSGSingRate, (Part[]){{kept, 0, 0}}, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) {
            wanted |= SGSingEngineWantsModel(engine);
            double to = at > 7 && sought == 0 ? 15 : at > 14 && sought == 1 ? 3.3 : -1;
            if (to < 0) return;
            sought++;
            SGSingEngineFlush(engine);
            source->pulled = frame(to);
        });
        double left = 0, whole = 0;
        for (int part = 0; part < 3; part++) {
            size_t a = frame((double[]){4, 9.5, 16.5}[part]), at = frame((double[]){6, 17.5, 5.8}[part]);
            for (size_t i = 0; i < frame(2.5); i++) {
                double x = song.left[at + i];
                whole += x * x;
                left += (out.left[a + i] - x) * (out.left[a + i] - x);
            }
        }
        CHECK(sought == 2 && !wanted && !stats.windows, "sought on across the two and back, without the model: %.1f s from what is kept", stats.fromCache);
        CHECK(left / whole > 0.05, "and the vocals are gone after each (%.2f of the sound)", left / whole);
    }
    SGSingCacheDelete();
    SGSingCacheWait();
}

// One song into the next, each its own.
static void checkKeptNext(void) {
    cacheFolder(@"next", 1LL << 40);
    Audio a = melody(12, kSGSingRate, 31), b = melody(14, kSGSingRate, 32), both = makeAudio(a.frames + b.frames);
    memcpy(both.left, a.left, a.frames * 4), memcpy(both.right, a.right, a.frames * 4);
    memcpy(both.left + a.frames, b.left, b.frames * 4), memcpy(both.right + a.frames, b.right, b.frames * 4);
    SGSingEngineStats stats;
    double in;
    @autoreleasepool {
        Part parts[2] = {{openSong(@"a", 1), 0, 0.2}, {openSong(@"b", 1), 12, 0.2}};
        sing(both, 0, 18, bandSeparator(false), kSGSingRate, parts, 2, &stats, &in, nil);
        CHECK(parts[0].song.savedSeconds > 10 && parts[0].song.savedSeconds < 13 && parts[1].song.savedSeconds > 6, "two songs in a row, each kept as its own (%.1f and %.1f s)",
              parts[0].song.savedSeconds, parts[1].song.savedSeconds);
        parts[0].off = parts[1].off = -0.3;
        __block bool wanted = false;
        sing(both, 0, 16, nil, kSGSingRate, parts, 2, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) { wanted |= SGSingEngineWantsModel(engine); });
        CHECK(!wanted && stats.fromCache > 16, "again, all across the change of song without the model (%.1f s)", stats.fromCache);
        sing(b, 0, 5, nil, kSGSingRate, (Part[]){{parts[1].song, 0, 0}}, 1, &stats, &in, nil);
        CHECK(stats.fromCache > 5, "and the second one by itself (%.1f s)", stats.fromCache);
    }
    SGSingCacheDelete();
    SGSingCacheWait();
}

// A song that begins with silence, then something too even to know a place by: kept, it plays again without the model.
static void checkKeptQuiet(void) {
    cacheFolder(@"quiet", 1LL << 40);
    SGSingEngineStats stats;
    double in;
    Audio song = melody(16, kSGSingRate, 43);
    memset(song.left, 0, frame(3.2) * sizeof(float)), memset(song.right, 0, frame(3.2) * sizeof(float));
    for (size_t i = frame(3.2); i < frame(4.6); i++) song.left[i] = song.right[i] = 0.05f * sinf(2 * (float)M_PI * 220 * i / kSGSingRate);
    @autoreleasepool {
        Part part = {openSong(@"a", 1), 0, 0};
        sing(song, 0, 12, bandSeparator(false), kSGSingRate, &part, 1, &stats, &in, nil);
        double kept = part.song.savedSeconds;
        int segments = part.song.segmentCount;
        __block bool wanted = false;
        sing(song, 0, 9, nil, kSGSingRate, &part, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) { wanted |= SGSingEngineWantsModel(engine); });
        CHECK(!wanted && stats.fromCache > 6, "a song with a silent and then an even start: without the model, %.1f s of %.1f kept", stats.fromCache, kept);
        CHECK(segments <= 2, "in %d stretches", segments);
    }
    SGSingCacheDelete();
    SGSingCacheWait();
}

// What went wrong once when two threads met: seeks landing while the worker is on a window, faster than anyone seeks, and
// all of it deleted while a song is written.
static void checkKeptRaces(void) {
    NSURL *folder = cacheFolder(@"races", 1LL << 40);
    SGSingEngineStats stats;
    double in;
    Audio song = melody(14, kSGSingRate, 47);
    @autoreleasepool {
        Part part = {openSong(@"a", 1), 0, 0};
        sing(song, 0, 10, bandSeparator(false), kSGSingRate, &part, 1, &stats, &in, nil);
        SGSingEngine *engine = SGSingEngineCreate();
        SGSingEngineSetLevel(engine, 0);
        SGSingEngineSetOn(engine, true);
        Source source = {song, 0};
        static float left[1024], right[1024];
        srand48(3);
        int seeks = 0;
        for (double until = now() + 12; now() < until; seeks++) {
            source.pulled = frame(6 * drand48());
            SGSingEngineFlush(engine);
            // Enough sound for a window at once, so the worker is on it as the next seek comes.
            for (int i = 0; i < 60; i++) {
                SGSingEngineRender(engine, 1024, left, right, pullSource, &source);
                if (!i) SGSingEngineSetSongs(engine, &(SGSingPlace){part.song, source.pulled / (double)kSGSingRate - SGSingEngineLead(engine), 1}, 1);
            }
            usleep((useconds_t)(8000 * drand48()));
        }
        double before = SGSingEngineReadStats(engine).fromCache;
        source.pulled = 0;
        SGSingEngineFlush(engine);
        SGSingEngineRender(engine, 1024, left, right, pullSource, &source);
        double end = now() + 5;
        for (double due = now(); now() < end; due += 1024.0 / kSGSingRate) {
            SGSingEngineSetSongs(engine, &(SGSingPlace){part.song, source.pulled / (double)kSGSingRate - SGSingEngineLead(engine), 1}, 1);
            SGSingEngineRender(engine, 1024, left, right, pullSource, &source);
            if (due > now()) usleep((useconds_t)((due - now()) * 1e6));
        }
        double after = SGSingEngineReadStats(engine).fromCache - before;
        CHECK(after > 4, "%d seeks in 12 s, and then the song plays from what is kept (%.1f s)", seeks, after);
        SGSingEngineDestroy(engine);
    }
    int back = 0;
    for (int i = 0; i < 1000; i++) {
        @autoreleasepool {
            enum { kWriters = 8 };
            NSMutableArray<SGSingSong *> *written = [NSMutableArray array];
            for (int w = 0; w < kWriters; w++) [written addObject:openSong([NSString stringWithFormat:@"b%d", w], 1)];
            atomic_bool deleted = false, *stop = &deleted;
            dispatch_group_t group = dispatch_group_create();
            for (SGSingSong *one in written) {
                dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    int segment = [one addSegmentAt:0];
                    for (int k = 0; k < 2000 && !atomic_load(stop); k++) {
                        fillSong(one, segment, k, 1);
                        [one flush];
                    }
                });
            }
            usleep((useconds_t)(300 + i % 60 * 20));
            SGSingCacheDelete();
            atomic_store(stop, true);
            dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
        }
        SGSingCacheWait();
        back += cacheFiles(folder).count > 0;
    }
    CHECK(!back, "deleted 1000 times while eight songs are written: it came back %d times", back);
    SGSingCacheDelete();
    SGSingCacheWait();
}

// Kept at 44.1 kHz and played at 48, then the other way.
static void checkKept48(void) {
    Audio song = melody(20, kSGSingRate, 41), fast = makeAudio(20 * kSGSingEngineRate48);
    AVAudioFormat *formats[2];
    for (int i = 0; i < 2; i++) formats[i] = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:i ? kSGSingEngineRate48 : kSGSingRate channels:2 interleaved:NO];
    AVAudioPCMBuffer *from = [[AVAudioPCMBuffer alloc] initWithPCMFormat:formats[0] frameCapacity:(AVAudioFrameCount)song.frames];
    AVAudioPCMBuffer *to = [[AVAudioPCMBuffer alloc] initWithPCMFormat:formats[1] frameCapacity:(AVAudioFrameCount)fast.frames];
    from.frameLength = from.frameCapacity;
    memcpy(from.floatChannelData[0], song.left, song.frames * 4), memcpy(from.floatChannelData[1], song.right, song.frames * 4);
    __block BOOL given = NO;
    [[[AVAudioConverter alloc] initFromFormat:formats[0] toFormat:formats[1]] convertToBuffer:to error:nil withInputFromBlock:^AVAudioBuffer *(AVAudioPacketCount count, AVAudioConverterInputStatus *status) {
        *status = given ? AVAudioConverterInputStatus_EndOfStream : AVAudioConverterInputStatus_HaveData;
        AVAudioBuffer *buffer = given ? nil : from;
        given = YES;
        return buffer;
    }];
    memcpy(fast.left, to.floatChannelData[0], to.frameLength * 4), memcpy(fast.right, to.floatChannelData[1], to.frameLength * 4);
    for (int way = 0; way < 2; way++) {
        cacheFolder(way ? @"48" : @"44", 1LL << 40);
        SGSingEngineStats stats;
        double in;
        @autoreleasepool {
            Part part = {openSong(@"a", 1), 0, 0};
            Audio once = sing(way ? fast : song, 0, 15, bandSeparator(false), way ? kSGSingEngineRate48 : kSGSingRate, &part, 1, &stats, &in, nil);
            __block bool wanted = false;
            Audio out = sing(way ? song : fast, 0, 11, nil, way ? kSGSingRate : kSGSingEngineRate48, &part, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) { wanted |= SGSingEngineWantsModel(engine); });
            double was = 0, is = 0;
            for (double at = 5; at < 9; at += 0.5) {
                was += energy(once.left, (size_t)(at * (way ? 48000 : 44100)), (size_t)((at + 0.5) * (way ? 48000 : 44100))) / (way ? 48000 : 44100);
                is += energy(out.left, (size_t)(at * (way ? 44100 : 48000)), (size_t)((at + 0.5) * (way ? 44100 : 48000))) / (way ? 44100 : 48000);
            }
            CHECK(!wanted && stats.fromCache > 11 && fabs(10 * log10(is / was)) < 0.2, "kept at %s kHz, played at %s: %.1f s of it, as loud as before within %.2f dB",
                  way ? "48" : "44.1", way ? "44.1" : "48", stats.fromCache, fabs(10 * log10(is / was)));
        }
        SGSingCacheDelete();
        SGSingCacheWait();
    }
}

// The voice model's own work kept in one run and played in the next: `save` sings the song from 0 to kSavedFirst with the
// model and then on from kSavedThen, writing what played; `again` plays all of it in a new process without the model.
static const double kSavedFirst = 16, kSavedThen = 12, kSavedEnd = 34;

static SGSingSong *songIn(NSString *dir) {
    SGSingCacheUse([[NSURL fileURLWithPath:dir] URLByAppendingPathComponent:@"cache"], 1LL << 40);
    return openSong(@"song", 1);
}

static int runSave(NSString *modelPath, NSString *songPath, NSString *dir) {
    MLModelConfiguration *configuration = [MLModelConfiguration new];
    configuration.computeUnits = MLComputeUnitsCPUAndNeuralEngine;
    MLModel *model = [MLModel modelWithContentsOfURL:[NSURL fileURLWithPath:modelPath] configuration:configuration error:nil];
    SGSingSeparator *separator = [[SGSingSeparator alloc] initWithModel:model];
    separator.identity = @"model";
    Audio song = readAudio(songPath);
    if (!model || song.frames < frame(kSavedEnd + 6)) return printf("FAILED no model, or a song under %.0f s\n", kSavedEnd + 6), 1;
    float *silence = calloc(kSGSingWindowFrames, sizeof(float)), *none[2] = {malloc(kSGSingWindowFrames * sizeof(float)), malloc(kSGSingWindowFrames * sizeof(float))};
    [separator separateLeft:silence right:silence vocalsLeft:none[0] vocalsRight:none[1] error:nil];
    @autoreleasepool {
        Part part = {songIn(dir), 0, 0.2};
        SGSingEngineStats stats;
        double in;
        writeWAV(@"first.wav", sing(song, 0, kSavedFirst, separator, kSGSingRate, &part, 1, &stats, &in, nil));
        printf("  info  the first run: %.1f s by the model at %.0f ms a window, the vocals gone at %.1f s\n", stats.fromModel, stats.averageMS, in);
        writeWAV(@"then.wav", sing(song, kSavedThen, kSavedEnd - kSavedThen, separator, kSGSingRate, &part, 1, &stats, &in, nil));
        CHECK(stats.fromCache > 3 && stats.fromModel > 12, "the second run, from %.0f s: %.1f s as kept, %.1f s by the model", kSavedThen, stats.fromCache, stats.fromModel);
        printf("  info  %.1f s kept in %d stretches\n", part.song.savedSeconds, part.song.segmentCount);
        [part.song flush];
    }
    SGSingCacheWait();
    return sg_failures ? 1 : 0;
}

// How far `b` lies after `a` in frames, where the two are most alike within `most`, of what `mix` has lost in each: the vocals.
static int lagOf(Audio mix, Audio a, Audio b, size_t from, size_t to, int most) {
    double best = -INFINITY;
    int lag = 0;
    for (int d = -most; d <= most; d++) {
        double sum = 0;
        for (size_t i = from; i < to; i++) sum += (mix.left[i] - a.left[i]) * (mix.left[i + d] - b.left[i + d]);
        if (sum > best) best = sum, lag = d;
    }
    return lag;
}

static int runAgain(NSString *songPath, NSString *dir) {
    Audio song = readAudio(songPath), first = readAudio([dir stringByAppendingPathComponent:@"first.wav"]), then = readAudio([dir stringByAppendingPathComponent:@"then.wav"]);
    // What the model's runs played, on the song's clock.
    Audio model = makeAudio(frame(kSavedEnd));
    size_t change = frame(15);
    for (size_t i = 0; i < model.frames; i++) {
        bool early = i < change;
        size_t at = early ? i : i - frame(kSavedThen);
        if (at >= (early ? first : then).frames) break;
        model.left[i] = (early ? first : then).left[at], model.right[i] = (early ? first : then).right[at];
    }
    @autoreleasepool {
        Part part = {songIn(dir), 0, -0.3};
        SGSingEngineStats stats;
        double in;
        __block bool wanted = false;
        CHECK(part.song.savedSeconds > 30, "read back in a new process: %.1f s", part.song.savedSeconds);
        Audio out = sing(song, 0, kSavedEnd - 2, nil, kSGSingRate, &part, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) { wanted |= SGSingEngineWantsModel(engine); });
        writeWAV(@"again.wav", out);
        CHECK(!wanted, "%.1f s of it play without the model, which is not asked for; the vocals gone at %.1f s", stats.fromCache, in);
        double whole = snr(model, out, frame(4), frame(31));
        CHECK(whole > 25, "what plays is %.1f dB from what the model's runs played, the song itself %.1f dB", whole, snr(model, song, frame(4), frame(31)));
        double worst = INFINITY, worstAt = 0;
        int far = 0;
        for (double at = 4; at < 31; at += 1) {
            double here = snr(model, out, frame(at), frame(at + 1));
            int lag = lagOf(song, model, out, frame(at), frame(at + 1), 200);
            printf("  info  %2.0f s: %.1f dB, %+d frames\n", at, here, lag);
            if (here < worst) worst = here, worstAt = at;
            far = MAX(far, abs(lag));
        }
        CHECK(worst > 18, "the worst second is at %.0f s, %.1f dB", worstAt, worst);
        CHECK(far <= 4, "the vocals taken out lie within %d frames of the model's", far);
    }
    return sg_failures ? 1 : 0;
}

#pragma mark - what it costs

typedef struct { double windows, switches, cpu; } Cost;   // a minute's model runs, the process's thread switches a second and its CPU time in ms a second

static void spent(uint64_t *switches, double *cpu) {
    struct proc_taskinfo info = {0};
    proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &info, sizeof info);
    struct rusage usage;
    getrusage(RUSAGE_SELF, &usage);
    *switches = (uint64_t)info.pti_csw;
    *cpu = usage.ru_utime.tv_sec + usage.ru_stime.tv_sec + (usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6;
}

// `seconds` of `song` through the engine after 8 s for the lead to fill, as `script` has it. No separator for the engine off.
static Cost costOf(Audio song, SGSingSeparator *separator, double seconds, void (^script)(SGSingEngine *engine, double at)) {
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetOn(engine, separator != nil);
    Source source = {song, 0};
    __block uint64_t switches = 0;
    __block double cpu = 0;
    __block unsigned long long windows = 0;
    __block bool began = false;
    play(engine, song, &source, 1024, 8 + seconds, ^(double at) {
        if (script) script(engine, at);
        if (at < 8 || began) return;
        began = true;
        windows = SGSingEngineReadStats(engine).windows;
        spent(&switches, &cpu);
    });
    uint64_t switchesNow;
    double cpuNow;
    spent(&switchesNow, &cpuNow);
    Cost cost = {(SGSingEngineReadStats(engine).windows - windows) * 60 / seconds, (switchesNow - switches) / seconds, (cpuNow - cpu) * 1000 / seconds};
    SGSingEngineDestroy(engine);
    return cost;
}

// The worker sleeps until the sound for its next window is in: looking for it a hundred times a second woke the processor
// as often, all the time Karaoke was on.
static void checkWakes(void) {
    Audio song = melody(30, kSGSingRate, 7);
    double least = INFINITY, windows = 0;
    // A busy Mac switches threads of its own accord: the least of three.
    for (int i = 0; i < 3 && !(least < 60); i++) {
        Cost off = costOf(song, nil, 7, nil), on = costOf(song, bandSeparator(false), 7, nil);
        least = fmin(least, on.switches - off.switches);
        windows = on.windows;
    }
    CHECK(windows > 25 && least < 60, "separating, the threads switch %.0f times a second more than with the engine off (%.0f model runs a minute)", least, windows);
}

// A separator that fails every window, as a model Core ML has let go of can.
@interface SGFailedSeparator : SGSingSeparator
@property (atomic) int tries;
@end

@implementation SGFailedSeparator
- (BOOL)separateLeft:(const float *)left right:(const float *)right vocalsLeft:(float *)vl vocalsRight:(float *)vr error:(NSError **)error {
    self.tries++;
    if (error) *error = [NSError errorWithDomain:@"harness" code:3 userInfo:@{NSLocalizedDescriptionKey: @"every window fails"}];
    return NO;
}
@end

// A model that fails is tried again about once a second of the song, and not at all while Spotify is paused, when nothing renders.
static void checkFailing(void) {
    Audio song = melody(12, kSGSingRate, 3);
    SGFailedSeparator *separator = [[SGFailedSeparator alloc] initWithModel:nil];
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetSeparator(engine, separator);
    SGSingEngineSetOn(engine, true);
    Source source = {song, 0};
    play(engine, song, &source, 1024, 8, ^(double at) {});
    usleep(300000);
    int playing = separator.tries;
    usleep(3500000);
    int paused = separator.tries - playing;
    play(engine, song, &source, 1024, 2.5, ^(double at) {});
    CHECK(playing >= 3 && playing <= 9 && paused == 0 && separator.tries > playing, "a model that fails is tried %d times in 8 s, %d times in 3.5 s of pause, and again after it (%d)",
          playing, paused, separator.tries - playing);
    SGSingEngineDestroy(engine);
}

// No memory for one of the engine's PCM buffers, each in turn: no engine, and no crash.
static void checkNoBuffers(void) {
    Method method = class_getInstanceMethod(AVAudioPCMBuffer.class, @selector(initWithPCMFormat:frameCapacity:));
    id (*original)(id, SEL, AVAudioFormat *, AVAudioFrameCount) = (void *)method_getImplementation(method);
    __block int left = 0, made = 0;
    IMP failing = imp_implementationWithBlock(^id(id buffer, AVAudioFormat *format, AVAudioFrameCount frames) {
        made++;
        return left-- == 0 ? nil : original(buffer, @selector(initWithPCMFormat:frameCapacity:), format, frames);
    });
    method_setImplementation(method, failing);
    int refused = 0, buffers = 6;
    for (int i = 0; i < buffers; i++) {
        left = i;
        SGSingEngine *engine = SGSingEngineCreate();
        refused += !engine;
        SGSingEngineDestroy(engine);
    }
    method_setImplementation(method, (IMP)original);
    CHECK(refused == buffers && made == buffers * buffers, "without one of its %d buffers no engine is made (%d times)", buffers, refused);
}

// A silence of 8 s in a song: no model runs in it, the vocals around it go as before, and it is kept with the rest of the
// song, so that the song needs no model the next time.
static void checkSilence(void) {
    cacheFolder(@"silence", 1LL << 40);
    Audio song = melody(26, kSGSingRate, 44);
    memset(song.left + frame(8), 0, frame(8) * sizeof(float)), memset(song.right + frame(8), 0, frame(8) * sizeof(float));
    SGSingEngineStats stats;
    double in;
    @autoreleasepool {
        Part part = {openSong(@"a", 1), 0, 0};
        Audio first = sing(song, 0, 22, bandSeparator(false), kSGSingRate, &part, 1, &stats, &in, nil);
        CHECK(stats.rested >= 3 && stats.windows + stats.rested >= 12, "8 s of silence: %llu windows passed without the model beside %llu with it", stats.rested, stats.windows);
        double most = 0;
        for (size_t i = frame(8.1); i < frame(15.9); i++) most = fmax(most, fabsf(first.left[i]));
        CHECK(most < 1e-4, "it plays as silence (%.2g)", most);
        CHECK([part.song gapAfter:0] > 22, "and is kept with the song, whole up to %.1f s", [part.song gapAfter:0]);
        __block bool wanted = false;
        Audio again = sing(song, 0, 20, nil, kSGSingRate, &part, 1, &stats, &in, ^(SGSingEngine *engine, Source *source, double at) { wanted |= SGSingEngineWantsModel(engine); });
        CHECK(!wanted && snr(later(first, frame(17)), later(again, frame(17)), 0, frame(2.9)) > 20, "again without the model, the vocals go after it too (%.1f dB)",
              snr(later(first, frame(17)), later(again, frame(17)), 0, frame(2.9)));
    }
    // Played again with the model in, a song that starts silent for less than a window is kept in one stretch still.
    memset(song.left, 0, frame(1.3) * sizeof(float)), memset(song.right, 0, frame(1.3) * sizeof(float));
    @autoreleasepool {
        Part part = {openSong(@"b", 1), 0, 0};
        for (int i = 0; i < 3; i++) sing(song, 0, 6, bandSeparator(false), kSGSingRate, &part, 1, &stats, &in, nil);
        CHECK(part.song.segmentCount == 1, "played three times, a song with a silent start of 1.3 s is kept in %d stretches", part.song.segmentCount);
    }
    SGSingCacheDelete();
    SGSingCacheWait();
}

// `sing cost`: the model runs a minute, and what the engine takes beside them, with a stand-in that takes no time as the model.
static void printCosts(void) {
    Audio song = melody(60, kSGSingRate, 7), silence = makeAudio(song.frames);
    double seconds = 21;   // twelve windows
    Cost off = costOf(song, nil, seconds, nil);
    void (^print)(const char *, Cost) = ^(const char *name, Cost cost) {
        printf("%-44s %5.1f model runs a minute, %6.1f thread switches and %6.2f ms of CPU a second more than off\n", name, cost.windows, cost.switches - off.switches, cost.cpu - off.cpu);
    };
    printf("off, the render alone: %.1f thread switches and %.2f ms of CPU a second\n", off.switches, off.cpu);
    print("a song", costOf(song, bandSeparator(false), seconds, nil));
    print("a song, the drums and the bass too", costOf(song, bandSeparator(true), seconds, nil));
    print("silence", costOf(silence, bandSeparator(false), seconds, nil));
    print("a break, rested through", costOf(song, bandSeparator(false), seconds, ^(SGSingEngine *engine, double at) { SGSingEngineSetBreak(engine, 0.01, 60 - at); }));
    print("the vocals as sung (held)", costOf(song, bandSeparator(false), seconds, ^(SGSingEngine *engine, double at) { SGSingEngineSetPaused(engine, at > 6); }));
    print("held from the start, no lead", costOf(song, bandSeparator(false), seconds, ^(SGSingEngine *engine, double at) { SGSingEngineSetPaused(engine, true); }));
    print("switched off, the lead still held", costOf(song, bandSeparator(false), seconds, ^(SGSingEngine *engine, double at) { if (at > 6) SGSingEngineSetOn(engine, false); }));
}

// A song kept both ways, played with no model: the vocals alone, then the page opens (the full song told), then it goes.
static void checkKeptPartsAt(double rate) {
    cacheFolder(@"kept-parts", 1LL << 40);
    Audio source = melody(26, rate, 11);
    SGSingEngineStats stats;
    SGSingSong *full = openSong(@"b", 3);
    Part part = {full, 0, 0};
    sing(source, 0, 20, bandSeparator(true), rate, &part, 1, &stats, NULL, nil);
    double kept = full.savedSeconds;
    [full flush];
    SGSingCacheWait();
    CHECK(kept > 15, "%.1f s kept with the drums and the bass", kept);
    SGSingSong *alone = openAlone(@"b");
    SGSingEngine *engine = SGSingEngineCreate();
    SGSingEngineSetRate(engine, rate);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetOn(engine, true);
    Source pulled = {source, 0};
    Source *reader = &pulled;
    __block int told = -1;
    __block double apart = -1, dry = 0;
    __block bool aloneBefore = false, wants = false;
    play(engine, source, &pulled, 1024, 14, ^(double played) {
        double at = played * kSGSingRate / rate, heard = reader->pulled / rate - SGSingEngineLead(engine);
        bool page = at >= 6;
        if ((int)(at * 5) != told) {
            told = (int)(at * 5);
            SGSingPlace place = {page ? full : alone, heard, page ? 3 : 2};
            SGSingEngineSetSongs(engine, &place, 1);
        }
        if (at >= 4 && at < 6) aloneBefore = SGSingEngineVocalsAlone(engine), dry = SGSingEngineReadStats(engine).dryFrames;
        if (page && apart < 0 && !SGSingEngineVocalsAlone(engine)) apart = at - 6;
        wants |= SGSingEngineWantsModel(engine);
    });
    stats = SGSingEngineReadStats(engine);
    CHECK(aloneBefore && apart >= 0 && apart < 1.5, "at %.0f Hz with no model the vocals play, and with the full song told the drums and the bass come from it %.2f s on", rate, apart);
    CHECK(!stats.windows && !wants && stats.dryFrames == dry, "no model asked for, none of it dry");
    SGSingEngineDestroy(engine);

    // The vocals alone of one kept only so, the full song told, a voice model there: it goes on, and tries for the rest once a window.
    engine = SGSingEngineCreate();
    SGSingEngineSetRate(engine, rate);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetSeparator(engine, bandSeparator(false));
    SGSingEngineSetOn(engine, true);
    Source again = {source, 0};
    SGSingSong *empty = openSong(@"c", 3);
    play(engine, source, &again, 1024, 8, ^(double played) {
        SGSingPlace place = {empty, played * kSGSingRate / rate, 5};
        SGSingEngineSetSongs(engine, &place, 1);
    });
    stats = SGSingEngineReadStats(engine);
    CHECK(stats.windows >= 3 && stats.windows < 9 && SGSingEngineVocalsAlone(engine) && empty.savedSeconds == 0, "the voice model alone on a song told in full: %llu windows, and nothing kept there without the drums and the bass", stats.windows);
    SGSingEngineDestroy(engine);

    // A break rested through with the full song told: each window of it once, though it could have the drums and the bass.
    engine = SGSingEngineCreate();
    SGSingEngineSetRate(engine, rate);
    SGSingEngineSetLevel(engine, 0);
    SGSingEngineSetSeparator(engine, bandSeparator(false));
    SGSingEngineSetOn(engine, true);
    Source rest = {source, 0};
    play(engine, source, &rest, 1024, 14, ^(double played) {
        double at = played * kSGSingRate / rate;
        SGSingPlace place = {full, at, 7};
        SGSingEngineSetSongs(engine, &place, 1);
        SGSingEngineSetBreak(engine, 2 - at, 18 - at);
    });
    stats = SGSingEngineReadStats(engine);
    CHECK(stats.rested >= 4 && stats.rested < 16, "a break in it: %llu windows rest", stats.rested);
    SGSingEngineDestroy(engine);

    // As Instruments comes in the full song is told first, with nothing kept yet, and the separator a moment later.
    engine = SGSingEngineCreate();
    SGSingEngineSetRate(engine, rate);
    SGSingEngineSetLevel(engine, 0);
    SGSingSeparator *voice = bandSeparator(false), *both = bandSeparator(true);
    SGSingEngineSetSeparator(engine, voice);
    SGSingEngineSetOn(engine, true);
    Source last = {source, 0};
    __block double in = -1;
    play(engine, source, &last, 1024, 14, ^(double played) {
        double at = played * kSGSingRate / rate;
        SGSingPlace place = {at < 8 ? alone : empty, at, at < 8 ? 8 : 9};
        SGSingEngineSetSongs(engine, &place, 1);
        if (at >= 8.1) SGSingEngineSetSeparator(engine, both);
        if (at >= 8.1 && in < 0 && !SGSingEngineVocalsAlone(engine)) in = at - 8.1;
    });
    // A break with both models in, taken back as it is held.
    SGSingEngineFlush(engine);
    Source broken = {source, 0};
    __block double base = -1, whole = -1;
    __block bool rested = false;
    play(engine, source, &broken, 1024, 14, ^(double played) {
        if (base < 0) base = played;
        double at = (played - base) * kSGSingRate / rate;
        SGSingEngineSetSongs(engine, NULL, 0);
        SGSingEngineSetBreak(engine, at < 8 ? 2 - at : 0, at < 8 ? 18 - at : 0);
        if (at > 7 && at < 8) rested = SGSingEngineVocalsAlone(engine);
        if (at > 8 && whole < 0 && !SGSingEngineVocalsAlone(engine)) whole = at - 8;
    });
    CHECK(rested && whole >= 0 && whole < 1.5, "a break taken back with both models in: apart %.2f s after", whole);
    CHECK(in >= 0 && in < 1.5, "the song told before the separator is there: apart %.2f s after it is", in);
    SGSingEngineDestroy(engine);
    SGSingCacheDelete();
    SGSingCacheWait();
}
static void checkKeptParts(void) {
    checkKeptPartsAt(kSGSingRate);
    checkKeptPartsAt(kSGSingEngineRate48);
}

static const struct { const char *name; void (*run)(void); } sg_modelless[] = {
    {"hold", checkHold}, {"cap", checkCap}, {"rate", checkRate}, {"starved", checkStarved}, {"boundary", checkBoundary},
    {"placing", checkSpatial}, {"front", checkFront}, {"instruments", checkInstruments44}, {"instruments48", checkInstruments48}, {"stage", checkStage44}, {"stage48", checkStage48}, {"start", checkStarts}, {"break", checkBreak},
    {"behind", checkFallingBehind}, {"heat", checkHeat}, {"nan", checkNaN}, {"loading", checkFasterCopyLoading}, {"loadfails", checkFasterCopyFailing}, {"turns", checkLoadsInTurn}, {"compile", checkWaitsForCompile},
    {"faults", checkNeuralFaults}, {"models", checkCombined}, {"combined", checkCombined44}, {"combined48", checkCombined48}, {"both", checkCombinedBehind}, {"switch", checkSwitch44}, {"switch48", checkSwitch48}, {"switchslow", checkSwitchSlow}, {"parts", checkParts},
    {"stft", checkSTFT},
    {"store", checkStore}, {"store-parts", checkStoreParts}, {"kept-parts", checkKeptParts}, {"kept", checkKept}, {"kept-seek", checkKeptSeek}, {"kept-break", checkKeptBreak}, {"kept-next", checkKeptNext}, {"kept-48", checkKept48}, {"kept-quiet", checkKeptQuiet}, {"kept-races", checkKeptRaces}, {"wakes", checkWakes}, {"silence", checkSilence}, {"failing", checkFailing}, {"buffers", checkNoBuffers},
};
enum { kModelless = sizeof sg_modelless / sizeof *sg_modelless };

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    @autoreleasepool {
        // The checks without the model: all of them, or the one named. `names` lists them, for check.sh.
        bool all = argc == 2 && !strcmp(argv[1], "spatial"), names = argc == 2 && !strcmp(argv[1], "names");
        int ran = 0;
        sg_outDir = NSTemporaryDirectory();
        for (int i = 0; argc == 2 && i < kModelless; i++) {
            if (names) puts(sg_modelless[i].name);
            else if (all || !strcmp(argv[1], sg_modelless[i].name)) sg_modelless[i].run(), ran++;
        }
        if (names) return 0;
        if (argc == 2 && !strcmp(argv[1], "cost")) {
            printCosts();
            return 0;
        }
        if (ran) {
            printf("%s\n", sg_failures ? "FAILED" : "all passed");
            return sg_failures ? 1 : 0;
        }
        if (argc > 2 && !strcmp(argv[1], "memory")) return runMemory(argc - 2, argv + 2);
        if (argc == 3 && !strcmp(argv[1], "skipped")) return runSkipped(@(argv[2]));
        if (argc > 4 && !strcmp(argv[1], "stems")) {
            sg_outDir = @(argv[4]);
            [NSFileManager.defaultManager createDirectoryAtPath:sg_outDir withIntermediateDirectories:YES attributes:nil error:nil];
            return runStems(@(argv[2]), @(argv[3]), argc < 6 || !strcmp(argv[5], "ane"));
        }
        if (argc == 5 && !strcmp(argv[1], "save")) {
            [NSFileManager.defaultManager removeItemAtPath:@(argv[4]) error:nil];
            [NSFileManager.defaultManager createDirectoryAtPath:@(argv[4]) withIntermediateDirectories:YES attributes:nil error:nil];
            sg_outDir = @(argv[4]);
            return runSave(@(argv[2]), @(argv[3]), @(argv[4]));
        }
        if (argc == 4 && !strcmp(argv[1], "again")) {
            sg_outDir = @(argv[3]);
            return runAgain(@(argv[2]), @(argv[3]));
        }
        if (argc > 4 && !strcmp(argv[1], "both")) return runCombined(@(argv[2]), @(argv[3]), @(argv[4]), argc < 6 || !strcmp(argv[5], "ane"));
        if (argc > 4 && !strcmp(argv[1], "page")) return runPage(@(argv[2]), @(argv[3]), @(argv[4]), argc < 6 || !strcmp(argv[5], "ane"));
        if (argc < 4 || (argc > 4 && strcmp(argv[4], "ane") && strcmp(argv[4], "cpu"))) {
            printf("usage: sing <separator-ane.mlmodelc> <voice> <out dir> [ane|cpu]   (with the Neural Engine copy beside the CPU's, the default, or the CPU's alone)\n"
                   "       sing spatial   (the checks without the model) | sing <one of them>   (sing names lists them)\n"
                   "       sing stems <separator-stems.mlmodelc> <song> <out dir> [ane|cpu]\n"
                   "       sing both|page <separator-ane.mlmodelc> <separator-stems.mlmodelc> <folder of stems> [ane|cpu]\n"
                   "       sing save <separator-ane.mlmodelc> <song> <dir>, then sing again <song> <dir>   (kept, and played again)\n");
            return 2;
        }
        NSString *modelPath = @(argv[1]);
        bool neural = argc < 5 || !strcmp(argv[4], "ane");
        sg_outDir = @(argv[3]);
        [NSFileManager.defaultManager createDirectoryAtPath:sg_outDir withIntermediateDirectories:YES attributes:nil error:nil];
        checkSTFT();

        SGSingSeparator *separator = checkLoader(modelPath, neural);
        if (!separator) return 1;
        MLModel *shapes = [MLModel modelWithContentsOfURL:[NSURL fileURLWithPath:modelPath] configuration:[MLModelConfiguration new] error:nil];
        MLFeatureDescription *input = shapes.modelDescription.inputDescriptionsByName[@"spectrum"];
        MLFeatureDescription *output = shapes.modelDescription.outputDescriptionsByName[@"vocals_spectrum"];
        CHECK([input.multiArrayConstraint.shape isEqualToArray:(@[@1, @2050, @201, @2])] && [output.multiArrayConstraint.shape isEqualToArray:(@[@1, @2050, @201, @2])],
              "its spectrum and vocals_spectrum are [1, 2050, 201, 2]");
        shapes = nil;
        describePlan(modelPath, neural);

        Audio voice = readAudio(@(argv[2]));
        size_t frames = (size_t)kSGSingRate * 30;
        frames = (frames - kSGSingWindowFrames) / kSGSingEngineHop * kSGSingEngineHop + kSGSingWindowFrames;
        Audio padded = makeAudio(frames), backing = chords(frames), mix = makeAudio(frames);
        for (size_t i = 0; i < frames; i++) {
            // The voice over and over, a second apart, from a second in.
            size_t from = i >= kSGSingRate ? (i - kSGSingRate) % (voice.frames + kSGSingRate) : voice.frames;
            padded.left[i] = padded.right[i] = from < voice.frames ? 0.5f * voice.left[from] : 0;
            mix.left[i] = padded.left[i] + backing.left[i];
            mix.right[i] = padded.right[i] + backing.right[i];
        }
        double slowest, average;
        Audio vocals;
        separateOffline(separator, mix, &vocals, &slowest, &average);
        printf("  info  a two second window takes %.0f ms on average, %.0f ms at most (the copies were warmed with silence)\n", average * 1000, slowest * 1000);
        size_t to = frames - kSGSingWindowFrames / 2;
        double found = snr(padded, vocals, kSGSingRate, to), baseline = snr(padded, mix, kSGSingRate, to);
        CHECK(found > baseline + 10, "the vocals it finds score %.1f dB against the voice, the mix itself %.1f dB", found, baseline);
        Audio accompaniment = makeAudio(frames);
        for (size_t i = 0; i < frames; i++) {
            accompaniment.left[i] = mix.left[i] - vocals.left[i];
            accompaniment.right[i] = mix.right[i] - vocals.right[i];
        }
        printf("  info  the mix less them scores %.1f dB against the chords, the mix itself %.1f dB\n", snr(backing, accompaniment, kSGSingRate, to),
               snr(backing, mix, kSGSingRate, to));
        if (neural) checkNeuralMatches(separator, mix, modelPath);
        writeWAV(@"mix.wav", mix);
        writeWAV(@"vocals.wav", vocals);
        writeWAV(@"accompaniment.wav", accompaniment);

        checkEngine(separator, mix, padded, vocals);
        // Last, as it swaps the faster copy out.
        checkCopies(separator, mix, neural);
        if (neural) checkNeuralFallback(modelPath);
        for (int i = 0; i < kModelless; i++) sg_modelless[i].run();
        printf("%s\n", sg_failures ? "FAILED" : "all passed");
        return sg_failures ? 1 : 0;
    }
}
