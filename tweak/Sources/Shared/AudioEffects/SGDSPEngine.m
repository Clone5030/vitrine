// SGDSPEngine.h says what this is; SGDSPEffects.h lists the effects.
#import "SGDSPEngine.h"
#import <mach/mach_time.h>
#import <math.h>
#import <pthread.h>
#import <stdatomic.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import "SGDSPConvolver.h"
#import "SGDSPEffects.h"
#import "SGDSPFilters.h"

_Static_assert(kSGDSPEngineBlock == kSGDSPConvolverBlock && kSGDSPEngineBlock == kSGDSPEffectMaxFrames, "one block size throughout");

// The FIFO the processed blocks wait in: a power of two holding the primed block, the one being handed out
// and the one just made, with room to spare.
enum { kRingBlocks = 8, kRing = kRingBlocks * kSGDSPEngineBlock };

static void runConvolver(void *state, float *left, float *right, uint32_t frames) {
    SGDSPConvolverProcess(state, left, right);
}

static void freeConvolver(void *state) {
    SGDSPConvolverFree(state);
}

static const struct {
    SGDSPRun run;
    SGDSPFree free;
} kKinds[SlotCount] = {
    [SlotBass] = {SGDSPBassRun, free},
    [SlotEqualizer] = {SGDSPEqualizerRun, free},
    [SlotGraphicEq] = {runConvolver, freeConvolver},
    [SlotDDC] = {SGDSPCascadeRun, SGDSPCascadeFree},
    [SlotCompander] = {SGDSPCompanderRun, free},
    [SlotTube] = {SGDSPTubeRun, free},
    [SlotLiveprog] = {SGDSPLiveprogRun, SGDSPLiveprogFree},
    [SlotWide] = {SGDSPWideRun, free},
    [SlotCrossfeed] = {SGDSPCrossfeedRun, free},
    [SlotConvolver] = {runConvolver, freeConvolver},
    [SlotReverb] = {SGDSPReverbRun, SGDSPReverbFree},
    [SlotAmbient] = {SGDSPAmbientRun, free},
};

typedef struct {
    void *state;      // running; NULL while off
    void *leaving;    // what `state` replaced: faded out over the next block, then the config side's to free
    bool fade;        // the next block crossfades from `leaving` to `state`, NULL being the dry sound
    bool broken;      // gave what is no sound (isSound), and is not run again: `state`, or with `fade` what it left as `leaving`
} Effect;

struct SGDSPEngine {
    pthread_mutex_t lock;             // held by every setter, only ever tried by the render thread
    atomic_uint_fast64_t rateBits;
    atomic_bool restart;
    double rate, releaseMS;           // the config side's

    // Under the lock.
    Effect effects[SlotCount];
    float gainTarget, threshold, release;
    float gain, limiter;              // the gain reached and the limiter's own, as the last block left them
    float balanceTarget[2], balance[2];   // the left and right gains the balance asks for, and the ones reached

    // The render thread's alone.
    float sourceGain;                 // what the sound was scaled by before it came; the ambient sound reads it
    uint32_t fill;                    // frames in the block being gathered
    uint64_t written, read;           // frames into and out of the ring, the written ones a block ahead
    float blockLeft[kSGDSPEngineBlock], blockRight[kSGDSPEngineBlock];
    float fromLeft[kSGDSPEngineBlock], fromRight[kSGDSPEngineBlock];
    float ringLeft[kRing], ringRight[kRing];
    float ringMusic[kRing];           // the blocks an ambient sound is in, mono and without it
    bool ringAmbient[kRingBlocks];    // which those are

    atomic_uint_fast64_t blocks, dry, faults;
    atomic_uint_fast64_t averageBits, peakNanos;
};

static double sg_nanosPerTick;
static float sg_ramp[kSGDSPEngineBlock];   // a crossfade's, half a cosine from 0 to 1

static void startOnce(void) {
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    sg_nanosPerTick = (double)timebase.numer / timebase.denom;
    for (int i = 0; i < kSGDSPEngineBlock; i++) sg_ramp[i] = (float)(0.5 - 0.5 * cos(M_PI * (i + 1) / kSGDSPEngineBlock));
}

static void storeDouble(atomic_uint_fast64_t *slot, double value) {
    uint64_t bits;
    memcpy(&bits, &value, sizeof bits);
    atomic_store_explicit(slot, bits, memory_order_relaxed);
}

static double loadDouble(const atomic_uint_fast64_t *slot) {
    uint64_t bits = atomic_load_explicit((atomic_uint_fast64_t *)slot, memory_order_relaxed);
    double value;
    memcpy(&value, &bits, sizeof value);
    return value;
}

static void copyError(char *error, size_t errorSize, const char *text) {
    if (error && errorSize) snprintf(error, errorSize, "%s", text);
}

static bool validRate(double rate) {
    return rate >= 8000 && rate <= 384000;
}

#pragma mark - making one

// The FIFO back to one block of silence ahead of the first frame in.
static void startOver(SGDSPEngine *engine) {
    engine->fill = 0;
    engine->read = 0;
    engine->written = kSGDSPEngineBlock;
    memset(engine->ringLeft, 0, kSGDSPEngineBlock * sizeof(float));
    memset(engine->ringRight, 0, kSGDSPEngineBlock * sizeof(float));
    engine->ringAmbient[0] = false;
}

SGDSPEngine *SGDSPEngineCreate(double sampleRate) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    if (!validRate(sampleRate)) return NULL;
    pthread_once(&once, startOnce);
    SGDSPEngine *engine = calloc(1, sizeof *engine);
    if (!engine || pthread_mutex_init(&engine->lock, NULL) != 0) {
        free(engine);
        return NULL;
    }
    engine->rate = sampleRate;
    storeDouble(&engine->rateBits, sampleRate);
    engine->gain = engine->gainTarget = engine->limiter = engine->sourceGain = 1;
    engine->balance[0] = engine->balance[1] = engine->balanceTarget[0] = engine->balanceTarget[1] = 1;
    SGDSPEngineSetOutput(engine, 0, -0.1, 60);
    startOver(engine);
    return engine;
}

// Every effect off at once, with nothing to fade: what was running is freed.
static void dropAll(SGDSPEngine *engine, double rate) {
    void *dropped[SlotCount][2];
    pthread_mutex_lock(&engine->lock);
    for (int s = 0; s < SlotCount; s++) {
        Effect *effect = &engine->effects[s];
        dropped[s][0] = effect->state;
        dropped[s][1] = effect->leaving;
        *effect = (Effect){0};
    }
    engine->rate = rate;
    storeDouble(&engine->rateBits, rate);
    engine->release = (float)exp(-1000 / (engine->releaseMS * rate));
    engine->gain = engine->gainTarget;
    engine->balance[0] = engine->balanceTarget[0];
    engine->balance[1] = engine->balanceTarget[1];
    engine->limiter = 1;
    pthread_mutex_unlock(&engine->lock);
    for (int s = 0; s < SlotCount; s++) {
        for (int i = 0; i < 2; i++) {
            if (dropped[s][i]) kKinds[s].free(dropped[s][i]);
        }
    }
}

void SGDSPEngineFree(SGDSPEngine *engine) {
    if (!engine) return;
    dropAll(engine, engine->rate);
    pthread_mutex_destroy(&engine->lock);
    free(engine);
}

double SGDSPEngineSampleRate(const SGDSPEngine *engine) {
    return loadDouble(&engine->rateBits);
}

void SGDSPEngineSetSampleRate(SGDSPEngine *engine, double sampleRate) {
    if (validRate(sampleRate) && sampleRate != engine->rate) dropAll(engine, sampleRate);
}

void SGDSPEngineDropEffects(SGDSPEngine *engine) {
    dropAll(engine, engine->rate);
}

void SGDSPEngineCollect(SGDSPEngine *engine) {
    void *done[SlotCount] = {0};
    pthread_mutex_lock(&engine->lock);
    for (int s = 0; s < SlotCount; s++) {
        Effect *effect = &engine->effects[s];
        if (effect->fade || !effect->leaving) continue;
        done[s] = effect->leaving;
        effect->leaving = NULL;
    }
    pthread_mutex_unlock(&engine->lock);
    for (int s = 0; s < SlotCount; s++) {
        if (done[s]) kKinds[s].free(done[s]);
    }
}

#pragma mark - the render thread

// Whether every sample's magnitude is at most the float whose bits `most` is. Run after every effect, so by the bits,
// which the compiler does four at a time: without the sign they order as the floats do, infinity and NaN above all.
static bool within(const float *left, const float *right, uint32_t most) {
    uint32_t bad = 0;
    for (uint32_t i = 0; i < kSGDSPEngineBlock; i++) {
        uint32_t l, r;
        memcpy(&l, &left[i], sizeof l);
        memcpy(&r, &right[i], sizeof r);
        bad |= (uint32_t)((l & 0x7fffffff) > most) | (uint32_t)((r & 0x7fffffff) > most);
    }
    return !bad;
}

static bool allFinite(const float *left, const float *right) {
    return within(left, right, 0x7f7fffff);   // FLT_MAX
}

// Finite, and of a size an effect can have meant. One growing without end is caught here, before its sound overflows in
// an effect after it, which would be blamed.
static bool isSound(const float *left, const float *right) {
    return within(left, right, 0x501502f9);   // 1e10
}

static void crossfade(SGDSPEngine *engine, Slot slot, float *left, float *right) {
    Effect *effect = &engine->effects[slot];
    memcpy(engine->fromLeft, left, sizeof engine->fromLeft);
    memcpy(engine->fromRight, right, sizeof engine->fromRight);
    if (effect->leaving && !effect->broken) {
        kKinds[slot].run(effect->leaving, engine->fromLeft, engine->fromRight, kSGDSPEngineBlock);
        // Broken in its last block: faded from silence, so that what replaces it is not blamed.
        if (!isSound(engine->fromLeft, engine->fromRight)) {
            memset(engine->fromLeft, 0, sizeof engine->fromLeft);
            memset(engine->fromRight, 0, sizeof engine->fromRight);
        }
    }
    if (effect->state) kKinds[slot].run(effect->state, left, right, kSGDSPEngineBlock);
    for (uint32_t i = 0; i < kSGDSPEngineBlock; i++) {
        left[i] = engine->fromLeft[i] + (left[i] - engine->fromLeft[i]) * sg_ramp[i];
        right[i] = engine->fromRight[i] + (right[i] - engine->fromRight[i]) * sg_ramp[i];
    }
    effect->fade = false;
    effect->broken = false;
}

// Each side's gain moving to its target over the block, like the output gain's own; answers whether it did
// anything, which centred and settled it does not.
static bool balance(SGDSPEngine *engine, float *left, float *right) {
    float *from = engine->balance, *to = engine->balanceTarget;
    if (from[0] == 1 && from[1] == 1 && to[0] == 1 && to[1] == 1) return false;
    float stepLeft = (to[0] - from[0]) / kSGDSPEngineBlock, stepRight = (to[1] - from[1]) / kSGDSPEngineBlock;
    for (uint32_t i = 0; i < kSGDSPEngineBlock; i++) {
        left[i] *= from[0] == to[0] ? to[0] : from[0] + stepLeft * (i + 1);
        right[i] *= from[1] == to[1] ? to[1] : from[1] + stepRight * (i + 1);
    }
    from[0] = to[0];
    from[1] = to[1];
    return true;
}

// The gain, moving to a new one over the block, then a limiter with no lookahead: it clamps a peak the
// sample it comes, stereo linked, and lets go at the release's pace.
static void output(SGDSPEngine *engine, float *left, float *right) {
    float from = engine->gain, to = engine->gainTarget, step = (to - from) / kSGDSPEngineBlock;
    float threshold = engine->threshold, release = engine->release, limiter = engine->limiter;
    for (uint32_t i = 0; i < kSGDSPEngineBlock; i++) {
        float gain = from == to ? to : from + step * (i + 1);
        float l = left[i] * gain, r = right[i] * gain;
        float peak = fmaxf(fabsf(l), fabsf(r));
        float target = peak > threshold ? threshold / peak : 1;
        limiter = target < limiter ? target : target + (limiter - target) * release;
        left[i] = l * limiter;
        right[i] = r * limiter;
    }
    engine->gain = to;
    engine->limiter = limiter;
}

// The block through what is on; answers whether anything touched it. It stops where the block is no sound any more,
// so that reaches the state of no effect after the one that gave it.
static bool process(SGDSPEngine *engine, float *left, float *right) {
    bool active = false;
    uint64_t at = engine->written & (kRing - 1);
    for (int s = 0; s < SlotCount; s++) {
        Effect *effect = &engine->effects[s];
        if (!effect->fade && (!effect->state || effect->broken)) continue;
        // Came in like that: no effect's doing.
        if (!active && !allFinite(left, right)) return true;
        if (s == SlotAmbient) {
            for (uint32_t i = 0; i < kSGDSPEngineBlock; i++) engine->ringMusic[at + i] = 0.5f * (left[i] + right[i]);
            engine->ringAmbient[at / kSGDSPEngineBlock] = true;
        }
        if (effect->fade) crossfade(engine, (Slot)s, left, right);
        else kKinds[s].run(effect->state, left, right, kSGDSPEngineBlock);
        active = true;
        if (!isSound(left, right)) {
            // Being turned off, it has no state left: the crossfade out overflowed, and there is nothing to drop.
            effect->broken = effect->state != NULL;
            return true;
        }
    }
    // After the stereo effects, which would mix the sides back together, and before the limiter that sees the peaks.
    if (balance(engine, left, right)) active = true;
    active = active || engine->gain != 1 || engine->gainTarget != 1 || engine->limiter != 1;
    if (active) output(engine, left, right);
    return active;
}

// The gathered block, processed (or as it is, when a setter holds the lock) into the ring. The ring is a
// whole number of blocks and blocks are written whole, so a block never wraps.
static void runBlock(SGDSPEngine *engine) {
    uint64_t at = engine->written & (kRing - 1);
    float *left = engine->ringLeft + at, *right = engine->ringRight + at;
    memcpy(left, engine->blockLeft, sizeof engine->blockLeft);
    memcpy(right, engine->blockRight, sizeof engine->blockRight);
    engine->ringAmbient[at / kSGDSPEngineBlock] = false;
    if (pthread_mutex_trylock(&engine->lock) != 0) {
        atomic_fetch_add_explicit(&engine->dry, 1, memory_order_relaxed);
    } else {
        uint64_t start = mach_absolute_time();
        bool active = process(engine, left, right);
        pthread_mutex_unlock(&engine->lock);
        uint64_t nanos = (uint64_t)((mach_absolute_time() - start) * sg_nanosPerTick);
        double average = loadDouble(&engine->averageBits);
        storeDouble(&engine->averageBits, average ? average + (nanos - average) * 0.05 : nanos);
        if (nanos > atomic_load_explicit(&engine->peakNanos, memory_order_relaxed)) {
            atomic_store_explicit(&engine->peakNanos, nanos, memory_order_relaxed);
        }
        atomic_fetch_add_explicit(&engine->blocks, 1, memory_order_relaxed);
        // Silence rather than noise. The effect that gave it, if one did, is left out from the next block on.
        if (active && !isSound(left, right)) {
            memset(left, 0, sizeof engine->blockLeft);
            memset(right, 0, sizeof engine->blockRight);
            atomic_fetch_add_explicit(&engine->faults, 1, memory_order_relaxed);
        }
    }
    engine->written += kSGDSPEngineBlock;
}

void SGDSPEngineSetSourceGain(SGDSPEngine *engine, float gain) {
    engine->sourceGain = gain;
}

void SGDSPEngineProcess(SGDSPEngine *engine, float *left, float *right, uint32_t frames) {
    if (atomic_exchange_explicit(&engine->restart, false, memory_order_acquire)) startOver(engine);
    uint32_t in = 0, out = 0;
    while (in < frames) {
        uint32_t take = kSGDSPEngineBlock - engine->fill;
        if (take > frames - in) take = frames - in;
        memcpy(engine->blockLeft + engine->fill, left + in, take * sizeof(float));
        memcpy(engine->blockRight + engine->fill, right + in, take * sizeof(float));
        engine->fill += take;
        in += take;
        if (engine->fill == kSGDSPEngineBlock) {
            runBlock(engine);
            engine->fill = 0;
        }
        // As many frames out as came in: the ring is always a block ahead, so it has them, and the frames
        // overwritten were copied into the block already.
        while (out < in) {
            uint32_t at = (uint32_t)(engine->read & (kRing - 1));
            uint32_t count = in - out;
            if (count > kRing - at) count = kRing - at;
            memcpy(left + out, engine->ringLeft + at, count * sizeof(float));
            memcpy(right + out, engine->ringRight + at, count * sizeof(float));
            engine->read += count;
            out += count;
        }
    }
}

bool SGDSPEngineMusic(const SGDSPEngine *engine, float *mono, uint32_t frames) {
    // The ring still holds what was read last, but for the blocks written over it since.
    if (!frames || frames > engine->read || engine->written - engine->read + frames > kRing) return false;
    uint64_t from = engine->read - frames;
    bool ambient = false;
    for (uint64_t block = from / kSGDSPEngineBlock; block <= (engine->read - 1) / kSGDSPEngineBlock; block++) {
        ambient = ambient || engine->ringAmbient[block % kRingBlocks];
    }
    if (!ambient) return false;
    for (uint32_t i = 0; i < frames; i++) {
        uint32_t at = (uint32_t)((from + i) & (kRing - 1));
        mono[i] = engine->ringAmbient[at / kSGDSPEngineBlock] ? engine->ringMusic[at] * engine->gain
                                                             : 0.5f * (engine->ringLeft[at] + engine->ringRight[at]);
    }
    return true;
}

void SGDSPEngineRestart(SGDSPEngine *engine) {
    atomic_store_explicit(&engine->restart, true, memory_order_release);
}

SGDSPEngineStats SGDSPEngineReadStats(SGDSPEngine *engine, bool takePeak) {
    SGDSPEngineStats stats = {
        .blocks = atomic_load_explicit(&engine->blocks, memory_order_relaxed),
        .dry = atomic_load_explicit(&engine->dry, memory_order_relaxed),
        .faults = atomic_load_explicit(&engine->faults, memory_order_relaxed),
        .averageMS = loadDouble(&engine->averageBits) / 1e6,
        .peakMS = (takePeak ? atomic_exchange_explicit(&engine->peakNanos, 0, memory_order_relaxed)
                            : atomic_load_explicit(&engine->peakNanos, memory_order_relaxed)) / 1e6,
    };
    double blockMS = kSGDSPEngineBlock / SGDSPEngineSampleRate(engine) * 1000;
    stats.load = stats.averageMS / blockMS;
    return stats;
}

#pragma mark - setting the effects

// A new state for the slot (NULL: off), crossfaded in over the next block. A fade still to be heard keeps
// what is heard now as its start, and the state it was going to drops.
static void install(SGDSPEngine *engine, Slot slot, void *state) {
    Effect *effect = &engine->effects[slot];
    void *dropped;
    pthread_mutex_lock(&engine->lock);
    if (effect->fade) {
        dropped = effect->state;
    } else {
        dropped = effect->leaving;
        effect->leaving = effect->state;
    }
    effect->state = state;
    effect->fade = effect->leaving || state;
    pthread_mutex_unlock(&engine->lock);
    if (dropped) kKinds[slot].free(dropped);
    SGDSPEngineCollect(engine);
}

// The running state, under the lock, for a setter to change in place; NULL (and the lock released) when off or broken.
static void *running(SGDSPEngine *engine, Slot slot) {
    pthread_mutex_lock(&engine->lock);
    Effect *effect = &engine->effects[slot];
    void *state = effect->broken && !effect->fade ? NULL : effect->state;
    if (!state) pthread_mutex_unlock(&engine->lock);
    return state;
}

static void done(SGDSPEngine *engine) {
    pthread_mutex_unlock(&engine->lock);
}

void SGDSPEngineSetOutput(SGDSPEngine *engine, double postGainDB, double limiterThresholdDB, double limiterReleaseMS) {
    engine->releaseMS = fmax(limiterReleaseMS, 0.1);
    pthread_mutex_lock(&engine->lock);
    engine->gainTarget = (float)pow(10, postGainDB / 20);
    engine->threshold = (float)pow(10, fmin(limiterThresholdDB, 0) / 20);
    engine->release = (float)exp(-1000 / (engine->releaseMS * engine->rate));
    pthread_mutex_unlock(&engine->lock);
}

void SGDSPEngineSetBalance(SGDSPEngine *engine, double balance) {
    balance = fmax(-1, fmin(1, balance));
    pthread_mutex_lock(&engine->lock);
    engine->balanceTarget[0] = balance > 0 ? (float)(1 - balance) : 1;
    engine->balanceTarget[1] = balance < 0 ? (float)(1 + balance) : 1;
    pthread_mutex_unlock(&engine->lock);
}

void SGDSPEngineSetCompander(SGDSPEngine *engine, bool on, double timeConstant, const double frequencies[7], const double gains[7]) {
    if (!on) {
        install(engine, SlotCompander, NULL);
        return;
    }
    SGDSPCompander *compander = running(engine, SlotCompander);
    if (compander) {
        SGDSPCompanderSet(compander, timeConstant, gains);
        done(engine);
        return;
    }
    install(engine, SlotCompander, SGDSPCompanderCreate(engine->rate, timeConstant, frequencies, gains));
}

void SGDSPEngineSetBassBoost(SGDSPEngine *engine, bool on, double maxGainDB) {
    if (!on) {
        install(engine, SlotBass, NULL);
        return;
    }
    SGDSPBass *bass = running(engine, SlotBass);
    if (bass) {
        SGDSPBassSet(bass, maxGainDB);
        done(engine);
        return;
    }
    install(engine, SlotBass, SGDSPBassCreate(engine->rate, maxGainDB));
}

void SGDSPEngineSetEqualizer(SGDSPEngine *engine, bool on, const double frequencies[15], const double gains[15]) {
    if (!on) {
        install(engine, SlotEqualizer, NULL);
        return;
    }
    SGBiquad bands[15];
    SGDSPDesignEqualizer(engine->rate, frequencies, gains, bands);
    SGDSPEqualizer *equalizer = running(engine, SlotEqualizer);
    if (equalizer) {
        SGDSPEqualizerSet(equalizer, bands);
        done(engine);
        return;
    }
    install(engine, SlotEqualizer, SGDSPEqualizerCreate(bands));
}

void SGDSPEngineSetReverb(SGDSPEngine *engine, bool on, int preset, float amount) {
    if (!on) {
        install(engine, SlotReverb, NULL);
        return;
    }
    SGDSPReverb *reverb = running(engine, SlotReverb);
    if (reverb) {
        SGDSPReverbSet(reverb, preset, amount);
        done(engine);
        return;
    }
    install(engine, SlotReverb, SGDSPReverbCreate(engine->rate, preset, amount));
}

void SGDSPEngineSetAmbient(SGDSPEngine *engine, bool on, int sound, double levelPercent) {
    if (!on) {
        install(engine, SlotAmbient, NULL);
        return;
    }
    SGDSPAmbient *ambient = running(engine, SlotAmbient);
    if (ambient) {
        bool same = SGDSPAmbientSet(ambient, sound, levelPercent);
        done(engine);
        if (same) return;
    }
    install(engine, SlotAmbient, SGDSPAmbientCreate(engine->rate, sound, levelPercent, &engine->sourceGain));
}

void SGDSPEngineSetStereoWide(SGDSPEngine *engine, bool on, double levelPercent) {
    if (!on) {
        install(engine, SlotWide, NULL);
        return;
    }
    SGDSPWide *wide = running(engine, SlotWide);
    if (wide) {
        SGDSPWideSet(wide, levelPercent);
        done(engine);
        return;
    }
    install(engine, SlotWide, SGDSPWideCreate(engine->rate, levelPercent));
}

void SGDSPEngineSetCrossfeed(SGDSPEngine *engine, bool on, int preset) {
    if (!on) {
        install(engine, SlotCrossfeed, NULL);
        return;
    }
    SGDSPCrossfeed *crossfeed = running(engine, SlotCrossfeed);
    if (crossfeed) {
        SGDSPCrossfeedSet(crossfeed, preset);
        done(engine);
        return;
    }
    install(engine, SlotCrossfeed, SGDSPCrossfeedCreate(engine->rate, preset));
}

void SGDSPEngineSetTube(SGDSPEngine *engine, bool on, double driveDB) {
    if (!on) {
        install(engine, SlotTube, NULL);
        return;
    }
    SGDSPTube *tube = running(engine, SlotTube);
    if (tube) {
        SGDSPTubeSet(tube, driveDB);
        done(engine);
        return;
    }
    install(engine, SlotTube, SGDSPTubeCreate(engine->rate, driveDB));
}

#pragma mark - effects that read something

bool SGDSPEngineSetGraphicEq(SGDSPEngine *engine, bool on, const char *nodes, char *error, size_t errorSize) {
    if (!on) {
        install(engine, SlotGraphicEq, NULL);
        return true;
    }
    SGDSPGraphicCurve curve;
    if (!SGDSPParseGraphicEq(nodes, &curve)) {
        install(engine, SlotGraphicEq, NULL);
        copyError(error, errorSize, "Not in AutoEq's GraphicEQ format (\"GraphicEQ: 20 -1.2; 21 -1.1; ...\")");
        return false;
    }
    // A flat curve would be a convolution with a single impulse, so no stage is run for it.
    bool flat = true;
    for (int i = 0; i < curve.count && flat; i++) flat = curve.gains[i] == 0;
    if (flat) {
        SGDSPFreeGraphicEq(&curve);
        install(engine, SlotGraphicEq, NULL);
        return true;
    }
    int taps = 0;
    float *impulse = SGDSPDesignGraphicEq(&curve, engine->rate, &taps);
    SGDSPFreeGraphicEq(&curve);
    const float *responses[1] = {impulse};
    SGDSPConvolver *convolver = impulse ? SGDSPConvolverCreate(responses, 1, (size_t)taps) : NULL;
    free(impulse);
    install(engine, SlotGraphicEq, convolver);
    if (!convolver) copyError(error, errorSize, "Not enough memory for the curve");
    return convolver != NULL;
}

bool SGDSPEngineSetConvolver(SGDSPEngine *engine, bool on, const char *path, int mode, char *error, size_t errorSize) {
    if (!on) {
        install(engine, SlotConvolver, NULL);
        return true;
    }
    SGDSPImpulse impulse;
    SGDSPImpulseMode kind = mode == 1 ? SGDSPImpulseTrimmed : mode == 2 ? SGDSPImpulseMinimumPhase : SGDSPImpulseOriginal;
    if (!SGDSPReadImpulse(path, engine->rate, kind, &impulse, error, errorSize)) {
        install(engine, SlotConvolver, NULL);
        return false;
    }
    SGDSPConvolver *convolver = SGDSPConvolverCreate((const float *const *)impulse.responses, impulse.paths, impulse.length);
    SGDSPFreeImpulse(&impulse);
    install(engine, SlotConvolver, convolver);
    if (!convolver) copyError(error, errorSize, "Not enough memory for the impulse response");
    return convolver != NULL;
}

bool SGDSPEngineSetDDC(SGDSPEngine *engine, bool on, const char *text, char *error, size_t errorSize) {
    if (!on) {
        install(engine, SlotDDC, NULL);
        return true;
    }
    SGDSPDDC ddc;
    if (!text || !SGDSPParseDDC(text, &ddc, error, errorSize)) {
        if (!text) copyError(error, errorSize, "The DDC file could not be read");
        install(engine, SlotDDC, NULL);
        return false;
    }
    int count = 0;
    SGBiquad *sections = SGDSPDDCFor(&ddc, engine->rate, &count);
    SGDSPFreeDDC(&ddc);
    SGDSPCascade *cascade = sections ? SGDSPCascadeCreate(sections, count) : NULL;
    install(engine, SlotDDC, cascade);
    if (!cascade) copyError(error, errorSize, "Not enough memory for the DDC file");
    return cascade != NULL;
}

bool SGDSPEngineSetLiveprog(SGDSPEngine *engine, bool on, const char *script, char *error, size_t errorSize) {
    SGDSPLiveprog *liveprog = on ? SGDSPLiveprogCreate(script, engine->rate, error, errorSize) : NULL;
    install(engine, SlotLiveprog, liveprog);
    return !on || liveprog;
}

bool SGDSPEngineDropStoppedLiveprog(SGDSPEngine *engine) {
    SGDSPLiveprog *liveprog = running(engine, SlotLiveprog);
    if (!liveprog) return false;
    bool stopped = SGDSPLiveprogStopped(liveprog);
    done(engine);
    if (stopped) install(engine, SlotLiveprog, NULL);
    return stopped;
}

int SGDSPEngineDropBroken(SGDSPEngine *engine) {
    for (int s = 0; s < SlotCount; s++) {
        pthread_mutex_lock(&engine->lock);
        bool broken = engine->effects[s].broken && !engine->effects[s].fade;
        pthread_mutex_unlock(&engine->lock);
        if (!broken) continue;
        install(engine, (Slot)s, NULL);
        return s;
    }
    return -1;
}

#pragma mark - curves

void SGDSPEngineEqualizerCurve(const double bandFrequencies[15], const double gains[15], int count, double *frequencies, double *decibels) {
    if (count <= 0) return;
    SGDSPLogFrequencies(count, frequencies);
    SGBiquad bands[15];
    SGDSPDesignEqualizer(48000, bandFrequencies, gains, bands);
    for (int i = 0; i < count; i++) decibels[i] = SGBiquadGainDB(bands, 15, 48000, frequencies[i]);
}

void SGDSPEngineCompanderCurve(const double bandFrequencies[7], const double gains[7], int count, double *frequencies, double *values) {
    if (count <= 0) return;
    SGDSPLogFrequencies(count, frequencies);
    for (int i = 0; i < count; i++) values[i] = SGDSPSmoothCurve(bandFrequencies, gains, 7, frequencies[i]);
}
