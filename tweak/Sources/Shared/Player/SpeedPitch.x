// Speed and Pitch (SpeedPitchMenu.x draws them), both done on Spotify's audio, under either look, and the
// record of Spotify's outputs that every processor of its sound follows (SpeedPitch.h).
//
// Spotify's player takes a speed only for podcasts: for songs its restrictions refuse it (device test,
// 2026-09-18: the slider read "Unavailable here"), its own music speed being a per track setting kept on
// playlist items. So speed, like pitch, is done to the sound, by SGTimePitch between Spotify's mixer and
// its speaker unit.
//
// Spotify's audio (AudioUnitDriver2 in the binary) is a chain of units it wires with MakeConnection:
// converter (fed by its decoder through a render callback), EQ, mixer, RemoteIO. Its import of
// AudioUnitSetProperty is rebound (Core/SGRebind.h), and the call connecting a mixer to a RemoteIO unit's
// input is answered by a render callback of this file's instead, which pulls the mixer itself. At normal
// speed and pitch the callback passes the mixer's sound straight through. Otherwise it renders the time and
// pitch unit, which pulls the mixer for rate times the frames it hands back, so Spotify's decoder is drained
// that much faster: the song plays faster or slower, at its own pitch unless Pitch moves it. Switching the
// unit in or out skips or repeats its 93 ms, so it stays in for a moment after both return to normal, and a
// finger dragging across normal does not switch it back and forth.
//
// Spotify keeps a chain per sample rate: a local file at another rate gets a second one, and both can be
// alive and running at once. So every RemoteIO unit has its own record (Output): the mixer and bus feeding
// it, that mixer's largest slice, a sample time of its own, and its two formats. Each unit's callback pulls
// only its own mixer; one pulling another's would drain it twice as fast, and the song would speed up. The
// processors (this file's unit, Sing's stage, the audio effects, Music Haptics) are on one output only, the
// music's: the one Spotify started or connected last, since a new chain is started for the song about to
// play. A unit Spotify never connected (one it feeds with a callback of its own, such as voice search) gets
// them only when no connected one runs. And an output that has had no sound for a second gives them up to
// a connected one that has: a chain left running and fed again without a new start (going back to a
// streamed song after a local file, or the end of a crossfade) is still found. AudioOutputUnitStop and
// AudioComponentInstanceDispose are rebound too: a stopped unit gives the processors up, and a disposed one
// is forgotten, after its render in progress is over, so nothing ever pulls a disposed mixer.
//
// The callback stands in for Spotify's connection only when it can: Spotify's side of the unit float, a
// buffer per channel, 32-bit, one or two channels, and the mixer's output the same rate, layout and
// channels. Otherwise Spotify's own connection is put back and its sound passes untouched (a mixer at
// another rate than the unit would play fast or slow through the callback, where Spotify's own connection
// refuses it). This is checked when Spotify connects, starts and changes a format, and the callback takes
// over again once the formats agree.
//
// Spotify's clock keeps running at its own speed between the player's reports: -[SPTPlayerState position]
// is positionAsOfTimestamp minus timeIntervalSinceNow times [self playbackSpeed] (disassembly,
// 0x1057735ec), so playbackSpeed is hooked to include this speed. From the moment the speed leaves 1x,
// -position counts its own clock: Spotify's position then, plus the song the mixer has handed over since
// (sg_clock). A seek, skip, stop, new track or stall (SGSpeedObserver) hands the clock back to Spotify's, and
// away from 1x takes Spotify's next report as the new start.
//
// Trim silence (TrimSilence.x) sits right after the mixer, before Sing's stage: SGTrimSilence.m pulls ahead in a pause
// of an episode and leaves part of it out. The own clock counts then too, at 1x as well, as Spotify's cannot know of
// what was left out.
//
// When the music's output was never connected, pitch falls back to the way it first shipped: a render notify
// on the RemoteIO unit runs each finished buffer through a unit working in place; speed is then unavailable.
// Those buffers are in the unit's output format, the hardware's, not the one Spotify hands the unit
// (harness/audio-effects/sim), so the fallback's unit is made for that one.
//
// Explicit speed and pitch choices survive relaunch unless disabled.
//
// The music's render notify also scales each finished buffer by the gain SGPlayerSetGain asks for (the sleep
// timer's fade), in the chain or not.
//
// Threading: the render callbacks and the notify run on each unit's render thread and touch only atomics,
// their own output's record and the units. Spotify connects, starts, stops and disposes on its audio thread;
// the record changes under sg_outputsLock, there and on sg_outputsQueue (format changes, the silence check).
// A change waits for a render in progress to end; a render never waits. Everything else is main thread.
#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <pthread.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Core/SGRebind.h"
#import "Headers/SPTPlayer.h"
#import "NowPlayingExtras.h"
#import "PlayerState.h"
#import "PlayerVoice.h"
#import "SpeedPitch.h"
#import "SGMixerLimit.h"
#import "SGTimePitch.h"
#import "SGTrimSilence.h"
#import "Shared/Lossless/SGAnchor.h"

// The unit stays in this long after speed and pitch both came back to normal.
static const double kOffAfter = 1.5;
// An output silent this long gives the processors up to a connected one that is not; one started or connected
// this recently counts as having sound.
static const double kSilentFor = 1;
// How often the outputs are checked for that while two or more run.
static const double kCheckEvery = 0.5;

enum { kMaxOutputs = 8, kMaxWatchers = 4 };

#pragma mark - shared between the threads

static float sg_speed = 1, sg_semitones;     // main thread
static BOOL sg_speedWaits;                   // for a connected mixer, to play at wantedSpeed()
// The speed and pitch of every song without its own (SpeedPitch.h), and what they were as the song playing began.
static float sg_generalSpeed = 1, sg_generalSemitones, sg_speedBefore = 1, sg_semitonesBefore;
static BOOL sg_generalHeard;                 // a song played at them since the launch, or they were chosen since
static NSString *sg_song, *sg_nextSong;      // the track heard, and the last one reported, which Sing may still hold back
static BOOL sg_held;                         // SGPlayerHoldSpeed
static const NSUInteger kKeptSongs = 300;
static NSString *const kSavedSpeed = @"spotifyglass.speed.savedRate";
static NSString *const kSavedPitch = @"spotifyglass.speed.savedPitch";

static float within(id value, float fallback, float low, float high) {
    if (![value isKindOfClass:NSNumber.class]) return fallback;
    float number = [value floatValue];
    return isfinite(number) ? MAX(low, MIN(high, number)) : fallback;
}

static float savedValue(NSString *key, float fallback, float low, float high) {
    return within([NSUserDefaults.standardUserDefaults objectForKey:key], fallback, low, high);
}

static void saveValue(NSString *key, float value) {
    if (!SGEnabled(SGKeyRememberSpeedPitch) || !isfinite(value)) return;
    SGPrefsWriteUnmemoized(^{
        [NSUserDefaults.standardUserDefaults setFloat:value forKey:key];
    });
}
static atomic_uint sg_speedBits;             // sg_speed for SPTPlayerState, read on any thread

typedef struct {
    atomic_uint_fast64_t rateBits;
    atomic_uint flags, channels, bytes;
} Format;

// A RemoteIO unit of Spotify's. A slot whose unit is NULL is free; slots are used again, never freed, since a
// render thread may hold one.
typedef struct {
    _Atomic(AudioUnit) unit;
    // What Spotify connected to it, NULL when nothing is; `taken` while this file's callback stands in for that
    // connection, pulling it in chunks no larger than its own largest slice.
    _Atomic(AudioUnit) source;
    UInt32 sourceBus;
    atomic_bool taken;
    atomic_uint chunk;
    #if SG_DRIVER
    SGAnchorRing anchor;
    #endif
    Float64 sourceTime;                      // its render thread only
    // Spotify's side (input scope, element 0), which the callback fills, and the hardware's (output scope),
    // which render notifies get.
    Format client, hardware;
    atomic_bool running, busy;
    atomic_uint_fast64_t loudAt;             // host time of its last rendered buffer with sound
    // Under sg_outputsLock: when Spotify last started or connected it, as an order and as a host time,
    // and whether its notify and listener are on.
    uint64_t order, eventAt;
    BOOL listened;
} Output;

static Output sg_outputs[kMaxOutputs];
static _Atomic(Output *) sg_music;           // the output carrying the processors
static pthread_mutex_t sg_outputsLock = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;
static dispatch_queue_t sg_outputsQueue;
static SGPlayerOutputWatcher sg_watchers[kMaxWatchers];
static BOOL sg_reachable;                    // Spotify's AudioOutputUnitStart could be rebound or hooked

// The unit in use and whether the render thread runs it: in the music's chain (pull), else in place (pitch only).
static _Atomic(SGTimePitch *) sg_pull, sg_inPlace;
static atomic_bool sg_engaged;
static pthread_mutex_t sg_buildLock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic(SGPlayerStage) sg_stage;
// The music's silence trimmer, NULL until Trim silence first runs, and whether it is asked for.
static _Atomic(SGTrimSilence *) sg_trim;
static atomic_bool sg_trims;
static _Atomic(SGPlayerSourceSelector) sg_sourceSelector;
static atomic_uint_fast64_t sg_sourceEpoch = 1;

uint64_t SGPlayerSourceEpoch(void) { return atomic_load(&sg_sourceEpoch); }
void SGPlayerInvalidateSource(void) { atomic_fetch_add(&sg_sourceEpoch, 1); }
void SGPlayerSetSourceSelector(SGPlayerSourceSelector selector) {
    SGPlayerInvalidateSource();
    atomic_store(&sg_sourceSelector, selector);
}

static double sg_secondsPerTick;
static OSStatus (*sg_setProperty)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32);

static Output *music(void) {
    return atomic_load(&sg_music);
}

// Microseconds of song the music's mixer has handed over with sound, the own clock's (sg_clock).
static _Atomic uint64_t sg_playedMicros;

// When it last did, and whether the music plays elsewhere (playsElsewhere below) as far as anyone looked.
static _Atomic CFAbsoluteTime sg_playedAt;
static atomic_bool sg_elsewhere;

static double playedSeconds(void) {
    return atomic_load_explicit(&sg_playedMicros, memory_order_relaxed) / 1e6;
}

// The same less what the trimmer holds, so what it left out counts as played.
static double heardSeconds(void) {
    SGTrimSilence *trim = atomic_load(&sg_trim);
    return playedSeconds() - (trim ? SGTrimSilenceHeld(trim) : 0);
}

// Whether the music's output is fed through this file's callback.
static BOOL tapped(void) {
    Output *output = music();
    return output && atomic_load(&output->taken);
}

static double rateOf(Format *format) {
    uint64_t bits = atomic_load_explicit(&format->rateBits, memory_order_relaxed);
    double rate;
    memcpy(&rate, &bits, sizeof rate);
    return rate;
}

static float loadFloat(atomic_uint *slot) {
    uint32_t bits = atomic_load(slot);
    float value;
    memcpy(&value, &bits, sizeof value);
    return value;
}

static void storeFloat(atomic_uint *slot, float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof bits);
    atomic_store(slot, bits);
}

static double seconds(uint64_t ticks) {
    return ticks * sg_secondsPerTick;
}

#pragma mark - the render thread: the chain

static void silence(AudioBufferList *data) {
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) if (data->mBuffers[b].mData) memset(data->mBuffers[b].mData, 0, data->mBuffers[b].mDataByteSize);
}

#if SG_DRIVER
// Runs of silence from the music's mixer (speed-rebuffer test): written on the render thread only, read by
// SGSpeedProbeSilence on main. A run is reported once it ends.
static _Atomic uint64_t sg_runStart, sg_runFrames, sg_lastRunHost, sg_lastRunFrames, sg_runs;
static _Atomic uint64_t sg_runRateBits;

static void noteSilence(bool silent, UInt32 frames, double rate, uint64_t host) {
    uint64_t start = atomic_load_explicit(&sg_runStart, memory_order_relaxed);
    if (silent) {
        if (!start) atomic_store_explicit(&sg_runStart, host, memory_order_relaxed);
        atomic_fetch_add_explicit(&sg_runFrames, frames, memory_order_relaxed);
    } else if (start) {
        uint64_t bits;
        memcpy(&bits, &rate, sizeof bits);
        atomic_store_explicit(&sg_runRateBits, bits, memory_order_relaxed);
        atomic_store_explicit(&sg_lastRunHost, start, memory_order_relaxed);
        atomic_store_explicit(&sg_lastRunFrames, atomic_load_explicit(&sg_runFrames, memory_order_relaxed), memory_order_relaxed);
        atomic_fetch_add_explicit(&sg_runs, 1, memory_order_release);
        atomic_store_explicit(&sg_runStart, 0, memory_order_relaxed);
        atomic_store_explicit(&sg_runFrames, 0, memory_order_relaxed);
    }
}

uint64_t SGSpeedProbeSilence(uint64_t *host, double *ms, bool *silentNow) {
    uint64_t runs = atomic_load_explicit(&sg_runs, memory_order_acquire);
    uint64_t bits = atomic_load_explicit(&sg_runRateBits, memory_order_relaxed);
    double rate;
    memcpy(&rate, &bits, sizeof rate);
    *host = atomic_load_explicit(&sg_lastRunHost, memory_order_relaxed);
    *ms = rate > 0 ? atomic_load_explicit(&sg_lastRunFrames, memory_order_relaxed) * 1000.0 / rate : 0;
    *silentNow = atomic_load_explicit(&sg_runStart, memory_order_relaxed) != 0;
    return runs;
}
#endif

// The output's mixer's next `frames` frames into `data`, in chunks of at most its largest slice, each with a
// sample time of the output's own, so Spotify's units never see a time twice (an AU renders a time it has
// seen from cache). With `sounding`, it stops at the first chunk marked silent (SGPlayerPull).
static OSStatus pullSource(Output *output, AudioUnit source, const AudioTimeStamp *outputTime, UInt32 frames, AudioBufferList *data, UInt32 *sounding) {
    enum { kMaxBuffers = 8 };
    UInt32 chunk = atomic_load_explicit(&output->chunk, memory_order_relaxed);
    if (data->mNumberBuffers > kMaxBuffers) chunk = frames;
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) if (!data->mBuffers[b].mData) chunk = frames;
    UInt32 bytesPerFrame[kMaxBuffers];
    for (UInt32 b = 0; b < data->mNumberBuffers && b < kMaxBuffers; b++) bytesPerFrame[b] = data->mBuffers[b].mDataByteSize / frames;
    if (sounding) *sounding = frames;

    for (UInt32 done = 0; done < frames;) {
        UInt32 count = MIN(chunk, frames - done);
        struct { AudioBufferList list; AudioBuffer more[kMaxBuffers - 1]; } part;
        AudioBufferList *target = data;
        if (count != frames) {
            part.list.mNumberBuffers = data->mNumberBuffers;
            for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
                part.list.mBuffers[b] = (AudioBuffer){data->mBuffers[b].mNumberChannels, count * bytesPerFrame[b],
                                                      (char *)data->mBuffers[b].mData + done * bytesPerFrame[b]};
            }
            target = &part.list;
        }
        AudioTimeStamp time = outputTime ? *outputTime : (AudioTimeStamp){0};
        time.mSampleTime = output->sourceTime;
        time.mFlags |= kAudioTimeStampSampleTimeValid;
        AudioUnitRenderActionFlags flags = 0;
        uint64_t epoch = SGPlayerSourceEpoch();
        double sourceFrame = output->sourceTime;
        #if SG_DRIVER
        uint64_t anchorHost = mach_absolute_time();
        #endif
        OSStatus status = AudioUnitRender(source, &flags, &time, output->sourceBus, count, target);
        output->sourceTime += count;
        // This counter advances through silent/error pulls, whereas the recording may not. Once a
        // native stall occurs, a future playback owner must establish a fresh recording/frame anchor.
        // Conservatively invalidate even natural silence; never resume an external cursor by guessing.
        BOOL observesSource = atomic_load(&sg_sourceSelector) != NULL;
        #if SG_DRIVER
        observesSource = YES;
        #endif
        if ((status != noErr || (flags & kAudioUnitRenderAction_OutputIsSilence))
            && observesSource && output == music()) SGPlayerInvalidateSource();
        #if SG_DRIVER
        if (output == music()) {
            // Silent as flagged, or as heard: every sample of the first channel under -80 dBFS.
            bool quiet = status == noErr && !(flags & kAudioUnitRenderAction_OutputIsSilence) && target->mBuffers[0].mData;
            const float *samples = target->mBuffers[0].mData;
            for (UInt32 i = 0; quiet && i < count; i++) if (fabsf(samples[i]) > 1e-4f) quiet = false;
            noteSilence((flags & kAudioUnitRenderAction_OutputIsSilence) || status != noErr || quiet, count, rateOf(&output->client), anchorHost);
        }
        if (output == music()) {
            double rate = rateOf(&output->client);
            // About ten samples per second at the current speed. Sing's refill may burst.
            double speed = MAX(0.25, loadFloat(&sg_speedBits));
            unsigned every = (unsigned)MAX(1, round(rate * speed / (10.0 * count)));
            SGAnchorRing *ring = &output->anchor;
            if (++ring->pulls >= every || ring->lastEpoch != epoch) {
                SGAnchorSample sample = {sourceFrame, rate, anchorHost, epoch,
                    (uint64_t)(uintptr_t)atomic_load(&output->unit), count, status,
                    (flags & kAudioUnitRenderAction_OutputIsSilence) != 0};
                if (SGAnchorPush(ring, sample)) {
                    ring->pulls = 0;
                    ring->lastEpoch = epoch;
                }
            }
        }
        #endif
        if (status != noErr) return status;
        // Asked to stop at silence: Spotify has none of its sound from here on yet, so the rest is not rendered.
        if ((flags & kAudioUnitRenderAction_OutputIsSilence) && sounding) {
            *sounding = done;
            for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
                UInt32 per = data->mBuffers[b].mDataByteSize / frames;
                if (data->mBuffers[b].mData) memset((char *)data->mBuffers[b].mData + done * per, 0, (frames - done) * per);
            }
            return noErr;
        }
        // A buffer marked silent may still hold what was in it before; nothing after this reads the mark.
        if (flags & kAudioUnitRenderAction_OutputIsSilence) {
            silence(target);
        } else if (output == music()) {
            double rate = rateOf(&output->client);
            if (rate > 0) atomic_fetch_add_explicit(&sg_playedMicros, (uint64_t)llround(count * 1e6 / rate), memory_order_relaxed);
            atomic_store_explicit(&sg_playedAt, CFAbsoluteTimeGetCurrent(), memory_order_relaxed);
            atomic_store_explicit(&sg_elsewhere, false, memory_order_relaxed);
        }
        SGPlayerSourceSelector selector = atomic_load(&sg_sourceSelector);
        if (selector && output == music()) {
            // Keep output ownership based on Spotify's original samples, not the replacement's sound.
            BOOL audible = NO;
            for (UInt32 b = 0; !audible && b < target->mNumberBuffers; ++b) {
                const float *samples = target->mBuffers[b].mData;
                for (UInt32 i = 0; samples && i < target->mBuffers[b].mDataByteSize / sizeof(float); ++i) {
                    if (fabsf(samples[i]) > 1e-4f) { audible = YES; break; }
                }
            }
            if (audible) atomic_store_explicit(&output->loudAt, mach_absolute_time(), memory_order_relaxed);
            if (!(flags & kAudioUnitRenderAction_OutputIsSilence))
                selector(atomic_load(&output->unit), epoch, sourceFrame, rateOf(&output->client), count, target);
        }
        done += count;
    }
    return noErr;
}

void SGPlayerSetStage(SGPlayerStage stage) {
    atomic_store(&sg_stage, stage);
}

typedef struct {
    Output *output;
    AudioUnit source;
    const AudioTimeStamp *time;
} MixerPull;

static OSStatus pullMixer(void *context, UInt32 frames, AudioBufferList *data, UInt32 *sounding) {
    MixerPull *mixer = context;
    return pullSource(mixer->output, mixer->source, mixer->time, frames, data, sounding);
}

// The mixer through the trimmer, while it is on or still holds sound. One made for another rate is passed by until
// SGPlayerSetTrimsSilence makes the next.
static OSStatus pullTrimmed(void *context, UInt32 frames, AudioBufferList *data, UInt32 *sounding) {
    MixerPull *mixer = context;
    SGTrimSilence *trim = atomic_load(&sg_trim);
    if (!trim || !SGTrimSilenceNeeded(trim) || SGTrimSilenceRate(trim) != rateOf(&mixer->output->client)) return pullMixer(context, frames, data, sounding);
    return SGTrimSilencePull(trim, frames, data, sounding, pullMixer, context);
}

// The music's mixer's sound, through the trimmer and the stage when one is set.
static OSStatus pullChain(Output *output, AudioUnit source, const AudioTimeStamp *time, UInt32 frames, AudioBufferList *data) {
    SGPlayerStage stage = atomic_load_explicit(&sg_stage, memory_order_acquire);
    MixerPull mixer = {output, source, time};
    return stage ? stage(frames, data, pullTrimmed, &mixer) : pullTrimmed(&mixer, frames, data, NULL);
}

// Whether the time and pitch unit pulled the mixer during the render under way. The music's render thread only.
static bool sg_unitPulled;

// The time and pitch unit's input. It renders only on the music's output, and a change of music takes the
// unit out first (disengage), so the music here is the output rendering it.
static OSStatus pullForUnit(void *context, UInt32 frames, AudioBufferList *data) {
    sg_unitPulled = true;
    Output *output = music();
    AudioUnit source = output ? atomic_load(&output->source) : NULL;
    if (!source) {
        silence(data);
        return noErr;
    }
    return pullChain(output, source, NULL, frames, data);
}

static BOOL fitsUnit(const AudioBufferList *data, UInt32 frames, SGTimePitch *unit) {
    if (data->mNumberBuffers != SGTimePitchChannels(unit) || frames > kSGTimePitchMaxFrames) return NO;
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
        if (!data->mBuffers[b].mData || data->mBuffers[b].mDataByteSize < frames * sizeof(float)) return NO;
    }
    return YES;
}

// A RemoteIO unit's input, in place of Spotify's connection from its mixer. `refCon` is its Output.
static OSStatus feed(void *refCon, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *timestamp, UInt32 bus,
                     UInt32 frames, AudioBufferList *data) {
    Output *output = refCon;
    atomic_store(&output->busy, true);
    AudioUnit source = atomic_load(&output->source);
    OSStatus status = noErr;
    if (!source) {
        silence(data);
        *flags |= kAudioUnitRenderAction_OutputIsSilence;
    } else if (output != music()) {
        // Another chain plays as Spotify made it.
        status = pullSource(output, source, timestamp, frames, data, NULL);
    } else {
        SGTimePitch *unit = atomic_load(&sg_pull);
        // A unit made for another rate passes the sound as it is, until the main thread makes one for the new rate.
        BOOL tried = atomic_load(&sg_engaged) && unit && fitsUnit(data, frames, unit) && SGTimePitchSampleRate(unit) == rateOf(&output->client);
        sg_unitPulled = false;
        status = tried ? SGTimePitchRender(unit, frames, data) : -1;
        if (status != noErr && tried && sg_unitPulled) {
            // The failed render took the mixer's sound already: a second pull would skip a buffer of the song,
            // so this one is silent instead.
            silence(data);
            *flags |= kAudioUnitRenderAction_OutputIsSilence;
            status = noErr;
        } else if (status != noErr) {
            status = pullChain(output, source, timestamp, frames, data);
        }
    }
    atomic_store(&output->busy, false);
    return status;
}

#pragma mark - the render thread: in place, the fallback

static float sg_scratch[kSGTimePitchMaxChannels][kSGTimePitchMaxFrames];

static inline float readSample(const void *data, UInt32 index, UInt32 bytes, BOOL isFloat, UInt32 fraction) {
    if (bytes == 4) {
        if (isFloat) return ((const float *)data)[index];
        int32_t value = ((const int32_t *)data)[index];
        return fraction ? (float)((double)value / (double)(1u << fraction)) : (float)(value / 2147483648.0);
    }
    return ((const int16_t *)data)[index] / 32768.0f;
}

static inline void writeSample(void *data, UInt32 index, float value, UInt32 bytes, BOOL isFloat, UInt32 fraction) {
    if (bytes == 4 && isFloat) {
        ((float *)data)[index] = value;
        return;
    }
    value = fmaxf(-1, fminf(value, 1));
    if (bytes == 4) {
        double scale = fraction ? (double)(1u << fraction) : 2147483647.0;
        ((int32_t *)data)[index] = (int32_t)(value * scale);
    } else {
        ((int16_t *)data)[index] = (int16_t)(value * 32767);
    }
}

static void shiftInPlace(SGTimePitch *unit, Format *hardware, AudioUnitRenderActionFlags *flags, UInt32 frames, AudioBufferList *data) {
    UInt32 formatFlags = atomic_load_explicit(&hardware->flags, memory_order_relaxed);
    UInt32 bytes = atomic_load_explicit(&hardware->bytes, memory_order_relaxed);
    UInt32 channels = SGTimePitchChannels(unit);
    BOOL isFloat = (formatFlags & kAudioFormatFlagIsFloat) != 0;
    BOOL split = (formatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    UInt32 fraction = (formatFlags & kLinearPCMFormatFlagsSampleFractionMask) >> kLinearPCMFormatFlagsSampleFractionShift;
    if (frames > kSGTimePitchMaxFrames || (bytes != 2 && bytes != 4)) return;
    if (split ? data->mNumberBuffers != channels : data->mNumberBuffers != 1 || data->mBuffers[0].mNumberChannels != channels) return;
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
        if (!data->mBuffers[b].mData || data->mBuffers[b].mDataByteSize < frames * bytes * (split ? 1 : channels)) return;
    }
    // Silence still goes through, so the sound the unit holds plays out rather than coming back later.
    BOOL silent = (*flags & kAudioUnitRenderAction_OutputIsSilence) != 0;

    float *lanes[kSGTimePitchMaxChannels];
    BOOL direct = split && isFloat && bytes == 4 && !silent;
    for (UInt32 c = 0; c < channels; c++) {
        if (direct) {
            lanes[c] = data->mBuffers[c].mData;
            continue;
        }
        lanes[c] = sg_scratch[c];
        const void *source = data->mBuffers[split ? c : 0].mData;
        for (UInt32 i = 0; i < frames; i++) {
            lanes[c][i] = silent ? 0 : readSample(source, split ? i : i * channels + c, bytes, isFloat, fraction);
        }
    }
    if (!SGTimePitchProcess(unit, lanes, frames) || direct) return;
    for (UInt32 c = 0; c < channels; c++) {
        void *target = data->mBuffers[split ? c : 0].mData;
        for (UInt32 i = 0; i < frames; i++) writeSample(target, split ? i : i * channels + c, lanes[c][i], bytes, isFloat, fraction);
    }
    *flags &= ~kAudioUnitRenderAction_OutputIsSilence;
}

// Whether a buffer in `format` holds sound: float over -80 dB, so a mixer's noise floor is not taken for
// music, and in any other format anything but zeros.
static BOOL hasSound(Format *format, AudioUnitRenderActionFlags flags, const AudioBufferList *data) {
    if (flags & kAudioUnitRenderAction_OutputIsSilence) return NO;
    BOOL floats = (atomic_load_explicit(&format->flags, memory_order_relaxed) & kAudioFormatFlagIsFloat)
                  && atomic_load_explicit(&format->bytes, memory_order_relaxed) == 4;
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
        const uint32_t *words = data->mBuffers[b].mData;
        UInt32 count = words ? data->mBuffers[b].mDataByteSize / sizeof *words : 0;
        for (UInt32 i = 0; i < count; i++) {
            if (floats ? fabsf(((const float *)words)[i]) > 1e-4f : words[i] != 0) return YES;
        }
    }
    return NO;
}

#pragma mark - the render thread: the gain

// The gain asked for (main thread writes, render thread reads) and the one the sound is at (the music's render
// thread only). The sound moves toward the one asked for by at most the whole way in kGainSlew seconds, so a
// fade that starts late, a timer canceled halfway or more time added never steps.
static const double kGainSlew = 0.5;
static atomic_uint sg_gainBits;
static float sg_gainNow = 1;
static atomic_bool sg_djTransitionMuted;
static atomic_uint_fast64_t sg_djMuteDeadline;
// Bound the gate on the render thread itself: main can be suspended or stalled
// while a Spotify skip is awaiting an acknowledgement. This uses continuous
// mach time so the deadline also ages through device sleep.
static const double kDJMuteMaxSeconds = 12;
void SGPlayerSetDJTransitionMuted(BOOL muted) {
    if (muted) {
        mach_timebase_info_data_t timebase;
        mach_timebase_info(&timebase);
        uint64_t ticks = (uint64_t)(kDJMuteMaxSeconds * 1e9 * timebase.denom / timebase.numer);
        atomic_store_explicit(&sg_djMuteDeadline, mach_continuous_time() + ticks, memory_order_relaxed);
        atomic_store_explicit(&sg_djTransitionMuted, true, memory_order_release);
    } else {
        atomic_store_explicit(&sg_djTransitionMuted, false, memory_order_release);
    }
}
static BOOL djMuteActive(void) {
    if (!atomic_load_explicit(&sg_djTransitionMuted, memory_order_acquire)) return NO;
    uint64_t deadline = atomic_load_explicit(&sg_djMuteDeadline, memory_order_relaxed);
    if (mach_continuous_time() < deadline) return YES;
    atomic_store_explicit(&sg_djTransitionMuted, false, memory_order_release);
    return NO;
}
BOOL SGPlayerDJTransitionMuted(void) { return djMuteActive(); }
static void muteDJTransition(AudioUnitRenderActionFlags *flags, AudioBufferList *data) {
    if (!djMuteActive()) return;
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
        AudioBuffer *buffer = &data->mBuffers[b];
        if (buffer->mData) memset(buffer->mData, 0, buffer->mDataByteSize);
    }
    *flags |= kAudioUnitRenderAction_OutputIsSilence;
}

// Scales a finished buffer, in the hardware's format, ramping each frame from where the last buffer left off.
// Integers scale as they are, so a fixed point format needs no conversion.
static void applyGain(Format *hardware, AudioUnitRenderActionFlags *flags, UInt32 frames, AudioBufferList *data) {
    float target = loadFloat(&sg_gainBits);
    if (target == 1 && sg_gainNow == 1) return;
    UInt32 bytes = atomic_load_explicit(&hardware->bytes, memory_order_relaxed);
    double rate = rateOf(hardware);
    if ((bytes != 2 && bytes != 4) || rate <= 0) return;
    float from = sg_gainNow, most = (float)(frames / (kGainSlew * rate));
    float to = from + fmaxf(-most, fminf(target - from, most));
    sg_gainNow = to;
    if (*flags & kAudioUnitRenderAction_OutputIsSilence) return;
    BOOL isFloat = (atomic_load_explicit(&hardware->flags, memory_order_relaxed) & kAudioFormatFlagIsFloat) != 0;
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
        AudioBuffer *buffer = &data->mBuffers[b];
        UInt32 channels = MAX(buffer->mNumberChannels, 1u), samples = buffer->mDataByteSize / bytes;
        if (!buffer->mData || samples < frames * channels) continue;
        for (UInt32 i = 0; i < frames * channels; i++) {
            float gain = from + (to - from) * (float)(i / channels) / (float)frames;
            if (bytes == 2) ((int16_t *)buffer->mData)[i] = (int16_t)(((int16_t *)buffer->mData)[i] * gain);
            else if (isFloat) ((float *)buffer->mData)[i] *= gain;
            else ((int32_t *)buffer->mData)[i] = (int32_t)(((int32_t *)buffer->mData)[i] * (double)gain);
        }
    }
}

#pragma mark - the render thread: a voice over the music (SGPlayerSpeak), read by harness/vitrine-dj too

static const float kUnderVoice = 0.22f;          // the music under it, -13 dB
static const double kDuckSlew = 0.35, kVoiceSlew = 0.15, kAloneSlew = 0.05;   // seconds from the whole way up to none
static const double kVoiceWait = 1, kAloneWait = 5;   // the longest wait for a buffer with sound
static const double kAloneAfter = 2;             // the longest the music stays silent after a voice said alone
typedef struct {
    double rate, at;      // samples a second, and the next one to say
    uint64_t asked;
    uint32_t number;
    BOOL alone;
    float level;
    NSUInteger count;
    float samples[];
} Voice;
// The render thread takes the voice out of its place for each buffer. One that is over, or that another took the place of
// meanwhile, goes to sg_voiceDone, where SGPlayerSpeak frees it: at most one between two of its calls.
static _Atomic(Voice *) sg_voice, sg_voiceDone;
static atomic_bool sg_voiceEnding;
static float sg_duckNow = 1;
static double sg_duckSlew = kDuckSlew;           // the last voice's
static uint32_t sg_voiceNumber;                  // main queue
static NSData *sg_spoken;                        // main queue: the last voice asked for, and its rate
static double sg_spokenRate;
static atomic_uint_fast64_t sg_voiceSaid;        // the number of a voice, and the milliseconds said of it

// `sounds` is whether the music has sound in this buffer. Spotify does not flag one that has none (9.2.10).
static void mixVoice(Format *hardware, AudioUnitRenderActionFlags *flags, UInt32 frames, AudioBufferList *data, BOOL sounds) {
    BOOL silent = (*flags & kAudioUnitRenderAction_OutputIsSilence) != 0;
    if (!atomic_load_explicit(&sg_voice, memory_order_relaxed) && (sg_duckNow == 1 || silent)) return;
    UInt32 bytes = atomic_load_explicit(&hardware->bytes, memory_order_relaxed), format = atomic_load_explicit(&hardware->flags, memory_order_relaxed);
    double rate = rateOf(hardware);
    if ((bytes != 2 && bytes != 4) || rate <= 0) return;
    static mach_timebase_info_data_t timebase;
    if (!timebase.denom) mach_timebase_info(&timebase);
    Voice *voice = atomic_exchange(&sg_voice, NULL);
    if (voice && !voice->at && (mach_continuous_time() - voice->asked) * (double)timebase.numer / timebase.denom > (voice->alone ? kAloneWait : kVoiceWait) * 1e9) voice->level = 0;   // too late
    BOOL ending = atomic_load(&sg_voiceEnding) || SGPlayerFades();
    if (voice && !voice->at && ending) voice->level = 0;
    BOOL alone = voice && voice->alone && voice->level > 0;
    if (voice) sg_duckSlew = voice->alone ? kAloneSlew : kDuckSlew;
    // A voice said alone waits for the song with the music down already, and once begun it goes on where the song has a gap.
    BOOL waits = alone && !voice->at && !sounds;
    if (waits) sg_duckNow = 0;
    // The song has gone back to its start, and what is left of its old place is over.
    if (alone && ending && !sounds) voice->level = 0;
    if (silent && alone && voice->at) {
        for (UInt32 b = 0; b < data->mNumberBuffers; b++) if (data->mBuffers[b].mData) memset(data->mBuffers[b].mData, 0, data->mBuffers[b].mDataByteSize);
        *flags &= ~kAudioUnitRenderAction_OutputIsSilence;
        silent = NO;
    }
    BOOL isFloat = (format & kAudioFormatFlagIsFloat) != 0;
    UInt32 fraction = (format & kLinearPCMFormatFlagsSampleFractionMask) >> kLinearPCMFormatFlagsSampleFractionShift;
    float duckStep = (float)(1 / (sg_duckSlew * rate)), voiceStep = (float)(1 / (kVoiceSlew * rate));
    for (UInt32 i = 0; i < frames && !silent && !waits; i++) {
        float said = 0;
        BOOL speaking = NO;
        if (voice && voice->level > 0) {
            NSUInteger whole = (NSUInteger)voice->at;
            speaking = !ending && (whole + 1 < voice->count || (alone && voice->at < voice->count + kAloneAfter * voice->rate));
            if (!speaking) voice->level = fmaxf(0, voice->level - voiceStep);
            if (whole + 1 < voice->count) said = (voice->samples[whole] + (voice->samples[whole + 1] - voice->samples[whole]) * (float)(voice->at - whole)) * voice->level * sg_gainNow;
            voice->at += voice->rate / rate;
        }
        sg_duckNow += fmaxf(-duckStep, fminf((alone && voice->level > 0 ? 0 : speaking ? kUnderVoice : 1) - sg_duckNow, duckStep));
        for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
            AudioBuffer *buffer = &data->mBuffers[b];
            UInt32 channels = MAX(buffer->mNumberChannels, 1u);
            if (!buffer->mData || buffer->mDataByteSize / bytes < frames * channels) continue;
            for (UInt32 c = i * channels; c < (i + 1) * channels; c++) {
                float mixed = readSample(buffer->mData, c, bytes, isFloat, fraction) * sg_duckNow + said;
                writeSample(buffer->mData, c, fmaxf(-1, fminf(mixed, 1)), bytes, isFloat, fraction);
            }
        }
    }
    if (!voice) return;
    if (voice->at) atomic_store(&sg_voiceSaid, (uint64_t)voice->number << 32 | (uint32_t)(voice->at / voice->rate * 1000));
    Voice *none = NULL;
    if (voice->level <= 0 || !atomic_compare_exchange_strong(&sg_voice, &none, voice)) atomic_store(&sg_voiceDone, voice);
}

void SGPlayerSpeak(NSData *samples, double rate, BOOL alone) {
    free(atomic_exchange(&sg_voiceDone, NULL));
    atomic_store(&sg_voiceEnding, !samples.length);
    sg_spoken = samples.length ? samples : nil;
    sg_spokenRate = rate;
    if (!samples.length) return;
    Voice *voice = malloc(sizeof(Voice) + samples.length);
    *voice = (Voice){.rate = rate, .asked = mach_continuous_time(), .number = ++sg_voiceNumber, .alone = alone, .level = 1, .count = samples.length / sizeof(float)};
    memcpy(voice->samples, samples.bytes, samples.length);
    free(atomic_exchange(&sg_voice, voice));
}

uint32_t SGPlayerSpoken(NSData **samples, double *rate) {
    *samples = sg_spoken;
    *rate = sg_spokenRate;
    return sg_spoken ? sg_voiceNumber : 0;
}

double SGPlayerSaid(void) {
    uint64_t said = atomic_load(&sg_voiceSaid);
    return said >> 32 == sg_voiceNumber ? (uint32_t)said / 1000.0 : -1;
}

// On every started output, `refCon` its Output: notes when it has sound, and shifts the pitch on the music's
// when it is not fed by the callback.
static OSStatus rendered(void *refCon, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *timestamp, UInt32 bus,
                         UInt32 frames, AudioBufferList *data) {
    if (!(*flags & kAudioUnitRenderAction_PostRender) || bus != 0 || !data || !data->mNumberBuffers || !frames) return noErr;
    Output *output = refCon;
    BOOL sourceMetered = atomic_load(&sg_sourceSelector) && atomic_load(&output->taken) && output == music();
    BOOL sounds = hasSound(&output->hardware, *flags, data);
    if (!sourceMetered && sounds) atomic_store_explicit(&output->loudAt, mach_absolute_time(), memory_order_relaxed);
    if (output != music()) return noErr;
    applyGain(&output->hardware, flags, frames, data);
    if (atomic_load(&output->taken) || !atomic_load(&sg_engaged)) {
        mixVoice(&output->hardware, flags, frames, data, sounds);
        muteDJTransition(flags, data);
        return noErr;
    }
    atomic_store(&output->busy, true);
    SGTimePitch *unit = atomic_load(&sg_inPlace);
    if (atomic_load(&sg_engaged) && output == music() && unit && SGTimePitchSampleRate(unit) == rateOf(&output->hardware)) {
        shiftInPlace(unit, &output->hardware, flags, frames, data);
    }
    atomic_store(&output->busy, false);
    mixVoice(&output->hardware, flags, frames, data, sounds);
    muteDJTransition(flags, data);
    return noErr;
}

#if SG_DRIVER
// The driver's own factor over all of it, the DJ's voice too, that nothing but its `gain` raises: a test in the
// simulator starts silent. Asked at run time, as the simulator runs the phone's build (scripts/sim-build.sh).
static atomic_uint sg_testGainBits;

BOOL SGPlayerSetTestGain(float gain) {
    if (!getenv("SIMULATOR_UDID")) return NO;
    storeFloat(&sg_testGainBits, fmaxf(0, fminf(gain, 1)));
    // Sound that is not from an output seen here, a video's or a player's of the system: the Mac's own switch for the
    // whole process (kAudioHardwarePropertyProcessIsAudible), which the simulator has and iOS's headers leave out.
    const UInt32 audible = gain > 0, address[3] = {'pmut', 'glob', 0};
    OSStatus (*set)(UInt32, const UInt32 *, UInt32, const void *, UInt32, const void *) = dlsym(RTLD_DEFAULT, "AudioObjectSetPropertyData");
    OSStatus status = set ? set(1, address, 0, NULL, sizeof audible, &audible) : kAudio_UnimplementedError;
    if (status != noErr) SGLog(@"audio: the simulator's Spotify could not be made %@ as a whole (%d)", audible ? @"audible" : @"silent", (int)status);
    return YES;
}

static OSStatus scaleForTest(void *refCon, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *timestamp, UInt32 bus,
                             UInt32 frames, AudioBufferList *data) {
    float gain = loadFloat(&sg_testGainBits);
    if (gain == 1 || !(*flags & kAudioUnitRenderAction_PostRender) || bus != 0 || !data) return noErr;
    Format *hardware = &((Output *)refCon)->hardware;
    UInt32 bytes = atomic_load_explicit(&hardware->bytes, memory_order_relaxed), format = atomic_load_explicit(&hardware->flags, memory_order_relaxed);
    if (gain == 0 || (bytes != 2 && bytes != 4)) {
        silence(data);
        return noErr;
    }
    BOOL isFloat = (format & kAudioFormatFlagIsFloat) != 0;
    UInt32 fraction = (format & kLinearPCMFormatFlagsSampleFractionMask) >> kLinearPCMFormatFlagsSampleFractionShift;
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
        void *samples = data->mBuffers[b].mData;
        for (UInt32 i = 0; samples && i < data->mBuffers[b].mDataByteSize / bytes; i++) {
            writeSample(samples, i, readSample(samples, i, bytes, isFloat, fraction) * gain, bytes, isFloat, fraction);
        }
    }
    return noErr;
}

// Put on the output again after whatever else was: Audio effects add sound of their own, and the last one on runs last.
static void scaleLast(Output *output) {
    AudioUnit unit = atomic_load(&output->unit);
    if (!unit || !getenv("SIMULATOR_UDID")) return;
    AudioUnitRemoveRenderNotify(unit, scaleForTest, output);
    AudioUnitAddRenderNotify(unit, scaleForTest, output);
}
#endif

#pragma mark - the outputs (sg_outputsLock)

static BOOL isRemoteIO(AudioUnit unit) {
    AudioComponentDescription description = {0};
    if (!unit || AudioComponentGetDescription(AudioComponentInstanceGetComponent(unit), &description) != noErr) return NO;
    return description.componentType == kAudioUnitType_Output && description.componentSubType == kAudioUnitSubType_RemoteIO;
}

static Output *outputOf(AudioUnit unit) {
    for (int i = 0; unit && i < kMaxOutputs; i++) if (atomic_load(&sg_outputs[i].unit) == unit) return &sg_outputs[i];
    return NULL;
}

static Output *outputFor(AudioUnit unit) {
    Output *output = outputOf(unit);
    for (int i = 0; !output && i < kMaxOutputs; i++) {
        if (atomic_load(&sg_outputs[i].unit)) continue;
        output = &sg_outputs[i];
        atomic_store(&output->source, NULL);
        atomic_store(&output->taken, false);
        atomic_store(&output->running, false);
        atomic_store(&output->chunk, 1024);
        atomic_store(&output->loudAt, 0);
        output->sourceTime = 0;
        output->order = output->eventAt = 0;
        output->listened = NO;
        atomic_store(&output->unit, unit);
    }
    if (!output) {
        static int logged;
        if (logged++ < 3) SGLog(@"audio: more than %d outputs at once, %p is left as Spotify made it", kMaxOutputs, unit);
    }
    return output;
}

// Waits for the output's render in progress, if any, to end.
static void waitFor(Output *output) {
    for (int i = 0; i < 400 && atomic_load(&output->busy); i++) usleep(250);
}

// Stops the render threads using the unit, and returns once none is.
static void disengage(void) {
    atomic_store(&sg_engaged, false);
    for (int i = 0; i < kMaxOutputs; i++) waitFor(&sg_outputs[i]);
}

static void readScope(AudioUnit unit, AudioUnitScope scope, Format *into, AudioStreamBasicDescription *format) {
    UInt32 size = sizeof *format;
    OSStatus status = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, scope, 0, format, &size);
    if (status != noErr || format->mFormatID != kAudioFormatLinearPCM || format->mSampleRate <= 0) {
        *format = (AudioStreamBasicDescription){0};
    }
    uint64_t bits;
    memcpy(&bits, &format->mSampleRate, sizeof bits);
    atomic_store(&into->rateBits, bits);
    atomic_store(&into->flags, format->mFormatFlags);
    atomic_store(&into->channels, format->mChannelsPerFrame);
    atomic_store(&into->bytes, format->mBitsPerChannel / 8);
}

static NSString *formatText(const AudioStreamBasicDescription *format) {
    if (format->mFormatID != kAudioFormatLinearPCM) return @"not linear PCM";
    return [NSString stringWithFormat:@"%.0f Hz, %u ch, %u-bit %@%@", format->mSampleRate, (unsigned)format->mChannelsPerFrame,
            (unsigned)format->mBitsPerChannel, (format->mFormatFlags & kAudioFormatFlagIsFloat) ? @"float" : @"integer",
            (format->mFormatFlags & kAudioFormatFlagIsNonInterleaved) ? @" split" : @" interleaved"];
}

// Why the callback cannot stand in for the connection to the client format `client`, nil when it can.
static NSString *refusal(Output *output, const AudioStreamBasicDescription *client) {
    BOOL canonical = client->mFormatID == kAudioFormatLinearPCM && (client->mFormatFlags & kAudioFormatFlagIsFloat)
                     && (client->mFormatFlags & kAudioFormatFlagIsNonInterleaved) && client->mBitsPerChannel == 32
                     && client->mChannelsPerFrame >= 1 && client->mChannelsPerFrame <= kSGTimePitchMaxChannels;
    if (!canonical) return [NSString stringWithFormat:@"Spotify's side is %@, not float split 1 or 2 ch", formatText(client)];
    AudioStreamBasicDescription mixer = {0};
    UInt32 size = sizeof mixer;
    AudioUnit source = atomic_load(&output->source);
    if (AudioUnitGetProperty(source, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, output->sourceBus, &mixer, &size) != noErr) return nil;
    UInt32 layout = kAudioFormatFlagIsFloat | kAudioFormatFlagIsNonInterleaved;
    if (mixer.mSampleRate != client->mSampleRate || (mixer.mFormatFlags & layout) != (client->mFormatFlags & layout)
        || mixer.mChannelsPerFrame != client->mChannelsPerFrame || mixer.mBitsPerChannel != client->mBitsPerChannel) {
        return [NSString stringWithFormat:@"its mixer gives %@ for %@", formatText(&mixer), formatText(client)];
    }
    return nil;
}

// Reads both formats and the mixer's slice, and puts in the callback or Spotify's own connection, whichever
// the formats allow. Answers why Spotify's connection is kept, nil when the callback feeds the output.
static NSString *settle(Output *output, AudioStreamBasicDescription *client, AudioStreamBasicDescription *hardware) {
    AudioUnit unit = atomic_load(&output->unit);
    readScope(unit, kAudioUnitScope_Input, &output->client, client);
    readScope(unit, kAudioUnitScope_Output, &output->hardware, hardware);
    AudioUnit source = atomic_load(&output->source);
    if (!source) return @"not connected";
    UInt32 slice = 0, size = sizeof slice;
    if (AudioUnitGetProperty(source, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &slice, &size) == noErr && slice >= 256) {
        atomic_store(&output->chunk, slice);
    }
    NSString *why = refusal(output, client);
    BOOL take = !why;
    if (take == atomic_load(&output->taken)) return why;
    OSStatus status;
    if (take) {
        AURenderCallbackStruct callback = {feed, output};
        status = sg_setProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, sizeof callback);
    } else {
        // Its sound passes as Spotify made it; the callback's render in progress, if any, ends first.
        AudioUnitConnection connection = {source, output->sourceBus, 0};
        status = sg_setProperty(unit, kAudioUnitProperty_MakeConnection, kAudioUnitScope_Input, 0, &connection, sizeof connection);
        waitFor(output);
    }
    if (status == noErr) atomic_store(&output->taken, take);
    SGLog(@"audio: output %p %@ (status %d)%@", unit, take ? @"fed through the mod's callback" : @"given Spotify's own connection back",
          (int)status, why ? [@": " stringByAppendingString:why] : @"");
    return atomic_load(&output->taken) ? nil : why ?: @"the callback could not be set";
}

static void markEvent(Output *output) {
    static uint64_t order;
    output->order = ++order;
    output->eventAt = mach_absolute_time();
}

static NSString *describe(Output *output) {
    if (!output) return @"none";
    return [NSString stringWithFormat:@"%p (%.0f Hz)", atomic_load(&output->unit), rateOf(&output->client)];
}

static void tellWatchers(void) {
    Output *output = music();
    AudioUnit unit = output ? atomic_load(&output->unit) : NULL;
    for (int i = 0; i < kMaxWatchers && sg_watchers[i]; i++) sg_watchers[i](unit);
#if SG_DRIVER
    if (output) scaleLast(output);
#endif
}

static void applyToFormat(void);

// Whether `at` is within kSilentFor of `now`. It may be later: a render thread stamps its sound while choose() looks.
static BOOL isRecent(uint64_t at, uint64_t now) {
    return at >= now || seconds(now - at) < kSilentFor;
}

// The output that should carry the processors, Spotify's newest of the best kind: running and connected
// with sound in the last second, then running and connected, then running and fed by Spotify itself, then
// connected but not started, so speed can be chosen before Spotify starts it.
static Output *choose(void) {
    uint64_t now = mach_absolute_time();
    Output *best = NULL;
    int bestRank = -1;
    for (int i = 0; i < kMaxOutputs; i++) {
        Output *output = &sg_outputs[i];
        if (!atomic_load(&output->unit)) continue;
        BOOL connected = atomic_load(&output->source) != NULL, running = atomic_load(&output->running);
        if (!running && !connected) continue;
        BOOL sounds = isRecent(MAX(atomic_load(&output->loudAt), output->eventAt), now);
        int rank = running * 4 + connected * 2 + (running && connected && sounds);
        if (rank > bestRank || (rank == bestRank && output->order > best->order)) {
            best = output;
            bestRank = rank;
        }
    }
    return best;
}

// Hands the processors to the output that should have them; the watchers are told when they moved, or when
// `always` (a start of the music's output, a format change on it).
static void reselect(BOOL always, NSString *why) {
    Output *previous = music(), *next = choose();
    if (next != previous) {
        disengage();
        // The newest now, so it keeps the processors through a tie with the one it took them from.
        if (next) markEvent(next);
        atomic_store(&sg_music, next);
        SGLog(@"audio: the processors move from %@ to %@%@", describe(previous), describe(next), why ? [@", " stringByAppendingString:why] : @"");
    }
    if (next != previous || always) {
        SGPlayerInvalidateSource();
        tellWatchers();
        applyToFormat();
    }
}

static void checkSilence(void) {
    pthread_mutex_lock(&sg_outputsLock);
    int running = 0;
    for (int i = 0; i < kMaxOutputs; i++) running += atomic_load(&sg_outputs[i].unit) && atomic_load(&sg_outputs[i].running);
    if (running > 1) reselect(NO, [NSString stringWithFormat:@"its output silent for %.0f s while another has sound", kSilentFor]);
    pthread_mutex_unlock(&sg_outputsLock);
}

static void formatChanged(void *refCon, AudioUnit unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element) {
    if (property != kAudioUnitProperty_StreamFormat || element != 0) return;
    if (scope != kAudioUnitScope_Input && scope != kAudioUnitScope_Output) return;
    // Off the thread setting it: settling may set the unit's connection, which is not done from inside its own listener.
    Output *output = refCon;
    if (output == music()) SGPlayerInvalidateSource();
    dispatch_async(sg_outputsQueue, ^{
        pthread_mutex_lock(&sg_outputsLock);
        if (atomic_load(&output->unit) == unit) {
            AudioStreamBasicDescription client, hardware;
            settle(output, &client, &hardware);
            SGLog(@"audio: output %p's format changed: Spotify's side %@, the hardware's %@", unit, formatText(&client), formatText(&hardware));
            reselect(output == music(), nil);
        }
        pthread_mutex_unlock(&sg_outputsLock);
    });
}

#pragma mark - Spotify's audio thread

// A format or slice Spotify sets on a mixer feeding an output: settled again, the output's own listener
// covering its side.
static void sourceChanged(AudioUnit unit) {
    pthread_mutex_lock(&sg_outputsLock);
    for (int i = 0; i < kMaxOutputs; i++) {
        Output *output = &sg_outputs[i];
        AudioUnit outputUnit = atomic_load(&output->unit);
        if (!outputUnit || atomic_load(&output->source) != unit) continue;
        if (output == music()) SGPlayerInvalidateSource();
        dispatch_async(sg_outputsQueue, ^{
            pthread_mutex_lock(&sg_outputsLock);
            AudioStreamBasicDescription client, hardware;
            if (atomic_load(&output->unit) == outputUnit && atomic_load(&output->source) == unit) {
                settle(output, &client, &hardware);
                if (output == music()) applyToFormat();
            }
            pthread_mutex_unlock(&sg_outputsLock);
        });
    }
    pthread_mutex_unlock(&sg_outputsLock);
}

static OSStatus setProperty(AudioUnit unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element,
                            const void *data, UInt32 size) {
    if (property != kAudioUnitProperty_MakeConnection || scope != kAudioUnitScope_Input || element != 0 || !data
        || size < sizeof(AudioUnitConnection) || !isRemoteIO(unit)) {
        // Invalidate before applying a format change: Core Audio's listener may arrive later. Even
        // setting the same format conservatively invalidates a prepared source's negotiated contract.
        Output *current = music();
        if (property == kAudioUnitProperty_StreamFormat && current
            && (unit == atomic_load(&current->unit) || unit == atomic_load(&current->source))) SGPlayerInvalidateSource();
        OSStatus status = sg_setProperty(unit, property, scope, element, data, size);
        if (status == noErr && (property == kAudioUnitProperty_StreamFormat || property == kAudioUnitProperty_MaximumFramesPerSlice)) sourceChanged(unit);
        return status;
    }
    const AudioUnitConnection *connection = data;
    SGPlayerInvalidateSource();
    pthread_mutex_lock(&sg_outputsLock);
    Output *output = outputFor(unit);
    if (!output) {
        pthread_mutex_unlock(&sg_outputsLock);
        return sg_setProperty(unit, property, scope, element, data, size);
    }
    if (!connection->sourceAudioUnit) {
        BOOL wasTaken = atomic_exchange(&output->taken, false);
        atomic_store(&output->source, NULL);
        waitFor(output);
        if (wasTaken) {
            AURenderCallbackStruct none = {0};
            sg_setProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &none, sizeof none);
        }
        SGLog(@"audio: Spotify disconnected output %p", unit);
        OSStatus status = sg_setProperty(unit, property, scope, element, data, size);
        reselect(NO, @"its output disconnected");
        pthread_mutex_unlock(&sg_outputsLock);
        return status;
    }
    // A new mixer: the old one's render, if any, ends first, and the new one's time starts at 0.
    atomic_store(&output->taken, false);
    atomic_store(&output->source, NULL);
    waitFor(output);
    output->sourceBus = connection->sourceOutputNumber;
    output->sourceTime = 0;
    atomic_store(&output->source, connection->sourceAudioUnit);
    markEvent(output);
    AudioStreamBasicDescription client, hardware;
    // Spotify's connection is made too only when the callback cannot stand in for it.
    NSString *why = settle(output, &client, &hardware);
    OSStatus status = why ? sg_setProperty(unit, property, scope, element, data, size) : noErr;
    SGLog(@"audio: Spotify connects mixer %p (bus %u) to output %p, %@%@", connection->sourceAudioUnit, (unsigned)connection->sourceOutputNumber,
          unit, formatText(&client), why ? [@"; its own connection kept: " stringByAppendingString:why] : @"; fed through the mod's callback");
    reselect(NO, @"Spotify connected it last");
    pthread_mutex_unlock(&sg_outputsLock);
    return status;
}

static OSStatus (*sg_startOutput)(AudioUnit unit);

// The silence check, a couple of times a second while two outputs run, as it does nothing with fewer. Under
// sg_outputsLock, after any output starts, stops or goes.
static void updateChecking(void) {
    static dispatch_source_t timer;   // kept for good: a source must not be released while suspended
    static BOOL checking;
    if (!timer) {
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, sg_outputsQueue);
        dispatch_source_set_event_handler(timer, ^{
            checkSilence();
        });
    }
    int running = 0;
    for (int i = 0; i < kMaxOutputs; i++) running += atomic_load(&sg_outputs[i].unit) && atomic_load(&sg_outputs[i].running);
    if ((running > 1) == checking) return;
    checking = running > 1;
    if (!checking) {
        dispatch_suspend(timer);
        return;
    }
    uint64_t every = (uint64_t)(kCheckEvery * NSEC_PER_SEC);
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)every), every, NSEC_PER_SEC / 10);
    dispatch_resume(timer);
}

static OSStatus startOutput(AudioUnit unit) {
    if (!isRemoteIO(unit)) return sg_startOutput(unit);
    pthread_mutex_lock(&sg_outputsLock);
    Output *output = outputFor(unit);
    if (output) {
        AudioStreamBasicDescription client, hardware;
        NSString *why = settle(output, &client, &hardware);
        markEvent(output);
        atomic_store(&output->running, true);
        updateChecking();
        if (!output->listened) {
            output->listened = YES;
            AudioUnitAddRenderNotify(unit, rendered, output);
            AudioUnitAddPropertyListener(unit, kAudioUnitProperty_StreamFormat, formatChanged, output);
        }
        // Every start of the music's output is told, so what holds sound from before the pause starts over.
        reselect(music() == output, @"Spotify started it last");
#if SG_DRIVER
        scaleLast(output);
#endif
        AudioUnit source = atomic_load(&output->source);
        SGLog(@"audio: output %p started: Spotify's side %@, the hardware's %@, %@; the processors are on %@", unit, formatText(&client),
              formatText(&hardware), !source ? @"fed by Spotify itself" : why ? [NSString stringWithFormat:@"mixer %p through Spotify's connection (%@)", source, why]
              : [NSString stringWithFormat:@"mixer %p through the mod's callback", source], music() == output ? @"this one" : describe(music()));
    }
    pthread_mutex_unlock(&sg_outputsLock);
    return sg_startOutput(unit);
}

static OSStatus (*sg_stopOutput)(AudioUnit unit);

static OSStatus stopOutput(AudioUnit unit) {
    if (unit == SGPlayerMusicOutput()) SGPlayerInvalidateSource();
    OSStatus status = sg_stopOutput(unit);
    pthread_mutex_lock(&sg_outputsLock);
    Output *output = outputOf(unit);
    if (output && atomic_exchange(&output->running, false)) {
        updateChecking();
        reselect(NO, @"its output stopped");
        SGLog(@"audio: output %p stopped (Spotify's side %.0f Hz); the processors are on %@", unit, rateOf(&output->client), describe(music()));
    }
    pthread_mutex_unlock(&sg_outputsLock);
    return status;
}

static OSStatus (*sg_dispose)(AudioComponentInstance unit);

// Every output fed by the unit loses it, and the unit's own output is forgotten, before it goes; renders in
// progress end first.
static OSStatus disposeUnit(AudioComponentInstance unit) {
    SGPlayerInvalidateSource();
    pthread_mutex_lock(&sg_outputsLock);
    BOOL changed = NO;
    for (int i = 0; i < kMaxOutputs; i++) {
        Output *output = &sg_outputs[i];
        AudioUnit outputUnit = atomic_load(&output->unit);
        if (!outputUnit) continue;
        if (outputUnit == unit) {
            if (output == music()) disengage();
            atomic_store(&output->running, false);
            atomic_store(&output->source, NULL);
            waitFor(output);
            atomic_store(&output->unit, NULL);
            SGLog(@"audio: output %p disposed (Spotify's side %.0f Hz)", unit, rateOf(&output->client));
            changed = YES;
        } else if (atomic_load(&output->source) == unit) {
            atomic_store(&output->source, NULL);
            waitFor(output);
            SGLog(@"audio: mixer %p disposed, output %p plays silence until Spotify connects another", unit, outputUnit);
            changed = YES;
        }
    }
    if (changed) {
        updateChecking();
        reselect(NO, @"a unit disposed");
    }
    // Under the lock, so its slot is not used again while its last render may still be running.
    OSStatus status = sg_dispose(unit);
    pthread_mutex_unlock(&sg_outputsLock);
    return status;
}

#pragma mark - engaging the unit

// The unit for the music's format and the way in use, made when there is none or the format changed. A
// replaced one is never freed: the render thread may still hold it, and a format change is rare.
static SGTimePitch *unitForFormat(void) {
    Output *output = music();
    if (!output) return NULL;
    BOOL pull = atomic_load(&output->taken);
    Format *format = pull ? &output->client : &output->hardware;
    double rate = rateOf(format);
    UInt32 channels = atomic_load(&format->channels);
    if (rate <= 0 || channels < 1 || channels > kSGTimePitchMaxChannels) return NULL;
    _Atomic(SGTimePitch *) *slot = pull ? &sg_pull : &sg_inPlace;
    pthread_mutex_lock(&sg_buildLock);
    SGTimePitch *unit = atomic_load(slot);
    if (!unit || SGTimePitchSampleRate(unit) != rate || SGTimePitchChannels(unit) != channels) {
        BOOL wasEngaged = atomic_load(&sg_engaged);
        disengage();
        unit = SGTimePitchCreate(rate, channels, pull ? pullForUnit : NULL, NULL);
        if (unit) {
            SGTimePitchSetFollows(unit, SGPlayerPitchFollowsSpeed());
            SGTimePitchSetRate(unit, pull ? sg_speed : 1);
            SGTimePitchSetSemitones(unit, sg_semitones);
            SGTimePitchReset(unit);
        }
        atomic_store(slot, unit);
        SGLog(@"redesign speed: %@ %@ for %.0f Hz, %u channels", unit ? @"a unit" : @"no unit", pull ? @"in the chain" : @"in place", rate, (unsigned)channels);
        if (unit && wasEngaged) atomic_store(&sg_engaged, true);
    }
    pthread_mutex_unlock(&sg_buildLock);
    return unit;
}

static void report(void) {
    SGTimePitch *unit = atomic_load(tapped() ? &sg_pull : &sg_inPlace);
    if (!unit) return;
    SGLog(@"redesign speed: %.2fx, %+.0f st, %u underruns, %u failures, largest pull %u, %.1f s of input", sg_speed, sg_semitones,
          SGTimePitchUnderruns(unit), SGTimePitchFailures(unit), SGTimePitchLargestPull(unit),
          SGTimePitchConsumed(unit) / SGTimePitchSampleRate(unit));
}

// Hands the render thread to the unit's other half, reset, when the speed, the pitch or Pitch follows speed
// now call for it. That costs the unit's delay once (93 ms going to the stretch), the same as putting it in,
// where rendering the other half as it was left would play what it held from last time.
static void switchIfAsked(SGTimePitch *unit) {
    if (!atomic_load(&sg_engaged) || !SGTimePitchSwitchPending(unit)) return;
    disengage();
    SGTimePitchReset(unit);
    atomic_store(&sg_engaged, true);
}

// Puts the unit in or takes it out for the current speed and pitch.
static void apply(void) {
    BOOL normal = sg_speed == 1 && sg_semitones == 0;
    static NSUInteger change;
    NSUInteger thisChange = ++change;
    if (normal) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kOffAfter * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (thisChange != change || sg_speed != 1 || sg_semitones != 0 || !atomic_load(&sg_engaged)) return;
            report();
            disengage();
        });
    }
    SGTimePitch *unit = unitForFormat();
    if (!unit) {
        static int logged;
        if (!normal && logged++ < 3) SGLog(@"redesign speed: Spotify's output has not started, or is in a format the unit does not take; nothing to change yet");
        return;
    }
    SGTimePitchSetRate(unit, tapped() ? sg_speed : 1);
    SGTimePitchSetSemitones(unit, sg_semitones);
    if (!normal && !atomic_load(&sg_engaged)) {
        disengage();
        SGTimePitchReset(unit);
        atomic_store(&sg_engaged, true);
    }
    switchIfAsked(unit);
}

static float wantedSpeed(void);
static void noteHeard(void), takeUp(float speed);

// A speed or pitch chosen before the output started, or kept across a new format or another output, applies
// now: apply() makes the unit again when the rate or the channels changed, and puts it back in, reset, after
// a change of output took it out.
static void applyToFormat(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        // Do not change Spotify's playback clock until the mixer can really
        // apply the saved rate. The ordinary setter arms the clock correctly.
        noteHeard();
        if (sg_speedWaits && tapped()) takeUp(wantedSpeed());
        else if (sg_speed != 1 || sg_semitones != 0) apply();
    });
}

#pragma mark - the calls

double SGPlayerSpeed(void) {
    return sg_speed;
}

BOOL SGPlayerSpeedAllowed(void) {
    return tapped();
}

// The position Spotify counted in the last -position on this thread, before the own clock and before Sing's lead.
static _Thread_local double sg_spotifyPosition;

// The own clock (see the top), in what is heard: `on` while it counts, from `position` song seconds heard when
// `heard` was heardSeconds() and Sing held `lead` ahead, for `track`, at `speed`: an episode's own speed, which Spotify's
// core applies before the mixer. `armed` takes the first report stamped at or after `notBefore` as its start, once the
// mixer has handed over sound since `played`: playing on another device it never does, and Spotify's clock stays.
// For the same reason it is `silent`, and Spotify's clock shows, once a report from when the sound stopped or later is
// kNoSound old and `played` still stands at `playedAt`. With no such report it waits where it is: Spotify's would run on
// from the last one, at the speed of now. The sound back, it counts on, or from a report newer than `silent`.
// What it hands back is in Spotify's terms, a report's own lead on top, which Sing's
// -position (outside this one) takes off again: a report after the lead was built carries all of it, one before it none.
static struct {
    BOOL on, armed;
    CFAbsoluteTime notBefore, playedAt, silent;
    double position, heard, speed, lead, played;
} sg_clock;
static const double kNoSound = 2;

// Whether Spotify's clock cannot be right between its reports.
static BOOL needsClock(void) {
    return loadFloat(&sg_speedBits) != 1 || atomic_load(&sg_trims);
}

// Whether a state's sound comes from another device: it plays, and for kNoSound since it was reported the mixer here has
// handed over none. Then until it does again, so a new report from there does not count as this iPhone's for its first 2 s.
static BOOL playsElsewhere(SPTPlayerState *state) {
    if (atomic_load_explicit(&sg_elsewhere, memory_order_relaxed)) return YES;
    if (state.isPaused || !state.isPlaying) return NO;
    CFAbsoluteTime last = MAX(atomic_load_explicit(&sg_playedAt, memory_order_relaxed), state.timestamp.timeIntervalSinceReferenceDate);
    if (CFAbsoluteTimeGetCurrent() - last <= kNoSound) return NO;
    atomic_store_explicit(&sg_elsewhere, true, memory_order_relaxed);
    return YES;
}

// -playbackSpeed answers Spotify's own, without the mod's, on this thread.
static _Thread_local BOOL sg_ownSpeedAsked;

// The speed the mixer's sound was made at, 1 but for an episode. A state that stands still may not say: the clock's then.
// Under sg_clockLock.
static double sourceSpeed(SPTPlayerState *state) {
    sg_ownSpeedAsked = YES;
    double speed = state.isPaused ? 0 : state.playbackSpeed;
    sg_ownSpeedAsked = NO;
    return speed > 0 ? speed : sg_clock.on ? sg_clock.speed : 1;
}

// Sing's -position asks [self position] again for the raw one, and its readers below may too, so this hook may run
// inside itself; only the outer one corrects.
static _Thread_local BOOL sg_correcting;

// Sing's lead (Shared/Sing): what it holds ahead now, and a report's correction. 0 without Sing.
static SGPlayerHeldLead sg_heldLead;
static SGPlayerLeadOf sg_leadOf;

void SGPlayerSetLeadReaders(SGPlayerHeldLead held, SGPlayerLeadOf of) {
    sg_heldLead = held;
    sg_leadOf = of;
}

static double heldLeadNow(void) {
    return sg_heldLead ? sg_heldLead() : 0;
}

static double leadOfState(SPTPlayerState *state) {
    if (!sg_leadOf || !state) return 0;
    BOOL was = sg_correcting;
    sg_correcting = YES;
    double lead = sg_leadOf(state);
    sg_correcting = was;
    return lead;
}
// The newest report seen, to tell a seek from elsewhere (another device over Connect) by its position: one
// further than kSeekGap from where the report before would be by then, both made since the speed last changed
// (sg_speedChangedAt). A false stall moves it 1.2 s at most.
static struct {
    CFAbsoluteTime stamp;
    double asOf, speed, leftOut;
} sg_lastReport;
static CFAbsoluteTime sg_speedChangedAt;
static const double kSeekGap = 3;
static NSString *sg_clockTrack;
static os_unfair_lock sg_clockLock = OS_UNFAIR_LOCK_INIT;

// A state is a snapshot Spotify replaces when anything changes, and away from 1x its position is read many times
// a second, so the track is read from each state once.
static NSString *trackOf(SPTPlayerState *state) {
    static char kTrackKey;
    NSString *track = objc_getAssociatedObject(state, &kTrackKey);
    if (track) return track;
    track = [state.track.URI description];
    if (track) objc_setAssociatedObject(state, &kTrackKey, track, OBJC_ASSOCIATION_RETAIN);
    return track;
}

// While it is needed, Spotify's first report stamped at or after `from` starts the own clock over.
static void rearmClock(CFAbsoluteTime from) {
    os_unfair_lock_lock(&sg_clockLock);
    if (sg_clock.armed) from = MAX(from, sg_clock.notBefore);
    sg_clock = (typeof(sg_clock)){.armed = needsClock(), .notBefore = from, .played = playedSeconds()};
    os_unfair_lock_unlock(&sg_clockLock);
}

// Starts the own clock from Spotify's, which is right until the speed leaves 1x or the first silence is left out, so
// before either. The position is read as Spotify counts it: Sing's -position, outside this file's, takes its lead off
// what this one returns. While another device plays it starts silent, as no sound comes to count.
static void startClock(void) {
    SPTPlayerState *state = SGPlayerState();
    sg_spotifyPosition = -1;
    [state position];
    double position = sg_spotifyPosition, lead = leadOfState(state), held = heldLeadNow();
    BOOL elsewhere = playsElsewhere(state);
    os_unfair_lock_lock(&sg_clockLock);
    if (!sg_clock.on && !sg_clock.armed && state && position >= 0) {
        sg_clock = (typeof(sg_clock)){.on = YES, .position = position - lead, .heard = heardSeconds(), .speed = sourceSpeed(state), .lead = held,
                                      .played = playedSeconds(), .playedAt = CFAbsoluteTimeGetCurrent(),
                                      .silent = elsewhere ? state.timestamp.timeIntervalSinceReferenceDate : 0};
        sg_clockTrack = trackOf(state);
    }
    os_unfair_lock_unlock(&sg_clockLock);
}

// Drops what the unit holds from before (93 ms when it is in).
static void resetUnit(void) {
    SGTimePitch *unit = atomic_load(tapped() ? &sg_pull : &sg_inPlace);
    if (!unit) return;
    disengage();
    SGTimePitchReset(unit);
    if (sg_speed != 1 || sg_semitones != 0) atomic_store(&sg_engaged, true);
}

// Spotify's clock again from here, and the unit starts clean at the new place.
static void handBack(void) {
    rearmClock(CFAbsoluteTimeGetCurrent());
    resetUnit();
    SGTrimSilence *trim = atomic_load(&sg_trim);
    if (trim) SGTrimSilenceReset(trim);
}

// Trimming, the chain may take 2x at any speed: the most seen to play without a stall (notes/speed-rebuffer.md).
static const float kMostPull = 2;

static void setPullLimits(void) {
    SGTrimSilence *trim = atomic_load(&sg_trim);
    if (trim) SGTrimSilenceSetPullRatio(trim, kMostPull / sg_speed);
    SGMixerLimitSetSpeed(atomic_load(&sg_trims) ? kMostPull : sg_speed);
}

static double sg_leftOutBefore;     // by the trimmers replaced

void SGPlayerSetTrimsSilence(BOOL on) {
    Output *output = music();
    on = on && tapped();
    SGTrimSilence *trim = atomic_load(&sg_trim);
    double rate = output ? rateOf(&output->client) : 0;
    UInt32 channels = output ? atomic_load(&output->client.channels) : 0;
    if (on && (!trim || SGTrimSilenceRate(trim) != rate || SGTrimSilenceChannels(trim) != channels)) {
        SGTrimSilence *next = SGTrimSilenceCreate(rate, channels);
        if (trim) sg_leftOutBefore += SGTrimSilenceCut(trim);
        // The one replaced is never freed: the render thread or a reader of the position may hold it, and a format
        // change is rare.
        atomic_store(&sg_trim, next);
        trim = next;
        SGLog(@"trim silence: %@ for %.0f Hz, %u channels", trim ? @"runs" : @"does not run", rate, (unsigned)channels);
        if (trim) setPullLimits();
    }
    on = on && trim;
    if (on == atomic_load(&sg_trims)) {
        if (on) SGTrimSilenceSetOn(trim, true);
        return;
    }
    if (on) startClock();
    // Off, the own clock counts on until a seek or the next track: Spotify's lacks what was left out since its report.
    atomic_store(&sg_trims, on);
    setPullLimits();
    if (trim) SGTrimSilenceSetOn(trim, on);
    SGLog(@"trim silence: %@, %.1f s left out in %u cuts since the launch, %u pulls came up short", on ? @"on" : @"off", SGPlayerSilenceLeftOut(),
          trim ? SGTrimSilenceCuts(trim) : 0, trim ? SGTrimSilenceShortPulls(trim) : 0);
}

double SGPlayerSilenceLeftOut(void) {
    SGTrimSilence *trim = atomic_load(&sg_trim);
    return sg_leftOutBefore + (trim ? SGTrimSilenceCut(trim) : 0);
}

static void setSpeed(double speed) {
    if (!tapped()) return;
    sg_speedWaits = NO;
    // Going back to 1x too: at a song's start the clock is still on the song before, and starts over at the speed that
    // played until now.
    if (speed != 1 || sg_speed != 1) startClock();
    os_unfair_lock_lock(&sg_clockLock);
    if ((float)speed != sg_speed) sg_speedChangedAt = CFAbsoluteTimeGetCurrent();
    os_unfair_lock_unlock(&sg_clockLock);
    sg_speed = (float)speed;
    storeFloat(&sg_speedBits, sg_speed);
    setPullLimits();
    apply();
}

float SGPlayerPitch(void) {
    return sg_semitones;
}

static void setPitch(float semitones) {
    if (!SGPlayerPitchAvailable()) return;
    sg_semitones = semitones;
    apply();
}

#pragma mark - a song's own

NSNotificationName const SGPlayerSongSpeedDidChangeNotification = @"SGPlayerSongSpeedDidChange";

static NSDictionary *ownValues(void) {
    return sg_song ? SGKeptFor(SGKeySpeedSongs, sg_song) : nil;
}

static float wantedSpeed(void) {
    return within(ownValues()[@"speed"], sg_generalSpeed, 0.5f, 2);
}

static float wantedSemitones(void) {
    return within(ownValues()[@"pitch"], sg_generalSemitones, -12, 12);
}

static void noteHeard(void) {
    if (sg_song && tapped() && !ownValues()) sg_generalHeard = YES;
}

void SGTellPlayerSpeed(void) {
    SGReportPlayerStateAgain();
    double rate = SGPlayerState().playbackSpeed;
    if (rate > 0) SGNowPlayingSetRate(rate);
}

static void takeUp(float speed) {
    setSpeed(speed);
    SGTellPlayerSpeed();
}

static void playWanted(void) {
    noteHeard();
    float speed = wantedSpeed(), semitones = wantedSemitones();
    if (semitones != sg_semitones) setPitch(semitones);
    if (sg_held) return;
    if (!tapped()) sg_speedWaits = speed != sg_speed;
    else if (speed != sg_speed) takeUp(speed);
}

static void keepOwn(float speed, float semitones) {
    SGKeepFor(SGKeySpeedSongs, sg_song, @{@"speed": @(speed), @"pitch": @(semitones)}, kKeptSongs);
}

static void songBegan(NSString *song) {
    if (!song || [song isEqualToString:sg_nextSong]) return;
    sg_nextSong = song;
    dispatch_block_t play = ^{
        if (![song isEqualToString:sg_nextSong]) return;
        sg_song = song;
        sg_speedBefore = sg_generalSpeed;
        sg_semitonesBefore = sg_generalSemitones;
        playWanted();
        [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerSongSpeedDidChangeNotification object:nil];
    };
    // Reported as the mixer reaches it, so with Karaoke the song is heard once what Sing holds ahead has played. Asked
    // after every observer had the report: Sing lets go of that in its own when another song was picked.
    dispatch_async(dispatch_get_main_queue(), ^{
        double ahead = heldLeadNow() / sg_speed;
        if (ahead <= 0) play();
        else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ahead * NSEC_PER_SEC)), dispatch_get_main_queue(), play);
    });
}

BOOL SGPlayerSongCanKeepSpeed(void) {
    return ([sg_song hasPrefix:@"spotify:track:"] || [sg_song hasPrefix:@"spotify:local:"]) && SGPlayerPitchAvailable();
}

BOOL SGPlayerSongKeepsSpeed(void) {
    return ownValues() != nil;
}

void SGPlayerSetSongKeepsSpeed(BOOL keeps) {
    if (!sg_song || keeps == SGPlayerSongKeepsSpeed()) return;
    if (!keeps) {
        SGKeepFor(SGKeySpeedSongs, sg_song, nil, kKeptSongs);
        playWanted();
        return;
    }
    // Set for this song, so not for the ones after it.
    keepOwn(sg_generalSpeed, sg_generalSemitones);
    sg_generalSpeed = sg_speedBefore;
    sg_generalSemitones = sg_semitonesBefore;
    saveValue(kSavedSpeed, sg_generalSpeed);
    saveValue(kSavedPitch, sg_generalSemitones);
}

void SGPlayerHoldSpeed(double speed) {
    sg_held = speed > 0;
    if (sg_held) setSpeed(speed);
    else playWanted();
}

void SGSetPlayerSpeed(double speed) {
    if (!tapped()) return;
    if (!SGPlayerSongKeepsSpeed()) {
        sg_generalSpeed = (float)speed;
        sg_generalHeard = YES;
    }
    setSpeed(speed);
}

void SGSetPlayerPitch(float semitones) {
    if (!SGPlayerPitchAvailable()) return;
    if (!SGPlayerSongKeepsSpeed()) sg_generalSemitones = semitones;
    setPitch(semitones);
}

void SGRememberPlayerSpeed(void) {
    if (!tapped()) return;
    if (SGPlayerSongKeepsSpeed()) keepOwn(sg_speed, wantedSemitones());
    else saveValue(kSavedSpeed, sg_speed);
}

void SGRememberPlayerPitch(void) {
    if (!SGPlayerPitchAvailable()) return;
    if (SGPlayerSongKeepsSpeed()) keepOwn(wantedSpeed(), sg_semitones);
    else saveValue(kSavedPitch, sg_semitones);
}

void SGPlayerRememberSpeedPitchChanged(BOOL on) {
    if (on) {
        saveValue(kSavedSpeed, sg_generalSpeed);
        saveValue(kSavedPitch, sg_generalSemitones);
    } else {
        // The last launch's, which no song has played at yet. A song without its own has the pitch already.
        if (!sg_generalHeard) {
            sg_generalSpeed = sg_speedBefore = 1;
            if (SGPlayerSongKeepsSpeed()) sg_generalSemitones = sg_semitonesBefore = 0;
            sg_speedWaits = !tapped() && wantedSpeed() != sg_speed;
        }
        SGPrefsWriteUnmemoized(^{
            [NSUserDefaults.standardUserDefaults removeObjectForKey:kSavedSpeed];
            [NSUserDefaults.standardUserDefaults removeObjectForKey:kSavedPitch];
        });
    }
}

BOOL SGPlayerPitchFollowsSpeed(void) {
    return SGEnabled(SGKeyPitchFollowsSpeed);
}

void SGSetPlayerPitchFollowsSpeed(BOOL follows) {
    SGSetEnabled(SGKeyPitchFollowsSpeed, follows);
    SGTimePitch *unit = atomic_load(&sg_pull);
    if (unit) SGTimePitchSetFollows(unit, follows);
    apply();
}

BOOL SGPlayerPitchAvailable(void) {
    return sg_reachable || tapped();
}

void SGPlayerSetGain(float gain) {
    if (!sg_reachable) {
        static int logged;
        if (logged++ < 1) SGLog(@"audio: Spotify's output was not reached, the gain cannot apply");
    }
    storeFloat(&sg_gainBits, fmaxf(0, fminf(gain, 1)));
}

float SGPlayerGainNow(void) { return sg_gainNow; }

BOOL SGPlayerFades(void) {
    float asked = loadFloat(&sg_gainBits);
    return asked > 0 && asked < 1;
}

AudioUnit SGPlayerMusicOutput(void) {
    Output *output = music();
    return output ? atomic_load(&output->unit) : NULL;
}

BOOL SGPlayerMusicClientFormat(AudioStreamBasicDescription *format) {
    pthread_mutex_lock(&sg_outputsLock);
    AudioUnit unit = SGPlayerMusicOutput();
    UInt32 size = sizeof *format;
    BOOL read = unit && AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, format, &size) == noErr;
    pthread_mutex_unlock(&sg_outputsLock);
    return read;
}

// The jailbreak's way in (SGHookFunctionInline), where Spotify's import page cannot be written: the functions
// themselves are hooked, every caller comes through, and only Spotify's own calls go to the replacements above,
// as only they would through its imports. The rest, the system's frameworks and the mod's own units, go straight
// to the original.
#define SG_FROM_SPOTIFY SGCalledFromMainExecutable(__builtin_return_address(0))

static OSStatus inlineSetProperty(AudioUnit unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element,
                                  const void *data, UInt32 size) {
    return SG_FROM_SPOTIFY ? setProperty(unit, property, scope, element, data, size) : sg_setProperty(unit, property, scope, element, data, size);
}

static OSStatus inlineStartOutput(AudioUnit unit) {
    return SG_FROM_SPOTIFY ? startOutput(unit) : sg_startOutput(unit);
}

static OSStatus inlineStopOutput(AudioUnit unit) {
    return SG_FROM_SPOTIFY ? stopOutput(unit) : sg_stopOutput(unit);
}

static OSStatus inlineDisposeUnit(AudioComponentInstance unit) {
    return SG_FROM_SPOTIFY ? disposeUnit(unit) : sg_dispose(unit);
}

// Start, stop and dispose all or none: a start seen without its stop or its dispose would leave an output the mod
// thinks is running. A hook cannot be undone, so stop and dispose go first, then start, which makes the output the
// mod's, and only then the optional speed hook, which would otherwise take Spotify's output with no start seen.
static BOOL hookInline(void) {
    if (!SGHookFunctionInline((void *)AudioOutputUnitStop, (void *)inlineStopOutput, (void **)&sg_stopOutput)) return NO;
    if (!SGHookFunctionInline((void *)AudioComponentInstanceDispose, (void *)inlineDisposeUnit, (void **)&sg_dispose)) return NO;
    if (!SGHookFunctionInline((void *)AudioOutputUnitStart, (void *)inlineStartOutput, (void **)&sg_startOutput)) return NO;
    if (!sg_setProperty) SGHookFunctionInline((void *)AudioUnitSetProperty, (void *)inlineSetProperty, (void **)&sg_setProperty);
    SGLog(@"audio: Spotify's output reached through the jailbreak's hooks (speed %@)", sg_setProperty ? @"too" : @"not");
    return YES;
}

static void rebind(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        mach_timebase_info_data_t timebase;
        mach_timebase_info(&timebase);
        sg_secondsPerTick = (double)timebase.numer / timebase.denom / 1e9;
        sg_outputsQueue = dispatch_queue_create("spotifyglass.outputs", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        if (!SGRebindImport("AudioUnitSetProperty", setProperty, (void **)&sg_setProperty) || !sg_setProperty) sg_setProperty = NULL;
        sg_reachable = SGRebindImport("AudioOutputUnitStart", startOutput, (void **)&sg_startOutput) && sg_startOutput;
        if (!sg_reachable) {
            sg_startOutput = NULL;
            sg_reachable = hookInline();
            if (!sg_reachable) SGLog(@"audio: Spotify's AudioOutputUnitStart could be neither rebound nor hooked, its output cannot be reached");
        } else {
            if (!SGRebindImport("AudioOutputUnitStop", stopOutput, (void **)&sg_stopOutput) || !sg_stopOutput) sg_stopOutput = AudioOutputUnitStop;
            if (!SGRebindImport("AudioComponentInstanceDispose", disposeUnit, (void **)&sg_dispose) || !sg_dispose) {
                sg_dispose = AudioComponentInstanceDispose;
                SGLog(@"audio: Spotify does not import AudioComponentInstanceDispose, a disposed output is not seen");
            }
        }
        if (!sg_setProperty) SGLog(@"redesign speed: Spotify's AudioUnitSetProperty could be neither rebound nor hooked, the menu offers pitch only");
        else SGMixerLimitInstall();
    });
}

BOOL SGPlayerWatchMusicOutput(SGPlayerOutputWatcher watcher) {
    rebind();
    pthread_mutex_lock(&sg_outputsLock);
    for (int i = 0; i < kMaxWatchers; i++) {
        if (sg_watchers[i]) continue;
        sg_watchers[i] = watcher;
        break;
    }
    pthread_mutex_unlock(&sg_outputsLock);
    return sg_reachable;
}

#pragma mark - Spotify's clock


%hook SPTPlayerState
- (double)playbackSpeed {
    double speed = %orig;
    float ours = loadFloat(&sg_speedBits);
    if (ours <= 0 || ours == 1 || sg_ownSpeedAsked) return speed;
    // The speed is this iPhone's sound's: another device plays the song at Spotify's.
    return playsElsewhere(self) ? speed : speed * ours;
}

- (double)position {
    if (sg_correcting || SGPlayerVoiceMade(self)) return %orig;
    sg_correcting = YES;
    double position = %orig;
    sg_correcting = NO;
    sg_spotifyPosition = position;
    // With the own clock off and not armed, nothing below is read: a report from before a speed change is
    // never compared (sg_speedChangedAt), so the many reads a second at normal speed stop here.
    BOOL counting = sg_clock.on || sg_clock.armed;
    if (position < 0 || !counting) return position;
    NSString *track = trackOf(self);
    double played = playedSeconds(), heard = heardSeconds();
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent(), stamp = self.timestamp.timeIntervalSinceReferenceDate;
    // Spotify's own, from the position it counted: Sing's positionAsOfTimestamp has its lead taken off, which
    // turning Sing on or off would show as a seek.
    double speed = self.isPaused ? 0 : self.playbackSpeed, asOf = position - (now - stamp) * speed;
    // Read before the lock, as Sing's readers may come back through this hook.
    double lead = leadOfState(self), held = heldLeadNow(), leftOut = SGPlayerSilenceLeftOut();
    os_unfair_lock_lock(&sg_clockLock);
    double source = sourceSpeed(self);
    BOOL seeked = NO;
    if (stamp > sg_lastReport.stamp) {
        if (sg_lastReport.stamp > sg_speedChangedAt) seeked = fabs(asOf - (sg_lastReport.asOf + (stamp - sg_lastReport.stamp) * sg_lastReport.speed + (leftOut - sg_lastReport.leftOut) * source)) > kSeekGap;
        sg_lastReport = (typeof(sg_lastReport)){stamp, asOf, speed, leftOut};
    }
    // Silent, Spotify's clock shows, and a report from the other device is no news to this one, whatever it says.
    BOOL counts = sg_clock.on && !sg_clock.silent, seekedAway = counts && seeked;
    // The song before, read after the one that plays now: no news either.
    if (counts && stamp < sg_lastReport.stamp && ![track isEqualToString:sg_clockTrack]) {
        os_unfair_lock_unlock(&sg_clockLock);
        return position;
    }
    if (seekedAway || (counts && ![track isEqualToString:sg_clockTrack])) {
        sg_clock = (typeof(sg_clock)){.armed = needsClock(), .played = -1};
    } else if (sg_clock.on && source != sg_clock.speed) {
        sg_clock.position += (heard - sg_clock.heard) * sg_clock.speed;
        sg_clock.heard = heard;
        sg_clock.speed = source;
    }
    if (sg_clock.on && (played != sg_clock.played || self.isPaused)) {
        if (sg_clock.silent && stamp > sg_clock.silent) {
            sg_clock = (typeof(sg_clock)){.armed = needsClock(), .played = -1};
        } else {
            sg_clock.silent = 0;
            sg_clock.played = played;
            sg_clock.playedAt = now;
        }
    } else if (sg_clock.on && !sg_clock.silent && now - MAX(sg_clock.playedAt, stamp) > kNoSound && stamp > sg_clock.playedAt - kNoSound) {
        sg_clock.silent = stamp;
    }
    if (!sg_clock.on && sg_clock.armed && stamp >= sg_clock.notBefore && (played != sg_clock.played || self.isPaused)) {
        sg_clock = (typeof(sg_clock)){.on = YES, .position = position - lead - (played - heard) * source, .heard = heard, .speed = source, .lead = held,
                                      .played = played, .playedAt = now};
        sg_clockTrack = track;
    }
    // Paused too: the paused report is as far behind. Heard is what was pulled less what Sing holds ahead of it.
    if (sg_clock.on && !sg_clock.silent) position = MAX(0, sg_clock.position + (heard - sg_clock.heard) * sg_clock.speed - (held - sg_clock.lead) + lead);
    os_unfair_lock_unlock(&sg_clockLock);
    if (seekedAway) SGLog(@"speed: Spotify moved to %.1f s without a seek here; its clock starts over", asOf);
    return position;
}
%end

%hook SPTEsperantoPlayer
- (id)seekTo:(double)position relative:(long long)relative options:(id)options creatorTimestampPositionMs:(double)creator {
    handBack();
    return %orig;
}
- (id)skipToNextTrackWithOptions:(id)options track:(id)track loggingParams:(id)params {
    handBack();
    return %orig;
}
- (id)skipToPreviousTrackWithOptions:(id)options track:(id)track loggingParams:(id)params {
    handBack();
    return %orig;
}
- (id)stop {
    handBack();
    return %orig;
}
%end

// Above 1.2x, unless SGMixerLimit.m reached Spotify's mixer limit, Spotify's core cannot keep up and stalls: the
// driver queue empties, the mixer hands over zeros and the core reports speed 0 at the place it stopped, then
// resumes from there (notes/speed-rebuffer.md). Its clock is right and the own one, which counted the zeros, is
// ahead. Each stall report hands the clock back to Spotify's, and the report that resumes starts it over at the
// right place.
@interface SGSpeedObserver : NSObject <SGPlayerStateObserver>
@end

@implementation SGSpeedObserver
- (void)playerStateDidChange:(SPTPlayerState *)state { songBegan(trackOf(state)); }
- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (!(needsClock() || sg_clock.on) || !state.isPlaying || state.isPaused) return;
    static SEL isBuffering;
    if (!isBuffering) isBuffering = NSSelectorFromString(@"isBuffering");
    BOOL buffering = [state respondsToSelector:isBuffering] && [[state valueForKey:@"isBuffering"] boolValue];
    // Any report after this one, not after now: on a busy phone the one that plays on is made before this one arrives.
    if (buffering || state.playbackSpeed == 0) rearmClock(state.timestamp.timeIntervalSinceReferenceDate + 0.001);
}
@end

%ctor {
    if (SGEnabled(SGKeyRememberSpeedPitch)) {
        sg_generalSpeed = sg_speedBefore = savedValue(kSavedSpeed, 1, 0.5f, 2);
        sg_generalSemitones = sg_semitonesBefore = sg_semitones = savedValue(kSavedPitch, 0, -12, 12);
        sg_speedWaits = sg_generalSpeed != 1;
    }
    storeFloat(&sg_speedBits, 1);
    storeFloat(&sg_gainBits, 1);
#if SG_DRIVER
    storeFloat(&sg_testGainBits, 1);
    SGPlayerSetTestGain(0);
#endif
    rebind();
    %init;
    SGRequireClasses(@[@"SPTPlayerState"]);
    dispatch_async(dispatch_get_main_queue(), ^{
        static SGSpeedObserver *observer;
        observer = [SGSpeedObserver new];
        SGAddPlayerStateObserver(observer);
    });
}

#if SG_DRIVER
bool SGPlayerAnchorRead(SGAnchorSample *latest, unsigned *dropped) {
    bool found = false;
    *dropped = 0;
    for (unsigned i = 0; i < kMaxOutputs; ++i) {
        SGAnchorSample sample;
        while (SGAnchorPop(&sg_outputs[i].anchor, &sample)) {
            if (!found || sample.host >= latest->host) *latest = sample;
            found = true;
        }
        *dropped += atomic_load_explicit(&sg_outputs[i].anchor.dropped, memory_order_relaxed);
    }
    return found;
}

double SGPlayerAnchorLatency(bool *engaged) {
    pthread_mutex_lock(&sg_buildLock);
    *engaged = atomic_load(&sg_engaged);
    SGTimePitch *unit = atomic_load(tapped() ? &sg_pull : &sg_inPlace);
    double latency = *engaged && unit ? SGTimePitchLatency(unit) : 0;
    pthread_mutex_unlock(&sg_buildLock);
    return latency;
}
#endif
