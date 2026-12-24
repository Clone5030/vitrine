// What the Sing page and the Stage page call outside their own files: Sing.x's and SGSingModel.m's state,
// a model on the phone and Sing off, and Shared/HeadGestures' motion, played from a script of the head's yaw
// at 25 motions a second, as AirPods send them, while the drawing listens.
#import <CoreMotion/CoreMotion.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/ModelDownload/SGModelStore.h"
#import "Shared/Sing/Sing.h"

#pragma mark - Sing

// From main.m's launch line: the state Sing is in, the model's, and whether the song plays.
SGSingState sg_singState = SGSingStateOff;
long long sg_pausedBytes;
BOOL sg_playing;
// The voice model's: error, waiting, checking and others=<MB> on the launch line.
BOOL sg_waiting, sg_checking, sg_failed;
long long sg_otherBytes;
static float sg_level = 0.15f;

NSString *const SGSingChangedNotification = @"SGSingChangedNotification";
SGSingState SGSingCurrentState(void) { return SGSingOn() || sg_singState <= SGSingStateDownloading ? sg_singState : SGSingStateOff; }
NSString *SGSingStatusText(void) {
    return @[@"Unavailable", @"Needs its voice model", @"Downloading 42%", @"Off", @"Loading the voice model, 12 s", @"Ready", @"Listening ahead", @"On",
             @"Too slow", @"Held, too hot", @"Failed"][SGSingCurrentState()];
}
NSString *SGSingStatusDetail(void) {
    SGSingState state = SGSingCurrentState();
    return state == SGSingStateFailed ? @"The voice model did not load in 120 s, so that load was given up. Switch Sing off and on again to try again."
         : state == SGSingStateSinging ? @"Karaoke runs on the Neural Engine." : nil;
}
BOOL SGSingCanRetry(void) { return SGSingCurrentState() == SGSingStateFailed; }
NSString *SGSingMissing(void) { return nil; }
BOOL SGSingOn(void) { return SGHidden(SGKeySing); }
void SGSetSingOn(BOOL on) { SGSetEnabled(SGKeySing, on); }
float SGSingLevel(void) { return sg_level; }
void SGSetSingLevel(float level) {
    sg_level = level;
    NSLog(@"[harness] level %.2f", level);
}
void SGSetSingIgnoresHeat(BOOL ignores) {}
void SGSingPartChanged(void) {}
void SGSingForgetSongs(void) {}
BOOL SGKaraokeRuns(void) { return YES; }
void SGKaraokeReaderWillChange(void) {}
BOOL SGSingRuns(void) { return SGSingOn() || SGStageOn(); }
NSString *SGSingSummary(void) { return SGSingOn() ? @"On" : @"Off"; }
BOOL SGStageHeadAvailable(void) { return YES; }
BOOL SGStageOn(void) { return SGHidden(SGKeyStage); }
void SGSetStageOn(BOOL on) {
    SGSetEnabled(SGKeyStage, on);
    NSLog(@"[harness] stage %@", on ? @"on" : @"off");
}
BOOL SGStageHead(void) { return SGHidden(SGKeyStageHead); }
void SGSetStageHead(BOOL on) { SGSetEnabled(SGKeyStageHead, on); }
SGSingState SGStageCurrentState(void) { return SGStageOn() ? sg_singState : SGSingStateOff; }
void SGStageShown(BOOL shown) { NSLog(@"[harness] the page is %@", shown ? @"shown: the engine separates" : @"gone: the engine may rest"); }
BOOL SGStageSounds(void) { return SGStageCurrentState() == SGSingStateSinging; }
NSString *SGStageStatusText(void) { return SGStageOn() ? @"As recorded" : @"Off"; }
NSString *SGStageStatusDetail(void) { return nil; }
BOOL SGStagePartsApart(void) { return SGSingChosenModel() == SGSingModelStems || SGSingChosenModel() == SGSingModelCombined; }
// Sing.x's stored sound, with its defaults and ranges; no engine to hand it to.
static double storedNumber(NSString *key, double fallback, double low, double high) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    double number = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : fallback;
    return isfinite(number) ? fmin(high, fmax(low, number)) : fallback;
}
double SGStageNumber(NSString *key) {
    if ([key isEqualToString:SGKeyStageFront]) return storedNumber(key, 5, 5, 60);
    return [key isEqualToString:SGKeyStageWidth] ? storedNumber(key, 100, 0, 200) : storedNumber(key, 50, 0, 100);
}
SGStageVenue SGStageVenueNow(void) { return (SGStageVenue)SGInt(SGKeyStageVenue, SGStageVenueOff); }
void SGStageChanged(void) {
    NSLog(@"[harness] venue %d, room %.0f%%, front %.0f s, width %.0f%%", SGStageVenueNow(), SGStageNumber(SGKeyStageRoom),
          SGStageNumber(SGKeyStageFront), SGStageNumber(SGKeyStageWidth));
}
static BOOL sg_moved[SGStagePlaces];
static SGStageSpot sg_spots[SGStagePlaces];
SGStageSpot SGStageSpotOf(SGStagePlace place) { return sg_moved[place] ? sg_spots[place] : SGStageHome(place); }
void SGSetStageSpot(SGStagePlace place, SGStageSpot spot) {
    sg_moved[place] = YES;
    sg_spots[place] = spot;
    NSLog(@"[harness] part %d at %.0f degrees, %.1f m", place, spot.degrees, spot.meters);
}
// A made-up song: a kit on the beat, a bass under it, a voice in phrases. quiet on the launch line: silence.
BOOL sg_quiet, sg_spatialize;
NSUInteger sg_loudnessReads;
BOOL SGStageSystemSpatial(void) { return sg_spatialize; }
// loud=<percent> and solo=<part>: every part that loud, or that one with the others silent.
double sg_loud = -1;
int sg_solo = -1;
BOOL SGStageReadLoudness(float loudness[SGStageParts]) {
    sg_loudnessReads++;
    if (sg_quiet || !SGStageOn()) return NO;
    if (sg_loud >= 0) {
        for (int part = 0; part < SGStageParts; part++) {
            double loud = sg_solo < 0 || sg_solo == part ? sg_loud : 0;
            loudness[part] = loud > 0 ? (float)pow(10, (loud * 32 - 40) / 20) : 0;
        }
        return YES;
    }
    double t = CACurrentMediaTime(), beat = fmod(t * 2, 1);
    loudness[SGStageVoice] = (float)(0.22 * fmax(0.02, sin(t * 0.9)) * (0.75 + 0.25 * sin(t * 7.3)));
    loudness[SGStageDrums] = (float)(0.02 + 0.3 * exp(-6 * beat));
    loudness[SGStageBass] = (float)(0.1 * (0.6 + 0.4 * sin(t * 6.3)));
    loudness[SGStageOther] = (float)(0.06 * (1 + 0.5 * sin(t * 2.1)));
    return YES;
}
void SGStageResetSpots(void) { memset(sg_moved, 0, sizeof sg_moved); }
// From main.m's launch line (chunk=<ms>): what plays moves on in renders this long, as the engine's clock does, a
// part of a tenth out of step with the wall clock; 0 for a clock that moves smoothly.
double sg_renderChunk;
// The newest tenth the last read handed out, for main.m's `lines`.
long sg_newestTenth;
// A made-up song: a voice that comes in phrases over a steadier band, a tenth of a second at a time.
BOOL SGSingReadLevels(float *vocals, float *rest, int count) {
    if (SGSingCurrentState() != SGSingStateSinging) return NO;
    double played = CACurrentMediaTime() + (sg_renderChunk > 0 ? 0.037 : 0);
    if (sg_renderChunk > 0) played = floor(played / sg_renderChunk) * sg_renderChunk;
    long now = (long)(played * 10);
    sg_newestTenth = now;
    float level = sg_level, vocalsGain = fminf(level, 1), restGain = level <= 1 ? 1 : 2 - level;
    for (int k = 0; k < count; k++) {
        double t = (now - count + 1 + k) / 10.0;
        double phrase = fmax(0, sin(t * 0.9)) * (0.7 + 0.3 * sin(t * 7.3));
        vocals[k] = (float)(0.2 * phrase + 0.004) * vocalsGain;
        rest[k] = (float)(0.07 * (1 + 0.35 * sin(t * 2.1) + 0.2 * fabs(sin(t * 12.6)))) * restGain;
    }
    return YES;
}
void SGSingComputeUnitsChanged(void) {}
// The store the page's card reads: nothing is downloaded, and the launch line says what it answers.
@interface FakeStore : SGModelStore
@end
@implementation FakeStore
- (SGModelState)state { return sg_singState == SGSingStateDownloading ? SGModelDownloading : sg_singState == SGSingStateNoModel || SGSingModelUpdateAvailable() ? SGModelMissing : SGModelReady; }
- (BOOL)downloading { return self.state == SGModelDownloading; }
- (double)progress { return 0.42; }
- (BOOL)waiting { return sg_waiting; }
- (BOOL)checking { return sg_checking; }
- (BOOL)overCellular { return NO; }
- (long long)pausedBytes { return SGSingModelPausedBytes(); }
- (NSString *)error { return sg_failed ? @"The request timed out." : nil; }
- (NSString *)sizeText { return @[@"210.4 MB", @"30.8 MB", @"21.9 MB", @"232.3 MB"][self.chosen]; }
// `-partly 1` on the launch line: Combined with Best quality there and Instruments not.
- (NSArray<NSNumber *> *)missing {
    if (self.state != SGModelMissing) return @[];
    if (self.chosen != SGSingModelCombined) return @[@(self.chosen)];
    return [NSUserDefaults.standardUserDefaults boolForKey:@"partly"] ? @[@(SGSingModelStems)] : @[@(SGSingModelFull), @(SGSingModelStems)];
}
- (NSString *)downloadText { return self.chosen == SGSingModelCombined && self.missing.count == 1 ? @"21.9 MB" : self.sizeText; }
- (long long)otherBytes { return sg_otherBytes; }
- (void)download {}
- (void)downloadOverCellular {}
- (void)cancel {}
- (void)remove {}
- (void)removeOthers {}
@end
SGModelStore *SGSingModels(void) {
    static FakeStore *store;
    if (!store) {
        static const SGModelFiles none[4];
        store = [[FakeStore alloc] initWithModels:none count:4 repo:@"" folder:@"Harness" key:SGKeySingModel];
        store.notification = SGSingChangedNotification;
    }
    return store;
}
SGSingModelState SGSingModelCurrentState(void) {
    return sg_singState == SGSingStateDownloading ? SGSingModelDownloading : sg_singState == SGSingStateNoModel ? SGSingModelMissing : SGSingModelReady;
}
double SGSingModelProgress(void) { return 0.42; }
BOOL SGSingModelWaitingForNetwork(void) { return sg_waiting; }
BOOL SGSingModelChecking(void) { return sg_checking; }
BOOL SGSingModelOverCellular(void) { return NO; }
void SGSingDownloadModelOverCellular(void) {}
long long SGSingModelPausedBytes(void) { return SGSingModelCurrentState() == SGSingModelMissing ? sg_pausedBytes : 0; }
NSString *SGSingModelError(void) { return sg_failed ? @"The request timed out." : nil; }
NSString *SGSingModelSizeText(void) { return SGSingModels().sizeText; }
// `-update 1` on the launch line: the old model in place, its update not downloaded.
BOOL SGSingModelUpdateAvailable(void) { return SGSingModelCurrentState() == SGSingModelReady && [NSUserDefaults.standardUserDefaults boolForKey:@"update"]; }
BOOL SGSingModelUpdateDownloading(void) { return NO; }
NSString *SGSingModelInUseSizeText(void) { return SGSingModelUpdateAvailable() ? @"489.7 MB" : @"210.4 MB"; }
void SGSingDownloadModel(void) {}
void SGSingCancelModelDownload(void) {}
void SGSingDeleteModel(void) {}
SGSingModelKind SGSingChosenModel(void) { return [NSUserDefaults.standardUserDefaults integerForKey:SGKeySingModel]; }
void SGSetSingChosenModel(SGSingModelKind kind) { SGSingModels().chosen = kind; }
float SGSingInstrument(NSString *key) { NSNumber *stored = [NSUserDefaults.standardUserDefaults objectForKey:key]; return stored ? stored.floatValue : 1; }
void SGSetSingInstrument(NSString *key, float level) { [NSUserDefaults.standardUserDefaults setFloat:level forKey:key]; }
long long SGSingOtherModelsBytes(void) { return sg_otherBytes; }
void SGSingDeleteOtherModels(void) {}
NSArray<NSString *> *SGSingComputeUnitNames(void) { return @[@"Automatic", @"CPU only"]; }
BOOL SGSingOSSupported(void) { return YES; }
BOOL SGSingDeviceSupported(void) { return YES; }

#pragma mark - the player

@interface FakeTrack : NSObject
@property (nonatomic, copy) NSString *trackTitle, *artistName;
@property (nonatomic, strong) id URI;
@end
@implementation FakeTrack
@end

// From main.m's launch line (title=<text>): the playing track's title; and (none) no track at all, as before
// anything has played this launch.
NSString *sg_trackTitle = @"Northern Lights";
BOOL sg_noTrack;

NSString *SGURIString(id uri) { return [uri isKindOfClass:NSString.class] ? uri : nil; }
void SGAddPlayerStateObserver(id observer) {}
NSString *SGLocalFileCoverInURL(NSString *url) { return nil; }
NSURL *SGMotionCanvasIn(NSDictionary *metadata) { return nil; }

@interface FakePlayerState : NSObject
@property (nonatomic, strong) FakeTrack *track;
@property (nonatomic) BOOL isPaused;
@end
@implementation FakePlayerState
@end

@interface FakePlayer : NSObject
@end
@implementation FakePlayer
- (id)pause:(id)options {
    sg_playing = NO;
    NSLog(@"[harness] pause");
    return nil;
}
- (id)resume:(id)options {
    sg_playing = YES;
    NSLog(@"[harness] resume");
    return nil;
}
@end

id SGPlayerState(void) {
    static FakePlayerState *state;
    if (sg_noTrack) return nil;
    if (!state) {
        state = [FakePlayerState new];
        state.track = [FakeTrack new];
        state.track.trackTitle = sg_trackTitle;
        state.track.artistName = @"The Paper Kites";
        state.track.URI = @"spotify:track:harness";
    }
    state.isPaused = !sg_playing;
    return state;
}

id SGKaraokePlayer(void) {
    static FakePlayer *player;
    if (!player) player = [FakePlayer new];
    return player;
}

#pragma mark - the head

@interface FakeAttitude : NSObject
@property (nonatomic) double yaw;
@end
@implementation FakeAttitude
@end

@interface FakeMotion : NSObject
@property (nonatomic) NSTimeInterval timestamp;
@property (nonatomic, strong) FakeAttitude *attitude;
@end
@implementation FakeMotion
@end

// From main.m's launch line: what Motion & Fitness answers, and the head's yaw at a time since launch (NAN: no
// headphones, so no motion).
CMAuthorizationStatus sg_motionAllowed = CMAuthorizationStatusNotDetermined;
double (^sg_headYaw)(double seconds);

static CMAuthorizationStatus fakeAuthorization(id self, SEL _cmd) { return sg_motionAllowed; }

__attribute__((constructor)) static void sg_takeOverPermission(void) {
    method_setImplementation(class_getClassMethod(CMHeadphoneMotionManager.class, @selector(authorizationStatus)), (IMP)fakeAuthorization);
}

static NSMutableDictionary<NSString *, void (^)(CMDeviceMotion *)> *sg_listeners;
static dispatch_queue_t sg_queue;
static dispatch_source_t sg_timer;
// When the head's script started, and the yaw in the last motion sent, for main.m's `lag`.
CFTimeInterval sg_headStarted;
double sg_sentYaw;

void SGHeadMotionListen(NSString *name, void (^handler)(CMDeviceMotion *motion)) {
    if (!sg_listeners) {
        sg_listeners = [NSMutableDictionary dictionary];
        sg_queue = dispatch_queue_create("harness.motion", DISPATCH_QUEUE_SERIAL);
    }
    void (^old)(CMDeviceMotion *) = sg_listeners[name];
    sg_listeners[name] = [handler copy];
    NSLog(@"[harness] %@ %@ the head", name, handler ? @"listens to" : @"stops listening to");
    if (old && !handler) dispatch_async(sg_queue, ^{ old(nil); });
    NSArray *handlers = sg_listeners.allValues;
    if (handlers.count && !sg_timer && sg_headYaw) {
        if (!sg_headStarted) sg_headStarted = CACurrentMediaTime();
        sg_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, sg_queue);
        dispatch_source_set_timer(sg_timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 25, 0);
        dispatch_source_set_event_handler(sg_timer, ^{
            double now = CACurrentMediaTime() - sg_headStarted, yaw = sg_headYaw(now);
            if (isnan(yaw)) return;
            sg_sentYaw = yaw;
            FakeMotion *motion = [FakeMotion new];
            motion.timestamp = CACurrentMediaTime();
            motion.attitude = [FakeAttitude new];
            motion.attitude.yaw = yaw;
            for (void (^each)(CMDeviceMotion *) in handlers) each((CMDeviceMotion *)motion);
        });
        dispatch_resume(sg_timer);
    } else if (!handlers.count && sg_timer) {
        dispatch_source_cancel(sg_timer);
        sg_timer = nil;
    }
}

void SGHeadMotionAskPermission(void) {
    NSLog(@"[harness] Motion & Fitness asked for");
}

// Redesigned/Pages/ModPageBar.x, the bar below iOS 26 over a page of the mod's on Spotify's stack: none here.
void SGDressPageBar(UIViewController *page) {}
void SGUndressPageBar(UIViewController *page) {}
void SGPlacePageBar(UIViewController *page) {}

#pragma mark - Shared/Player/SGAccount.x

NSString *SGAccount(void) { return @"account"; }
