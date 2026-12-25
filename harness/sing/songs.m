// When Karaoke wants its voice model and which song it tells the engine plays, checked on the Mac with Sing.x itself
// (settings.sh builds it for Mac Catalyst; no window, no sound, no model): songs kept whole, in part and not at all, the
// next track, repeat, a seek of another device's, Spotify in the background, and the songs deleted. Then Combined, with
// stand-ins for its models (bands.h): when Instruments runs beside the voice model, and which of its two kept songs counts.
// sim/main.m, its main renamed, gives the player and the rest of Spotify that Sing.x asks for.
#import "Shared/Sing/SGSingEngine.h"
// What the engine was told last: the parts kept of the first song, and the rest's level.
static int sg_toldParts, sg_toldNone;   // `sg_toldNone`: how often it was of none
static float sg_toldOther = 1;
static void tellSongs(SGSingEngine *engine, const SGSingPlace *songs, int count) {
    sg_toldParts = count ? songs[0].song.stems : 0;
    if (!sg_toldParts) sg_toldNone++;
    SGSingEngineSetSongs(engine, songs, count);
}
static void tellInstruments(SGSingEngine *engine, float drums, float bass, float other) {
    sg_toldOther = other;
    SGSingEngineSetInstruments(engine, drums, bass, other);
}
#define SGSingEngineSetSongs tellSongs
#define SGSingEngineSetInstruments tellInstruments
#include "build/settings/Sing.m"
#import "Shared/ModelDownload/SGModelStore.h"
#import "bands.h"

static int sg_wrong;
#define SAY(ok, ...) do { BOOL good = (ok); if (!good) sg_wrong++; printf("%s %s\n", good ? "  ok  " : "FAILED", [NSString stringWithFormat:__VA_ARGS__].UTF8String); } while (0)

@interface SPTPlayerState ()
@property (nonatomic) double positionAsOfTimestamp, duration;
@property (nonatomic, strong) NSDate *timestamp;
@property (nonatomic) BOOL isPaused, isPlaying;
@property (nonatomic, strong) id track;
@end

@interface SPTPlayerTrack ()
@property (nonatomic, copy) id URI;
@end
@implementation SPTPlayerTrack
@synthesize URI;
@end

@interface SongOptions : SPTPlayerOptions
@property (nonatomic) BOOL repeatingTrack, repeatingContext;
@end
@implementation SPTPlayerOptions
@dynamic shufflingContext, repeatingTrack, repeatingContext;
@end
@implementation SongOptions
@synthesize repeatingTrack, repeatingContext;
@end

@interface SongState : SPTPlayerState
@property (nonatomic, strong) NSArray *future;
@property (nonatomic, strong) SongOptions *options;
@end
@implementation SongState
@synthesize future, options;
@end

static SongState *sg_state;
id SGPlayerState(void) { return sg_state; }

// The lyrics of the song named here: sung to 58 s and from 77 s on, by one singer.
@implementation SGKaraokeLine
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
static NSString *sg_lyricsOf;
static NSInteger sg_lyricsOffset;
static SGKaraokeLine *line(NSInteger start, NSInteger end) {
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.start = start, line.end = end, line.timing = SGKaraokeTimingLine;
    return line;
}
NSString *SGKaraokePlayingTrack(void) { return [sg_state.track.URI substringFromIndex:@"spotify:track:".length]; }
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *trackID) {
    static NSArray<SGKaraokeLine *> *lines;
    if (!lines) lines = @[line(150, 57750), line(77150, 170000)];
    return [trackID isEqualToString:sg_lyricsOf] ? lines : nil;
}
BOOL SGKaraokeRuns(void) { return YES; }
NSInteger SGKaraokePositionMs(void) { return (NSInteger)(sg_state.positionAsOfTimestamp * 1000); }
NSInteger SGLyricsTrackOffsetMs(NSString *trackID) { return sg_lyricsOffset; }
SGKaraokeTiming SGKaraokeLinesTiming(NSArray<SGKaraokeLine *> *lines) { return SGKaraokeTimingLine; }

static SPTPlayerTrack *trackNamed(NSString *name) {
    SPTPlayerTrack *track = [SPTPlayerTrack new];
    track.URI = name;
    return track;
}

// `name` at `at` of its 180 s, held there, with `next` after it.
static void plays(NSString *name, double at, NSString *next) {
    SongState *state = [SongState new];
    state.track = trackNamed(name);
    state.future = next ? @[trackNamed(next)] : @[];
    state.options = [SongOptions new];
    state.duration = 180;
    state.isPaused = YES;
    state.positionAsOfTimestamp = at;
    state.timestamp = NSDate.date;
    sg_state = state;
}

static void turn(double seconds) {
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + seconds;
    while (CFAbsoluteTimeGetCurrent() < until) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true);
}

// As tick does, once the songs are open.
static BOOL needs(void) {
    updateSongs();
    turn(0.15);
    updateSongs();
    return modelNeeded();
}

static void keepOf(NSArray<NSURL *> *urls, int stems, NSString *name, double from, double to) {
    __block BOOL done = NO;
    SGSingCacheOpen(name, SGSingModelIdentity(urls), stems, nil, ^(SGSingSong *song) {
        static uint8_t prints[kSGSingMostRecordFrames * kSGSingPrintBytes], masks[kSGSingMostRecordFrames * kSGSingMaskBands * 2 * kSGSingMostStems];
        int segment = [song addSegmentAt:from], frames = (int)((to - from) * kSGSingRate / kSGSingMaskHop);
        for (int at = 0; at < frames; at += kSGSingMostRecordFrames) [song addFrames:MIN(kSGSingMostRecordFrames, frames - at) from:at to:segment prints:prints masks:masks];
        [song flush];
        done = YES;
    });
    while (!done) turn(0.02);
    SGSingCacheWait();
}

static void keep(NSString *name, double from, double to) {
    keepOf(SGSingModelURLs(), 1, name, from, to);
}

// The models' files, empty but of their sizes.
static void standInFiles(NSString *folderName, NSDictionary<NSString *, NSNumber *> *sizes) {
    NSURL *folder = [SGSingModels().folder URLByAppendingPathComponent:folderName];
    for (NSString *name in sizes) {
        NSURL *file = [folder URLByAppendingPathComponent:name];
        [NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [NSData.data writeToURL:file atomically:YES];
        truncate(file.fileSystemRepresentation, [sizes[name] longLongValue]);
    }
}

#pragma mark - Combined

// The Karaoke page on screen for that long: its card reads the lines thirty times a second.
static void pageShows(double seconds) {
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + seconds;
    float vocals[8], rest[8];
    while (CFAbsoluteTimeGetCurrent() < until) {
        SGSingReadLevels(vocals, rest, 8);
        turn(0.03);
    }
}

static BOOL becomes(double seconds, BOOL (^is)(void)) {
    CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + seconds;
    while (!is() && CFAbsoluteTimeGetCurrent() < until) turn(0.02);
    return is();
}

static int stemsNow(void) { return SGSingLoaderSeparator().stems; }

// What the engine is told of, once the song's file is open.
static int toldStems(void) {
    becomes(1, ^{ return (BOOL)(sg_toldParts > 0); });
    return sg_toldParts;
}

static OSStatus hiss(void *context, UInt32 frames, float *left, float *right, UInt32 *sounding) {
    for (UInt32 i = 0; i < frames; i++) left[i] = right[i] = (float)(0.2 * (drand48() - 0.5));
    if (sounding) *sounding = frames;
    return noErr;
}

static void combined(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    standInFiles(@"separator-ane.mlmodelc", @{@"metadata.json": @2333, @"coremldata.bin": @388, @"analytics/coremldata.bin": @243, @"model.mil": @1346642, @"weights/weight.bin": @209077208});
    standInFiles(@"separator-stems.mlmodelc", @{@"metadata.json": @2482, @"coremldata.bin": @493, @"analytics/coremldata.bin": @243, @"model.mil": @541661, @"weights/weight.bin": @21359424});
    standInModels(0.2);
    SGSingLoaderPurge(nil);
    becomes(5, ^{ return (BOOL)(SGSingLoaderOutstanding() == 0); });
    atomic_store(&sg_stemsLoads, 0);
    SGSingLoaderSetChanged(^{ loaderChanged(); });
    SGSingLoaderSetForeground(YES);
    SGSingLoaderKeepSeconds = 2.5;
    [defaults setObject:@(SGSingModelCombined) forKey:SGKeySingModel];
    SGPrefsChanged();
    NSArray<NSURL *> *both = SGSingModelURLs(), *alone = firstOf(both);
    SAY(both.count == 2 && SGSingModelIdentity(both).length > SGSingModelIdentity(alone).length, @"Combined is chosen, its two models on the iPhone");
    keepOf(alone, 1, @"spotify:track:sung", 0, 179);
    keepOf(both, 3, @"spotify:track:mixed", 0, 179);

    plays(@"spotify:track:fresh", 10, nil);
    apply();
    SAY(becomes(5, ^{ return (BOOL)(stemsNow() == 1); }) && !becomes(1, ^{ return (BOOL)(atomic_load(&sg_stemsLoads) > 0); }), @"every level at 100%%, no page: the voice model alone, nothing of Instruments loads");
    SAY([separatorNow().identity isEqualToString:SGSingModelIdentity(alone)] && toldStems() == 1 && [sg_songs[@"spotify:track:fresh"].model isEqualToString:separatorNow().identity],
        @"what it finds is kept as the voice model's own");
    SGSingSeparator *voice = separatorNow();
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    pageShows(1.5);
    SAY(stemsNow() == 3 && toldStems() == 3 && [separatorNow().identity isEqualToString:SGSingModelIdentity(both)] && [sg_fulls[@"spotify:track:fresh"].model isEqualToString:separatorNow().identity],
        @"the Karaoke page opens: Instruments is in (%.1f s on), and what both find is kept as Combined's", CFAbsoluteTimeGetCurrent() - began);
    int loads = atomic_load(&sg_stemsLoads);
    SAY(becomes(3, ^{ return (BOOL)(stemsNow() == 1); }) && separatorNow() == voice && toldStems() == 1, @"the page gone: the voice model alone again, the same one");
    pageShows(0.3);
    SAY(stemsNow() == 3 && atomic_load(&sg_stemsLoads) == loads, @"back on it soon after: both at once, nothing loads");
    becomes(3, ^{ return (BOOL)(stemsNow() == 1); });
    SGSetSingInstrument(SGKeySingDrums, 0.5);
    // Once the song's other file is open.
    BOOL (^apart)(void) = ^{ return (BOOL)(stemsNow() == 3); };
    BOOL in = becomes(0.5, apart) && SGSingLoaderPartsFastState() == SGSingFastReady;
    SAY(in && atomic_load(&sg_stemsLoads) == loads && !becomes(2.5, ^{ return (BOOL)(stemsNow() == 1); }), @"the drums at half: both, page or not");
    SGSetSingInstrument(SGKeySingDrums, 1);
    SAY(stemsNow() == 1, @"back at 100%%: the voice model alone at once");
    SAY(becomes(4, ^{ return (BOOL)(SGSingLoaderPartsFastState() == SGSingFastNone); }) && SGSingLoaderSeparator() == voice, @"the time kept over: Instruments is gone, the voice model not");
    // Restored from a backup, or set by the phone's driver: nobody calls a setter.
    [defaults setDouble:0.3 forKey:SGKeySingBass];
    SAY(becomes(4, ^{ return (BOOL)(stemsNow() == 3); }), @"a level written behind its back is seen by the watch");
    [defaults removeObjectForKey:SGKeySingBass];
    SAY(becomes(2, ^{ return (BOOL)(stemsNow() == 1); }), @"and reset, too");

    SGSetStageOn(YES);
    SAY(stemsNow() == 1, @"the stage on with everything home: the voice model alone");
    SGStageShown(YES);
    SAY(becomes(4, ^{ return (BOOL)(stemsNow() == 3); }), @"its page shown: both");
    SGStageShown(NO);
    SAY(stemsNow() == 1, @"gone: not");
    SGSetStageSpot(SGStageBass, (SGStageSpot){40, 3});
    SAY(becomes(0.5, apart), @"the bass moved: both");
    SGStageResetSpots();
    SAY(stemsNow() == 1, @"put back: not");
    SGSetStageOn(NO);

    // The iPhone locked with the page open.
    pageShows(1.5);
    sg_active = NO;
    SGSingLoaderSetForeground(NO);
    SAY(stemsNow() == 3 && becomes(3, ^{ return (BOOL)(stemsNow() == 1); }), @"locked with the page open: the voice model alone a second later");
    sg_active = YES;
    SGSingLoaderSetForeground(YES);

    // Songs kept.
    plays(@"spotify:track:sung", 20, nil);
    SAY(!needs(), @"a song kept from the voice model alone: no model");
    sg_linesReadAt = CFAbsoluteTimeGetCurrent();
    apply();
    SAY(needs() && becomes(4, ^{ pageShows(0.1); return (BOOL)(stemsNow() == 3); }) && toldStems() == 3, @"the page open on it: the models are wanted, and both find it anew");
    SAY(sg_fulls[@"spotify:track:sung"].savedSeconds == 0 && sg_songs[@"spotify:track:sung"].savedSeconds > 170, @"into the song's other file, the one of the vocals as it was");
    becomes(3, ^{ return (BOOL)!sg_apart; });
    SAY(!needs() && toldStems() == 1, @"the page gone: what was kept serves again");
    // Sung with the page open, and the page gone: its vocals count for the voice model alone.
    plays(@"spotify:track:both", 20, nil);
    pageShows(0.5);
    SGSingSong *song = sg_fulls[@"spotify:track:both"];
    static uint8_t prints[kSGSingMostRecordFrames * kSGSingPrintBytes], masks[kSGSingMostRecordFrames * kSGSingMaskBands * 2 * kSGSingMostStems];
    int stretch = [song addSegmentAt:0];
    for (int at = 0; at < 60 * 43; at += kSGSingMostRecordFrames) [song addFrames:kSGSingMostRecordFrames from:at to:stretch prints:prints masks:masks];
    song = nil;
    becomes(3, ^{ return (BOOL)!sg_apart; });
    SAY(becomes(1, ^{ return (BOOL)(sg_songs[@"spotify:track:both"].savedSeconds > 55); }) && !sg_fulls.count, @"sung with the page open and closed again: %.0f s of its vocals serve",
        sg_songs[@"spotify:track:both"].savedSeconds);
    plays(@"spotify:track:mixed", 20, nil);
    SAY(!needs() && sg_songs[@"spotify:track:mixed"].savedSeconds > 170, @"a song kept with both: no model for the vocals alone");
    SGSingLoaderPurge(@"the harness");
    sg_linesReadAt = CFAbsoluteTimeGetCurrent();
    apply();
    pageShows(0.4);
    SAY(!modelNeeded() && toldStems() == 3 && !SGSingLoaderSeparator(), @"nor for the page, with no model in at all: the kept drums and bass are told");
    sg_toldNone = 0;
    becomes(3, ^{ return (BOOL)!sg_apart; });
    turn(0.3);
    SAY(!sg_apart && !sg_toldNone && sg_toldParts == 1 && !sg_fulls.count, @"the page gone: straight on from the vocals kept, never without a song");
    plays(@"spotify:track:sung", 20, nil);
    needs();
    SGSingLoaderSetForeground(NO);
    sg_linesReadAt = CFAbsoluteTimeGetCurrent();
    apply();
    pageShows(0.4);
    SAY(modelNeeded() && toldStems() == 1, @"the vocals alone kept and no model in yet: they go on until it is");
    SGSingLoaderSetForeground(YES);
    becomes(3, ^{ return (BOOL)!sg_apart; });

    // What the page says, with the sound running.
    plays(@"spotify:track:fresh", 10, nil);
    SGSingLoaderPurge(@"the harness");
    apply();
    becomes(5, ^{ return (BOOL)(stemsNow() == 1); });
    SGSingEngine *engine = atomic_load(&sg_engine);
    __block atomic_bool running = true;
    dispatch_semaphore_t ended = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        float left[1024], right[1024];
        while (atomic_load(&running)) {
            SGSingEngineRender(engine, 1024, left, right, hiss, NULL);
            usleep(1024 * 1000000 / 44100);
        }
        dispatch_semaphore_signal(ended);
    });
    becomes(8, ^{ return (BOOL)(SGSingEngineReadStats(engine).ready > 2); });
    NSString *before = textOf(SGSingStateSinging);
    began = CFAbsoluteTimeGetCurrent();
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    while (CFAbsoluteTimeGetCurrent() - began < 4) {
        pageShows(0.05);
        NSString *text = textOf(SGSingStateSinging);
        if (![text isEqualToString:words.lastObject]) [words addObject:text];
        if (!partsLate()) break;
    }
    SAY([before hasPrefix:@"On, "] && words.count >= 2 && [words[0] isEqualToString:@"Loading the voice model"] && [words.lastObject hasPrefix:@"On, "],
        @"the page says %@, then %@ (%.1f s, the drums and the bass apart in what plays)", before, [words componentsJoinedByString:@", then "], CFAbsoluteTimeGetCurrent() - began);
    // The rest at 0 while the voice model is alone: the drums and the bass are in what it would take.
    becomes(3, ^{ return (BOOL)!sg_apart; });
    SGSingLoaderPurge(@"the harness");
    SGSingEngineFlush(engine);
    apply();
    becomes(8, ^{ return (BOOL)(stemsNow() == 1 && SGSingEngineReadStats(engine).ready > 2); });
    SGSetSingInstrument(SGKeySingOther, 0);
    float early = sg_toldOther;
    BOOL late = partsLate() || stemsNow() == 1;
    SAY(late && early == 1 && becomes(5, ^{ return (BOOL)(sg_toldOther == 0); }) && !partsLate() && stemsNow() == 3, @"the rest at 0: the band stays until the drums and the bass are apart, then the rest goes");
    SGSetSingInstrument(SGKeySingOther, 1);
    sg_stemsFail = true;
    becomes(3, ^{ return (BOOL)!sg_apart; });
    SGSingLoaderPurge(@"the harness");
    apply();
    becomes(3, ^{ return (BOOL)(stemsNow() == 1); });
    BOOL told = becomes(4, ^{ pageShows(0.05); return (BOOL)(SGSingLoaderPartsError() && partsLate()); });
    SAY(told && [detailOf(SGSingStateSinging) containsString:@"The vocals work without it"], @"Instruments refused: the vocals go on, and the page says why: %@", detailOf(SGSingStateSinging));
    sg_stemsFail = false;
    atomic_store(&running, false);
    dispatch_semaphore_wait(ended, DISPATCH_TIME_FOREVER);
}

int main(void) {
    @autoreleasepool {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        for (NSString *key in defaults.dictionaryRepresentation.allKeys) if ([key hasPrefix:@"spotifyglass.sing"]) [defaults removeObjectForKey:key];
        SGSingCacheUse([NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"sing-songs-%d", getpid()]]], 1LL << 40);
        standInFiles(@"separator-light.mlmodelc", @{@"metadata.json": @2383, @"coremldata.bin": @484, @"analytics/coremldata.bin": @243, @"model.mil": @715945, @"weights/weight.bin": @30040968});
        [defaults setObject:@(SGSingModelLight) forKey:SGKeySingModel];
        SGPrefsChanged();
        SAY(SGSingModelCurrentState() == SGSingModelReady && SGSingModelIdentity(SGSingModelURLs()).length == 5 * 16, @"a downloaded model is known by its files' checksums");
        keep(@"spotify:track:whole", 0, 179);
        keep(@"spotify:track:other", 0, 179);
        keep(@"spotify:track:part", 0, 100);
        // Its engine and its switch, without the load apply() would start.
        atomic_store(&sg_engine, SGSingEngineCreate());
        SGSetEnabled(SGKeySing, YES);
        sg_active = YES;

        plays(@"spotify:track:whole", 10, nil);
        updateSongs();
        SAY(!modelNeeded(), @"while what is kept of the song is being opened, no model is wanted");
        SAY(!needs(), @"kept whole, the queue's last track: no model");
        plays(@"spotify:track:part", 10, nil);
        SAY(!needs(), @"kept to 100 s, at 10 s: no model yet");
        plays(@"spotify:track:part", 80, nil);
        SAY(needs(), @"at 80 s: the model is wanted ahead of the gap");
        plays(@"spotify:track:part", 120, nil);
        SAY(needs(), @"past what is kept: wanted");
        plays(@"spotify:track:new", 0, nil);
        SAY(needs(), @"a song not sung before: wanted");
        plays(@"spotify:track:whole", 100, @"spotify:track:new");
        SAY(!needs(), @"kept whole with a new one after it, 80 s before its end: let go");
        plays(@"spotify:track:whole", 130, @"spotify:track:new");
        SAY(!needs(), @"50 s before its end: still not wanted");
        plays(@"spotify:track:whole", 160, @"spotify:track:new");
        SAY(needs(), @"20 s before it: wanted for the next");
        plays(@"spotify:track:whole", 130, @"spotify:track:new");
        SAY(needs(), @"once wanted it is not let go for less than a minute kept");
        plays(@"spotify:track:whole", 160, @"spotify:track:other");
        SAY(!needs(), @"the next one is kept too: let go");
        plays(@"spotify:track:whole", 20, @"spotify:track:new");
        needs();
        sg_leaving = YES;
        SAY(modelNeeded(), @"Spotify leaves the front with a new song to come: wanted, as none loads in the background");
        plays(@"spotify:track:whole", 20, nil);
        SAY(!needs(), @"with nothing to come: not");
        sg_leaving = NO;

        plays(@"spotify:track:whole", 170, @"spotify:track:other");
        needs();
        unsigned was = sg_playing.serial, next = sg_following.serial;
        plays(@"spotify:track:other", 0, @"spotify:track:new");
        needs();
        SAY(sg_playing.serial == next && sg_before.serial == was && [sg_before.track isEqualToString:@"spotify:track:whole"], @"the next track reached is the one told ahead, and the last one is told till its end has played");
        plays(@"spotify:track:other", 60, @"spotify:track:new");
        needs();
        SAY(sg_playing.serial != next && !sg_before.track, @"a jump in it that was not asked for here is a place of its own");
        was = sg_playing.serial;
        plays(@"spotify:track:other", 60.8, @"spotify:track:new");
        needs();
        SAY(sg_playing.serial == was, @"a clock corrected by 0.8 s is not");
        plays(@"spotify:track:whole", 170, nil);
        sg_state.options.repeatingTrack = YES;
        needs();
        was = sg_playing.serial, next = sg_following.serial;
        plays(@"spotify:track:whole", 0, nil);
        sg_state.options.repeatingTrack = YES;
        needs();
        SAY(sg_playing.serial == next && sg_before.serial == was, @"the same track again on repeat follows itself");
        SAY(!modelNeeded() && sg_songs.count == 1, @"with no model, and the songs no longer near are let go (%lu held)", (unsigned long)sg_songs.count);

        // Kept but for 60.5 to 75 s, about where the model rests between the lines: from 60 to 76 s (SingParts.m).
        keep(@"spotify:track:rested", 0, 60.5);
        keep(@"spotify:track:rested", 75, 179);
        BOOL (^wanted)(void) = ^BOOL {
            updateSongs();
            updatePart();
            return needs();
        };
        SGSetEnabled(SGKeySingBreaks, YES);
        plays(@"spotify:track:rested", 50, nil);
        SAY(wanted(), @"a gap in a song with no lyrics yet: wanted");
        sg_lyricsOf = @"rested";
        SAY(!wanted(), @"a gap the model rests through as it did before, and all else kept: not wanted");
        SGSetEnabled(SGKeySingBreaks, NO);
        SAY(wanted(), @"no rest in long breaks any more: wanted");
        SGSetEnabled(SGKeySingBreaks, YES);
        SAY(!wanted(), @"and again: not");
        sg_linesReadAt = CFAbsoluteTimeGetCurrent();
        SAY(wanted(), @"the Karaoke page shows, so nothing rests: wanted at once");
        sg_linesReadAt = 0;
        SAY(!wanted(), @"and gone again: not");
        SGSetEnabled(SGKeyStage, YES);
        SAY(wanted(), @"with the stage on, which a turned head can start: wanted");
        SGSetEnabled(SGKeyStage, NO);
        sg_lyricsOffset = -1500;
        SAY(wanted(), @"lyrics moved 1.5 s back, so the rest ends before the gap does: wanted");
        sg_lyricsOffset = 1500;
        SAY(wanted(), @"1.5 s on, so it begins after the gap does: wanted");
        sg_lyricsOffset = 300;
        SAY(!wanted(), @"0.3 s on: not");
        sg_lyricsOffset = 0;
        SGSetEnabled(SGKeySingBreaks, NO);
        sg_lyricsOf = nil;
        plays(@"spotify:track:whole", 20, nil);
        needs();

        BOOL before = modelNeeded();
        atomic_store(&sg_commandAt, CFAbsoluteTimeGetCurrent());
        plays(@"spotify:track:part", 150, nil);
        updateSongs();
        SAY(modelNeeded() == before && [sg_playing.track isEqualToString:@"spotify:track:whole"], @"until a skip lands nothing changes");
        atomic_store(&sg_commandAt, 0);
        SAY(needs(), @"landed, it does");

        plays(@"spotify:track:whole", 20, nil);
        needs();
        [defaults setObject:@(SGSingModelFull) forKey:SGKeySingModel];
        SGPrefsChanged();
        updateSongs();
        SAY(!sg_songsModel && !sg_songs.count && modelNeeded(), @"another model, not on the iPhone: nothing kept counts");
        [defaults setObject:@(SGSingModelLight) forKey:SGKeySingModel];
        SGPrefsChanged();
        SAY(!needs(), @"and back: it does again");
        SGSetEnabled(SGKeySing, NO);
        was = sg_playing.serial;
        SGSingForgetSongs();
        SGSetEnabled(SGKeySing, YES);
        SAY(sg_playing.serial != was && [sg_playing.track isEqualToString:@"spotify:track:whole"], @"deleted in the middle of a song: what is kept of the rest begins a stretch of its own");
        SAY(needs() && [SGSingCacheSummary() isEqualToString:@"None"], @"deleted: None, and the model is wanted again");
        combined();
        puts(sg_wrong ? "FAILED" : "all passed");
        fflush(stdout);
        _exit(sg_wrong != 0);
    }
}
