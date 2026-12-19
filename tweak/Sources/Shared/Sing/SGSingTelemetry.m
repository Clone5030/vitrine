#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <os/lock.h>
#import "Shared/Player/PlayerState.h"
#import "SGSingEngine.h"
#import "SGSingSeparator.h"
#import "SGSingTelemetry.h"
#import "Sing.h"
#import "SGSingLoader.h"
#import "Shared/SGDeviceLock.h"

#ifndef SG_TELEMETRY_URL
#define SG_TELEMETRY_URL ""
#endif
#ifndef SG_BUILD_ID
#define SG_BUILD_ID "dev"
#endif

static const NSTimeInterval kPostEvery = 90, kPollEvery = 2, kActiveFor = 30, kIdleEvery = 180;
static const NSUInteger kKeptChunks = 10, kKeptEvents = 80, kKeptLoader = 40;

static os_unfair_lock sg_telemetryLock = OS_UNFAIR_LOCK_INIT;
static NSMutableArray<NSString *> *sg_chunkLines, *sg_eventLines, *sg_loaderLines;
static unsigned long long sg_chunks, sg_over, sg_failed;
static double sg_totalMS, sg_maxMS, sg_rested;
static int sg_windowFrames;
static SGSingEngine *sg_engine;
static CFAbsoluteTime sg_lastWindow, sg_lastPost;
static NSString *sg_lastTrack;
static double sg_lastHeard = -1, sg_lastDuration;
static CFAbsoluteTime sg_trackStart;   // when the poll saw the current track begin
static int sg_songCount, sg_pausedKnown = -1;
static BOOL sg_started;

static NSString *clockText(void) {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [NSDateFormatter new];
        formatter.dateFormat = @"HH:mm:ss";
    });
    return [formatter stringFromDate:NSDate.date];
}

// Under the lock.
static void keep(NSMutableArray<NSString *> * __strong *list, NSString *line, NSUInteger most) {
    if (!*list) *list = [NSMutableArray array];
    [*list addObject:line];
    while ((*list).count > most) [*list removeObjectAtIndex:0];
}

static void event(NSString *text) {
    NSString *line = [NSString stringWithFormat:@"%@ %@", clockText(), text];
    os_unfair_lock_lock(&sg_telemetryLock);
    keep(&sg_eventLines, line, kKeptEvents);
    os_unfair_lock_unlock(&sg_telemetryLock);
}

static NSString *installID(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *install = [defaults stringForKey:@"spotifyglass.sing.telemetryId"];
    if (!install) {
        install = [NSUUID.UUID.UUIDString substringToIndex:8];
        [defaults setObject:install forKey:@"spotifyglass.sing.telemetryId"];
    }
    return install;
}

// Main thread: the track, and the last track's last heard position at a change, while windows are coming.
static NSString *modelName(void) {
    switch (SGSingChosenModel()) {
        case SGSingModelFull: return @"3.5 s window (anvuew)";
        case SGSingModelAnvuew3s: return @"3 s window (anvuew)";
        case SGSingModelAnvuew3p75s: return @"3.75 s window (anvuew)";
        case SGSingModelAnvuew4s: return @"4 s window (anvuew)";
        case SGSingModelKim: return @"Kim's model, 2 s window (Kimberley Jensen, as on main)";
        case SGSingModelLight: return @"light model (Mini-BS-RoFormer)";
        default: return @"unknown";
    }
}

static void poll(void) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    os_unfair_lock_lock(&sg_telemetryLock);
    BOOL active = sg_engine && now - sg_lastWindow < kActiveFor;
    SGSingEngine *engine = sg_engine;
    os_unfair_lock_unlock(&sg_telemetryLock);
    SPTPlayerState *state = SGPlayerState();
    int paused = state.isPaused ? 1 : 0;
    if (paused != sg_pausedKnown) {
        if (sg_pausedKnown >= 0) event([NSString stringWithFormat:@"playback: %@ at %.1f of %.1f s", paused ? @"paused" : @"playing", state.position, state.duration]);
        sg_pausedKnown = paused;
    }
    if (!active) {
        // Karaoke is not running: the track is still noted, so a song change shows in the reports that go on without it.
        NSString *idleTrack = [NSString stringWithFormat:@"%@ · %@", state.track.trackTitle ?: @"?", state.track.artistName ?: @"?"];
        if (![idleTrack isEqualToString:sg_lastTrack]) {
            sg_lastTrack = idleTrack;
            sg_trackStart = now;
            sg_songCount++;
            event([NSString stringWithFormat:@"track: %@ (Karaoke not running, UI position %.1f of %.1f s)", idleTrack, state.position, state.duration]);
        }
        return;
    }
    NSString *track = [NSString stringWithFormat:@"%@ · %@", state.track.trackTitle ?: @"?", state.track.artistName ?: @"?"];
    SGSingEngineStats stats = SGSingEngineReadStats(engine);
    if (![track isEqualToString:sg_lastTrack]) {
        // A track change is reported with the last one's end still held: what that moment looks like, for the song-end
        // question. The heard clock (the hooked position) and the lock screen's now playing should not run ahead.
        if (sg_lastTrack) {
            event([NSString stringWithFormat:@"end: %@ last heard %.1f of %.1f s, %.2f s of it still held%@, separated ahead %.2f s", sg_lastTrack, sg_lastHeard, sg_lastDuration, stats.lead,
                   stats.leadCap < 30 ? [NSString stringWithFormat:@" (cap %.2f)", stats.leadCap] : @"", stats.ready]);
        }
        sg_lastTrack = track;
        sg_trackStart = now;
        sg_songCount++;
        NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
        NSNumber *elapsed = info[MPNowPlayingInfoPropertyElapsedPlaybackTime];
        event([NSString stringWithFormat:@"track: %@ (UI position %.2f of %.1f s, lock screen %@ at %.1f s, lead %.2f s, separated ahead %.2f s)",
               track, state.position, state.duration, info[MPMediaItemPropertyTitle] ?: @"?", elapsed ? elapsed.doubleValue : -1.0, stats.lead, stats.ready]);
    }
    sg_lastHeard = state.position;
    sg_lastDuration = state.duration;
}

static void post(void) {
    NSURL *url = [NSURL URLWithString:@SG_TELEMETRY_URL];
    if (!url) return;
    os_unfair_lock_lock(&sg_telemetryLock);
    unsigned long long chunks = sg_chunks, over = sg_over, failed = sg_failed;
    double total = sg_totalMS, most = sg_maxMS, rested = sg_rested;
    int frames = sg_windowFrames;
    SGSingEngine *engine = sg_engine;
    NSArray<NSString *> *chunkLines = [sg_chunkLines copy], *eventLines = [sg_eventLines copy], *loaderLines = [sg_loaderLines copy];
    sg_chunks = sg_over = sg_failed = 0;
    sg_totalMS = sg_maxMS = sg_rested = 0;
    [sg_chunkLines removeAllObjects];
    [sg_eventLines removeAllObjects];
    [sg_loaderLines removeAllObjects];
    os_unfair_lock_unlock(&sg_telemetryLock);
    BOOL idle = !chunks && !failed;
    if (idle && !eventLines.count && !loaderLines.count) {
        static CFAbsoluteTime lastIdle;
        CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
        if (t - lastIdle < kIdleEvery) return;
        lastIdle = t;
    }
    SGSingEngineStats stats = {0};
    if (engine) stats = SGSingEngineReadStats(engine);
    __block NSString *where = @"?";
    __block NSString *song = @"?";
    __block NSString *screen = @"?";
    __block NSString *playback = @"?";
    __block NSString *karaoke = @"?";
    __block NSString *loaded = @"?";
    dispatch_sync(dispatch_get_main_queue(), ^{
        where = UIApplication.sharedApplication.applicationState == UIApplicationStateActive ? @"in front" : @"in the background";
        UIApplicationState appState = UIApplication.sharedApplication.applicationState;
        screen = [NSString stringWithFormat:@"%@, protected data %@", appState == UIApplicationStateActive ? @"active" : appState == UIApplicationStateInactive ? @"inactive" : @"background", UIApplication.sharedApplication.isProtectedDataAvailable ? @"available (unlocked)" : @"unavailable (locked)"];
        UIDevice.currentDevice.batteryMonitoringEnabled = YES;
        float level = UIDevice.currentDevice.batteryLevel;
        UIDeviceBatteryState power = UIDevice.currentDevice.batteryState;
        screen = [screen stringByAppendingFormat:@", battery %@ %@", level < 0 ? @"unknown" : [NSString stringWithFormat:@"%.0f%%", level * 100], power == UIDeviceBatteryStateCharging ? @"charging" : power == UIDeviceBatteryStateFull ? @"full (plugged in)" : power == UIDeviceBatteryStateUnplugged ? @"unplugged" : @"state unknown"];
        SPTPlayerState *state = SGPlayerState();
        song = [NSString stringWithFormat:@"%@ · %@", state.track.trackTitle ?: @"?", state.track.artistName ?: @"?"];
        karaoke = SGSingStatusText();
        NSURL *loadedURL = SGSingLoaderURL(), *chosenURL = SGSingModelURL();
        NSArray<NSString *> *copyNames = @[@"none", @"loading", @"ready", @"failed"], *fastNames = @[@"not started", @"loading", @"ready", @"skipped (memory)", @"failed", @"timed out"];
        NSInteger copyState = SGSingLoaderCurrentState(), fastState = SGSingLoaderFastState();
        loaded = [NSString stringWithFormat:@"%@/%@ (%@), CPU copy %@, Neural Engine copy %@",
                  loadedURL.URLByDeletingLastPathComponent.lastPathComponent ?: @"none", loadedURL.lastPathComponent ?: @"", [loadedURL isEqual:chosenURL] ? @"the selected one" : @"NOT the selected one",
                  copyState >= 0 && copyState < (NSInteger)copyNames.count ? copyNames[copyState] : @"?", fastState >= 0 && fastState < (NSInteger)fastNames.count ? fastNames[fastState] : @"?"];
        playback = [NSString stringWithFormat:@"%@, UI position %.1f of %.1f s, song #%d this session, started %.0f s ago", state.isPaused ? @"paused" : @"playing", state.position, state.duration, sg_songCount, sg_trackStart > 0 ? CFAbsoluteTimeGetCurrent() - sg_trackStart : -1.0];
    });
    NSString *stamp = [NSISO8601DateFormatter stringFromDate:NSDate.date timeZone:NSTimeZone.systemTimeZone
                                               formatOptions:NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithTimeZone];
    NSMutableString *body = [NSMutableString stringWithFormat:@"install %@ · build %s (%s) · %@ · app %@ · now: %@\n", installID(), SG_VERSION, SG_BUILD_ID, stamp, where, song];
    NSString *deviceHash = SGDeviceHardwareHash();
    if (deviceHash) [body appendFormat:@"device %@\n", deviceHash];
    if (!idle) [body appendFormat:@"SUMMARY since the last post: %llu chunks, %.0f ms each on average, slowest %.0f ms, %llu over the %.1f s hop, %llu failed, window %.1f s%@\n",
         chunks, chunks ? total / (double)chunks : 0.0, most, over, (double)kSGSingEngineHop / kSGSingRate, failed, (double)frames / kSGSingRate,
         rested > 0 ? [NSString stringWithFormat:@", %.0f s rested to spare the CPU", rested] : @""];
    if (!idle) [body appendFormat:@"Lead %.2f s (target %.2f s), separated ahead %.2f s, %.1f s dropped, %llu frames played dry, %llu windows and %llu failures in all, %.1f s short of vocals\n",
         stats.lead, stats.targetLead, stats.ready, stats.dropped, stats.dryFrames, stats.windows, stats.failures, stats.budgetSpent];
    [body appendFormat:@"Model (selected): %@\n", modelName()];
    [body appendFormat:@"Model (loaded, running): %@\n", loaded];
    [body appendFormat:@"Karaoke: %@%@\n", karaoke, idle ? @" (no windows since the last post)" : @""];
    [body appendFormat:@"Device: thermal %s · %@\n", SGSingThermalName(), SGSingMemoryText()];
    [body appendFormat:@"Screen: %@\n", screen];
    [body appendFormat:@"Playback: %@\n", playback];
    [body appendString:@"Events:\n"];
    [body appendString:eventLines.count ? [eventLines componentsJoinedByString:@"\n"] : @"none"];
    [body appendString:@"\nLoader:\n"];
    [body appendString:loaderLines.count ? [loaderLines componentsJoinedByString:@"\n"] : @"none"];
    [body appendString:@"\nChunks (newest last):\n"];
    [body appendString:chunkLines.count ? [chunkLines componentsJoinedByString:@"\n"] : @"none"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:10];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
    static NSURLSession *session;
    if (!session) session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [[session dataTaskWithRequest:request] resume];
}

static void start(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSTimer *pollTimer = [NSTimer scheduledTimerWithTimeInterval:kPollEvery repeats:YES block:^(NSTimer *timer) {
            poll();
            CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
            if (now - sg_lastPost < kPostEvery) return;
            sg_lastPost = now;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ post(); });
        }];
        pollTimer.tolerance = 0.1 * kPollEvery;
    });
}

void SGSingTelemetryWindow(SGSingEngine *engine, double seconds, int windowFrames) {
    if (!*SG_TELEMETRY_URL) return;
    double ms = seconds * 1000;
    SGSingEngineStats stats = SGSingEngineReadStats(engine);
    BOOL overHop = seconds > (double)kSGSingEngineHop / kSGSingRate;
    NSString *line = [NSString stringWithFormat:@"%@ chunk %llu: %.0f ms, window %.1f s, lead %.2f s, separated ahead %.2f s%@", clockText(), stats.windows, ms,
                      (double)windowFrames / kSGSingRate, stats.lead, stats.ready,
                      overHop ? [NSString stringWithFormat:@", rested %.1f s after", seconds] : @""];
    os_unfair_lock_lock(&sg_telemetryLock);
    sg_engine = engine;
    sg_windowFrames = windowFrames;
    sg_lastWindow = CFAbsoluteTimeGetCurrent();
    sg_chunks++;
    sg_totalMS += ms;
    sg_maxMS = MAX(sg_maxMS, ms);
    if (overHop) { sg_over++; sg_rested += seconds; }
    keep(&sg_chunkLines, line, kKeptChunks);
    BOOL first = !sg_started;
    sg_started = YES;
    os_unfair_lock_unlock(&sg_telemetryLock);
    if (first) start();
}

void SGSingTelemetryBegin(void) {
    if (!*SG_TELEMETRY_URL) return;
    os_unfair_lock_lock(&sg_telemetryLock);
    BOOL first = !sg_started;
    sg_started = YES;
    os_unfair_lock_unlock(&sg_telemetryLock);
    if (first) start();
}

void SGSingTelemetryEvent(NSString *text) {
    event(text);
}

void SGSingTelemetryLoader(NSString *text) {
    if (!*SG_TELEMETRY_URL) return;
    NSString *line = [NSString stringWithFormat:@"%@ %@", clockText(), text];
    os_unfair_lock_lock(&sg_telemetryLock);
    keep(&sg_loaderLines, line, kKeptLoader);
    os_unfair_lock_unlock(&sg_telemetryLock);
}

void SGSingTelemetryFailed(NSString *why) {
    if (!*SG_TELEMETRY_URL) return;
    os_unfair_lock_lock(&sg_telemetryLock);
    sg_failed++;
    os_unfair_lock_unlock(&sg_telemetryLock);
    event([NSString stringWithFormat:@"window failed: %@", why]);
}
