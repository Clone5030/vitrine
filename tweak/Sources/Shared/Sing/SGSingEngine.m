#import <os/lock.h>
#import <pthread.h>
#import <stdatomic.h>
#import <dlfcn.h>
#import <objc/message.h>
#import "SGSingEngine.h"
#import "Core/SGLog.h"
#import "SGSingKaraoke.h"
#import "SGSingSeparator.h"
#import "Shared/AudioEffects/SGDSPEffects.h"

enum {
    kRing = kSGSingRate * 26,        // what the rings hold: the longest lead (16 s with a large model) and the longest window (8 s), with room to spare
    kLongestLead = kSGSingRate * 6,
    kShortestLead = kSGSingRate * 5 / 2,
};
// The lead asked for over a window: this many times the model's average time, and this much more. Just before each
// window lands, the vocals separated ahead of what plays are down to half the model's time and the spare, which must
// stay above the reserve with room for a window that comes in late.
static const double kLeadPerModelTime = 1.5, kLeadSpare = 0.75;
// The vocals come in and go out over this long, so the switch and the lead filling do not click.
static const float kFadeSeconds = 0.4f;   // the stage glides in and out over this: a switch is a slow level change, not a dip
// Changes in what Spotify's clock runs ahead of what plays, kept for SGSingEngineLeadAt: a fill or two's worth, as
// it is read soon after each report; and the moments last asked about, kept for as long as their report stands.
enum { kHistory = 1024, kAsked = 8 };
// Hysteresis, so a model about as fast as the song fades the vocals out once rather than at every window: the mix
// goes back to the song as it is when the vocals separated ahead of what plays fall under the reserve (more than
// the fade), and comes back to them only with a full hop separated ahead, which the lead (a window, 1.5 times the
// model's time and the spare) reaches just as each window lands. Time spent so after the vocals were first in comes
// out of a budget, renewed by that long with the vocals in throughout; spent, the engine gives up (SGSingEngineGaveUp).
// While a faster copy is on its way (SGSingEngineHoldBudget) none is spent, and the budget starts full once it is in.
static const uint64_t kReserve = kSGSingRate / 2;   // more than the fade, so the glide out ends on separated sound
static const uint64_t kReturn = kSGSingEngineHop;
// After a flush or a start the vocals come in only with this much separated ahead, so they do not flip in and out while it refills.
static const uint64_t kReturnFresh = kSGSingRate * 2;
static const uint64_t kBudget = kSGSingRate * 8;
static const uint64_t kWarm = kSGSingRate * 12;   // after a flush the lead refills and the stage restarts: that start is not falling behind
// The RMS under which a chunk of the vocals stem counts as quiet (about -54 dBFS): the large model does not run on it.
static const double kQuietChunk = 0.002;
// The loudness the Sing page draws: per tenth of a second of the song, kept for the last kLevelSlots of them.
enum { kLevelBlock = kSGSingRate / 10, kLevelSlots = 128 };
// How often the worker looks for a new window; and after this many looks at a `written` that has not moved (0.5 s,
// longer than any IO buffer: Spotify paused, or its decoder stalled) it sleeps until a render moves it.
static const useconds_t kPoll = 10000;
static const unsigned kStillPolls = 500000 / kPoll;
// Spatial voice: at 90 degrees the pan goes this far of the way to one ear, the far ear hears the voice this
// many frames late (0.65 ms, sound's way around a head) and through a one-pole low-pass of this coefficient
// (about 3 kHz); the angle glides to where it is set over this long.
static const float kVoiceWidth = 0.5f;
static const float kVoiceDelay = 0.00065f * kSGSingRate;
static const float kVoiceShadow = 0.35f;
static const float kVoiceGlideSeconds = 0.05f;
// Distance and Room, with Spatial voice on: the voice is at its own level at kNearest and quieter farther off, by the
// square root of the distance (gentler than a free field's 1/d, so the far end still sings); the room's share grows from
// half of Room's at the nearest to all of it at the farthest. The room is AUReverb2's medium room, wet only, fed the
// voice's middle so its tail stays put as the head turns, and let ring kRoomTailSeconds after the voice stops reaching it.
static const float kNearest = 1, kFarthest = 6.5f;
static const int kRoomPreset = 2;
static const float kRoomTailSeconds = 4;

struct SGSingEngine {
    float *left, *right, *vocalsLeft, *vocalsRight;   // rings, a frame at position p at p % kRing
    float *leadLeft, *leadRight, *backLeft, *backRight;   // the vocals split into lead and backing, same addressing

    // Positions in frames of Spotify's sound since the engine was made: what was pulled, what was played,
    // and up to where the vocals are in.
    _Atomic uint64_t written, played, ready;
    _Atomic uint64_t base;        // where the worker starts over, at the latest flush
    _Atomic uint64_t karaBase;    // the first position the lead/backing rings hold (UINT64_MAX when none)
    atomic_uint generation;       // counts the flushes
    atomic_bool flushAsked, on, paused, hasSeparator, hasKaraoke;
    atomic_uint balanceBits;      // the lead/backing balance, 0 to 1, 0.5 the middle
    atomic_bool mixing, gaveUp;   // the render's, for the stats and Sing.x
    atomic_bool freshBudget;      // switched on again: the render starts the budget over
    atomic_bool budgetSpent;      // the render's: the budget ran out; karaWork rests the stage and tries again, paced
    _Atomic double flushAskedAt;  // when the last flush was asked, until the first sound after it is heard
    atomic_int firstSoundMs;      // that wait in ms plus 1 (0 when none), told by karaWork
    // Silence heard: runs of renders with no sound out (kind 1: Spotify gave none; kind 2: the song had sound and the
    // mixed output did not, so the song was passed as it is). The render logs a run when it ends; karaWork tells it.
    _Atomic uint64_t silentRuns, silentInFrames, silentGuardFrames;
    struct { _Atomic double ms; atomic_int kind, leadMs, state; } silentLog[8];
    int silentKind, silentLeadMs, silentState;   // the render's: the run now going
    uint64_t silentFrames;
    uint64_t silentStart;            // the render's: the ring position where the run now going began (build 72 diag)
    _Atomic uint64_t silentAt[8];
    // Build 72 diag: zeros the read ahead met in Spotify's mixer. kind 1: at the far edge of a read (thrown out), kind 2: inside
    // a read with sound after (kept in the ring), with the ring position they sit at.
    _Atomic uint64_t zeroEvents;
    struct { atomic_int kind, ms, runMs, offMs; _Atomic uint64_t at; } zeroLog[8];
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
    atomic_bool spatial;                // Spatial voice on: Distance and Room apply
    atomic_uint distanceBits, roomBits; // meters, and 0 to 1
    atomic_uint widthBits;              // the instruments' stereo width, 1 as the song has it
    SGDSPReverb *room;                  // NULL where AUReverb2 is missing (the Mac): no room
    float *send[2];                     // the room's input and output, kSGDSPEffectMaxFrames each
    float directGain, sendGain, width;  // the render's, gliding to what Distance, Room and width ask for
    uint64_t roomTail;                  // frames the room still rings after the voice stops reaching it
    atomic_uint leadCap;          // frames the lead may hold at most, separating or not (SGSingEngineSetLeadCap)

    // The render thread's own.
    bool running;                 // the rings are in use: Sing is on, or the lead is not given back yet
    float amount, vocalsGain, otherGain;
    float leadGain, backGain;     // the balance's, gliding to what balanceBits asks for
    float karaMix;                // 0 to 1: how much of the heard vocals are lead and backing, gliding when the stage toggles
    bool established;             // the vocals have been in since the rings last started over or the work resumed
    bool wasWorking;              // the last render's: working resumed (after a heat hold, a new model) starts over
    uint64_t recovering, steady;  // frames short of vocals since they were in, and frames in with them since
    uint64_t warm;                // frames left of the start-up grace after the rings start over: short of vocals there is not charged
    float voiceAngle;             // where the voice is now, gliding to voiceAngleBits
    float shadowLeft, shadowRight;   // the low-passes' last outputs, an ear each
    uint64_t ahead;               // the last entry made in `history`

    // The worker's.
    pthread_t worker;
    pthread_t karaWorker;         // runs a large lead/backing model (a stride above zero) apart from the vocal windows
    os_unfair_lock readyLock;     // `ready` and what it is made of, one writer at a time
    _Atomic uint64_t vocalEnd;    // where the vocals rings are final
    _Atomic uint64_t karaEndShared;   // where the large model's lead and backing reach
    _Atomic uint64_t karaEpoch;       // counts the worker's starts over: the karaoke thread's state is void when it moves
    atomic_bool karaOnShared;         // the large model's lead and backing are in the rings
    atomic_bool alive;
    dispatch_semaphore_t wake;    // slept on while off, held or without a model; the setters and Destroy signal it
    atomic_bool sleeping;         // asleep on `wake` until `written` moves: the one render that moves it signals
    os_unfair_lock lock;          // the separator, the karaoke separator, the errors and `asked`
    void *separator;              // retained
    void *karaoke;                // retained
    NSString *error;
    NSString *karaokeError;
    float *window[2], *vocals[2];
    float *karaIn[2], *karaLead[2], *karaBack[2];   // a karaoke chunk and its split

    _Atomic uint64_t windows, failures, dryFrames, averageMicroseconds;
    _Atomic uint64_t karaChunks, karaFailures, karaAverageMicroseconds, karaSkipped, karaTrips;
    atomic_bool karaHeld;
    _Atomic uint64_t karaOffSeconds;    // the cooldown after the stage fell behind, counted down by karaWork
    atomic_bool karaMixOn;              // the stage is on the whole song now (karaWork's mix)

    // The worker's loudness of the vocals and the rest per block, the block's number written last; and the next
    // block it measures.
    struct { _Atomic uint64_t block; atomic_uint vocals, rest; } levels[kLevelSlots];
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
    // The room's tail is the old place's: it does not ring on over the new one.
    if (engine->room) SGDSPReverbReset(engine->room);
    engine->roomTail = 0;
    uint64_t written = atomic_load_explicit(&engine->written, memory_order_relaxed);
    atomic_fetch_add(&engine->dropped, written - atomic_load_explicit(&engine->played, memory_order_relaxed));
    atomic_store(&engine->played, written);
    atomic_store(&engine->base, written);
    atomic_fetch_add(&engine->generation, 1);
    engine->amount = 0;
    engine->karaMix = 0;
    engine->established = false;
    engine->warm = kWarm;
    engine->recovering = engine->steady = 0;
    atomic_store(&engine->mixing, false);
}

// `count` frames from the mixer into the rings at `at`, in up to two runs where the ring wraps. With `kept`, it stops
// at the first part the mixer marks silent and sets the frames before it.
static void zeroNote(SGSingEngine *engine, int kind, uint64_t frames, uint64_t runFrames, uint64_t offFrames, uint64_t position) {
    uint64_t n = atomic_load_explicit(&engine->zeroEvents, memory_order_relaxed), slot = n % 8;
    atomic_store_explicit(&engine->zeroLog[slot].kind, kind, memory_order_relaxed);
    atomic_store_explicit(&engine->zeroLog[slot].ms, (int)(frames * 1000 / kSGSingRate), memory_order_relaxed);
    atomic_store_explicit(&engine->zeroLog[slot].runMs, (int)(runFrames * 1000 / kSGSingRate), memory_order_relaxed);
    atomic_store_explicit(&engine->zeroLog[slot].offMs, (int)(offFrames * 1000 / kSGSingRate), memory_order_relaxed);
    atomic_store_explicit(&engine->zeroLog[slot].at, position, memory_order_relaxed);
    atomic_store_explicit(&engine->zeroEvents, n + 1, memory_order_release);
}

static OSStatus pullInto(SGSingEngine *engine, uint64_t at, uint64_t count, SGSingPull pull, void *context, uint64_t *kept) {
    if (kept) *kept = 0;
    while (count) {
        uint64_t index = at % kRing, run = MIN(count, kRing - index);
        UInt32 sounding = (UInt32)run;
        OSStatus status = pull(context, (UInt32)run, engine->left + index, engine->right + index, kept ? &sounding : NULL);
        if (status != noErr) return status;
        if (kept && sounding == run) {
            // Exact zeros at the far end of what was read ahead (10 ms or more, both channels) are sound Spotify has not
            // decoded yet: they are not taken into the lead and reading ahead stops here until the next render. What
            // Spotify delivered of them counts as dropped, as a flush's held sound does, so the heard clock stays true.
            const UInt32 minZeros = (UInt32)(kSGSingRate / 100);
            UInt32 zeros = 0;
            while (zeros < run && engine->left[index + run - 1 - zeros] == 0 && engine->right[index + run - 1 - zeros] == 0) zeros++;
            if (zeros >= minZeros) {
                sounding = (UInt32)(run - zeros);
                atomic_fetch_add_explicit(&engine->dropped, zeros, memory_order_relaxed);
                zeroNote(engine, 1, zeros, run, run - zeros, at + (run - zeros));
            }
            // Diagnostics only: the longest block of exact zeros before that edge, with sound after it (kept in the ring).
            {
                UInt32 limit = (UInt32)(run - (zeros >= minZeros ? zeros : 0)), best = 0, bestAt = 0, current = 0;
                for (UInt32 j = 0; j < limit; j++) {
                    if (engine->left[index + j] == 0 && engine->right[index + j] == 0) {
                        current++;
                        if (current > best) { best = current; bestAt = j + 1 - current; }
                    } else {
                        current = 0;
                    }
                }
                if (best >= (UInt32)(kSGSingRate / 40) && bestAt + best < limit) zeroNote(engine, 2, best, run, bestAt, at + bestAt);
            }
        }
        if (kept) *kept += sounding;
        if (sounding < run) return noErr;
        at += run;
        count -= run;
    }
    return noErr;
}

// The gains for a level: the vocals up to 1, then the rest down to nothing at 2.
static void gainsFor(float level, float *vocals, float *other) {
    level = fmaxf(0, fminf(level, 2));
    *vocals = fminf(level, 1);
    *other = level <= 1 ? 1 : 2 - level;
}

// Where the voice is put at an angle: each ear's gain, delay in frames and low-pass coefficient (1 passes).
typedef struct {
    float gain[2], delay[2], shadow[2];
} Placement;

static Placement placementAt(float angle) {
    if (angle == 0) return (Placement){{1, 1}, {0, 0}, {1, 1}};
    // From -1 (the left ear) to 1 (the right): behind sounds as the front does, as it does to two ears.
    float side = sinf(angle), far = fabsf(side);
    // Equal power, with straight ahead at 1 each: the gains' squares always add up to 2.
    float pan = (kVoiceWidth * side + 1) * (float)M_PI_4;
    float gainLeft = (float)M_SQRT2 * cosf(pan), gainRight = (float)M_SQRT2 * sinf(pan);
    float delay = far * kVoiceDelay, shadow = 1 - far * (1 - kVoiceShadow);
    return side > 0 ? (Placement){{gainLeft, gainRight}, {delay, 0}, {shadow, 1}}
                    : (Placement){{gainLeft, gainRight}, {0, delay}, {1, shadow}};
}

// The heard vocals' middle at `position`: the balance's mix of lead and backing where the karaoke rings hold the
// song (at and past `karaBase`, the balance off the middle), the separated vocals elsewhere.
// The backing's boost at the slider's right end, and a limiter that leaves what is under 0.7 alone and rounds off what is over, so
// the boost cannot clip.
// Stored less 2, so that zero, the start, is 2x; set from the Karaoke page.
static atomic_uint sg_boostBits;
static float backingBoost(void) {
    uint32_t bits = atomic_load_explicit(&sg_boostBits, memory_order_relaxed);
    float value;
    memcpy(&value, &bits, sizeof value);
    return value + 2.0f;
}
void SGSingEngineSetBackingBoost(float boost) {
    float stored = boost - 2.0f;
    uint32_t bits;
    memcpy(&bits, &stored, sizeof bits);
    atomic_store(&sg_boostBits, bits);
}
static inline float softLimit(float x) {
    float a = fabsf(x);
    if (a <= 0.7f) return x;
    return copysignf(0.7f + 0.3f * tanhf((a - 0.7f) / 0.3f), x);
}

static inline float heardMiddleAt(SGSingEngine *engine, uint64_t position, float mix, float leadGain, float backGain) {
    uint64_t index = position % kRing;
    float plain = (engine->vocalsLeft[index] + engine->vocalsRight[index]) * 0.5f;
    if (mix <= 0) return plain;
    float split = (leadGain * (engine->leadLeft[index] + engine->leadRight[index])
                   + backGain * (engine->backLeft[index] + engine->backRight[index])) * 0.5f;
    return plain + mix * (split - plain);
}

// heardMiddleAt `delay` frames before `position`, as middleBefore is middleAt's.
static inline float heardMiddleBefore(SGSingEngine *engine, uint64_t position, uint64_t base, float delay,
                                      float mix, float leadGain, float backGain) {
    uint64_t whole = (uint64_t)delay;
    float part = delay - (float)whole;
    if (position < base + whole + 1) return heardMiddleAt(engine, position, mix, leadGain, backGain);
    return heardMiddleAt(engine, position - whole, mix, leadGain, backGain) * (1 - part)
           + heardMiddleAt(engine, position - whole - 1, mix, leadGain, backGain) * part;
}

OSStatus SGSingEngineRender(SGSingEngine *engine, UInt32 frames, float *left, float *right, SGSingPull pull, void *context) {
    // Larger than any slice an output asks for, and more than the rings leave room for: passed as it is.
    if (frames > kSGSingRate / 4) return pull(context, frames, left, right, NULL);
    bool on = atomic_load_explicit(&engine->on, memory_order_relaxed);
    if (!engine->running) {
        if (!on) return pull(context, frames, left, right, NULL);
        engine->running = true;
        startOver(engine);
        atomic_store(&engine->flushAsked, false);
    }
    if (atomic_exchange_explicit(&engine->flushAsked, false, memory_order_relaxed)) startOver(engine);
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
    count = MIN(count, (int64_t)(kRing - kSGSingMaxWindowFrames) - (int64_t)held);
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
    bool warming = engine->warm > 0;
    if (warming) engine->warm -= MIN(engine->warm, (uint64_t)frames);
    bool mixing = atomic_load_explicit(&engine->mixing, memory_order_relaxed);
    if (mixing && (!working || ahead < (int64_t)(kReserve + frames))) {
        mixing = false;
        engine->steady = 0;
    } else if (!mixing && working && ahead >= (int64_t)(engine->established ? kReturn : kReturnFresh)) {
        mixing = engine->established = true;
    }
    if (mixing) {
        engine->steady += frames;
        if (engine->steady >= kBudget) engine->recovering = 0;
    } else if (capped || atomic_load_explicit(&engine->budgetHeld, memory_order_relaxed) || atomic_load_explicit(&engine->karaHeld, memory_order_relaxed)
               || atomic_load_explicit(&engine->karaOffSeconds, memory_order_relaxed) > 0) {
        // Short of vocals for the cap or a hold, not the model: none of the budget is spent.
        engine->recovering = 0;
    } else if (warming) {
        // The start after a flush: the lead refills and the stage covers again. Not charged, so a track change cannot spend the budget.
        engine->recovering = 0;
    } else if (working && engine->established) {
        engine->recovering += frames;
        if (engine->recovering >= kBudget) {
            // Short of vocals for the whole budget: the song is not given up on. The stage rests and tries again, paced (karaWork).
            engine->recovering = 0;
            engine->established = false;
            atomic_store_explicit(&engine->budgetSpent, true, memory_order_release);
        }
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
    float directStep = (directTo - engine->directGain) / frames, sendStep = (sendTo - engine->sendGain) / frames;
    float widthStep = (widthTo - engine->width) / frames;
    bool sending = engine->room && (sendTo > 0 || engine->sendGain > 0 || engine->roomTail > 0);
    float fade = 1.0f / (kFadeSeconds * kSGSingRate), amountTo = on && mixing ? 1 : 0;

    // The voice's angle glides the short way round toward the one set, and lands on it; within the buffer
    // each ear's gain, delay and low-pass move in a straight line from where the angle was to where it is.
    float angleTo = loadFloat(&engine->voiceAngleBits), angleFrom = engine->voiceAngle;
    float turn = remainderf(angleTo - angleFrom, 2 * (float)M_PI);
    float angle = fabsf(turn) < 1e-4f ? angleTo : remainderf(angleFrom + turn * (1 - expf(-(float)frames / (kVoiceGlideSeconds * kSGSingRate))), 2 * (float)M_PI);
    engine->voiceAngle = angle;
    bool placed = angleFrom != 0 || angle != 0;
    Placement from = placementAt(angleFrom), to = placementAt(angle);
    uint64_t base = atomic_load_explicit(&engine->base, memory_order_relaxed);
    // The balance: the lead's and the backing's gains glide like the level's. Off the middle with the karaoke
    // rings holding the song, the heard vocals are their mix; at the middle the separated vocals are heard exactly.
    float balanceTo = loadFloat(&engine->balanceBits);
    // The backing alone is thin next to the whole vocals, so it rises to kBackingBoost times toward the right end.
    float leadTo = balanceTo <= 0.5f ? 1 : 2 * (1 - balanceTo), backTo = balanceTo >= 0.5f ? 1 + (backingBoost() - 1) * 2 * (balanceTo - 0.5f) : 2 * balanceTo;
    float leadStep = (leadTo - engine->leadGain) / frames, backStep = (backTo - engine->backGain) / frames;
    uint64_t karaBase = atomic_load_explicit(&engine->karaBase, memory_order_acquire);
    bool karaEngaged = fabsf(balanceTo - 0.5f) > 0.001f && karaBase != UINT64_MAX;

    float karaStep = 1.0f / (0.15f * (float)kSGSingRate);
    uint64_t dry = 0;
    for (UInt32 i = 0; i < frames; i++) {
        uint64_t position = played + i, index = position % kRing;
        float x = engine->left[index], y = engine->right[index];
        engine->vocalsGain += vocalsStep;
        engine->otherGain += otherStep;
        engine->directGain += directStep;
        engine->sendGain += sendStep;
        engine->width += widthStep;
        engine->leadGain += leadStep;
        engine->backGain += backStep;
        // The stage on or off glides: the heard vocals fade between the plain ones and the lead and backing mix.
        float karaTarget = karaEngaged && position >= karaBase ? 1.0f : 0.0f;
        engine->karaMix += fmaxf(-karaStep, fminf(karaTarget - engine->karaMix, karaStep));
        float voiceSend = 0;
        // Covered or not, the removal glides over kFadeSeconds both ways: a lapse or a re-cover never snaps the
        // vocals out or back in (the pop), and with nothing covered the song plays as it is.
        float wantAmount = position < ready ? amountTo : 0.0f;
        engine->amount += fmaxf(-fade, fminf(wantAmount - engine->amount, fade));
        // Above zero, not above a threshold: a glide's first step (1 / (fade x rate)) is under 1e-4 for a fade of 0.2 s or more.
        if (engine->amount > 0) {
            float a = engine->amount, otherGain = engine->otherGain - 1;
            float v = engine->vocalsLeft[index], w = engine->vocalsRight[index];
            // The vocals as the balance hears them: its mix of lead and backing where the karaoke rings hold the
            // song, the separated vocals themselves elsewhere. The removal below still takes the full vocals out.
            float hv = v, hw = w;
            if (engine->karaMix > 0) {
                float splitLeft = softLimit(engine->leadGain * engine->leadLeft[index] + engine->backGain * engine->backLeft[index]);
                float splitRight = softLimit(engine->leadGain * engine->leadRight[index] + engine->backGain * engine->backRight[index]);
                hv = v + engine->karaMix * (splitLeft - v);
                hw = w + engine->karaMix * (splitRight - w);
            }
            // The vocals where they are to sound: as separated straight ahead.
            float placedLeft = hv, placedRight = hw;
            if (placed) {
                float t = (float)(i + 1) / (float)frames, sides = (hv - hw) * 0.5f;
                float leftIn = heardMiddleBefore(engine, position, base, from.delay[0] + (to.delay[0] - from.delay[0]) * t,
                                                 engine->karaMix, engine->leadGain, engine->backGain);
                float rightIn = heardMiddleBefore(engine, position, base, from.delay[1] + (to.delay[1] - from.delay[1]) * t,
                                                  engine->karaMix, engine->leadGain, engine->backGain);
                engine->shadowLeft += (from.shadow[0] + (to.shadow[0] - from.shadow[0]) * t) * (leftIn - engine->shadowLeft);
                engine->shadowRight += (from.shadow[1] + (to.shadow[1] - from.shadow[1]) * t) * (rightIn - engine->shadowRight);
                placedLeft = (from.gain[0] + (to.gain[0] - from.gain[0]) * t) * engine->shadowLeft + sides;
                placedRight = (from.gain[1] + (to.gain[1] - from.gain[1]) * t) * engine->shadowRight - sides;
            } else {
                engine->shadowLeft = engine->shadowRight = (hv + hw) * 0.5f;
            }
            float voice = engine->vocalsGain * engine->directGain;
            voiceSend = a * engine->vocalsGain * engine->sendGain * (hv + hw) * 0.5f;
            // Instruments width: the rest's side (half its left less its right) scaled, its middle kept.
            float side = (engine->width - 1) * ((x - v) - (y - w)) * 0.5f * engine->otherGain;
            left[i] = fmaxf(-1, fminf(x + a * (voice * placedLeft - v + otherGain * (x - v) + side), 1));
            right[i] = fmaxf(-1, fminf(y + a * (voice * placedRight - w + otherGain * (y - w) - side), 1));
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
    if (sending) engine->roomTail = sendTo > 0 || engine->sendGain > 1e-4f ? (uint64_t)(kRoomTailSeconds * kSGSingRate)
                                                                          : engine->roomTail > frames ? engine->roomTail - frames : 0;
    engine->directGain = directTo;
    engine->sendGain = sendTo;
    engine->width = widthTo;
    engine->vocalsGain = vocalsTo;
    engine->otherGain = otherTo;
    engine->leadGain = leadTo;
    engine->backGain = backTo;
    // The first sound heard after a flush: how long it took from the flush to a non-silent buffer.
    double askedAt = atomic_load_explicit(&engine->flushAskedAt, memory_order_relaxed);
    if (askedAt > 0 && !atomic_load_explicit(&engine->flushAsked, memory_order_relaxed)) {
        float peak = 0;
        for (UInt32 k = 0; k < frames; k++) peak = fmaxf(peak, fmaxf(fabsf(left[k]), fabsf(right[k])));
        if (peak > 0.001f) {
            double waitedMs = (CFAbsoluteTimeGetCurrent() - askedAt) * 1000;
            atomic_store_explicit(&engine->flushAskedAt, 0, memory_order_relaxed);
            if (waitedMs < 30000) atomic_store_explicit(&engine->firstSoundMs, (int)waitedMs + 1, memory_order_relaxed);
        }
    }
    // Never silent when the song has sound: a mix that comes out silent where Spotify delivered sound plays the song as it is.
    // The level at its vocals-only end is silent by choice, and is left alone.
    float inPeak = 0, outPeak = 0;
    for (UInt32 k = 0; k < frames; k++) {
        uint64_t at = (played + k) % kRing;
        inPeak = fmaxf(inPeak, fmaxf(fabsf(engine->left[at]), fabsf(engine->right[at])));
        outPeak = fmaxf(outPeak, fmaxf(fabsf(left[k]), fabsf(right[k])));
    }
    int silence = 0;
    if (on && !atomic_load_explicit(&engine->paused, memory_order_relaxed) && outPeak < 1e-4f) {
        if (inPeak > 1e-3f && otherTo > 0.5f) {
            for (UInt32 k = 0; k < frames; k++) {
                uint64_t at = (played + k) % kRing;
                left[k] = engine->left[at];
                right[k] = engine->right[at];
            }
            atomic_fetch_add_explicit(&engine->silentGuardFrames, frames, memory_order_relaxed);
            silence = 2;
        } else if (inPeak < 1e-4f) {
            atomic_fetch_add_explicit(&engine->silentInFrames, frames, memory_order_relaxed);
            silence = 1;
        }
    }
    if (silence != engine->silentKind) {
        if (engine->silentKind && engine->silentFrames >= kSGSingRate / 20) {
            uint64_t n = atomic_load_explicit(&engine->silentRuns, memory_order_relaxed), slot = n % 8;
            atomic_store_explicit(&engine->silentLog[slot].ms, (double)engine->silentFrames * 1000.0 / kSGSingRate, memory_order_relaxed);
            atomic_store_explicit(&engine->silentLog[slot].kind, engine->silentKind, memory_order_relaxed);
            atomic_store_explicit(&engine->silentLog[slot].leadMs, engine->silentLeadMs, memory_order_relaxed);
            atomic_store_explicit(&engine->silentLog[slot].state, engine->silentState, memory_order_relaxed);
            atomic_store_explicit(&engine->silentAt[slot], engine->silentStart, memory_order_relaxed);
            atomic_store_explicit(&engine->silentRuns, n + 1, memory_order_release);
        }
        engine->silentKind = silence;
        engine->silentFrames = 0;
        engine->silentLeadMs = (int)(held * 1000 / kSGSingRate);
        engine->silentStart = played;
        engine->silentState = (mixing ? 1 : 0) | (engine->amount > 0.01f ? 2 : 0);
    }
    if (silence) engine->silentFrames += frames;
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

static id<SGSingLeadBacking> currentKaraoke(SGSingEngine *engine) {
    os_unfair_lock_lock(&engine->lock);
    id<SGSingLeadBacking> karaoke = (__bridge id<SGSingLeadBacking>)engine->karaoke;
    os_unfair_lock_unlock(&engine->lock);
    return karaoke;
}

static void setKaraokeError(SGSingEngine *engine, NSString *error) {
    os_unfair_lock_lock(&engine->lock);
    engine->karaokeError = error;
    os_unfair_lock_unlock(&engine->lock);
}

// The lead that keeps the vocals in ahead of what plays: a window, then the model's time and some spare.
// `extraSeconds` is a large model's: its time, and how far behind the vocals its coverage runs (up to a stride and a hop);
// the lead then runs to 10 s.
static void updateTarget(SGSingEngine *engine, double windowFrames, double modelSeconds, double extraSeconds) {
    double lead = windowFrames + (modelSeconds * kLeadPerModelTime + kLeadSpare + extraSeconds) * kSGSingRate;
    double longest = extraSeconds > 0 ? 9.0 * kSGSingRate : fmin(fmax((double)kLongestLead, windowFrames + 4.0 * kSGSingRate), 10.0 * kSGSingRate);
    atomic_store(&engine->targetLead, (unsigned)fmax(kShortestLead, fmin(lead, longest)));
}

// The loudness (RMS of both channels) of the vocals and of the rest, per block not measured yet from `start`, where
// the window just separated begins, to `ready`; read from the worker's own copy of the window and its vocals, as the
// render may have pulled new sound over the rings there while the model ran.
static void measureLevels(SGSingEngine *engine, uint64_t start, uint64_t ready) {
    engine->nextLevel = MAX(engine->nextLevel, (start + kLevelBlock - 1) / kLevelBlock);
    for (; (engine->nextLevel + 1) * kLevelBlock <= ready; engine->nextLevel++) {
        double vocals = 0, rest = 0;
        for (uint64_t p = engine->nextLevel * kLevelBlock; p < (engine->nextLevel + 1) * kLevelBlock; p++) {
            uint64_t i = p - start;
            float v = engine->vocals[0][i], w = engine->vocals[1][i], x = engine->window[0][i] - v, y = engine->window[1][i] - w;
            vocals += v * v + w * w;
            rest += x * x + y * y;
        }
        __typeof__(engine->levels[0]) *slot = &engine->levels[engine->nextLevel % kLevelSlots];
        storeFloat(&slot->vocals, (float)sqrt(vocals / (2 * kLevelBlock)));
        storeFloat(&slot->rest, (float)sqrt(rest / (2 * kLevelBlock)));
        atomic_store_explicit(&slot->block, engine->nextLevel + 1, memory_order_release);   // + 1: 0 is never written
    }
}

// `ready`: the vocals' end, held back to the large lead/backing model's end while its stage is on. readyLock held.
static void publishReady(SGSingEngine *engine) {
    uint64_t end = atomic_load_explicit(&engine->vocalEnd, memory_order_acquire);
    uint64_t to = atomic_load(&engine->karaOnShared) ? MIN(end, atomic_load(&engine->karaEndShared)) : end;
    atomic_store_explicit(&engine->ready, to, memory_order_release);
}

// The worker starts over at `start`: the large model's coverage goes, and its thread learns of it by the epoch.
static void resetShared(SGSingEngine *engine, uint64_t start) {
    os_unfair_lock_lock(&engine->readyLock);
    atomic_fetch_add_explicit(&engine->karaEpoch, 1, memory_order_release);
    atomic_store_explicit(&engine->vocalEnd, start, memory_order_release);
    atomic_store(&engine->karaOnShared, false);
    atomic_store(&engine->karaEndShared, 0);
    atomic_store_explicit(&engine->karaBase, UINT64_MAX, memory_order_release);
    atomic_store_explicit(&engine->ready, start, memory_order_release);
    os_unfair_lock_unlock(&engine->readyLock);
}

// The debug report's stage log (see SGSingEngine.h).
static os_unfair_lock sg_noteLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSString *> *sg_notes, *sg_chunkLog, *sg_trace;

static NSString *noteTime(void) {
    static NSDateFormatter *format;
    if (!format) {
        format = [NSDateFormatter new];
        format.dateFormat = @"HH:mm:ss";
    }
    return [format stringFromDate:NSDate.date];
}

void SGSingEngineNote(NSString *text) {
    os_unfair_lock_lock(&sg_noteLock);
    if (!sg_notes) sg_notes = [NSMutableArray array];
    [sg_notes addObject:[NSString stringWithFormat:@"%@ %@", noteTime(), text]];
    if (sg_notes.count > 40) [sg_notes removeObjectAtIndex:0];
    os_unfair_lock_unlock(&sg_noteLock);
}

// Build 72 diagnostics: device state, audio route, lifecycle and a heartbeat that a next launch reads. Logging only.
static _Atomic int sg_appState = -1, sg_protectedData = -1, sg_batteryPercent = -1, sg_batteryState = -1;
static NSString *const kHeartbeatKey = @"SGSingHeartbeat";

static long headroomMB(void) {
    typedef size_t (*AvailableFn)(void);
    AvailableFn fn = (AvailableFn)dlsym(RTLD_DEFAULT, "os_proc_available_memory");
    return fn ? (long)(fn() / (1024 * 1024)) : -1;
}

static void deviceRefresh(void) {   // the main thread's: the app and battery state
    Class appClass = NSClassFromString(@"UIApplication");
    id app = appClass ? ((id (*)(id, SEL))objc_msgSend)(appClass, NSSelectorFromString(@"sharedApplication")) : nil;
    if (app) {
        atomic_store(&sg_appState, (int)((NSInteger (*)(id, SEL))objc_msgSend)(app, NSSelectorFromString(@"applicationState")));
        atomic_store(&sg_protectedData, ((BOOL (*)(id, SEL))objc_msgSend)(app, NSSelectorFromString(@"isProtectedDataAvailable")) ? 1 : 0);
    }
    Class deviceClass = NSClassFromString(@"UIDevice");
    id device = deviceClass ? ((id (*)(id, SEL))objc_msgSend)(deviceClass, NSSelectorFromString(@"currentDevice")) : nil;
    if (device) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(device, NSSelectorFromString(@"setBatteryMonitoringEnabled:"), YES);
        float level = ((float (*)(id, SEL))objc_msgSend)(device, NSSelectorFromString(@"batteryLevel"));
        atomic_store(&sg_batteryPercent, level < 0 ? -1 : (int)(level * 100 + 0.5f));
        atomic_store(&sg_batteryState, (int)((NSInteger (*)(id, SEL))objc_msgSend)(device, NSSelectorFromString(@"batteryState")));
    }
}

static void heartbeatWrite(BOOL clean) {
    NSDictionary *beat = @{@"t": @(CFAbsoluteTimeGetCurrent()), @"state": @(atomic_load(&sg_appState)), @"mem": @(headroomMB()),
                           @"prot": @(atomic_load(&sg_protectedData)), @"clean": @(clean)};
    [NSUserDefaults.standardUserDefaults setObject:beat forKey:kHeartbeatKey];
}

static const char *appStateName(int state) {
    return state == 0 ? "in front" : state == 1 ? "inactive" : state == 2 ? "in the background" : "unknown";
}

// Once per launch: what the last run left behind, and the observers that log the app's lifecycle.
static void lifecycleStart(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *previous = [NSUserDefaults.standardUserDefaults dictionaryForKey:kHeartbeatKey];
        if (previous) {
            double ago = CFAbsoluteTimeGetCurrent() - [previous[@"t"] doubleValue];
            SGSingEngineNote([NSString stringWithFormat:@"previous run: last heartbeat %.0f s ago, app %s, clean exit %@, %ld MB left, protected data %d",
                              ago, appStateName([previous[@"state"] intValue]), [previous[@"clean"] boolValue] ? @"yes" : @"no",
                              [previous[@"mem"] longValue], [previous[@"prot"] intValue]]);
        } else {
            SGSingEngineNote(@"previous run: no heartbeat recorded");
        }
        NSArray<NSString *> *names = @[@"UIApplicationWillResignActiveNotification", @"UIApplicationDidEnterBackgroundNotification",
                                       @"UIApplicationWillEnterForegroundNotification", @"UIApplicationDidBecomeActiveNotification",
                                       @"UIApplicationWillTerminateNotification", @"UIApplicationProtectedDataWillBecomeUnavailable",
                                       @"UIApplicationProtectedDataDidBecomeAvailable", @"UIApplicationDidReceiveMemoryWarningNotification"];
        for (NSString *name in names) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                (void)note;
                deviceRefresh();
                SGSingEngineNote([NSString stringWithFormat:@"lifecycle: %@ (app %s, protected data %d, %ld MB left)", name,
                                  appStateName(atomic_load(&sg_appState)), atomic_load(&sg_protectedData), headroomMB()]);
                heartbeatWrite([name isEqualToString:@"UIApplicationWillTerminateNotification"]);
            }];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ deviceRefresh(); });
    });
}

// The audio route and format as the session has them now (any thread), as one line.
static NSString *routeLine(void) {
    Class sessionClass = NSClassFromString(@"AVAudioSession");
    id session = sessionClass ? ((id (*)(id, SEL))objc_msgSend)(sessionClass, NSSelectorFromString(@"sharedInstance")) : nil;
    if (!session) return @"no audio session";
    double rate = ((double (*)(id, SEL))objc_msgSend)(session, NSSelectorFromString(@"sampleRate"));
    double buffer = ((double (*)(id, SEL))objc_msgSend)(session, NSSelectorFromString(@"IOBufferDuration"));
    NSInteger channels = ((NSInteger (*)(id, SEL))objc_msgSend)(session, NSSelectorFromString(@"outputNumberOfChannels"));
    id route = ((id (*)(id, SEL))objc_msgSend)(session, NSSelectorFromString(@"currentRoute"));
    id outputs = route ? ((id (*)(id, SEL))objc_msgSend)(route, NSSelectorFromString(@"outputs")) : nil;
    id first = [outputs isKindOfClass:NSArray.class] && [outputs count] ? [outputs firstObject] : nil;
    id type = first ? ((id (*)(id, SEL))objc_msgSend)(first, NSSelectorFromString(@"portType")) : nil;
    id name = first ? ((id (*)(id, SEL))objc_msgSend)(first, NSSelectorFromString(@"portName")) : nil;
    return [NSString stringWithFormat:@"output %@ (%@), %.0f Hz, buffer %.4f s, %ld channels, the engine's rate %d Hz",
            type ?: @"none", name ?: @"none", rate, buffer, (long)channels, (int)kSGSingRate];
}

NSArray<NSString *> *SGSingEngineDrainNotes(void) {
    os_unfair_lock_lock(&sg_noteLock);
    NSArray<NSString *> *notes = sg_notes ? [sg_notes copy] : @[];
    [sg_notes removeAllObjects];
    os_unfair_lock_unlock(&sg_noteLock);
    return notes;
}

static _Atomic uint64_t sg_inflightChunk;   // the chunk the stage thread is inside the model for (0 when none)
static _Atomic uint64_t sg_inflightSinceMS;   // when it began, in ms of CFAbsoluteTime
static _Atomic bool sg_inflightBackground;    // the stage saw the app in the background when it began

// What the chunk lines of a post add up to, so a post that is cut short still says how the lead moved and how the seams did.
static struct { unsigned chunks, jumps, slow, seams, heavySeams; double leadMin, leadMax, leadPrev, slowest; } sg_stat;

static void chunkStat(double leadPercent, double chunkMS) {
    os_unfair_lock_lock(&sg_noteLock);
    if (sg_stat.chunks == 0) {
        sg_stat.leadMin = sg_stat.leadMax = leadPercent;
    } else {
        if (leadPercent < sg_stat.leadMin) sg_stat.leadMin = leadPercent;
        if (leadPercent > sg_stat.leadMax) sg_stat.leadMax = leadPercent;
        if (fabs(leadPercent - sg_stat.leadPrev) >= 30) sg_stat.jumps++;
    }
    sg_stat.leadPrev = leadPercent;
    sg_stat.chunks++;
    if (chunkMS > sg_stat.slowest) sg_stat.slowest = chunkMS;
    if (chunkMS > 1500) sg_stat.slow++;
    os_unfair_lock_unlock(&sg_noteLock);
}

static void seamStat(int bad, int blocks) {
    os_unfair_lock_lock(&sg_noteLock);
    sg_stat.seams++;
    if (bad * 2 >= blocks) sg_stat.heavySeams++;
    os_unfair_lock_unlock(&sg_noteLock);
}

static void chunkLogAdd(NSString *text) {
    os_unfair_lock_lock(&sg_noteLock);
    if (!sg_chunkLog) sg_chunkLog = [NSMutableArray array];
    [sg_chunkLog addObject:[NSString stringWithFormat:@"%@ %@", noteTime(), text]];
    if (sg_chunkLog.count > 12) [sg_chunkLog removeObjectAtIndex:0];
    if (!sg_trace) sg_trace = [NSMutableArray array];
    [sg_trace addObject:sg_chunkLog.lastObject];
    if (sg_trace.count > 400) [sg_trace removeObjectAtIndex:0];
    os_unfair_lock_unlock(&sg_noteLock);
}

void SGSingEngineTrace(NSString *text) {
    os_unfair_lock_lock(&sg_noteLock);
    if (!sg_trace) sg_trace = [NSMutableArray array];
    [sg_trace addObject:[NSString stringWithFormat:@"%@ %@", noteTime(), text]];
    if (sg_trace.count > 400) [sg_trace removeObjectAtIndex:0];
    os_unfair_lock_unlock(&sg_noteLock);
}

NSArray<NSString *> *SGSingEngineDrainTrace(void) {
    os_unfair_lock_lock(&sg_noteLock);
    NSMutableArray<NSString *> *lines = sg_trace ? [sg_trace mutableCopy] : [NSMutableArray array];
    [sg_trace removeAllObjects];
    NSString *summary = sg_stat.chunks == 0 ? @"SUMMARY since the last post: no chunks"
        : [NSString stringWithFormat:@"SUMMARY since the last post: %u chunks, the lead is %.0f to %.0f%% of the input (%u jumps of 30 points or more between chunks), %u chunks with seam blocks differing (%u with half or more differing), slowest chunk %.0f ms, %u chunks over 1.5 s",
                           sg_stat.chunks, sg_stat.leadMin, sg_stat.leadMax, sg_stat.jumps, sg_stat.seams, sg_stat.heavySeams, sg_stat.slowest, sg_stat.slow];
    memset(&sg_stat, 0, sizeof(sg_stat));
    os_unfair_lock_unlock(&sg_noteLock);
    [lines insertObject:summary atIndex:0];
    return lines;
}

NSString *SGSingEngineChunkLogText(void) {
    os_unfair_lock_lock(&sg_noteLock);
    NSMutableString *text = [NSMutableString stringWithString:sg_chunkLog.count ? [sg_chunkLog componentsJoinedByString:@"\n"] : @"none yet"];
    os_unfair_lock_unlock(&sg_noteLock);
    uint64_t since = atomic_load(&sg_inflightSinceMS);
    if (since) {
        double running = CFAbsoluteTimeGetCurrent() - (double)since / 1000.0;
        [text appendFormat:@"\nin the model now: chunk %llu has run %.1f s (began %@)", atomic_load(&sg_inflightChunk) + 1, running,
                           atomic_load(&sg_inflightBackground) ? @"in the background" : @"in the foreground"];
    }
    return text;
}

static const char *heatName(NSProcessInfoThermalState state) {
    switch (state) {
        case NSProcessInfoThermalStateNominal: return "nominal";
        case NSProcessInfoThermalStateFair: return "fair";
        case NSProcessInfoThermalStateSerious: return "serious";
        case NSProcessInfoThermalStateCritical: return "critical";
    }
    return "unknown";
}

// The large lead/backing model, once per stride on its own thread: the vocal windows keep their pace while it runs, and a
// chunk that fails passes as all lead without a second try. The vocals count as ready up to where its chunks reach.
static void *karaWork(void *argument) {
    SGSingEngine *engine = argument;
    pthread_setname_np("spotifyglass.karaoke");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    uint64_t epoch = UINT64_MAX, karaEnd = 0, levelNext = 0;
    bool karaOn = false, held = false, lastMix = false;
    CFAbsoluteTime cooldownUntil = 0, lastBehind = 0;
    int tripCount = 0, lastReason = -1;
    CFAbsoluteTime waitSince = 0, lastWaitNote = 0;
    CFAbsoluteTime lastChunkAt = CFAbsoluteTimeGetCurrent(), lastBeatNote = 0, firstWaitSince = 0;
    int beatsInHole = 0;
    // Diagnostics (no behavior change): where the loop spends the seconds between chunks, logged when one is slow.
    CFAbsoluteTime lastPassAt = 0, restartAt = 0;
    unsigned gateOff = 0, gateSound = 0, gateHeat = 0, gateFirst = 0, gateRest = 0, gateDrop = 0, passCount = 0;
    int section = 0;
    uint64_t lastStrideNote = 0;
    bool lastHeldNote = false;
    unsigned slowRun = 0;   // chunks in a row that took over 1.5 s
    double backoff = 3;   // how long the stage stays off after falling behind: 3 s, doubling while it keeps happening, up to 20 s
    int lapseStreak = 0;
    unsigned seenGeneration = UINT_MAX;
    uint64_t seenSilent = 0, seenZero = 0;
    CFAbsoluteTime lastBeatWrite = 0, lastDeviceNote = 0;
    NSString *lastRoute = nil;
    lifecycleStart();
    double spentBackoff = 10;   // how long the stage rests after the budget ran out: 10 s, doubling while it keeps happening, up to 30 s
    CFAbsoluteTime lastSpentAt = 0;
    CFAbsoluteTime lastLapseAt = 0;
    NSString *lastLapse = [NSUserDefaults.standardUserDefaults stringForKey:@"SGSingLastLapse"];
    if (lastLapse.length) {
        SGSingEngineNote([NSString stringWithFormat:@"before the last restart: %@", lastLapse]);
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"SGSingLastLapse"];
    }
    while (atomic_load(&engine->alive)) {
        CFAbsoluteTime topNow = CFAbsoluteTimeGetCurrent();
        if (lastPassAt > 0 && topNow - lastPassAt > 1.5) {
            SGSingEngineNote([NSString stringWithFormat:@"diag: the karaoke thread made no pass for %.1f s, it was in section %d (1 gates, 2 prepare, 3 model, 4 blend, 5 lock, 6 publish), karaOn %d",
                              topNow - lastPassAt, section, karaOn ? 1 : 0]);
        }
        lastPassAt = topNow;
        passCount++;
        if (topNow - lastBeatWrite >= 10) {
            lastBeatWrite = topNow;
            dispatch_async(dispatch_get_main_queue(), ^{ deviceRefresh(); });
            heartbeatWrite(NO);
            NSString *route = routeLine();
            if (!lastRoute || ![route isEqualToString:lastRoute] || topNow - lastDeviceNote >= 60) {
                BOOL changed = lastRoute && ![route isEqualToString:lastRoute];
                lastRoute = route;
                lastDeviceNote = topNow;
                int battery = atomic_load(&sg_batteryPercent), chargeState = atomic_load(&sg_batteryState);
                SGSingEngineNote([NSString stringWithFormat:@"device: battery %d%% %s, Low Power Mode %s, thermal %s, app %s, protected data %d, %ld MB left | %s%@",
                                  battery, chargeState == 2 ? "charging" : chargeState == 3 ? "full" : chargeState == 1 ? "unplugged" : "unknown",
                                  NSProcessInfo.processInfo.lowPowerModeEnabled ? "on" : "off", heatName(NSProcessInfo.processInfo.thermalState),
                                  appStateName(atomic_load(&sg_appState)), atomic_load(&sg_protectedData), headroomMB(),
                                  changed ? "ROUTE CHANGED: " : "", route]);
            }
        }
        section = 0;
        int firstSound = atomic_exchange_explicit(&engine->firstSoundMs, 0, memory_order_relaxed);
        if (firstSound > 0) SGSingEngineNote([NSString stringWithFormat:@"first sound after flush: %d ms", firstSound - 1]);
        uint64_t silentRuns = atomic_load_explicit(&engine->silentRuns, memory_order_acquire);
        if (silentRuns > seenSilent + 8) seenSilent = silentRuns - 8;
        for (; seenSilent < silentRuns; seenSilent++) {
            int kind = atomic_load_explicit(&engine->silentLog[seenSilent % 8].kind, memory_order_relaxed);
            int state = atomic_load_explicit(&engine->silentLog[seenSilent % 8].state, memory_order_relaxed);
            SGSingEngineNote([NSString stringWithFormat:@"silent, just ended: %.0f ms, %@, lead %.1f s at its start, vocals %@, removal %@ (so far Spotify gave no sound for %.1f s, the song was passed through for %.1f s), run began at ring %.2f s",
                              atomic_load_explicit(&engine->silentLog[seenSilent % 8].ms, memory_order_relaxed),
                              kind == 1 ? @"Spotify gave no sound" : @"the mix was silent, the song was passed as it is",
                              atomic_load_explicit(&engine->silentLog[seenSilent % 8].leadMs, memory_order_relaxed) / 1000.0,
                              state & 1 ? @"out" : @"in", state & 2 ? @"on" : @"off",
                              (double)atomic_load_explicit(&engine->silentInFrames, memory_order_relaxed) / kSGSingRate,
                              (double)atomic_load_explicit(&engine->silentGuardFrames, memory_order_relaxed) / kSGSingRate,
                              (double)atomic_load_explicit(&engine->silentAt[seenSilent % 8], memory_order_relaxed) / kSGSingRate]);
        }
        uint64_t zeroEvents = atomic_load_explicit(&engine->zeroEvents, memory_order_acquire);
        if (zeroEvents > seenZero + 8) seenZero = zeroEvents - 8;
        int zeroCount = 0, zeroTotalMS = 0, zeroEdge = 0, zeroKept = 0;
        double zeroFirstAt = 0, zeroLastAt = 0;
        for (; seenZero < zeroEvents; seenZero++) {
            double zeroAt = (double)atomic_load_explicit(&engine->zeroLog[seenZero % 8].at, memory_order_relaxed) / kSGSingRate;
            if (zeroCount++ == 0) zeroFirstAt = zeroAt;
            zeroLastAt = zeroAt;
            zeroTotalMS += atomic_load_explicit(&engine->zeroLog[seenZero % 8].ms, memory_order_relaxed);
            if (atomic_load_explicit(&engine->zeroLog[seenZero % 8].kind, memory_order_relaxed) == 1) zeroEdge++;
            else zeroKept++;
        }
        if (zeroCount > 0) {
            SGSingEngineNote([NSString stringWithFormat:@"diag zeros: %d events, %d ms in all, %d at the far edge (thrown out), %d inside a read with sound after (kept), ring position %.2f to %.2f s (played %.2f s, written %.2f s)",
                              zeroCount, zeroTotalMS, zeroEdge, zeroKept, zeroFirstAt, zeroLastAt,
                              (double)atomic_load_explicit(&engine->played, memory_order_relaxed) / kSGSingRate,
                              (double)atomic_load_explicit(&engine->written, memory_order_relaxed) / kSGSingRate]);
        }
        // A flush moves what plays at once; the coverage it had is void then, not behind (it is not a trip).
        unsigned flushes = atomic_load_explicit(&engine->generation, memory_order_acquire);
        if (flushes != seenGeneration) {
            seenGeneration = flushes;
            if (karaOn) SGSingEngineNote(@"stage restarted: a flush cleared what it had covered");
            karaOn = false;
            karaEnd = 0;
        }
        // The vocals fell short for the whole budget: the song plays as it is for a while, then the stage tries again.
        if (atomic_exchange_explicit(&engine->budgetSpent, false, memory_order_acq_rel)) {
            CFAbsoluteTime spentAt = CFAbsoluteTimeGetCurrent();
            spentBackoff = spentAt - lastSpentAt < 120 ? fmin(spentBackoff * 2, 30) : 10;
            lastSpentAt = spentAt;
            cooldownUntil = spentAt + spentBackoff;
            karaOn = false;
            karaEnd = 0;
            SGSingEngineNote([NSString stringWithFormat:@"short of vocals for 8 s: the song plays as it is, the stage tries again in %.0f s", spentBackoff]);
        }
        uint64_t seen = atomic_load_explicit(&engine->karaEpoch, memory_order_acquire);
        if (seen != epoch) {
            epoch = seen;
            if (karaOn) SGSingEngineNote(@"stage restarted: a flush cleared what it had covered");
            karaOn = false;
            karaEnd = 0;
        }
        // Given up, or the app in the background: the stage rests. Churning on there (a lapse and a re-cover every
        // few seconds) kept the model running until iOS killed the app for sustained CPU (the background crashes).
        if (atomic_load_explicit(&engine->gaveUp, memory_order_relaxed) || SGSingKaraokeBackgrounded()) {
            gateRest++;
            usleep(200000);
            continue;
        }
        float balance = loadFloat(&engine->balanceBits);
        id<SGSingLeadBacking> karaoke = fabsf(balance - 0.5f) > 0.001f ? currentKaraoke(engine) : nil;
        uint64_t stride = karaoke ? (uint64_t)[karaoke strideFrames] : 0;
        // The heat holds the stage off from thermal serious until the phone is back to fair; a stage that fell behind what
        // plays waits 20 s before it starts again, so it cannot bounce on and off.
        NSProcessInfoThermalState heat = NSProcessInfo.processInfo.thermalState;
        // Only Critical holds the stage off; it runs again once the phone is back to Serious. At Serious it is paced below.
        if (heat >= NSProcessInfoThermalStateCritical) held = true;
        else if (heat <= NSProcessInfoThermalStateSerious) held = false;
        atomic_store(&engine->karaHeld, held && stride > 0);
        if (held != lastHeldNote) {
            SGSingEngineNote([NSString stringWithFormat:@"stage %s: thermal %s", held ? "held off" : "released", heatName(heat)]);
            lastHeldNote = held;
        }
        if (stride && stride != lastStrideNote) {
            SGSingEngineNote([NSString stringWithFormat:@"stride now %.2f s (thermal %s)", (double)stride / kSGSingRate, heatName(heat)]);
            lastStrideNote = stride;
        }
        // With the whole song going to the large model the vocal worker only republishes how far the sound was pulled, and as
        // a thread of its own it is the first thing iOS slows once the screen is locked: its copy of `vocalEnd` then froze while
        // the song played on, and this thread read "behind" for good. It publishes the same value itself.
        if (stride && balance > 0.501f) {
            uint64_t pulled = atomic_load(&engine->written);
            os_unfair_lock_lock(&engine->readyLock);
            if (atomic_load(&engine->karaEpoch) == epoch) {
                if (pulled > atomic_load_explicit(&engine->vocalEnd, memory_order_acquire)) atomic_store_explicit(&engine->vocalEnd, pulled, memory_order_release);
                publishReady(engine);
            }
            os_unfair_lock_unlock(&engine->readyLock);
        }
        uint64_t end = atomic_load_explicit(&engine->vocalEnd, memory_order_acquire);
        uint64_t played = atomic_load_explicit(&engine->played, memory_order_relaxed);
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        // Behind: what the stage covers is about to be what plays, so the vocals would run out. Being behind the vocals
        // is not that: they run up to the lead ahead of what plays.
        bool behind = karaOn && karaEnd < played + kSGSingRate / 2;
        if (behind) {
            if (stride && end >= played + 2 * stride) {
                // The separated sound is still seconds ahead: coverage only lapsed (this thread can be descheduled for
                // seconds at a time), so it covers again at once instead of backing off. The reset below reopens coverage
                // just past what plays - locally only: the old cover is already behind the playhead, so turning the stage
                // off and on here only churned (and in the background it churned every few seconds).
                NSString *lapseNote = [NSString stringWithFormat:@"stage lapsed: covered %.2f s past what plays, separated vocals end %.2f s past, covering again at once",
                                  ((double)karaEnd - (double)played) / kSGSingRate, ((double)end - (double)played) / kSGSingRate];
                SGSingEngineNote(lapseNote);
                // A trail that survives a crash: the next launch reports where the stage was.
                [NSUserDefaults.standardUserDefaults setObject:lapseNote forKey:@"SGSingLastLapse"];
                lapseStreak = now - lastLapseAt < 30 ? lapseStreak + 1 : 1;
                lastLapseAt = now;
                if (lapseStreak >= 4) {
                    // It cannot hold coverage in these conditions: re-covering every few seconds ran the model back to
                    // back until iOS killed the app for sustained CPU. Back off instead; coverage tries again after.
                    lapseStreak = 0;
                    backoff = fmin(backoff * 2, 20);
                    cooldownUntil = now + backoff;
                    SGSingEngineNote([NSString stringWithFormat:@"stage cannot keep coverage here, off %.0f s to spare the CPU", backoff]);
                }
                karaOn = false;
                karaEnd = 0;
            } else if (end < played + 2 * (uint64_t)kSGSingRate) {
                // Less than 2 s separated ahead: there is nothing to be behind on. The stage waits for the lead to fill (below), no trip, no backoff.
                karaOn = false;
                karaEnd = 0;
            } else {
                bool again = now - lastBehind < 60;
                backoff = again ? fmin(backoff * 2, 20) : 3;
                tripCount = again ? tripCount + 1 : 1;
                atomic_fetch_add(&engine->karaTrips, 1);
                lastBehind = now;
                cooldownUntil = now + backoff;
                NSString *tripNote = [NSString stringWithFormat:@"stage fell behind: covered %.2f s past what plays (limit 0.50 s), separated vocals end %.2f s past, %llu chunks run, off %.0f s (trip %d within a minute)",
                                  ((double)karaEnd - (double)played) / kSGSingRate, ((double)end - (double)played) / kSGSingRate, atomic_load(&engine->karaChunks), backoff, tripCount];
                SGSingEngineNote(tripNote);
                [NSUserDefaults.standardUserDefaults setObject:tripNote forKey:@"SGSingLastLapse"];
            }
        }
        bool active = stride && !held && now >= cooldownUntil && !SGSingKaraokeBackgrounded();
        bool offMiddle = fabsf(balance - 0.5f) > 0.001f;
        int reason = !stride ? (offMiddle && !karaoke ? 5 : 1) : held ? 2 : now < cooldownUntil ? 3 : SGSingKaraokeBackgrounded() ? 4 : 0;
        if (reason != lastReason) {
            static const char *const names[] = {"stage active", "stage off: the slider is at the middle", "stage off: held by the heat",
                                                "stage off: backing off after falling behind", "stage off: the app is in the background"};
            if (reason == 5) SGSingEngineNote([NSString stringWithFormat:@"stage off: the slider is off the middle but the lead/backing model is not loaded (status: %@)", SGSingKaraokeStatusText()]);
            else SGSingEngineNote([NSString stringWithFormat:@"%s", names[reason]]);
            lastReason = reason;
        }
        atomic_store(&engine->karaOffSeconds, cooldownUntil > now ? (uint64_t)(cooldownUntil - now) + 1 : 0);
        // Heartbeat: while the stage should be covering, a chunk is due every couple of seconds. A longer silence
        // says which condition starved it (the wait note alone never fired when the loop stalled for half a minute).
        if (stride && !held && !atomic_load_explicit(&engine->gaveUp, memory_order_relaxed) && now >= cooldownUntil
            && now - lastChunkAt > 3 && now - lastBeatNote > 3 && beatsInHole < 20) {
            lastBeatNote = now;
            beatsInHole++;
            int64_t capNow = (int64_t)atomic_load_explicit(&engine->leadCap, memory_order_relaxed);
            uint64_t hbChunk = (uint64_t)[karaoke chunkFrames];
            SGSingEngineNote([NSString stringWithFormat:@"stage heartbeat: no chunk for %.0f s: covered %.2f s past what plays, separated vocals end %.2f s past, pulled %.2f s ahead, in the background %d, stage on %d, next chunk needs the sound to reach %.2f s past, chunk %.2f s, lead cap %.1f s, flush pending %d",
                              now - lastChunkAt, ((double)karaEnd - (double)played) / kSGSingRate, ((double)end - (double)played) / kSGSingRate,
                              (double)(atomic_load_explicit(&engine->written, memory_order_relaxed) - played) / kSGSingRate, SGSingKaraokeBackgrounded() ? 1 : 0,
                              karaOn ? 1 : 0, ((double)(karaOn ? karaEnd + stride : MAX(hbChunk, played)) - (double)played) / kSGSingRate,
                              (double)hbChunk / kSGSingRate, capNow < 0 || capNow > (int64_t)kRing ? -1.0 : (double)capNow / kSGSingRate,
                              atomic_load_explicit(&engine->flushAsked, memory_order_relaxed) ? 1 : 0]);
        }
        // Off, held, in the background or behind: the stage goes off and the vocals play as they are until a chunk covers
        // the newest of them.
        // Backing only with the switch on: the model takes the whole song, not the vocals stem, and what it calls the lead is
        // taken out of the song as the vocals (the voice model rests). A change of mode starts the coverage over.
        bool mix = active && balance > 0.501f && YES /* this build: the karaoke model always takes the whole song */;
        atomic_store(&engine->karaMixOn, mix);
        if (karaOn && (!active || behind || mix != lastMix)) {
            os_unfair_lock_lock(&engine->readyLock);
            if (atomic_load(&engine->karaEpoch) == epoch) {
                atomic_store(&engine->karaOnShared, false);
                atomic_store_explicit(&engine->karaBase, UINT64_MAX, memory_order_release);
                publishReady(engine);
            }
            os_unfair_lock_unlock(&engine->readyLock);
            karaOn = false;
            karaEnd = 0;
        }
        lastMix = mix;
        uint64_t chunkN = active ? (uint64_t)[karaoke chunkFrames] : 0;
        // The next chunk reaches a stride past the last one; after a reset it reaches as far as the separated vocals do
        // (the lead held is capped, so it can sit a little short of that). Covering the far edge in one chunk puts
        // coverage safely ahead at once; covering just past the playhead first never rode ahead (it lapsed again before
        // the catch-up chunks could). A lapsed stage restarts at once: waiting out backoffs while the sound was there
        // left the song untouched for seconds at a time.
        uint64_t wantEnd = karaOn ? MIN(end, karaEnd + stride) : end;
        section = 1;
        if (!active || end < chunkN || (!karaOn && end < played + 2 * (uint64_t)kSGSingRate) || (karaOn && wantEnd < karaEnd + stride)) {
            if (active && karaOn) {
                if (!waitSince) waitSince = now;
                if (now - waitSince > 2 && now - lastWaitNote > 5) {
                    lastWaitNote = now;
                    SGSingEngineNote([NSString stringWithFormat:@"stage waiting %.0f s for sound: separated vocals end %.2f s past what plays, coverage ends %.2f s past, a chunk needs at least %.2f s past",
                                      now - waitSince, ((double)end - (double)played) / kSGSingRate, ((double)karaEnd - (double)played) / kSGSingRate,
                                      ((double)karaEnd + (double)stride - (double)played) / kSGSingRate]);
                }
            }
            if (active) gateSound++; else gateOff++;
            usleep(active ? 20000 : 50000);
            continue;
        }
        // Hot (Serious): the chunks keep a gap of at least 0.3 s between them, so a catch-up after a hole cannot run the model back to back.
        if (heat >= NSProcessInfoThermalStateSerious && now - lastChunkAt < 0.3) {
            gateHeat++;
            usleep(20000);
            continue;
        }
        // A first chunk right after the rings start over would reach only the few frames the lead holds, behind what plays by the
        // time it is done: it covers nothing and the stage lapses. It waits for the lead to hold 3 s (at most 4 s of waiting).
        if (!karaOn && end < played + 3 * kSGSingRate) {
            if (!firstWaitSince) firstWaitSince = now;
            if (now - firstWaitSince < 4) {
                gateFirst++;
                usleep(20000);
                continue;
            }
        }
        firstWaitSince = 0;
        waitSince = 0;
        section = 2;
        CFAbsoluteTime gatedAt = CFAbsoluteTimeGetCurrent();
        bool runStart = !karaOn;
        if (runStart) {
            restartAt = gatedAt;
        }
        uint64_t chunkEnd = wantEnd;
        uint64_t chunkStart = chunkEnd - chunkN;
        uint64_t base = atomic_load_explicit(&engine->base, memory_order_acquire);
        for (int c = 0; c < 2; c++) {
            const float *ring = mix ? (c ? engine->right : engine->left) : (c ? engine->vocalsRight : engine->vocalsLeft);
            uint64_t index = chunkStart % kRing, run = MIN(chunkN, kRing - index);
            memcpy(engine->karaIn[c], ring + index, run * sizeof(float));
            memcpy(engine->karaIn[c] + run, ring, (chunkN - run) * sizeof(float));
        }
        // After a flush the song before `base` is gone: the chunk starts with silence there.
        if (chunkStart < base) {
            for (int c = 0; c < 2; c++) memset(engine->karaIn[c], 0, (size_t)MIN(chunkN, base - chunkStart) * sizeof(float));
        }
        NSError *karaError;
        CFAbsoluteTime chunkStarted = CFAbsoluteTimeGetCurrent();
        section = 3;
        atomic_store(&sg_inflightChunk, atomic_load(&engine->karaChunks));
        atomic_store(&sg_inflightBackground, SGSingKaraokeBackgrounded());
        atomic_store(&sg_inflightSinceMS, (uint64_t)(chunkStarted * 1000.0));
        // A quiet chunk has nothing to split: the vocals are the stem, so what is left is silence in both.
        double energy = 0;
        for (int c = 0; c < 2; c++) {
            for (uint64_t i = 0; i < chunkN; i++) energy += (double)engine->karaIn[c][i] * engine->karaIn[c][i];
        }
        BOOL split = YES;
        if (!mix && sqrt(energy / (2.0 * (double)chunkN)) < kQuietChunk) {
            for (int c = 0; c < 2; c++) {
                memset(engine->karaLead[c], 0, chunkN * sizeof(float));
                memset(engine->karaBack[c], 0, chunkN * sizeof(float));
            }
            atomic_fetch_add(&engine->karaSkipped, 1);
        } else {
            split = [karaoke separateLeft:engine->karaIn[0] right:engine->karaIn[1]
                                 leadLeft:engine->karaLead[0] leadRight:engine->karaLead[1]
                              backingLeft:engine->karaBack[0] backingRight:engine->karaBack[1] error:&karaError];
        }
        double chunkMS = (CFAbsoluteTimeGetCurrent() - chunkStarted) * 1000;
        section = 4;
        CFAbsoluteTime modelDoneAt = CFAbsoluteTimeGetCurrent();
        if (chunkMS > 1500) {
            // A chunk this slow fell off the Neural Engine onto the CPU. One of them with 3 s or more already covered
            // ahead is a blip (a foreground change did it): the stage goes on. Two in a row, or less than 3 s covered,
            // is sustained CPU: back off before it gets the app killed (the background crashes), and try again when
            // the device has had room to cool.
            slowRun++;
            double coveredAhead = ((double)chunkEnd - (double)atomic_load_explicit(&engine->played, memory_order_relaxed)) / kSGSingRate;
            if (slowRun >= 2 || coveredAhead < 3.0) {
                backoff = fmin(backoff * 2, 30);
                cooldownUntil = CFAbsoluteTimeGetCurrent() + backoff;
                NSString *slowNote = [NSString stringWithFormat:@"a chunk took %.0f ms (the CPU, not the Neural Engine), %.1f s covered ahead, %u slow in a row, off %.0f s to spare the CPU", chunkMS, coveredAhead, slowRun, backoff];
                SGSingEngineNote(slowNote);
                [NSUserDefaults.standardUserDefaults setObject:slowNote forKey:@"SGSingLastLapse"];
            } else {
                SGSingEngineNote([NSString stringWithFormat:@"a chunk took %.0f ms (the CPU, not the Neural Engine), %.1f s covered ahead, one slow chunk: the stage stays on", chunkMS, coveredAhead]);
            }
        } else {
            slowRun = 0;
        }
        atomic_store(&sg_inflightSinceMS, 0);
        if (!split) {   // no second try: the chunk passes as all lead and no backing
            atomic_fetch_add(&engine->karaFailures, 1);
            setKaraokeError(engine, karaError.localizedDescription ?: @"The lead/backing model failed");
            SGLog(@"sing: a karaoke chunk failed (%@), so it passes as all lead", karaError.localizedDescription);
            // On the whole song the lead is nothing taken out; on the vocals it is all of them.
            for (int c = 0; c < 2; c++) {
                if (mix) memset(engine->karaLead[c], 0, chunkN * sizeof(float));
                else memcpy(engine->karaLead[c], engine->karaIn[c], chunkN * sizeof(float));
                memset(engine->karaBack[c], 0, chunkN * sizeof(float));
            }
        } else {
            setKaraokeError(engine, nil);
            // The rest and the backing of a whole song are in the song itself: only the lead is taken out of it.
            if (mix) {
                for (int c = 0; c < 2; c++) memset(engine->karaBack[c], 0, chunkN * sizeof(float));
            }
        }
        if (atomic_load_explicit(&engine->karaEpoch, memory_order_acquire) != epoch) {   // flushed meanwhile: the chunk is gone
            gateDrop++;
            continue;
        }
        for (int c = 0; c < 2; c++) {
            for (uint64_t i = 0; i < chunkN; i++) {
                if (!isfinite(engine->karaLead[c][i])) engine->karaLead[c][i] = 0;
                if (!isfinite(engine->karaBack[c][i])) engine->karaBack[c][i] = 0;
            }
        }
        uint64_t chunks = atomic_fetch_add(&engine->karaChunks, 1);
        {
            uint64_t playedNow = atomic_load_explicit(&engine->played, memory_order_relaxed);
            double eLead = 0, eBack = 0;
            for (int c = 0; c < 2; c++) {
                for (uint64_t i = 0; i < chunkN; i++) {
                    eLead += (double)engine->karaLead[c][i] * engine->karaLead[c][i];
                    eBack += (double)engine->karaBack[c][i] * engine->karaBack[c][i];
                }
            }
            chunkStat(energy > 0 ? sqrt(eLead / energy) * 100 : 0.0, chunkMS);
            chunkLogAdd([NSString stringWithFormat:@"chunk %llu: %.0f ms, covers to %.2f s past what plays, stride %.2f s, lead %.0f%% and backing %.0f%% of the input, %s, Low Power Mode %s%s | starts %.2f s past, overlap %.2f s, epoch %llu, removal %.2f, lead gain %.2f, back gain %.2f, kara mix %.2f, budget %.1f s, warm %.1f s, mixing %d", chunks + 1, chunkMS,
                         ((double)chunkEnd - (double)playedNow) / kSGSingRate, (double)stride / kSGSingRate,
                         energy > 0 ? sqrt(eLead / energy) * 100 : 0.0, energy > 0 ? sqrt(eBack / energy) * 100 : 0.0,
                         atomic_load(&sg_inflightBackground) ? "began in the background" : "began in the foreground",
                         NSProcessInfo.processInfo.lowPowerModeEnabled ? "on" : "off", split ? "" : ", FAILED",
                         ((double)chunkStart - (double)playedNow) / kSGSingRate,
                         (karaOn && karaEnd > chunkStart ? (double)(karaEnd - chunkStart) : 0.0) / kSGSingRate,
                         (unsigned long long)atomic_load(&engine->karaEpoch),
                         (double)engine->amount, (double)engine->leadGain, (double)engine->backGain, (double)engine->karaMix,
                         (double)atomic_load(&engine->spent) / kSGSingRate, (double)engine->warm / kSGSingRate,
                         atomic_load(&engine->mixing) ? 1 : 0]);
        }
        double karaMS = [karaoke stats].averageMS;
        uint64_t karaAverage = atomic_load(&engine->karaAverageMicroseconds);
        karaAverage = chunks ? (uint64_t)(karaAverage * 0.8 + karaMS * 1000 * 0.2) : (uint64_t)(karaMS * 1000);
        atomic_store(&engine->karaAverageMicroseconds, karaAverage);
        uint64_t overlap = karaOn && karaEnd > chunkStart ? karaEnd - chunkStart : 0;
        uint64_t shift = overlap ? chunkN - overlap : 0;
        // Quietest wins: where two chunks overlap, each 100 ms block takes the window that put less lead into the song, so a
        // window that lets the lead leak through is overruled by the other. The pick glides between blocks over 50 ms (build
        // 78; it was 10 ms blocks and a 5 ms glide, which switched between two estimates of the voice fast enough to click).
        // The inline karaoke path has always done this; the threaded path blended evenly and the lead leaked, most audible on a
        // lone voice.
        float quietA = -1, quietTarget = 1, seamWorst = 1;
        bool levelRestart = !karaOn;   // the graph's levels restart once for a chunk that starts a run, not at every sample of it
        int seamBad = 0, seamBlocks = 0;
        const uint64_t kQuietBlock = 4410;
        for (uint64_t i = 0; i < chunkN; i++) {
            uint64_t position = chunkStart + i, index = position % kRing;
            // Where the new chunk and the one before overlap, each counts by how far from its own edges the sound is.
            float a = 1;
            if (overlap && position < karaEnd) {
                float wNew = sinf((float)M_PI * ((float)i + 0.5f) / (float)chunkN);
                float wOld = sinf((float)M_PI * ((float)(i + shift) + 0.5f) / (float)chunkN);
                wNew *= wNew;
                wOld *= wOld;
                a = wNew / (wNew + wOld + 1e-9f);
                if (i % kQuietBlock == 0 || quietA < 0) {
                    double eNew = 0, eOld = 0;
                    for (uint64_t k = i; k < MIN(chunkN, i + kQuietBlock) && chunkStart + k < karaEnd; k++) {
                        uint64_t ringIndex = (chunkStart + k) % kRing;
                        eNew += (double)engine->karaLead[0][k] * engine->karaLead[0][k] + (double)engine->karaLead[1][k] * engine->karaLead[1][k];
                        eOld += (double)engine->leadLeft[ringIndex] * engine->leadLeft[ringIndex] + (double)engine->leadRight[ringIndex] * engine->leadRight[ringIndex];
                    }
                    float ratio = (float)(eNew / (eOld + 1e-9));   // energy ratio, 1 = the same
                    // Backing only: the lead is what the render takes out of the song, so the window that put LESS lead in is the
                    // one that lets it leak. There the louder lead wins; the ratio is turned around so the same pick below serves.
                    float rawRatio = ratio;
                    if (mix) ratio = (float)((eOld + 1e-9) / (eNew + 1e-9));
                    // Only blocks with sound count as seams: where both windows hold next to no lead (an intro, a rest) the
                    // ratio is noise (rms under 0.001, -60 dBFS) and nobody can hear it differ.
                    double span = (double)(MIN(chunkN, i + kQuietBlock) - i);
                    if (eNew + eOld > 4.0 * span * 1e-6) {
                        seamBlocks++;
                        if (rawRatio > 2.0f || rawRatio < 0.5f) seamBad++;
                        if (fabsf(logf(fmaxf(rawRatio, 1e-3f))) > fabsf(logf(fmaxf(seamWorst, 1e-3f)))) seamWorst = rawRatio;
                    }
                    float u = fminf(1, fmaxf(0, (ratio - 0.64f) / 0.9f));
                    quietTarget = u < 0.5f ? 1 + (a - 1) * (u * 2) : a * (1 - (u - 0.5f) * 2);
                    if (quietA < 0) quietA = quietTarget;
                }
                quietA += (quietTarget - quietA) * (1.0f / (float)(kQuietBlock / 2));
                a = quietA;
            }
            engine->leadLeft[index] = engine->leadLeft[index] * (1 - a) + engine->karaLead[0][i] * a;
            engine->leadRight[index] = engine->leadRight[index] * (1 - a) + engine->karaLead[1][i] * a;
            engine->backLeft[index] = engine->backLeft[index] * (1 - a) + engine->karaBack[0][i] * a;
            engine->backRight[index] = engine->backRight[index] * (1 - a) + engine->karaBack[1][i] * a;
            if (mix) {   // the lead is what is taken out of the song: the vocals the render removes
                engine->vocalsLeft[index] = engine->vocalsLeft[index] * (1 - a) + engine->karaLead[0][i] * a;
                engine->vocalsRight[index] = engine->vocalsRight[index] * (1 - a) + engine->karaLead[1][i] * a;
            }
            // The graph's lines on the whole song: the lead's loudness and what is left of the song, per tenth of a second, up to
            // where the next chunk no longer changes them (the voice model measures them otherwise, and it is not in this build).
            uint64_t levelEnd = chunkEnd - (chunkN > stride ? chunkN - stride : 0), levelFirst = (chunkStart + kLevelBlock - 1) / kLevelBlock;
            if (levelRestart || levelNext < levelFirst) {
                levelNext = levelFirst;
                levelRestart = false;
            }
            for (; (levelNext + 1) * kLevelBlock <= levelEnd; levelNext++) {
                double lead = 0, rest = 0;
                for (uint64_t p = levelNext * kLevelBlock; p < (levelNext + 1) * kLevelBlock; p++) {
                    uint64_t index = p % kRing;
                    float v = engine->vocalsLeft[index], w = engine->vocalsRight[index];
                    float x = engine->left[index] - v, y = engine->right[index] - w;
                    lead += v * v + w * w;
                    rest += x * x + y * y;
                }
                __typeof__(engine->levels[0]) *slot = &engine->levels[levelNext % kLevelSlots];
                storeFloat(&slot->vocals, (float)sqrt(lead / (2 * kLevelBlock)));
                storeFloat(&slot->rest, (float)sqrt(rest / (2 * kLevelBlock)));
                atomic_store_explicit(&slot->block, levelNext + 1, memory_order_release);
            }
        }
        if (seamBad > 0) {
            // The overlap with the chunk before disagreed a lot: how many 100 ms blocks with sound, and the worst new-to-old lead energy.
            seamStat(seamBad, seamBlocks);
            chunkLogAdd([NSString stringWithFormat:@"chunk %llu seam: %d of %d blocks differ more than 2x (worst new/old lead energy %.2f), %s wins", chunks + 1, seamBad, seamBlocks, seamWorst, mix ? "the louder lead" : "the quieter lead"]);
        }
        section = 5;
        CFAbsoluteTime blendDoneAt = CFAbsoluteTimeGetCurrent();
        os_unfair_lock_lock(&engine->readyLock);
        section = 6;
        CFAbsoluteTime lockedAt = CFAbsoluteTimeGetCurrent();
        bool current = atomic_load(&engine->karaEpoch) == epoch;
        if (current) {
            if (!karaOn) atomic_store_explicit(&engine->karaBase, chunkStart, memory_order_release);
            atomic_store(&engine->karaEndShared, chunkEnd);
            atomic_store(&engine->karaOnShared, true);
            publishReady(engine);
        }
        os_unfair_lock_unlock(&engine->readyLock);
        if (current) {
            CFAbsoluteTime doneAt = CFAbsoluteTimeGetCurrent();
            double gapMS = (doneAt - lastChunkAt) * 1000;
            if (gapMS > 1500) {
                SGSingEngineNote([NSString stringWithFormat:@"diag chunk %llu: %.0f ms since the last chunk (passes %u: stage off %u, waiting for sound %u, heat %u, first-chunk wait %u, resting %u, dropped chunks %u), prepare %.0f ms, model %.0f ms, blend %.0f ms, lock wait %.0f ms, publish %.0f ms, %.1f s since the run began, covers to %.2f s past, played %.2f s past the run's start of coverage, run start %d",
                                  (unsigned long long)chunks + 1, gapMS, passCount, gateOff, gateSound, gateHeat, gateFirst, gateRest, gateDrop,
                                  (chunkStarted - gatedAt) * 1000, chunkMS, (blendDoneAt - modelDoneAt) * 1000, (lockedAt - blendDoneAt) * 1000, (doneAt - lockedAt) * 1000,
                                  doneAt - restartAt, ((double)chunkEnd - (double)atomic_load_explicit(&engine->played, memory_order_relaxed)) / kSGSingRate,
                                  ((double)atomic_load_explicit(&engine->played, memory_order_relaxed) - (double)chunkStart) / kSGSingRate, runStart ? 1 : 0]);
            }
            gateOff = gateSound = gateHeat = gateFirst = gateRest = gateDrop = passCount = 0;
            karaEnd = chunkEnd;
            karaOn = true;
            lastChunkAt = CFAbsoluteTimeGetCurrent();
            beatsInHole = 0;
            if (karaEnd >= played + 4 * kSGSingRate) lapseStreak = 0;   // coverage is holding again
        }
    }
    return NULL;
}

static void *work(void *argument) {
    SGSingEngine *engine = argument;
    pthread_setname_np("spotifyglass.sing");
    // The vocal separation is what keeps the sound playing ahead of the lead/backing stage: at the default QoS iOS starves it
    // first once the app is not on screen, so it runs at the render thread's class, with an activity held while it lives.
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    id<NSObject> activity = [NSProcessInfo.processInfo beginActivityWithOptions:(NSActivityUserInitiated | NSActivityLatencyCritical)
                                                                         reason:@"Sing separates the song as it plays"];
    unsigned generation = UINT_MAX, still = 0;
    uint64_t start = 0, previousEnd = 0, lastWritten = 0, base = 0;
    bool karaOn = false;
    uint64_t karaEnd = 0;
    while (atomic_load(&engine->alive)) {
        unsigned now = atomic_load(&engine->generation);
        if (now != generation) {
            generation = now;
            start = previousEnd = base = atomic_load(&engine->base);
            engine->nextLevel = (start + kLevelBlock - 1) / kLevelBlock;
            karaOn = false;
            karaEnd = 0;
            resetShared(engine, start);
        }
        SGSingSeparator *separator = currentSeparator(engine);
        uint64_t written = atomic_load_explicit(&engine->written, memory_order_acquire);
        uint64_t played = atomic_load_explicit(&engine->played, memory_order_relaxed);
        if (!separator || !atomic_load(&engine->on) || atomic_load(&engine->paused)) {
            dispatch_semaphore_wait(engine->wake, DISPATCH_TIME_FOREVER);
            continue;
        }
        uint64_t W = (uint64_t)[separator windowFrames], H = (uint64_t)[separator hopFrames];
        // Backing only with the large model and the switch on: the voice model rests, and the large model runs on the whole song
        // (karaWork), so what is separated reaches as far as what was pulled.
        {
            float side = loadFloat(&engine->balanceBits);
            id<SGSingLeadBacking> wanted = side > 0.501f ? currentKaraoke(engine) : nil;
            uint64_t wantedStride = wanted ? (uint64_t)[wanted strideFrames] : 0;
            // One-pass: the karaoke model takes the whole song and the voice model rests, even while the karaoke
            // model is not loaded this moment - running the voice model at full speed then got the app CPU-killed.
            if ((wantedStride && YES /* this build: the karaoke model always takes the whole song */) || side > 0.501f) {
                // Spotify hands the song over in bursts of up to about 10 s: the lead must outlast a burst or every
                // burst leaves the stage behind (a lapse and a dropout). 8 s of spare on top of the model's part.
                double extra = (double)(wantedStride + H) / kSGSingRate + atomic_load(&engine->karaAverageMicroseconds) / 1e6 * kLeadPerModelTime + 8.0;
                updateTarget(engine, (double)W, 0, extra);
                atomic_store_explicit(&engine->vocalEnd, written, memory_order_release);
                os_unfair_lock_lock(&engine->readyLock);
                if (atomic_load(&engine->generation) == generation) publishReady(engine);
                os_unfair_lock_unlock(&engine->readyLock);
                usleep(20000);
                continue;
            }
        }
        if (written < start + W) {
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
        // Fallen behind what plays: the next window starts where the sound is, with nothing to crossfade with.
        if (start < played) start = previousEnd = played;
        // Nothing new to separate (the sound stopped being pulled, as in the background): wait, never spin. This line was a
        // loop with no wait in it, a thread at full speed for as long as the sound stood still.
        if (written < start + W) { usleep(kPoll); continue; }
        for (int c = 0; c < 2; c++) {
            const float *ring = c ? engine->right : engine->left;
            uint64_t index = start % kRing, run = MIN(W, kRing - index);
            memcpy(engine->window[c], ring + index, run * sizeof(float));
            memcpy(engine->window[c] + run, ring, (W - run) * sizeof(float));
        }
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        NSError *error;
        BOOL separated;
        @autoreleasepool {
            separated = [separator separateLeft:engine->window[0] right:engine->window[1] vocalsLeft:engine->vocals[0]
                                    vocalsRight:engine->vocals[1] error:&error];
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
        for (int c = 0; c < 2; c++) {
            for (uint64_t i = 0; i < W; i++) {
                if (!isfinite(engine->vocals[c][i])) engine->vocals[c][i] = 0;
            }
        }
        uint64_t windows = atomic_fetch_add(&engine->windows, 1);
        uint64_t average = atomic_load(&engine->averageMicroseconds);
        average = windows ? (uint64_t)(average * 0.8 + took * 1e6 * 0.2) : (uint64_t)(took * 1e6);
        atomic_store(&engine->averageMicroseconds, average);
        if (atomic_load(&engine->generation) != generation) continue;   // flushed meanwhile: the window is gone
        // The rings past `ready` are the worker's: the render thread reads only below it.
        for (uint64_t i = 0; i < W; i++) {
            uint64_t position = start + i, index = position % kRing;
            float a = position < previousEnd ? (float)(position - start) / (float)(previousEnd - start) : 1;
            engine->vocalsLeft[index] = engine->vocalsLeft[index] * (1 - a) + engine->vocals[0][i] * a;
            engine->vocalsRight[index] = engine->vocalsRight[index] * (1 - a) + engine->vocals[1][i] * a;
        }
        atomic_store_explicit(&engine->vocalEnd, start + H, memory_order_release);
        // The second stage: with the balance off the middle and the lead/backing model in, the newest chunk of the vocals rings
        // (all final: the crossfade above just finished them) splits into lead and backing, crossfaded into their rings over
        // the stretch the chunks share. A large model (a stride above zero) has its own thread (karaWork) and the lead covers
        // what it has run on; KARA 2 (stride 0) runs here, at every window.
        float balance = loadFloat(&engine->balanceBits);
        bool engaged = fabsf(balance - 0.5f) > 0.001f;
        id<SGSingLeadBacking> karaoke = engaged ? currentKaraoke(engine) : nil;
        uint64_t end = start + H;
        uint64_t stride = karaoke ? (uint64_t)[karaoke strideFrames] : 0;
        double extraLead = 0;
        if (stride) extraLead = (double)(stride + H) / kSGSingRate + atomic_load(&engine->karaAverageMicroseconds) / 1e6 * kLeadPerModelTime;
        updateTarget(engine, (double)W, average / 1e6, extraLead);
        id<SGSingLeadBacking> inlineKaraoke = stride ? nil : karaoke;
        uint64_t chunkN = inlineKaraoke ? (uint64_t)[inlineKaraoke chunkFrames] : (uint64_t)kSGKaraokeChunkFrames;
        if (inlineKaraoke && end >= chunkN) {
            uint64_t chunkEnd = end;
            uint64_t chunkStart = chunkEnd - chunkN;
            for (int c = 0; c < 2; c++) {
                const float *ring = c ? engine->vocalsRight : engine->vocalsLeft;
                uint64_t index = chunkStart % kRing, run = MIN(chunkN, kRing - index);
                memcpy(engine->karaIn[c], ring + index, run * sizeof(float));
                memcpy(engine->karaIn[c] + run, ring, (chunkN - run) * sizeof(float));
            }
            // After a flush the song before `base` is gone: the chunk starts with silence there, so lead and backing come
            // back with the first window instead of after a chunk's worth of sound.
            if (chunkStart < base) {
                for (int c = 0; c < 2; c++) memset(engine->karaIn[c], 0, (size_t)MIN(chunkN, base - chunkStart) * sizeof(float));
            }
            NSError *karaError;
            BOOL split = [inlineKaraoke separateLeft:engine->karaIn[0] right:engine->karaIn[1]
                                            leadLeft:engine->karaLead[0] leadRight:engine->karaLead[1]
                                         backingLeft:engine->karaBack[0] backingRight:engine->karaBack[1] error:&karaError];
            if (!split) {   // once more, then the chunk passes as all lead and no backing
                usleep(100000);
                split = [inlineKaraoke separateLeft:engine->karaIn[0] right:engine->karaIn[1]
                                           leadLeft:engine->karaLead[0] leadRight:engine->karaLead[1]
                                        backingLeft:engine->karaBack[0] backingRight:engine->karaBack[1] error:&karaError];
            }
            if (!split) {
                atomic_fetch_add(&engine->karaFailures, 1);
                setKaraokeError(engine, karaError.localizedDescription ?: @"The lead/backing model failed");
                SGLog(@"sing: a karaoke chunk failed twice (%@), so it passes as all lead", karaError.localizedDescription);
                memcpy(engine->karaLead[0], engine->karaIn[0], chunkN * sizeof(float));
                memcpy(engine->karaLead[1], engine->karaIn[1], chunkN * sizeof(float));
                memset(engine->karaBack[0], 0, chunkN * sizeof(float));
                memset(engine->karaBack[1], 0, chunkN * sizeof(float));
            } else {
                setKaraokeError(engine, nil);
            }
            if (atomic_load(&engine->generation) != generation) continue;   // flushed meanwhile: the chunk is gone
            // A value the model got wrong is silence, not a click or a channel gone quiet.
            for (int c = 0; c < 2; c++) {
                for (uint64_t i = 0; i < chunkN; i++) {
                    if (!isfinite(engine->karaLead[c][i])) engine->karaLead[c][i] = 0;
                    if (!isfinite(engine->karaBack[c][i])) engine->karaBack[c][i] = 0;
                }
            }
            uint64_t chunks = atomic_fetch_add(&engine->karaChunks, 1);
            double karaMS = [inlineKaraoke stats].averageMS;
            uint64_t karaAverage = atomic_load(&engine->karaAverageMicroseconds);
            karaAverage = chunks ? (uint64_t)(karaAverage * 0.8 + karaMS * 1000 * 0.2) : (uint64_t)(karaMS * 1000);
            atomic_store(&engine->karaAverageMicroseconds, karaAverage);
            // How far the previous chunk sits before this one: its place in the overlap, for the weights below.
            uint64_t shift = karaEnd > chunkStart ? chunkN - (karaEnd - chunkStart) : 0;
            // Quietest wins: where two windows overlap, the one with less lead in each 10 ms block is favoured, so a
            // window that lets the lead leak through is overruled by the other. The pick glides between blocks.
            float quietA = -1, quietTarget = 1;
            const uint64_t kQuietBlock = 441;
            for (uint64_t i = 0; i < chunkN; i++) {
                uint64_t position = chunkStart + i, index = position % kRing;
                float a = 1;
                if (position < karaEnd) {
                    float wNew = sinf((float)M_PI * ((float)i + 0.5f) / (float)chunkN);
                    float wOld = sinf((float)M_PI * ((float)(i + shift) + 0.5f) / (float)chunkN);
                    wNew *= wNew;
                    wOld *= wOld;
                    a = wNew / (wNew + wOld + 1e-9f);
                    if (i % kQuietBlock == 0 || quietA < 0) {
                        double eNew = 0, eOld = 0;
                        for (uint64_t k = i; k < MIN(chunkN, i + kQuietBlock) && chunkStart + k < karaEnd; k++) {
                            uint64_t ringIndex = (chunkStart + k) % kRing;
                            eNew += (double)engine->karaLead[0][k] * engine->karaLead[0][k] + (double)engine->karaLead[1][k] * engine->karaLead[1][k];
                            eOld += (double)engine->leadLeft[ringIndex] * engine->leadLeft[ringIndex] + (double)engine->leadRight[ringIndex] * engine->leadRight[ringIndex];
                        }
                        float ratio = (float)(eNew / (eOld + 1e-9));   // energy ratio, 1 = the same
                        float u = fminf(1, fmaxf(0, (ratio - 0.64f) / 0.9f));
                        quietTarget = u < 0.5f ? 1 + (a - 1) * (u * 2) : a * (1 - (u - 0.5f) * 2);
                        if (quietA < 0) quietA = quietTarget;
                    }
                    quietA += (quietTarget - quietA) * (1.0f / 220.0f);
                    a = quietA;
                }
                engine->leadLeft[index] = engine->leadLeft[index] * (1 - a) + engine->karaLead[0][i] * a;
                engine->leadRight[index] = engine->leadRight[index] * (1 - a) + engine->karaLead[1][i] * a;
                engine->backLeft[index] = engine->backLeft[index] * (1 - a) + engine->karaBack[0][i] * a;
                engine->backRight[index] = engine->backRight[index] * (1 - a) + engine->karaBack[1][i] * a;
            }
            karaEnd = chunkEnd;
            if (!karaOn) {
                karaOn = true;
                atomic_store_explicit(&engine->karaBase, chunkStart, memory_order_release);
            }
        } else if (karaOn && !inlineKaraoke) {
            karaOn = false;
            karaEnd = 0;
            atomic_store_explicit(&engine->karaBase, UINT64_MAX, memory_order_release);
        }
        os_unfair_lock_lock(&engine->readyLock);
        if (atomic_load(&engine->generation) == generation) publishReady(engine);
        os_unfair_lock_unlock(&engine->readyLock);
        measureLevels(engine, start, start + H);
        previousEnd = start + W;
        start += H;
    }
    [NSProcessInfo.processInfo endActivity:activity];
    return NULL;
}

#pragma mark - any thread

SGSingEngine *SGSingEngineCreate(void) {
    SGSingEngine *engine = calloc(1, sizeof *engine);
    if (!engine) return NULL;
    engine->lock = OS_UNFAIR_LOCK_INIT;
    engine->readyLock = OS_UNFAIR_LOCK_INIT;
    engine->wake = dispatch_semaphore_create(0);
    engine->left = calloc(kRing, sizeof(float));
    engine->right = calloc(kRing, sizeof(float));
    engine->vocalsLeft = calloc(kRing, sizeof(float));
    engine->vocalsRight = calloc(kRing, sizeof(float));
    engine->leadLeft = calloc(kRing, sizeof(float));
    engine->leadRight = calloc(kRing, sizeof(float));
    engine->backLeft = calloc(kRing, sizeof(float));
    engine->backRight = calloc(kRing, sizeof(float));
    for (int c = 0; c < 2; c++) {
        engine->window[c] = calloc(kSGSingMaxWindowFrames, sizeof(float));
        engine->vocals[c] = calloc(kSGSingMaxWindowFrames, sizeof(float));
        engine->karaIn[c] = calloc(kSGKaraokeChunkFrames, sizeof(float));
        engine->karaLead[c] = calloc(kSGKaraokeChunkFrames, sizeof(float));
        engine->karaBack[c] = calloc(kSGKaraokeChunkFrames, sizeof(float));
    }
    engine->vocalsGain = engine->otherGain = engine->directGain = engine->width = 1;
    engine->leadGain = engine->backGain = 1;
    storeFloat(&engine->widthBits, 1);
    storeFloat(&engine->levelBits, 1);
    storeFloat(&engine->balanceBits, 0.5f);
    atomic_store(&engine->karaBase, UINT64_MAX);
    storeFloat(&engine->distanceBits, kNearest);
    engine->room = SGDSPReverbCreate(kSGSingRate, kRoomPreset, 0);
    if (engine->room) {
        SGDSPReverbSetSend(engine->room, kRoomPreset);
        engine->send[0] = calloc(kSGDSPEffectMaxFrames, sizeof(float));
        engine->send[1] = calloc(kSGDSPEffectMaxFrames, sizeof(float));
        if (!engine->send[0] || !engine->send[1]) {
            SGDSPReverbFree(engine->room);
            engine->room = NULL;
        }
    }
    updateTarget(engine, kSGSingWindowFrames, 1, 0);
    atomic_store(&engine->leadCap, UINT_MAX);
    atomic_store(&engine->alive, true);
    if (!engine->left || !engine->right || !engine->vocalsLeft || !engine->vocalsRight || !engine->leadLeft || !engine->leadRight
        || !engine->backLeft || !engine->backRight || !engine->window[0] || !engine->window[1]
        || !engine->vocals[0] || !engine->vocals[1] || !engine->karaIn[0] || !engine->karaIn[1]
        || !engine->karaLead[0] || !engine->karaLead[1] || !engine->karaBack[0] || !engine->karaBack[1]
        || pthread_create(&engine->worker, NULL, work, engine) != 0) {
        atomic_store(&engine->alive, false);
        engine->worker = NULL;
        SGSingEngineDestroy(engine);
        return NULL;
    }
    if (pthread_create(&engine->karaWorker, NULL, karaWork, engine) != 0) {
        atomic_store(&engine->alive, false);
        engine->karaWorker = NULL;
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
    if (engine->karaWorker) pthread_join(engine->karaWorker, NULL);
    engine->wake = nil;
    if (engine->separator) CFRelease(engine->separator);
    if (engine->karaoke) CFRelease(engine->karaoke);
    engine->error = nil;
    engine->karaokeError = nil;
    for (int c = 0; c < 2; c++) {
        free(engine->window[c]);
        free(engine->vocals[c]);
        free(engine->karaIn[c]);
        free(engine->karaLead[c]);
        free(engine->karaBack[c]);
    }
    free(engine->left);
    free(engine->right);
    free(engine->vocalsLeft);
    free(engine->vocalsRight);
    free(engine->leadLeft);
    free(engine->leadRight);
    free(engine->backLeft);
    free(engine->backRight);
    SGDSPReverbFree(engine->room);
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

void SGSingEngineSetKaraoke(SGSingEngine *engine, id<SGSingLeadBacking> karaoke) {
    void *retained = karaoke ? (void *)CFBridgingRetain(karaoke) : NULL;
    os_unfair_lock_lock(&engine->lock);
    void *old = engine->karaoke;
    engine->karaoke = retained;
    os_unfair_lock_unlock(&engine->lock);
    atomic_store(&engine->hasKaraoke, retained != NULL);
    if ((old != NULL) != (retained != NULL)) dispatch_semaphore_signal(engine->wake);
    // Released outside the lock; the worker holds its own reference while it runs one.
    if (old) CFRelease(old);
}

void SGSingEngineSetBalance(SGSingEngine *engine, float balance) {
    storeFloat(&engine->balanceBits, isfinite(balance) ? fminf(1, fmaxf(0, balance)) : 0.5f);
}

void SGSingEngineSetOn(SGSingEngine *engine, bool on) {
    bool was = atomic_exchange(&engine->on, on);
    // Switched on again, it tries again with a full budget.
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
    atomic_store(&engine->leadCap, seconds < (double)kRing / kSGSingRate ? (unsigned)fmax(0, seconds * kSGSingRate) : UINT_MAX);
}

void SGSingEngineFlush(SGSingEngine *engine) {
    atomic_store(&engine->freshBudget, true);   // a flush starts the short-of-vocals budget over
    atomic_store_explicit(&engine->flushAskedAt, CFAbsoluteTimeGetCurrent(), memory_order_relaxed);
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
    return written > played ? (double)(written - played) / kSGSingRate : 0;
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
    return ((double)ahead - dropped) / kSGSingRate;
}

SGSingEngineStats SGSingEngineReadStats(SGSingEngine *engine) {
    uint64_t played = atomic_load(&engine->played), ready = atomic_load(&engine->ready);
    return (SGSingEngineStats){
        .lead = SGSingEngineLead(engine),
        .targetLead = atomic_load(&engine->targetLead) / (double)kSGSingRate,
        .ready = ((double)ready - (double)played) / kSGSingRate,
        .averageMS = atomic_load(&engine->averageMicroseconds) / 1000.0,
        .voiceAngle = loadFloat(&engine->voiceAngleBits),
        .windows = atomic_load(&engine->windows),
        .failures = atomic_load(&engine->failures),
        .dryFrames = atomic_load(&engine->dryFrames),
        .dropped = atomic_load(&engine->dropped) / (double)kSGSingRate,
        .aheadStops = atomic_load(&engine->aheadStops),
        .written = atomic_load(&engine->written),
        .played = played,
        .mixing = atomic_load(&engine->mixing),
        .budgetSpent = atomic_load(&engine->spent) / (double)kSGSingRate,
        .budgetHeld = atomic_load(&engine->budgetHeld),
        .karaChunks = atomic_load(&engine->karaChunks),
        .karaFailures = atomic_load(&engine->karaFailures),
        .karaAverageMS = atomic_load(&engine->karaAverageMicroseconds) / 1000.0,
        .karaSkipped = atomic_load(&engine->karaSkipped),
        .karaHeld = atomic_load(&engine->karaHeld),
        .karaOffSeconds = atomic_load(&engine->karaOffSeconds),
        .karaTrips = atomic_load(&engine->karaTrips),
        .karaMixOn = atomic_load(&engine->karaMixOn),
        .karaokeMixing = atomic_load(&engine->karaBase) != UINT64_MAX,
    };
}

NSString *SGSingEngineError(SGSingEngine *engine) {
    os_unfair_lock_lock(&engine->lock);
    NSString *error = engine->error;
    os_unfair_lock_unlock(&engine->lock);
    return error;
}

NSString *SGSingEngineKaraokeError(SGSingEngine *engine) {
    os_unfair_lock_lock(&engine->lock);
    NSString *error = engine->karaokeError;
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
        rest[k] = known ? loadFloat(&slot->rest) : 0;
    }
}



