#import <Accelerate/Accelerate.h>
#import "SGSingMasks.h"

enum {
    kFFT = 4096, kHalf = kFFT / 2, kHop = kSGSingMaskHop, kBands = kSGSingMaskBands,
    kWindow = kSGSingWindowFrames,
    kBlock = kHop / 2,                     // of a print
    kRanges = kSGSingPrintBytes / 2,
    kSlot = 256,                           // the window's samples are given to a place this many at a time
    kSlots = (kWindow + kSlot - 1) / kSlot,
    kSeam = 2 * kHop / kSlot + 2,
    kGroup = 4,                            // frames compared with their prints together, 93 ms
    kProbe = 80,                           // blocks a place is found by, 0.93 s
    kMostKept = kWindow / kHop + 2,
    kLow = 64,                             // the low range is a mean of this many samples
    kRamp = 256,                           // from one song's parts to the next one's
    kParts = kSGSingMostStems,
};
static const double kBandGrowth = 0.005;   // a band is this much of its frequency wide, one bin at least
static const float kSteps = 8;             // of a byte's halves to 1
// Under the loudest of the window by this much a band is left out: nobody hears it, and it would take room.
static const float kFloor = 1e-6f;
// A print is in steps of 0.375 dB from -90.
static const float kPrintStep = 0.375f, kPrintLeast = -90;
// Below this two sounds are the same silence.
static const float kQuiet = -72;
// The mean difference to a print in dB: the same recording gives 0.1, and 0.3 at the lowest quality; another song at
// least 1.4 at its best match. A tenth of a second of the same recording reaches 0.7, of another song's best match 2.
static const float kFound = 0.4f, kSame = 0.9f;
static const double kSearch = 3;           // seconds around where Spotify says the song is
static const float kEven = 0.5f;           // sound that changes less than this, in dB, is alike everywhere

typedef struct {
    unsigned serial;
    bool used, holds;                      // `holds`: the last window at this place sounded like its prints, or is being kept
    int segment;
    int64_t offset;                        // a sample's place in the stretch, less its place on the engine's clock
} Lock;

struct SGSingMasks {
    vDSP_DFT_Setup forward, inverse;
    int edges[kBands + 1];
    float shape[kFFT], frame[kFFT], real[kHalf], imag[kHalf], outReal[kHalf], outImag[kHalf];
    int length;                            // of the window last heard
    double *sums[kRanges];                 // running sums of the window's three ranges squared
    Lock locks[kSGSingMostPlaces];
    unsigned nextLock;
    float *parts[kParts][2], *sum[kParts][2], *weight;   // `sum` and `weight` with half a frame on each side
    // The window being kept.
    struct { SGSingPlace place; int lock, first, count, start; } runs[kSGSingMostPlaces];   // `start` in the arrays below
    int runCount, frames, keptParts;
    int64_t at;
    int positions[kMostKept];              // each frame's middle, in samples of the window
    float *spectra;                        // the song's, both channels of each frame
    float *power;                          // of each band
    float loudest;
    uint8_t *prints, *masks;
};

SGSingMasks *SGSingMasksCreate(void) {
    SGSingMasks *m = calloc(1, sizeof *m);
    if (!m) return NULL;
    m->forward = vDSP_DFT_zrop_CreateSetup(NULL, kFFT, vDSP_DFT_FORWARD);
    m->inverse = vDSP_DFT_zrop_CreateSetup(m->forward, kFFT, vDSP_DFT_INVERSE);
    bool made = m->forward && m->inverse;
    for (int r = 0; r < kRanges; r++) made &= (m->sums[r] = calloc(kWindow + 1, sizeof(double))) != NULL;
    for (int p = 0; p < kParts; p++) {
        for (int c = 0; c < 2; c++) {
            made &= (m->parts[p][c] = calloc(kWindow, sizeof(float))) != NULL;
            made &= (m->sum[p][c] = calloc(kWindow + 2 * kFFT, sizeof(float))) != NULL;
        }
    }
    made &= (m->weight = calloc(kWindow + 2 * kFFT, sizeof(float))) != NULL;
    made &= (m->spectra = calloc((size_t)kMostKept * 2 * kFFT, sizeof(float))) != NULL;
    made &= (m->power = calloc((size_t)kMostKept * kBands * 2, sizeof(float))) != NULL;
    made &= (m->prints = calloc(kMostKept, kSGSingPrintBytes)) != NULL;
    made &= (m->masks = calloc(kMostKept, (size_t)kParts * kBands * 2)) != NULL;
    // The square root of a Hann window, on the way in and on the way out.
    for (int n = 0; n < kFFT; n++) m->shape[n] = sinf((float)M_PI * (n + 0.5f) / kFFT);
    int band = 0;
    while (band < kBands && m->edges[band] <= kHalf) {
        double edge = m->edges[band];
        m->edges[++band] = MIN(kHalf + 1, (int)ceil(edge + fmax(1, kBandGrowth * edge)));
    }
    if (!made || band != kBands || m->edges[kBands] != kHalf + 1) {
        SGSingMasksDestroy(m);
        return NULL;
    }
    return m;
}

void SGSingMasksDestroy(SGSingMasks *m) {
    if (!m) return;
    if (m->inverse) vDSP_DFT_DestroySetup(m->inverse);
    if (m->forward) vDSP_DFT_DestroySetup(m->forward);
    for (int r = 0; r < kRanges; r++) free(m->sums[r]);
    for (int p = 0; p < kParts; p++) {
        for (int c = 0; c < 2; c++) free(m->parts[p][c]), free(m->sum[p][c]);
    }
    for (int r = 0; r < kSGSingMostPlaces; r++) m->runs[r].place.song = nil;
    free(m->weight);
    free(m->spectra);
    free(m->power);
    free(m->prints);
    free(m->masks);
    free(m);
}

void SGSingMasksReset(SGSingMasks *m) {
    memset(m->locks, 0, sizeof m->locks);
}

const float *SGSingMasksPart(SGSingMasks *m, int part, int channel) {
    return m->parts[part][channel];
}

#pragma mark - the spectrum

// The frame around `middle` of a window's channel into m->outReal and outImag, twice the DFT, the last bin's real part in
// outImag[0]. Outside the window it is silent.
static void analyze(SGSingMasks *m, const float *samples, int length, int middle) {
    int start = middle - kHalf, from = MAX(0, -start), to = MIN(kFFT, length - start);
    memset(m->frame, 0, sizeof m->frame);
    if (to > from) vDSP_vmul(samples + start + from, 1, m->shape + from, 1, m->frame + from, 1, to - from);
    DSPSplitComplex split = {m->real, m->imag};
    vDSP_ctoz((const DSPComplex *)m->frame, 2, &split, 1, kHalf);
    vDSP_DFT_Execute(m->forward, m->real, m->imag, m->outReal, m->outImag);
}

#pragma mark - the print

static void hear(SGSingMasks *m, const float *left, const float *right, int length) {
    const float *const sides[2] = {left, right};
    double low[2] = {0}, total[kRanges] = {0};
    for (int i = 0; i < length; i++) {
        double power[kRanges] = {0};
        for (int c = 0; c < 2; c++) {
            double x = sides[c][i], high = i ? x - sides[c][i - 1] : 0;
            low[c] += x - (i >= kLow ? sides[c][i - kLow] : 0);
            power[0] += x * x;
            power[1] += high * high;
            power[2] += low[c] * low[c] / (kLow * kLow);
        }
        for (int r = 0; r < kRanges; r++) m->sums[r][i + 1] = total[r] += power[r];
    }
}

// The loudness of a range from `at`, a block long, in dB.
static float loudness(const SGSingMasks *m, int range, int at) {
    double power = (m->sums[range][at + kBlock] - m->sums[range][at]) / (2 * kBlock);
    return (float)(10 * log10(fmax(power, 0) + 1e-9));
}

static float printed(uint8_t byte) {
    return kPrintLeast + kPrintStep * byte;
}

static int ascending(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return x < y ? -1 : x > y;
}

// The mean distance of `count` differences from their median: a song played louder or softer is the same song.
static float spread(float *values, int count, float *middle) {
    qsort(values, count, sizeof *values, ascending);
    float median = values[count / 2], sum = 0;
    for (int i = 0; i < count; i++) sum += fabsf(values[i] - median);
    if (middle) *middle = median;
    return sum / count;
}

// How far the probe at `probe` of the window is from the prints of a stretch with its first sample at `place` there.
static float distance(const SGSingMasks *m, const uint8_t *prints, int blocks, int probe, int64_t place) {
    int64_t block = (place + kBlock - 1) / kBlock;
    int from = probe + (int)(block * kBlock - place);
    if (place < 0 || block + kProbe - 1 > blocks) return INFINITY;
    float values[kProbe * kRanges];
    int n = 0;
    for (int b = 0; b < kProbe - 1; b++) {
        const uint8_t *print = prints + (block + b) * kRanges;
        if (print[0] == kSGSingNoPrint) return INFINITY;
        for (int r = 0; r < kRanges; r++) values[n++] = fmaxf(printed(print[r]), kQuiet) - fmaxf(loudness(m, r, from + b * kBlock), kQuiet);
    }
    return spread(values, n, NULL);
}

typedef struct { float score; int64_t place; } Match;

// The best place of the probe in a stretch around `expected`, which decides between places that sound the same.
static Match search(const SGSingMasks *m, const uint8_t *prints, int blocks, int probe, int64_t expected) {
    enum { kKept = 5 };
    Match best[kKept];
    for (int i = 0; i < kKept; i++) best[i] = (Match){INFINITY, 0};
    float live[kProbe][kRanges];
    for (int b = 0; b < kProbe; b++) for (int r = 0; r < kRanges; r++) live[b][r] = fmaxf(loudness(m, r, probe + b * kBlock), kQuiet);
    int64_t reach = (int64_t)(kSearch * kSGSingRate);
    int first = (int)MAX(0, (expected - reach) / kBlock), last = (int)MIN(blocks - kProbe, (expected + reach) / kBlock);
    for (int at = first; at <= last; at++) {
        const uint8_t *print = prints + (size_t)at * kRanges;
        float mean = 0, sum = 0, d[kProbe * kRanges];
        bool whole = true;
        for (int b = 0; b < kProbe && whole; b++) {
            whole = print[b * kRanges] != kSGSingNoPrint;
            for (int r = 0; r < kRanges; r++) mean += d[b * kRanges + r] = fmaxf(printed(print[b * kRanges + r]), kQuiet) - live[b][r];
        }
        if (!whole) continue;
        mean /= kProbe * kRanges;
        for (int i = 0; i < kProbe * kRanges; i++) sum += fabsf(d[i] - mean);
        Match match = {sum / (kProbe * kRanges), (int64_t)at * kBlock};
        // One of each few neighbors, best first.
        int slot = 0;
        while (slot < kKept - 1 && llabs(best[slot].place - match.place) > 2 * kBlock) slot++;
        if (match.score >= best[slot].score) continue;
        best[slot] = match;
        for (; slot && best[slot].score < best[slot - 1].score; slot--) {
            Match swap = best[slot];
            best[slot] = best[slot - 1];
            best[slot - 1] = swap;
        }
    }
    Match found = {INFINITY, 0};
    for (int i = 0; i < kKept && isfinite(best[i].score); i++) {
        Match match = {INFINITY, best[i].place};
        for (int step = 32, around = kBlock; step; around = 4 * step, step = step == 32 ? 8 : step == 8 ? 2 : step == 2 ? 1 : 0) {
            int64_t middle = match.place;
            for (int64_t place = middle - around; place <= middle + around; place += step) {
                float score = distance(m, prints, blocks, probe, place);
                if (score < match.score) match = (Match){score, place};
            }
        }
        // As good as the other within what a print can tell: the nearer one.
        bool better = match.score < found.score - 0.05f || (match.score < found.score + 0.05f && llabs(match.place - expected) < llabs(found.place - expected));
        if (better) found = match;
    }
    return found;
}

// Whether there is anything to tell a place by in the probe: sound for most of it, that changes.
static bool telling(const SGSingMasks *m, int probe) {
    float values[kProbe];
    int loud = 0;
    for (int b = 0; b < kProbe; b++) loud += (values[b] = loudness(m, 0, probe + b * kBlock)) > -60;
    return loud > kProbe * 6 / 10 && spread(values, kProbe, NULL) > kEven;
}

static Lock *lockOf(SGSingMasks *m, unsigned serial, bool make) {
    for (int i = 0; i < kSGSingMostPlaces; i++) if (m->locks[i].used && m->locks[i].serial == serial) return &m->locks[i];
    if (!make) return NULL;
    Lock *lock = &m->locks[m->nextLock++ % kSGSingMostPlaces];
    *lock = (Lock){.serial = serial, .used = true};
    return lock;
}

// Finds the window in what is kept of `place`, leaving out the stretch `but` (-1 for none).
static bool find(const SGSingMasks *m, int length, int64_t at, const SGSingPlace *place, int but, Lock *lock) {
    int span = kProbe * kBlock, probes[3] = {0, (length - span) / 2, length - span};
    for (int i = 0; i < 3; i++) {
        double seconds = place->seconds + (double)probes[i] / kSGSingRate;
        if (seconds < -kSearch || !telling(m, probes[i])) continue;
        Match best = {INFINITY, 0};
        int segment = -1;
        for (int s = 0; s < place->song.segmentCount; s++) {
            if (s == but) continue;
            int64_t expected = (int64_t)((seconds - [place->song startOf:s]) * kSGSingRate);
            Match match = search(m, [place->song printsOf:s], [place->song framesOf:s] * 2, probes[i], expected);
            if (match.score < best.score) best = match, segment = s;
        }
        if (best.score > kFound) continue;
        *lock = (Lock){place->serial, true, true, segment, best.place - (at + probes[i])};
        return true;
    }
    return false;
}

#pragma mark - taking

enum { kNobody = -1, kSilence = -2 };

// Gives the window's slots that sound like the prints at a lock to `owner`. How many frames were there to compare, and how many held.
static void compare(const SGSingMasks *m, int length, int64_t at, SGSingSong *song, const Lock *lock, int owner, int8_t *owners, int *there, int *held) {
    int64_t place = at + lock->offset;
    const uint8_t *prints = [song printsOf:lock->segment];
    int first = (int)((place + kHop - 1) / kHop), count = 0;
    if (place < 0) first = 0;
    float all[kMostKept * kSGSingPrintBytes];
    int frames[kMostKept];
    for (int k = first; (k + 1) * (int64_t)kHop <= place + length && count < kMostKept; k++) if ([song has:k of:lock->segment]) frames[count++] = k;
    *there = count;
    *held = 0;
    if (!count) return;
    float (*d)[kSGSingPrintBytes] = (float (*)[kSGSingPrintBytes])all, sorted[kMostKept * kSGSingPrintBytes], gain;
    for (int i = 0; i < count; i++) {
        int from = (int)(frames[i] * (int64_t)kHop - place);
        for (int b = 0; b < kSGSingPrintBytes; b++) {
            d[i][b] = fmaxf(printed(prints[(size_t)frames[i] * kSGSingPrintBytes + b]), kQuiet) - fmaxf(loudness(m, b % kRanges, from + b / kRanges * kBlock), kQuiet);
        }
    }
    memcpy(sorted, all, count * sizeof *d);
    spread(sorted, count * kSGSingPrintBytes, &gain);
    for (int i = 0; i < count;) {
        int n = 1;
        while (i + n < count && n < kGroup && frames[i + n] == frames[i] + n) n++;
        float sum = 0;
        for (int j = i; j < i + n; j++) for (int b = 0; b < kSGSingPrintBytes; b++) sum += fabsf(d[j][b] - gain);
        if (sum / (n * kSGSingPrintBytes) <= kSame) {
            *held += n;
            // A frame speaks for the samples around its middle, up to where its print ends.
            int from = (int)(frames[i] * (int64_t)kHop - place) - kHop / 2, to = from + kHop / 2 + n * kHop;
            for (int s = MAX(0, (from + kSlot - 1) / kSlot); s < kSlots && s * kSlot + kSlot <= to; s++) if (owners[s] == kNobody) owners[s] = (int8_t)owner;
        }
        i += n;
    }
}

// The parts at one place into the slots it owns.
static void apply(SGSingMasks *m, const float *const sides[2], int length, int64_t at, SGSingSong *song, const Lock *lock, int owner, const int8_t *owners) {
    int from = 0, to = kSlots;
    while (from < to && owners[from] != owner) from++;
    while (to > from && owners[to - 1] != owner) to--;
    if (from == to) return;
    int64_t place = at + lock->offset;
    int parts = song.stems;
    for (int p = 0; p < parts; p++) for (int c = 0; c < 2; c++) memset(m->sum[p][c], 0, (kWindow + 2 * kFFT) * sizeof(float));
    memset(m->weight, 0, (kWindow + 2 * kFFT) * sizeof(float));
    static const float scale = 1.0f / (2 * kFFT);
    int64_t first = (place + from * kSlot - kHalf + kHop - 1) / kHop, last = (place + to * kSlot + kHalf) / kHop;
    float bandReal[kBands], bandImag[kBands], inReal[kHalf], inImag[kHalf];
    for (int64_t k = MAX(0, first); k <= last; k++) {
        const uint8_t *bytes = [song masksOf:lock->segment frame:(int)k];
        if (!bytes) continue;
        int middle = (int)(k * kHop - place), start = middle - kHalf + kFFT;
        if (start < 0 || start + kFFT > kWindow + 2 * kFFT) continue;
        for (int c = 0; c < 2; c++) {
            analyze(m, sides[c], length, middle);
            memcpy(inReal, m->outReal, sizeof inReal);
            memcpy(inImag, m->outImag, sizeof inImag);
            for (int p = 0; p < parts; p++) {
                const uint8_t *part = bytes + (size_t)p * kBands * 2;
                for (int b = 0; b < kBands; b++) {
                    uint8_t byte = part[b * 2 + c];
                    bandReal[b] = ((byte & 15) - 4) / kSteps;
                    bandImag[b] = ((byte >> 4) - 8) / kSteps;
                }
                for (int b = 0; b < kBands; b++) {
                    for (int bin = MAX(1, m->edges[b]); bin < MIN(kHalf, m->edges[b + 1]); bin++) {
                        m->real[bin] = inReal[bin] * bandReal[b] - inImag[bin] * bandImag[b];
                        m->imag[bin] = inReal[bin] * bandImag[b] + inImag[bin] * bandReal[b];
                    }
                }
                m->real[0] = inReal[0] * bandReal[0];
                m->imag[0] = inImag[0] * bandReal[kBands - 1];
                vDSP_DFT_Execute(m->inverse, m->real, m->imag, m->outReal, m->outImag);
                DSPSplitComplex split = {m->outReal, m->outImag};
                vDSP_ztoc(&split, 1, (DSPComplex *)m->frame, 2, kHalf);
                vDSP_vmul(m->frame, 1, m->shape, 1, m->frame, 1, kFFT);
                vDSP_vsma(m->frame, 1, &scale, m->sum[p][c] + start, 1, m->sum[p][c] + start, 1, kFFT);
            }
        }
        for (int n = 0; n < kFFT; n++) m->weight[start + n] += m->shape[n] * m->shape[n];
    }
    int since = kRamp;
    for (int s = from; s < to; s++) {
        if (owners[s] != owner) {
            since = 0;
            continue;
        }
        // Not at the window's start, where the engine fades it in over the last one.
        if (s == from && s) since = 0;
        for (int i = s * kSlot; i < MIN(kWindow, (s + 1) * kSlot); i++, since++) {
            float weight = m->weight[i + kFFT], fade = since < kRamp ? (float)since / kRamp : 1;
            for (int p = 0; p < parts && weight > 1e-3f; p++) for (int c = 0; c < 2; c++) m->parts[p][c][i] = m->sum[p][c][i + kFFT] / weight * fade;
        }
    }
}

// The slots from the window's start that are given, 0 when it is not from its first moment on.
static int coveredFrom(const int8_t *owners) {
    int covered = 0;
    // A few hundredths of a second missing at the very start are the song's, not worth a window of the model.
    while (covered < 8 && owners[covered] == kNobody) covered++;
    if (covered == 8) return 0;
    while (covered < kSlots && owners[covered] != kNobody) covered++;
    return covered;
}

int SGSingMasksHeard(const SGSingMasks *m) {
    int span = kProbe * kBlock, probes[3] = {0, (m->length - span) / 2, m->length - span};
    if (m->length < span) return kSGSingHeardLittle;
    for (int i = 0; i < 3; i++) if (telling(m, probes[i])) return kSGSingHeardPlace;
    for (int b = 0; (b + 1) * kBlock <= m->length; b++) if (loudness(m, 0, b * kBlock) > kQuiet - 3) return kSGSingHeardLittle;
    return kSGSingHeardNothing;
}

int SGSingMasksTake(SGSingMasks *m, const float *left, const float *right, int length, int64_t at, const SGSingPlace *places, int count) {
    const float *const sides[2] = {left, right};
    for (int p = 0; p < kParts; p++) for (int c = 0; c < 2; c++) memset(m->parts[p][c], 0, kWindow * sizeof(float));
    m->length = length;
    if (length < kProbe * kBlock) return 0;
    hear(m, left, right, length);
    int8_t owners[kSlots];
    double quiet = kSlot * 2 * pow(10, (kQuiet - 3) / 10);
    for (int s = 0; s < kSlots; s++) {
        bool in = s * kSlot + kSlot <= length;
        owners[s] = in && m->sums[0][(s + 1) * kSlot] - m->sums[0][s * kSlot] < quiet ? kSilence : kNobody;
    }
    // What the window's slots are given from: for each song the stretch it was in, and another it may be in.
    struct { int place; Lock lock; } uses[2 * kSGSingMostPlaces];
    int used = 0;
    for (int i = 0; i < count; i++) {
        SGSingSong *song = places[i].song;
        // Over before the window, or not begun in it.
        if (!song.segmentCount || places[i].seconds + (double)length / kSGSingRate < -kSearch) continue;
        if (i + 1 < count && places[i + 1].seconds > kSearch) continue;
        Lock *lock = lockOf(m, places[i].serial, false), other;
        int there = 0, held = 0, but = -1;
        if (lock && lock->holds) {
            but = lock->segment;
            compare(m, length, at, song, lock, used, owners, &there, &held);
            if (held) {
                uses[used].place = i;
                uses[used++].lock = *lock;
                if (coveredFrom(owners) * kSlot + kHop + 2 * kSlot > length) continue;
            } else if (there) {
                // It does not sound like this any more.
                lock->holds = false;
                but = -1;
            }
        }
        // The stretch ends or is not known: another may be there, even where the sound carries on from this one.
        if (!find(m, length, at, &places[i], but, &other)) continue;
        compare(m, length, at, song, &other, used, owners, &there, &held);
        if (!held) continue;
        uses[used].place = i;
        uses[used++].lock = other;
    }
    // Between two stretches the prints leave up to two frames out; the frames beside them reach over that.
    for (int s = 1, last = -1; s < kSlots; s++) {
        if (owners[s] == kNobody) continue;
        if (last >= 0 && s - last > 1 && s - last - 1 <= kSeam) memset(owners + last + 1, owners[last], s - last - 1);
        last = s;
    }
    int covered = coveredFrom(owners);
    if (!covered || !used) return 0;
    for (int s = covered; s < kSlots; s++) owners[s] = kNobody;
    for (int u = 0; u < used; u++) {
        bool owns = false;
        for (int s = 0; s < covered && !owns; s++) owns = owners[s] == u;
        if (!owns) continue;
        // The song carries on in the last stretch that plays, and what is new of it is added there.
        *lockOf(m, places[uses[u].place].serial, true) = uses[u].lock;
        apply(m, sides, length, at, places[uses[u].place].song, &uses[u].lock, u, owners);
    }
    return MIN(length, covered * kSlot);
}

#pragma mark - keeping

// The song's spectrum at each frame kept, and its power in each band.
static void readSong(SGSingMasks *m, const float *const sides[2]) {
    m->loudest = 0;
    for (int f = 0; f < m->frames; f++) {
        for (int c = 0; c < 2; c++) {
            analyze(m, sides[c], kWindow, m->positions[f]);
            float *real = m->spectra + (size_t)(f * 2 + c) * kFFT, *imag = real + kHalf;
            memcpy(real, m->outReal, kHalf * sizeof(float));
            memcpy(imag, m->outImag, kHalf * sizeof(float));
            for (int b = 0; b < kBands; b++) {
                float power = 0;
                for (int bin = MAX(1, m->edges[b]); bin < MIN(kHalf, m->edges[b + 1]); bin++) power += real[bin] * real[bin] + imag[bin] * imag[bin];
                if (!b) power += real[0] * real[0];
                if (b == kBands - 1) power += imag[0] * imag[0];
                m->power[(size_t)(f * kBands + b) * 2 + c] = power;
                m->loudest = fmaxf(m->loudest, power);
            }
        }
    }
}

void SGSingMasksBegin(SGSingMasks *m, const float *left, const float *right, int64_t at, int from, int to, const SGSingPlace *places, int count, int parts, bool open) {
    const float *const sides[2] = {left, right};
    m->runCount = m->frames = 0;
    m->keptParts = parts;
    m->at = at;
    hear(m, left, right, kWindow);
    for (int i = 0; i < count; i++) {
        // A song has the sound from half a second before Spotify says it begins, as that is not exact.
        int begins = MAX(from, (int)fmin(kWindow, (-places[i].seconds - 0.5) * kSGSingRate));
        int ends = i + 1 < count ? MIN(to, (int)fmin(kWindow, (-places[i + 1].seconds - 0.5) * kSGSingRate)) : to;
        SGSingSong *song = places[i].song;
        if (begins >= ends || !song || song.stems != parts) continue;
        Lock *lock = lockOf(m, places[i].serial, false);
        if (!lock || !lock->holds || ![song takes:lock->segment]) {
            if (!open) continue;
            int segment = [song addSegmentAt:places[i].seconds + (double)begins / kSGSingRate];
            if (segment < 0) continue;
            lock = lockOf(m, places[i].serial, true);
            lock->holds = true;
            lock->segment = segment;
            lock->offset = -(at + begins);
        }
        int64_t place = at + lock->offset, first = (MAX(0, place + begins) + kHop - 1) / kHop;
        typeof(m->runs[0]) *run = NULL;
        for (int64_t k = first; k * kHop < place + ends && k * kHop + kHop <= place + kWindow && m->frames < kMostKept; k++) {
            if (k * kHop < place || [song has:(int)k of:lock->segment]) {
                run = NULL;
                continue;
            }
            if (!run) {
                if (m->runCount == kSGSingMostPlaces) break;
                run = &m->runs[m->runCount++];
                run->place = places[i];
                run->lock = lock->segment;
                run->first = (int)k;
                run->count = 0;
                run->start = m->frames;
            }
            int position = (int)(k * kHop - place);
            m->positions[m->frames] = position;
            for (int b = 0; b < kSGSingPrintBytes; b++) {
                float level = (loudness(m, b % kRanges, position + b / kRanges * kBlock) - kPrintLeast) / kPrintStep;
                m->prints[m->frames * kSGSingPrintBytes + b] = (uint8_t)fmaxf(0, fminf(roundf(level), kSGSingNoPrint - 1));
            }
            m->frames++;
            run->count++;
        }
    }
    if (m->frames) readSong(m, sides);
}

static uint8_t nibble(float value, int zero) {
    float step = roundf(value * kSteps) + zero;
    return isfinite(step) ? (uint8_t)fmaxf(0, fminf(step, 15)) : (uint8_t)zero;
}

void SGSingMasksAdd(SGSingMasks *m, int part, const float *left, const float *right) {
    const float *const sides[2] = {left, right};
    float least = fmaxf(m->loudest * kFloor, 1e-9f);
    for (int f = 0; f < m->frames; f++) {
        uint8_t *bytes = m->masks + (size_t)(f * m->keptParts + part) * kBands * 2;
        for (int c = 0; c < 2; c++) {
            analyze(m, sides[c], kWindow, m->positions[f]);
            const float *real = m->spectra + (size_t)(f * 2 + c) * kFFT, *imag = real + kHalf;
            for (int b = 0; b < kBands; b++) {
                float power = m->power[(size_t)(f * kBands + b) * 2 + c], x = 0, y = 0;
                if (power > least) {
                    for (int bin = MAX(1, m->edges[b]); bin < MIN(kHalf, m->edges[b + 1]); bin++) {
                        x += m->outReal[bin] * real[bin] + m->outImag[bin] * imag[bin];
                        y += m->outImag[bin] * real[bin] - m->outReal[bin] * imag[bin];
                    }
                    if (!b) x += m->outReal[0] * real[0];
                    if (b == kBands - 1) x += m->outImag[0] * imag[0];
                    x /= power, y /= power;
                }
                bytes[b * 2 + c] = (uint8_t)(nibble(x, 4) | nibble(y, 8) << 4);
            }
        }
    }
}

void SGSingMasksKeep(SGSingMasks *m) {
    for (int r = 0; r < m->runCount; r++) {
        [m->runs[r].place.song addFrames:m->runs[r].count from:m->runs[r].first to:m->runs[r].lock prints:m->prints + (size_t)m->runs[r].start * kSGSingPrintBytes
                                   masks:m->masks + (size_t)m->runs[r].start * m->keptParts * kBands * 2];
        m->runs[r].place.song = nil;
    }
    m->runCount = 0;
}
