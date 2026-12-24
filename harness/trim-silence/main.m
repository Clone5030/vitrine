// Runs SGTrimSilence.m on the Mac over made-up speech with known pauses, and checks that only pauses are cut, a
// natural gap stays, the cuts do not click, the position it reports is the frame that plays, music is left alone,
// nothing is allocated in a render, and that off it is the source bit for bit. Exits 1 when a check fails.
//
//     ./build.sh && build/trim-silence [recording]
//
// With a recording it lists the cuts in that instead, and writes what plays to build/trimmed.wav.
#import <Foundation/Foundation.h>
#import <Accelerate/Accelerate.h>
#import <AudioToolbox/AudioToolbox.h>
#import <mach/mach_time.h>
#import <os/lock.h>
#import "Shared/Player/SGTrimSilence.h"

static int sg_failed;
static void check(bool ok, NSString *what) {
    if (ok) return;
    sg_failed++;
    printf("  FAILED: %s\n", what.UTF8String);
}

extern bool sg_rendering;
extern unsigned sg_forbidden;   // calls.m

#pragma mark - sound

static uint32_t sg_seed;
static double unit(void) { return (sg_seed = sg_seed * 1664525 + 1013904223) / 4294967296.0; }
static double noise(void) { return unit() + unit() + unit() + unit() - 2; }     // about 0.58 RMS
static double gainOf(double db) { return pow(10, db / 20); }

typedef struct {
    double rate;
    size_t frames;
    float *sound[2], *speech;       // what plays, and the speech in it alone
    double pauses;                  // seconds of pauses over half a second
} Show;

typedef enum { kRoom, kHum, kPad, kPiano, kDrums } Bed;
static const char *const kBeds[] = {"room noise", "room noise with hum", "a pad", "a piano", "drums"};

// Syllables of a buzzing voice and hisses, words 40 to 110 ms apart, and a pause after each sentence.
static Show makeShow(double rate, double seconds, double floorDB, Bed bed, double bedDB) {
    Show show = {rate, (size_t)(seconds * rate), {0}, 0, 0};
    for (int c = 0; c < 2; c++) show.sound[c] = calloc(show.frames, sizeof(float));
    show.speech = calloc(show.frames, sizeof(float));
    static const double pauses[] = {0.3, 0.5, 0.8, 1.2, 0.4, 2.0, 0.6, 3.5, 0.9, 0.25};
    sg_seed = 7;
    size_t at = (size_t)(0.2 * rate);
    for (int sentence = 0; at < show.frames; sentence++) {
        int syllables = 8 + (int)(unit() * 14);
        for (int s = 0; s < syllables && at < show.frames; s++) {
            size_t length = (size_t)((0.09 + 0.16 * unit()) * rate);
            double pitch = 95 + 60 * unit(), loud = gainOf(-14 - 8 * unit()), formant = 400 + 1500 * unit();
            bool hiss = unit() < 0.2;
            for (size_t i = 0; i < length && at + i < show.frames; i++) {
                double t = i / rate, shape = sin(M_PI * i / length), value = 0;
                if (hiss) value = noise() * 0.3;
                else for (int h = 1; h * pitch < 4000; h++) value += sin(2 * M_PI * h * pitch * t) * exp(-pow((h * pitch - formant) / 700, 2)) * 0.5 + (h < 4 ? sin(2 * M_PI * h * pitch * t) * 0.15 : 0);
                show.speech[at + i] = (float)(loud * shape * value);
            }
            at += length;
            if (unit() < 0.4) at += (size_t)((0.04 + 0.07 * unit()) * rate);
        }
        double pause = pauses[sentence % 10];
        if (pause >= 0.5 && at + pause * rate < show.frames) show.pauses += pause;
        at += (size_t)(pause * rate);
    }
    double level = gainOf(floorDB) / 0.58, loud = gainOf(bedDB), low[2] = {0};
    for (size_t i = 0; i < show.frames; i++) {
        double t = i / rate, music = 0;
        if (bed == kHum) music = loud * (sin(2 * M_PI * 50 * t) + 0.3 * sin(2 * M_PI * 100 * t));
        if (bed == kPad) for (int n = 0; n < 4; n++) music += loud * 0.7 * sin(2 * M_PI * (double[]){220, 277.18, 329.63, 440}[n] * t);
        if (bed == kPiano) { double u = fmod(t, 0.4); music = loud * 3 * exp(-6 * u) * sin(2 * M_PI * 261.63 * pow(2, ((int)(t / 0.4) * 7 % 12) / 12.0) * u); }
        double hit = fmod(t, 0.25);
        for (int c = 0; c < 2; c++) {
            low[c] += 0.3 * (noise() - low[c]);     // the room's: a little darker than white
            double drums = bed == kDrums ? loud * 5 * exp(-30 * hit) * noise() : 0;
            show.sound[c][i] = show.speech[i] * (c ? 0.9f : 1) + (float)(level * 1.5 * low[c] + music + drums);
        }
    }
    return show;
}

static void freeShow(Show *show) {
    free(show->sound[0]);
    free(show->sound[1]);
    free(show->speech);
}

#pragma mark - Spotify's side

// The show, handed over as Spotify's mixer does: all that is asked for while its queue has it. The queue starts at
// `queued` frames, holds a second and refills at `refill` times the speed of time.
typedef struct {
    Show *show;
    size_t at, asked;
    double queued, refill;
    bool failsAhead;            // an error for whatever is asked for past the 1024 frames of one render
    UInt32 came;
} Source;

static OSStatus pull(void *context, UInt32 frames, AudioBufferList *data, UInt32 *sounding) {
    Source *source = context;
    if (source->failsAhead && (source->came += frames) > 1024) return -1;
    UInt32 got = (UInt32)MIN(frames, source->show->frames - source->at);
    if (source->refill) got = MIN(got, (UInt32)source->queued);
    source->queued -= got;
    source->asked += frames;
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
        memcpy(data->mBuffers[b].mData, source->show->sound[b] + source->at, got * sizeof(float));
        memset((float *)data->mBuffers[b].mData + got, 0, (frames - got) * sizeof(float));
    }
    source->at += got;
    if (sounding) *sounding = got;
    return noErr;
}

static UInt32 bufferSize(size_t index, int pattern) {
    static const UInt32 odd[] = {470, 471, 512, 1024, 256, 941};
    return pattern == 0 ? 1024 : pattern == 1 ? 4096 : pattern == 2 ? odd[index % 6] : 9001;
}

typedef struct {
    float *out[2];
    size_t frames, silent;      // written, and of them with no sound to play
    double heard;               // the position after each render was the frame that played last, but for this many frames
    unsigned mapped, forbidden;
    double micros, rare, mostHeld, fastest;     // the mean render, and one in a thousand
} Run;

typedef void (^Between)(size_t index, SGTrimSilence *trim, Source *source);

static Run play(SGTrimSilence *trim, Source *source, int pattern, Between between) {
    static double toMicros;
    if (!toMicros) {
        mach_timebase_info_data_t timebase;
        mach_timebase_info(&timebase);
        toMicros = (double)timebase.numer / timebase.denom / 1e3;
    }
    Show *show = source->show;
    Run run = {0};
    for (int c = 0; c < 2; c++) run.out[c] = calloc(show->frames + 65536, sizeof(float));
    size_t renders = 0;
    NSMutableArray<NSNumber *> *times = [NSMutableArray array];
    for (; source->at < show->frames && run.frames < show->frames + 32768; renders++) {
        if (between) between(renders, trim, source);
        UInt32 frames = bufferSize(renders, pattern), sounding = 0;
        struct { AudioBufferList list; AudioBuffer more; } data = {{2, {{1, frames * 4, run.out[0] + run.frames}}}, {1, frames * 4, run.out[1] + run.frames}};
        size_t before = source->at;
        if (source->refill) source->queued = MIN(source->queued + frames * source->refill, show->rate);
        sg_rendering = true;
        uint64_t start = mach_absolute_time();
        if (SGTrimSilenceNeeded(trim)) SGTrimSilencePull(trim, frames, &data.list, &sounding, pull, source);
        else pull(source, frames, &data.list, &sounding);
        double micros = (mach_absolute_time() - start) * toMicros;
        sg_rendering = false;
        run.micros += micros;
        [times addObject:@(micros)];
        run.frames += frames;
        if (source->at < show->frames) run.silent += frames - sounding;
        run.fastest = MAX(run.fastest, (double)(source->at - before) / frames);
        double held = SGTrimSilenceHeld(trim);
        run.mostHeld = MAX(run.mostHeld, held);
        // What the clock is told plays now is the frame that played last (out of a crossfade).
        size_t playing = source->at - (size_t)llround(held * show->rate);
        if (sounding == frames && playing) {
            if (run.out[0][run.frames - 1] == show->sound[0][playing - 1]) run.mapped++;
            else run.heard++;
        }
    }
    run.forbidden = sg_forbidden;
    sg_forbidden = 0;
    run.micros /= renders;
    run.rare = [times sortedArrayUsingSelector:@selector(compare:)][renders - 1 - renders / 1000].doubleValue;
    return run;
}

typedef struct { size_t from, to, out; } Cut;

// The cuts, read back from the output alone: where it stops being the source, and where it is it again.
static NSArray<NSValue *> *cutsIn(Run *run, Show *show) {
    NSMutableArray *cuts = [NSMutableArray array];
    size_t in = 0, fade = (size_t)(0.02 * show->rate);
    for (size_t i = 0; i < run->frames && in < show->frames; i++, in++) {
        if (run->out[0][i] == show->sound[0][in]) continue;
        size_t to = in + 1, most = MIN(show->frames - fade - 8, in + (size_t)(1.5 * show->rate));
        while (to < most && memcmp(run->out[0] + i + fade, show->sound[0] + to + fade, 8 * sizeof(float))) to++;
        if (to >= most) break;
        Cut cut = {in, to, i};
        [cuts addObject:[NSValue valueWithBytes:&cut objCType:@encode(Cut)]];
        i += fade - 1;
        in = to + fade - 1;
    }
    return cuts;
}

// The largest bend (second difference) over `count` frames.
static double bend(const float *x, size_t count) {
    double most = 0;
    for (size_t i = 1; i + 1 < count; i++) most = MAX(most, fabs(x[i - 1] - 2.0 * x[i] + x[i + 1]));
    return most;
}

static void freeRun(Run *run) {
    free(run->out[0]);
    free(run->out[1]);
}

#pragma mark - the tests

static double sg_micros[2][2], sg_rare[2][2];

static double testSpeech(double rate, double floorDB, Bed bed, double bedDB, int pattern, bool music) {
    Show show = makeShow(rate, 180, floorDB, bed, bedDB);
    SGTrimSilence *trim = SGTrimSilenceCreate(rate, 2);
    SGTrimSilenceSetOn(trim, true);
    SGTrimSilenceSetPullRatio(trim, 2);
    Source source = {&show};
    Run run = play(trim, &source, pattern, nil);
    NSArray *cuts = cutsIn(&run, &show);
    double least = 9, head = 9, tail = 9, click = 0, total = 0;
    unsigned spoken = 0;
    for (NSValue *value in cuts) {
        Cut cut;
        [value getValue:&cut size:sizeof cut];
        total += (cut.to - cut.from) / rate;
        for (size_t i = cut.from; i < cut.to; i++) if (show.speech[i] != 0) { spoken++; break; }
        size_t before = cut.from, after = cut.to;
        while (before && show.speech[before - 1] == 0) before--;
        while (after < show.frames && show.speech[after] == 0) after++;
        head = MIN(head, (cut.from - before) / rate);
        tail = MIN(tail, (after - cut.to) / rate);
        least = MIN(least, (cut.from - before + after - cut.to) / rate);
        // The crossfade against the same pause left alone.
        size_t fade = (size_t)(0.02 * rate), quiet = MIN((size_t)(0.15 * rate), cut.to - cut.from);
        double plain = bend(show.sound[0] + cut.from, quiet);
        if (plain > 0) click = MAX(click, bend(run.out[0] + cut.out - 4, fade + 8) / plain);
    }
    printf("%5.0f Hz, floor %4.0f dB, %s %s: %2lu cuts, %4.1f s of %4.1f s of pauses gone, gaps at least %.0f ms (%.0f + %.0f), bend %.2f, "
           "pulls %.2fx at most, holds %.2f s at most\n", rate, floorDB, kBeds[bed],
           bed ? [NSString stringWithFormat:@"at %.0f dB", bedDB].UTF8String : "", (unsigned long)cuts.count, total, show.pauses,
           cuts.count ? least * 1000 : 0, cuts.count ? head * 1000 : 0, cuts.count ? tail * 1000 : 0, click, run.fastest, run.mostHeld);
    check(!spoken, [NSString stringWithFormat:@"%u cuts took speech", spoken]);
    check(fabs(total - SGTrimSilenceCut(trim)) < 1e-6 * total + 1e-9, @"the seconds cut are the ones reported");
    check(!cuts.count || least >= 0.3, @"a gap of 300 ms stays");
    check(click < 1.5, @"no click");
    check(!run.silent, @"always sound to play");
    check(!run.forbidden, [NSString stringWithFormat:@"%u allocations, frees or locks in renders", run.forbidden]);
    // Every render but the few that end in a crossfade.
    check(run.heard <= cuts.count, [NSString stringWithFormat:@"%.0f renders of %u end on another frame than reported", run.heard, run.mapped]);
    if (music) check(!cuts.count, @"music is left alone");
    if (!music && pattern < 2) {
        sg_micros[rate == 48000][pattern] = run.micros;
        sg_rare[rate == 48000][pattern] = run.rare;
    }
    freeRun(&run);
    freeShow(&show);
    SGTrimSilenceFree(trim);
    return total;
}

// Off, then on and off again in the middle: off is the source as it is, and what was held plays before the rest.
static void testOff(double rate) {
    Show show = makeShow(rate, 60, -62, kRoom, 0);
    for (int pattern = 0; pattern < 4; pattern++) {
        SGTrimSilence *trim = SGTrimSilenceCreate(rate, 2);
        SGTrimSilenceSetPullRatio(trim, 2);
        Source source = {&show};
        Run run = play(trim, &source, pattern, nil);
        check(!memcmp(run.out[0], show.sound[0], show.frames * 4) && !memcmp(run.out[1], show.sound[1], show.frames * 4), @"off is the source bit for bit");
        freeRun(&run);

        // On, with nothing it may pull ahead: the source too.
        SGTrimSilenceSetOn(trim, true);
        SGTrimSilenceSetPullRatio(trim, 1);
        source = (Source){&show};
        run = play(trim, &source, pattern, nil);
        check(!memcmp(run.out[0], show.sound[0], show.frames * 4) && !memcmp(run.out[1], show.sound[1], show.frames * 4), @"at a ratio of 1 it is the source bit for bit");
        freeRun(&run);

        SGTrimSilenceSetPullRatio(trim, 2);
        SGTrimSilenceReset(trim);
        source = (Source){&show};
        size_t half = (size_t)(30 * rate / bufferSize(0, pattern));
        __block double heldAt = 0;
        run = play(trim, &source, pattern, ^(size_t index, SGTrimSilence *t, Source *s) {
            if (index != half) return;
            heldAt = SGTrimSilenceHeld(t);
            SGTrimSilenceSetOn(t, false);
        });
        NSArray *cuts = cutsIn(&run, &show);
        double cut = SGTrimSilenceCut(trim);
        size_t shift = (size_t)llround(cut * rate), end = show.frames - shift;
        check(cuts.count > 3 && !SGTrimSilenceNeeded(trim), @"switched off, nothing stays held");
        check(!memcmp(run.out[0] + end - (size_t)(10 * rate), show.sound[0] + show.frames - (size_t)(10 * rate), (size_t)(10 * rate) * 4), [NSString stringWithFormat:@"switched off, the rest plays whole (buffers %d)", pattern]);
        if (!pattern) printf("%5.0f Hz: off bit for bit; switched off with %.0f ms held, it plays out and the rest is whole\n", rate, heldAt * 1000);
        freeRun(&run);
        SGTrimSilenceFree(trim);
    }
    freeShow(&show);
}

// A seek: what is held is dropped, and the position is right again at once.
static void testSeek(double rate) {
    Show show = makeShow(rate, 120, -62, kRoom, 0);
    SGTrimSilence *trim = SGTrimSilenceCreate(rate, 2);
    SGTrimSilenceSetOn(trim, true);
    SGTrimSilenceSetPullRatio(trim, 2);
    Source source = {&show};
    Run run = play(trim, &source, 0, ^(size_t index, SGTrimSilence *t, Source *s) {
        if (index != 1000) return;
        s->at = (size_t)(80 * rate);
        SGTrimSilenceReset(t);
        check(SGTrimSilenceHeld(t) == 0, @"after a seek nothing is held");
    });
    check(run.heard <= SGTrimSilenceCuts(trim), @"after a seek the position is the frame that plays");
    check(!memcmp(run.out[0] + 1000 * 1024, show.sound[0] + (size_t)(80 * rate), 4096), @"after a seek its first frame plays first");
    freeRun(&run);
    freeShow(&show);
    SGTrimSilenceFree(trim);
}

// Spotify's queue refilling at `refill` times real time from a full second. Without the trimmer nothing here is silent
// from 1x up.
static void testQueue(double rate, double refill) {
    Show show = makeShow(rate, 180, -62, kRoom, 0);
    SGTrimSilence *trim = SGTrimSilenceCreate(rate, 2);
    SGTrimSilenceSetOn(trim, true);
    SGTrimSilenceSetPullRatio(trim, 2);
    Source source = {&show, 0, 0, rate, refill};
    Run run = play(trim, &source, 0, nil);
    printf("%5.0f Hz, Spotify's queue refilled at %.2fx: %.1f s cut, %u pulls came up short, %.0f ms of silence put in\n", rate, refill,
           SGTrimSilenceCut(trim), SGTrimSilenceShortPulls(trim), run.silent / rate * 1000);
    check(!run.silent, @"reading ahead never empties what plays");
    freeRun(&run);
    freeShow(&show);
    SGTrimSilenceFree(trim);
}

// An error for the extra sound asked for: what plays now still plays.
static void testAheadFails(double rate) {
    Show show = makeShow(rate, 60, -62, kRoom, 0);
    SGTrimSilence *trim = SGTrimSilenceCreate(rate, 2);
    SGTrimSilenceSetOn(trim, true);
    SGTrimSilenceSetPullRatio(trim, 2);
    Source source = {&show};
    source.failsAhead = true;
    Run run = play(trim, &source, 0, ^(size_t index, SGTrimSilence *t, Source *s) { s->came = 0; });
    check(SGTrimSilenceShortPulls(trim) > 0, @"the extra was asked for and failed");
    check(!run.silent && !memcmp(run.out[0], show.sound[0], (show.frames - 1024) * sizeof(float)), @"an error for the extra costs none of what plays");
    freeRun(&run);
    freeShow(&show);
    SGTrimSilenceFree(trim);
}

static int cutFile(NSString *path) {
    ExtAudioFileRef file = NULL, written = NULL;
    AudioStreamBasicDescription given;
    UInt32 size = sizeof given;
    SInt64 frames = 0;
    if (ExtAudioFileOpenURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], &file) != noErr
        || ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &given) != noErr) return 1;
    double rate = given.mSampleRate == 48000 ? 48000 : 44100;
    AudioStreamBasicDescription wanted = {rate, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, 4, 1, 4, 2, 32};
    ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, sizeof wanted, &wanted);
    size = sizeof frames;
    ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &frames);
    Show show = {rate, (size_t)(frames * rate / given.mSampleRate), {0}, 0, 0};
    for (int c = 0; c < 2; c++) show.sound[c] = calloc(show.frames + 65536, sizeof(float));
    for (size_t at = 0; at < show.frames;) {
        UInt32 count = 4096;
        struct { AudioBufferList list; AudioBuffer more; } data = {{2, {{1, count * 4, show.sound[0] + at}}}, {1, count * 4, show.sound[1] + at}};
        if (ExtAudioFileRead(file, &count, &data.list) != noErr || !count) break;
        at += count;
    }
    SGTrimSilence *trim = SGTrimSilenceCreate(rate, 2);
    SGTrimSilenceSetOn(trim, true);
    SGTrimSilenceSetPullRatio(trim, 2);
    Source source = {&show};
    Run run = play(trim, &source, 0, nil);
    for (NSValue *value in cutsIn(&run, &show)) {
        Cut cut;
        [value getValue:&cut size:sizeof cut];
        float loudest = 0;
        vDSP_maxmgv(show.sound[0] + cut.from, 1, &loudest, cut.to - cut.from);
        printf("%8.2f s: %4.0f ms gone, peak in it %4.0f dB\n", cut.from / rate, (cut.to - cut.from) / rate * 1000, 20 * log10(loudest + 1e-9));
    }
    printf("%.1f s of %.1f s gone\n", SGTrimSilenceCut(trim), show.frames / rate);
    ExtAudioFileCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@"build/trimmed.wav"], kAudioFileWAVEType,
                              &(AudioStreamBasicDescription){rate, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 4, 1, 4, 2, 16}, NULL,
                              kAudioFileFlags_EraseFile, &written);
    ExtAudioFileSetProperty(written, kExtAudioFileProperty_ClientDataFormat, sizeof wanted, &wanted);
    UInt32 whole = (UInt32)run.frames;
    struct { AudioBufferList list; AudioBuffer more; } data = {{2, {{1, whole * 4, run.out[0]}}}, {1, whole * 4, run.out[1]}};
    ExtAudioFileWrite(written, whole, &data.list);
    ExtAudioFileDispose(written);
    return 0;
}

int main(int count, char **arguments) {
    @autoreleasepool {
        if (count > 1) return cutFile(@(arguments[1]));
        os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
        sg_rendering = true;
        void *volatile control = malloc(10);
        free(control);
        os_unfair_lock_lock(&lock);
        sg_rendering = false;
        check(sg_forbidden == 3, @"the counter sees a malloc, a free and a lock");
        sg_forbidden = 0;

        for (int r = 0; r < 2; r++) {
            double rate = r ? 48000 : 44100;
            for (int pattern = 0; pattern < 4; pattern++) check(testSpeech(rate, -62, kRoom, 0, pattern, false) > 5, @"pauses are shortened");
            check(testSpeech(rate, -200, kRoom, 0, 0, false) > 5, @"pauses of digital silence are shortened");
            check(testSpeech(rate, -75, kRoom, 0, 0, false) > 5, @"pauses in a studio are shortened");
            check(testSpeech(rate, -48, kRoom, 0, 0, false) > 5, @"pauses in a noisy room are shortened");
            check(testSpeech(rate, -58, kHum, -45, 0, false) > 5, @"pauses over hum are shortened");
            testSpeech(rate, -36, kRoom, 0, 0, false);
            for (Bed bed = kPad; bed <= kDrums; bed++) for (double level = -50; level <= -30; level += 10) testSpeech(rate, -70, bed, level, 0, true);
            testOff(rate);
            testSeek(rate);
            testAheadFails(rate);
            testQueue(rate, 2.4);
            testQueue(rate, 1.2);
            testQueue(rate, 1.02);
        }
        for (int p = 0; p < 2; p++) for (int r = 0; r < 2; r++)
            printf("cost of a render of %d frames at %d Hz: %.1f us, one in a thousand %.1f us\n", p ? 4096 : 1024, r ? 48000 : 44100, sg_micros[r][p], sg_rare[r][p]);
        puts(sg_failed ? "FAILED" : "all passed");
    }
    return sg_failed ? 1 : 0;
}
