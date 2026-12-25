#import <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <os/proc.h>
#endif
#import "Core/SGLog.h"
#import "SGSingLoader.h"
#import "SGSingSeparator.h"

// The CPU copy loaded in 0.9-5 s on an M4. The Neural Engine's first load compiles the model, which Core ML then
// keeps: 24-63 s on an M4 and 32-46 s on an iPhone 15 Pro, then 0.4-0.7 s; it has ten minutes.
double SGSingLoaderCPUDeadline = 120, SGSingLoaderNeuralDeadline = 600, SGSingLoaderKeepSeconds = 60;
// A CPU copy loads beside an abandoned load still out (or again after a memory warning) only with this much left: a
// second copy took 1.07-1.15 GB more of the process's footprint on an M4.
static const unsigned long long kCopyRoom = 1600ull * 1000 * 1000;
// The first CPU copy loads only with this much left, in place of a floor on the iPhone's memory. On an iPhone 15 Pro both
// copies warm added 0.1 GB of footprint (0.20 to 0.30 GB); the weights are mapped from disk and counted only as resident.
// 1 GB leaves the Neural Engine copy its 0.5 GB after the CPU's.
static const unsigned long long kFirstRoom = 1000ull * 1000 * 1000;
// The Neural Engine copy loads beside the CPU's only with this much left. On an iPhone 15 Pro it added 0.06-0.1 GB of
// footprint (resident 1.06 to 1.13 GB); 0.5 GB is that five times over, for its first compile, which was not measured
// apart, and for Spotify's own memory to grow without iOS closing it for a copy Sing can do without.
static const unsigned long long kNeuralRoom = 500ull * 1000 * 1000;
// The light model's (separator-light.mlmodelc, 31 MB) rooms. Measured in harness/sing on an M4 with both models, the
// copies' footprint barely differs (a warm CPU copy 0.13 GB light, 0.12 GB full) and resident memory follows the
// model's size: two CPU copies warm 0.29 GB light against 0.72 GB full, a ratio of 0.40, which scales the first and
// second copies' rooms: 0.4 GB and 0.65 GB. Its Neural Engine copy added 0.03-0.05 GB of footprint against the full
// one's 0.08 GB; 0.25 GB is five times that, as the full one's is. An earlier export took 0.3 GB of footprint on an
// iPhone 15 Pro with the CPU copy warm, so 0.4 GB still covers it, and leaves the Neural Engine copy its room after.
static const unsigned long long kSmallFirstRoom = 400ull * 1000 * 1000, kSmallCopyRoom = 650ull * 1000 * 1000,
                                kSmallNeuralRoom = 250ull * 1000 * 1000;
static const int kStillEvery = 30;

// The rooms of the model at `url`, by its folder's name, which its dev copy shares. Instruments (separator-stems.mlmodelc,
// 22 MB) has the light model's: on an M4 its CPU copy warm took 0.02 GB of footprint, its Neural Engine copy 0.16 GB more.
static BOOL isSmall(NSURL *url) {
    NSString *name = url.lastPathComponent;
    return [name isEqualToString:@"separator-light.mlmodelc"] || [name isEqualToString:@"separator-stems.mlmodelc"];
}

// Two models in one load (the compile ahead) want both their rooms.
static unsigned long long roomOf(NSArray<NSURL *> *urls, unsigned long long small, unsigned long long full) {
    unsigned long long room = 0;
    for (NSURL *url in urls) room += isSmall(url) ? small : full;
    return room;
}

static unsigned long long firstRoom(NSArray<NSURL *> *urls) {
    return roomOf(urls, kSmallFirstRoom, kFirstRoom);
}

static unsigned long long copyRoom(NSArray<NSURL *> *urls) {
    return roomOf(urls, kSmallCopyRoom, kCopyRoom);
}

static unsigned long long neuralRoom(NSArray<NSURL *> *urls) {
    return roomOf(urls, kSmallNeuralRoom, kNeuralRoom);
}

static NSString *namesOf(NSArray<NSURL *> *urls) {
    return [[urls valueForKey:@"lastPathComponent"] componentsJoinedByString:@" and "];
}

// One load of one copy.
@interface SGSingLoad : NSObject
@property (nonatomic) unsigned number;
@property (nonatomic, copy) NSString *name;   // the copy's, for the log
@property (nonatomic, copy) NSArray<NSURL *> *urls;
@property (nonatomic) BOOL neural;
@property (nonatomic) CFAbsoluteTime began;   // asked for, then begun
@property (nonatomic, copy) void (^begin)(void);
@property (nonatomic) BOOL finished;
@property (atomic) BOOL abandoned;   // read between two models by the load's queue
@end

@implementation SGSingLoad
@end

static void (^sg_changed)(void);
static SGSingLoaderState sg_state;
static NSString *sg_error;
static SGSingSeparator *sg_separator;
static SGSingLoad *sg_cpuLoad, *sg_fastLoad;   // the loads that count; abandoned ones are let go
static unsigned sg_outstanding;                 // loads not come back yet, abandoned ones with them
static unsigned sg_attempts;
static NSArray<NSURL *> *sg_urls;
static BOOL sg_neural;                          // a Neural Engine copy is asked for
static SGSingFastState sg_fastState;
static BOOL sg_foreground;
static NSUInteger sg_keepToken;                 // counts the mic's releases and wants, so a stale minute drops nothing
static BOOL sg_wanted;                          // the mic is on: the Neural Engine copy is worth loading
static CFAbsoluteTime sg_cpuWaits;              // since when the CPU copy waits for the compile ahead of the mic, 0 while it does not

// Combined's second model, beside the voice model once that is Ready, wanted while `sg_urls` has it.
static NSURL *sg_partsURL;                      // what is loaded or loading
static SGSingSeparator *sg_parts, *sg_pair;     // by itself, and the voice model with it
static SGSingLoad *sg_partsLoad, *sg_partsFastLoad;
static SGSingFastState sg_partsFast;
static NSString *sg_partsError;
static BOOL sg_partsNoRoom;                     // the error is for want of memory
static NSUInteger sg_partsToken;                // as sg_keepToken

// Run after the caller returns, so a listener that wants or purges again does not run inside it.
static void changed(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sg_changed) sg_changed();
    });
}

#if !TARGET_OS_IPHONE
unsigned long long SGSingLoaderMemoryLeft;
#endif

// The memory the process has left before iOS closes it; 0 where the OS does not say (the Mac).
static unsigned long long memoryLeft(void) {
#if TARGET_OS_IPHONE
    return os_proc_available_memory();
#else
    return SGSingLoaderMemoryLeft;
#endif
}

static NSString *memoryText(void) {
    unsigned long long left = memoryLeft();
    return left ? [NSString stringWithFormat:@"%.2f GB left to the process", left / 1e9] : @"memory left unknown";
}

// Whether `room` is left for a copy beside what is already in memory or still loading.
static BOOL roomFor(unsigned long long room) {
    unsigned long long left = memoryLeft();
    return !left || left >= room;
}

static void still(SGSingLoad *load, int seconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kStillEvery * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (load.finished || load.abandoned) return;
        SGLog(@"sing: still loading the %@ copy (load %u), %d s", load.name, load.number, seconds + kStillEvery);
        still(load, seconds + kStillEvery);
    });
}

// Loads the model at `url` for `load` and warms it, with what came of it for the log; nil and `error` when either failed, nil when
// the load was abandoned on its way.
static MLModel *loadModel(SGSingLoad *load, NSURL *url, BOOL neural, NSString **outcome, NSError **error) {
    MLModelConfiguration *configuration = [MLModelConfiguration new];
    configuration.computeUnits = neural ? MLComputeUnitsCPUAndNeuralEngine : MLComputeUnitsCPUOnly;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    MLModel *model = [MLModel modelWithContentsOfURL:url configuration:configuration error:error];
    double loaded = CFAbsoluteTimeGetCurrent() - began;
    if (model && load.abandoned) {
        *outcome = [NSString stringWithFormat:@"loaded in %.1f s and was not warmed", loaded];
        return nil;
    }
    NSString *loadedMemory = SGSingMemoryText();
    double warm = model ? [SGSingSeparator warmUp:model error:error] : -1;
    *outcome = [NSString stringWithFormat:@"%@ (memory loaded: %@; warm: %@)",
                !model ? [NSString stringWithFormat:@"did not load after %.1f s: %@", loaded, (*error).localizedDescription]
                : warm < 0 ? [NSString stringWithFormat:@"loaded in %.1f s, and its warm-up failed: %@", loaded, (*error).localizedDescription]
                           : [NSString stringWithFormat:@"loaded in %.1f s, and its warm-up window of silence took %.1f s", loaded, warm],
                loadedMemory, SGSingMemoryText()];
    return warm >= 0 ? model : nil;
}

// The CPU copy loading and the Neural Engine's, and the one asked for meanwhile, by SGSingLoad.neural. Core ML cannot stop a load, so
// the next waits for one that was abandoned, until that one's deadline: it may never come back.
static SGSingLoad *sg_running[2], *sg_waiting[2];

static void beginLoad(SGSingLoad *load) {
    sg_running[load.neural] = load;
    load.began = CFAbsoluteTimeGetCurrent();
    load.begin();
    load.begin = nil;
}

// Behind Spotify it goes on waiting: no load starts there.
static void beginWaiting(BOOL neural) {
    SGSingLoad *next = sg_waiting[neural];
    if (!next || sg_running[neural] || !sg_foreground) return;
    sg_waiting[neural] = nil;
    beginLoad(next);
}

// `load` came back or is past its deadline.
static void ended(SGSingLoad *load) {
    if (sg_running[load.neural] != load) return;
    sg_running[load.neural] = nil;
    beginWaiting(load.neural);
}

static void abandon(SGSingLoad *load) {
    if (!load || load.finished) return;
    load.abandoned = YES;
    if (sg_waiting[load.neural] != load) return;
    sg_waiting[load.neural] = nil;
    load.finished = YES;
    sg_outstanding--;
    SGLog(@"sing: load %u, the %@ copy, never began: it was abandoned while it waited", load.number, load.name);
}

static void startWaitingCPU(void);

// Loads and warms a copy, of every model of `urls` in turn, on a queue of its own; `done` runs on the main thread unless
// the load was abandoned first, and `late` when its deadline, counted from its beginning, passes before it comes back.
static SGSingLoad *startLoad(NSArray<NSURL *> *urls, BOOL neural, double deadline, void (^done)(NSArray<MLModel *> *models, NSError *error), void (^late)(void)) {
    SGSingLoad *load = [SGSingLoad new];
    load.number = ++sg_attempts;
    load.name = neural ? @"Neural Engine" : @"CPU";
    load.urls = urls;
    load.neural = neural;
    load.began = CFAbsoluteTimeGetCurrent();
    sg_outstanding++;
    __weak SGSingLoad *weakLoad = load;
    load.begin = ^{
        SGSingLoad *load = weakLoad;
        SGLog(@"sing: load %u, the %@ copy of %@, starts (Spotify %@, thermal state %s, %@, %@, %u loads out)", load.number, load.name,
              namesOf(urls), sg_foreground ? @"active" : @"not active", SGSingThermalName(), memoryText(), SGSingMemoryText(), sg_outstanding);
        NSString *name = [NSString stringWithFormat:@"spotifyglass.sing.load.%u", load.number];
        dispatch_queue_t queue = dispatch_queue_create(name.UTF8String, dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        dispatch_async(queue, ^{
            NSError *error;
            NSMutableArray<MLModel *> *models = [NSMutableArray array];
            NSMutableArray<NSString *> *outcomes = [NSMutableArray array];
            for (NSURL *url in urls) {
                if (load.abandoned) break;
                NSString *outcome;
                MLModel *model = loadModel(load, url, neural, &outcome, &error);
                [outcomes addObject:urls.count > 1 ? [NSString stringWithFormat:@"%@ %@", url.lastPathComponent, outcome] : outcome];
                if (!model) break;
                [models addObject:model];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                sg_outstanding--;
                load.finished = YES;
                SGLog(@"sing: load %u, the %@ copy, %@, thermal state %s%@", load.number, load.name, [outcomes componentsJoinedByString:@"; "],
                      SGSingThermalName(), load.abandoned ? @"; it was abandoned before, so it is let go" : @"");
                ended(load);
                if (!load.abandoned) done(models.count == urls.count ? models : nil, error);
                // A turn later, when this block has let go of the copy it holds, which counts against the room.
                dispatch_async(dispatch_get_main_queue(), ^{ startWaitingCPU(); });
            });
        });
        still(load, 0);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(deadline * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (load.finished) return;
            BOOL given = load.abandoned;
            load.abandoned = YES;
            SGLog(@"sing: load %u, the %@ copy, has not come back in %.0f s: %@", load.number, load.name, deadline,
                  given ? @"the next does not wait for it" : @"abandoned");
            ended(load);
            if (!given) late();
            startWaitingCPU();
        });
    };
    if (sg_running[neural]) {
        // The one that waited is abandoned by now: only the copy wanted last waits.
        abandon(sg_waiting[neural]);
        sg_waiting[neural] = load;
        SGLog(@"sing: load %u, the %@ copy of %@, waits for load %u", load.number, load.name, namesOf(urls), sg_running[neural].number);
    } else {
        beginLoad(load);
    }
    return load;
}

static SGSingLoad *sg_prepareLoad;   // SGSingLoaderPrepareNeural's, until it comes back or is taken over

static NSArray<NSURL *> *voiceURLs(void) {
    return [sg_urls subarrayWithRange:NSMakeRange(0, 1)];
}

static void startParts(void);

// The compile ahead brings Combined's two; Instruments' is loaded again when it is wanted, from what Core ML keeps.
static void fastLoaded(NSArray<MLModel *> *models) {
    sg_fastLoad = nil;
    sg_fastState = models ? SGSingFastReady : SGSingFastFailed;
    if (models) [sg_separator setFastModels:models named:@"Neural Engine"];
    changed();
    startParts();
}

static void fastLate(void) {
    sg_fastLoad = nil;
    sg_fastState = SGSingFastTimedOut;
    changed();
}

static void startFast(void) {
    if (!sg_wanted || sg_state != SGSingLoaderReady || !sg_foreground || !sg_neural || sg_fastState != SGSingFastNone) return;
    // The compile running ahead of the mic is this copy's: a second load would compile it again beside it.
    if (sg_prepareLoad && [sg_prepareLoad.urls.firstObject isEqual:sg_urls.firstObject] && !sg_prepareLoad.finished && !sg_prepareLoad.abandoned) {
        sg_fastState = SGSingFastLoading;
        sg_fastLoad = sg_prepareLoad;
        SGLog(@"sing: the Neural Engine copy is the one already compiling (load %u)", sg_fastLoad.number);
        changed();
        return;
    }
    if (!roomFor(neuralRoom(voiceURLs()))) {
        sg_fastState = SGSingFastSkipped;
        SGLog(@"sing: no Neural Engine copy: %@, it wants %.2f GB, so Sing stays on the CPU", memoryText(), neuralRoom(voiceURLs()) / 1e9);
        changed();
        return;
    }
    SGSingLoaderStopPreparing();   // another model's, which this one would wait for
    sg_fastState = SGSingFastLoading;
    sg_fastLoad = startLoad(voiceURLs(), YES, SGSingLoaderNeuralDeadline, ^(NSArray<MLModel *> *models, NSError *error) {
        fastLoaded(models);
    }, ^{
        fastLate();
    });
    changed();
}

static void dropParts(NSString *why) {
    sg_partsToken++;
    BOOL had = sg_parts || sg_partsLoad;
    abandon(sg_partsLoad);
    abandon(sg_partsFastLoad);
    sg_partsLoad = sg_partsFastLoad = nil;
    sg_parts = sg_pair = nil;
    sg_partsFast = SGSingFastNone;
    sg_partsURL = nil;
    sg_partsError = nil;
    sg_partsNoRoom = NO;
    if (!had || !why) return;
    SGLog(@"sing: Instruments is dropped: %@ (%@)", why, SGSingMemoryText());
    changed();
}

static void partsFailed(NSString *why, BOOL noRoom) {
    sg_partsLoad = nil;
    SGLog(@"sing: no Instruments beside the voice model: %@", why);
    if (!sg_wanted || sg_urls.count < 2) return;   // nobody needs it by now: the next one who does tries again
    sg_partsError = why;
    sg_partsNoRoom = noRoom;
    changed();
}

// Instruments beside the voice model: its CPU copy, then its Neural Engine copy once the voice model's is in.
static void startParts(void) {
    if (!sg_wanted || sg_urls.count < 2 || sg_state != SGSingLoaderReady || !sg_foreground) return;
    NSArray<NSURL *> *urls = @[sg_urls[1]];
    if (!sg_parts) {
        if (sg_partsLoad || sg_partsError) return;
        unsigned long long room = firstRoom(urls);
        if (!roomFor(room)) {
            partsFailed([NSString stringWithFormat:@"iOS leaves Spotify too little memory for the Instruments model: %@, and it needs %.1f GB.", memoryText(), room / 1e9], YES);
            return;
        }
        sg_partsURL = sg_urls[1];
        sg_partsLoad = startLoad(urls, NO, SGSingLoaderCPUDeadline, ^(NSArray<MLModel *> *models, NSError *error) {
            sg_parts = models ? [[SGSingSeparator alloc] initWithModel:models[0]] : nil;
            sg_pair = sg_parts ? [[SGSingSeparator alloc] initWithVoice:sg_separator instruments:sg_parts] : nil;
            if (!sg_pair) {
                sg_parts = nil;
                partsFailed(models ? @"Karaoke could not set aside memory for the Instruments model."
                                   : [NSString stringWithFormat:@"The Instruments model did not load: %@", error.localizedDescription ?: @"Core ML gave no reason."], NO);
                return;
            }
            sg_partsLoad = nil;
            changed();
            startParts();
        }, ^{
            partsFailed([NSString stringWithFormat:@"The Instruments model did not load in %.0f s, so that load was given up.", SGSingLoaderCPUDeadline], NO);
        });
        changed();
        return;
    }
    if (!sg_neural || sg_fastState != SGSingFastReady || sg_partsFast != SGSingFastNone) return;
    if (!roomFor(neuralRoom(urls))) {
        sg_partsFast = SGSingFastSkipped;
        SGLog(@"sing: no Neural Engine copy of Instruments: %@, it wants %.2f GB, so it stays on the CPU", memoryText(), neuralRoom(urls) / 1e9);
        return;
    }
    sg_partsFast = SGSingFastLoading;
    sg_partsFastLoad = startLoad(urls, YES, SGSingLoaderNeuralDeadline, ^(NSArray<MLModel *> *models, NSError *error) {
        sg_partsFastLoad = nil;
        sg_partsFast = models ? SGSingFastReady : SGSingFastFailed;
        if (models) [sg_parts setFastModels:models named:@"Neural Engine"];
        changed();
    }, ^{
        sg_partsFastLoad = nil;
        sg_partsFast = SGSingFastTimedOut;
        changed();
    });
}

BOOL SGSingLoaderPrepareNeural(NSArray<NSURL *> *urls, void (^done)(BOOL loaded)) {
    if (!urls || sg_outstanding || sg_state != SGSingLoaderIdle || !sg_foreground || !roomFor(neuralRoom(urls))) return NO;
    __block SGSingLoad *load = startLoad(urls, YES, SGSingLoaderNeuralDeadline, ^(NSArray<MLModel *> *models, NSError *error) {
        BOOL taken = sg_fastLoad == load;
        sg_prepareLoad = nil;
        if (taken && !models && urls.count > 1) {
            // Combined's two: it may be Instruments that failed.
            sg_fastLoad = nil;
            sg_fastState = SGSingFastNone;
            startFast();
        } else if (taken) fastLoaded(models);
        else if (done) done(models != nil);
    }, ^{
        BOOL taken = sg_fastLoad == load;
        sg_prepareLoad = nil;
        if (taken) fastLate();
        else if (done) done(NO);
    });
    sg_prepareLoad = load;
    return YES;
}

static void startCPU(void) {
    unsigned long long room = sg_outstanding ? copyRoom(voiceURLs()) : firstRoom(voiceURLs());
    if (!roomFor(room)) {
        // Only the compile ahead of the mic is out, and it comes back: the CPU copy then needs the first one's room alone.
        if (sg_outstanding == 1 && sg_prepareLoad && !sg_prepareLoad.abandoned) {
            sg_state = SGSingLoaderLoading;
            sg_error = nil;
            sg_cpuWaits = CFAbsoluteTimeGetCurrent();
            SGLog(@"sing: the CPU copy waits for the compile ahead of the mic (load %u): %@, and beside it it wants %.2f GB", sg_prepareLoad.number, memoryText(), room / 1e9);
            changed();
            return;
        }
        sg_state = SGSingLoaderFailed;
        sg_error = sg_outstanding
            ? [NSString stringWithFormat:@"A load abandoned earlier still holds memory, and %@. Close Spotify and open it again to load the voice model.", memoryText()]
            : [NSString stringWithFormat:@"iOS leaves Spotify too little memory for the voice model: %@, and it needs %.1f GB. Closing Spotify and opening it again can free some.", memoryText(), room / 1e9];
        SGLog(@"sing: no new load: %@", sg_error);
        changed();
        return;
    }
    sg_state = SGSingLoaderLoading;
    sg_error = nil;
    sg_cpuLoad = startLoad(voiceURLs(), NO, SGSingLoaderCPUDeadline, ^(NSArray<MLModel *> *models, NSError *error) {
        sg_cpuLoad = nil;
        sg_separator = models ? [[SGSingSeparator alloc] initWithModels:models] : nil;
        if (sg_separator) {
            sg_state = SGSingLoaderReady;
        } else {
            sg_state = SGSingLoaderFailed;
            sg_error = models ? @"Karaoke could not set aside memory for the voice model."
                             : [NSString stringWithFormat:@"The voice model did not load: %@", error.localizedDescription ?: @"Core ML gave no reason."];
        }
        changed();
        startFast();
        startParts();
    }, ^{
        sg_cpuLoad = nil;
        sg_state = SGSingLoaderFailed;
        sg_error = [NSString stringWithFormat:@"The voice model did not load in %.0f s, so that load was given up.", SGSingLoaderCPUDeadline];
        changed();
    });
    changed();
}

// A load is back or given up. Behind Spotify the CPU copy goes on waiting: no load starts there.
static void startWaitingCPU(void) {
    if (!sg_cpuWaits || !sg_foreground) return;
    sg_cpuWaits = 0;
    startCPU();
}

void SGSingLoaderStopPreparing(void) {
    if (sg_fastLoad != sg_prepareLoad) abandon(sg_prepareLoad);
}

void SGSingLoaderSetChanged(void (^block)(void)) {
    sg_changed = block;
}

void SGSingLoaderDropFast(NSString *why) {
    BOOL had = sg_fastState == SGSingFastLoading || sg_fastState == SGSingFastReady;
    abandon(sg_fastLoad);
    sg_fastLoad = nil;
    [sg_separator setFastModels:nil named:nil];
    sg_fastState = SGSingFastNone;
    abandon(sg_partsFastLoad);
    sg_partsFastLoad = nil;
    [sg_parts setFastModels:nil named:nil];
    sg_partsFast = SGSingFastNone;
    if (!had) return;
    if (why) SGLog(@"sing: the Neural Engine copy is dropped: %@", why);
    changed();
}

void SGSingLoaderReleaseParts(void) {
    if (sg_urls.count < 2) return;
    sg_urls = voiceURLs();
    sg_partsError = nil;
    sg_partsNoRoom = NO;
    NSUInteger token = ++sg_partsToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(SGSingLoaderKeepSeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (token == sg_partsToken) dropParts([NSString stringWithFormat:@"nobody has needed the drums and the bass for %.0f s", SGSingLoaderKeepSeconds]);
    });
}

void SGSingLoaderWant(NSArray<NSURL *> *urls, BOOL neural) {
    // Another model (its update in): the copies of the one before go, a failure with them, and this one loads.
    if (sg_urls && urls && ![urls[0] isEqual:sg_urls[0]]) {
        SGSingLoaderPurge([NSString stringWithFormat:@"the model is now %@", namesOf(urls)]);
        sg_state = SGSingLoaderIdle;
        sg_error = nil;
    }
    if (urls.count > 1) {
        sg_partsToken++;
        if (sg_partsURL && ![urls[1] isEqual:sg_partsURL]) dropParts(@"the model is now another");
    } else {
        SGSingLoaderReleaseParts();
    }
    sg_keepToken++;
    sg_wanted = YES;
    sg_urls = urls;
    sg_neural = neural;
    if (!neural) SGSingLoaderDropFast(@"Karaoke runs on the CPU alone now");
    if (sg_state == SGSingLoaderIdle) startCPU();
    else startFast();
    startParts();
}

void SGSingLoaderPurge(NSString *why) {
    sg_keepToken++;
    sg_wanted = NO;
    BOOL had = sg_separator || sg_cpuLoad || sg_fastLoad || sg_cpuWaits;
    sg_cpuWaits = 0;
    abandon(sg_cpuLoad);
    sg_cpuLoad = nil;
    SGSingLoaderDropFast(nil);
    dropParts(nil);
    sg_separator = nil;
    if (!had) return;
    sg_state = SGSingLoaderIdle;
    SGLog(@"sing: the voice model is dropped: %@", why);
    changed();
}

void SGSingLoaderRelease(void) {
    NSUInteger token = ++sg_keepToken;
    sg_wanted = NO;
    if (sg_state == SGSingLoaderFailed) {
        sg_state = SGSingLoaderIdle;
        sg_error = nil;
    }
    sg_partsError = nil;
    sg_partsNoRoom = NO;
    // Nothing is loaded yet that would be worth keeping.
    if (sg_cpuWaits) SGSingLoaderPurge(@"the mic went off before it loaded");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(SGSingLoaderKeepSeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (token == sg_keepToken) SGSingLoaderPurge([NSString stringWithFormat:@"the mic has been off for %.0f s", SGSingLoaderKeepSeconds]);
    });
}

void SGSingLoaderSetForeground(BOOL foreground) {
    sg_foreground = foreground;
    if (!foreground) return;
    beginWaiting(NO);
    beginWaiting(YES);
    startWaitingCPU();
    // Skipped for want of memory, it is looked at again: on the CPU copy alone each window takes over twice as long.
    if (sg_fastState == SGSingFastSkipped) sg_fastState = SGSingFastNone;
    if (sg_partsFast == SGSingFastSkipped) sg_partsFast = SGSingFastNone;
    if (sg_partsNoRoom) sg_partsError = nil, sg_partsNoRoom = NO;
    startFast();
    startParts();
}

BOOL SGSingLoaderHasRoom(void) {
    return roomFor(copyRoom(sg_urls));
}

NSArray<NSURL *> *SGSingLoaderURLs(void) {
    return sg_urls;
}

SGSingLoaderState SGSingLoaderCurrentState(void) {
    return sg_state;
}

SGSingSeparator *SGSingLoaderSeparator(void) {
    return sg_state != SGSingLoaderReady ? nil : sg_urls.count > 1 && sg_pair ? sg_pair : sg_separator;
}

NSString *SGSingLoaderError(void) {
    return sg_state == SGSingLoaderFailed ? sg_error : nil;
}

NSTimeInterval SGSingLoaderSeconds(void) {
    CFAbsoluteTime since = sg_cpuLoad ? sg_cpuLoad.began : sg_cpuWaits;
    return since ? CFAbsoluteTimeGetCurrent() - since : 0;
}

NSTimeInterval SGSingLoaderPartsSeconds(void) {
    return sg_urls.count > 1 && sg_partsLoad ? CFAbsoluteTimeGetCurrent() - sg_partsLoad.began : -1;
}

NSString *SGSingLoaderPartsError(void) {
    return sg_partsError;
}

SGSingFastState SGSingLoaderPartsFastState(void) {
    return sg_partsFast;
}

SGSingFastState SGSingLoaderFastState(void) {
    return sg_fastState;
}

NSTimeInterval SGSingLoaderFastSeconds(void) {
    return sg_fastLoad ? CFAbsoluteTimeGetCurrent() - sg_fastLoad.began : 0;
}

unsigned SGSingLoaderAttempts(void) {
    return sg_attempts;
}

unsigned SGSingLoaderOutstanding(void) {
    return sg_outstanding;
}

NSTimeInterval SGSingLoaderPreparingSeconds(void) {
    SGSingLoad *load = sg_prepareLoad;
    if (!load || load.finished || load.abandoned || sg_fastLoad == load) return -1;
    return CFAbsoluteTimeGetCurrent() - load.began;
}
