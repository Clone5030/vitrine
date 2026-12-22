#import <AVFoundation/AVFoundation.h>
#import <os/lock.h>
#import <pthread.h>
#import <stdatomic.h>
#import "SGSingEngine.h"
#import "SGSingSeparator.h"
#import "Shared/AudioEffects/SGDSPEffects.h"

// Frames below are counted at 44.1 kHz; at 48 kHz, the other rate Spotify's output runs at (from 9.2.4 it takes the
// audio session's), each lasts 8% less, which none of them needs to be exact for. Seconds go through the engine's rate,
// and the worker's window and hop are 2 s and 1.75 s at either.
enum {
    kRing = kSGSingRate * 10,        // what the rings hold: the longest lead and a window, with room to spare
    kMostWindow = kSGSingWindowFrames / (kSGSingRate / 300) * (kSGSingEngineRate48 / 300),   // a window at 48 kHz
    kLongestLead = kSGSingRate * 6,
    kShortestLead = kSGSingRate * 5 / 2,
};
// The lead asked for over a window: this many times the model's average time, and this much more. Just before each
// window lands, the vocals separated ahead of what plays are down to half the model's time and the spare, which must
// stay above the reserve with room for a window that comes in late.
static const double kLeadPerModelTime = 1.5, kLeadSpare = 0.75;
// The vocals come in and go out over this long, so the switch and the lead filling do not click.
static const float kFadeSeconds = 0.1f;
// Changes in what Spotify's clock runs ahead of what plays, kept for SGSingEngineLeadAt: a fill or two's worth, as
// it is read soon after each report; and the moments last asked about, kept for as long as their report stands.
enum { kHistory = 1024, kAsked = 8 };
// Hysteresis, so a model about as fast as the song fades the vocals out once rather than at every window: the mix
// goes back to the song as it is when the vocals separated ahead of what plays fall under the reserve (more than
// the fade), and comes back to them only with a full hop separated ahead, which the lead (a window, 1.5 times the
// model's time and the spare) reaches just as each window lands. At a start (a song, a seek, work resuming) they come
// in sooner, once the next window will land in time (startsAt). Time spent so after the vocals were first in comes
// out of a budget, renewed by that long with the vocals in throughout; spent, the engine gives up (SGSingEngineGaveUp).
// While a faster copy is on its way (SGSingEngineHoldBudget) none is spent, and the budget starts full once it is in.
static const uint64_t kReserve = kSGSingRate * 12 / 100;
static const uint64_t kReturn = kSGSingEngineHop;
static const uint64_t kBudget = kSGSingRate * 8;
// The loudness the Sing page draws: per tenth of a second of the song, kept for the last kLevelSlots of them.
enum { kLevelBlock = kSGSingRate / 10, kLevelSlots = 128 };
// How often the worker looks for a new window; and after this many looks at a `written` that has not moved (0.5 s,
// longer than any IO buffer: Spotify paused, or its decoder stalled) it sleeps until a render moves it.
// The worker's span at 48 kHz fits the window buffers.
_Static_assert((long long)kMostWindow * kSGSingRate >= (long long)kSGSingWindowFrames * kSGSingEngineRate48, "kMostWindow");
static const useconds_t kPoll = 10000;
static const unsigned kStillPolls = 500000 / kPoll;
// Spatial voice: at 90 degrees the pan goes this far of the way to one ear, the far ear hears the voice this
// many frames late (0.65 ms, sound's way around a head) and through a one-pole low-pass of this coefficient
// (about 3 kHz); the angle glides to where it is set over this long.
static const float kVoiceWidth = 0.5f;
static const float kVoiceDelaySeconds = 0.00065f;
static const float kVoiceShadow = 0.35f;
static const float kVoiceGlideSeconds = 0.05f;
// Distance and Room, with Spatial voice on: the voice is at its own level at kNearest and quieter farther off, by the
// square root of the distance (gentler than a free field's 1/d, so the far end still sings); the room's share grows from
// half of Room's at the nearest to all of it at the farthest. The room is AUReverb2's medium room, wet only, fed the
// voice's middle so its tail stays put as the head turns, and let ring kRoomTailSeconds after the voice stops reaching it.
static const float kNearest = 1, kFarthest = 6.5f;
static const int kRoomPreset = 2;
static const float kRoomTailSeconds = 4;

// What the song less its vocals is split into, where the model gives the drums and the bass: they and the rest.
enum { kDrums, kBass, kOther, kInstruments };

struct SGSingEngine {
    float *left, *right;                    // rings, a frame at position p at p % kRing
    float *stemRings[kSGSingMostStems][2];  // the vocals', the drums' and the bass's, silent where the model gives none

    // Positions in frames of Spotify's sound since the engine was made: what was pulled, what was played,
    // and up to where the vocals are in.
    _Atomic uint64_t written, played, ready;
    _Atomic uint64_t base;        // where the worker starts over, at the latest flush
    atomic_uint generation;       // counts the flushes
    atomic_bool flushAsked, on, paused, hasSeparator;
    atomic_bool mixing, gaveUp;   // the render's, for the stats and Sing.x
    atomic_bool freshBudget;      // switched on again: the render starts the budget over
    atomic_bool budgetHeld;       // a faster copy is on its way: falling behind spends no budget
    _Atomic uint64_t spent;       // the render's `recovering`, for the stats
    _Atomic uint64_t dropped;     // frames of held sound never played: flushes
    _Atomic uint64_t aheadStops;  // renders whose reading ahead stopped where Spotify's mixer had no sound yet
    // What Spotify's clock had counted past what plays, at each render that changed it (written less played,
    // plus dropped: a flush leaves it as it was), with when; `historyCount` counts the entries made.
    struct { _Atomic double at; _Atomic uint64_t ahead; } history[kHistory];
    _Atomic uint64_t historyCount;
    struct { double when; uint64_t ahead; } asked[kAsked];
    unsigned askedNext;
    atomic_uint levelBits, targetLead, voiceAngleBits;
    atomic_uint instrumentBits[kInstruments];   // SGSingEngineSetInstruments' gains
    atomic_bool spatial;                // Spatial voice on: Distance and Room apply
    atomic_uint distanceBits, roomBits; // meters, and 0 to 1
    atomic_uint widthBits;              // the instruments' stereo width, 1 as the song has it
    SGDSPReverb *rooms[2];              // at 44.1 and at 48 kHz; NULL where AUReverb2 is missing (the Mac): no room
    SGDSPReverb *room;                  // the render's: the one at its rate
    float *send[2];                     // the room's input and output, kSGDSPEffectMaxFrames each
    float directGain, sendGain, width;  // the render's, gliding to what Distance, Room and width ask for
    uint64_t roomTail;                  // frames the room still rings after the voice stops reaching it
    atomic_uint leadCap;          // frames the lead may hold at most, separating or not (SGSingEngineSetLeadCap)
    atomic_uint rate;             // frames a second of Spotify's sound (SGSingEngineSetRate)

    // The render thread's own.
    float renderRate;             // `rate` when the rings last started over, which a new rate always makes them do
    bool running;                 // the rings are in use: Sing is on, or the lead is not given back yet
    float amount, vocalsGain, otherGain;
    float instrumentGain[kInstruments];
    bool established;             // the vocals have been in since the rings last started over or the work resumed
    bool wasWorking;              // the last render's: working resumed (after a heat hold, a new model) starts over
    uint64_t recovering, steady;  // frames short of vocals since they were in, and frames in with them since
    float voiceAngle;             // where the voice is now, gliding to voiceAngleBits
    float shadowLeft, shadowRight;   // the low-passes' last outputs, an ear each
    uint64_t ahead;               // the last entry made in `history`

    // The worker's.
    pthread_t worker;
    atomic_bool alive;
    dispatch_semaphore_t wake;    // slept on while off, held or without a model; the setters and Destroy signal it
    atomic_bool sleeping;         // asleep on `wake` until `written` moves: the one render that moves it signals
    os_unfair_lock lock;          // the separator, the error, `asked` and `rest`
    struct { uint64_t from, to; unsigned generation; } rest;   // SGSingEngineSetBreak's, for the rings of that generation
    void *separator;              // retained
    NSString *error;
    float *window[2], *stems[kSGSingMostStems][2];  // at the song's rate, kMostWindow each: the vocals, the drums, the bass
    bool gaveInstruments;          // a model has given the drums and the bass: their rings are written from then on
    // At 48 kHz: the window converted to the model's rate and its stems back, one at a time.
    AVAudioConverter *toModel, *fromModel;
    AVAudioPCMBuffer *song, *model, *modelStem, *songStems[kSGSingMostStems];

    _Atomic uint64_t windows, rested, failures, dryFrames, averageMicroseconds;

    // The worker's loudness of the vocals and the instruments per block, the block's number written last; and the next
    // block it measures.
    struct { _Atomic uint64_t block; atomic_uint vocals, instruments[kInstruments]; } levels[kLevelSlots];
    uint64_t nextLevel;
};

static float loadFloat(atomic_uint *slot) {
    uint32_t bits = atomic_load_explicit(slot, memory_order_relaxed);
    float value;
    memcpy(&value, &bits, sizeof value);
    return value;
}

static void storeFloat(atomic_uint *slot, float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof bits);
    atomic_store(slot, bits);
}

#pragma mark - the render thread

// Starts the rings over where the mixer is now.
static void startOver(SGSingEngine *engine) {
    unsigned rate = atomic_load_explicit(&engine->rate, memory_order_relaxed);
    engine->renderRate = rate;
    engine->room = engine->rooms[rate == kSGSingEngineRate48];
    // The room's tail is the old place's: it does not ring on over the new one.
    if (engine->room) SGDSPReverbReset(engine->room);
    engine->roomTail = 0;
    uint64_t written = atomic_load_explicit(&engine->written, memory_order_relaxed);
    atomic_fetch_add(&engine->dropped, written - atomic_load_explicit(&engine->played, memory_order_relaxed));
    atomic_store(&engine->played, written);
    atomic_store(&engine->base, written);
    atomic_fetch_add(&engine->generation, 1);
    engine->amount = 0;
    engine->established = false;
    atomic_store(&engine->mixing, false);
}

// `count` frames from the mixer into the rings at `at`, in up to two runs where the ring wraps. With `kept`, it stops
// at the first part the mixer marks silent and sets the frames before it.
static OSStatus pullInto(SGSingEngine *engine, uint64_t at, uint64_t count, SGSingPull pull, void *context, uint64_t *kept) {
    if (kept) *kept = 0;
    while (count) {
        uint64_t index = at % kRing, run = MIN(count, kRing - index);
        UInt32 sounding = (UInt32)run;
        OSStatus status = pull(context, (UInt32)run, engine->left + index, engine->right + index, kept ? &sounding : NULL);
        if (status != noErr) return status;
        if (kept) *kept += sounding;
        if (sounding < run) return noErr;
        at += run;
        count -= run;
    }
    return noErr;
}

static void gainsFor(float level, float *vocals, float *other) {
    level = fmaxf(0, fminf(level, 2));
    *vocals = fminf(level, 1);
    *other = level <= 1 ? 1 : 2 - level;
}

// Where the voice is put at an angle: each ear's gain, delay in frames and low-pass coefficient (1 passes).
typedef struct {
    float gain[2], delay[2], shadow[2];
} Placement;

static Placement placementAt(float angle, float delayFrames) {
    if (angle == 0) return (Placement){{1, 1}, {0, 0}, {1, 1}};
    // From -1 (the left ear) to 1 (the right): behind sounds as the front does, as it does to two ears.
    float side = sinf(angle), far = fabsf(side);
    // Equal power, with straight ahead at 1 each: the gains' squares always add up to 2.
    float pan = (kVoiceWidth * side + 1) * (float)M_PI_4;
    float gainLeft = (float)M_SQRT2 * cosf(pan), gainRight = (float)M_SQRT2 * sinf(pan);
    float delay = far * delayFrames, shadow = 1 - far * (1 - kVoiceShadow);
    return side > 0 ? (Placement){{gainLeft, gainRight}, {delay, 0}, {shadow, 1}}
                    : (Placement){{gainLeft, gainRight}, {0, delay}, {1, shadow}};
}

static inline float middleAt(SGSingEngine *engine, uint64_t position) {
    uint64_t index = position % kRing;
    return (engine->stemRings[0][0][index] + engine->stemRings[0][1][index]) * 0.5f;
}

// The vocals' middle `delay` frames before `position`, between two frames; at once where that is before the
// rings started over at `base`, whose frames are a different moment's.
static inline float middleBefore(SGSingEngine *engine, uint64_t position, uint64_t base, float delay) {
    uint64_t whole = (uint64_t)delay;
    float part = delay - (float)whole;
    if (position < base + whole + 1) return middleAt(engine, position);
    return middleAt(engine, position - whole) * (1 - part) + middleAt(engine, position - whole - 1) * part;
}

// The frames of vocals ahead a start needs: what plays until the next window lands, and twice the reserve, as at one
// reserve they go back and a window can land late; never more than kReturn. The window lands once the sound it takes
// is in, at the pace the mixer has given it since the rings started over (up to twice what plays, less where Spotify
// decodes slowly), and the model has run.
static int64_t startsAt(SGSingEngine *engine, uint64_t written, uint64_t played, uint64_t ready, UInt32 frames) {
    uint64_t base = atomic_load_explicit(&engine->base, memory_order_relaxed);
    if (!atomic_load_explicit(&engine->windows, memory_order_relaxed) || written <= base) return kReturn;
    double pace = (double)(written - base) / (double)MAX(played - base, 1), window = (double)kSGSingWindowFrames / kSGSingRate * engine->renderRate;
    double missing = fmax(0, (double)ready + window - (double)written) / fmax(pace, 1);
    double model = atomic_load_explicit(&engine->averageMicroseconds, memory_order_relaxed) / 1e6 * engine->renderRate;
    return MIN((int64_t)kReturn, (int64_t)(missing + model) + (int64_t)kReserve * 2 + frames);
}

OSStatus SGSingEngineRender(SGSingEngine *engine, UInt32 frames, float *left, float *right, SGSingPull pull, void *context) {
    // Larger than any slice an output asks for, and more than the rings leave room for: passed as it is.
    if (frames > kSGSingRate / 4) return pull(context, frames, left, right, NULL);
    bool on = atomic_load_explicit(&engine->on, memory_order_relaxed);
    if (!engine->running) {
        if (!on) return pull(context, frames, left, right, NULL);
        engine->running = true;
        atomic_store_explicit(&engine->flushAsked, false, memory_order_relaxed);
        startOver(engine);
    }
    // Acquire: a flush SGSingEngineSetRate asked for brings its rate with it to startOver.
    if (atomic_exchange_explicit(&engine->flushAsked, false, memory_order_acquire)) startOver(engine);
    if (atomic_exchange_explicit(&engine->freshBudget, false, memory_order_relaxed)) engine->recovering = engine->steady = 0;

    uint64_t written = atomic_load_explicit(&engine->written, memory_order_relaxed);
    uint64_t played = atomic_load_explicit(&engine->played, memory_order_relaxed);
    uint64_t held = written - played;
    bool working = on && !atomic_load_explicit(&engine->paused, memory_order_relaxed)
                   && atomic_load_explicit(&engine->hasSeparator, memory_order_relaxed)
                   && !atomic_load_explicit(&engine->gaveUp, memory_order_relaxed);
    // Separating: up to twice what plays while the lead fills, half while a shorter target is reached. Not separating
    // (off, held, given up, no model), what plays: the lead held plays on as it is, nothing skipped, until a flush
    // (Spotify seeks, skips, stops, or Sing.x seeks it back to what is heard at a pause), and none is built. Either way
    // never more than the cap, which it drains down to at half speed, every frame still played.
    int64_t cap = atomic_load_explicit(&engine->leadCap, memory_order_relaxed);
    int64_t target = atomic_load_explicit(&engine->targetLead, memory_order_relaxed);
    bool capped = cap < target;
    int64_t want = MIN(working ? target : (int64_t)held, cap) - (int64_t)held;
    int64_t count = (int64_t)frames + MAX(-(int64_t)frames / 2, MIN(want, (int64_t)frames));
    count = MAX(count, (int64_t)frames - (int64_t)held);
    count = MIN(count, (int64_t)(kRing - kMostWindow) - (int64_t)held);
    if (count > 0) {
        // What this render plays and the lead does not hold is pulled whatever it is. The rest reads ahead, and a part of
        // it the mixer marks silent is sound Spotify has not decoded yet: it is not taken into the lead, and reading ahead
        // stops there until the next render.
        uint64_t need = (uint64_t)MIN(count, MAX(0, (int64_t)frames - (int64_t)held)), ahead = 0;
        OSStatus status = pullInto(engine, written, need, pull, context, NULL);
        if (status == noErr && (uint64_t)count > need) {
            status = pullInto(engine, written + need, (uint64_t)count - need, pull, context, &ahead);
            if (ahead < (uint64_t)count - need) atomic_fetch_add_explicit(&engine->aheadStops, 1, memory_order_relaxed);
        }
        if (status != noErr) {
            memset(left, 0, frames * sizeof(float));
            memset(right, 0, frames * sizeof(float));
            return status;
        }
        written += need + ahead;
        // Sequentially consistent, with the worker's store of `sleeping` and its re-read of `written`: one of the two
        // threads sees the other's write, so a worker going to sleep as this moves `written` is never left asleep.
        atomic_store(&engine->written, written);
        if (need + ahead && atomic_load(&engine->sleeping) && atomic_exchange(&engine->sleeping, false)) dispatch_semaphore_signal(engine->wake);
    }

    uint64_t ready = atomic_load_explicit(&engine->ready, memory_order_acquire);
    int64_t ahead = (int64_t)ready - (int64_t)played;
    // Work that resumes (cooled down, a model loaded again) has no vocals ahead yet: that is a start, not falling behind.
    if (working && !engine->wasWorking) {
        engine->established = false;
        engine->recovering = engine->steady = 0;
    }
    engine->wasWorking = working;
    bool mixing = atomic_load_explicit(&engine->mixing, memory_order_relaxed);
    if (mixing && (!working || ahead < (int64_t)(kReserve + frames))) {
        mixing = false;
        engine->steady = 0;
    } else if (!mixing && working && ahead >= (engine->established ? (int64_t)kReturn : startsAt(engine, written, played, ready, frames))) {
        mixing = engine->established = true;
    }
    if (mixing) {
        engine->steady += frames;
        if (engine->steady >= kBudget) engine->recovering = 0;
    } else if (capped || atomic_load_explicit(&engine->budgetHeld, memory_order_relaxed)) {
        // Short of vocals for the cap, not the model: none of the budget is spent.
        engine->recovering = 0;
    } else if (working && engine->established) {
        engine->recovering += frames;
        if (engine->recovering >= kBudget) atomic_store_explicit(&engine->gaveUp, true, memory_order_relaxed);
    }
    atomic_store_explicit(&engine->mixing, mixing, memory_order_relaxed);
    atomic_store_explicit(&engine->spent, engine->recovering, memory_order_relaxed);
    float vocalsTo, otherTo;
    gainsFor(loadFloat(&engine->levelBits), &vocalsTo, &otherTo);
    float vocalsStep = (vocalsTo - engine->vocalsGain) / frames, otherStep = (otherTo - engine->otherGain) / frames;
    float directTo = 1, sendTo = 0, widthTo = 1;
    if (atomic_load_explicit(&engine->spatial, memory_order_relaxed)) {
        widthTo = loadFloat(&engine->widthBits);
        float distance = fmaxf(kNearest, loadFloat(&engine->distanceBits)), room = loadFloat(&engine->roomBits);
        directTo = sqrtf(kNearest / distance);
        sendTo = engine->room ? room * (0.5f + 0.5f * (distance - kNearest) / (kFarthest - kNearest)) : 0;
    }
    // The drums, the bass and the rest at levels of their own: none of it is worked out with all three as the song has them.
    float instrumentTo[kInstruments], instrumentStep[kInstruments];
    bool balanced = false;
    for (int k = 0; k < kInstruments; k++) {
        instrumentTo[k] = loadFloat(&engine->instrumentBits[k]);
        instrumentStep[k] = (instrumentTo[k] - engine->instrumentGain[k]) / frames;
        balanced |= instrumentTo[k] != 1 || engine->instrumentGain[k] != 1;
    }
    float directStep = (directTo - engine->directGain) / frames, sendStep = (sendTo - engine->sendGain) / frames;
    float widthStep = (widthTo - engine->width) / frames;
    bool sending = engine->room && (sendTo > 0 || engine->sendGain > 0 || engine->roomTail > 0);
    float rate = engine->renderRate, fade = 1.0f / (kFadeSeconds * rate), amountTo = on && mixing ? 1 : 0;

    // The voice's angle glides the short way round toward the one set, and lands on it; within the buffer
    // each ear's gain, delay and low-pass move in a straight line from where the angle was to where it is.
    float angleTo = loadFloat(&engine->voiceAngleBits), angleFrom = engine->voiceAngle;
    float turn = remainderf(angleTo - angleFrom, 2 * (float)M_PI);
    float angle = fabsf(turn) < 1e-4f ? angleTo : remainderf(angleFrom + turn * (1 - expf(-(float)frames / (kVoiceGlideSeconds * rate))), 2 * (float)M_PI);
    engine->voiceAngle = angle;
    bool placed = angleFrom != 0 || angle != 0;
    Placement from = placementAt(angleFrom, kVoiceDelaySeconds * rate), to = placementAt(angle, kVoiceDelaySeconds * rate);
    uint64_t base = atomic_load_explicit(&engine->base, memory_order_relaxed);

    uint64_t dry = 0;
    for (UInt32 i = 0; i < frames; i++) {
        uint64_t position = played + i, index = position % kRing;
        float x = engine->left[index], y = engine->right[index];
        engine->vocalsGain += vocalsStep;
        engine->otherGain += otherStep;
        engine->directGain += directStep;
        engine->sendGain += sendStep;
        engine->width += widthStep;
        for (int k = 0; balanced && k < kInstruments; k++) engine->instrumentGain[k] += instrumentStep[k];
        float voiceSend = 0;
        if (position < ready) {
            engine->amount += fmaxf(-fade, fminf(amountTo - engine->amount, fade));
            float a = engine->amount;
            float v = engine->stemRings[0][0][index], w = engine->stemRings[0][1][index];
            // The vocals where they are to sound: as separated straight ahead.
            float placedLeft = v, placedRight = w;
            if (placed) {
                float t = (float)(i + 1) / (float)frames, sides = (v - w) * 0.5f;
                float leftIn = middleBefore(engine, position, base, from.delay[0] + (to.delay[0] - from.delay[0]) * t);
                float rightIn = middleBefore(engine, position, base, from.delay[1] + (to.delay[1] - from.delay[1]) * t);
                engine->shadowLeft += (from.shadow[0] + (to.shadow[0] - from.shadow[0]) * t) * (leftIn - engine->shadowLeft);
                engine->shadowRight += (from.shadow[1] + (to.shadow[1] - from.shadow[1]) * t) * (rightIn - engine->shadowRight);
                placedLeft = (from.gain[0] + (to.gain[0] - from.gain[0]) * t) * engine->shadowLeft + sides;
                placedRight = (from.gain[1] + (to.gain[1] - from.gain[1]) * t) * engine->shadowRight - sides;
            } else {
                engine->shadowLeft = engine->shadowRight = (v + w) * 0.5f;
            }
            float voice = engine->vocalsGain * engine->directGain;
            voiceSend = a * engine->vocalsGain * engine->sendGain * (v + w) * 0.5f;
            // The song less its vocals, as it came and as it is to sound.
            float songLeft = x - v, songRight = y - w, restLeft = songLeft, restRight = songRight;
            if (balanced) {
                // Each at its gain; the rest is what the drums and the bass leave.
                const float *gain = engine->instrumentGain;
                restLeft *= gain[kOther], restRight *= gain[kOther];
                for (int k = 0; k < kOther; k++) {
                    restLeft += (gain[k] - gain[kOther]) * engine->stemRings[1 + k][0][index];
                    restRight += (gain[k] - gain[kOther]) * engine->stemRings[1 + k][1][index];
                }
            }
            // Instruments width: the rest's side (half its left less its right) scaled, its middle kept.
            float side = (engine->width - 1) * (restLeft - restRight) * 0.5f * engine->otherGain;
            left[i] = fmaxf(-1, fminf(x + a * (voice * placedLeft - v + (engine->otherGain * restLeft - songLeft) + side), 1));
            right[i] = fmaxf(-1, fminf(y + a * (voice * placedRight - w + (engine->otherGain * restRight - songRight) - side), 1));
        } else {
            engine->amount = 0;
            left[i] = x;
            right[i] = y;
            dry += working;
        }
        if (sending) engine->send[0][i % kSGDSPEffectMaxFrames] = voiceSend;
        // The room's next stretch, once its input is full or the buffer ends: rung through and added.
        if (sending && ((i + 1) % kSGDSPEffectMaxFrames == 0 || i + 1 == frames)) {
            UInt32 count = i % kSGDSPEffectMaxFrames + 1, first = i + 1 - count;
            memcpy(engine->send[1], engine->send[0], count * sizeof(float));
            SGDSPReverbRun(engine->room, engine->send[0], engine->send[1], count);
            for (UInt32 j = 0; j < count; j++) {
                left[first + j] = fmaxf(-1, fminf(left[first + j] + engine->send[0][j], 1));
                right[first + j] = fmaxf(-1, fminf(right[first + j] + engine->send[1][j], 1));
            }
        }
    }
    if (sending) engine->roomTail = sendTo > 0 || engine->sendGain > 1e-4f ? (uint64_t)(kRoomTailSeconds * rate)
                                                                          : engine->roomTail > frames ? engine->roomTail - frames : 0;
    engine->directGain = directTo;
    engine->sendGain = sendTo;
    engine->width = widthTo;
    engine->vocalsGain = vocalsTo;
    engine->otherGain = otherTo;
    for (int k = 0; k < kInstruments; k++) engine->instrumentGain[k] = instrumentTo[k];
    played += frames;
    atomic_store_explicit(&engine->played, played, memory_order_release);
    if (dry) atomic_fetch_add_explicit(&engine->dryFrames, dry, memory_order_relaxed);
    uint64_t counted = written - played + atomic_load_explicit(&engine->dropped, memory_order_relaxed);
    if (counted != engine->ahead) {
        engine->ahead = counted;
        uint64_t n = atomic_load_explicit(&engine->historyCount, memory_order_relaxed);
        atomic_store_explicit(&engine->history[n % kHistory].at, CFAbsoluteTimeGetCurrent(), memory_order_relaxed);
        atomic_store_explicit(&engine->history[n % kHistory].ahead, counted, memory_order_relaxed);
        atomic_store_explicit(&engine->historyCount, n + 1, memory_order_release);
    }
    // The lead given back and the vocals faded out: a straight pull from the next render on.
    if (!on && played == written) engine->running = false;
    return noErr;
}

#pragma mark - the worker

static void setError(SGSingEngine *engine, NSString *error) {
    os_unfair_lock_lock(&engine->lock);
    engine->error = error;
    os_unfair_lock_unlock(&engine->lock);
}

static SGSingSeparator *currentSeparator(SGSingEngine *engine) {
    os_unfair_lock_lock(&engine->lock);
    SGSingSeparator *separator = (__bridge SGSingSeparator *)engine->separator;
    os_unfair_lock_unlock(&engine->lock);
    return separator;
}

static void updateTarget(SGSingEngine *engine, double modelSeconds, unsigned rate) {
    double lead = ((double)kSGSingWindowFrames / kSGSingRate + modelSeconds * kLeadPerModelTime + kLeadSpare) * rate;
    atomic_store(&engine->targetLead, (unsigned)fmax(kShortestLead, fmin(lead, kLongestLead)));
}

// The loudness (RMS of both channels) of the vocals and of each instrument, per block not measured yet from `start`, where
// the window just separated begins, to `ready`; read from the worker's own copy of the window and its stems, as the
// render may have pulled new sound over the rings there while the model ran.
static void measureLevels(SGSingEngine *engine, int stems, uint64_t start, uint64_t ready) {
    engine->nextLevel = MAX(engine->nextLevel, (start + kLevelBlock - 1) / kLevelBlock);
    for (; (engine->nextLevel + 1) * kLevelBlock <= ready; engine->nextLevel++) {
        double vocals = 0, instruments[kInstruments] = {0};
        for (uint64_t p = engine->nextLevel * kLevelBlock; p < (engine->nextLevel + 1) * kLevelBlock; p++) {
            uint64_t i = p - start;
            float v = engine->stems[0][0][i], w = engine->stems[0][1][i], x = engine->window[0][i] - v, y = engine->window[1][i] - w;
            vocals += v * v + w * w;
            for (int s = 1; s < stems; s++) {
                v = engine->stems[s][0][i], w = engine->stems[s][1][i];
                instruments[s - 1] += v * v + w * w;
                x -= v, y -= w;
            }
            instruments[kOther] += x * x + y * y;
        }
        __typeof__(engine->levels[0]) *slot = &engine->levels[engine->nextLevel % kLevelSlots];
        storeFloat(&slot->vocals, (float)sqrt(vocals / (2 * kLevelBlock)));
        for (int k = 0; k < kInstruments; k++) storeFloat(&slot->instruments[k], (float)sqrt(instruments[k] / (2 * kLevelBlock)));
        atomic_store_explicit(&slot->block, engine->nextLevel + 1, memory_order_release);   // + 1: 0 is never written
    }
}

// `from` through `converter` as a stream of its own, into all of `to`: what the converter has not given yet is silent.
static BOOL convertWindow(AVAudioConverter *converter, AVAudioPCMBuffer *from, AVAudioPCMBuffer *to, NSError **error) {
    [converter reset];
    to.frameLength = 0;
    __block BOOL given = NO;
    AVAudioConverterOutputStatus status = [converter convertToBuffer:to error:error withInputFromBlock:^AVAudioBuffer *(AVAudioPacketCount count, AVAudioConverterInputStatus *input) {
        *input = given ? AVAudioConverterInputStatus_EndOfStream : AVAudioConverterInputStatus_HaveData;
        AVAudioBuffer *buffer = given ? nil : from;
        given = YES;
        return buffer;
    }];
    if (status == AVAudioConverterOutputStatus_Error) return NO;
    for (int c = 0; c < 2; c++) memset(to.floatChannelData[c] + to.frameLength, 0, (to.frameCapacity - to.frameLength) * sizeof(float));
    return YES;
}

// The window's stems into the worker's buffers. At 48 kHz the model, made for 44.1, hears the window converted and its
// stems are converted back. Fed 48 kHz as it is
// it found them worse on 45 of 50 songs (0.5 dB the median, 3.2 dB at worst); converted a window at a time, exactly as
// well as at 44.1 (harness/sing/README.md, 2026-12-13).
static BOOL separate(SGSingEngine *engine, SGSingSeparator *separator, bool convert, NSError **error) {
    if (convert && !convertWindow(engine->toModel, engine->song, engine->model, error)) return NO;
    float *const *from = convert ? engine->model.floatChannelData : engine->window;
    for (int s = 0; s < separator.stems; s++) {
        float *const *to = convert ? engine->modelStem.floatChannelData : engine->stems[s];
        if (s) [separator readStem:s left:to[0] right:to[1]];
        else if (![separator separateLeft:from[0] right:from[1] vocalsLeft:to[0] vocalsRight:to[1] error:error]) return NO;
        if (convert && !convertWindow(engine->fromModel, engine->modelStem, engine->songStems[s], error)) return NO;
    }
    return YES;
}

// Whether the `span` frames at `start` are all in a break: no vocals to take out, so the model does not run.
static bool inBreak(SGSingEngine *engine, unsigned generation, uint64_t start, uint64_t span) {
    os_unfair_lock_lock(&engine->lock);
    bool in = engine->rest.generation == generation && start >= engine->rest.from && start + span <= engine->rest.to;
    os_unfair_lock_unlock(&engine->lock);
    return in;
}

// A stem of the window at `start`, `span` frames, into its ring, crossfaded with the last window's up to `previousEnd`;
// silence for a NULL `stem`. The rings past `ready` are the worker's: the render thread reads only below it.
static void writeRing(float *ring, const float *stem, uint64_t start, uint64_t span, uint64_t previousEnd) {
    for (uint64_t i = 0; i < span; i++) {
        uint64_t position = start + i, index = position % kRing;
        float a = position < previousEnd ? (float)(position - start) / (float)(previousEnd - start) : 1;
        ring[index] = ring[index] * (1 - a) + (stem ? stem[i] : 0) * a;
    }
}

static void *work(void *argument) {
    SGSingEngine *engine = argument;
    pthread_setname_np("spotifyglass.sing");
    unsigned generation = UINT_MAX, still = 0;
    uint64_t start = 0, previousEnd = 0, lastWritten = 0;
    unsigned rate = kSGSingRate;
    uint64_t span = kSGSingWindowFrames, hop = kSGSingEngineHop;   // a window and the hop, in frames at `rate`
    while (atomic_load(&engine->alive)) {
        unsigned now = atomic_load(&engine->generation);
        if (now != generation) {
            generation = now;
            // A new rate always starts the rings over.
            rate = atomic_load(&engine->rate);
            span = (uint64_t)kSGSingWindowFrames * rate / kSGSingRate;
            hop = (uint64_t)kSGSingEngineHop * rate / kSGSingRate;
            start = previousEnd = atomic_load(&engine->base);
            engine->nextLevel = (start + kLevelBlock - 1) / kLevelBlock;
            atomic_store_explicit(&engine->ready, start, memory_order_release);
        }
        SGSingSeparator *separator = currentSeparator(engine);
        uint64_t written = atomic_load_explicit(&engine->written, memory_order_acquire);
        uint64_t played = atomic_load_explicit(&engine->played, memory_order_relaxed);
        if (!separator || !atomic_load(&engine->on) || atomic_load(&engine->paused)) {
            dispatch_semaphore_wait(engine->wake, DISPATCH_TIME_FOREVER);
            continue;
        }
        if (written < start + span) {
            if (written != lastWritten) {
                lastWritten = written;
                still = 0;
            } else if (++still >= kStillPolls) {
                // Woken with `written` as it was (a setter, a stray signal), it comes straight back here and sleeps on.
                atomic_store(&engine->sleeping, true);
                if (atomic_load(&engine->written) == written) dispatch_semaphore_wait(engine->wake, DISPATCH_TIME_FOREVER);
                atomic_store(&engine->sleeping, false);
                continue;
            }
            usleep(kPoll);
            continue;
        }
        // Fallen behind what plays, past the part this window would still be in time for: it starts where the sound is, with
        // nothing to crossfade with. At a start the first window is behind by the time its two seconds are in, and in time.
        uint64_t model = atomic_load(&engine->averageMicroseconds) * rate / 1000000;
        if (start < played && start + hop <= played + model) start = previousEnd = played;
        if (written < start + span) continue;
        for (int c = 0; c < 2; c++) {
            const float *ring = c ? engine->right : engine->left;
            uint64_t index = start % kRing, run = MIN(span, kRing - index);
            memcpy(engine->window[c], ring + index, run * sizeof(float));
            memcpy(engine->window[c] + run, ring, (span - run) * sizeof(float));
        }
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        NSError *error;
        BOOL separated = YES;
        int stems = separator.stems;
        bool rests = inBreak(engine, generation, start, span);
        if (rests) {
            for (int c = 0; c < 2 * stems; c++) memset(engine->stems[c / 2][c % 2], 0, span * sizeof(float));
        } else @autoreleasepool {
            separated = separate(engine, separator, rate != kSGSingRate, &error);
        }
        double took = CFAbsoluteTimeGetCurrent() - began;
        if (!separated) {
            atomic_fetch_add(&engine->failures, 1);
            setError(engine, error.localizedDescription ?: @"The model failed");
            usleep(1000000);
            continue;
        }
        setError(engine, nil);
        // A value the model got wrong is silence, not a click or a channel gone quiet.
        for (int s = 0; s < stems; s++) {
            for (int c = 0; c < 2; c++) {
                float *stem = engine->stems[s][c];
                for (uint64_t i = 0; i < span; i++) {
                    if (!isfinite(stem[i])) stem[i] = 0;
                }
            }
        }
        if (rests) {
            atomic_fetch_add(&engine->rested, 1);
        } else {
            uint64_t average = atomic_load(&engine->averageMicroseconds);
            average = atomic_load(&engine->windows) ? (uint64_t)(average * 0.8 + took * 1e6 * 0.2) : (uint64_t)(took * 1e6);
            // The time before the count: the render reads the time once a window is counted.
            atomic_store(&engine->averageMicroseconds, average);
            atomic_fetch_add(&engine->windows, 1);
            updateTarget(engine, average / 1e6, rate);
        }
        if (atomic_load(&engine->generation) != generation) continue;   // flushed meanwhile: the window is gone
        engine->gaveInstruments |= stems > 1;
        for (int s = 0; s < (engine->gaveInstruments ? kSGSingMostStems : 1); s++) {
            for (int c = 0; c < 2; c++) writeRing(engine->stemRings[s][c], s < stems ? engine->stems[s][c] : NULL, start, span, previousEnd);
        }
        if (atomic_load(&engine->generation) == generation) atomic_store_explicit(&engine->ready, start + hop, memory_order_release);
        measureLevels(engine, stems, start, start + hop);
        previousEnd = start + span;
        start += hop;
    }
    return NULL;
}

#pragma mark - any thread

SGSingEngine *SGSingEngineCreate(void) {
    SGSingEngine *engine = calloc(1, sizeof *engine);
    if (!engine) return NULL;
    engine->lock = OS_UNFAIR_LOCK_INIT;
    engine->wake = dispatch_semaphore_create(0);
    engine->left = calloc(kRing, sizeof(float));
    engine->right = calloc(kRing, sizeof(float));
    bool made = engine->left && engine->right;
    AVAudioFormat *song = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:kSGSingEngineRate48 channels:2 interleaved:NO];
    AVAudioFormat *model = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:kSGSingRate channels:2 interleaved:NO];
    engine->toModel = [[AVAudioConverter alloc] initFromFormat:song toFormat:model];
    engine->fromModel = [[AVAudioConverter alloc] initFromFormat:model toFormat:song];
    for (int i = 0; i < 2; i++) {
        AVAudioConverter *converter = i ? engine->fromModel : engine->toModel;
        converter.sampleRateConverterQuality = AVAudioQualityMax;
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Normal;
        // Measured with an impulse: Normal lines the output up with the input; Pre runs early, None late.
        converter.primeMethod = AVAudioConverterPrimeMethod_Normal;
    }
    engine->song = [[AVAudioPCMBuffer alloc] initWithPCMFormat:song frameCapacity:kMostWindow];
    engine->model = [[AVAudioPCMBuffer alloc] initWithPCMFormat:model frameCapacity:kSGSingWindowFrames];
    engine->modelStem = [[AVAudioPCMBuffer alloc] initWithPCMFormat:model frameCapacity:kSGSingWindowFrames];
    // The worker's window and its stems are these buffers' channels, at either rate; at 48 kHz a window fills them.
    engine->song.frameLength = kMostWindow;
    engine->modelStem.frameLength = kSGSingWindowFrames;
    for (int c = 0; c < 2; c++) engine->window[c] = engine->song.floatChannelData[c];
    for (int s = 0; s < kSGSingMostStems; s++) {
        engine->songStems[s] = [[AVAudioPCMBuffer alloc] initWithPCMFormat:song frameCapacity:kMostWindow];
        made &= engine->songStems[s] != nil;
        for (int c = 0; c < 2; c++) {
            engine->stems[s][c] = engine->songStems[s].floatChannelData[c];
            made &= (engine->stemRings[s][c] = calloc(kRing, sizeof(float))) != NULL;
        }
    }
    for (int k = 0; k < kInstruments; k++) engine->instrumentGain[k] = 1;
    SGSingEngineSetInstruments(engine, 1, 1, 1);
    engine->vocalsGain = engine->otherGain = engine->directGain = engine->width = 1;
    storeFloat(&engine->widthBits, 1);
    storeFloat(&engine->levelBits, 1);
    storeFloat(&engine->distanceBits, kNearest);
    atomic_store(&engine->rate, kSGSingRate);
    engine->rooms[0] = SGDSPReverbCreate(kSGSingRate, kRoomPreset, 0);
    engine->rooms[1] = SGDSPReverbCreate(kSGSingEngineRate48, kRoomPreset, 0);
    engine->send[0] = calloc(kSGDSPEffectMaxFrames, sizeof(float));
    engine->send[1] = calloc(kSGDSPEffectMaxFrames, sizeof(float));
    // A room missing at one rate (or the send buffers) leaves no room at that rate only.
    for (int r = 0; r < 2; r++) {
        if (engine->rooms[r] && engine->send[0] && engine->send[1]) {
            SGDSPReverbSetSend(engine->rooms[r], kRoomPreset);
        } else {
            SGDSPReverbFree(engine->rooms[r]);
            engine->rooms[r] = NULL;
        }
    }
    updateTarget(engine, 1, kSGSingRate);
    atomic_store(&engine->leadCap, UINT_MAX);
    atomic_store(&engine->alive, true);
    if (!made || !engine->toModel || !engine->fromModel || !engine->song || !engine->model || !engine->modelStem
        || pthread_create(&engine->worker, NULL, work, engine) != 0) {
        atomic_store(&engine->alive, false);
        engine->worker = NULL;
        SGSingEngineDestroy(engine);
        return NULL;
    }
    return engine;
}

void SGSingEngineDestroy(SGSingEngine *engine) {
    if (!engine) return;
    atomic_store(&engine->alive, false);
    if (engine->worker) {
        dispatch_semaphore_signal(engine->wake);
        pthread_join(engine->worker, NULL);
    }
    engine->wake = nil;
    if (engine->separator) CFRelease(engine->separator);
    engine->error = nil;
    engine->toModel = engine->fromModel = nil;
    engine->song = engine->model = engine->modelStem = nil;
    free(engine->left);
    free(engine->right);
    for (int s = 0; s < kSGSingMostStems; s++) {
        engine->songStems[s] = nil;
        for (int c = 0; c < 2; c++) free(engine->stemRings[s][c]);
    }
    for (int r = 0; r < 2; r++) SGDSPReverbFree(engine->rooms[r]);
    free(engine->send[0]);
    free(engine->send[1]);
    free(engine);
}

void SGSingEngineSetSeparator(SGSingEngine *engine, SGSingSeparator *separator) {
    void *retained = separator ? (void *)CFBridgingRetain(separator) : NULL;
    os_unfair_lock_lock(&engine->lock);
    void *old = engine->separator;
    engine->separator = retained;
    os_unfair_lock_unlock(&engine->lock);
    atomic_store(&engine->hasSeparator, retained != NULL);
    if ((old != NULL) != (retained != NULL)) dispatch_semaphore_signal(engine->wake);
    // Released outside the lock; the worker holds its own reference while it runs one.
    if (old) CFRelease(old);
}

void SGSingEngineSetOn(SGSingEngine *engine, bool on) {
    bool was = atomic_exchange(&engine->on, on);
    if (on && !was) {
        atomic_store(&engine->freshBudget, true);
        atomic_store(&engine->gaveUp, false);
    }
    if (was != on) dispatch_semaphore_signal(engine->wake);
}

void SGSingEngineHoldBudget(SGSingEngine *engine, bool held) {
    atomic_store(&engine->budgetHeld, held);
}

bool SGSingEngineGaveUp(SGSingEngine *engine) {
    return atomic_load(&engine->gaveUp);
}

bool SGSingEngineOn(SGSingEngine *engine) {
    return atomic_load(&engine->on);
}

bool SGSingEngineSeparating(SGSingEngine *engine) {
    return engine && atomic_load(&engine->on) && !atomic_load(&engine->paused) && atomic_load(&engine->hasSeparator) && !atomic_load(&engine->gaveUp);
}

void SGSingEngineSetLevel(SGSingEngine *engine, float level) {
    storeFloat(&engine->levelBits, level);
}

void SGSingEngineSetInstruments(SGSingEngine *engine, float drums, float bass, float other) {
    float gains[kInstruments] = {drums, bass, other};
    for (int k = 0; k < kInstruments; k++) storeFloat(&engine->instrumentBits[k], isfinite(gains[k]) ? fminf(1, fmaxf(0, gains[k])) : 1);
}

void SGSingEngineSetSpatial(SGSingEngine *engine, bool on, float meters, float room, float width) {
    storeFloat(&engine->widthBits, isfinite(width) ? fminf(2, fmaxf(0, width)) : 1);
    storeFloat(&engine->distanceBits, isfinite(meters) ? fminf(kFarthest, fmaxf(kNearest, meters)) : kNearest);
    storeFloat(&engine->roomBits, isfinite(room) ? fminf(1, fmaxf(0, room)) : 0);
    atomic_store(&engine->spatial, on);
}

void SGSingEngineSetVoiceAngle(SGSingEngine *engine, float radians) {
    storeFloat(&engine->voiceAngleBits, isfinite(radians) ? remainderf(radians, 2 * (float)M_PI) : 0);
}

void SGSingEngineSetPaused(SGSingEngine *engine, bool paused) {
    if (atomic_exchange(&engine->paused, paused) != paused) dispatch_semaphore_signal(engine->wake);
}

void SGSingEngineSetLeadCap(SGSingEngine *engine, double seconds) {
    double rate = atomic_load(&engine->rate);
    atomic_store(&engine->leadCap, seconds < (double)kRing / rate ? (unsigned)fmax(0, seconds * rate) : UINT_MAX);
}

void SGSingEngineSetBreak(SGSingEngine *engine, double from, double to) {
    double rate = atomic_load(&engine->rate);
    os_unfair_lock_lock(&engine->lock);
    // The generation before the place in it: a flush between the two leaves the break the old rings', which are gone.
    engine->rest.generation = atomic_load(&engine->generation);
    uint64_t played = atomic_load(&engine->played);
    bool any = to > from && to > 0 && !atomic_load(&engine->flushAsked);
    engine->rest.from = any ? played + (uint64_t)(fmax(0, from) * rate) : 0;
    engine->rest.to = any ? played + (uint64_t)(to * rate) : 0;
    os_unfair_lock_unlock(&engine->lock);
}

bool SGSingEngineTakesRate(double rate) {
    return rate == kSGSingRate || rate == kSGSingEngineRate48;
}

void SGSingEngineSetRate(SGSingEngine *engine, double rate) {
    if (!SGSingEngineTakesRate(rate)) return;
    // The sound held is the old rate's: dropped, and the render takes the new one up as it starts over.
    unsigned old = atomic_exchange(&engine->rate, (unsigned)rate);
    if (old == (unsigned)rate) return;
    // The lead's target and cap are frames of the old rate: the same seconds in the new one.
    atomic_store(&engine->targetLead, (unsigned)((uint64_t)atomic_load(&engine->targetLead) * (unsigned)rate / old));
    unsigned cap = atomic_load(&engine->leadCap);
    if (cap != UINT_MAX) atomic_store(&engine->leadCap, (unsigned)((uint64_t)cap * (unsigned)rate / old));
    SGSingEngineFlush(engine);
}

double SGSingEngineRate(SGSingEngine *engine) {
    return atomic_load(&engine->rate);
}

void SGSingEngineFlush(SGSingEngine *engine) {
    atomic_store(&engine->flushAsked, true);
}

// The frames a flush asked for and not yet done will drop: the render may not run before it is read (Spotify paused).
static uint64_t pendingDrop(SGSingEngine *engine) {
    if (!atomic_load_explicit(&engine->flushAsked, memory_order_acquire)) return 0;
    uint64_t played = atomic_load_explicit(&engine->played, memory_order_acquire);
    uint64_t written = atomic_load_explicit(&engine->written, memory_order_acquire);
    return written > played ? written - played : 0;
}

double SGSingEngineLead(SGSingEngine *engine) {
    if (!engine || atomic_load_explicit(&engine->flushAsked, memory_order_acquire)) return 0;
    uint64_t played = atomic_load_explicit(&engine->played, memory_order_acquire);
    uint64_t written = atomic_load_explicit(&engine->written, memory_order_acquire);
    return written > played ? (double)(written - played) / atomic_load(&engine->rate) : 0;
}

double SGSingEngineLeadAt(SGSingEngine *engine, CFAbsoluteTime when) {
    if (!engine) return 0;
    os_unfair_lock_lock(&engine->lock);
    uint64_t ahead = 0;
    bool known = false;
    for (unsigned i = 0; i < kAsked && !known; i++) {
        if (engine->asked[i].when == when) ahead = engine->asked[i].ahead, known = true;
    }
    if (!known) {
        // What the clock had counted past what played at `when`: the last entry made by then, none before the first;
        // kept for the next time the same report is read.
        // ponytail: a `when` first asked about more than kHistory changes on reads the oldest kept; Sing.x reads the
        // player's state twice a second while on. The render would have to make kHistory entries while this reads
        // for one to tear.
        uint64_t n = atomic_load_explicit(&engine->historyCount, memory_order_acquire);
        for (uint64_t k = n; k > 0 && n - k < kHistory; k--) {
            __typeof__(engine->history[0]) *entry = &engine->history[(k - 1) % kHistory];
            ahead = atomic_load_explicit(&entry->ahead, memory_order_relaxed);
            if (atomic_load_explicit(&entry->at, memory_order_relaxed) <= when) break;
            if (k == 1) ahead = 0;
        }
        engine->asked[engine->askedNext++ % kAsked] = (__typeof__(engine->asked[0])){when, ahead};
    }
    os_unfair_lock_unlock(&engine->lock);
    // Less what was dropped since, which what plays skipped, a flush asked for with it.
    double dropped = (double)atomic_load_explicit(&engine->dropped, memory_order_relaxed) + (double)pendingDrop(engine);
    return ((double)ahead - dropped) / atomic_load(&engine->rate);
}

SGSingEngineStats SGSingEngineReadStats(SGSingEngine *engine) {
    uint64_t played = atomic_load(&engine->played), ready = atomic_load(&engine->ready);
    double rate = atomic_load(&engine->rate);
    return (SGSingEngineStats){
        .lead = SGSingEngineLead(engine),
        .targetLead = atomic_load(&engine->targetLead) / rate,
        .ready = ((double)ready - (double)played) / rate,
        .averageMS = atomic_load(&engine->averageMicroseconds) / 1000.0,
        .voiceAngle = loadFloat(&engine->voiceAngleBits),
        .windows = atomic_load(&engine->windows),
        .rested = atomic_load(&engine->rested),
        .failures = atomic_load(&engine->failures),
        .dryFrames = atomic_load(&engine->dryFrames),
        .dropped = atomic_load(&engine->dropped) / rate,
        .aheadStops = atomic_load(&engine->aheadStops),
        .written = atomic_load(&engine->written),
        .played = played,
        .mixing = atomic_load(&engine->mixing),
        .budgetSpent = atomic_load(&engine->spent) / rate,
        .budgetHeld = atomic_load(&engine->budgetHeld),
    };
}

NSString *SGSingEngineError(SGSingEngine *engine) {
    os_unfair_lock_lock(&engine->lock);
    NSString *error = engine->error;
    os_unfair_lock_unlock(&engine->lock);
    return error;
}

void SGSingEngineReadLevels(SGSingEngine *engine, float *vocals, float *rest, int count) {
    uint64_t now = atomic_load_explicit(&engine->played, memory_order_relaxed) / kLevelBlock;
    for (int k = 0; k < count; k++) {
        uint64_t block = now + k + 1 - (uint64_t)count;
        __typeof__(engine->levels[0]) *slot = &engine->levels[block % kLevelSlots];
        bool known = now + 1 >= (uint64_t)count - k && atomic_load_explicit(&slot->block, memory_order_acquire) == block + 1;
        vocals[k] = known ? loadFloat(&slot->vocals) : 0;
        float power = 0;
        for (int s = 0; known && s < kInstruments; s++) {
            float level = loadFloat(&slot->instruments[s]) * loadFloat(&engine->instrumentBits[s]);
            power += level * level;
        }
        rest[k] = sqrtf(power);
    }
}
