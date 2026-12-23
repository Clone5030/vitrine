// The stage's sound (tweak/Sources/Shared/Sing/SGSingStage.m) alone and offline, at 44.1 and 48 kHz: what it does to each part,
// its venues, its cost, and a few examples to hear. What it does inside the engine is main.m's `placing`.
//
//     ./build.sh && build/stage                 (the checks; also part of check.sh)
//     ./build.sh && build/stage listen <dir>    (examples made from sounds synthesized here, as WAV files)
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import "Shared/Sing/SGSingStage.h"

static int sg_failures;
#define CHECK(ok, ...) do { bool _ok = (ok); if (!_ok) sg_failures++; printf("%s ", _ok ? "  ok  " : "FAILED"); printf(__VA_ARGS__); printf("\n"); } while (0)

static const char *const kParts[SGStagePlaces] = {"voice", "drums", "bass", "other", "band"};
static const char *const kVenues[SGStageVenueCount] = {"off", "voice", "studio", "club", "hall", "open air"};

typedef struct { int frames; float *part[SGStageParts][2]; } Song;
typedef struct { int frames; float *left, *right; } Sound;

static Song makeSong(int frames) {
    Song song = {frames};
    for (int p = 0; p < SGStageParts; p++) for (int c = 0; c < 2; c++) song.part[p][c] = calloc(frames, sizeof(float));
    return song;
}

typedef void(malloc_logger_t)(uint32_t type, uintptr_t arg1, uintptr_t arg2, uintptr_t arg3, uintptr_t result, uint32_t skip);
extern malloc_logger_t *malloc_logger;
static unsigned sg_allocations;
static void countAllocation(uint32_t type, uintptr_t a, uintptr_t b, uintptr_t c, uintptr_t result, uint32_t skip) { sg_allocations++; }

static NSMutableArray<NSNumber *> *sg_spent;    // seconds in each Run, once made

// As the engine: the parts handed over, the song in, `slice` frames at a time; `script` before each with the seconds played.
static Sound run(SGSingStage *stage, Song song, double rate, int slice, void (^script)(double at)) {
    Sound out = {song.frames, calloc(song.frames, sizeof(float)), calloc(song.frames, sizeof(float))};
    float amount[kSGStageFrames];
    for (int i = 0; i < kSGStageFrames; i++) amount[i] = 1;
    malloc_logger = NULL;
    for (int at = 0; at < song.frames; at += slice) {
        int count = MIN(slice, song.frames - at);
        if (script) script(at / rate);
        for (int i = 0; i < count; i++) {
            for (int p = 0; p < SGStageParts; p++) out.left[at + i] += song.part[p][0][at + i], out.right[at + i] += song.part[p][1][at + i];
        }
        if (!SGSingStageActs(stage)) continue;
        for (int p = 0; p < SGStageParts; p++) for (int c = 0; c < 2; c++) memcpy(SGSingStageInput(stage, p, c), song.part[p][c] + at, count * sizeof(float));
        uint64_t began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        malloc_logger = countAllocation;
        SGSingStageRun(stage, rate, out.left + at, out.right + at, amount, count);
        malloc_logger = NULL;
        [sg_spent addObject:@((clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began) / 1e9)];
    }
    return out;
}

static double power(const float *x, int from, int to) {
    double sum = 0;
    for (int i = from; i < to; i++) sum += (double)x[i] * x[i];
    return sum / (to - from);
}
static double dB(double ratio) { return 10 * log10(ratio); }
static double both(Sound s, int from, int to) { return power(s.left, from, to) + power(s.right, from, to); }

static float noise(void) { return arc4random_uniform(1 << 24) / (float)(1 << 23) - 1; }

// Noise as music's spectrum has it, roughly: falling 6 dB an octave from 500 Hz.
static void fillNoise(float *x, int frames, float level, double rate) {
    float low = 0, c = 1 - expf(-2 * M_PI * 500 / rate);
    for (int i = 0; i < frames; i++) low += c * (noise() - low), x[i] = low * level * 4;
}

static void fillTone(Song song, int part, double hz, double level, double rate) {
    for (int i = 0; i < song.frames; i++) song.part[part][0][i] = song.part[part][1][i] = level * sin(2 * M_PI * hz * i / rate);
}

static double furthest(Sound a, Song b, int from, int to) {
    double most = 0;
    for (int i = from; i < to; i++) {
        float left = 0, right = 0;
        for (int p = 0; p < SGStageParts; p++) left += b.part[p][0][i], right += b.part[p][1][i];
        most = fmax(most, fmax(fabsf(a.left[i] - left), fabsf(a.right[i] - right)));
    }
    return most;
}

#pragma mark - the checks

static void checkPlaces(double rate) {
    int second = (int)rate;
    // Home: nothing to do. Every part's own place set again, Other's and the band's both.
    SGSingStage *stage = SGSingStageCreate();
    CHECK(!SGSingStageActs(stage), "%.0f Hz: made, the stage has nothing to do", rate);
    for (int p = 0; p < SGStagePlaces; p++) {
        SGSingStageSetPlace(stage, p, SGStageHome(p));
        CHECK(!SGSingStageActs(stage), "the %s at home (%.0f degrees, %.1f m): nothing to do", kParts[p], SGStageHome(p).degrees, SGStageHome(p).meters);
    }
    SGSingStageSetVenue(stage, SGStageVenueHall, 0);
    SGSingStageSetVenue(stage, SGStageVenueOff, 1);
    CHECK(!SGSingStageActs(stage), "a venue at no Room, and Room with no venue: nothing to do");
    SGSingStageFree(stage);

    // Out and home again: the song exactly, and nothing to do.
    Song song = makeSong(6 * second);
    for (int p = 0; p < SGStageParts; p++) for (int c = 0; c < 2; c++) fillNoise(song.part[p][c], song.frames, 0.05, rate);
    stage = SGSingStageCreate();
    Sound out = run(stage, song, rate, 512, ^(double at) {
        bool away = at >= 1 && at < 2;
        for (int p = 0; p < SGStageParts; p++) SGSingStageSetPlace(stage, p, away ? (SGStageSpot){p * 40 - 60, 1 + p} : SGStageHome(p));
        SGSingStageSetHead(stage, away ? 0.7 : 0);
        SGSingStageSetWidth(stage, away ? 1.5 : 1);
        SGSingStageSetVenue(stage, away ? SGStageVenueClub : SGStageVenueOff, 0.5);
    });
    CHECK(furthest(out, song, 0, second) == 0 && furthest(out, song, second * 5 / 4, second * 7 / 4) > 0.01 && furthest(out, song, 4 * second, 6 * second) == 0
          && !SGSingStageActs(stage), "out for a second and home again: the song to the bit before and after (%.2g apart at the end)", furthest(out, song, 4 * second, 6 * second));
    SGSingStageFree(stage);

    // Equal power: a part turned as far as it goes at its home's distance, its power that of the part at home. A wide
    // part's is that too, its sides given back to the middle.
    for (int p = 0; p < SGStageParts; p++) {
        for (int wide = 0; wide < 2; wide++) {
            Song one = makeSong(4 * second);
            fillNoise(one.part[p][0], one.frames, 0.1, rate);
            if (wide) fillNoise(one.part[p][1], one.frames, 0.1, rate);
            else memcpy(one.part[p][1], one.part[p][0], one.frames * sizeof(float));
            for (int side = -1; side < 2; side += 2) {
                stage = SGSingStageCreate();
                SGSingStageSetPlace(stage, p, (SGStageSpot){side * 90, SGStageHome(p).meters});
                Sound moved = run(stage, one, rate, 512, NULL);
                double is = both(moved, 2 * second, 4 * second), was = power(one.part[p][0], 2 * second, 4 * second) + power(one.part[p][1], 2 * second, 4 * second);
                double lean = dB(power(side > 0 ? moved.right : moved.left, 2 * second, 4 * second) / power(side > 0 ? moved.left : moved.right, 2 * second, 4 * second));
                CHECK(fabs(dB(is / was)) < 0.7 && lean > 3, "the %s%s at 90 degrees %s: %+.2f dB of its power at home, %.1f dB more in that ear", kParts[p], wide ? ", wide," : "",
                      side > 0 ? "right" : "left", dB(is / was), lean);
                SGSingStageFree(stage);
            }
        }
    }
    // Nearer and farther.
    for (int p = 0; p < SGStageParts; p++) {
        Song one = makeSong(2 * second);
        fillTone(one, p, 400, 0.2, rate);
        double gains[2];
        for (int far = 0; far < 2; far++) {
            stage = SGSingStageCreate();
            SGSingStageSetPlace(stage, p, (SGStageSpot){0, far ? SGStageFarthest : SGStageNearest});
            Sound moved = run(stage, one, rate, 512, NULL);
            gains[far] = dB(both(moved, second, 2 * second) / (2 * power(one.part[p][0], second, 2 * second)));
            SGSingStageFree(stage);
        }
        CHECK(fabs(gains[0] - (p == SGStageVoice ? 0 : 20 * log10(1.4))) < 0.1 && fabs(gains[1] + 10 * log10(6.5)) < 0.1, "the %s at 1 m %+.2f dB, at 6.5 m %+.2f dB", kParts[p], gains[0], gains[1]);
    }
    // The bass's lows stay in the middle and in the mono sum.
    Song low = makeSong(2 * second);
    fillTone(low, SGStageBass, 50, 0.3, rate);
    stage = SGSingStageCreate();
    SGSingStageSetPlace(stage, SGStageBass, (SGStageSpot){-90, 2.5});
    Sound moved = run(stage, low, rate, 512, NULL);
    double lean = dB(power(moved.left, second, 2 * second) / power(moved.right, second, 2 * second)), mono = 0;
    for (int i = second; i < 2 * second; i++) mono += pow(moved.left[i] + moved.right[i], 2) / second;
    mono = dB(mono / (4 * power(low.part[SGStageBass][0], second, 2 * second)));
    CHECK(lean < 1 && fabs(mono) < 0.5, "a 50 Hz bass at 90 degrees left: %.2f dB more on the left, its mono sum %+.2f dB", lean, mono);
    SGSingStageFree(stage);
}

// How much of a sound is not the sines it is made of: what is left after three sample steps' difference, against the sines' own.
static double roughness(Sound s, int from, int to) {
    double most = 0;
    for (int i = from; i < to; i++) most = fmax(most, fabs(s.left[i] - 3.0 * s.left[i - 1] + 3.0 * s.left[i - 2] - s.left[i - 3]));
    return most;
}

static void checkMoving(double rate) {
    int second = (int)rate;
    for (int p = 0; p < SGStageParts; p++) {
        Song one = makeSong(4 * second);
        fillTone(one, p, 400, 0.4, rate);
        SGSingStage *still = SGSingStageCreate(), *stage = SGSingStageCreate();
        SGSingStageSetPlace(still, p, (SGStageSpot){-90, 1});
        double steady = roughness(run(still, one, rate, 256, NULL), second, 2 * second);
        Sound out = run(stage, one, rate, 256, ^(double at) {
            // From one end to the other at once, four times a second, the venue with it: harder than any finger.
            if (at < 1) return;
            bool here = (int)(at * 4) % 2;
            SGSingStageSetPlace(stage, p, here ? (SGStageSpot){-90, 1} : (SGStageSpot){90, 6.5});
            SGSingStageSetHead(stage, here ? 1 : -1);
            SGSingStageSetVenue(stage, SGStageVenueStudio + (int)(at * 4) % 4, 1);
        });
        double worst = roughness(out, second / 2, 4 * second);
        CHECK(worst < steady * 8 && worst < 0.004, "%.0f Hz, the %s thrown about and the venue changed as it plays: no click (%.5f at worst, %.5f standing still)", rate, kParts[p], worst, steady);
        SGSingStageFree(stage), SGSingStageFree(still);
    }
}

static void checkLoud(double rate) {
    int second = (int)rate;
    Song song = makeSong(4 * second);
    for (int p = 0; p < SGStageParts; p++) fillTone(song, p, 90 * (p + 1) + 11 * p, 0.25, rate);
    SGSingStage *stage = SGSingStageCreate();
    for (int p = 0; p < SGStageParts; p++) SGSingStageSetPlace(stage, p, (SGStageSpot){90, 1});
    SGSingStageSetVenue(stage, SGStageVenueHall, 1);
    Sound out = run(stage, song, rate, 512, NULL);
    double most = 0;
    int cut = 0;
    for (int i = 0; i < song.frames; i++) {
        double x = fmax(fabsf(out.left[i]), fabsf(out.right[i]));
        most = fmax(most, x);
        cut += x == 1;
    }
    CHECK(most <= 1 && cut < song.frames / 1000, "%.0f Hz, four full parts stacked by one ear in the hall: %.3f at most, %d of %d samples held at 1", rate, most, cut, song.frames);
    // Past 1 without the limiter, or this shows nothing.
    float unlimited = 0;
    for (int p = 0; p < SGStageParts; p++) unlimited += 0.25 * 1.306 * (p ? 1.4 : 1);
    CHECK(unlimited > 1.2, "(they would reach %.2f)", unlimited);
    SGSingStageFree(stage);
}

static void checkVenues(double rate) {
    int second = (int)rate;
    static const double expected[SGStageVenueCount] = {0, 0.35, 0.35, 0.8, 1.9, 1.1};
    for (int v = 1; v < SGStageVenueCount; v++) {
        // A click in the voice: the tail's fall, by its energy left (Schroeder).
        Song click = makeSong(5 * second);
        click.part[SGStageVoice][0][second / 2] = click.part[SGStageVoice][1][second / 2] = 0.9;
        SGSingStage *stage = SGSingStageCreate();
        SGSingStageSetVenue(stage, v, 1);
        Sound out = run(stage, click, rate, 512, NULL);
        out.left[second / 2] -= 0.9, out.right[second / 2] -= 0.9;
        double *left = calloc(out.frames + 1, sizeof(double));
        for (int i = out.frames - 1; i >= second / 2; i--) left[i] = left[i + 1] + out.left[i] * out.left[i] + out.right[i] * out.right[i];
        double all = left[second / 2];
        int at5 = 0, at25 = 0;
        int from = second / 2 + (v == SGStageVenueOpenAir ? second * 3 / 10 : 0);
        for (int i = from; i < out.frames; i++) {
            if (!at5 && left[i] < left[from] * pow(10, -0.5)) at5 = i;
            if (!at25 && left[i] < left[from] * pow(10, -2.5)) at25 = i;
        }
        double seconds = 3 * (at25 - at5) / rate;
        SGSingStageFree(stage);

        // Its loudness against the song's at Room 100%, how alike the two ears' are, and that it ends.
        Song song = makeSong(9 * second);
        for (int p = 0; p < SGStageParts; p++) {
            fillNoise(song.part[p][0], 3 * second, 0.05, rate);
            memcpy(song.part[p][1], song.part[p][0], 3 * second * sizeof(float));
        }
        stage = SGSingStageCreate();
        SGSingStageSetVenue(stage, v, 1);
        Sound heard = run(stage, song, rate, 512, NULL);
        double wet = 0, dry = 0, ll = 0, rr = 0, lr = 0;
        for (int i = 2 * second; i < 3 * second; i++) {
            float x = 0;
            for (int p = 0; p < SGStageParts; p++) x += song.part[p][0][i];
            float l = heard.left[i] - x, r = heard.right[i] - x;
            wet += (l * l + r * r) / 2, dry += x * x, ll += l * l, rr += r * r, lr += l * r;
        }
        double level = dB(wet / dry), alike = lr / sqrt(ll * rr), balance = dB(ll / rr);
        double end = both(heard, 17 * second / 2, 9 * second);
        CHECK(all > 0 && seconds > expected[v] * 0.8 && seconds < expected[v] * 1.25, "%.0f Hz, the %s venue: falls 60 dB in %.2f s (meant: %.2f)", rate, kVenues[v], seconds, expected[v]);
        CHECK(level < -3 && level > (v == SGStageVenueVoice ? -20 : -12) && fabs(alike) < 0.6 && fabs(balance) < 1.5, "at Room 100%% it is %.1f dB of the song, its ears %.2f alike, %+.1f dB apart", level, alike, balance);
        SGSingStageSetVenue(stage, SGStageVenueOff, 1);
        CHECK(end == 0, "the song over, it falls silent (%.2g)", end);
        SGSingStageFree(stage);
        free(left);
    }
}

static void checkCost(double rate) {
    int second = (int)rate;
    Song song = makeSong(20 * second);
    for (int p = 0; p < SGStageParts; p++) for (int c = 0; c < 2; c++) fillNoise(song.part[p][c], song.frames, 0.05, rate);
    static const char *const what[] = {"one part moved", "all four moved, the head turning", "and the concert hall"};
    for (int k = 0; k < 3; k++) {
        SGSingStage *stage = SGSingStageCreate();
        SGSingStageSetPlace(stage, SGStageVoice, (SGStageSpot){40, 2});
        for (int p = 1; k && p < SGStageParts; p++) SGSingStageSetPlace(stage, p, (SGStageSpot){p * 40 - 80, 3});
        if (k == 2) SGSingStageSetVenue(stage, SGStageVenueHall, 0.5);
        sg_spent = [NSMutableArray array];
        run(stage, song, rate, 512, ^(double at) { if (k) SGSingStageSetHead(stage, sin(at)); });
        // The middle one: the others share the Mac.
        [sg_spent sortUsingSelector:@selector(compare:)];
        double took = sg_spent[sg_spent.count / 2].doubleValue;
        CHECK(took < 512 / rate / 20, "%.0f Hz, %s: %.1f us a buffer of 512, %.2f%% of its time", rate, what[k], took * 1e6, took * rate / 512 * 100);
        SGSingStageFree(stage);
    }
}

#pragma mark - examples to hear

// Eight seconds at 100 beats a minute: a sung vowel, a kit, a bass guitar and wide keys, all made here.
static Song makeBand(double rate, int bars) {
    double beat = 0.6;
    Song song = makeSong((int)(bars * 4 * beat * rate) + (int)(2.5 * rate));
    static const double roots[] = {110, 87.31, 65.41, 98}, tune[] = {440, 523.25, 493.88, 440, 349.23, 440, 523.25, 587.33, 659.26, 587.33, 523.25, 392, 440, 493.88, 587.33, 493.88};
    int playing = (int)(bars * 4 * beat * rate);
    double phase = 0, bassPhase = 0, f1[3] = {0}, f2[3] = {0}, f3[3] = {0};
    float hatLow = 0, snareLow = 0, bassLow = 0;
    for (int i = 0; i < playing; i++) {
        double t = i / rate, beats = t / beat;
        int b = (int)beats, bar = b / 4 % 4;
        double in = (beats - b) * beat, half = fmod(beats * 2, 1) * beat / 2;
        // The kit: kick on 1 and 3, snare on 2 and 4, hats on the halves.
        double kick = b % 2 == 0 ? sin(2 * M_PI * (48 * in + 9 * (1 - exp(-in * 28)))) * exp(-in * 9) : 0;
        float n = noise();
        snareLow += 0.35 * (n - snareLow), hatLow += 0.5 * (n - hatLow);
        double snare = b % 2 ? (snareLow * 0.9 + 0.5 * sin(2 * M_PI * 190 * in)) * exp(-in * 17) : 0;
        double hat = (n - hatLow) * exp(-half * 55) * 0.35;
        song.part[SGStageDrums][0][i] = 0.42 * kick + 0.33 * snare + 0.22 * hat;
        song.part[SGStageDrums][1][i] = 0.42 * kick + 0.33 * snare + 0.36 * hat;
        // The bass: a filtered saw, plucked on every half beat.
        double root = roots[bar] / 2 * (((int)(beats * 2)) % 4 == 3 ? 1.5 : 1);
        bassPhase = fmod(bassPhase + root / rate, 1);
        double bright = 1 - exp(-2 * M_PI * (180 + 900 * exp(-half * 14)) / rate);
        bassLow += bright * ((2 * bassPhase - 1) - bassLow);
        song.part[SGStageBass][0][i] = song.part[SGStageBass][1][i] = 0.34 * bassLow * fmin(1, half * 250) * exp(-half * 2.5);
        // The keys: a minor or major chord an octave up, its voices spread left and right.
        double third = bar == 0 ? 1.1892 : 1.2599, chord[4] = {2, 2 * third, 3, 4};
        for (int k = 0; k < 4; k++) {
            double x = 0.05 * (sin(2 * M_PI * roots[bar] * chord[k] * t) + 0.4 * sin(4 * M_PI * roots[bar] * chord[k] * 1.001 * t)) * exp(-in * 2.2) * fmin(1, in * 200);
            song.part[SGStageOther][0][i] += x * (k % 2 ? 0.35 : 1);
            song.part[SGStageOther][1][i] += x * (k % 2 ? 1 : 0.35);
        }
        // The voice: a pulse train through three formants, an "ah" with vibrato.
        double hz = tune[b % 16] / 2 * (1 + 0.012 * sin(2 * M_PI * 5.3 * t) * fmin(1, in * 5));
        phase = fmod(phase + hz / rate, 1);
        double pulse = exp(-phase * 9) - 0.11, voice = 0;
        double *states[] = {f1, f2, f3}, formants[] = {720, 1180, 2550}, widths[] = {90, 110, 160}, levels[] = {1, 0.6, 0.35};
        for (int f = 0; f < 3; f++) {
            double r = exp(-M_PI * widths[f] / rate), c = 2 * r * cos(2 * M_PI * formants[f] / rate), y = (1 - r) * pulse + c * states[f][0] - r * r * states[f][1];
            states[f][1] = states[f][0], states[f][0] = y;
            voice += levels[f] * y;
        }
        double shape = fmin(1, in * 25) * fmin(1, (beat - in) * 18) * ((b % 8) == 7 ? 0 : 1);
        song.part[SGStageVoice][0][i] = song.part[SGStageVoice][1][i] = 0.55 * voice * shape;
    }
    return song;
}

static void writeWAV(NSString *path, Sound sound, double rate) {
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:2];
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:sound.frames];
    buffer.frameLength = sound.frames;
    memcpy(buffer.floatChannelData[0], sound.left, sound.frames * sizeof(float));
    memcpy(buffer.floatChannelData[1], sound.right, sound.frames * sizeof(float));
    NSError *error;
    NSDictionary *settings = @{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(rate), AVNumberOfChannelsKey: @2, AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO};
    AVAudioFile *file = [[AVAudioFile alloc] initForWriting:[NSURL fileURLWithPath:path] settings:settings error:&error];
    CHECK([file writeFromBuffer:buffer error:&error], "%s", path.UTF8String);
}

static void writeExamples(NSString *dir) {
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    double rate = 44100;
    Song song = makeBand(rate, 4), longer = makeBand(rate, 8);
    void (^write)(NSString *, Song, void (^)(SGSingStage *, double)) = ^(NSString *name, Song from, void (^set)(SGSingStage *, double)) {
        SGSingStage *stage = SGSingStageCreate();
        writeWAV([dir stringByAppendingPathComponent:name], run(stage, from, rate, 512, ^(double at) { if (set) set(stage, at); }), rate);
        SGSingStageFree(stage);
    };
    write(@"1-as-recorded.wav", song, nil);
    write(@"2-spread-out.wav", song, ^(SGSingStage *stage, double at) {
        SGSingStageSetPlace(stage, SGStageDrums, (SGStageSpot){55, 4});
        SGSingStageSetPlace(stage, SGStageBass, (SGStageSpot){-60, 2.5});
        SGSingStageSetPlace(stage, SGStageOther, (SGStageSpot){-25, 5});
    });
    write(@"3-voice-walks-left-to-right.wav", longer, ^(SGSingStage *stage, double at) { SGSingStageSetPlace(stage, SGStageVoice, (SGStageSpot){-90 + 180 * fmin(1, at / 16), 1.5}); });
    write(@"4-drums-walk-from-near-to-far.wav", longer, ^(SGSingStage *stage, double at) { SGSingStageSetPlace(stage, SGStageDrums, (SGStageSpot){30, 1 + 5.5 * fmin(1, at / 16)}); });
    write(@"5-head-turns-left-and-back.wav", longer, ^(SGSingStage *stage, double at) { SGSingStageSetHead(stage, at > 3 && at < 12 ? M_PI_2 * sin(M_PI * (at - 3) / 9) : 0); });
    NSArray *names = @[@"6-venue-studio.wav", @"7-venue-club.wav", @"8-venue-concert-hall.wav", @"9-venue-open-air.wav"];
    for (int v = 0; v < 4; v++) write(names[v], song, ^(SGSingStage *stage, double at) { SGSingStageSetVenue(stage, SGStageVenueStudio + v, 0.5); });
    write(@"10-everything-at-once.wav", song, ^(SGSingStage *stage, double at) {
        SGSingStageSetPlace(stage, SGStageVoice, (SGStageSpot){10, 1.4});
        SGSingStageSetPlace(stage, SGStageDrums, (SGStageSpot){-15, 6});
        SGSingStageSetPlace(stage, SGStageBass, (SGStageSpot){-65, 3});
        SGSingStageSetPlace(stage, SGStageOther, (SGStageSpot){60, 3});
        SGSingStageSetVenue(stage, SGStageVenueHall, 0.6);
    });
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 3 && !strcmp(argv[1], "listen")) {
            writeExamples(@(argv[2]));
            return sg_failures ? 1 : 0;
        }
        for (int r = 0; r < 2; r++) {
            double rate = r ? 48000 : 44100;
            checkPlaces(rate);
            checkMoving(rate);
            checkLoud(rate);
            checkVenues(rate);
            checkCost(rate);
        }
#if __has_feature(thread_sanitizer)
        printf("  --   allocations not watched: ThreadSanitizer's malloc calls no logger\n");
#else
        unsigned counted = sg_allocations;
        // Volatile: the compiler knows malloc reads no variable of ours, and would drop the store around it.
        malloc_logger_t *volatile *logger = (malloc_logger_t *volatile *)&malloc_logger;
        *logger = countAllocation;
        void *volatile one = malloc(16);
        *logger = NULL;
        free(one);
        CHECK(counted == 0 && sg_allocations == 1, "nothing allocated in any of it (%u; one made to see it counted: %u)", counted, sg_allocations);
#endif
        printf("%s\n", sg_failures ? "FAILED" : "all passed");
        return sg_failures ? 1 : 0;
    }
}
