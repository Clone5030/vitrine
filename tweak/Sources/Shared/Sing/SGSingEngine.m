#import <Accelerate/Accelerate.h>
#import <AVFoundation/AVFoundation.h>
#import <os/lock.h>
#import <pthread.h>
#import <stdatomic.h>
#import "SGSingEngine.h"
#import "SGSingSeparator.h"
#import "SGSingStage.h"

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
// The worker's span at 48 kHz fits the window buffers.
_Static_assert((long long)kMostWindow * kSGSingRate >= (long long)kSGSingWindowFrames * kSGSingEngineRate48, "kMostWindow");
// A window looked up in what is kept can be this short, in seconds, while less than that is separated ahead; and it has to
// give this much to be used. Without a separator the worker looks again this long after nothing was found.
static const double kLeastKept = 1, kWorthKept = 0.5, kLookAgain = 0.25;
// What the playing that was kept rested through was never separated, and its windows began elsewhere, by a position a little
// off this one's. So without a separator what is not kept this near a break rests too, this much at a time, until what is kept
// goes on; and of what leads up to the break less than kWorthKept will do.
static const double kEdgeStep = 0.5, kWorthEdge = 0.1;
// What is held is separated again no nearer than this to what plays when it is written, in seconds: more than a render takes.
static const double kAgainAhead = 0.25;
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
    atomic_bool flushAsked, on, paused, hasSeparator, hasSongs;
    atomic_bool mixing, gaveUp;   // the render's, for the stats and Sing.x
    atomic_bool freshBudget;      // switched on again: the render starts the budget over
    atomic_bool lastKept;         // the last window was one kept from before: the next needs less sound, and no model
    atomic_bool wantsModel;       // SGSingEngineWantsModel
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
    atomic_uint levelBits, targetLead;
    atomic_uint instrumentBits[kInstruments];   // SGSingEngineSetInstruments' gains
    SGSingStage *stage;           // where the parts are placed, and the venue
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
    float faded[kSGStageFrames];  // `amount` at each frame of a stretch the stage runs
    uint64_t ahead;               // the last entry made in `history`

    // The worker's.
    pthread_t worker;
    atomic_bool alive;
    dispatch_semaphore_t wake;    // slept on while there is no window to work on; the setters and Destroy signal it
    atomic_bool sleeping;         // asleep on `wake` until the sound for the next window is in: the render that brings it signals
    // That sound: `written` at dueFull, or at dueEarly once `played` is at dueAt. The worker's, still while `sleeping`.
    _Atomic uint64_t dueFull, dueEarly, dueAt;
    os_unfair_lock lock;          // the separator, the error, `asked`, `rest` and `songs`
    struct { uint64_t from, to; unsigned generation; } rest;   // SGSingEngineSetBreak's, for the rings of that generation
    struct { uint64_t at; unsigned generation; int count; SGSingPlace places[kSGSingMostPlaces]; } songs;   // `seconds` at `at`
    void *separator;              // retained
    NSString *error;
    float *window[2], *stems[kSGSingMostStems][2];  // at the song's rate, kMostWindow each: the vocals, the drums, the bass
    bool gaveInstruments;          // a model has given the drums and the bass: their rings are written from then on
    // At 48 kHz: the window converted to the model's rate and its stems back, one at a time.
    AVAudioConverter *toModel, *fromModel;
    AVAudioPCMBuffer *song, *model, *modelStem, *songStems[kSGSingMostStems];

    SGSingMasks *masks;
    // The worker's, on its way through what is held once more: what lay where its last window ends, to fade back into.
    float *under[kSGSingMostStems][2];
    uint64_t underFrom, underTo;
    _Atomic uint64_t aloneUntil;                // SGSingEngineVocalsAlone: up to where, 0 for nowhere
    _Atomic unsigned chances;                   // counts what may give the drums and the bass of what is held: another separator, a fuller song, a break gone
    _Atomic uint64_t keptFrames, modelFrames;   // of the song, from what was kept and from the model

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

// Whether the sound the worker sleeps for is in.
static bool due(SGSingEngine *engine) {
    uint64_t written = atomic_load(&engine->written);
    return written >= atomic_load(&engine->dueFull) || (written >= atomic_load(&engine->dueEarly) && atomic_load(&engine->played) >= atomic_load(&engine->dueAt));
}

static void wakeWorker(SGSingEngine *engine) {
    if (atomic_exchange(&engine->sleeping, false)) dispatch_semaphore_signal(engine->wake);
}

// Starts the rings over where the mixer is now.
static void startOver(SGSingEngine *engine) {
    unsigned rate = atomic_load_explicit(&engine->rate, memory_order_relaxed);
    engine->renderRate = rate;
    SGSingStageReset(engine->stage);
    uint64_t written = atomic_load_explicit(&engine->written, memory_order_relaxed);
    atomic_fetch_add(&engine->dropped, written - atomic_load_explicit(&engine->played, memory_order_relaxed));
    atomic_store(&engine->played, written);
    atomic_store(&engine->base, written);
    atomic_fetch_add(&engine->generation, 1);
    // What the worker sleeps for was the old sound.
    wakeWorker(engine);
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

// The frames of vocals ahead a start needs: what plays until the next window lands, and twice the reserve, as at one
// reserve they go back and a window can land late; never more than kReturn. The window lands once the sound it takes
// is in, at the pace the mixer has given it since the rings started over (up to twice what plays, less where Spotify
// decodes slowly), and the model has run.
static int64_t startsAt(SGSingEngine *engine, uint64_t written, uint64_t played, uint64_t ready, UInt32 frames) {
    uint64_t base = atomic_load_explicit(&engine->base, memory_order_relaxed);
    bool kept = atomic_load_explicit(&engine->lastKept, memory_order_relaxed);
    if ((!kept && !atomic_load_explicit(&engine->windows, memory_order_relaxed)) || written <= base) return kReturn;
    double pace = (double)(written - base) / (double)MAX(played - base, 1);
    double window = (kept ? kLeastKept : (double)kSGSingWindowFrames / kSGSingRate) * engine->renderRate;
    double missing = fmax(0, (double)ready + window - (double)written) / fmax(pace, 1);
    double model = kept ? 0 : atomic_load_explicit(&engine->averageMicroseconds, memory_order_relaxed) / 1e6 * engine->renderRate;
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
    bool hasSeparator = atomic_load_explicit(&engine->hasSeparator, memory_order_relaxed);
    bool working = on && !atomic_load_explicit(&engine->paused, memory_order_relaxed)
                   && (hasSeparator || atomic_load_explicit(&engine->hasSongs, memory_order_relaxed))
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
            // An error for the lead alone does not cost the sound that plays now.
            pullInto(engine, written + need, (uint64_t)count - need, pull, context, &ahead);
            if (ahead < (uint64_t)count - need) atomic_fetch_add_explicit(&engine->aheadStops, 1, memory_order_relaxed);
        }
        if (status != noErr) {
            memset(left, 0, frames * sizeof(float));
            memset(right, 0, frames * sizeof(float));
            return status;
        }
        written += need + ahead;
        atomic_store(&engine->written, written);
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
    } else if (capped || !hasSeparator || atomic_load_explicit(&engine->budgetHeld, memory_order_relaxed)) {
        // Short of vocals for the cap or for want of a model, not for a slow one: none of the budget is spent.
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
    // The drums, the bass and the rest at levels of their own: none of it is worked out with all three as the song has them.
    float instrumentTo[kInstruments], instrumentStep[kInstruments];
    bool balanced = false;
    for (int k = 0; k < kInstruments; k++) {
        instrumentTo[k] = loadFloat(&engine->instrumentBits[k]);
        instrumentStep[k] = (instrumentTo[k] - engine->instrumentGain[k]) / frames;
        balanced |= instrumentTo[k] != 1 || engine->instrumentGain[k] != 1;
    }
    float rate = engine->renderRate, fade = 1.0f / (kFadeSeconds * rate), amountTo = on && mixing ? 1 : 0;

    // Everything home and no venue, the stage is left out.
    bool staged = SGSingStageActs(engine->stage);
    float *in[SGStageParts][2];
    for (int p = 0; p < SGStageParts; p++) in[p][0] = SGSingStageInput(engine->stage, p, 0), in[p][1] = SGSingStageInput(engine->stage, p, 1);
    uint64_t dry = 0;
    uint64_t index = played % kRing;
    for (UInt32 i = 0; i < frames; i++, index = index + 1 == kRing ? 0 : index + 1) {
        uint64_t position = played + i;
        float x = engine->left[index], y = engine->right[index];
        engine->vocalsGain += vocalsStep;
        engine->otherGain += otherStep;
        for (int k = 0; balanced && k < kInstruments; k++) engine->instrumentGain[k] += instrumentStep[k];
        bool separated = position < ready;
        engine->amount = separated ? engine->amount + fmaxf(-fade, fminf(amountTo - engine->amount, fade)) : 0;
        dry += working && !separated;
        // Past `ready` the stems are the worker's.
        float a = engine->amount, v = separated ? engine->stemRings[0][0][index] : 0, w = separated ? engine->stemRings[0][1][index] : 0;
        const float *gain = engine->instrumentGain;
        if (staged) {
            // Each part at its level, for the stage to place; the song as it came goes with them.
            int at = i % kSGStageFrames;
            float restLeft = x - v, restRight = y - w;
            for (int k = 0; k < kOther; k++) {
                float l = separated ? engine->stemRings[1 + k][0][index] : 0, r = separated ? engine->stemRings[1 + k][1][index] : 0;
                restLeft -= l, restRight -= r;
                in[SGStageDrums + k][0][at] = l * gain[k] * engine->otherGain;
                in[SGStageDrums + k][1][at] = r * gain[k] * engine->otherGain;
            }
            in[SGStageOther][0][at] = restLeft * gain[kOther] * engine->otherGain;
            in[SGStageOther][1][at] = restRight * gain[kOther] * engine->otherGain;
            in[SGStageVoice][0][at] = v * engine->vocalsGain;
            in[SGStageVoice][1][at] = w * engine->vocalsGain;
            engine->faded[at] = a;
            left[i] = x;
            right[i] = y;
            if (at == kSGStageFrames - 1 || i == frames - 1) {
                SGSingStageRun(engine->stage, rate, left + i - at, right + i - at, engine->faded, at + 1);
            }
        } else if (separated) {
            // The song less its vocals, as it came and as it is to sound.
            float songLeft = x - v, songRight = y - w, restLeft = songLeft, restRight = songRight;
            if (balanced) {
                // Each at its gain; the rest is what the drums and the bass leave.
                restLeft *= gain[kOther], restRight *= gain[kOther];
                for (int k = 0; k < kOther; k++) {
                    restLeft += (gain[k] - gain[kOther]) * engine->stemRings[1 + k][0][index];
                    restRight += (gain[k] - gain[kOther]) * engine->stemRings[1 + k][1][index];
                }
            }
            left[i] = fmaxf(-1, fminf(x + a * (engine->vocalsGain * v - v + (engine->otherGain * restLeft - songLeft)), 1));
            right[i] = fmaxf(-1, fminf(y + a * (engine->vocalsGain * w - w + (engine->otherGain * restRight - songRight)), 1));
        } else {
            left[i] = x;
            right[i] = y;
        }
    }
    engine->vocalsGain = vocalsTo;
    engine->otherGain = otherTo;
    for (int k = 0; k < kInstruments; k++) engine->instrumentGain[k] = instrumentTo[k];
    played += frames;
    // Sequentially consistent, as `written` is, with the worker's store of `sleeping` and its look at both after: one of
    // the two threads sees the other's write, so a worker going to sleep as its sound comes in is never left asleep.
    atomic_store(&engine->played, played);
    if (atomic_load(&engine->sleeping) && due(engine)) wakeWorker(engine);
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
        uint64_t at = engine->nextLevel * kLevelBlock - start;
        float vocals = 0, instruments[kInstruments] = {0}, power, rest[kLevelBlock];
        for (int c = 0; c < 2; c++) {
            vDSP_svesq(engine->stems[0][c] + at, 1, &power, kLevelBlock);
            vocals += power;
            vDSP_vsub(engine->stems[0][c] + at, 1, engine->window[c] + at, 1, rest, 1, kLevelBlock);
            for (int s = 1; s < stems; s++) {
                vDSP_svesq(engine->stems[s][c] + at, 1, &power, kLevelBlock);
                instruments[s - 1] += power;
                vDSP_vsub(engine->stems[s][c] + at, 1, rest, 1, rest, 1, kLevelBlock);
            }
            vDSP_svesq(rest, 1, &power, kLevelBlock);
            instruments[kOther] += power;
        }
        __typeof__(engine->levels[0]) *slot = &engine->levels[engine->nextLevel % kLevelSlots];
        storeFloat(&slot->vocals, sqrtf(vocals / (2 * kLevelBlock)));
        for (int k = 0; k < kInstruments; k++) storeFloat(&slot->instruments[k], sqrtf(instruments[k] / (2 * kLevelBlock)));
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

// The window at the model's rate: at 48 kHz, as convertWindow left it.
static float *const *heard(SGSingEngine *engine, bool convert) {
    return convert ? engine->model.floatChannelData : engine->window;
}

// The songs the window at `start` may be of, `seconds` at its first frame. How many, -1 when none were told since the flush.
static int songsAt(SGSingEngine *engine, unsigned generation, uint64_t start, unsigned rate, SGSingPlace *places) {
    os_unfair_lock_lock(&engine->lock);
    int count = engine->songs.generation == generation ? engine->songs.count : -1;
    for (int i = 0; i < kSGSingMostPlaces; i++) {
        places[i] = i < count ? engine->songs.places[i] : (SGSingPlace){0};
        places[i].seconds += ((double)start - (double)engine->songs.at) / rate;
    }
    os_unfair_lock_unlock(&engine->lock);
    return count;
}

// Whether the `span` frames at `start` are all in a break: no vocals to take out, so the model does not run.
// `edge` more frames before and after it count as the break.
static bool inBreak(SGSingEngine *engine, unsigned generation, uint64_t start, uint64_t span, uint64_t edge) {
    os_unfair_lock_lock(&engine->lock);
    bool in = engine->rest.generation == generation && engine->rest.to && start + edge >= engine->rest.from && start + span <= engine->rest.to + edge;
    os_unfair_lock_unlock(&engine->lock);
    return in;
}

// The window's stems from what is kept of `places`, into the worker's buffers. The frames from its start that are, 0 for
// too few to be worth it. `start` is its first frame, `at` the same at 44.1 kHz.
static uint64_t recall(SGSingEngine *engine, unsigned generation, bool separates, uint64_t start, const SGSingPlace *places, int count, int64_t at, uint64_t length, unsigned rate, int *stems) {
    bool convert = rate != kSGSingRate;
    float *const *from = heard(engine, convert);
    int covered = SGSingMasksTake(engine->masks, from[0], from[1], (int)(length * kSGSingRate / rate), at, places, count);
    uint64_t covers = (uint64_t)covered * rate / kSGSingRate;
    if (covered < (int)(kWorthKept * kSGSingRate) + kSGSingWindowFrames - kSGSingEngineHop
        && (separates || covered < (int)(kWorthEdge * kSGSingRate) || !inBreak(engine, generation, start + covers, 0, (uint64_t)(kSGSingEngineRestEdge * rate)))) return 0;
    *stems = 1;
    for (int i = 0; i < count; i++) *stems = MAX(*stems, places[i].song.stems);
    for (int s = 0; s < *stems; s++) {
        float *const *to = convert ? engine->modelStem.floatChannelData : engine->stems[s];
        for (int c = 0; c < 2; c++) memcpy(to[c], SGSingMasksPart(engine->masks, s, c), kSGSingWindowFrames * sizeof(float));
        if (convert && !convertWindow(engine->fromModel, engine->modelStem, engine->songStems[s], NULL)) return 0;
    }
    return covers;
}

// The window's stems into the worker's buffers, and what is kept of them with `keep`; a `silent` window's are silence,
// without the model. At 48 kHz the model, made for 44.1, hears the window converted and its
// stems are converted back. Fed 48 kHz as it is
// it found them worse on 45 of 50 songs (0.5 dB the median, 3.2 dB at worst); converted a window at a time, exactly as
// well as at 44.1 (harness/sing/README.md, 2026-12-13).
static BOOL separate(SGSingEngine *engine, SGSingSeparator *separator, bool convert, bool keep, bool silent, NSError **error) {
    float *const *from = heard(engine, convert);
    for (int s = 0; s < separator.stems; s++) {
        float *const *to = convert ? engine->modelStem.floatChannelData : engine->stems[s];
        if (silent) for (int c = 0; c < 2; c++) memset(to[c], 0, kSGSingWindowFrames * sizeof(float));
        else if (s) [separator readStem:s left:to[0] right:to[1]];
        else if (![separator separateLeft:from[0] right:from[1] vocalsLeft:to[0] vocalsRight:to[1] error:error]) return NO;
        if (keep) SGSingMasksAdd(engine->masks, s, to[0], to[1]);
        if (convert && !convertWindow(engine->fromModel, engine->modelStem, engine->songStems[s], error)) return NO;
    }
    return YES;
}

// A stem of the window at `start`, `span` frames, into its ring, crossfaded with the last window's up to `previousEnd`;
// silence for a NULL `stem`. The rings past `ready` are the worker's: the render thread reads only below it.
static void writeRing(float *ring, const float *stem, uint64_t start, uint64_t span, uint64_t previousEnd) {
    uint64_t shared = MIN(span, previousEnd > start ? previousEnd - start : 0), index = start % kRing;
    for (uint64_t i = 0; i < shared; i++) {
        float a = (float)i / (float)(previousEnd - start);
        ring[index] = ring[index] * (1 - a) + (stem ? stem[i] : 0) * a;
        if (++index == kRing) index = 0;
    }
    for (uint64_t i = shared; i < span;) {
        uint64_t run = MIN(span - i, kRing - index);
        if (stem) memcpy(ring + index, stem + i, run * sizeof(float));
        else memset(ring + index, 0, run * sizeof(float));
        i += run;
        index = 0;
    }
}

// What the window about to be written ends over, from `from` to `to`.
static void keepUnder(SGSingEngine *engine, uint64_t from, uint64_t to) {
    engine->underFrom = from;
    engine->underTo = to;
    for (int s = 0; s < kSGSingMostStems; s++) {
        for (int c = 0; c < 2; c++) {
            for (uint64_t i = from; i < to; i++) engine->under[s][c][i - from] = engine->stemRings[s][c][i % kRing];
        }
    }
}

// The way through what is held ends before its end: the last window written fades into what is there after it, from no nearer
// to what plays than `safe`.
static void fadeUnder(SGSingEngine *engine, uint64_t safe) {
    uint64_t from = MAX(engine->underFrom, safe), to = engine->underTo;
    for (int s = 0; s < kSGSingMostStems; s++) {
        for (int c = 0; c < 2; c++) {
            for (uint64_t i = from; i < to; i++) {
                float a = (float)(i - from) / (float)(to - from), *at = &engine->stemRings[s][c][i % kRing];
                *at = *at * (1 - a) + engine->under[s][c][i - engine->underFrom] * a;
            }
        }
    }
    engine->underFrom = engine->underTo = 0;
}

// Asleep until a render brings the sound (due), not looking for it: a model runs once in 1.75 s, and each look woke the
// processor (100 a second). A flush and the setters wake it too.
static void sleepUntil(SGSingEngine *engine, unsigned generation, uint64_t full, uint64_t early, uint64_t at) {
    atomic_store(&engine->dueFull, full);
    atomic_store(&engine->dueEarly, early);
    atomic_store(&engine->dueAt, at);
    atomic_store(&engine->sleeping, true);
    if (atomic_load(&engine->generation) == generation && !due(engine)) dispatch_semaphore_wait(engine->wake, DISPATCH_TIME_FOREVER);
    atomic_store(&engine->sleeping, false);
}

// Whether separating again from `start` reaches past `held`, where what is held ends, before that plays, with `each` frames of
// the song playing in the time a window takes.
static bool reaches(uint64_t start, uint64_t held, uint64_t played, uint64_t each, uint64_t hop, unsigned rate) {
    return played + ((held - start) / hop + 1) * each + kReserve + (uint64_t)(kAgainAhead * rate) <= held;
}

// Whether a window now would come with the drums and the bass.
static bool givesInstruments(SGSingEngine *engine, SGSingSeparator *separator, unsigned generation) {
    // A song kept from the vocals alone would give its window without them.
    bool full = false, alone = false;
    os_unfair_lock_lock(&engine->lock);
    for (int i = 0; engine->songs.generation == generation && i < engine->songs.count; i++) {
        int stems = engine->songs.places[i].song.stems;
        full |= stems > 1;
        alone |= stems == 1;
    }
    os_unfair_lock_unlock(&engine->lock);
    return !alone && (full || separator.stems > 1);
}

static void *work(void *argument) {
    SGSingEngine *engine = argument;
    pthread_setname_np("spotifyglass.sing");
    unsigned generation = UINT_MAX;
    uint64_t base = 0, start = 0, previousEnd = 0;
    unsigned rate = kSGSingRate;
    uint64_t span = kSGSingWindowFrames, hop = kSGSingEngineHop;   // a window and the hop, in frames at `rate`
    // Where nothing kept was found: a window there waits for all its sound, and without a separator until `lookAgain` plays.
    uint64_t missedAt = UINT64_MAX, lookAgain = 0;
    // Where the window tried again began, so it is tried once until `chances` moves or something is separated without the two; and
    // where what was held by then ended, its tail with it.
    uint64_t againFrom = 0, held = 0, heldEnd = 0, heldAlone = 0, each = 0;
    unsigned chances = 0;
    while (atomic_load(&engine->alive)) {
        // Before the separator and the songs are read, which are there before it moves.
        unsigned chancesNow = atomic_load(&engine->chances);
        // Not on the way through what is held, which `start` is short of the end of then.
        if (chancesNow != chances && start >= atomic_load(&engine->ready)) chances = chancesNow, againFrom = 0;
        unsigned now = atomic_load(&engine->generation);
        if (now != generation) {
            generation = now;
            // A new rate always starts the rings over.
            rate = atomic_load(&engine->rate);
            span = (uint64_t)kSGSingWindowFrames * rate / kSGSingRate;
            hop = (uint64_t)kSGSingEngineHop * rate / kSGSingRate;
            base = start = previousEnd = atomic_load(&engine->base);
            engine->nextLevel = (start + kLevelBlock - 1) / kLevelBlock;
            missedAt = UINT64_MAX;
            againFrom = 0;
            atomic_store(&engine->aloneUntil, 0);
            atomic_store(&engine->lastKept, false);
            SGSingMasksReset(engine->masks);
            atomic_store_explicit(&engine->ready, start, memory_order_release);
        }
        SGSingSeparator *separator = currentSeparator(engine);
        uint64_t written = atomic_load_explicit(&engine->written, memory_order_acquire);
        uint64_t played = atomic_load_explicit(&engine->played, memory_order_relaxed);
        bool hasSongs = atomic_load(&engine->hasSongs);
        if (separator || !hasSongs) atomic_store(&engine->wantsModel, false);
        if ((!separator && !hasSongs) || !atomic_load(&engine->on) || atomic_load(&engine->paused)) {
            dispatch_semaphore_wait(engine->wake, DISPATCH_TIME_FOREVER);
            continue;
        }
        uint64_t model = separator ? atomic_load(&engine->averageMicroseconds) * rate / 1000000 : 0;
        // The drums and the bass can be had now, and what is held was separated without them: again from as near to what plays
        // as a window lands in time. The vocals stay in meanwhile, and `ready` where it is.
        uint64_t again = played + model * 3 / 2 + (uint64_t)(2 * kAgainAhead * rate);
        bool through = start < atomic_load(&engine->ready);
        bool redoes = !through && !againFrom && again < start && atomic_load(&engine->aloneUntil) > again && written >= again + span && reaches(again, start, played, model * 3 / 2, hop, rate) && givesInstruments(engine, separator, generation);
        if (redoes) {
            held = start, heldEnd = previousEnd, heldAlone = atomic_load(&engine->aloneUntil);
            engine->underFrom = engine->underTo = 0;
            start = againFrom = again;
            previousEnd = MIN(previousEnd, start + span - hop);
            missedAt = UINT64_MAX;
        } else if (through && !reaches(start, held, played, each, hop, rate)) {
            // Slower than it seemed: what is held plays on without the two, and the next window goes on from its end.
            fadeUnder(engine, played + (uint64_t)(kAgainAhead * rate));
            start = held, previousEnd = heldEnd;
            atomic_store(&engine->aloneUntil, heldAlone);
        }
        // Little separated ahead of what plays: a window kept from before need not wait for two seconds of sound.
        bool missed = missedAt == start, hurry = hasSongs && !missed && (int64_t)start - (int64_t)played < (int64_t)(kLeastKept * rate);
        uint64_t least = hurry ? (uint64_t)(kLeastKept * rate) : span;
        if (written < start + least || (missed && !separator && played < lookAgain)) {
            // Woken by a setter or a stray signal, it comes straight back here.
            bool waits = missed && !separator, early = hasSongs && !missed;
            uint64_t second = (uint64_t)(kLeastKept * rate);
            sleepUntil(engine, generation, waits ? UINT64_MAX : start + span, waits ? start + span : early ? start + second : UINT64_MAX,
                       waits ? lookAgain : start < second ? 0 : start - second + 1);
            continue;
        }
        // Fallen behind what plays, past the part this window would still be in time for: it starts where the sound is, with
        // nothing to crossfade with. At a start the first window is behind by the time its two seconds are in, and in time.
        if (start < played && (start + hop <= played + model || (missed && !separator))) start = previousEnd = played;
        if (written < start + least) continue;
        uint64_t length = MIN(span, written - start);
        if (rate != kSGSingRate) length = length / 160 * 160;   // whole frames at 44.1 kHz too
        for (int c = 0; c < 2; c++) {
            const float *ring = c ? engine->right : engine->left;
            uint64_t index = start % kRing, run = MIN(length, kRing - index);
            memcpy(engine->window[c], ring + index, run * sizeof(float));
            memcpy(engine->window[c] + run, ring, (length - run) * sizeof(float));
            memset(engine->window[c] + length, 0, (kMostWindow - length) * sizeof(float));
        }
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        NSError *error;
        BOOL separated = YES;
        int stems = separator ? separator.stems : 1;
        bool rests = inBreak(engine, generation, start, length, 0), keep = false, convert = rate != kSGSingRate;
        bool silent = false;
        uint64_t recalled = 0, step = (uint64_t)(kEdgeStep * rate) / 160 * 160;
        SGSingPlace places[kSGSingMostPlaces];
        int count = rests ? 0 : songsAt(engine, generation, start, rate, places);
        bool edge = count > 0 && !separator && inBreak(engine, generation, start, step, (uint64_t)(kSGSingEngineRestEdge * rate));
        if (rests) {
            // The drums and the bass of it are not known either.
            stems = 1;
            for (int c = 0; c < 2; c++) memset(engine->stems[0][c], 0, length * sizeof(float));
        } else @autoreleasepool {
            int64_t at = (int64_t)((start - base) * kSGSingRate / rate);
            if (convert) separated = convertWindow(engine->toModel, engine->song, engine->model, &error);
            if (separated && count > 0) recalled = recall(engine, generation, separator != nil, start, places, count, at, length, rate, &stems);
            // Silence needs no model. With one loaded it is kept as any window is, or the song would have a gap there that the
            // model is loaded for the next time: also where a few frames of a stretch are all that gave the window (recalled).
            silent = separated && count > 0 && (length == span || (separator && recalled)) && SGSingMasksHeard(engine->masks) == kSGSingHeardNothing;
            if (silent && !separator) {
                for (int c = 0; c < 2; c++) memset(engine->stems[0][c], 0, length * sizeof(float));
                stems = 1;
                recalled = length;
            }
            if (separated && !recalled && edge && length == span) {
                rests = true;
                length = step;
                for (int c = 0; c < 2; c++) memset(engine->stems[0][c], 0, length * sizeof(float));
                stems = 1;
            } else if (separated && (!recalled || (silent && separator))) {
                if ((redoes || through) && separator.stems <= 1) {
                    // Not kept, and what is held is as good as another without them.
                    fadeUnder(engine, atomic_load(&engine->played) + (uint64_t)(kAgainAhead * rate));
                    start = held, previousEnd = heldEnd;
                    atomic_store(&engine->aloneUntil, heldAlone);
                    continue;
                }
                if (!silent && (length < span || !separator)) {
                    // Not kept: it is the model's, once all of the window is in.
                    missedAt = start;
                    lookAgain = edge ? 0 : start + (uint64_t)(kLookAgain * rate);
                    atomic_store(&engine->lastKept, false);
                    // No reason to load one: a second alone may tell too little, as may a quiet start of a song that is kept, just
                    // after a seek the songs are not told yet, and what is kept of one may be on its way from disk.
                    bool known = count > 0;
                    for (int i = 0; i < count; i++) known &= places[i].song || places[i].seconds > (double)length / rate;
                    if (!separator && length == span && known && SGSingMasksHeard(engine->masks) == kSGSingHeardPlace) atomic_store(&engine->wantsModel, true);
                    continue;
                }
                stems = separator.stems;
                for (int i = 0; i < count; i++) {
                    if (![places[i].song.model isEqualToString:separator.identity]) places[i].song = nil;
                    keep |= places[i].song != nil;
                }
                int shared = (kSGSingWindowFrames - kSGSingEngineHop) / 2, from = start < previousEnd ? shared : 0;
                float *const *sound = heard(engine, convert);
                if (keep) SGSingMasksBegin(engine->masks, sound[0], sound[1], at, from, (int)(length * kSGSingRate / rate) - shared, places, count, stems, !recalled);
                separated = separate(engine, separator, convert, keep, silent, &error);
            }
        }
        // A window kept from before may end early, where what is kept does.
        uint64_t covers = recalled && !silent ? recalled : length, next = covers - MIN(span - hop, covers / 2);
        double took = CFAbsoluteTimeGetCurrent() - began;
        each = (uint64_t)(took * rate);
        if (!separated) {
            if (redoes || through) {
                fadeUnder(engine, atomic_load(&engine->played) + (uint64_t)(kAgainAhead * rate));
                start = held, previousEnd = heldEnd;
                atomic_store(&engine->aloneUntil, heldAlone);
            }
            atomic_fetch_add(&engine->failures, 1);
            setError(engine, error.localizedDescription ?: @"The model failed");
            // Tried again once a second more has played: not while Spotify is paused, when nothing would end the tries.
            sleepUntil(engine, generation, UINT64_MAX, 0, atomic_load(&engine->played) + rate);
            continue;
        }
        setError(engine, nil);
        // A value the model got wrong is silence, not a click or a channel gone quiet.
        for (int s = 0; s < stems; s++) {
            for (int c = 0; c < 2; c++) {
                float *stem = engine->stems[s][c], power;
                vDSP_svesq(stem, 1, &power, covers);
                if (isfinite(power)) continue;
                for (uint64_t i = 0; i < covers; i++) {
                    if (!isfinite(stem[i])) stem[i] = 0, keep = false;
                }
            }
        }
        if (rests || (silent && separator)) {
            atomic_fetch_add(&engine->rested, 1);
        } else if (recalled) {
            atomic_fetch_add(&engine->keptFrames, next);
        } else {
            atomic_fetch_add(&engine->modelFrames, next);
            uint64_t average = atomic_load(&engine->averageMicroseconds);
            average = atomic_load(&engine->windows) ? (uint64_t)(average * 0.8 + took * 1e6 * 0.2) : (uint64_t)(took * 1e6);
            // The time before the count: the render reads the time once a window is counted.
            atomic_store(&engine->averageMicroseconds, average);
            atomic_fetch_add(&engine->windows, 1);
            updateTarget(engine, average / 1e6, rate);
        }
        atomic_store(&engine->lastKept, recalled || (rests && !separator));
        atomic_store(&engine->wantsModel, false);
        if (atomic_load(&engine->generation) != generation) continue;   // flushed meanwhile: the window is gone
        // What the render may read by now stays as it is.
        uint64_t published = atomic_load(&engine->ready), safe = atomic_load(&engine->played) + (uint64_t)(kAgainAhead * rate), skip = 0;
        if (start < published && safe > start) {
            skip = safe - start;
            if (skip + (span - hop) >= next) {
                // Far too late: what is there plays, and the next goes on from its end.
                fadeUnder(engine, safe);
                start = held, previousEnd = heldEnd;
                atomic_store(&engine->aloneUntil, heldAlone);
                continue;
            }
            previousEnd = MAX(previousEnd, MIN(published, start + skip + span - hop));
        }
        engine->gaveInstruments |= stems > 1;
        if (start < published) {
            if (start + next < published) keepUnder(engine, start + next, start + covers);
            else engine->underFrom = engine->underTo = 0;
        }
        for (int s = 0; s < (engine->gaveInstruments ? kSGSingMostStems : 1); s++) {
            for (int c = 0; c < 2; c++) writeRing(engine->stemRings[s][c], s < stems ? engine->stems[s][c] + skip : NULL, start + skip, covers - skip, previousEnd);
        }
        // A break rested through once more is no better the next time.
        if (stems == 1 && !silent) atomic_store(&engine->aloneUntil, start + covers), againFrom = rests ? againFrom : 0;
        else if (atomic_load(&engine->aloneUntil) > start + skip) atomic_store(&engine->aloneUntil, start + skip + span - hop);
        if (atomic_load(&engine->generation) == generation) atomic_store_explicit(&engine->ready, MAX(published, start + next), memory_order_release);
        if (redoes) engine->nextLevel = 0;   // the drums' and the bass's of what is held, too
        measureLevels(engine, stems, start, start + next);
        previousEnd = start + covers;
        start += next;
        // The window is in: what is kept of it is packed after.
        if (keep) @autoreleasepool { SGSingMasksKeep(engine->masks); }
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
    // A buffer there was no memory for has no channels to point at.
    float *const *window = engine->song.floatChannelData;
    for (int c = 0; window && c < 2; c++) engine->window[c] = window[c];
    for (int s = 0; s < kSGSingMostStems; s++) {
        engine->songStems[s] = [[AVAudioPCMBuffer alloc] initWithPCMFormat:song frameCapacity:kMostWindow];
        float *const *channels = engine->songStems[s].floatChannelData;
        made &= channels != NULL;
        for (int c = 0; c < 2; c++) {
            if (channels) engine->stems[s][c] = channels[c];
            made &= (engine->stemRings[s][c] = calloc(kRing, sizeof(float))) != NULL && (engine->under[s][c] = calloc(kMostWindow, sizeof(float))) != NULL;
        }
    }
    for (int k = 0; k < kInstruments; k++) engine->instrumentGain[k] = 1;
    SGSingEngineSetInstruments(engine, 1, 1, 1);
    engine->vocalsGain = engine->otherGain = 1;
    storeFloat(&engine->levelBits, 1);
    atomic_store(&engine->rate, kSGSingRate);
    made &= (engine->stage = SGSingStageCreate()) != NULL;
    updateTarget(engine, 1, kSGSingRate);
    atomic_store(&engine->leadCap, UINT_MAX);
    atomic_store(&engine->alive, true);
    engine->masks = SGSingMasksCreate();
    if (!made || !engine->masks || !engine->toModel || !engine->fromModel || !engine->song || !engine->model || !engine->modelStem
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
    for (int i = 0; i < kSGSingMostPlaces; i++) engine->songs.places[i].song = nil;
    SGSingMasksDestroy(engine->masks);
    engine->toModel = engine->fromModel = nil;
    engine->song = engine->model = engine->modelStem = nil;
    free(engine->left);
    free(engine->right);
    for (int s = 0; s < kSGSingMostStems; s++) {
        engine->songStems[s] = nil;
        for (int c = 0; c < 2; c++) free(engine->stemRings[s][c]), free(engine->under[s][c]);
    }
    SGSingStageFree(engine->stage);
    free(engine);
}

void SGSingEngineSetSeparator(SGSingEngine *engine, SGSingSeparator *separator) {
    void *retained = separator ? (void *)CFBridgingRetain(separator) : NULL;
    os_unfair_lock_lock(&engine->lock);
    void *old = engine->separator;
    engine->separator = retained;
    os_unfair_lock_unlock(&engine->lock);
    atomic_store(&engine->hasSeparator, retained != NULL);
    // Another one too: it may give the drums and the bass of what is held.
    if (old != retained) {
        atomic_fetch_add(&engine->chances, 1);
        dispatch_semaphore_signal(engine->wake);
    }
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
    return engine && atomic_load(&engine->on) && !atomic_load(&engine->paused) && (atomic_load(&engine->hasSeparator) || atomic_load(&engine->hasSongs)) && !atomic_load(&engine->gaveUp);
}

void SGSingEngineSetLevel(SGSingEngine *engine, float level) {
    storeFloat(&engine->levelBits, level);
}

void SGSingEngineSetInstruments(SGSingEngine *engine, float drums, float bass, float other) {
    float gains[kInstruments] = {drums, bass, other};
    for (int k = 0; k < kInstruments; k++) storeFloat(&engine->instrumentBits[k], isfinite(gains[k]) ? fminf(1, fmaxf(0, gains[k])) : 1);
}

SGSingStage *SGSingEngineStage(SGSingEngine *engine) {
    return engine->stage;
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
    bool gone = !any && engine->rest.to;
    if (gone) atomic_fetch_add(&engine->chances, 1);
    engine->rest.from = any ? played + (uint64_t)(fmax(0, from) * rate) : 0;
    engine->rest.to = any ? played + (uint64_t)(to * rate) : 0;
    os_unfair_lock_unlock(&engine->lock);
    if (gone) dispatch_semaphore_signal(engine->wake);
}

void SGSingEngineSetSongs(SGSingEngine *engine, const SGSingPlace *songs, int count) {
    SGSingPlace old[kSGSingMostPlaces];
    double rate = atomic_load(&engine->rate);
    os_unfair_lock_lock(&engine->lock);
    // As in SGSingEngineSetBreak: the generation first, and none while a flush is asked for.
    engine->songs.generation = atomic_load(&engine->generation);
    engine->songs.at = atomic_load(&engine->played);
    if (atomic_load(&engine->flushAsked) || rate != atomic_load(&engine->rate)) count = 0;
    engine->songs.count = count = MIN(count, kSGSingMostPlaces);
    for (int i = 0; i < kSGSingMostPlaces; i++) {
        old[i] = engine->songs.places[i];   // let go outside the lock
        engine->songs.places[i] = i < count ? songs[i] : (SGSingPlace){0};
    }
    os_unfair_lock_unlock(&engine->lock);
    bool any = false, fuller = false;
    for (int i = 0; i < count; i++) {
        any |= songs[i].song.savedSeconds > 0;
        // The same song with the drums and the bass: what is held can have them now.
        fuller |= songs[i].song.stems > 1 && old[i].song.stems == 1;
    }
    if (fuller) atomic_fetch_add(&engine->chances, 1);
    if (atomic_exchange(&engine->hasSongs, any) != any || fuller) dispatch_semaphore_signal(engine->wake);
}

bool SGSingEngineVocalsAlone(SGSingEngine *engine) {
    return engine && atomic_load(&engine->aloneUntil) > atomic_load(&engine->played);
}

bool SGSingEngineWantsModel(SGSingEngine *engine) {
    return engine && atomic_load(&engine->wantsModel);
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
        .windows = atomic_load(&engine->windows),
        .rested = atomic_load(&engine->rested),
        .failures = atomic_load(&engine->failures),
        .dryFrames = atomic_load(&engine->dryFrames),
        .fromCache = atomic_load(&engine->keptFrames) / rate,
        .fromModel = atomic_load(&engine->modelFrames) / rate,
        .dropped = atomic_load(&engine->dropped) / rate,
        .aheadStops = atomic_load(&engine->aheadStops),
        .written = atomic_load(&engine->written),
        .played = played,
        .kept = atomic_load(&engine->lastKept),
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

BOOL SGSingEngineReadParts(SGSingEngine *engine, float parts[4]) {
    uint64_t block = atomic_load_explicit(&engine->played, memory_order_relaxed) / kLevelBlock;
    __typeof__(engine->levels[0]) *slot = &engine->levels[block % kLevelSlots];
    if (atomic_load_explicit(&slot->block, memory_order_acquire) != block + 1) return NO;
    parts[0] = loadFloat(&slot->vocals);
    for (int s = 0; s < kInstruments; s++) parts[1 + s] = loadFloat(&slot->instruments[s]) * loadFloat(&engine->instrumentBits[s]);
    return YES;
}
