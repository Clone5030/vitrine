#import "SGDSPEffects.h"
#import <Accelerate/Accelerate.h>
#import <math.h>
#import <pthread.h>
#import <stdlib.h>
#import <string.h>

#pragma mark - the compander

enum { kBands = 7, kCrossovers = kBands - 1, kLevels = kBands + 1, kCompanderStep = 16 };
static const double kMostDB = 12, kQuietDB = -70;

struct SGDSPCompander {
    double rate;
    // At a low rate the top crossovers do not fit under half of it and are left out: the band under them is then the
    // top one, and those above it stay empty.
    int crossovers;
    SGBiquad lows[kCrossovers], highs[kCrossovers], passes[kCrossovers];
    SGBiquadState lowStates[2][kCrossovers][2], highStates[2][kCrossovers][2], passStates[2][15];
    double amount[kBands], fast[kLevels], slow[kLevels], gain[kBands];
    double attack, release, settle;
    bool primed;
    float bands[kLevels][2][kSGDSPEffectMaxFrames];   // the last is silence
};

typedef double Pair __attribute__((vector_size(16)));
typedef long long Sides __attribute__((vector_size(16)));   // what comparing two of them gives

SGDSPCompander *SGDSPCompanderCreate(double rate, double timeConstant, const double frequencies[7], const double gains[7]) {
    SGDSPCompander *compander = calloc(1, sizeof *compander);
    if (!compander) return NULL;
    compander->rate = rate;
    for (int k = 0; k < kCrossovers; k++) {
        double crossover = sqrt(frequencies[k] * frequencies[k + 1]);
        if (crossover >= 0.46 * rate) break;   // as the equalizer's bands
        compander->crossovers = k + 1;
        compander->lows[k] = SGBiquadLowPass(rate, crossover, M_SQRT1_2);
        compander->highs[k] = SGBiquadHighPass(rate, crossover, M_SQRT1_2);
        compander->passes[k] = SGBiquadAllPass(rate, crossover, M_SQRT1_2);
    }
    for (int b = 0; b < kBands; b++) compander->gain[b] = 1;
    SGDSPCompanderSet(compander, timeConstant, gains);
    return compander;
}

void SGDSPCompanderSet(SGDSPCompander *compander, double timeConstant, const double gains[7]) {
    double rate = compander->rate, time = fmax(timeConstant, 0.01);
    compander->attack = 1 - exp(-1 / (0.1 * time * rate));
    compander->release = 1 - exp(-1 / (time * rate));
    compander->settle = 1 - exp(-1 / (10 * time * rate));
    for (int b = 0; b < kBands; b++) compander->amount[b] = 0.6 * gains[b];
}

// Each channel into its bands, seven at the usual rates: a Linkwitz-Riley low pass off what is left at each crossover, the rest
// passing on. A band then goes through the allpasses of the crossovers above it, so the sum is flat.
static void split(SGDSPCompander *compander, const float *left, const float *right, uint32_t frames) {
    int crossovers = compander->crossovers;
    float *rest[2] = {compander->bands[crossovers][0], compander->bands[crossovers][1]};
    memcpy(rest[0], left, frames * sizeof(float));
    memcpy(rest[1], right, frames * sizeof(float));
    for (int k = 0; k < crossovers; k++) {
        float *band[2] = {compander->bands[k][0], compander->bands[k][1]};
        for (int c = 0; c < 2; c++) memcpy(band[c], rest[c], frames * sizeof(float));
        SGBiquad low[2] = {compander->lows[k], compander->lows[k]}, high[2] = {compander->highs[k], compander->highs[k]};
        SGBiquadRunTwo(&(SGBiquadLanes){low, compander->lowStates[0][k], compander->lowStates[1][k], 2, {band[0], band[1]}},
                       &(SGBiquadLanes){high, compander->highStates[0][k], compander->highStates[1][k], 2, {rest[0], rest[1]}}, frames);
    }
    // Band k has one allpass for each crossover above its own: the longest of these with the shortest, so two bands go at once.
    SGBiquadLanes passes[kCrossovers];
    int pass = 0, last = crossovers - 2;
    for (int k = 0; k <= last; k++) {
        int above = crossovers - 1 - k;
        passes[k] = (SGBiquadLanes){&compander->passes[k + 1], &compander->passStates[0][pass], &compander->passStates[1][pass], above,
                                    {compander->bands[k][0], compander->bands[k][1]}};
        pass += above;
    }
    int k = 0;
    if (last >= 0 && passes[0].count == kCrossovers - 1) {
        SGBiquadRun(passes[0].sections, passes[0].left, passes[0].right, passes[0].count, passes[0].lanes[0], passes[0].lanes[1], frames);
        k++;
    }
    for (; k < last; k++, last--) SGBiquadRunTwo(&passes[k], &passes[last], frames);
    if (k == last) SGBiquadRun(passes[k].sections, passes[k].left, passes[k].right, passes[k].count, passes[k].lanes[0], passes[k].lanes[1], frames);
}

void SGDSPCompanderRun(void *state, float *left, float *right, uint32_t frames) {
    SGDSPCompander *compander = state;
    split(compander, left, right, frames);
    memset(left, 0, frames * sizeof(float));
    memset(right, 0, frames * sizeof(float));
    int count = compander->crossovers + 1, twice = 2 * count;
    const Pair attacks = {compander->attack, compander->attack}, releases = {compander->release, compander->release};
    const double settle = compander->settle;
    for (uint32_t start = 0; start < frames; start += kCompanderStep) {
        uint32_t end = start + kCompanderStep < frames ? start + kCompanderStep : frames;
        // The bands' levels two at a time; with an odd number of them the last goes with one that is never heard.
        double levels[2 * kLevels], decibels[2 * kLevels], gains[kBands];
        for (int b = 0; b < count; b += 2) {
            const float *l0 = compander->bands[b][0], *r0 = compander->bands[b][1], *l1 = compander->bands[b + 1][0], *r1 = compander->bands[b + 1][1];
            Pair fast = {compander->fast[b], compander->fast[b + 1]}, slow = {compander->slow[b], compander->slow[b + 1]};
            for (uint32_t i = start; i < end; i++) {
                Pair l = {l0[i], l1[i]}, r = {r0[i], r1[i]}, power = 0.5 * (l * l + r * r);
                Sides rising = power > fast;
                fast += (power - fast) * (Pair)((rising & (Sides)attacks) | (~rising & (Sides)releases));
                slow += (power - slow) * settle;
            }
            // The running level starts where the band is, not from silence.
            if (!compander->primed) slow = fast;
            for (int k = 0; k < 2; k++) compander->fast[b + k] = fast[k], compander->slow[b + k] = slow[k];
        }
        for (int b = 0; b < count; b++) levels[b] = compander->fast[b] + 1e-12, levels[count + b] = compander->slow[b] + 1e-12;
        vvlog10(decibels, levels, &twice);
        for (int b = 0; b < count; b++) {
            double fastDB = 10 * decibels[b], slowDB = 10 * decibels[count + b];
            double gainDB = fmax(-kMostDB, fmin(kMostDB, -compander->amount[b] * (fastDB - slowDB)));
            if (fastDB < kQuietDB && gainDB > 0) gainDB = 0;
            gains[b] = gainDB / 20 * M_LN10;
        }
        vvexp(gains, gains, &count);
        for (int b = 0; b < count; b++) {
            const float *restrict l = compander->bands[b][0], *restrict r = compander->bands[b][1];
            float *restrict intoLeft = left, *restrict intoRight = right;
            double from = compander->gain[b], step = (gains[b] - from) / (end - start);
            for (uint32_t i = 0; i < end - start; i++) {
                float g = (float)(from + step * (i + 1));
                intoLeft[start + i] += l[start + i] * g;
                intoRight[start + i] += r[start + i] * g;
            }
            compander->gain[b] = gains[b];
        }
    }
    compander->primed = true;
}

#pragma mark - the tube

enum { kTaps = 64, kHistory = kTaps - 1, kPhaseHistory = kTaps / 2 - 1 };
static const float kBias = 0.25f;

// The filter of both the doubling and the halving: a low pass at a quarter of the doubled rate, minimum
// phase, so it delays by a few samples rather than half its length. Made once, the same at every rate.
static float sg_halfband[kTaps];
static float sg_halfbandEvenRev[kTaps / 2];
static float sg_halfbandOddRev[kTaps / 2];
static float sg_halfbandRev[kTaps];

static double besselI0(double x) {
    double sum = 1, term = 1;
    for (int k = 1; k < 30; k++) {
        term *= (x / (2 * k)) * (x / (2 * k));
        sum += term;
    }
    return sum;
}

static void designHalfband(void) {
    enum { kLength = 63, kLog2n = 12 };
    double linear[kLength], sum = 0, beta = 7;
    for (int n = 0; n < kLength; n++) {
        int m = n - kLength / 2;
        double sinc = m ? sin(M_PI * m / 2) / (M_PI * m) : 0.5;
        double x = (double)m / (kLength / 2);
        linear[n] = sinc * besselI0(beta * sqrt(fmax(0, 1 - x * x))) / besselI0(beta);
        sum += linear[n];
    }
    double magnitude[(1 << kLog2n) / 2 + 1];
    for (int k = 0; k <= (1 << kLog2n) / 2; k++) {
        double re = 0, im = 0, w = 2 * M_PI * k / (1 << kLog2n);
        for (int n = 0; n < kLength; n++) {
            re += linear[n] / sum * cos(w * n);
            im -= linear[n] / sum * sin(w * n);
        }
        magnitude[k] = hypot(re, im);
    }
    SGDSPMinimumPhase(magnitude, kLog2n, sg_halfband, kTaps);
    for (int k = 0; k < kTaps / 2; k++) {
        sg_halfbandEvenRev[kPhaseHistory - k] = sg_halfband[2 * k];
        sg_halfbandOddRev[kPhaseHistory - k] = sg_halfband[2 * k + 1];
    }
    for (int k = 0; k < kTaps; k++) {
        sg_halfbandRev[kHistory - k] = sg_halfband[k];
    }
}

struct SGDSPTube {
    float drive, normalize, offset;
    double dcCoefficient, dcIn[2], dcOut[2];
    float input[2][kPhaseHistory + kSGDSPEffectMaxFrames];
    float doubled[2][kHistory + 2 * kSGDSPEffectMaxFrames];
    float scratch[2 * kSGDSPEffectMaxFrames];
};

SGDSPTube *SGDSPTubeCreate(double rate, double driveDB) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, designHalfband);
    SGDSPTube *tube = calloc(1, sizeof *tube);
    if (!tube) return NULL;
    tube->dcCoefficient = exp(-2 * M_PI * 10 / rate);
    SGDSPTubeSet(tube, driveDB);
    return tube;
}

// A full scale sound at 0 dB of drive reaches half way up the curve; the output is scaled back by the
// curve's slope at rest, so quiet sounds keep their level.
void SGDSPTubeSet(SGDSPTube *tube, double driveDB) {
    double drive = 0.5 * pow(10, driveDB / 20), slope = 1 - tanh(kBias) * tanh(kBias);
    tube->drive = (float)drive;
    tube->normalize = (float)(1 / (drive * slope));
    tube->offset = tanhf(kBias);
}

static void shape(SGDSPTube *tube, int channel, float *lane, uint32_t frames) {
    float *input = tube->input[channel], *doubled = tube->doubled[channel], *curve = tube->scratch;
    memcpy(input + kPhaseHistory, lane, frames * sizeof(float));
    // Doubled: each output phase is every other tap over the input, times two for the zeros stuffed between.
    vDSP_conv(input, 1, sg_halfbandEvenRev, 1, curve, 2, frames, kTaps / 2);
    vDSP_conv(input, 1, sg_halfbandOddRev, 1, curve + 1, 2, frames, kTaps / 2);
    float scale = 2.0f * tube->drive, bias = kBias;
    vDSP_vsmsa(curve, 1, &scale, &bias, curve, 1, 2 * frames);
    int count = (int)(2 * frames);
    vvtanhf(curve, curve, &count);
    float *shaped = doubled + kHistory;
    for (int i = 0; i < count; i++) shaped[i] = (curve[i] - tube->offset) * tube->normalize;
    // Halved: the same filter, every other output.
    vDSP_desamp(doubled, 2, sg_halfbandRev, lane, frames, kTaps);
    double in = tube->dcIn[channel], out = tube->dcOut[channel];
    for (uint32_t n = 0; n < frames; n++) {
        float sum = lane[n];
        out = sum - in + tube->dcCoefficient * out;
        in = sum;
        lane[n] = (float)out;
    }
    tube->dcIn[channel] = in;
    tube->dcOut[channel] = out;
    memmove(input, input + frames, kPhaseHistory * sizeof(float));
    memmove(doubled, doubled + count, kHistory * sizeof(float));
}

void SGDSPTubeRun(void *state, float *left, float *right, uint32_t frames) {
    SGDSPTube *tube = state;
    shape(tube, 0, left, frames);
    shape(tube, 1, right, frames);
}
