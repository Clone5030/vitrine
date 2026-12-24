// Vibrations > Music Haptics: the Taptic Engine playing along with the song, taps on the drums and a
// rumble under the bass, the way Apple Music's Music Haptics feels, worked out live from the sound.
//
// Spotify plays through Core Audio units of its own (AudioUnitDriver2 in the binary: converter, EQ, mixer
// and a RemoteIO output unit, started with AudioOutputUnitStart(_outputUnit)), with no Objective-C
// method between it and the unit, and it can run two such chains at once, one per sample rate. Shared/Player
// keeps them apart and names the music's output (SGPlayerMusicOutput), and that one gets a render notify:
// after each render, the buffer bound for the speaker is mixed to mono and handed to the analyzer
// (SGMusicAnalyzer.h) on the render thread, which puts what it hears into a ring of events. A notify stays on
// a unit that was the music's once and does nothing there, and a flag lets one render thread in at a time
// while the music moves between outputs, so the one analyzer never hears two outputs. That
// buffer is in the unit's output format, the hardware's, not the one Spotify hands the unit (in the simulator
// 48 kHz float with a buffer per channel, whatever the client: harness/audio-effects/sim, harness/haptics/sim),
// so the analyzer runs at the hardware's rate, and Shared/Player says when it changes. The render timestamp says when
// that buffer reaches the output; AVAudioSession's output latency (large over Bluetooth) is added, so
// a tap lands when its drum is heard. A thread of this file's own takes the events off the ring and
// schedules them with Core Haptics at those times: each hit a transient, the rumble one looping
// continuous event whose intensity follows the level. The strength scales both as they are played, and
// what Music Haptics follows leaves out the snares' taps (Bass) or the rumble (Beat) there too, so a change
// applies to the next event.
// The Vibrations page's preview asks for one kick, which the same thread plays at once through the same
// engine and strength, and while the page shows, each tap played is handed back to it for its rings.
//
// The rebinding and the notify are in place under either look, so the switch works at once; with it
// off the notify returns straight away. Nothing listens while Spotify is not the active app, since iOS
// plays no haptics for an app in the background, unless Everywhere is on and SpringBoard has answered
// (SGHapticRelay.h): then the same taps and levels are handed to SpringBoard at the moment each is to be felt,
// and Core Haptics is left alone until Spotify is in front again. Sound that is not Spotify's own output (Connect,
// AirPlay to another device, video) never passes the unit, and plays no haptics.
// Nothing listens either while In the Background (SystemMusicHaptics.x) is finding out whether iOS has a
// haptic track for the song, or has one named: iOS plays it in front of Spotify as well as behind it, so
// the two would double up. The switch is read again every time listening could start, not kept from
// launch, so this one is right whatever order the two came up in.
//
// Threading: the notify runs on the render thread and only touches atomics, the analyzer and the
// ring; the Core Haptics objects belong to the player thread; the switches, the settings and the app's
// state are set on the main thread.
#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreHaptics/CoreHaptics.h>
#import <mach/mach_time.h>
#import <os/lock.h>
#import <pthread.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Shared/AudioEffects/AudioEffects.h"
#import "Shared/Player/SpeedPitch.h"
#import "Haptics.h"
#import "SGMusicAnalyzer.h"
#import "SGHapticRelay.h"

// Core Haptics takes about this long from a scheduled time to the Taptic Engine's peak.
static const double kHapticLead = 0.012;
// A tap this late is left out rather than played off the beat.
static const double kLatestTap = 0.05;
// Taps are this strong at most, and the rumble this strong at its level's most, at a strength of 100%.
static const float kTapGain = 1, kRumbleGain = 1;
// The rumble starts over this level and stops once it has stayed under the other this long.
static const float kRumbleStart = 0.05f, kRumbleStop = 0.02f;
static const double kRumbleStopAfter = 0.3;
// A level closer than this to the last one sent is skipped, unless it moved by more than kRumbleStep.
static const double kRumbleInterval = 0.025;
static const float kRumbleStep = 0.08f;
static const NSTimeInterval kRumbleLength = 30;
// Without events for this long, or for this many IO buffers if that is longer, the rumble goes quiet (the
// output stopped rendering), and after the longer wait the engine is stopped.
static const double kQuietAfter = 0.1, kQuietAfterBuffers = 2.5, kEngineStopAfter = 5;
// An engine that would not start is not asked again for this long.
static const double kStartRetryAfter = 2;

enum { kRingSize = 1024, kMonoFrames = 4096 };

#pragma mark - shared between the threads

static atomic_bool sg_active, sg_systemCovers, sg_listening, sg_relay;
static atomic_uint sg_generation;
static atomic_uint_fast64_t sg_latencyBits;
static atomic_uint sg_lastFrames;
// The format of the buffers the notify gets: the rate, and the layout packed into one word so the render
// thread never reads half of a change (flags in the low 32 bits, then channels, then bytes per sample).
static atomic_uint_fast64_t sg_sampleRateBits, sg_layout;
static atomic_uint_fast64_t sg_skipped;   // renders whose buffers were not laid out as the format says
// The strength's factor and what is followed, set on the main thread, read on the player thread.
static atomic_uint_fast64_t sg_strengthBits;
static atomic_int sg_follows;
// A tap the Vibrations preview asked for, and whether it is watching the taps (SGMusicHapticsWatchTaps).
static atomic_bool sg_previewAsked, sg_watched;

static SGMusicEvent sg_ring[kRingSize];
static atomic_uint sg_head, sg_tail;   // head moved by the render thread, tail by the player thread
static dispatch_semaphore_t sg_wake;

static double sg_secondsPerTick;

static void storeDouble(atomic_uint_fast64_t *slot, double value) {
    uint64_t bits;
    memcpy(&bits, &value, sizeof bits);
    atomic_store(slot, bits);
}

static double loadDouble(atomic_uint_fast64_t *slot) {
    uint64_t bits = atomic_load(slot);
    double value;
    memcpy(&value, &bits, sizeof value);
    return value;
}

#pragma mark - the render thread

static SGMusicAnalyzer sg_analyzer;
static float sg_mono[kMonoFrames];

static void pushEvent(const SGMusicEvent *event, void *context) {
    unsigned head = atomic_load_explicit(&sg_head, memory_order_relaxed);
    unsigned tail = atomic_load_explicit(&sg_tail, memory_order_relaxed);
    if (head - tail >= kRingSize) return;
    sg_ring[head & (kRingSize - 1)] = *event;
    atomic_store_explicit(&sg_head, head + 1, memory_order_release);   // the event before the head that shows it
}

static inline float sampleAt(const void *data, UInt32 index, UInt32 bytes, BOOL isFloat, UInt32 fraction) {
    if (bytes == 4) {
        if (isFloat) return ((const float *)data)[index];
        int32_t value = ((const int32_t *)data)[index];
        return fraction ? (float)((double)value / (double)(1u << fraction)) : (float)(value / 2147483648.0);
    }
    return ((const int16_t *)data)[index] / 32768.0f;
}

// The hardware's format is float with a buffer per channel, but it is read rather than assumed (readFormat),
// and buffers not laid out the way it says are left alone rather than read as noise: the format read at the
// start can be a moment old.
static void hear(AudioUnitRenderActionFlags flags, const AudioTimeStamp *timestamp, UInt32 frames, const AudioBufferList *data) {
    if (flags & kAudioUnitRenderAction_OutputIsSilence) return;

    uint64_t layout = atomic_load_explicit(&sg_layout, memory_order_relaxed);
    UInt32 formatFlags = (UInt32)layout, channels = (UInt32)(layout >> 32) & 0xffff, bytes = (UInt32)(layout >> 48);
    BOOL isFloat = (formatFlags & kAudioFormatFlagIsFloat) != 0;
    BOOL split = (formatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    UInt32 fraction = (formatFlags & kLinearPCMFormatFlagsSampleFractionMask) >> kLinearPCMFormatFlagsSampleFractionShift;
    if ((bytes != 2 && bytes != 4) || channels < 1) return;
    BOOL fits = split ? data->mNumberBuffers == channels : data->mNumberBuffers == 1 && data->mBuffers[0].mNumberChannels == channels;
    for (UInt32 b = 0; fits && b < data->mNumberBuffers; b++) {
        fits = data->mBuffers[b].mData && data->mBuffers[b].mDataByteSize == frames * bytes * (split ? 1 : channels);
    }
    if (!fits) {
        atomic_fetch_add_explicit(&sg_skipped, 1, memory_order_relaxed);
        return;
    }

    double sampleRate = loadDouble(&sg_sampleRateBits);
    static double analyzedRate;
    static unsigned analyzedGeneration;
    unsigned generation = atomic_load_explicit(&sg_generation, memory_order_relaxed);
    if (sampleRate <= 0) return;
    if (sampleRate != analyzedRate || generation != analyzedGeneration) {
        SGMusicAnalyzerReset(&sg_analyzer, sampleRate, 1 / sg_secondsPerTick);
        analyzedRate = sampleRate;
        analyzedGeneration = generation;
    }
    atomic_store_explicit(&sg_lastFrames, frames, memory_order_relaxed);

    // The first two channels; a mono output is both.
    const void *left = data->mBuffers[0].mData, *right = split && channels > 1 ? data->mBuffers[1].mData : left;
    UInt32 stride = split ? 1 : channels, rightOffset = !split && channels > 1 ? 1 : 0;

    uint64_t hostTime = (timestamp->mFlags & kAudioTimeStampHostTimeValid) ? timestamp->mHostTime : mach_absolute_time();
    unsigned headBefore = atomic_load_explicit(&sg_head, memory_order_relaxed);
    // Rain or noise under the music would tap and rumble too.
    BOOL alone = frames <= kMonoFrames && SGAudioMusicAlone(timestamp->mHostTime, sg_mono, frames);
    for (UInt32 done = 0; done < frames;) {
        UInt32 count = MIN(frames - done, (UInt32)kMonoFrames);
        for (UInt32 i = 0; i < count && !alone; i++) {
            UInt32 at = (done + i) * stride;
            sg_mono[i] = 0.5f * (sampleAt(left, at, bytes, isFloat, fraction) + sampleAt(right, at + rightOffset, bytes, isFloat, fraction));
        }
        uint64_t chunkTime = hostTime + (uint64_t)(done / sampleRate / sg_secondsPerTick);
        SGMusicAnalyzerProcess(&sg_analyzer, sg_mono, count, chunkTime, pushEvent, NULL);
        done += count;
    }
    if (atomic_load_explicit(&sg_head, memory_order_relaxed) != headBefore) dispatch_semaphore_signal(sg_wake);
}

// Held while a render thread is in the analyzer, the mono lane or the ring, which have one writer. The music's
// output can move while the old one is still inside: the new one's buffer then goes unheard.
static atomic_flag sg_inNotify = ATOMIC_FLAG_INIT;

// `refCon` is the unit; only the music's output is heard.
static OSStatus rendered(void *refCon, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *timestamp, UInt32 bus,
                         UInt32 frames, AudioBufferList *data) {
    if (!(*flags & kAudioUnitRenderAction_PostRender) || bus != 0 || !data || !data->mNumberBuffers || !frames) return noErr;
    if (!atomic_load_explicit(&sg_listening, memory_order_relaxed) || refCon != SGPlayerMusicOutput()) return noErr;
    if (atomic_flag_test_and_set_explicit(&sg_inNotify, memory_order_acquire)) return noErr;
    hear(*flags, timestamp, frames, data);
    atomic_flag_clear_explicit(&sg_inNotify, memory_order_release);
    return noErr;
}

#pragma mark - the output unit

static NSString *fourCC(UInt32 code) {
    char text[5] = {(char)(code >> 24), (char)(code >> 16), (char)(code >> 8), (char)code, 0};
    return @(text);
}

static NSString *formatText(AudioStreamBasicDescription format) {
    if (format.mFormatID != kAudioFormatLinearPCM) return [NSString stringWithFormat:@"'%@'", fourCC(format.mFormatID)];
    return [NSString stringWithFormat:@"%.0f Hz, %u channels, %u-bit %@%@", format.mSampleRate, (unsigned)format.mChannelsPerFrame,
            (unsigned)format.mBitsPerChannel, (format.mFormatFlags & kAudioFormatFlagIsFloat) ? @"float" : @"integer",
            (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) ? @", a buffer per channel" : @", interleaved"];
}

// The format the notify's buffers are in: the RemoteIO unit's output side (element 0, output scope), the
// hardware's, not the one Spotify hands the unit (the input scope). A format the analyzer cannot read
// leaves the buffers alone.
static void readFormat(AudioUnit unit) {
    AudioStreamBasicDescription format = {0}, client = {0};
    UInt32 size = sizeof format;
    OSStatus status = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, &size);
    size = sizeof client;
    AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &client, &size);
    UInt32 bytes = format.mBitsPerChannel / 8;
    BOOL takes = status == noErr && format.mFormatID == kAudioFormatLinearPCM && format.mSampleRate > 0 && format.mChannelsPerFrame >= 1
                 && (bytes == 2 || bytes == 4) && ((format.mFormatFlags & kAudioFormatFlagIsFloat) || (format.mFormatFlags & kAudioFormatFlagIsSignedInteger));
    // Spotify starts its output again after every pause; the format is logged when it is not the last one.
    // Spotify's thread and a format change's may both be here.
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    static AudioStreamBasicDescription lastFormat, lastClient;
    static OSStatus lastStatus;
    static BOOL seen;
    os_unfair_lock_lock(&lock);
    BOOL changed = !seen || status != lastStatus || memcmp(&format, &lastFormat, sizeof format) || memcmp(&client, &lastClient, sizeof client);
    lastFormat = format;
    lastClient = client;
    lastStatus = status;
    seen = YES;
    os_unfair_lock_unlock(&lock);
    if (changed) {
        SGLog(@"music haptics: listening to Spotify's output at %@, from %@ Spotify hands it%@", formatText(format), formatText(client),
              takes ? @"" : [NSString stringWithFormat:@"; not a format the analyzer reads (status %d), nothing plays", (int)status]);
    }
    if (!takes) {
        atomic_store(&sg_layout, 0);
        return;
    }
    storeDouble(&sg_sampleRateBits, format.mSampleRate);
    atomic_store(&sg_layout, (uint64_t)format.mFormatFlags | (uint64_t)(format.mChannelsPerFrame & 0xffff) << 32 | (uint64_t)bytes << 48);
}

// The music's output started, changed or changed format (Shared/Player): its format read, the notify on it,
// and the analyzer started over, since what it held came from before.
static void listenTo(AudioUnit unit) {
    if (!unit) return;
    AudioUnitRemoveRenderNotify(unit, rendered, unit);
    readFormat(unit);
    atomic_fetch_add(&sg_generation, 1);
    OSStatus status = AudioUnitAddRenderNotify(unit, rendered, unit);
    if (status != noErr) SGLog(@"music haptics: the render notify could not be added (%d)", (int)status);
}

#pragma mark - the player thread

static CHHapticEngine *sg_engine;
static BOOL sg_engineRunning;
static atomic_bool sg_engineStopped;
static id<CHHapticAdvancedPatternPlayer> sg_rumble;
static BOOL sg_rumbling;
static double sg_rumbleSentAt, sg_quietSince;
static float sg_rumbleSent;

typedef struct {
    NSUInteger taps, late, levels;
    double leadSum, leadMin;
} Stats;
static Stats sg_stats;

static double hostSeconds(uint64_t ticks) {
    return ticks * sg_secondsPerTick;
}

static float strength(void) {
    return (float)loadDouble(&sg_strengthBits);
}

static BOOL handleEngineStopped(NSError *error) {
    BOOL interrupted = (error && (error.code == CHHapticErrorCodeEngineNotRunning ||
                                 error.code == CHHapticErrorCodeServerInterrupted));
    BOOL signaled = atomic_exchange(&sg_engineStopped, false);
    if (!interrupted && !signaled) return NO;
    sg_engineRunning = NO;
    sg_rumble = nil;
    sg_rumbling = NO;
    sg_quietSince = 0;
    return YES;
}

static void stopRumble(NSTimeInterval at) {
    sg_quietSince = 0;
    if (handleEngineStopped(nil) || !sg_rumbling) return;
    NSError *error = nil;
    if (![sg_rumble stopAtTime:at error:&error]) handleEngineStopped(error);
    sg_rumbling = NO;
}

static BOOL hasHaptics(void) {
    static BOOL supported;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        supported = CHHapticEngine.capabilitiesForHardware.supportsHaptics;
        if (!supported) SGLog(@"music haptics: this device has no Taptic Engine for Core Haptics");
    });
    return supported;
}

static BOOL startEngine(void) {
    static double retryAt;
    if (!hasHaptics()) return NO;
    NSError *error = nil;
    if (!sg_engine) {
        // Spotify's own session rather than a new one, and haptics only, so nothing touches its audio.
        sg_engine = [[CHHapticEngine alloc] initWithAudioSession:AVAudioSession.sharedInstance error:&error];
        if (!sg_engine) {
            SGLog(@"music haptics: no haptic engine: %@", SGErrorCode(error));
            return NO;
        }
        sg_engine.playsHapticsOnly = YES;
        sg_engine.autoShutdownEnabled = NO;
        sg_engine.stoppedHandler = ^(CHHapticEngineStoppedReason reason) {
            atomic_store(&sg_engineStopped, true);
            SGLog(@"music haptics: the engine stopped (reason %ld)", (long)reason);
        };
        sg_engine.resetHandler = ^{
            atomic_store(&sg_engineStopped, true);
            SGLog(@"music haptics: the engine was reset");
        };
    }
    handleEngineStopped(nil);
    if (sg_engineRunning) return YES;
    double now = hostSeconds(mach_absolute_time());
    if (now < retryAt) return NO;
    if (![sg_engine startAndReturnError:&error]) {
        retryAt = now + kStartRetryAfter;
        static int logged;
        if (logged++ < 3) SGLog(@"music haptics: the engine did not start: %@", SGErrorCode(error));
        return NO;
    }
    sg_engineRunning = YES;
    return YES;
}

static void stopEngine(void) {
    stopRumble(CHHapticTimeImmediate);
    sg_rumble = nil;
    if (sg_engineRunning) [sg_engine stopWithCompletionHandler:nil];
    sg_engineRunning = NO;
}

// When `hostTime`'s sound is heard, in the engine's clock; `lead` is how far ahead of now that is.
static NSTimeInterval engineTime(uint64_t hostTime, double *lead) {
    double now = hostSeconds(mach_absolute_time());
    double heard = hostSeconds(hostTime) + loadDouble(&sg_latencyBits) - kHapticLead;
    *lead = heard - now;
    return sg_engine.currentTime + MAX(0, *lead);
}

static CHHapticEventParameter *parameter(CHHapticEventParameterID identifier, float value) {
    return [[CHHapticEventParameter alloc] initWithParameterID:identifier value:value];
}

static void (^sg_watcher)(float intensity);   // main thread

static void tellWatcher(float intensity, double lead) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0, lead) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (sg_watcher) sg_watcher(intensity);
    });
}

static void playTap(const SGMusicEvent *event) {
    double lead;
    NSTimeInterval at = engineTime(event->hostTime, &lead);
    if (lead < -kLatestTap) {
        sg_stats.late++;
        return;
    }
    CHHapticEvent *hit = [[CHHapticEvent alloc] initWithEventType:CHHapticEventTypeHapticTransient parameters:@[
        parameter(CHHapticEventParameterIDHapticIntensity, MIN(1, event->intensity * kTapGain * strength())),
        parameter(CHHapticEventParameterIDHapticSharpness, event->sharpness),
    ] relativeTime:0];
    NSError *error = nil;
    CHHapticPattern *pattern = [[CHHapticPattern alloc] initWithEvents:@[hit] parameters:@[] error:&error];
    id<CHHapticPatternPlayer> player = pattern ? [sg_engine createPlayerWithPattern:pattern error:&error] : nil;
    if (!player || ![player startAtTime:at error:&error]) {
        static int logged;
        if (logged++ < 3) SGLog(@"music haptics: a tap did not play: %@", SGErrorCode(error));
        handleEngineStopped(error);
        return;
    }
    sg_stats.taps++;
    if (atomic_load_explicit(&sg_watched, memory_order_relaxed)) tellWatcher(event->intensity, lead);
    sg_stats.leadSum += lead;
    sg_stats.leadMin = sg_stats.taps == 1 ? lead : MIN(sg_stats.leadMin, lead);
}

// The preview's kick: a tap at the strength a full kick plays at, and under it a moment of the rumble unless
// only the beat is followed, both now rather than when a sound is heard.
static void playPreview(BOOL rumbles) {
    NSMutableArray<CHHapticEvent *> *events = [NSMutableArray arrayWithObject:[[CHHapticEvent alloc] initWithEventType:CHHapticEventTypeHapticTransient parameters:@[
        parameter(CHHapticEventParameterIDHapticIntensity, MIN(1, kTapGain * strength())),
        parameter(CHHapticEventParameterIDHapticSharpness, 0.4f),
    ] relativeTime:0]];
    if (rumbles) {
        [events addObject:[[CHHapticEvent alloc] initWithEventType:CHHapticEventTypeHapticContinuous parameters:@[
            parameter(CHHapticEventParameterIDHapticIntensity, MIN(1, 0.5f * kRumbleGain * strength())),
            parameter(CHHapticEventParameterIDHapticSharpness, 0),
        ] relativeTime:0.02 duration:0.22]];
    }
    NSError *error = nil;
    CHHapticPattern *pattern = [[CHHapticPattern alloc] initWithEvents:events parameters:@[] error:&error];
    id<CHHapticPatternPlayer> player = pattern ? [sg_engine createPlayerWithPattern:pattern error:&error] : nil;
    if (!player || ![player startAtTime:CHHapticTimeImmediate error:&error]) {
        SGLog(@"music haptics: the preview did not play: %@", SGErrorCode(error));
        handleEngineStopped(error);
    }
}

static void playLevel(const SGMusicEvent *event) {
    sg_stats.levels++;
    double lead;
    NSTimeInterval at = engineTime(event->hostTime, &lead);
    double heard = hostSeconds(event->hostTime);
    // Whether it rumbles is decided at 100%, so the strength changes how hard, not how often.
    float level = MIN(1, event->intensity * kRumbleGain);
    float played = MIN(1, level * strength());

    if (level < kRumbleStop) {
        if (!sg_quietSince) sg_quietSince = heard;
        if (heard - sg_quietSince >= kRumbleStopAfter) stopRumble(at);
    } else {
        sg_quietSince = 0;
    }
    if (!sg_rumbling && level < kRumbleStart) return;
    if (sg_rumbling && heard - sg_rumbleSentAt < kRumbleInterval && fabsf(level - sg_rumbleSent) < kRumbleStep) return;

    NSError *error = nil;
    if (!sg_rumble) {
        // Sharpness 0 under a control that adds the level's own.
        CHHapticEvent *hum = [[CHHapticEvent alloc] initWithEventType:CHHapticEventTypeHapticContinuous parameters:@[
            parameter(CHHapticEventParameterIDHapticIntensity, 1),
            parameter(CHHapticEventParameterIDHapticSharpness, 0),
        ] relativeTime:0 duration:kRumbleLength];
        CHHapticPattern *pattern = [[CHHapticPattern alloc] initWithEvents:@[hum] parameters:@[] error:&error];
        sg_rumble = pattern ? [sg_engine createAdvancedPlayerWithPattern:pattern error:&error] : nil;
        sg_rumble.loopEnabled = YES;
        if (!sg_rumble) {
            static int logged;
            if (logged++ < 3) SGLog(@"music haptics: no rumble: %@", SGErrorCode(error));
            handleEngineStopped(error);
            return;
        }
    }
    NSArray<CHHapticDynamicParameter *> *controls = @[
        [[CHHapticDynamicParameter alloc] initWithParameterID:CHHapticDynamicParameterIDHapticIntensityControl value:played relativeTime:0],
        [[CHHapticDynamicParameter alloc] initWithParameterID:CHHapticDynamicParameterIDHapticSharpnessControl value:event->sharpness relativeTime:0],
    ];
    if (!sg_rumbling) {
        [sg_rumble sendParameters:controls atTime:CHHapticTimeImmediate error:nil];
        if (![sg_rumble startAtTime:at error:&error]) {
            static int logged;
            if (logged++ < 3) SGLog(@"music haptics: the rumble did not start: %@", SGErrorCode(error));
            handleEngineStopped(error);
            sg_rumble = nil;
            return;
        }
        sg_rumbling = YES;
    } else {
        if (![sg_rumble sendParameters:controls atTime:at error:&error]) handleEngineStopped(error);
    }
    sg_rumbleSentAt = heard;
    sg_rumbleSent = level;
}

#pragma mark - SpringBoard, Everywhere

// Posts are made on this queue at the time each is to be felt, the way the engine is told the time to play.
static dispatch_queue_t relayQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("spotifyglass.music-haptics.relay",
                                      dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    });
    return queue;
}

// How far ahead of now `hostTime`'s sound is heard.
static double leadOf(uint64_t hostTime) {
    return hostSeconds(hostTime) + loadDouble(&sg_latencyBits) - kHapticLead - hostSeconds(mach_absolute_time());
}

static void relayAt(double lead, void (^post)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0, lead) * NSEC_PER_SEC)), relayQueue(), post);
}

static void relayTap(const SGMusicEvent *event) {
    double lead = leadOf(event->hostTime);
    if (lead < -kLatestTap) {
        sg_stats.late++;
        return;
    }
    float intensity = MIN(1, event->intensity * kTapGain * strength()), sharpness = event->sharpness;
    relayAt(lead, ^{ SGHapticRelayTap(intensity, sharpness); });
    sg_stats.taps++;
}

// The rumble's level as playLevel decides it, started, followed and stopped by the same thresholds.
static void relayLevel(const SGMusicEvent *event) {
    sg_stats.levels++;
    double lead = leadOf(event->hostTime);
    double heard = hostSeconds(event->hostTime);
    float level = MIN(1, event->intensity * kRumbleGain);
    float played = MIN(1, level * strength());
    if (level < kRumbleStop) {
        if (!sg_quietSince) sg_quietSince = heard;
        if (sg_rumbling && heard - sg_quietSince >= kRumbleStopAfter) {
            sg_rumbling = NO;
            relayAt(lead, ^{ SGHapticRelayRumble(0); });
        }
    } else {
        sg_quietSince = 0;
    }
    if (!sg_rumbling && level < kRumbleStart) return;
    if (sg_rumbling && heard - sg_rumbleSentAt < kRumbleInterval && fabsf(level - sg_rumbleSent) < kRumbleStep) return;
    sg_rumbling = YES;
    sg_rumbleSentAt = heard;
    sg_rumbleSent = level;
    // SGHapticRelayRumble posts a level that has not changed only as its keepalive, so a steady rumble keeps being heard.
    relayAt(lead, ^{ SGHapticRelayRumble(played); });
}

static void relayQuiet(void) {
    sg_rumbling = NO;
    dispatch_async(relayQueue(), ^{ SGHapticRelayRumble(0); });
}

static void report(void) {
    static double lastReport;
    static int reports;
    double now = hostSeconds(mach_absolute_time());
    if (!lastReport) lastReport = now;
    if (now - lastReport < 30 || reports >= 4 || !sg_stats.levels) return;
    lastReport = now;
    reports++;
    SGLog(@"music haptics: %lu taps (%lu too late), lead %.0f ms on average and %.0f ms at the least, %lu levels, rumble %@, buffers of %u frames at %.0f Hz (%llu skipped), output latency %.0f ms, strength %.0f%%, follows %d",
          (unsigned long)sg_stats.taps, (unsigned long)sg_stats.late, sg_stats.taps ? sg_stats.leadSum / sg_stats.taps * 1000 : 0, sg_stats.leadMin * 1000,
          (unsigned long)sg_stats.levels, sg_rumbling ? @"on" : @"off", atomic_load(&sg_lastFrames), loadDouble(&sg_sampleRateBits),
          (unsigned long long)atomic_load(&sg_skipped), loadDouble(&sg_latencyBits) * 1000, strength() * 100, atomic_load(&sg_follows));
    sg_stats = (Stats){0};
}

static double quietAfter(void) {
    double rate = loadDouble(&sg_sampleRateBits);
    double buffer = rate > 0 ? atomic_load(&sg_lastFrames) / rate : 0;
    return MAX(kQuietAfter, kQuietAfterBuffers * buffer);
}

static void *playerLoop(void *unused) {
    pthread_setname_np("spotifyglass.music-haptics");
    double lastEvent = 0;
    BOOL idle = YES, relayed = NO;
    for (;;) {
        dispatch_time_t wait = idle ? DISPATCH_TIME_FOREVER : dispatch_time(DISPATCH_TIME_NOW, (int64_t)(quietAfter() * NSEC_PER_SEC));
        dispatch_semaphore_wait(sg_wake, wait);
        @autoreleasepool {
            double now = hostSeconds(mach_absolute_time());
            if (!atomic_load(&sg_listening)) {
                atomic_store(&sg_previewAsked, false);
                atomic_store(&sg_tail, atomic_load(&sg_head));
                stopEngine();
                if (relayed) relayQuiet();
                relayed = NO;
                idle = YES;
                continue;
            }
            SGMusicFollows follows = (SGMusicFollows)atomic_load(&sg_follows);
            BOOL rumbles = follows != SGMusicFollowsBeat, snares = follows != SGMusicFollowsBass;
            // Spotify behind another app with Everywhere on: SpringBoard plays, the engine (which iOS has stopped) rests.
            BOOL relay = atomic_load(&sg_relay);
            if (relay != relayed) {
                if (relay) stopEngine();
                else relayQuiet();
                relayed = relay;
            }
            if (relay) {
                atomic_store(&sg_previewAsked, false);
                if (!rumbles && sg_rumbling) relayQuiet();
                unsigned head = atomic_load(&sg_head), tail = atomic_load(&sg_tail);
                BOOL any = tail != head;
                for (; tail != head; tail++) {
                    SGMusicEvent event = sg_ring[tail & (kRingSize - 1)];
                    if (event.kind == SGMusicEventLevel) {
                        if (rumbles) relayLevel(&event);
                    } else if (event.kind == SGMusicEventKick || snares) {
                        relayTap(&event);
                    }
                }
                atomic_store(&sg_tail, head);
                if (any) {
                    lastEvent = now;
                    idle = NO;
                }
                if (now - lastEvent >= quietAfter() && sg_rumbling) relayQuiet();
                if (now - lastEvent >= kEngineStopAfter) idle = YES;
                report();
                continue;
            }
            if (!rumbles) stopRumble(CHHapticTimeImmediate);
            BOOL any = NO;
            if (atomic_exchange(&sg_previewAsked, false) && startEngine()) {
                playPreview(rumbles);
                any = YES;
            }
            unsigned head = atomic_load(&sg_head), tail = atomic_load(&sg_tail);
            if (tail != head && startEngine()) {
                for (; tail != head && !handleEngineStopped(nil) && sg_engineRunning; tail++) {
                    SGMusicEvent event = sg_ring[tail & (kRingSize - 1)];
                    if (event.kind == SGMusicEventLevel) {
                        if (rumbles) playLevel(&event);
                    } else if (event.kind == SGMusicEventKick || snares) {
                        playTap(&event);
                    }
                }
                any = YES;
            }
            atomic_store(&sg_tail, head);
            if (any) {
                lastEvent = now;
                idle = NO;
                report();
                continue;
            }
            if (now - lastEvent >= quietAfter()) stopRumble(CHHapticTimeImmediate);
            if (now - lastEvent >= kEngineStopAfter) {
                stopEngine();
                idle = YES;
            }
        }
    }
    return NULL;
}

#pragma mark - the switch and the app

static void readLatency(void) {
    AVAudioSession *session = AVAudioSession.sharedInstance;
    storeDouble(&sg_latencyBits, session.outputLatency);
    static int logged;
    if (logged++ < 6) SGLog(@"music haptics: output latency %.0f ms, IO buffer %.0f ms, route %@", session.outputLatency * 1000, session.IOBufferDuration * 1000, session.currentRoute.outputs.firstObject.portType);
}

static BOOL everywhere(void) {
    return SGFlag(SGKeyMusicHapticsEverywhere, NO) && SGHapticRelayAvailable();
}

static void updateListening(void) {
    BOOL active = atomic_load(&sg_active);
    BOOL relay = !active && everywhere() && !SGHapticRelayQuiet();
    // In front, a device with no Taptic Engine has nothing to play, so the analyzer stays off.
    BOOL listening = SGMusicHapticsOn() && (relay || (active && hasHaptics())) && !atomic_load(&sg_systemCovers);
    BOOL relayChanged = atomic_exchange(&sg_relay, relay) != relay;
    if (atomic_exchange(&sg_listening, listening) == listening) {
        if (relayChanged && sg_wake) dispatch_semaphore_signal(sg_wake);
        return;
    }
    if (listening) {
        atomic_fetch_add(&sg_generation, 1);
        readLatency();
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            pthread_attr_t attributes;
            pthread_attr_init(&attributes);
            pthread_attr_set_qos_class_np(&attributes, QOS_CLASS_USER_INTERACTIVE, 0);
            pthread_t thread;
            pthread_create(&thread, &attributes, playerLoop, NULL);
            pthread_attr_destroy(&attributes);
        });
    }
    dispatch_semaphore_signal(sg_wake);
}

void SGMusicHapticsSetSystemCovers(BOOL covers) {
    if (atomic_exchange(&sg_systemCovers, covers) == covers || !sg_wake) return;
    if (SGMusicHapticsOn()) SGLog(@"music haptics: %@", covers ? @"iOS's own covers this song, standing down" : @"iOS's own does not play this song, playing along");
    updateListening();
    [NSNotificationCenter.defaultCenter postNotificationName:SGSystemMusicHapticsChangedNotification object:nil];
}

BOOL SGMusicHapticsSystemCovers(void) { return atomic_load(&sg_systemCovers); }

static void readSettings(void) {
    storeDouble(&sg_strengthBits, SGHapticsStrength(SGKeyMusicStrength));
    atomic_store(&sg_follows, (int)SGMusicHapticsFollows());
}

void SGMusicHapticsRelayQuietChanged(void) {
    // The relay watches the lock also when the %ctor stopped early (Spotify's output out of reach), with no sg_wake.
    if (!sg_wake) return;
    updateListening();
}

void SGMusicHapticsSettingsChanged(void) {
    if (!sg_wake) return;
    readSettings();
    // A rumble that is not to play any more stops now rather than with the next event.
    dispatch_semaphore_signal(sg_wake);
}

void SGMusicHapticsPreview(void) {
    if (!sg_wake || !atomic_load(&sg_listening)) return;
    atomic_store(&sg_previewAsked, true);
    dispatch_semaphore_signal(sg_wake);
}

void SGMusicHapticsWatchTaps(void (^watcher)(float intensity)) {
    sg_watcher = [watcher copy];
    atomic_store(&sg_watched, watcher != nil);
}

%ctor {
    SGMigrateMusicHaptics();
    SGMigrateKey(SGKeyMusicStrengthWas, SGKeyMusicStrength);
    SGMigrateKey(SGKeyMusicFollowsWas, SGKeyMusicFollows);
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    sg_secondsPerTick = (double)timebase.numer / timebase.denom / 1e9;
    if (!SGPlayerWatchMusicOutput(listenTo)) {
        SGLog(@"music haptics: Spotify's output cannot be reached, Music Haptics is inactive");
        return;
    }
    sg_wake = dispatch_semaphore_create(0);
    readSettings();
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    // posted on main: HapticsSettings.m posts it from the Vibrations page's switches, whose actions UIKit runs on main.
    [center addObserverForName:SGMusicHapticsSwitchesChangedNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        updateListening();
    }];
    // posted on main: SGHapticRelay.m posts it from a notify_register_dispatch handler on the main queue.
    [center addObserverForName:SGHapticRelayAvailableNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        updateListening();
    }];
    SGHapticRelayAsk();
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        atomic_store(&sg_active, true);
        updateListening();
    }];
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        atomic_store(&sg_active, false);
        updateListening();
    }];
    // Posted on the audio session's thread: a main-queue observer would make it wait for main (AGENTS.md).
    [center addObserverForName:AVAudioSessionRouteChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (atomic_load(&sg_listening)) readLatency();
        });
    }];
}
