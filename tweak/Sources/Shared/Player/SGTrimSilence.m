#import <Accelerate/Accelerate.h>
#import <math.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>
#import "SGTrimSilence.h"

// Seconds. The start of a pause that always plays, the end of it that does, the crossfade between them, the most held
// ahead, and the least worth a cut.
static const double kHead = 0.2, kTail = 0.12, kFade = 0.02, kMost = 1, kLeast = 0.1;
// After Spotify had less than the extra sound asked for, and after it had less than what plays, nothing extra is
// pulled for this long.
static const double kRestAhead = 1, kRestStarved = 10;
// Levels are read in hops of this long, over the high pass, so hum and rumble do not hide a pause.
static const double kHop = 0.01, kHighPass = 120;
// A pause is within kOverFloor dB of the show's floor and kUnderSpeech dB under its speech. Under kSilent it is one
// whatever the floor, and over kLoudest none is.
static const float kOverFloor = 8, kUnderSpeech = 22, kSilent = -60, kLoudest = -36;
// The levels of the last half minute or so, a bin per dB from -100: half as much weight after kHalfLife. Nothing is cut
// before kLearn of them.
static const double kHalfLife = 15, kLearn = 3;
// A bed of music: levels in the pause spread over kSteady dB, or a tone kTone times over its neighbors.
static const float kSteady = 2, kTone = 8;

enum { kChannels = 2, kSlice = 4096, kScratch = 2 * kSlice, kRing = 1 << 17, kBins = 101, kLevels = 20, kFFTLog2 = 11, kFFT = 1 << kFFTLog2 };

typedef struct { double x1, x2, y1, y2; } Biquad;

struct SGTrimSilence {
    double rate;
    UInt32 channels, hop, fade;
    // Frames counted since the last reset: the next to write, to play and to read the level of.
    uint64_t wrote, plays, heard;
    float *ring[kChannels], *scratch[kChannels], *fadeIn, *fadeOut;
    double b0, b1, b2, a1, a2;
    Biquad pass[kChannels];
    float bins[kBins], keep;
    unsigned learned;
    // The pause so far: its first frame and hops, and whether it was found free of music.
    uint64_t pauseAt;
    unsigned quiet;
    bool clear;
    float levels[kLevels];
    unsigned level;
    // A cut to make once what plays reaches `from`, and the one being faded: what is left of it and where it left off.
    bool cutting;
    uint64_t from, to, old;
    UInt32 fading;
    double rest;                // frames
    FFTSetup fft;
    float *window, *real, *imaginary, *power;
    _Atomic bool on, reset;
    _Atomic float ratio;
    _Atomic uint64_t held, cut; // frames
    atomic_uint cuts, shortPulls;
};

SGTrimSilence *SGTrimSilenceCreate(double rate, UInt32 channels) {
    if (rate < 8000 || rate > 96000 || channels < 1 || channels > kChannels) return NULL;
    SGTrimSilence *t = calloc(1, sizeof *t);
    t->rate = rate;
    t->channels = channels;
    t->hop = (UInt32)(kHop * rate);
    t->fade = (UInt32)(kFade * rate);
    for (UInt32 c = 0; c < channels; c++) {
        t->ring[c] = calloc(kRing, sizeof(float));
        t->scratch[c] = calloc(kScratch, sizeof(float));
    }
    t->fadeIn = malloc(t->fade * sizeof(float));
    t->fadeOut = malloc(t->fade * sizeof(float));
    for (UInt32 i = 0; i < t->fade; i++) {
        t->fadeIn[i] = (float)sin((i + 0.5) / t->fade * M_PI_2);
        t->fadeOut[i] = (float)cos((i + 0.5) / t->fade * M_PI_2);
    }
    double w = 2 * M_PI * kHighPass / rate, alpha = sin(w) / M_SQRT2, a0 = 1 + alpha;
    t->b0 = t->b2 = (1 + cos(w)) / 2 / a0;
    t->b1 = -(1 + cos(w)) / a0;
    t->a1 = -2 * cos(w) / a0;
    t->a2 = (1 - alpha) / a0;
    t->keep = (float)exp2(-kHop / kHalfLife);
    t->fft = vDSP_create_fftsetup(kFFTLog2, kFFTRadix2);
    t->window = malloc(kFFT * sizeof(float));
    vDSP_hann_window(t->window, kFFT, vDSP_HANN_NORM);
    t->real = malloc(kFFT / 2 * sizeof(float));
    t->imaginary = malloc(kFFT / 2 * sizeof(float));
    t->power = malloc(kFFT / 2 * sizeof(float));
    atomic_store(&t->ratio, 1);
    return t;
}

void SGTrimSilenceFree(SGTrimSilence *t) {
    if (!t) return;
    for (UInt32 c = 0; c < t->channels; c++) {
        free(t->ring[c]);
        free(t->scratch[c]);
    }
    free(t->fadeIn);
    free(t->fadeOut);
    free(t->window);
    free(t->real);
    free(t->imaginary);
    free(t->power);
    vDSP_destroy_fftsetup(t->fft);
    free(t);
}

double SGTrimSilenceRate(const SGTrimSilence *t) { return t->rate; }
UInt32 SGTrimSilenceChannels(const SGTrimSilence *t) { return t->channels; }
void SGTrimSilenceSetOn(SGTrimSilence *t, bool on) { atomic_store(&t->on, on); }
bool SGTrimSilenceNeeded(const SGTrimSilence *t) { return atomic_load(&t->on) || atomic_load(&t->held); }
void SGTrimSilenceSetPullRatio(SGTrimSilence *t, double ratio) { atomic_store(&t->ratio, (float)fmax(1, fmin(ratio, 2))); }
double SGTrimSilenceHeld(const SGTrimSilence *t) { return atomic_load(&t->held) / t->rate; }
double SGTrimSilenceCut(const SGTrimSilence *t) { return atomic_load(&t->cut) / t->rate; }
unsigned SGTrimSilenceCuts(const SGTrimSilence *t) { return atomic_load(&t->cuts); }
unsigned SGTrimSilenceShortPulls(const SGTrimSilence *t) { return atomic_load(&t->shortPulls); }

void SGTrimSilenceReset(SGTrimSilence *t) {
    atomic_store(&t->held, 0);
    atomic_store(&t->reset, true);
}

#pragma mark - the render thread

// The level of the hop at `at`, in dB.
static float levelAt(SGTrimSilence *t, uint64_t at) {
    double sum = 0;
    for (UInt32 c = 0; c < t->channels; c++) {
        const float *ring = t->ring[c];
        Biquad s = t->pass[c];
        for (UInt32 i = 0; i < t->hop; i++) {
            double x = ring[(at + i) & (kRing - 1)];
            double y = t->b0 * x + t->b1 * s.x1 + t->b2 * s.x2 - t->a1 * s.y1 - t->a2 * s.y2;
            s = (Biquad){x, s.x1, y, s.y1};
            sum += y * y;
        }
        t->pass[c] = s;
    }
    return (float)(10 * log10(sum / (t->hop * t->channels) + 1e-12));
}

// Adds a level to the show's and answers what a pause is under now, -INFINITY before enough is heard.
static float threshold(SGTrimSilence *t, float level) {
    float total = 0;
    for (int b = 0; b < kBins; b++) total += t->bins[b] *= t->keep;
    t->bins[(int)fmaxf(0, fminf(level + 100, kBins - 1))] += 1;
    total += 1;
    if (++t->learned < kLearn / kHop) return -INFINITY;
    float under = 0, floor = 0, speech = 0;
    for (int b = 0; b < kBins; b++) {
        if (under < total * 0.05f) floor = b - 100;
        if (under < total * 0.9f) speech = b - 100;
        under += t->bins[b];
    }
    return fmaxf(kSilent, fminf(fminf(floor + kOverFloor, speech - kUnderSpeech), kLoudest));
}

// Whether the last kLevels hops, up to frame `end`, are room noise and not music.
static bool isClear(SGTrimSilence *t, uint64_t end) {
    float most, mean, square;
    vDSP_maxv(t->levels, 1, &most, kLevels);
    if (most < kSilent) return true;
    vDSP_meanv(t->levels, 1, &mean, kLevels);
    vDSP_measqv(t->levels, 1, &square, kLevels);
    if (square - mean * mean > kSteady * kSteady) return false;

    vDSP_vclr(t->power, 1, kFFT / 2);
    DSPSplitComplex split = {t->real, t->imaginary};
    for (uint64_t at = end - kLevels * t->hop; at + kFFT <= end; at += kFFT / 2) {
        for (UInt32 c = 0; c < t->channels; c++) {
            for (UInt32 i = 0; i < kFFT / 2; i++) {
                split.realp[i] = t->ring[c][(at + 2 * i) & (kRing - 1)] * t->window[2 * i];
                split.imagp[i] = t->ring[c][(at + 2 * i + 1) & (kRing - 1)] * t->window[2 * i + 1];
            }
            vDSP_fft_zrip(t->fft, &split, 1, kFFTLog2, kFFTDirection_Forward);
            vDSP_zvmags(&split, 1, split.realp, 1, kFFT / 2);
            vDSP_vadd(split.realp, 1, t->power, 1, t->power, 1, kFFT / 2);
        }
    }
    int first = (int)(200 * kFFT / t->rate), last = (int)MIN(5000 * kFFT / t->rate, kFFT / 2 - 11);
    for (int b = MAX(first, 11); b < last; b++) {
        float around = 0;
        for (int d = 4; d <= 10; d++) around += t->power[b - d] + t->power[b + d];
        if (t->power[b] > kTone * around / 14) return false;
    }
    return true;
}

static void planCut(SGTrimSilence *t, uint64_t to) {
    uint64_t from = MAX(t->plays, t->pauseAt + (uint64_t)(kHead * t->rate));
    if (t->cutting || t->fading || to < from + (uint64_t)(kLeast * t->rate)) return;
    t->cutting = true;
    t->from = from;
    t->to = to;
}

// Reads the levels of what was pulled since the last time.
static void readLevels(SGTrimSilence *t) {
    uint64_t tail = (uint64_t)(kTail * t->rate);
    for (; t->heard + t->hop <= t->wrote; t->heard += t->hop) {
        float level = levelAt(t, t->heard), under = threshold(t, level);
        t->levels[t->level++ % kLevels] = level;
        if (level >= under) {
            if (t->clear) planCut(t, t->heard - tail);
            t->quiet = 0;
            t->clear = false;
            continue;
        }
        if (!t->quiet++) t->pauseAt = t->heard;
        if (t->quiet < kLevels) continue;
        uint64_t end = t->heard + t->hop;
        if (!t->clear && t->quiet % 5 == 0) t->clear = isClear(t, end);
        // A long pause goes in steps of what is held.
        if (t->clear && end - t->plays >= (uint64_t)(kMost * t->rate) && (t->clear = isClear(t, end))) planCut(t, end - tail);
    }
}

// `frames` of the source into the ring; answers how many came.
static UInt32 pull(SGTrimSilence *t, UInt32 frames, SGTrimSource source, void *context, OSStatus *status) {
    struct { AudioBufferList list; AudioBuffer more; } into;
    into.list.mNumberBuffers = t->channels;
    for (UInt32 c = 0; c < t->channels; c++) into.list.mBuffers[c] = (AudioBuffer){1, frames * sizeof(float), t->scratch[c]};
    UInt32 got = frames;
    *status = source(context, frames, &into.list, &got);
    if (*status != noErr) got = 0;
    for (UInt32 c = 0; c < t->channels; c++) {
        UInt32 at = t->wrote & (kRing - 1), first = MIN(got, kRing - at);
        memcpy(t->ring[c] + at, t->scratch[c], first * sizeof(float));
        memcpy(t->ring[c], t->scratch[c] + first, (got - first) * sizeof(float));
    }
    t->wrote += got;
    return got;
}

// At most kSlice frames into `out`; answers how many are sound.
static UInt32 step(SGTrimSilence *t, UInt32 frames, float *const *out, SGTrimSource source, void *context, OSStatus *status) {
    uint64_t held = t->wrote - t->plays;
    UInt32 base = frames, extra = 0;
    if (!atomic_load(&t->on)) {
        base = held < frames ? frames - (UInt32)held : 0;
        t->cutting = false;
    } else if (t->rest > 0) {
        t->rest -= frames;
    } else if (t->clear && !t->cutting && held < (uint64_t)(kMost * t->rate)) {
        extra = (UInt32)(frames * (atomic_load(&t->ratio) - 1));
    }
    if (base + extra) {
        // The extra is asked for by itself: an error there does not cost the sound that plays now.
        OSStatus ahead = noErr;
        UInt32 got = base ? pull(t, base, source, context, status) : 0;
        if (got == base && extra) got += pull(t, extra, source, context, &ahead);
        if (got < base + extra) {
            atomic_fetch_add(&t->shortPulls, 1);
            t->rest = (got < base ? kRestStarved : kRestAhead) * t->rate;
        }
        if (atomic_load(&t->on)) readLevels(t);
    }

    UInt32 done = 0;
    while (done < frames && t->plays < t->wrote) {
        if (t->cutting && t->plays == t->from) {
            t->cutting = false;
            t->old = t->plays;
            t->plays = t->to;
            t->fading = t->fade;
            atomic_fetch_add(&t->cut, t->to - t->from);
            atomic_fetch_add(&t->cuts, 1);
        }
        UInt32 at = t->plays & (kRing - 1);
        UInt32 count = (UInt32)MIN(MIN(frames - done, t->wrote - t->plays), kRing - at);
        if (t->cutting) count = (UInt32)MIN(count, t->from - t->plays);
        if (t->fading) {
            count = MIN(count, t->fading);
            UInt32 i0 = t->fade - t->fading;
            for (UInt32 c = 0; c < t->channels; c++) {
                for (UInt32 i = 0; i < count; i++) {
                    out[c][done + i] = t->ring[c][(t->old + i) & (kRing - 1)] * t->fadeOut[i0 + i] + t->ring[c][at + i] * t->fadeIn[i0 + i];
                }
            }
            t->old += count;
            t->fading -= count;
        } else {
            for (UInt32 c = 0; c < t->channels; c++) memcpy(out[c] + done, t->ring[c] + at, count * sizeof(float));
        }
        t->plays += count;
        done += count;
    }
    for (UInt32 c = 0; c < t->channels; c++) memset(out[c] + done, 0, (frames - done) * sizeof(float));
    return done;
}

OSStatus SGTrimSilencePull(SGTrimSilence *t, UInt32 frames, AudioBufferList *data, UInt32 *sounding, SGTrimSource source, void *context) {
    bool fits = data->mNumberBuffers == t->channels;
    for (UInt32 c = 0; fits && c < t->channels; c++) fits = data->mBuffers[c].mData && data->mBuffers[c].mDataByteSize >= frames * sizeof(float);
    if (!fits) return source(context, frames, data, sounding);

    if (atomic_exchange(&t->reset, false)) {
        t->wrote = t->plays = t->heard = 0;
        t->quiet = t->learned = t->fading = 0;
        t->clear = t->cutting = false;
        t->rest = 0;
        memset(t->bins, 0, sizeof t->bins);
        memset(t->pass, 0, sizeof t->pass);
    }
    UInt32 done = 0;
    OSStatus status = noErr;
    for (UInt32 at = 0; at < frames; at += kSlice) {
        UInt32 count = MIN(kSlice, frames - at);
        if (done < at) {        // out of sound in the slice before
            for (UInt32 c = 0; c < t->channels; c++) memset((float *)data->mBuffers[c].mData + at, 0, count * sizeof(float));
            continue;
        }
        float *out[kChannels];
        for (UInt32 c = 0; c < t->channels; c++) out[c] = (float *)data->mBuffers[c].mData + at;
        done += step(t, count, out, source, context, &status);
    }
    atomic_store(&t->held, t->wrote - t->plays);
    if (sounding) *sounding = done;
    return done ? noErr : status;
}
