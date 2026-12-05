// Sing on Spotify's sound (Sing.h): the engine put between Spotify's mixer and its output, the voice model
// loaded while the mic is on, Spotify's clock and seeks kept true to what plays, the heat, and what Sing is
// doing for the button and the page.
//
// The engine sits in the chain Speed and pitch takes over (Shared/Player/SpeedPitch.x): its stage is handed
// the mixer's pull, so the engine can pull the mixer ahead of what plays. It takes Spotify's sound as Spotify
// hands it to the music's output, whose format this file reads each time Shared/Player says that output changed,
// started again or changed format (SGPlayerWatchMusicOutput; voice search's unit or a second chain's is not the
// music's): Sing needs it at the model's 44.1 kHz, float, a buffer per channel, two channels, and otherwise passes
// it as it is. A new output or a new format drops the sound held ahead, which was in the old one.
//
// The lead is sound Spotify's decoder has handed over and the speaker has not played yet, and Spotify's clock
// counts what the decoder handed over when the player reports. -[SPTPlayerState position] is [self
// positionAsOfTimestamp] run on by the time since [self timestamp] (disassembly at 0x1057735ec, its -1 kept for no
// position), and the player reports on a change (a seek, a pause, a track), not as it plays. So what is heard is the
// reported position less the lead held when that line of the clock began, less what was dropped since, and not
// less the lead now: a lead filling after a report does not move what is heard, and taking it off lagged the lyrics
// by it. A state stamped again on the same line (the same position run on at the same speed) is the same report, so
// the lead is looked up by the line, not by the state's stamp (SGSingLeadOf). positionAsOfTimestamp and position are
// hooked to take that off: the scrubber, the lyrics, the Live Activity and the lock screen follow what is heard. Run on
// (position), the lead comes off after running on and never below 0: the next track is reported as its first frames
// are handed over, with the last one's end still held, and its clock holds at 0 until that end has played rather than
// running on from the title change. A seek, a
// skip or a stop drops the lead (-[SPTEsperantoPlayer seekTo:...] and skipTo...TrackWithOptions:track:loggingParams:
// in the binary's method list, each returning Spotify's own result for the command; the shorter skips are
// trampolines into those two through objc_msgSend, 0x1096da9e4-0x1096daa08), and so does a track changing well
// before the last one ended: something new was played. The next track in the queue coming up to 12 s early is
// crossfade, which keeps it. Until a seek or a skip lands (Spotify reports the target or the new track, or 5 s pass)
// nothing is read ahead, as Spotify's mixer still hands over what came before it; and on the queue's last track the
// lead drains a second before Spotify's decoder reaches the end, where Spotify may stop its output with it held
// (SGSingEngineSetLeadCap).
//
// The model is loaded by SGSingLoader.m, only while Spotify is active and the mic is on, and kept a minute after the
// mic goes off: a CPU copy, then on Automatic a Neural Engine copy beside it, which runs the windows once it is in. From the thermal state Serious up the engine is held, plays the song as it is and lets the model go,
// unless Ignore heat warnings is on; it loads again once the iPhone is back at Fair. The model is what heats it, so
// Sing does not keep a hot iPhone hot. A model that falls 8 s behind stops Sing for the rest of the song, which then
// plays as it is; Sing tries again with the next track, when the iPhone cools or when Runs on changes, and stays
// stopped after three in a row with no song kept up. While the Neural Engine copy loads (its first compile among
// them), the CPU's falling behind counts for none of that: the song plays with what vocals are in.
// With the vocals as sung, Spatial voice off and the Sing page's lines not on screen, what Sing plays is the song
// itself, so it rests: the engine is held as for the heat and the model kept a minute as for a mic switched off.
// Whenever Sing does not separate (stopped, held, resting, standing aside), the engine plays the sound it holds ahead
// on as it is, dry, and the clock stays corrected for it: letting it go mid-song would skip that much of the song.
// It goes where nothing heard is lost: a seek, a skip, Spotify's output stopping, or a pause, where Spotify is
// seeked back to what was heard (SGSingTrackWatcher), as it is when the headphones it played on go.
//
// Sing stands aside, the model kept, over AirPlay, for what is not a song, and while Spotify plays but its output has
// not rendered for 3 s (another device plays, through Connect). An interruption (a call, Siri, another app's audio)
// holds the worker and keeps the model and the lead for when Spotify plays again, until iOS says it ended or the sound
// comes back; Spotify decides whether it resumes.
//
// Spatial voice listens to Shared/HeadGestures' motion (the app's one CMHeadphoneMotionManager) while Sing is
// on and Spotify plays, and hands the engine the head's yaw off a front that follows where the head points (Back in front,
// 5 s unless set), so the voice drifts back ahead of a head that stays turned and the attitude's own drift never carries
// it off. With no motion (no such headphones, Motion & Fitness not allowed) the voice stays ahead. iOS's own
// spatial audio on the route already holds the whole song in place, so spatial voice stands down for it.
//
// Threading: the stage on the render thread; Spotify starts its output on a thread of its own; the head's
// motion on HeadGestures' queue; the rest main.
#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreML/CoreML.h>
#import <MediaPlayer/MediaPlayer.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <pthread.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Shared/HeadGestures/HeadGestures.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"
#import "Sing.h"
#import "SGSingEngine.h"
#import "SGSingKaraoke.h"
#import "SGSingLoader.h"
#import "SGSingSeparator.h"

#if SG_DRIVER
// Test builds only: a stand-in for the voice model that hands every window back as all vocals, as harness/sing's does,
// with no model and no heat. The engine reads ahead and builds its lead as it would, and Spatial voice places the
// whole song, so the clock, the lead and the placing can be checked on a phone too hot for the model.
// pref --key spotifyglass.sing.devStandIn --value 1, then a relaunch.
@interface SGSingWholeSeparator : SGSingSeparator
@end

@implementation SGSingWholeSeparator
- (BOOL)separateLeft:(const float *)left right:(const float *)right vocalsLeft:(float *)vocalsLeft vocalsRight:(float *)vocalsRight error:(NSError **)error {
    memcpy(vocalsLeft, left, kSGSingWindowFrames * sizeof(float));
    memcpy(vocalsRight, right, kSGSingWindowFrames * sizeof(float));
    return YES;
}
@end

static SGSingSeparator *standIn(void) {
    static SGSingSeparator *separator;
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        on = SGFlag(@"spotifyglass.sing.devStandIn", NO);
        if (on) separator = [[SGSingWholeSeparator alloc] initWithModel:nil];
        if (on) SGLog(@"sing: STAND-IN: every window is all vocals, no model and no heat hold");
    });
    return separator;
}
#else
static SGSingSeparator *standIn(void) {
    return nil;
}
#endif

// The separator the engine runs: the loader's, or a test build's stand-in.
static SGSingSeparator *separatorNow(void) {
    return standIn() ?: SGSingLoaderSeparator();
}

// The vocals' level until one is chosen: down to a guide.
static const float kDefaultLevel = 0.15f;
// How often what Sing is doing is read while the mic is on.
static const NSTimeInterval kWatchEvery = 0.5;
// A track that changes within this many seconds of the last track's end (plus a watch step) has been reached, not jumped to.
static const double kEndSlack = 2;
// Spotify playing with its music output silent this long: it plays on another device.
static const NSTimeInterval kNoOutputFor = 3;

static _Atomic(SGSingEngine *) sg_engine;   // made the first time the mic is on, never freed
static atomic_bool sg_formatTaken;          // Spotify's output is in a format Sing takes
static atomic_bool sg_staged;               // the stage has run: Spotify's sound comes through the chain
static atomic_bool sg_formatRefused;        // the stage was handed buffers it does not take
static atomic_bool sg_outputStarted;        // Spotify has started or connected the music's output
static atomic_bool sg_rendered;             // the stage ran since tick last looked
static BOOL sg_outputReachable;             // Shared/Player watches the music's output for Sing

#pragma mark - the render thread

typedef struct {
    SGPlayerPull pull;
    void *context;
} ChainPull;

static OSStatus pullChain(void *context, UInt32 frames, float *left, float *right, UInt32 *sounding) {
    ChainPull *chain = context;
    struct { AudioBufferList list; AudioBuffer second; } buffers = {{2, {{1, frames * 4, left}}}, {1, frames * 4, right}};
    return chain->pull(chain->context, frames, &buffers.list, sounding);
}

#if SG_DRIVER
static atomic_bool sg_anchorStageActive;
BOOL SGSingAnchorStageActive(void) { return atomic_load(&sg_anchorStageActive); }
#endif

static void debugEvent(NSString *text);   // the Karaoke page's debug report, further down
static void flush(NSString *why);   // further down
static void dropLead(NSString *why, SPTPlayerState *state);   // further down

static OSStatus stage(UInt32 frames, AudioBufferList *data, SGPlayerPull pull, void *context) {
    SGSingEngine *engine = atomic_load_explicit(&sg_engine, memory_order_acquire);
    #if SG_DRIVER
    atomic_store(&sg_anchorStageActive, false);
    #endif
    if (!engine) return pull(context, frames, data, NULL);
    atomic_store_explicit(&sg_staged, true, memory_order_relaxed);
    atomic_store_explicit(&sg_rendered, true, memory_order_relaxed);
    BOOL takes = atomic_load_explicit(&sg_formatTaken, memory_order_relaxed) && data->mNumberBuffers == 2;
    for (UInt32 b = 0; takes && b < 2; b++) {
        takes = data->mBuffers[b].mData && data->mBuffers[b].mNumberChannels == 1 && data->mBuffers[b].mDataByteSize == frames * sizeof(float);
    }
    if (!takes) {
        atomic_store_explicit(&sg_formatRefused, true, memory_order_relaxed);
        return pull(context, frames, data, NULL);
    }
    #if SG_DRIVER
    atomic_store(&sg_anchorStageActive, true);
    #endif
    ChainPull chain = {pull, context};
    return SGSingEngineRender(engine, frames, data->mBuffers[0].mData, data->mBuffers[1].mData, pullChain, &chain);
}

#pragma mark - Spotify's audio thread

// Under Shared/Player's lock, one call at a time: the last output and format seen are this function's own.
static void musicOutputChanged(AudioUnit output) {
    static AudioUnit last;
    static AudioStreamBasicDescription lastFormat;
    AudioStreamBasicDescription format = {0};
    BOOL known = output && SGPlayerMusicClientFormat(&format);
    atomic_store_explicit(&sg_outputStarted, output != NULL, memory_order_relaxed);
    BOOL takes = known && format.mFormatID == kAudioFormatLinearPCM && format.mSampleRate == kSGSingRate
                 && format.mChannelsPerFrame == 2 && format.mBitsPerChannel == 32 && (format.mFormatFlags & kAudioFormatFlagIsFloat)
                 && (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved);
    BOOL changed = output != last || memcmp(&format, &lastFormat, sizeof format) != 0;
    last = output;
    lastFormat = format;
    // The sound held ahead is the old output's or the old format's: dropped before the next render plays any of it.
    SGSingEngine *engine = atomic_load_explicit(&sg_engine, memory_order_acquire);
    if (changed && engine) {
        SGSingEngineFlush(engine);
        debugEvent(@"flush: Spotify's music output or its format changed");
    }
    if (takes != atomic_exchange(&sg_formatTaken, takes) || (changed && !takes)) {
        SGLog(@"sing: Spotify hands the music's output %.0f Hz, %u channels, %u bits, flags 0x%x: %@", format.mSampleRate,
              (unsigned)format.mChannelsPerFrame, (unsigned)format.mBitsPerChannel, (unsigned)format.mFormatFlags,
              takes ? @"Sing takes it" : output ? @"not a format Sing takes, its sound passes as it is" : @"no music output now");
    }
}

#pragma mark - the model

static NSString *sg_setupError;   // the engine could not be made
static NSString *sg_stopped;      // why Sing stopped by itself, with the switch still on
static NSString *sg_refused;      // why Sing stands aside for what plays now (AirPlay, not a song); clears by itself

// What stopped it. Falling behind tries again with the next track, when the iPhone cools or when Runs on changes;
// a memory warning with the next track once there is room for the model; this many falls behind in a row, with no
// song kept up between them, stay stopped until the switch goes off and on, so a phone that can never keep up does
// not start and give up all day.
typedef NS_ENUM(NSInteger, SGSingStop) { SGSingStopNone, SGSingStopBehind, SGSingStopMemory, SGSingStopForGood };
static SGSingStop sg_stopKind;
static const int kGiveUpsKept = 3;
static int sg_giveUps;            // falls behind since a song was last kept up
static BOOL sg_sangThisTrack;     // the vocals were down at some point of the track playing

// AirPlay's delay changes as it plays, Spotify playing on another device leaves this iPhone nothing to take the vocals
// from, nor does a podcast or an ad: Sing stands aside, the song plays as it is, and the model is kept for when it can
// run again. Whether that changed.
static NSString *const kOverAirPlay = @"Karaoke does not run over AirPlay, whose delay changes as it plays, so the song plays as it is.";
static NSString *const kElsewhere = @"Spotify plays, but this iPhone has not played any of it for 3 s (it plays on another device), and Karaoke works on "
                                    @"what this iPhone plays itself. It starts once the song plays here.";
static NSString *const kNotASong = @"Karaoke turns down the vocals of songs, and what plays now is not one, so it plays as it is.";
static BOOL sg_elsewhere;         // Spotify plays and its music output has not rendered for 3 s (tick)
static BOOL readRefusal(void) {
    NSString *refused = nil;
    for (AVAudioSessionPortDescription *port in AVAudioSession.sharedInstance.currentRoute.outputs) {
        if ([port.portType isEqualToString:AVAudioSessionPortAirPlay]) refused = kOverAirPlay;
    }
    if (!refused && sg_elsewhere) refused = kElsewhere;
    NSString *uri = SGURIString(SGPlayerState().track.URI);
    if (!refused && uri && ![uri hasPrefix:@"spotify:track:"] && ![uri hasPrefix:@"spotify:local:"]) refused = kNotASong;
    if (refused == sg_refused || [refused isEqualToString:sg_refused]) return NO;
    sg_refused = refused;
    SGLog(@"sing: %@", refused ?: @"runs again: what plays is a song, on this iPhone, not over AirPlay");
    return YES;
}
static BOOL sg_hot;
static BOOL sg_active;            // Spotify is the active app: the only time a load starts
static BOOL sg_interrupted;       // a call, Siri or another app's audio holds the session: the worker is held
static CFAbsoluteTime sg_interruptedAt;

static void announce(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGSingChangedNotification object:nil];
}

// Runs on: Automatic or CPU only. Automatic is a Neural Engine copy beside the CPU's, on an iPhone with a Neural Engine
// (A12 on): on an iPhone 15 Pro it takes 231-325 ms a window there, against 632-723 ms on the CPU (which keeps up,
// warmer). Once that copy has failed to load, warm up or run a window in this launch, Automatic is the CPU's alone
// until Spotify is opened again or Runs on changes (falling behind is not a failure: that is the budget's, as on any
// copy). A copy past its deadline is not remembered as failed: Core ML carries on compiling a load given up on and
// keeps the result, so the next launch may load it at once.
// The iOS, the app's bundle and the model's folder the Neural Engine copy last loaded on and from: Core ML has kept its
// compiled form, so it loads in seconds. An install moves the bundle (device 2026-10-07: 48-65 s again after each).
static NSString *const kNeuralReadyOn = @"spotifyglass.sing.neuralReadyOn";
static NSString *sg_neuralFailed;   // why the Neural Engine copy is not used for the rest of this launch

static NSString *osBuild(void) {
    return NSProcessInfo.processInfo.operatingSystemVersionString;
}

static NSInteger runsOn(void) {
    return SGInt(SGKeySingComputeUnits, 0);
}

static NSString *runsOnName(void) {
    return SGSingComputeUnitNames()[runsOn() == 1];
}

static BOOL hasNeuralEngine(void) {
    static int has = -1;
    if (has < 0) {
        has = 0;
        if (@available(iOS 17.0, *)) {
            for (id<MLComputeDeviceProtocol> device in MLAllComputeDevices()) {
                if ([device isKindOfClass:MLNeuralEngineComputeDevice.class]) has = 1;
            }
        }
    }
    return has;
}

// Runs on is Automatic, the iPhone has a Neural Engine, its copy has not failed in this launch, and the model is not the
// old one, which the Neural Engine does not run.
static BOOL neuralWanted(void) {
    return runsOn() != 1 && hasNeuralEngine() && !sg_neuralFailed && !SGSingModelUpdateAvailable();
}

// What Core ML keeps the compiled model for: this iOS, this install and the model's folder.
static NSString *neuralCompiled(void) {
    return [NSString stringWithFormat:@"%@ %@ %@", osBuild(), NSBundle.mainBundle.bundlePath, SGSingModelURL().path];
}

static void wantModel(void) {
    SGSingLoaderWant(SGSingModelURL(), neuralWanted());
}

// The Neural Engine copy given up on for the rest of the launch: the CPU's carries on alone.
static void apply(void);
static void neuralFailed(NSString *why) {
    if (sg_neuralFailed) return;
    sg_neuralFailed = why;
    SGLog(@"sing: the Neural Engine copy %@, so Karaoke runs on the CPU copy for the rest of this launch", why);
    if (SGSingOn()) apply();
}

// The first load on this iOS, from this folder, compiles the model for the Neural Engine.
static BOOL preparingNeural(void) {
    return SGSingLoaderFastState() == SGSingFastLoading
           && ![[NSUserDefaults.standardUserDefaults stringForKey:kNeuralReadyOn] isEqualToString:neuralCompiled()];
}

// While the Neural Engine copy loads or warms up, the CPU's falling behind is "not yet", not "cannot": the engine's
// budget is held, so no song is given up and no strike counted, until the copy is in or has failed.
static void holdBudget(SGSingEngine *engine) {
    static BOOL held;
    BOOL hold = SGSingLoaderFastState() == SGSingFastLoading;
    if (engine) SGSingEngineHoldBudget(engine, hold);
    if (hold == held) return;
    held = hold;
    SGLog(@"sing: %@", hold ? @"falling behind spends none of the 8 s while the Neural Engine copy loads" : @"falling behind counts again");
}

// The loader's news: the separator into the engine, the Neural Engine copy loaded (remembered) or failed (the CPU's
// alone from then on).
static void loaderChanged(void) {
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (engine) SGSingEngineSetSeparator(engine, separatorNow());
    switch (SGSingLoaderFastState()) {
        case SGSingFastReady: [NSUserDefaults.standardUserDefaults setObject:neuralCompiled() forKey:kNeuralReadyOn]; break;
        case SGSingFastFailed: neuralFailed(@"did not load"); break;
        case SGSingFastTimedOut: neuralFailed([NSString stringWithFormat:@"did not load in %.0f minutes", SGSingLoaderNeuralDeadline / 60]); break;
        default: break;
    }
    holdBudget(engine);
    announce();
}

// After an install or an iOS update the Neural Engine copy compiles again (48-65 s on an iPhone 15 Pro), a minute in
// which the mic has only the CPU's copy, which a warm iPhone cannot keep up with. With the model in and the mic off it
// compiles ahead instead, once Spotify has been in front a while, the iPhone is below Serious and nothing else loads.
static const NSTimeInterval kPrepareAfter = 15;

static void prepareAhead(void) {
    NSString *compiled = neuralCompiled();
    if (!SGEnabled(SGKeySingPrepareAhead) || SGSingOn() || !sg_active || !neuralWanted() || SGSingModelCurrentState() != SGSingModelReady
        || [[NSUserDefaults.standardUserDefaults stringForKey:kNeuralReadyOn] isEqualToString:compiled]) return;
    if (NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateSerious) {
        static BOOL told;
        if (!told) SGLog(@"sing: the Neural Engine copy waits to be prepared until the iPhone is cooler (thermal state %s)", SGSingThermalName());
        told = YES;
        return;
    }
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    BOOL started = SGSingLoaderPrepareNeural(SGSingModelURL(), ^(BOOL loaded) {
        if (loaded) [NSUserDefaults.standardUserDefaults setObject:compiled forKey:kNeuralReadyOn];
        SGLog(@"sing: the Neural Engine copy %@ ahead of the mic in %.0f s, and is let go (thermal state now %s)",
              loaded ? @"is prepared" : @"was not prepared", CFAbsoluteTimeGetCurrent() - began, SGSingThermalName());
    });
    if (started) SGLog(@"sing: prepares the Neural Engine copy ahead of the mic, for this install");
}

static void prepareAheadSoon(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kPrepareAfter * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        prepareAhead();
    });
}

#pragma mark - spatial voice

static BOOL sg_spatialListening;
// On HeadGestures' motion queue only.
static SGSpatialFront sg_front;
// Back in front, read on the motion queue: stored on the main thread.
static _Atomic double sg_frontSeconds = 5;

static void headMoved(CMDeviceMotion *motion) {
    SGSingEngine *engine = atomic_load_explicit(&sg_engine, memory_order_acquire);
    if (!motion) {
        sg_front.hasFront = false;
        if (engine) SGSingEngineSetVoiceAngle(engine, 0);
        return;
    }
    double angle = SGSpatialVoiceAngle(&sg_front, motion.attitude.yaw, motion.timestamp, sg_frontSeconds);
    if (engine) SGSingEngineSetVoiceAngle(engine, (float)angle);
}

// iOS's own spatial audio (Spatialize Stereo, or a spatial headphone's own) on the route.
static BOOL systemSpatial(void) {
    for (AVAudioSessionPortDescription *port in AVAudioSession.sharedInstance.currentRoute.outputs) {
        if (port.spatialAudioEnabled) return YES;
    }
    return NO;
}

// Listens to the head while Sing is on, spatial voice is on and Spotify plays, and iOS does not hold the song in
// place itself; otherwise the voice goes back ahead (HeadGestures hands a listener taken out nil).
static void updateSpatial(void) {
    SPTPlayerState *player = SGPlayerState();
    BOOL wanted = SGSingOn() && !SGSingMissing() && SGSingSpatial() && player.isPlaying && !player.isPaused;
    BOOL listen = wanted && !systemSpatial();
    if (listen == sg_spatialListening) return;
    sg_spatialListening = listen;
    SGLog(@"sing: spatial voice %@", listen ? @"follows the head" : wanted ? @"stands down for iOS's own spatial audio" : @"is ahead");
    SGHeadMotionListen(@"sing", listen ? ^(CMDeviceMotion *motion) { headMoved(motion); } : nil);
}

BOOL SGSingSpatialAvailable(void) {
    return SGSingOSSupported() && SGHeadGesturesAvailable();
}

BOOL SGSingSpatial(void) {
    return SGHidden(SGKeySingSpatial);
}

static double storedNumber(NSString *key, double fallback, double low, double high) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    double number = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : fallback;
    return isfinite(number) ? fmin(high, fmax(low, number)) : fallback;
}

double SGSingSpatialDistance(void) {
    return storedNumber(SGKeySingSpatialDistance, 1.5, 1, 6.5);
}

double SGSingSpatialRoom(void) {
    return storedNumber(SGKeySingSpatialRoom, 25, 0, 100);
}

double SGSingSpatialFront(void) {
    return storedNumber(SGKeySingSpatialFront, 5, 5, 60);
}

double SGSingSpatialWidth(void) {
    return storedNumber(SGKeySingSpatialWidth, 110, 0, 200);
}

// The engine's Distance and Room, on while Spatial voice is.
static void applySpatialSound(SGSingEngine *engine) {
    if (engine) SGSingEngineSetSpatial(engine, SGSingSpatial(), SGSingSpatialDistance(), SGSingSpatialRoom() / 100, SGSingSpatialWidth() / 100);
}

void SGSetSingSpatialSound(double meters, double roomPercent, double frontSeconds, double widthPercent) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setDouble:meters forKey:SGKeySingSpatialDistance];
    [defaults setDouble:roomPercent forKey:SGKeySingSpatialRoom];
    [defaults setDouble:frontSeconds forKey:SGKeySingSpatialFront];
    [defaults setDouble:widthPercent forKey:SGKeySingSpatialWidth];
    sg_frontSeconds = SGSingSpatialFront();
    applySpatialSound(atomic_load(&sg_engine));
}

static void updateRest(void);

void SGSetSingSpatial(BOOL on) {
    SGSetEnabled(SGKeySingSpatial, on);
    applySpatialSound(atomic_load(&sg_engine));
    // Asked while the Sing page is in front, rather than with the next song.
    if (on) SGHeadMotionAskPermission();
    updateSpatial();
    updateRest();
}

#pragma mark - the state

static void watch(void);

// Resting: nothing needs the model, so the engine is held as for the heat and the song plays straight. The vocals are
// as sung (which plays exactly the song), Spatial voice is off, and no page traces the lines: the Sing page's card
// reads them thirty times a second while it shows with Spotify in front (SGSingReadLevels), so a second without a
// read is the page gone (popped, covered or in the background). The lyrics page reads none: it is not a viewer.
static const CFTimeInterval kLinesGoneAfter = 1;
static CFAbsoluteTime sg_linesReadAt;
static BOOL sg_resting;

static BOOL restful(void) {
    BOOL held = sg_hot && !SGHidden(SGKeySingIgnoreHeat) && !standIn();
    return SGSingOn() && !SGSingMissing() && !held && !sg_stopped && !sg_refused && fabsf(SGSingLevel() - 1) <= 0.001f && !SGSingSpatial()
           && fabsf(SGSingBalance() - 0.5f) <= 0.001f
           && CFAbsoluteTimeGetCurrent() - sg_linesReadAt > kLinesGoneAfter;
}

static void apply(void) {
    BOOL on = SGSingOn() && !SGSingMissing();
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (on && !engine) {
        engine = SGSingEngineCreate();
        if (!engine) {
            sg_setupError = @"Karaoke could not set aside memory for the song.";
            return;
        }
        SGSingEngineSetLevel(engine, SGSingLevel());
        SGSingEngineSetBalance(engine, SGSingBalance());
        applySpatialSound(engine);
        atomic_store_explicit(&sg_engine, engine, memory_order_release);
    }
    BOOL held = sg_hot && !SGHidden(SGKeySingIgnoreHeat) && !standIn();
    // Off, the model is kept a minute for a quick off and on. Held for the heat, it is let go at once, which frees
    // its memory and stops its work; it loads again once the iPhone cools.
    // ponytail: a phone flickering about Serious loads and drops the model each time; add a cooling-off delay if logs show it.
    // Stopped by itself, the song plays as it is and the switch stays on to say why; the model is kept, but for a
    // memory warning's stop, which let it go. Resting, the model is kept as for a mic switched off.
    BOOL rest = restful(), toRest = rest && !sg_resting;
    if (rest != sg_resting) {
        sg_resting = rest;
        if (rest) SGLog(@"sing: rests, the vocals as sung, Spatial voice off and the lines not shown: the song plays as it is, the model kept %.0f s",
                        SGSingLoaderKeepSeconds);
        else if (on && !held && !sg_stopped && !sg_refused) SGLog(@"sing: separates again (the vocals at %.2f, Spatial voice %@, the lines %@)", SGSingLevel(),
                   SGSingSpatial() ? @"on" : @"off", CFAbsoluteTimeGetCurrent() - sg_linesReadAt > kLinesGoneAfter ? @"not shown" : @"shown");
    }
    if (sg_stopped || sg_refused) on = NO;
    else if (!on) SGSingLoaderRelease();
    else if (held) SGSingLoaderPurge(@"the iPhone is too hot (thermal state serious or above)");
    else if (rest) { if (toRest) SGSingLoaderRelease(); }
    else if (sg_active && !standIn()) wantModel();
    if (!engine) return;
    SGSingEngineSetSeparator(engine, separatorNow());
    SGSingEngineSetKaraoke(engine, SGSingKaraokeShared());
    // The balance off the middle needs the lead/backing model: it downloads (Wi-Fi only) and loads once.
    if (on && !held && !rest && fabsf(SGSingBalance() - 0.5f) > 0.001f) SGSingKaraokeEnsure();
    holdBudget(engine);
    SGSingEngineSetPaused(engine, held || rest || sg_interrupted);
    SGSingEngineSetOn(engine, on);
    double lead = SGSingEngineLead(engine);
    if ((!on || held || rest || sg_interrupted) && lead > 0.05) SGLog(@"sing: keeps the %.2f s held ahead, played as it is, until Spotify pauses, seeks or skips", lead);
    updateSpatial();
    watch();
}

// Called as often as the slider moves: applies only when resting would change.
static void updateRest(void) {
    if (restful() != sg_resting) apply();
}

BOOL SGSingOn(void) {
    return SGHidden(SGKeySing);
}

void SGSetSingOn(BOOL on) {
    // As a seek or a skip: back to what was heard, so the song does not jump the seconds held ahead.
    // Switched on, nothing is dropped: the held lead plays on and the stage fills it, without a seek. Switched off, back to what was heard.
    if (!on && SGSingOn()) dropLead(@"Karaoke switched off", SGPlayerState());
    SGSetEnabled(SGKeySing, on);
    sg_stopped = nil;
    sg_stopKind = SGSingStopNone;
    sg_giveUps = 0;
    SGLog(@"sing: the mic is %@", on ? @"on" : @"off");
    debugEvent([NSString stringWithFormat:@"toggle: Karaoke %@: lead held %.2f s, resting %@, interrupted %@, stopped %@, refused %@", on ? @"on" : @"off", SGSingHeldLead(),
                sg_resting ? @"yes" : @"no", sg_interrupted ? @"yes" : @"no", sg_stopped ? @"yes" : @"no", sg_refused ? @"yes" : @"no"]);
    // Read only while on: what it was when last on may be gone.
    readRefusal();
    apply();
    announce();
}

// A stop for falling behind is over (and one for memory too, with `memory` and room for the model): Sing tries again.
static void retry(NSString *why, BOOL memory) {
    BOOL behind = sg_stopKind == SGSingStopBehind, lowMemory = memory && sg_stopKind == SGSingStopMemory && SGSingLoaderHasRoom();
    if (!SGSingOn() || (!behind && !lowMemory)) return;
    sg_stopped = nil;
    sg_stopKind = SGSingStopNone;
    SGLog(@"sing: tries again, %@ (%d fell behind in a row)", why, sg_giveUps);
    // A give-up only re-arms on the engine's off->on: the retry is that off->on (apply sets it back on).
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (engine) SGSingEngineSetOn(engine, NO);
    apply();
    announce();
}

BOOL SGSingReadLevels(float *vocals, float *rest, int count) {
    // A page tracing the lines is on screen: Sing separates for it.
    sg_linesReadAt = CFAbsoluteTimeGetCurrent();
    if (sg_resting) updateRest();
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (!engine || SGSingCurrentState() != SGSingStateSinging) return NO;
    SGSingEngineReadLevels(engine, vocals, rest, count);
    // As heard: the vocals' gain up to 1, then the rest's down to nothing at 2.
    float level = SGSingLevel(), vocalsGain = fminf(level, 1), restGain = level <= 1 ? 1 : 2 - level;
    for (int k = 0; k < count; k++) {
        vocals[k] *= vocalsGain;
        rest[k] *= restGain;
    }
    return YES;
}

float SGSingLevel(void) {
    (void)kDefaultLevel;   // this build has one mode: the level is always as the song has it
    return 1;
}

static void flush(NSString *why);   // further down

// The three stops the level sits at: the vocals gone (0), as the song has them (1) or the vocals alone (2), or none of them.
static int levelStop(float level) {
    return level < 0.05f ? 0 : fabsf(level - 1) < 0.05f ? 1 : level > 1.95f ? 2 : -1;
}

void SGSetSingLevel(float level) {
    level = 1;
    int before = levelStop(SGSingLevel()), after = levelStop(level);
    if (after >= 0 && before != after && SGSingOn()) flush(@"the mode changed");
    [NSUserDefaults.standardUserDefaults setFloat:level forKey:SGKeySingLevel];
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (engine) SGSingEngineSetLevel(engine, level);
    updateRest();
}

// The lead's volume, 0 (the lead taken out, which is how Karaoke has always played) to 1 (the song as it is): the one
// control this build has. The engine takes it as the balance's right half: balance 1 is the lead out, 0.5 the lead as sung.
float SGSingLeadVolume(void) {
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:SGKeySingLeadVolume];
    float lead = stored ? [stored floatValue] : 0;
    return fmaxf(0, fminf(lead, 1));
}

float SGSingBalance(void) {
    return 1 - SGSingLeadVolume() / 2;
}

void SGSetSingLeadVolume(float lead) {
    lead = fmaxf(0, fminf(lead, 1));
    [NSUserDefaults.standardUserDefaults setFloat:lead forKey:SGKeySingLeadVolume];
    float balance = 1 - lead / 2;
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (engine) SGSingEngineSetBalance(engine, balance);
    if (fabsf(balance - 0.5f) > 0.001f && SGSingOn() && !sg_resting) SGSingKaraokeEnsure();
    updateRest();
    announce();
}

void SGSingComputeUnitsChanged(void) {
    // A choice made is a new try, the Neural Engine's included.
    sg_neuralFailed = nil;
    SGLog(@"sing: Runs on is now %@", runsOnName());
    // Somewhere else to run is a fresh try, however often it fell behind before.
    sg_giveUps = 0;
    if (sg_stopKind == SGSingStopForGood) sg_stopKind = SGSingStopBehind;
    retry(@"Runs on changed", NO);
    if (SGSingOn()) apply();
    announce();
}

void SGSetSingIgnoresHeat(BOOL ignores) {
    SGSetEnabled(SGKeySingIgnoreHeat, ignores);
    apply();
    announce();
}

NSString *SGSingMissing(void) {
    if (!SGSingOSSupported()) return [NSString stringWithFormat:@"Karaoke needs iOS 18, the first its voice model runs on. This iPhone has iOS %@.", UIDevice.currentDevice.systemVersion];
    if (SGSingModelCurrentState() != SGSingModelReady) return [NSString stringWithFormat:@"Karaoke needs its voice model, which is downloaded from Mod Settings > Karaoke (%@).", SGSingModelSizeText()];
    return nil;
}

SGSingState SGSingCurrentState(void) {
    if (!SGSingOSSupported()) return SGSingStateUnavailable;
    SGSingModelState model = SGSingModelCurrentState();
    if (model == SGSingModelDownloading) return SGSingStateDownloading;
    if (model != SGSingModelReady) return SGSingStateNoModel;
    if (!SGSingOn()) return SGSingStateOff;
    // Held for the heat, the model is let go: held, not loading.
    if (sg_hot && !SGHidden(SGKeySingIgnoreHeat)) return SGSingStateHot;
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (sg_stopped || sg_refused || SGSingLoaderError() || !engine || SGSingEngineError(engine)) return SGSingStateFailed;
    // Resting, ready for the level to move, whether the model is still kept or not.
    if (sg_resting) return SGSingStateWaiting;
    // Interrupted: held, nothing plays, nothing is behind.
    if (sg_interrupted && separatorNow()) return SGSingStateWaiting;
    if (!separatorNow()) return SGSingStatePreparing;
    // Spotify plays and Speed and pitch never took its output over: the stage, and so Sing, never runs.
    if (!atomic_load(&sg_staged) && atomic_load(&sg_outputStarted) && !SGPlayerSpeedAllowed()) return SGSingStateFailed;
    if (!sg_outputReachable || (atomic_load(&sg_staged) && atomic_load(&sg_formatRefused) && !atomic_load(&sg_formatTaken))) return SGSingStateFailed;
    SGSingEngineStats stats = SGSingEngineReadStats(engine);
    if (!atomic_load(&sg_staged) || stats.lead < 0.05) return SGSingStateWaiting;
    if (stats.mixing) return SGSingStateSinging;
    // The lead is full and the vocals are still not in: the model is slower than the song.
    if (stats.windows && (stats.averageMS > [separatorNow() hopFrames] * 1000.0 / kSGSingRate || stats.lead >= stats.targetLead - 0.25)) return SGSingStateBehind;
    return SGSingStateBuffering;
}

NSString *SGSingStatusText(void) {
    switch (SGSingCurrentState()) {
        case SGSingStateUnavailable: return @"Unavailable";
        case SGSingStateNoModel: return @"Needs its voice model";
        case SGSingStateDownloading:
            if (SGSingModelChecking()) return @"Checking the download";
            if (SGSingModelWaitingForNetwork()) return SGSingModelOverCellular() ? @"Waiting for the network" : @"Waiting for Wi-Fi";
            return [NSString stringWithFormat:@"Downloading %.0f%%", SGSingModelProgress() * 100];
        case SGSingStateOff: return SGSingLoaderPreparingSeconds() >= 0 ? @"Off · preparing for the Neural Engine" : @"Off";
        case SGSingStatePreparing: {
            NSTimeInterval seconds = SGSingLoaderSeconds();
            return seconds >= 1 ? [NSString stringWithFormat:@"Loading the voice model, %.0f s", seconds] : @"Loading the voice model";
        }
        case SGSingStateWaiting: return sg_resting ? @"As sung" : @"Ready";
        case SGSingStateBuffering: return @"Listening ahead";
        case SGSingStateSinging: {
            NSString *words = @"On, anvuew";   // no voice model in this build: the lead/backing model is all there is
            // The balance off the middle: how the lead/backing model is coming, until it separates.
            if (fabsf(SGSingBalance() - 0.5f) > 0.001f && SGSingKaraokeModelCurrentState() != SGSingKaraokeModelReady)
                words = [words stringByAppendingFormat:@" · lead/backing %@", SGSingKaraokeStatusText().lowercaseString];
            return words;
        }
        // The Neural Engine copy on its way: the budget is held (holdBudget), so this is not yet Too slow.
        case SGSingStateBehind:
            return SGSingLoaderFastState() == SGSingFastLoading ? @"Preparing for the Neural Engine" : @"Too slow";
        case SGSingStateHot: return @"Held, too hot";
        case SGSingStateFailed:
            if (!sg_stopped && sg_refused) return sg_refused == kOverAirPlay ? @"Off over AirPlay" : sg_refused == kElsewhere ? @"Not on this iPhone" : @"Songs only";
            return sg_stopped ? @"Stopped" : @"Failed";
    }
    return @"";
}

// Where the model runs now, for the details of a working Sing.
static NSString *runsOnNote(void) {
    if (SGSingModelUpdateAvailable()) {
        return [NSString stringWithFormat:@"Karaoke runs on the CPU with the voice model it had before. Its update (%@, on the Voice model row) runs "
                                          @"on the Neural Engine, faster and cooler.", SGSingModelSizeText()];
    }
    if (runsOn() == 1) return @"Karaoke runs on the CPU alone, as Runs on says.";
    if (!hasNeuralEngine()) return @"This iPhone has no Neural Engine Karaoke can use, so it runs on the CPU.";
    if (sg_neuralFailed) {
        return [NSString stringWithFormat:@"The Neural Engine copy of the voice model %@, so Karaoke runs on the CPU until Spotify is opened again.", sg_neuralFailed];
    }
    if (preparingNeural()) {
        return [NSString stringWithFormat:@"Preparing for the Neural Engine, first time only (%.0f s so far). Karaoke runs on the CPU until then.",
                SGSingLoaderFastSeconds()];
    }
    switch (SGSingLoaderFastState()) {
        case SGSingFastNone: return @"Karaoke runs on the CPU; the Neural Engine copy loads once Spotify is open.";
        case SGSingFastLoading: return @"Karaoke runs on the CPU while the Neural Engine copy loads.";
        case SGSingFastReady: return @"Karaoke runs on the Neural Engine.";
        case SGSingFastSkipped: return @"Too little memory is left for the Neural Engine copy, so Karaoke runs on the CPU alone.";
        case SGSingFastFailed: return @"The Neural Engine could not load the voice model, so Karaoke runs on the CPU alone.";
        case SGSingFastTimedOut: return [NSString stringWithFormat:@"The Neural Engine did not load the voice model in %.0f minutes, so Karaoke runs on the CPU alone.",
                                         SGSingLoaderNeuralDeadline / 60];
    }
    return nil;
}

NSString *SGSingStatusDetail(void) {
    switch (SGSingCurrentState()) {
        case SGSingStateUnavailable:
        case SGSingStateNoModel:
            return SGSingMissing();
        case SGSingStateDownloading:
            if (SGSingModelWaitingForNetwork()) {
                if (!SGSingModelOverCellular()) {
                    return [NSString stringWithFormat:@"The voice model's download waits for Wi-Fi, as %@ is a lot of a cellular plan, and carries on from %.0f%% once "
                                                      @"the iPhone is on Wi-Fi. The Voice model row on the Karaoke page can let it use cellular.",
                            SGSingModelSizeText(), SGSingModelProgress() * 100];
                }
                return [NSString stringWithFormat:@"The iPhone is offline. The voice model's download carries on from %.0f%% of %@ once it is online again.",
                        SGSingModelProgress() * 100, SGSingModelSizeText()];
            }
            return [NSString stringWithFormat:@"The voice model is coming in, %.0f%% of %@. Karaoke starts once it is checked.", SGSingModelProgress() * 100, SGSingModelSizeText()];
        case SGSingStateOff: {
            NSTimeInterval seconds = SGSingLoaderPreparingSeconds();
            if (seconds < 0) return nil;
            return [NSString stringWithFormat:@"After an update, the iPhone prepares the voice model for the Neural Engine once, which takes about a minute. "
                                              @"Vitrine does it now, in the background, so Karaoke starts at full speed when it is switched on (%.0f s so far).", seconds];
        }
        case SGSingStateWaiting:
            if (sg_resting) {
                return @"The vocals are as sung and Spatial voice is off, so the song plays as it is and the voice model rests. Karaoke starts again "
                       @"when the level moves, Spatial voice goes on, or the Karaoke page opens.";
            }
            return [NSString stringWithFormat:@"The voice model is ready, and Karaoke starts once Spotify plays a song. %@", runsOnNote()];
        case SGSingStatePreparing:
            if (SGSingLoaderCurrentState() == SGSingLoaderIdle) return @"The voice model loads once Spotify is open.";
            return [NSString stringWithFormat:@"Core ML prepares the voice model for this iPhone's CPU, %.0f s so far, then Karaoke starts. The first time, that can take a minute.",
                    SGSingLoaderSeconds()];
        case SGSingStateBuffering:
            return @"Karaoke listens a few seconds ahead of what plays, so the vocals are separated before you hear them. Until then the song plays as it is.";
        case SGSingStateSinging:
            return runsOnNote();
        case SGSingStateBehind: {
            SGSingEngine *engine = atomic_load(&sg_engine);
            // This build separates with the lead/backing model (the voice model rests), so its chunk time is the number.
            double ms = engine ? SGSingEngineReadStats(engine).karaAverageMS : 0;
            return [NSString stringWithFormat:@"The lead/backing model takes %.1f s for every 1.5 s of song on this iPhone, so the vocals stay in until it catches up. %@",
                    ms / 1000, runsOnNote()];
        }
        case SGSingStateHot:
            return @"The iPhone is hot, so Karaoke has let go of the voice model and the song plays as it is. Karaoke loads it again once the iPhone cools. "
                   @"Ignore heat warnings keeps Karaoke going.";
        case SGSingStateFailed: {
            SGSingEngine *engine = atomic_load(&sg_engine);
            if (sg_stopped ?: sg_refused) return sg_stopped ?: sg_refused;
            NSString *error = SGSingLoaderError() ?: (engine ? SGSingEngineError(engine) : sg_setupError);
            if (SGSingLoaderError()) return [error stringByAppendingString:@" Switch Karaoke off and on again to try again."];
            if (error) return error;
            if (!sg_outputReachable) return @"Spotify's output could not be reached.";
            if (!atomic_load(&sg_staged) && !SGPlayerSpeedAllowed()) return @"Spotify's output could not be taken over, so Karaoke cannot reach its sound.";
            return @"Spotify's output is not 44.1 kHz stereo, which the voice model needs, so the song plays as it is.";
        }
        default:
            return nil;
    }
}

NSString *SGSingSummary(void) {
    switch (SGSingCurrentState()) {
        case SGSingStateUnavailable: return @"Unavailable";
        case SGSingStateNoModel: return @"Off";
        case SGSingStateDownloading: return [NSString stringWithFormat:@"%.0f%%", SGSingModelProgress() * 100];
        case SGSingStateOff: return @"Off";
        default: return @"On";
    }
}

#pragma mark - watching while the mic is on

static NSTimer *sg_watch;
static SGSingState sg_shown = -1;
static NSString *sg_shownText;
static NSString *sg_lastTrack;
static double sg_lastRaw = -1, sg_lastDuration;
static CFAbsoluteTime sg_lastRawAt;   // when tick last read it
static _Atomic CFAbsoluteTime sg_lastFlush;   // Sing.x's own flushes: each comes with a report of Spotify's
static __thread BOOL sg_rawPosition;   // the hook below hands Spotify's own value back

static double rawPosition(SPTPlayerState *state) {
    BOOL was = sg_rawPosition;
    sg_rawPosition = YES;
    double position = state.position;
    sg_rawPosition = was;
    return position;
}

double SGSingSourcePosition(SPTPlayerState *state) { return rawPosition(state); }

double SGSingHeldLead(void) {
    return SGSingEngineLead(atomic_load_explicit(&sg_engine, memory_order_acquire));
}

// Spotify's clock runs on lines: a position at a moment, run on at the playback speed (paused, it holds). A seek, a
// track, a pause or a resume starts a new line; a state that is the same line stamped again later is not a new
// report of what the decoder handed over, so its lead is the one at the line's first state seen, not at its own
// timestamp. Two states are one line when they put the clock within kSameLine of each other at the same speed.
typedef struct {
    double origin;           // the position at the reference date, running; the held position, paused
    double speed;
    bool paused;
    CFAbsoluteTime firstAt;  // when the line began, by the first state of it seen
} ClockLine;
enum { kLines = 8 };
static const double kSameLine = 0.25;
static ClockLine sg_lines[kLines];
static unsigned sg_lineCount;
static os_unfair_lock sg_linesLock = OS_UNFAIR_LOCK_INIT;

static double rawAsOf(SPTPlayerState *state) {
    BOOL was = sg_rawPosition;
    sg_rawPosition = YES;
    double position = state.positionAsOfTimestamp;
    sg_rawPosition = was;
    return position;
}

// When the line `state` is on began, for the lead held then: the stamp of the first state of it seen. The stamp is this
// iPhone's clock, as -position runs on from it by timeIntervalSinceNow.
// ponytail: a line first seen through a state stamped after it began reads the lead of that later moment; Spotify's
// own UI, the lyrics and tick read the player at least twice a second, so that is a fill's half second at most.
static CFAbsoluteTime lineStart(SPTPlayerState *state, CFAbsoluteTime at, double asOf) {
    double speed = [state respondsToSelector:@selector(playbackSpeed)] ? state.playbackSpeed : 1;
    if (!(speed > 0)) speed = 1;
    bool paused = state.isPaused;
    double origin = paused ? asOf : asOf - at * speed;
    CFAbsoluteTime first = at;
    os_unfair_lock_lock(&sg_linesLock);
    bool found = false;
    for (unsigned k = 0; k < MIN(sg_lineCount, (unsigned)kLines) && !found; k++) {
        ClockLine *line = &sg_lines[(sg_lineCount - 1 - k) % kLines];
        // A state stamped after a seek, a skip or a pause's seek back is that report, a new line even where it runs on
        // from the last (a seek back to what was heard).
        CFAbsoluteTime flushed = atomic_load_explicit(&sg_lastFlush, memory_order_relaxed);
        bool reported = line->firstAt < flushed && flushed <= at;
        if (!reported && line->paused == paused && fabs(line->speed - speed) < 1e-3 && fabs(line->origin - origin) < kSameLine * (paused ? 1 : speed)) {
            first = line->firstAt;
            found = true;
        }
    }
    if (!found) sg_lines[sg_lineCount++ % kLines] = (ClockLine){origin, speed, paused, at};
    os_unfair_lock_unlock(&sg_linesLock);
    return first;
}

double SGSingLeadOf(SPTPlayerState *state) {
    SGSingEngine *engine = atomic_load_explicit(&sg_engine, memory_order_acquire);
    if (!engine || !state) return 0;
    NSDate *at = [state respondsToSelector:@selector(timestamp)] ? state.timestamp : nil;
    double asOf = rawAsOf(state);
    if (![at isKindOfClass:NSDate.class] || asOf < 0) return SGSingEngineLead(engine);
    return SGSingEngineLeadAt(engine, lineStart(state, at.timeIntervalSinceReferenceDate, asOf));
}

// The last absolute seek's target and the frames pulled when it was asked: from then to the next track, what is heard
// is the target run on by the frames played since, whatever Spotify's clock does. For the log only.
static double sg_seekTarget = -1;
static uint64_t sg_seekWritten;

static void seekAnchor(double target) {
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (!engine) return;
    sg_seekTarget = target;
    sg_seekWritten = SGSingEngineReadStats(engine).written;
}

// The debug report on the Karaoke page (SGSingDebugReport): what the watch's ticks saw of the engine, and its last events.
static NSObject *debugLock(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

static NSMutableArray<NSString *> *sg_debugEvents;
static _Atomic bool sg_telemetryKick;   // an event happened: the next sender pass goes at once
static double sg_aheadMin, sg_aheadSum;
static unsigned long long sg_aheadSamples, sg_fadeOuts;

// With the lock held.
static void drainEngineNotes(void) {
    for (NSString *note in SGSingEngineDrainNotes()) {
        if (!sg_debugEvents) sg_debugEvents = [NSMutableArray array];
        [sg_debugEvents addObject:note];
        if (sg_debugEvents.count > 150) [sg_debugEvents removeObjectAtIndex:0];
        atomic_store(&sg_telemetryKick, true);
    }
}

static void debugNote(NSString *text) {
    static NSDateFormatter *format;
    if (!format) {
        format = [NSDateFormatter new];
        format.dateFormat = @"HH:mm:ss";
    }
    if (!sg_debugEvents) sg_debugEvents = [NSMutableArray array];
    [sg_debugEvents addObject:[NSString stringWithFormat:@"%@ %@", [format stringFromDate:NSDate.date], text]];
    atomic_store(&sg_telemetryKick, true);
    if (sg_debugEvents.count > 150) [sg_debugEvents removeObjectAtIndex:0];
}

static void debugEvent(NSString *text) {
    @synchronized (debugLock()) {
        debugNote(text);
    }
}

void SGSingDebugEvent(NSString *text) { debugEvent(text); }

// The lyrics clock, every 5 s while Karaoke is on and at each switch between the separated and the plain sound: the lead
// the engine holds now, the lead the hooks take off (as of the clock line), Spotify's own position and the heard one.
static void clockEvent(SGSingEngine *engine, SPTPlayerState *player) {
    static BOOL wasMixing;
    static CFAbsoluteTime lastAt;
    if (!engine || !player || !SGSingOn()) return;
    SGSingEngineStats stats = SGSingEngineReadStats(engine);
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    BOOL switched = stats.mixing != wasMixing;
    if (!switched && now - lastAt < 5) return;
    wasMixing = stats.mixing;
    lastAt = now;
    double raw = rawPosition(player), lineLead = SGSingLeadOf(player), heard = player.position;
    debugEvent([NSString stringWithFormat:@"clock %@%@: live lead %.2f s, lead at the line %.2f s, Spotify %.2f s, heard %.2f s, dropped %.1f s, %.1f s since a flush, separating %@%@",
                switched ? @"switch to " : @"", stats.mixing ? @"separated" : @"plain", stats.lead, lineLead, raw, heard, stats.dropped,
                sg_lastFlush > 0 ? now - sg_lastFlush : -1.0, SGSingEngineSeparating(engine) ? @"yes" : @"no", player.isPaused ? @", paused" : @""]);
}

static void debugSample(SGSingEngine *engine) {
    static BOOL started, mixing, karaoke;
    static unsigned long long karaFailures;
    static char thermal[32];
    if (!engine) return;
    SGSingEngineStats stats = SGSingEngineReadStats(engine);
    const char *heat = SGSingThermalName();
    // A song boundary: a one-line summary into the trace (its own lock), so each post can say how every song went.
    static NSString *songNow, *artistNow;
    static unsigned long long chunksAt, tripsAt, failsAt;
    SPTPlayerState *playingNow = SGPlayerState();
    NSString *title = playingNow.track.trackTitle ?: @"?", *artist = playingNow.track.artistName ?: @"?";
    if (songNow && ![songNow isEqualToString:title]) {
        SGSingEngineTrace([NSString stringWithFormat:@"song done: %@ · %@ · %llu chunks · %llu trips · %llu failed", songNow, artistNow,
                           stats.karaChunks - chunksAt, stats.karaTrips - tripsAt, stats.karaFailures - failsAt]);
    }
    if (!songNow || ![songNow isEqualToString:title]) {
        songNow = [title copy];
        artistNow = [artist copy];
        chunksAt = stats.karaChunks;
        tripsAt = stats.karaTrips;
        failsAt = stats.karaFailures;
    }
    @synchronized (debugLock()) {
        drainEngineNotes();
        if (!started) {
            started = YES;
            mixing = stats.mixing;
            karaoke = stats.karaokeMixing;
            karaFailures = stats.karaFailures;
            snprintf(thermal, sizeof thermal, "%s", heat);
        }
        if (stats.windows && stats.lead > 0) {
            if (!sg_aheadSamples || stats.ready < sg_aheadMin) sg_aheadMin = stats.ready;
            sg_aheadSum += stats.ready;
            sg_aheadSamples++;
        }
        if (stats.mixing != mixing) {
            if (!stats.mixing) sg_fadeOuts++;
            debugNote([NSString stringWithFormat:@"vocals %@: ready %.2f s ahead, window %.0f ms, karaoke %.0f ms",
                       stats.mixing ? @"back in" : @"faded out", stats.ready, stats.averageMS, stats.karaAverageMS]);
            mixing = stats.mixing;
        }
        if (stats.karaokeMixing != karaoke) {
            debugNote([NSString stringWithFormat:@"lead/backing %@", stats.karaokeMixing ? @"on" : @"off"]);
            karaoke = stats.karaokeMixing;
        }
        if (stats.karaFailures != karaFailures) {
            debugNote([NSString stringWithFormat:@"lead/backing model failed %llu chunk(s)", stats.karaFailures - karaFailures]);
            karaFailures = stats.karaFailures;
        }
        if (strcmp(thermal, heat) != 0) {
            debugNote([NSString stringWithFormat:@"thermal state %s to %s", thermal, heat]);
            snprintf(thermal, sizeof thermal, "%s", heat);
        }
    }
}

NSString *SGSingDebugReport(void) {
    SGSingEngine *engine = atomic_load(&sg_engine);
    NSMutableString *report = [NSMutableString stringWithFormat:@"Karaoke: backing only, the lead taken out · thermal %s · Runs on: %@\n",
                               SGSingThermalName(), runsOnName()];
    if (!engine) {
        [report appendString:@"Sing has not run yet.\n"];
        return report;
    }
    SGSingEngineStats stats = SGSingEngineReadStats(engine);
    [report appendFormat:@"Backing stage: %@ · %llu quiet chunks skipped\n",
                         stats.karaHeld ? @"held off while the phone is hot (thermal serious or worse)"
                         : stats.karaOffSeconds ? [NSString stringWithFormat:@"off for %llu more s: it fell behind the song", stats.karaOffSeconds]
                         : @"not held", stats.karaSkipped];
    [report appendFormat:@"Memory: %@ · thermal %s\n", SGSingMemoryText(), SGSingThermalName()];
    [report appendFormat:@"Lead/backing model status: %@\n", SGSingKaraokeStatusText()];
    [report appendFormat:@"Lead/backing model: %@ · compute units: all (Core ML picks among the Neural Engine, GPU and CPU)\n",
                         SGSingKaraokeDebugText() ?: @"not run"];
    [report appendFormat:@"Lead held %.2f s (target %.2f s) · separated ahead of what plays now %.2f s", stats.lead, stats.targetLead, stats.ready];
    @synchronized (debugLock()) {
        if (sg_aheadSamples) {
            [report appendFormat:@" (min %.2f s, avg %.2f s over %llu samples)", sg_aheadMin, sg_aheadSum / (double)sg_aheadSamples, sg_aheadSamples];
        }
        [report appendFormat:@"\nVocals fade-outs seen: %llu · vocals in now: %@ · lead/backing mixing: %@\n", sg_fadeOuts,
                             stats.mixing ? @"yes" : @"no", stats.karaokeMixing ? @"yes" : @"no"];
        [report appendFormat:@"Played unseparated: %.1f s · reading ahead stopped %llu times · dropped %.1f s · short of vocals %.1f of 8 s\n",
                             (double)stats.dryFrames / kSGSingRate, stats.aheadStops, stats.dropped, stats.budgetSpent];
        drainEngineNotes();
        [report appendString:@"Recent events:\n"];
        [report appendString:sg_debugEvents.count ? [sg_debugEvents componentsJoinedByString:@"\n"] : @"none yet"];
        [report appendFormat:@"\nLast chunks (newest last):\n%@", SGSingEngineChunkLogText()];
    }
    return report;
}

#ifndef SG_TELEMETRY_URL
#define SG_TELEMETRY_URL ""
#endif
#ifndef SG_BUILD_ID
#define SG_BUILD_ID "dev"
#endif

// The opt-in debug report sender: the report text, a time, the build and a random install id, to the address the build
// was made with (SG_TELEMETRY_URL, empty in a build made without one). Nothing is sent with the switch off. The report
// and the trace go in one post at most every 90 s, so a day of listening keeps the free store's daily write budget.
static void telemetryTick(void) {
    static CFAbsoluteTime last;
    static NSURLSession *session;
    static NSString *install;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - last < 90) return;
    NSString *address = @SG_TELEMETRY_URL;
    if (address.length == 0 || !SGHidden(SGKeySingTelemetry) || !SGSingOn()) return;
    if (!atomic_load(&sg_engine)) return;
    last = now;
    if (!session) session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    if (!install) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        install = [defaults stringForKey:@"spotifyglass.sing.telemetryId"];
        if (!install) {
            install = [NSUUID.UUID.UUIDString substringToIndex:8];
            [defaults setObject:install forKey:@"spotifyglass.sing.telemetryId"];
        }
    }
    SPTPlayerState *playing = SGPlayerState();
    NSString *song = [NSString stringWithFormat:@"%@ · %@", playing.track.trackTitle ?: @"?", playing.track.artistName ?: @"?"];
    // The worker keeps about 20 KB of a post and cuts the rest from the end, so the post is built to fit: the summary first,
    // then only the events not sent before (newest kept), then the newest trace lines.
    NSString *report = SGSingDebugReport();
    NSString *reportHead = report, *eventsText = @"";
    NSRange eventsAt = [report rangeOfString:@"Recent events:\n"];
    NSRange chunksAt = [report rangeOfString:@"\nLast chunks (newest last):\n"];
    if (eventsAt.location != NSNotFound && chunksAt.location != NSNotFound && chunksAt.location >= NSMaxRange(eventsAt)) {
        reportHead = [report substringToIndex:NSMaxRange(eventsAt)];
        eventsText = [report substringWithRange:NSMakeRange(NSMaxRange(eventsAt), chunksAt.location - NSMaxRange(eventsAt))];
    }
    static NSMutableOrderedSet<NSString *> *sentEvents;
    if (!sentEvents) sentEvents = [NSMutableOrderedSet orderedSet];
    NSMutableArray<NSString *> *freshEvents = [NSMutableArray array];
    for (NSString *line in [eventsText componentsSeparatedByString:@"\n"]) {
        if (line.length && ![sentEvents containsObject:line]) [freshEvents addObject:line];
    }
    NSString *summary = @"SUMMARY since the last post: none";
    NSMutableArray<NSString *> *traceLines = [NSMutableArray array];
    for (NSString *line in SGSingEngineDrainTrace()) {
        if ([line hasPrefix:@"SUMMARY "]) summary = line;
        else [traceLines addObject:line];
    }
    NSString *header = [NSString stringWithFormat:@"install %@ · build %s (%s) · %@ · app %@ · now: %@", install, SG_VERSION, SG_BUILD_ID,
                        [NSISO8601DateFormatter stringFromDate:NSDate.date timeZone:NSTimeZone.systemTimeZone formatOptions:NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithTimeZone],
                        sg_active ? @"in front" : @"in the background", song];
    NSUInteger budget = 17500, fixedBytes = [header lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + [summary lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + [reportHead lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 200;
    NSUInteger eventsBudget = fixedBytes < budget ? (budget - fixedBytes) * 55 / 100 : 0, used = 0;
    NSMutableArray<NSString *> *eventsOut = [NSMutableArray array];
    for (NSString *line in freshEvents.reverseObjectEnumerator) {
        NSUInteger bytes = [line lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1;
        if (used + bytes > eventsBudget) break;
        used += bytes;
        [eventsOut insertObject:line atIndex:0];
        [sentEvents addObject:line];
    }
    while (sentEvents.count > 600) [sentEvents removeObjectAtIndex:0];
    NSUInteger traceBudget = fixedBytes + used < budget ? budget - fixedBytes - used : 0, traceUsed = 0;
    NSMutableArray<NSString *> *traceOut = [NSMutableArray array];
    for (NSString *line in traceLines.reverseObjectEnumerator) {
        NSUInteger bytes = [line lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1;
        if (traceUsed + bytes > traceBudget) break;
        traceUsed += bytes;
        [traceOut insertObject:line atIndex:0];
    }
    NSMutableString *body = [NSMutableString stringWithFormat:@"%@\n%@\n%@", header, summary, reportHead];
    [body appendString:eventsOut.count ? [eventsOut componentsJoinedByString:@"\n"] : @"none new"];
    if (eventsOut.count < freshEvents.count) [body appendFormat:@"\n(%lu older new events did not fit)", (unsigned long)(freshEvents.count - eventsOut.count)];
    [body appendFormat:@"\nTrace (since last post, newest kept):\n%@", traceOut.count ? [traceOut componentsJoinedByString:@"\n"] : @"none"];
    if (traceOut.count < traceLines.count) [body appendFormat:@"\n(%lu older trace lines left out)", (unsigned long)(traceLines.count - traceOut.count)];
    NSURL *url = [NSURL URLWithString:address];
    if (!url) return;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:10];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    atomic_store(&sg_telemetryKick, false);
    [[session dataTaskWithRequest:request] resume];
}

// Every 5 s while a lead is held or was: Spotify's clock against what the engine pulled and played, for the state
// Shared/Player reports and the one the lyrics read, so a phone's log says which clock Spotify keeps.
static void logClock(SGSingEngine *engine) {
    static CFAbsoluteTime last;
    static SGSingEngineStats before;
    static double rawBefore = -1;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (!engine || now - last < 5) return;
    SGSingEngineStats stats = SGSingEngineReadStats(engine);
    if (stats.lead <= 0 && stats.dropped == before.dropped && last) {
        last = now;
        return;
    }
    NSMutableString *line = [NSMutableString stringWithFormat:@"sing: clock: lead %.2f s held, %.2f s dropped", stats.lead, stats.dropped];
    double elapsed = last ? now - last : 0;
    if (elapsed > 0) {
        [line appendFormat:@"; over %.1f s Spotify's mixer gave %.2f s, %.2f s played", elapsed, (double)(stats.written - before.written) / kSGSingRate,
                           (double)(stats.played - before.played) / kSGSingRate];
    }
    SPTPlayerState *reported = SGPlayerState();
    id player = SGKaraokePlayer();
    SPTPlayerState *read = [player respondsToSelector:@selector(state)] ? [(id<SPTPlayer>)player state] : nil;
    NSArray *states = read && read != reported ? @[reported ?: (id)NSNull.null, read] : @[reported ?: (id)NSNull.null];
    for (NSUInteger i = 0; i < states.count; i++) {
        SPTPlayerState *state = states[i];
        if (![state isKindOfClass:objc_getClass("SPTPlayerState")]) continue;
        double raw = rawPosition(state), correction = SGSingLeadOf(state);
        NSDate *at = [state respondsToSelector:@selector(timestamp)] ? state.timestamp : nil;
        [line appendFormat:@"; %@ state: Spotify's position %.2f s (as of %.2f s, stamped %.2f s ago%@), %.2f s taken off", i ? @"the lyrics'" : @"the reported",
                           raw, rawAsOf(state), at ? now - at.timeIntervalSinceReferenceDate : -1, state.isPaused ? @", paused" : @"", correction];
        if (i == 0 && rawBefore >= 0 && elapsed > 0) [line appendFormat:@", moved %.2f s", raw - rawBefore];
        if (i == 0) rawBefore = raw;
        if (i == 0 && sg_seekTarget >= 0) {
            double heard = sg_seekTarget + ((double)stats.played - (double)sg_seekWritten) / kSGSingRate;
            [line appendFormat:@", heard by the last seek %.2f s (Spotify's position less that: %.2f s)", heard, raw - heard];
        }
    }
    SGLog(@"%@", line);
    last = now;
    before = stats;
}

// Reading ahead stopped where Spotify's mixer had no sound yet (SGSingEngineRender): the first few times a launch, then
// how often a minute.
static void logAheadStops(SGSingEngine *engine) {
    static const int kTold = 3;
    static int told;
    static unsigned long long seen, atMinute;
    static CFAbsoluteTime minute;
    if (!engine) return;
    unsigned long long stops = SGSingEngineReadStats(engine).aheadStops;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (stops > seen && told < kTold) {
        told++;
        SGLog(@"sing: read ahead: Spotify's mixer marked the sound past what plays silent (not decoded yet), so it is not "
              @"taken into the lead and reading ahead stops until the next buffer (%llu so far, %.2f s held)", stops, SGSingEngineLead(engine));
    }
    seen = stops;
    if (!minute) {
        minute = now;
        atMinute = stops;
    } else if (now - minute >= 60) {
        if (stops > atMinute) SGLog(@"sing: read ahead: stopped %llu times in the last minute where Spotify had not decoded the sound yet", stops - atMinute);
        minute = now;
        atMinute = stops;
    }
}


#pragma mark - the in-app hold

// What Spotify's own screens (the player, the mini player, the queue) are told while the last track's sound plays out
// behind a held lead: the old track's last state, so its title, cover and time stay with what is heard, until the held
// seconds are played (the lock screen has the same hold below). Spotify's now playing platform is told through
// SGSetPlayerStateHoldLens. Released when the time is up, at once on a pause, and on every flush.
static SPTPlayerState *sg_holdShown;       // the state the screens are told; nil when not holding
static SPTPlayerState *sg_lastTold;        // the last state told as it was
static NSString *sg_lastToldTrack;
static CFAbsoluteTime sg_holdUntil;

static void releaseHold(NSString *why) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!sg_holdShown) return;
        sg_holdShown = nil;
        sg_lastTold = nil;   // the old state is told no more, so the retell below cannot hold it again
        sg_lastToldTrack = nil;
        debugEvent([NSString stringWithFormat:@"in-app hold: released (%@)", why]);
        SGRetellPlayerState();
    });
}

static SPTPlayerState *singHoldLens(SPTPlayerState *state) {
    if (!NSThread.isMainThread) return nil;
    if (sg_holdShown) {
        if (!state.isPaused && CFAbsoluteTimeGetCurrent() < sg_holdUntil) return sg_holdShown;
        sg_holdShown = nil;
        sg_lastTold = nil;
        sg_lastToldTrack = nil;
        debugEvent(state.isPaused ? @"in-app hold: released (a pause)" : @"in-app hold: released (time up)");
    }
    NSString *track = SGURIString(state.track.URI);
    SPTPlayerState *last = sg_lastTold;
    double lead = SGSingHeldLead();
    // A track that follows the last one at its end, with its last seconds still held: the old state stays up. A track
    // jumped to mid-song is not that (the watcher flushes it).
    if (SGSingOn() && last && track && sg_lastToldTrack && ![track isEqualToString:sg_lastToldTrack] && !state.isPaused && lead > 1.0
        && last.duration > 0) {
        double left = last.duration - last.position;
        if (left > -1.0 && left <= lead + 3.0) {
            double delay = left >= 0.2 ? left : lead;
            sg_holdShown = last;
            sg_holdUntil = CFAbsoluteTimeGetCurrent() + delay;
            debugEvent([NSString stringWithFormat:@"in-app hold: the old track's state kept %.1f s (its time reads %.1f of %.1f s)", delay, last.position, last.duration]);
            SPTPlayerState *held = last;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (sg_holdShown != held) return;
                sg_holdShown = nil;
                sg_lastTold = nil;
                sg_lastToldTrack = nil;
                debugEvent(@"in-app hold: released (time up)");
                SGRetellPlayerState();
            });
            return held;
        }
    }
    sg_lastTold = state;
    sg_lastToldTrack = track;
    return nil;
}

static void flush(NSString *why) {
    SGSingEngine *engine = atomic_load(&sg_engine);
    double lead = SGSingHeldLead();
    if (!engine || lead <= 0) return;
    sg_lastFlush = CFAbsoluteTimeGetCurrent();
    releaseHold(why);
    SGSingEngineFlush(engine);
    debugEvent([NSString stringWithFormat:@"flush: %@ (%.1f s dropped)", why, lead]);
    SGLog(@"sing: %@, the %.1f s held ahead are dropped", why, lead);
}

// The lead let go with nothing heard lost: Spotify is seeked back to what was heard, so it resumes in step.
static void dropLead(NSString *why, SPTPlayerState *state) {
    if (!state || SGSingHeldLead() <= 0.05) return;
    // Hooked: what is heard, held while paused and run on while playing.
    double heard = state.isPaused ? state.positionAsOfTimestamp : state.position;
    if (heard < 0) return;
    flush([NSString stringWithFormat:@"%@, Spotify seeked back to %.2f s", why, heard]);
    SGKaraokeSeek((NSInteger)llround(heard * 1000));
}

// A seek or a skip Spotify was asked for and has not carried out yet: until then its mixer hands over what came before
// it, which read ahead would play after the jump, so nothing is read ahead (a cap of 0) until Spotify reports the new
// track or the target (a seek's, 0 for a skip's), or kLandWithin passes. Hooks set it from any thread, tick and the
// track watcher clear it on main.
static const NSTimeInterval kLandWithin = 5;
static const double kLandedNear = 0.3;
static _Atomic CFAbsoluteTime sg_commandAt;   // 0 with none on its way
static double sg_commandTarget;               // -1 where it is not known (a relative seek)
static NSString *sg_commandTrack;
// On the queue's last track the lead is let play out a second before Spotify's decoder reaches the end, where Spotify
// may stop its output with the lead still held.
static const double kEndMargin = 1;

// The track after this one, the same one on repeat; nil at the end of the queue.
static NSString *nextTrack(SPTPlayerState *state) {
    if (state.options.repeatingTrack) return SGURIString(state.track.URI);
    id future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    id next = [future isKindOfClass:NSArray.class] ? [(NSArray *)future firstObject] : nil;
    return [next isKindOfClass:objc_getClass("SPTPlayerTrack")] ? SGURIString([(SPTPlayerTrack *)next URI]) : nil;
}

static void commanded(NSString *why, double target) {
    flush(why);
    sg_commandTarget = target;
    sg_commandTrack = SGURIString(SGPlayerState().track.URI);
    atomic_store(&sg_commandAt, CFAbsoluteTimeGetCurrent());
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (engine) SGSingEngineSetLeadCap(engine, 0);
}

static void updateCap(void) {
    SGSingEngine *engine = atomic_load(&sg_engine);
    SPTPlayerState *state = SGPlayerState();
    if (!engine) return;
    static BOOL wasLast;
    BOOL last = state.duration > 0 && !nextTrack(state) && !state.options.repeatingContext;
    if (last != wasLast) {
        wasLast = last;
        SGLog(@"sing: %@", last ? @"the queue's last track: the lead is let play out a second before its end" : @"a track follows: the lead is read ahead to the end");
    }
    double cap = atomic_load(&sg_commandAt) ? 0 : last ? fmax(0, state.duration - rawPosition(state) - kEndMargin) : INFINITY;
    SGSingEngineSetLeadCap(engine, cap);
}

// The seek or skip on its way landed, or is given up on: the lead is read ahead again.
static void checkLanding(SPTPlayerState *state) {
    CFAbsoluteTime asked = atomic_load(&sg_commandAt);
    if (!asked) return;
    NSString *track = SGURIString(state.track.URI);
    NSDate *stamp = [state respondsToSelector:@selector(timestamp)] ? state.timestamp : nil;
    double at = state ? rawAsOf(state) : -1;
    BOOL after = [stamp isKindOfClass:NSDate.class] && stamp.timeIntervalSinceReferenceDate >= asked;
    BOOL landed = state && (sg_commandTarget < 0 ? after : (track && sg_commandTrack && ![track isEqualToString:sg_commandTrack]) || fabs(at - sg_commandTarget) < kLandedNear);
    double waited = CFAbsoluteTimeGetCurrent() - asked;
    if (!landed && waited < kLandWithin) return;
    atomic_store(&sg_commandAt, 0);
    SGLog(@"sing: %@ %.2f s after it was asked, the lead is read ahead again", landed ? [NSString stringWithFormat:@"Spotify landed at %.2f s", at]
          : [NSString stringWithFormat:@"no landing reported (Spotify at %.2f s, %@)", at, sg_commandTarget < 0 ? @"a relative seek" : [NSString stringWithFormat:@"asked for %.2f s", sg_commandTarget]], waited);
    updateCap();
}

// A call, Siri or another app's audio began or ended. iOS does not always say it ended: sound rendered with Spotify
// playing, a second on, says it (tick).
static void interrupted(BOOL began, NSString *why) {
    if (began) sg_interruptedAt = CFAbsoluteTimeGetCurrent();
    SGLog(@"sing: an interruption (a call, Siri, another app's audio) %@%@", why, began == sg_interrupted ? @""
          : began ? [NSString stringWithFormat:@": the worker is held, the model and the %.2f s held ahead kept", SGSingHeldLead()] : @": Karaoke separates again");
    if (began == sg_interrupted) return;
    sg_interrupted = began;
    apply();
    announce();
}

// The headphones Spotify played on are gone, and iOS has it pause: the lead is let go there with nothing heard lost, so
// the song resumes in step on the new route whatever Spotify does with its output meanwhile. A route that plays on
// keeps it, where a seek would be heard; spatial voice and AirPlay are read again for any.
// The route-loss bookkeeping (build 75): the heard position at the loss and at the pause iOS puts on it, and the held
// lead then, for the check on the first play after it (see the watcher).
static BOOL sg_routeLost, sg_routePaused;
static double sg_routeHeard = -1, sg_routeLead;
static CFAbsoluteTime sg_routeLostAt;

// Build 76, log only (no re-sync): what the audio session says after any route change, and Spotify's own position, the
// heard one and the held lead right then and 0.5, 1.5 and 3 s later with the wall time between, so a stall after a
// switch (the output not pulling for a second or two while the clock runs on) shows as raw moving slower than the wall.
static void routeProbe(NSString *when, CFAbsoluteTime began, double firstRaw, double firstWall) {
    SPTPlayerState *state = SGPlayerState();
    AVAudioSession *session = AVAudioSession.sharedInstance;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    double raw = state ? rawPosition(state) : -1, heard = state ? state.position : -1;
    double wall = now - began;
    debugEvent([NSString stringWithFormat:@"route probe %@: wall %.2f s, Spotify's own %.2f s (moved %.2f s since the change, wall moved %.2f s), heard %.2f s, held lead %.2f s, %@, output latency %.0f ms, buffer %.0f ms, %.0f Hz",
                when, wall, raw, firstRaw >= 0 && raw >= 0 ? raw - firstRaw : -1.0, now - firstWall, heard, SGSingHeldLead(),
                state.isPaused ? @"paused" : @"playing", session.outputLatency * 1000, session.IOBufferDuration * 1000, session.sampleRate]);
}

static void routeProbes(void) {
    SPTPlayerState *state = SGPlayerState();
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    double raw = state ? rawPosition(state) : -1;
    routeProbe(@"at the change", began, raw, began);
    for (NSNumber *after in @[@0.5, @1.5, @3.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(after.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            routeProbe([NSString stringWithFormat:@"+%.1f s", after.doubleValue], began, raw, began);
        });
    }
}

static void routeChanged(AVAudioSessionRouteChangeReason reason) {
    if (!atomic_load(&sg_engine)) return;
    NSArray *outputs = [AVAudioSession.sharedInstance.currentRoute.outputs valueForKey:@"portType"];
    SGLog(@"sing: the route changed (reason %lu), now %@", (unsigned long)reason, [outputs componentsJoinedByString:@", "]);
    debugEvent([NSString stringWithFormat:@"route change: reason %lu, now %@", (unsigned long)reason, [outputs componentsJoinedByString:@", "]]);
    routeProbes();
    if (reason != AVAudioSessionRouteChangeReasonOldDeviceUnavailable) return;
    // The device it played on is gone and iOS pauses Spotify. The held lead is kept (build 75), unless Spotify's own
    // output change flushes it; the first play after is checked against the heard position (the watcher).
    SPTPlayerState *state = SGPlayerState();
    double lead = SGSingHeldLead();
    double raw = state ? rawPosition(state) : -1;
    double heard = state ? (state.isPaused ? state.positionAsOfTimestamp : state.position) : -1;
    sg_routeLost = YES;
    sg_routePaused = state.isPaused;
    sg_routeHeard = heard;
    sg_routeLead = lead;
    sg_routeLostAt = CFAbsoluteTimeGetCurrent();
    debugEvent([NSString stringWithFormat:@"route loss: heard %.2f s, Spotify's own %.2f s, held lead %.2f s, %@; the held lead is kept", heard, raw, lead, state.isPaused ? @"paused" : @"not paused yet"]);
}

// The first state after a route loss that plays: Spotify's own position says where it resumed. It resumes where the
// held sound left off (the heard position plus the held lead), or at the heard position (the held sound would play
// again), or elsewhere. Only the first is left as it is; any other is flushed and Spotify is seeked to the heard
// position, so no second repeats or is skipped.
static void checkResume(SPTPlayerState *state) {
    if (!sg_routeLost) return;
    if (state.isPaused) {
        sg_routePaused = YES;
        double heard = state.positionAsOfTimestamp;
        if (heard >= 0) sg_routeHeard = heard;
        debugEvent([NSString stringWithFormat:@"route loss: paused %.1f s after it, at heard %.2f s, Spotify's own %.2f s, held lead %.2f s (it was %.2f s at the loss)",
                    CFAbsoluteTimeGetCurrent() - sg_routeLostAt, sg_routeHeard, rawPosition(state), SGSingHeldLead(), sg_routeLead]);
        return;
    }
    if (!sg_routePaused || !state.isPlaying) return;
    sg_routeLost = NO;
    double raw = rawPosition(state), lead = SGSingHeldLead(), heard = sg_routeHeard;
    if (raw < 0 || heard < 0) return;
    double expected = heard + lead;
    if (fabs(raw - expected) <= 2.0) {
        debugEvent([NSString stringWithFormat:@"route loss: resumed in step (Spotify's own %.2f s, heard %.2f s + held lead %.2f s), the held lead stays", raw, heard, lead]);
        return;
    }
    debugEvent([NSString stringWithFormat:@"route loss: resumed OUT of step (Spotify's own %.2f s, heard %.2f s + held lead %.2f s = %.2f s; %.2f s from the heard position): flushed, seeked to %.2f s",
                raw, heard, lead, expected, raw - heard, heard]);
    if (lead > 0.05) flush(@"Spotify resumed away from the held sound");
    SGKaraokeSeek((NSInteger)llround(heard * 1000));
}

static void tick(void) {
    // The Sing page gone a second ago: Sing may rest.
    updateRest();
    SGSingState state = SGSingCurrentState();
    NSString *text = SGSingStatusText();
    if (state != sg_shown || ![text isEqualToString:sg_shownText]) {
        sg_shown = state;
        sg_shownText = text;
        announce();
    }
    SPTPlayerState *player = SGPlayerState();
    if (player) {
        sg_lastRaw = rawPosition(player);
        sg_lastRawAt = CFAbsoluteTimeGetCurrent();
        sg_lastDuration = player.duration;
        // Seen soon after it is reported, its lead is kept for as long as it stands (SGSingEngineLeadAt).
        SGSingLeadOf(player);
    }
    checkLanding(player);
    updateCap();
    // Spotify plays and its music output has not rendered for 3 s, outside an interruption: it plays on another device.
    // Its output reached but not taken over is a failure of its own (SGSingCurrentState).
    static CFAbsoluteTime silentSince;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    BOOL rendered = atomic_exchange(&sg_rendered, false), playing = player.isPlaying && !player.isPaused && !player.isLoading;
    if (rendered || !playing || sg_interrupted) silentSince = 0;
    else if (!silentSince) silentSince = now;
    BOOL elsewhere = silentSince && now - silentSince >= kNoOutputFor && !(atomic_load(&sg_outputStarted) && !SGPlayerSpeedAllowed());
    if (elsewhere != sg_elsewhere) {
        sg_elsewhere = elsewhere;
        if (SGSingOn() && readRefusal()) {
            apply();
            announce();
        }
    }
    if (sg_interrupted && rendered && playing && now - sg_interruptedAt > 1) interrupted(NO, @"is over: Spotify plays again");
    SGSingEngine *engine = atomic_load(&sg_engine);
    logClock(engine);
    logAheadStops(engine);
    debugSample(engine);
    clockEvent(engine, player);
    telemetryTick();
    if (state == SGSingStateSinging) sg_sangThisTrack = YES;
    // A Neural Engine copy that failed a window (Core ML's error) is given up on for the launch. One that is only slow
    // stays: falling behind is the budget's, as on any copy.
    SGSingSeparator *current = SGSingLoaderSeparator();
    if (current && [current stats].fastFailed) neuralFailed(@"failed a window");
    if (engine && SGSingOn() && !sg_stopped && SGSingEngineGaveUp(engine)) {
        BOOL forGood = ++sg_giveUps >= kGiveUpsKept;
        sg_stopKind = forGood ? SGSingStopForGood : SGSingStopBehind;
        sg_stopped = forGood ? [NSString stringWithFormat:@"Karaoke could not keep up on this iPhone %d times in a row, so it stopped and songs play as they are. "
                                                          @"Switch Karaoke off and on, or choose another Runs on, to try again.", sg_giveUps]
                             : @"Karaoke could not keep up with this song on this iPhone, so it plays as it is. Karaoke tries again with the next song.";
        SGLog(@"sing: stopped, the vocals fell short for 8 s, %d in a row%@; %@", sg_giveUps, forGood ? @", so until switched off and on" : @"",
              SGSingStatusDetail());
        apply();
    }
    // Now and then while on, what the model costs on this iPhone.
    static CFAbsoluteTime summarized;
    if (engine && SGSingOn() && CFAbsoluteTimeGetCurrent() - summarized >= 30) {
        summarized = CFAbsoluteTimeGetCurrent();
        SGSingEngineStats stats = SGSingEngineReadStats(engine);
        SGSingSeparator *separator = SGSingLoaderSeparator();
        SGSingSeparatorStats copies = separator ? [separator stats] : (SGSingSeparatorStats){0};
        NSString *fastPart = !neuralWanted() && SGSingLoaderFastState() == SGSingFastNone ? @"no Neural Engine copy"
            : [NSString stringWithFormat:@"Neural Engine copy %@, %llu at %.0f ms",
               @[@"not started", @"loading", @"ready", @"skipped", @"failed", @"timed out"][(NSUInteger)SGSingLoaderFastState()], copies.windows[1], copies.averageMS[1]];
        NSString *last = copies.windows[0] + copies.windows[1] == 0 ? @"none run yet" : copies.fast ? @"the last on the Neural Engine" : @"the last on the CPU";
        SGLog(@"sing: %@, %llu windows at %.0f ms each (one step keeps up; CPU copy %llu at %.0f ms, %@, %llu redone on the CPU, %@), "
              @"lead %.2f s of %.2f s (the clock's %.2f s), %.2f s separated ahead, %llu frames dry, %.1f s dropped, %.1f s of 8 s short%@, %llu failures, Spotify %@, "
              @"thermal state %s, %@, Runs on %@%@",
              SGSingStatusText(), stats.windows, stats.averageMS, copies.windows[0], copies.averageMS[0], fastPart,
              copies.fallbacks, last, stats.lead, stats.targetLead, player ? SGSingLeadOf(player) : 0, stats.ready,
              stats.dryFrames, stats.dropped, stats.budgetSpent, stats.budgetHeld ? @" (held while the Neural Engine copy loads)" : @"", stats.failures, sg_active ? @"active" : @"not active", SGSingThermalName(),
              SGSingMemoryText(), runsOnName(),
              sg_spatialListening ? [NSString stringWithFormat:@", the voice %.0f degrees right", stats.voiceAngle * 180 / M_PI] : @"");
    }
    // Off, with the lead let go: nothing left to watch.
    if (!SGSingOn() && SGSingHeldLead() <= 0) {
        [sg_watch invalidate];
        sg_watch = nil;
    }
}

static void watch(void) {
    if (sg_watch) return;
    sg_watch = [NSTimer scheduledTimerWithTimeInterval:kWatchEvery repeats:YES block:^(NSTimer *timer) { tick(); }];
    tick();
}

@interface SGSingTrackWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGSingTrackWatcher
// A new track well before the last one's end was played, not reached: the lead is the old track's.
- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (SGSingOn() && readRefusal()) {
        apply();
        announce();
    }
    updateSpatial();
    checkLanding(state);
    checkResume(state);
    // Paused while not separating: the lead is dropped with nothing heard lost. Not through an interruption, which
    // holds the worker and keeps the lead for when Spotify plays again.
    SGSingEngine *engine = atomic_load(&sg_engine);
    if (state.isPaused && !sg_interrupted && !SGSingEngineSeparating(engine)) dropLead(@"paused while not separating", state);
    NSString *track = SGURIString(state.track.URI);
    BOOL another = track && sg_lastTrack && ![track isEqualToString:sg_lastTrack];
    if (another) sg_seekTarget = -1;
    if (another) debugEvent([NSString stringWithFormat:@"track: %@ · %@", state.track.trackTitle ?: @"?", state.track.artistName ?: @"?"]);
    // The queue's next track, up to a crossfade early, is reached: its lead is kept. Any other track, however it
    // was picked, is a jump: the lead and what it covered were the last track's, so they are dropped.
    static NSString *expected;
    BOOL queuedNext = another && expected && [track isEqualToString:expected];
    // The last track played to its end: what is held ahead is its last seconds, which play out before the new track's
    // sound. Dropping them cut the end of every song short by the held lead (about 9 s).
    BOOL reachedEnd = another && sg_lastRaw >= 0 && sg_lastDuration > 0 && sg_lastDuration - sg_lastRaw <= kEndSlack + kWatchEvery;
    if (reachedEnd && SGSingHeldLead() > 0) {
        debugEvent([NSString stringWithFormat:@"track changed at its end: the held %.1f s of the old track play out, no flush", SGSingHeldLead()]);
    }
    if (another && !queuedNext && !reachedEnd && CFAbsoluteTimeGetCurrent() - sg_lastFlush > 1) {
        flush(@"another track was played");
    }
    // A jump the URI did not betray (the same track played again, or a seek no hook saw): the playhead moved by
    // other than playback.
    double rawNow = rawPosition(state);
    if (!queuedNext && !reachedEnd && !state.isPaused && sg_lastRawAt && sg_lastRaw >= 0 && rawNow >= 0) {
        double moved = rawNow - sg_lastRaw, elapsed = CFAbsoluteTimeGetCurrent() - sg_lastRawAt;
        if ((moved < -1.0 || moved > elapsed + 2.0) && CFAbsoluteTimeGetCurrent() - sg_lastFlush > 1) {
            flush(@"the playhead jumped");
        }
    }
    if (track) sg_lastTrack = track;
    expected = nextTrack(state);
    updateCap();
    if (another) {
        // A track Sing kept up with to its end clears the count of falls behind.
        if (!sg_stopped && sg_sangThisTrack) sg_giveUps = 0;
        sg_sangThisTrack = NO;
        retry(@"a new track", YES);
    }
}
@end

#pragma mark - the heat

static void readHeat(void) {
    static NSProcessInfoThermalState last;
    NSProcessInfoThermalState thermal = NSProcessInfo.processInfo.thermalState;
    BOOL cooler = thermal < last;
    last = thermal;
    // A cooler iPhone runs the model faster.
    if (cooler) retry([NSString stringWithFormat:@"the iPhone is cooler (%s)", SGSingThermalName()], NO);
    if (cooler) prepareAhead();
    // Only Critical holds; Serious runs on, paced by the engine (update 63+).
    BOOL hot = thermal >= NSProcessInfoThermalStateCritical;
    if (hot == sg_hot) return;
    sg_hot = hot;
    SGLog(@"sing: the iPhone is %@ (thermal state %s)%@", hot ? @"hot" : @"cool again", SGSingThermalName(),
          hot && SGHidden(SGKeySingIgnoreHeat) ? @", and heat warnings are ignored" : @", the engine held");
    apply();
    announce();
}

#pragma mark - Spotify's clock and commands

%hook SPTPlayerState
// For a paused state, which holds still there.
- (double)positionAsOfTimestamp {
    double position = %orig;
    if (sg_rawPosition || position < 0) return position;
    double lead = SGSingLeadOf(self);
    return lead != 0 ? MAX(0, position - lead) : position;
}
// Run on, the lead is taken off after, not before: a track reached as the last one ends is reported with less of it
// handed over than the lead holds, and its clock stays at 0 until its first frame plays rather than running on from the
// title change.
- (double)position {
    if (sg_rawPosition) return %orig;
    double position = rawPosition(self);
    if (position < 0) return position;
    double lead = SGSingLeadOf(self);
    position = lead != 0 ? MAX(0, position - lead) : position;
    // The old track's state told to the screens during the hold runs on past its end; its time stops at its length.
    if (self == sg_holdShown && self.duration > 0) position = MIN(position, self.duration);
    return position;
}
%end

// The lock screen's elapsed time, when Spotify gives it its own count, which runs off what is heard by the state's
// lead. Which of the player's getters Spotify's now playing code reads is not known, so the time is moved only when it
// is nearer Spotify's own count than the heard one: one already taken through the hook above is left as it is.
// The rule: the lock screen follows what is heard. Spotify's own clock runs the lead ahead, so a track change, an end
// of the queue or a reset reaches it that early. They are held until the heard sound gets there (a timer armed once),
// the held info keeps counting on the heard time, and each hold and release goes to the debug events.
static NSDictionary *sg_npShown, *sg_npPending, *sg_npEnd;
static CFAbsoluteTime sg_npShownAt;
static BOOL sg_npTitleArmed, sg_npEndArmed, sg_npEndNil;
// The name of the track a title hold began on, and until when its name coming again is left out: Spotify posts the old
// name again, with the new track's length and time, after the new name (build 73, Tick-Tack into Cherish (My Love): the
// lock screen showed Tick-Tack at 0:11 of 2:56 for 15 s while Cherish played).
static NSString *sg_npOldTitle;
static CFAbsoluteTime sg_npOldUntil;
static BOOL sg_npStaleTold;

// `info` as it stands `since` seconds on: the elapsed time run on at its rate, never past the duration.
static NSDictionary *npAdvance(NSDictionary *info, CFAbsoluteTime since) {
    NSNumber *elapsed = info[MPNowPlayingInfoPropertyElapsedPlaybackTime];
    NSNumber *rate = info[MPNowPlayingInfoPropertyPlaybackRate];
    NSNumber *duration = info[MPMediaItemPropertyPlaybackDuration];
    if (![elapsed isKindOfClass:NSNumber.class]) return info;
    double speed = [rate isKindOfClass:NSNumber.class] ? rate.doubleValue : 1;
    if (speed <= 0) return info;
    double at = elapsed.doubleValue + (CFAbsoluteTimeGetCurrent() - since) * speed;
    if ([duration isKindOfClass:NSNumber.class] && duration.doubleValue > 0) at = fmin(at, duration.doubleValue);
    NSMutableDictionary *out = [info mutableCopy];
    out[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(at);
    return out;
}

// The heard seconds left of the track `info` shows (posted `since`), -1 when it does not say.
static double npRemaining(NSDictionary *info, CFAbsoluteTime since) {
    NSNumber *duration = info[MPMediaItemPropertyPlaybackDuration];
    NSNumber *elapsed = npAdvance(info, since)[MPNowPlayingInfoPropertyElapsedPlaybackTime];
    if (![duration isKindOfClass:NSNumber.class] || ![elapsed isKindOfClass:NSNumber.class] || duration.doubleValue <= 0) return -1;
    return duration.doubleValue - elapsed.doubleValue;
}

// The length `info` gives its track, -1 when it gives none.
static double npLength(NSDictionary *info) {
    NSNumber *length = info[MPMediaItemPropertyPlaybackDuration];
    return [length isKindOfClass:NSNumber.class] ? length.doubleValue : -1;
}

%hook MPNowPlayingInfoCenter
- (void)setNowPlayingInfo:(NSDictionary *)info {
    SPTPlayerState *state = SGPlayerState();
    double lead = state ? SGSingLeadOf(state) : 0;
    CFAbsoluteTime stamp = CFAbsoluteTimeGetCurrent();
    NSNumber *elapsed = info[MPNowPlayingInfoPropertyElapsedPlaybackTime];
    NSNumber *rate = info[MPNowPlayingInfoPropertyPlaybackRate];
    NSDictionary *post = info;
    if (fabs(lead) > 0.05 && [elapsed isKindOfClass:NSNumber.class]) {
        double raw = rawPosition(state), at = elapsed.doubleValue;
        if (raw >= 0 && fabs(at - raw) < fabs(at - (raw - lead))) {
            NSMutableDictionary *heard = [info mutableCopy];
            heard[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(MAX(0, at - lead));
            post = heard;
        }
    }
    double left = sg_npShown ? npRemaining(sg_npShown, sg_npShownAt) : -1;
    // The queue's end: Spotify stops or clears the lock screen while the last sound is still to be heard. Held until it is.
    BOOL stopping = sg_npShown && lead > 1.0 && (!info || ([rate isKindOfClass:NSNumber.class] && rate.doubleValue == 0)) && left > 0.5 && left <= lead + 2.0;
    if (stopping) {
        sg_npEnd = [info copy];
        sg_npEndNil = info == nil;
        if (!sg_npEndArmed) {
            sg_npEndArmed = YES;
            debugEvent([NSString stringWithFormat:@"now playing: the end held %.1f s, the sound still plays", left]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(left * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                sg_npEndArmed = NO;
                NSDictionary *end = sg_npEndNil ? nil : sg_npEnd;
                sg_npEnd = nil;
                debugEvent(@"now playing: the end shown");
                [self setNowPlayingInfo:end];
            });
        }
        NSDictionary *counting = npAdvance(sg_npShown, sg_npShownAt);
        sg_npShown = [counting copy];
        sg_npShownAt = stamp;
        %orig(counting);
        return;
    }
    NSString *title = info[MPMediaItemPropertyTitle], *shown = sg_npShown[MPMediaItemPropertyTitle];
    // The name of the track that just ended, posted again after the new one's (Spotify does, with the new track's length
    // and time): during the hold, the track shown is that one, and no post for it lets the hold go; after the hold, the
    // track shown is the new one, and the old name with the new length is not held a second time. A post for a seek or a
    // pause on the new track has its own name, and is not this.
    double length = npLength(info), shownLength = npLength(sg_npShown);
    BOOL sameLength = length >= 0 && shownLength >= 0 && fabs(length - shownLength) < 0.5;
    BOOL oldName = title && lead > 1.0
        && ((sg_npTitleArmed && [title isEqualToString:shown])
            || (!sg_npTitleArmed && sg_npOldTitle && [title isEqualToString:sg_npOldTitle] && ![title isEqualToString:shown]
                && sameLength && CFAbsoluteTimeGetCurrent() < sg_npOldUntil));
    if (oldName) {
        if (!sg_npStaleTold) {
            sg_npStaleTold = YES;
            debugEvent(@"now playing: the name of the track that just ended came again, left out");
        }
        NSDictionary *counting = npAdvance(sg_npShown, sg_npShownAt);
        sg_npShown = [counting copy];
        sg_npShownAt = stamp;
        %orig(counting);
        return;
    }
    if (title && shown && ![title isEqualToString:shown] && lead > 1.0) {
        // The new track's name ahead of its sound: the heard one stays, counting on, and the new one shows when it plays.
        sg_npPending = [post copy];
        if (!sg_npTitleArmed) {
            sg_npTitleArmed = YES;
            sg_npOldTitle = shown;
            sg_npStaleTold = NO;
            double delay = left >= 0.2 && left <= lead + 3.0 ? left : lead;
            debugEvent([NSString stringWithFormat:@"now playing: the new track held %.1f s, the heard one stays", delay]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                sg_npTitleArmed = NO;
                NSDictionary *pending = sg_npPending;
                sg_npPending = nil;
                if (!pending) {
                    debugEvent(@"now playing: the hold ended with no new track waiting");
                    return;
                }
                SPTPlayerState *fresh = SGPlayerState();
                double heardNow = fresh ? fresh.position : -1;
                NSMutableDictionary *out = [pending mutableCopy];
                if (heardNow >= 0) out[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(heardNow);
                sg_npShown = [out copy];
                sg_npShownAt = CFAbsoluteTimeGetCurrent();
                sg_npOldUntil = sg_npShownAt + 10;
                debugEvent([NSString stringWithFormat:@"now playing: the new track shown at %.1f s", heardNow]);
                [self setNowPlayingInfo:out];
            });
        }
        NSDictionary *counting = npAdvance(sg_npShown, sg_npShownAt);
        sg_npShown = [counting copy];
        sg_npShownAt = stamp;
        %orig(counting);
        return;
    }
    sg_npShown = [post copy];
    sg_npShownAt = stamp;
    sg_npPending = nil;
    %orig(post);
}
%end

%hook SPTEsperantoPlayer
// Each seek runs on into the last one with the creator's timestamp (seekTo: 0x1096db0c0 into seekTo:options:, that
// and seekTo:relative: into seekTo:relative:options:, that into the last, which sends the position times 1000 as
// milliseconds), so the anchor is taken there, for an absolute seek (relative 0).
- (id)seekTo:(double)position {
    flush(@"Spotify seeks");
    return %orig;
}
- (id)seekTo:(double)position relative:(long long)relative {
    flush(@"Spotify seeks");
    return %orig;
}
- (id)seekTo:(double)position options:(id)options {
    flush(@"Spotify seeks");
    return %orig;
}
- (id)seekTo:(double)position relative:(long long)relative options:(id)options {
    flush(@"Spotify seeks");
    return %orig;
}
- (id)seekTo:(double)position relative:(long long)relative options:(id)options creatorTimestampPositionMs:(double)creator {
    commanded(@"Spotify seeks", relative == 0 ? position : -1);
    if (relative == 0) seekAnchor(position);
    return %orig;
}
// Every skip of Spotify's ends up in one of these two; a skip back early in a track starts it again, at 0.
- (id)skipToNextTrackWithOptions:(id)options track:(id)track loggingParams:(id)params {
    commanded(@"Spotify skips", 0);
    return %orig;
}
- (id)skipToPreviousTrackWithOptions:(id)options track:(id)track loggingParams:(id)params {
    commanded(@"Spotify skips back", 0);
    return %orig;
}
- (id)stop {
    flush(@"Spotify stops");
    return %orig;
}
%end

%ctor {
    sg_outputReachable = SGPlayerWatchMusicOutput(musicOutputChanged);
    if (!sg_outputReachable) SGLog(@"sing: Spotify's output cannot be watched, Sing cannot read its format");
    SGPlayerSetStage(stage);
    SGPlayerSetLeadReaders(SGSingHeldLead, SGSingLeadOf);
    sg_frontSeconds = SGSingSpatialFront();
    %init;
    SGRequireClasses(@[@"SPTPlayerState", @"SPTEsperantoPlayer"]);
    // Runs on is Automatic or CPU only: GPU, Neural Engine and GPU and Neural Engine (2-4) are Automatic now, as is every
    // value of the earlier key (GPU, GPU and Neural Engine, Neural Engine). The GPU's memory of a stuck load and the
    // one-model test's switch are gone with them.
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (runsOn() > 1) SGLog(@"sing: Runs on was %ld, which is gone, so it is Automatic", (long)runsOn());
    if (runsOn() != 1) [defaults removeObjectForKey:SGKeySingComputeUnits];
    for (NSString *key in @[SGKeySingComputeUnitsBefore, @"spotifyglass.sing.gpuStuckOn", @"spotifyglass.sing.oneModel"]) [defaults removeObjectForKey:key];
    dispatch_async(dispatch_get_main_queue(), ^{
        static SGSingTrackWatcher *watcher;
        watcher = [SGSingTrackWatcher new];
        SGAddPlayerStateObserver(watcher);
        SGSetPlayerStateHoldLens(singHoldLens);
        SGSingClockStart();
        SGSingLoaderSetChanged(^{ loaderChanged(); });
        // The lead/backing model in or gone: the karaoke separator into the engine, and the page told.
        SGSingKaraokeSetChanged(^{
            SGSingEngine *engine = atomic_load(&sg_engine);
            if (engine) SGSingEngineSetKaraoke(engine, SGSingKaraokeShared());
            announce();
        });
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        // Posted on whichever thread saw the change: handed to main without waiting.
        [center addObserverForName:NSProcessInfoThermalStateDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ readHeat(); });
        }];
        // Headphones in or out, or iOS's own spatial audio switched.
        for (NSNotificationName name in @[AVAudioSessionRouteChangeNotification, AVAudioSessionSpatialPlaybackCapabilitiesChangedNotification]) {
            // Posted on the audio session's thread: handed to main without waiting, so it cannot deadlock against main.
            [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                NSNumber *reason = [note.name isEqualToString:AVAudioSessionRouteChangeNotification] ? note.userInfo[AVAudioSessionRouteChangeReasonKey] : nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (reason) routeChanged(reason.unsignedIntegerValue);
                    if (SGSingOn() && readRefusal()) {
                        apply();
                        announce();
                    }
                    updateSpatial();
                });
            }];
        }
        // A call, Siri or another app's audio. Posted on the audio session's thread too.
        [center addObserverForName:AVAudioSessionInterruptionNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            BOOL began = [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan;
            BOOL resume = [note.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue] & AVAudioSessionInterruptionOptionShouldResume;
            dispatch_async(dispatch_get_main_queue(), ^{
                interrupted(began, began ? @"began" : resume ? @"ended, iOS says Spotify may resume" : @"ended, iOS says Spotify should not resume");
            });
        }];
        // A load starts only while Spotify is active, so never in a launch into the background.
        [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            sg_active = YES;
            SGSingLoaderSetForeground(YES);
            if (SGSingOn()) apply();
            prepareAheadSoon();
        }];
        [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            sg_active = NO;
            SGSingLoaderSetForeground(NO);
        }];
        // Low on memory, the model goes at once, before iOS closes Spotify for it.
        [center addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (SGHidden(SGKeySingIgnoreMemory)) {
                SGLog(@"sing: iOS warned that memory is low; the model is kept (Ignore memory warnings)");
                return;
            }
            SGSingLoaderPurge(@"iOS warned that memory is low");
            // Over a stop for falling behind, which would load the model again with the next track whatever the memory.
            if (!SGSingOn() || (sg_stopped && sg_stopKind != SGSingStopBehind)) return;
            sg_stopKind = SGSingStopMemory;
            sg_stopped = @"Karaoke stopped to free memory, so the song plays as it is. It loads the voice model again with the next song if there is room, "
                         @"or switch Karaoke off and on.";
            apply();
            announce();
        }];
        [center addObserverForName:SGSingChangedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (SGSingModelCurrentState() != SGSingModelReady) {
                SGSingLoaderPurge(@"the voice model is gone from the iPhone");
            } else if (SGSingOn() && sg_active && !sg_resting && !(sg_hot && !SGHidden(SGKeySingIgnoreHeat))
                       && (SGSingLoaderCurrentState() == SGSingLoaderIdle || NO)) {
                // A download finishing with the mic already on loads the model, or the update in place of the old one
                // (whose files are gone; its copies in memory run until the new ones are in).
                apply();
            }
        }];
        sg_active = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
        SGSingLoaderSetForeground(sg_active);
        readHeat();
        readRefusal();
        if (SGSingOn()) apply();
        prepareAheadSoon();
    });
}


