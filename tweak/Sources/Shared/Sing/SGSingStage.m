#import <math.h>
#import <stdatomic.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>
#import <sys/param.h>
#import "SGSingStage.h"

// At 90 degrees the pan goes this far of the way to one ear; the far ear hears the part this much late (sound's way
// around a head) and through a one-pole low-pass of this coefficient (about 3 kHz), the head's shadow.
static const float kPanWidth = 0.5f, kFarDelay = 0.00065f, kShadow = 0.35f;
static const float kGlide = 0.05f;   // seconds
// A part moved this far from its home, in meters across the floor, is heard at the angle it is drawn at.
static const float kLeavesHome = 0.6f;
static const float kNearGain = 1.4f;      // at the nearest: 3 dB
static const float kSidesLeft = 0.25f;    // of a part's sides, at 90 degrees
static const float kPowerSeconds = 0.3f;  // the parts' power is followed over this long
static const float kLowHz = 150;
static const float kRelease = 0.15f;      // seconds the limiter takes to let go
static const float kCeiling = 0.985f;     // what it holds a peak to
enum { kPast = 64, kLimit = 32 };         // the far ear's delay line; the limiter's step

// The venue.
enum { kEarly = 1 << 14, kLine = 1 << 12, kLines = 8, kSpread = 1 << 10, kSpreads = 4, kTaps = 8 };
typedef struct {
    float before;            // ms from the sound to the tail
    float early, tail;       // levels; what brings each venue to the same loudness is measured (harness/sing, stage)
    float size, seconds;     // the tail's lines against kLineMS, and how long it takes to fall 60 dB
    float dull;              // Hz: the tail's low-pass
    struct { float ms, left, right; } taps[kTaps];
} Venue;
static const float kLineMS[kLines] = {31.3f, 37.9f, 42.7f, 48.1f, 53.9f, 59.3f, 67.1f, 73.7f};
static const float kSpreadMS[kSpreads] = {4.77f, 3.59f, 12.73f, 9.31f};
static const Venue kStudio = {5, 0.42f, 0.42f, 0.60f, 0.35f, 6500,
    {{3.1f, 0.8f, 0.4f}, {4.3f, 0.35f, 0.75f}, {7.9f, 0.6f, -0.3f}, {9.7f, -0.3f, 0.6f}, {12.7f, 0.4f, 0.3f}, {15.1f, 0.25f, 0.4f}, {18.9f, -0.3f, 0.2f}, {21.1f, 0.2f, -0.3f}}};
static const Venue kClub = {11, 0.40f, 0.42f, 1.00f, 1.15f, 3400,
    {{6.7f, 0.8f, 0.45f}, {9.1f, 0.4f, 0.8f}, {13.9f, 0.6f, 0.35f}, {17.3f, -0.35f, 0.6f}, {22.1f, 0.5f, -0.3f}, {27.7f, 0.3f, 0.45f}, {33.1f, -0.35f, 0.3f}, {38.9f, 0.25f, 0.35f}}};
static const Venue kHall = {28, 0.30f, 0.45f, 1.08f, 2.7f, 4600,
    {{14.3f, 0.7f, 0.3f}, {19.9f, 0.3f, 0.7f}, {29.3f, 0.6f, -0.35f}, {36.1f, -0.35f, 0.6f}, {47.9f, 0.45f, 0.3f}, {58.7f, 0.3f, 0.45f}, {71.3f, -0.35f, 0.25f}, {83.9f, 0.25f, -0.35f}}};
// No walls: the ground close by, then a few far echoes and very little that lasts.
static const Venue kOpenAir = {60, 0.55f, 0.14f, 1.08f, 1.1f, 2200,
    {{5.3f, 0.7f, 0.1f}, {7.9f, 0.1f, 0.7f}, {83.3f, 0.4f, 0.15f}, {109.7f, 0.12f, 0.38f}, {151.3f, 0.26f, 0.1f}, {187.9f, 0.1f, 0.24f}, {239.1f, 0.14f, 0.07f}, {283.7f, 0.05f, 0.12f}}};

static const Venue *venueNamed(int venue) {
    switch (venue) {
        case SGStageVenueVoice: case SGStageVenueStudio: return &kStudio;
        case SGStageVenueClub: return &kClub;
        case SGStageVenueHall: return &kHall;
        case SGStageVenueOpenAir: return &kOpenAir;
        default: return NULL;
    }
}

// What a part glides to, and is at. Neutral: the angle 0, the rest 1.
enum { kAngle, kGain, kSides, kShare, kGlides };

typedef struct {
    atomic_uint wanted[kGlides];
    float now[kGlides];
    bool moved;               // it was placed in the last run: the filters below hold its sound
    float past[kPast];        // its middle above kLowHz
    unsigned at;
    float low, shadow[2];
    float middlePower, sidePower, kept;   // the last: the gain that gives back what the sides lost
} Part;

struct SGSingStage {
    Part parts[SGStageParts];
    atomic_uint headWanted, widthWanted, roomWanted;
    atomic_int venueWanted;
    float head, width;
    float limit;                    // the limiter's gain

    // The venue. `room` is what is heard of it, faded out before another takes its place.
    int venue;
    float room, rate;
    uint64_t rings;                 // frames it still rings after the last sound sent to it
    const Venue *made;
    int taps[kTaps], before, lines[kLines], spreads[kSpreads];
    float feedback[kLines], dull, cut, damped[kLines];
    float opens;                    // 0 to 1: the sound comes into a new venue over 20 ms, or its first echoes would click
    unsigned earlyAt, lineAt;
    float early[kEarly], line[kLines][kLine], spread[kSpreads][kSpread];

    float input[SGStageParts][2][kSGStageFrames], sum[2][kSGStageFrames], send[kSGStageFrames], wet[2][kSGStageFrames];
};

static float load(atomic_uint *slot) {
    uint32_t bits = atomic_load_explicit(slot, memory_order_relaxed);
    float value;
    memcpy(&value, &bits, sizeof value);
    return value;
}

static void store(atomic_uint *slot, float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof bits);
    atomic_store_explicit(slot, bits, memory_order_relaxed);
}

static float between(float value, float low, float high, float otherwise) {
    return isfinite(value) ? fminf(high, fmaxf(low, value)) : otherwise;
}

#pragma mark - any thread

SGStageSpot SGStageHome(SGStagePlace place) {
    switch (place) {
        case SGStageDrums: return (SGStageSpot){0, 5};
        case SGStageBass: return (SGStageSpot){-45, 2.5f};
        case SGStageOther: return (SGStageSpot){45, 2.5f};
        case SGStageBand: return (SGStageSpot){0, 5};
        default: return (SGStageSpot){0, SGStageNearest};
    }
}

float SGStageHeardAngle(SGStagePlace place, SGStageSpot spot) {
    SGStageSpot home = SGStageHome(place);
    // Exactly none at home: the sum below may round to a hair more.
    if (spot.degrees == home.degrees && spot.meters == home.meters) return 0;
    float angle = spot.degrees * (float)M_PI / 180, homeAngle = home.degrees * (float)M_PI / 180;
    float moved = hypotf(spot.meters * sinf(angle) - home.meters * sinf(homeAngle), spot.meters * cosf(angle) - home.meters * cosf(homeAngle));
    return angle * fminf(1, moved / kLeavesHome);
}

void SGSingStageSetPlace(SGSingStage *stage, SGStagePlace place, SGStageSpot spot) {
    SGStageSpot home = SGStageHome(place);
    spot.degrees = between(spot.degrees, -90, 90, home.degrees);
    spot.meters = between(spot.meters, SGStageNearest, SGStageFarthest, home.meters);
    float angle = SGStageHeardAngle(place, spot), gain;
    // From its home out to the farthest the power falls to 1/6.5, for the voice that of its distance; to the nearest, up to kNearGain.
    if (spot.meters >= home.meters) gain = 1 / sqrtf(1 + (SGStageFarthest - 1) * (spot.meters - home.meters) / (SGStageFarthest - home.meters));
    else gain = 1 + (kNearGain - 1) * (home.meters - spot.meters) / (home.meters - SGStageNearest);
    Part *part = &stage->parts[place == SGStageBand ? SGStageOther : place];
    store(&part->wanted[kAngle], angle);
    store(&part->wanted[kGain], gain);
    store(&part->wanted[kSides], 1 - (1 - kSidesLeft) * fabsf(sinf(angle)));
    store(&part->wanted[kShare], 0.5f + 0.5f * (spot.meters - SGStageNearest) / (SGStageFarthest - SGStageNearest));
}

void SGSingStageSetHead(SGSingStage *stage, float radians) {
    store(&stage->headWanted, isfinite(radians) ? remainderf(radians, 2 * (float)M_PI) : 0);
}

void SGSingStageSetWidth(SGSingStage *stage, float width) {
    store(&stage->widthWanted, between(width, 0, 2, 1));
}

void SGSingStageSetVenue(SGSingStage *stage, SGStageVenue venue, float room) {
    store(&stage->roomWanted, between(room, 0, 1, 0));
    atomic_store_explicit(&stage->venueWanted, venueNamed(venue) ? venue : SGStageVenueOff, memory_order_relaxed);
}

SGSingStage *SGSingStageCreate(void) {
    // The venue's lines are pages never touched until one is chosen.
    SGSingStage *stage = calloc(1, sizeof *stage);
    if (!stage) return NULL;
    for (int p = 0; p < SGStageParts; p++) {
        SGSingStageSetPlace(stage, p, SGStageHome(p));
        for (int g = 0; g < kGlides; g++) stage->parts[p].now[g] = load(&stage->parts[p].wanted[g]);
        stage->parts[p].kept = 1;
    }
    SGSingStageSetWidth(stage, 1);
    stage->width = stage->limit = 1;
    return stage;
}

void SGSingStageFree(SGSingStage *stage) {
    free(stage);
}

#pragma mark - the render thread

float *SGSingStageInput(SGSingStage *stage, SGStagePlace part, int channel) {
    return stage->input[part][channel];
}

static bool plain(const float *values) {
    return values[kAngle] == 0 && values[kGain] == 1 && values[kSides] == 1;
}

bool SGSingStageActs(SGSingStage *stage) {
    if (stage->head != 0 || load(&stage->headWanted) != 0 || stage->width != 1 || load(&stage->widthWanted) != 1) return true;
    if (stage->limit != 1 || stage->room > 0 || stage->rings) return true;
    if (atomic_load_explicit(&stage->venueWanted, memory_order_relaxed) && load(&stage->roomWanted) > 0) return true;
    for (int p = 0; p < SGStageParts; p++) {
        Part *part = &stage->parts[p];
        float wanted[kGlides];
        for (int g = 0; g < kGlides; g++) wanted[g] = load(&part->wanted[g]);
        if (!plain(part->now) || !plain(wanted)) return true;
    }
    return false;
}

static void silence(SGSingStage *stage) {
    memset(stage->early, 0, sizeof stage->early);
    memset(stage->line, 0, sizeof stage->line);
    memset(stage->spread, 0, sizeof stage->spread);
    memset(stage->damped, 0, sizeof stage->damped);
    stage->cut = 0;
    stage->rings = 0;
}

void SGSingStageReset(SGSingStage *stage) {
    for (int p = 0; p < SGStageParts; p++) stage->parts[p].moved = false;
    if (stage->rings) silence(stage);
}

// Where a part is put at an angle: each ear's gain, delay in frames and low-pass coefficient (1 passes).
typedef struct { float gain[2], delay[2], shadow[2]; } Placement;

static Placement placementAt(float angle, float delayFrames) {
    if (angle == 0) return (Placement){{1, 1}, {0, 0}, {1, 1}};
    // From -1 (the left ear) to 1 (the right): behind sounds as the front does, as it does to two ears.
    float side = sinf(angle), far = fabsf(side);
    // Equal power, with straight ahead at 1 each: the gains' squares always add up to 2.
    float pan = (kPanWidth * side + 1) * (float)M_PI_4;
    float left = (float)M_SQRT2 * cosf(pan), right = (float)M_SQRT2 * sinf(pan);
    float delay = far * delayFrames, shadow = 1 - far * (1 - kShadow);
    return side > 0 ? (Placement){{left, right}, {delay, 0}, {shadow, 1}} : (Placement){{left, right}, {0, delay}, {1, shadow}};
}

static float glide(float now, float to, float step) {
    return fabsf(to - now) < 1e-4f ? to : now + (to - now) * step;
}

// `now` the short way round toward `to`, landing on it.
static float turn(float now, float to, float step) {
    float left = remainderf(to - now, 2 * (float)M_PI);
    return fabsf(left) < 1e-4f ? to : remainderf(now + left * step, 2 * (float)M_PI);
}

static void runPart(SGSingStage *stage, int p, float headFrom, float headTo, float widthFrom, float widthTo, float step, const float *amount, int frames) {
    Part *part = &stage->parts[p];
    float from[kGlides], to[kGlides];
    for (int g = 0; g < kGlides; g++) {
        from[g] = part->now[g];
        to[g] = part->now[g] = glide(from[g], load(&part->wanted[g]), step);
    }
    const float *left = stage->input[p][0], *right = stage->input[p][1];
    float *outLeft = stage->sum[0], *outRight = stage->sum[1], *send = stage->send;
    if (stage->venue && (stage->venue != SGStageVenueVoice || p == SGStageVoice)) {
        float share = from[kShare], shareStep = (to[kShare] - share) / frames;
        for (int i = 0; i < frames; i++) send[i] += amount[i] * (share + shareStep * i) * (left[i] + right[i]) * 0.5f;
    }
    if (p == SGStageVoice) widthFrom = widthTo = 1;
    if (plain(from) && plain(to) && headFrom == 0 && headTo == 0 && widthFrom == 1 && widthTo == 1) {
        for (int i = 0; i < frames; i++) outLeft[i] += left[i], outRight[i] += right[i];
        part->moved = false;
        return;
    }
    Placement a = placementAt(from[kAngle] + headFrom, kFarDelay * stage->rate), b = placementAt(to[kAngle] + headTo, kFarDelay * stage->rate);
    float lows = p == SGStageVoice ? 0 : 1 - expf(-2 * (float)M_PI * kLowHz / stage->rate);
    if (!part->moved) {
        part->moved = true;
        float middle = (left[0] + right[0]) * 0.5f;
        part->low = lows ? middle : 0;
        for (int i = 0; i < kPast; i++) part->past[i] = middle - part->low;
        part->shadow[0] = part->shadow[1] = middle - part->low;
        part->middlePower = part->sidePower = 0;
        part->kept = 1;
    }
    // The gain that hands the power the sides lose to the whole part, from its power of late.
    float middlePower = 0, sidePower = 0;
    for (int i = 0; i < frames; i++) {
        float m = left[i] + right[i], s = left[i] - right[i];
        middlePower += m * m, sidePower += s * s;
    }
    float follow = 1 - expf(-(float)frames / (kPowerSeconds * stage->rate));
    part->middlePower += (middlePower / frames - part->middlePower) * follow;
    part->sidePower += (sidePower / frames - part->sidePower) * follow;
    float all = part->middlePower + part->sidePower, left2 = part->middlePower + part->sidePower * to[kSides] * to[kSides];
    float keptFrom = part->kept, keptTo = to[kSides] == 1 ? 1 : all > 1e-9f ? sqrtf(all / fmaxf(left2, all * kSidesLeft * kSidesLeft)) : keptFrom;
    keptTo = part->kept = glide(keptFrom, keptTo, step);
    for (int i = 0; i < frames; i++) {
        float t = (float)(i + 1) / frames;
        float middle = (left[i] + right[i]) * 0.5f;
        float gain = (from[kGain] + (to[kGain] - from[kGain]) * t) * (keptFrom + (keptTo - keptFrom) * t);
        float side = (left[i] - right[i]) * 0.5f * (from[kSides] + (to[kSides] - from[kSides]) * t) * (widthFrom + (widthTo - widthFrom) * t);
        part->low += lows * (middle - part->low);
        part->past[++part->at % kPast] = middle - part->low;
        float ear[2];
        for (int c = 0; c < 2; c++) {
            float delay = a.delay[c] + (b.delay[c] - a.delay[c]) * t;
            unsigned whole = (unsigned)delay;
            float rest = delay - whole;
            float heard = part->past[(part->at - whole) % kPast] * (1 - rest) + part->past[(part->at - whole - 1) % kPast] * rest;
            part->shadow[c] += (a.shadow[c] + (b.shadow[c] - a.shadow[c]) * t) * (heard - part->shadow[c]);
            ear[c] = part->low + (a.gain[c] + (b.gain[c] - a.gain[c]) * t) * part->shadow[c];
        }
        outLeft[i] += gain * (ear[0] + side);
        outRight[i] += gain * (ear[1] - side);
    }
}

#pragma mark - the venue

static void makeVenue(SGSingStage *stage, int venue) {
    if (stage->rings) silence(stage);
    stage->opens = 0;
    stage->venue = venue;
    const Venue *made = stage->made = venueNamed(venue);
    if (!made) return;
    float perMS = stage->rate / 1000;
    for (int t = 0; t < kTaps; t++) stage->taps[t] = (int)(made->taps[t].ms * perMS);
    stage->before = (int)(made->before * perMS);
    for (int l = 0; l < kLines; l++) {
        // Odd, so no two share a factor of 2 and their echoes seldom fall together.
        stage->lines[l] = MIN(kLine - 1, (int)(kLineMS[l] * made->size * perMS) | 1);
        stage->feedback[l] = powf(10, -3 * stage->lines[l] / (made->seconds * stage->rate)) / sqrtf(kLines);
    }
    for (int s = 0; s < kSpreads; s++) stage->spreads[s] = MIN(kSpread - 1, (int)(kSpreadMS[s] * perMS) | 1);
    stage->dull = 1 - expf(-2 * (float)M_PI * made->dull / stage->rate);
}

static void runVenue(SGSingStage *stage, int frames) {
    const Venue *venue = stage->made;
    float cut = 1 - expf(-2 * (float)M_PI * kLowHz / stage->rate);
    for (int i = 0; i < frames; i++) {
        stage->opens = fminf(1, stage->opens + 50 / stage->rate);
        float sent = stage->send[i] * stage->opens;
        stage->cut += cut * (sent - stage->cut);
        // The lows stay out of the room: they would only cloud it.
        stage->early[++stage->earlyAt % kEarly] = sent - stage->cut;
        float left = 0, right = 0;
        for (int t = 0; t < kTaps; t++) {
            float heard = stage->early[(stage->earlyAt - stage->taps[t]) % kEarly];
            left += venue->taps[t].left * heard, right += venue->taps[t].right * heard;
        }
        float in = stage->early[(stage->earlyAt - stage->before) % kEarly];
        unsigned at = ++stage->lineAt;
        // Four all-passes smear each sound before the lines take it, so the tail starts as a wash and not as eight echoes.
        for (int s = 0; s < kSpreads; s++) {
            float old = stage->spread[s][(at - stage->spreads[s]) % kSpread], g = s < 2 ? 0.7f : 0.6f;
            float next = in - g * old;
            stage->spread[s][at % kSpread] = next;
            in = old + g * next;
        }
        float out[kLines];
        for (int l = 0; l < kLines; l++) {
            stage->damped[l] += stage->dull * (stage->line[l][(at - stage->lines[l]) % kLine] - stage->damped[l]);
            out[l] = stage->damped[l];
        }
        float tailLeft = out[0] - out[2] + out[4] - out[6], tailRight = out[1] - out[3] + out[5] - out[7];
        for (int l = 0; l < kLines; l++) out[l] *= stage->feedback[l];
        // A Hadamard matrix: each line feeds all of them, no power made or lost.
        for (int half = 1; half < kLines; half *= 2) {
            for (int l = 0; l < kLines; l++) {
                if (l & half) continue;
                float a = out[l], b = out[l + half];
                out[l] = a + b, out[l + half] = a - b;
            }
        }
        for (int l = 0; l < kLines; l++) stage->line[l][at % kLine] = out[l] + in * 0.5f;
        stage->wet[0][i] = venue->early * left + venue->tail * tailLeft;
        stage->wet[1][i] = venue->early * right + venue->tail * tailRight;
    }
}

#pragma mark -

void SGSingStageRun(SGSingStage *stage, float rate, float *left, float *right, const float *amount, int frames) {
    if (rate != stage->rate) {
        stage->rate = rate;
        makeVenue(stage, stage->venue);
    }
    float step = 1 - expf(-(float)frames / (kGlide * rate));
    // The venue: another is heard only once this one has faded.
    int venueTo = atomic_load_explicit(&stage->venueWanted, memory_order_relaxed);
    if (stage->room == 0 && venueTo != stage->venue) makeVenue(stage, venueTo);
    float roomFrom = stage->room, roomTo = stage->room = glide(roomFrom, venueTo == stage->venue && venueTo ? load(&stage->roomWanted) : 0, step);

    float headFrom = stage->head, headTo = stage->head = turn(headFrom, load(&stage->headWanted), step);
    float widthFrom = stage->width, widthTo = stage->width = glide(widthFrom, load(&stage->widthWanted), step);
    memset(stage->sum, 0, sizeof stage->sum);
    memset(stage->send, 0, sizeof stage->send);
    for (int p = 0; p < SGStageParts; p++) runPart(stage, p, headFrom, headTo, widthFrom, widthTo, step, amount, frames);
    for (int i = 0; i < frames; i++) {
        left[i] += amount[i] * (stage->sum[0][i] - left[i]);
        right[i] += amount[i] * (stage->sum[1][i] - right[i]);
    }

    float sent = 0;
    for (int i = 0; i < frames; i++) sent = fmaxf(sent, fabsf(stage->send[i]));
    if (stage->made && (roomFrom > 0 || roomTo > 0)) {
        if (sent > 1e-6f) stage->rings = (uint64_t)((stage->made->seconds + 0.5f) * rate);
        if (stage->rings) {
            runVenue(stage, frames);
            for (int i = 0; i < frames; i++) {
                float room = roomFrom + (roomTo - roomFrom) * (i + 1) / frames;
                left[i] += room * stage->wet[0][i];
                right[i] += room * stage->wet[1][i];
            }
            if (sent <= 1e-6f) stage->rings = stage->rings > (uint64_t)frames ? stage->rings - frames : 0;
            if (!stage->rings) silence(stage);
        }
    } else if (stage->rings) {
        silence(stage);
    }

    // The limiter, a step of kLimit frames at a time: over each the gain moves in a line to what it and the next one need, so it
    // is down before the peak. Only a peak in a buffer's first step comes unseen, and is cut at 1.
    float peaks[kSGStageFrames / kLimit + 2] = {0};
    int steps = (frames + kLimit - 1) / kLimit;
    for (int i = 0; i < frames; i++) peaks[i / kLimit] = fmaxf(peaks[i / kLimit], fmaxf(fabsf(left[i]), fabsf(right[i])));
    float release = 1 - expf(-(float)kLimit / (kRelease * rate));
    for (int s = 0; s < steps; s++) {
        float gain = stage->limit, peak = fmaxf(peaks[s], peaks[s + 1]);
        float to = fminf(glide(gain, 1, release), peak > 1 ? kCeiling / peak : 1);
        stage->limit = to;
        if (gain == 1 && to == 1) continue;
        int first = s * kLimit, count = MIN(kLimit, frames - first);
        for (int i = 0; i < count; i++) {
            float g = gain + (to - gain) * (i + 1) / count;
            left[first + i] = fmaxf(-1, fminf(left[first + i] * g, 1));
            right[first + i] = fmaxf(-1, fminf(right[first + i] * g, 1));
        }
    }
}
