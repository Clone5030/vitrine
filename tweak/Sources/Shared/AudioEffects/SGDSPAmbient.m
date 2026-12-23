#import "SGDSPEffects.h"
#import <math.h>
#import <stdlib.h>

// Everything is made from noise as it plays, so there is no file to carry and nothing repeats.
enum { kDrops = 12, kHop = 64 };

typedef struct {
    float now, before, turn, fade, left, right;
    uint32_t frames;              // still to play
} Drop;

typedef struct {
    float pink[3], brown, low, high, band;
} Lane;

struct SGDSPAmbient {
    int sound;
    double rate;
    float level, target;          // the level reached and the one asked for
    const float *volume;
    uint32_t seed;
    double time;                  // seconds, for the swells and the gusts
    float brownKeep, lowMix, highMix;
    Lane lanes[2];
    Drop drops[kDrops];
};

// What brings each sound to about the same loudness, -18 LUFS at 100%.
static const float kLoudness[SGDSPAmbientSoundCount] = {0.376f, 0.490f, 0.716f, 0.107f, 0.263f, 0.490f};

// -1 ... 1.
static inline float noise(uint32_t *seed) {
    *seed ^= *seed << 13;
    *seed ^= *seed >> 17;
    *seed ^= *seed << 5;
    return (float)(int32_t)*seed / 2147483648.0f;
}

// 0 ... 1.
static inline float chance(uint32_t *seed) {
    return 0.5f + 0.5f * noise(seed);
}

static float onePole(double rate, double frequency) {
    return (float)(1 - exp(-2 * M_PI * frequency / rate));
}

SGDSPAmbient *SGDSPAmbientCreate(double rate, int sound, double level, const float *volume) {
    SGDSPAmbient *ambient = calloc(1, sizeof *ambient);
    if (!ambient) return NULL;
    ambient->sound = sound < 0 ? 0 : sound >= SGDSPAmbientSoundCount ? SGDSPAmbientSoundCount - 1 : sound;
    ambient->rate = rate;
    ambient->seed = 0x9e3779b9;
    ambient->volume = volume;
    SGDSPAmbientSet(ambient, ambient->sound, level);   // from silence, over the first block
    ambient->brownKeep = 1 - onePole(rate, 20);
    ambient->lowMix = onePole(rate, 500);
    ambient->highMix = onePole(rate, 7000);
    return ambient;
}

bool SGDSPAmbientSet(SGDSPAmbient *ambient, int sound, double level) {
    if (sound != ambient->sound) return false;
    double share = fmax(0, fmin(level, 100)) / 100;
    ambient->target = (float)(share * share) * kLoudness[sound];
    return true;
}

// Paul Kellet's three poles, -3 dB an octave.
static inline float pinkTick(Lane *lane, float white) {
    lane->pink[0] = 0.99765f * lane->pink[0] + white * 0.0990460f;
    lane->pink[1] = 0.96300f * lane->pink[1] + white * 0.2965164f;
    lane->pink[2] = 0.57000f * lane->pink[2] + white * 1.0526913f;
    return 0.2f * (lane->pink[0] + lane->pink[1] + lane->pink[2] + white * 0.1848f);
}

// A swell that rises faster than it falls, 0 ... 1, once in `period` seconds.
static float swell(double time, double period) {
    double at = time / period - floor(time / period);
    double shape = at < 0.35 ? at / 0.35 : (1 - at) / 0.65;
    return (float)(shape * shape * (3 - 2 * shape));
}

static void startDrop(SGDSPAmbient *ambient) {
    for (int i = 0; i < kDrops; i++) {
        Drop *drop = &ambient->drops[i];
        if (drop->frames) continue;
        float pitch = chance(&ambient->seed), size = chance(&ambient->seed), side = chance(&ambient->seed);
        double step = 2 * M_PI * (1400 + 4200 * pitch) / ambient->rate, level = 0.04 + 0.3 * size * size * size;
        double length = (0.002 + 0.006 * (1 - pitch)) * ambient->rate, decay = exp(-1 / length);
        drop->now = 0;
        drop->before = (float)(-level * sin(step) / decay);
        drop->turn = (float)(2 * decay * cos(step));
        drop->fade = (float)(decay * decay);
        drop->frames = (uint32_t)(length * log(level * 1e4));   // down to 0.0001
        drop->left = sqrtf(1 - side);
        drop->right = sqrtf(side);
        return;
    }
}

// Each drop is a sine dying away, one multiply for its turn and one for its fade.
static void runDrops(SGDSPAmbient *ambient, float made[2][kHop], uint32_t count) {
    for (int d = 0; d < kDrops; d++) {
        Drop drop = ambient->drops[d];
        uint32_t frames = drop.frames < count ? drop.frames : count;
        for (uint32_t i = 0; i < frames; i++) {
            made[0][i] += drop.now * drop.left;
            made[1][i] += drop.now * drop.right;
            float next = drop.turn * drop.now - drop.fade * drop.before;
            drop.before = drop.now;
            drop.now = next;
        }
        drop.frames -= frames;
        ambient->drops[d] = drop;
    }
}

static void makeLane(SGDSPAmbient *ambient, int c, float *made, uint32_t count) {
    // On the stack, so the loops keep it in registers.
    Lane lane = ambient->lanes[c];
    uint32_t seed = ambient->seed;
    float lowMix = ambient->lowMix, highMix = ambient->highMix, brownKeep = ambient->brownKeep;
    // The other ear hears the sea and the wind a moment later.
    double time = ambient->time + 0.35 * c;
    switch (ambient->sound) {
    case SGDSPAmbientRain:
        for (uint32_t i = 0; i < count; i++) {
            float pink = pinkTick(&lane, noise(&seed));
            lane.low += lowMix * (pink - lane.low);
            lane.high += highMix * (pink - lane.low - lane.high);
            made[i] = lane.high;
        }
        break;
    case SGDSPAmbientWaves: {
        float near = swell(time, 9.7), far = 0.6f * swell(time + 4, 13.9), wave = near > far ? near : far;
        float body = 0.12f + 0.55f * wave, foam = 0.03f + 0.9f * wave * wave;
        for (uint32_t i = 0; i < count; i++) {
            float pink = pinkTick(&lane, noise(&seed));
            lane.low += lowMix * (pink - lane.low);
            made[i] = body * lane.low + foam * (pink - lane.low);
        }
        break;
    }
    case SGDSPAmbientWind: {
        double gust = 0.55 * sin(0.41 * time) + 0.3 * sin(1.13 * time + 1) + 0.15 * sin(2.7 * time + 2);
        float tune = (float)(2 * sin(M_PI * 380 * pow(2, 0.9 * gust) / ambient->rate)), blow = (float)(0.35 + 0.3 * (gust + 1));
        for (uint32_t i = 0; i < count; i++) {
            float pink = pinkTick(&lane, noise(&seed));
            lane.low += tune * lane.band;
            lane.band += tune * (pink - lane.low - 0.6f * lane.band);
            made[i] = blow * (lane.band + 0.4f * lane.low);
        }
        break;
    }
    case SGDSPAmbientWhite:
        for (uint32_t i = 0; i < count; i++) made[i] = noise(&seed);
        break;
    case SGDSPAmbientPink:
        for (uint32_t i = 0; i < count; i++) made[i] = pinkTick(&lane, noise(&seed));
        break;
    case SGDSPAmbientBrown:
        for (uint32_t i = 0; i < count; i++) made[i] = lane.brown = brownKeep * lane.brown + 0.05f * noise(&seed);
        break;
    }
    ambient->lanes[c] = lane;
    ambient->seed = seed;
}

void SGDSPAmbientRun(void *state, float *left, float *right, uint32_t frames) {
    SGDSPAmbient *ambient = state;
    float from = ambient->level, to = ambient->target * *ambient->volume, step = (to - from) / frames;
    if (to == 0 && from == 0) return;
    for (uint32_t done = 0; done < frames; done += kHop) {
        uint32_t count = frames - done < kHop ? frames - done : kHop;
        float made[2][kHop];
        makeLane(ambient, 0, made[0], count);
        makeLane(ambient, 1, made[1], count);
        if (ambient->sound == SGDSPAmbientRain) {
            // About 90 drops a second.
            if (chance(&ambient->seed) < 90 * count / ambient->rate) startDrop(ambient);
            runDrops(ambient, made, count);
        }
        for (uint32_t i = 0; i < count; i++) {
            float level = from + step * (done + i);
            left[done + i] += level * made[0][i];
            right[done + i] += level * made[1][i];
        }
        ambient->time += count / ambient->rate;
    }
    ambient->level = to;
}
