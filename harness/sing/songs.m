// When Karaoke wants its voice model and which song it tells the engine plays, checked on the Mac with Sing.x itself
// (settings.sh builds it for Mac Catalyst; no window, no sound, no model): songs kept whole, in part and not at all, the
// next track, repeat, a seek of another device's, Spotify in the background, and the songs deleted.
// sim/main.m, its main renamed, gives the player and the rest of Spotify that Sing.x asks for.
#include "build/settings/Sing.m"
#import "Shared/ModelDownload/SGModelStore.h"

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

static void keep(NSString *name, double from, double to) {
    __block BOOL done = NO;
    SGSingCacheOpen(name, SGSingModelIdentity(SGSingModelURLs()), 1, ^(SGSingSong *song) {
        static uint8_t prints[kSGSingMostRecordFrames * kSGSingPrintBytes], masks[kSGSingMostRecordFrames * kSGSingMaskBands * 2];
        int segment = [song addSegmentAt:from], frames = (int)((to - from) * kSGSingRate / kSGSingMaskHop);
        for (int at = 0; at < frames; at += kSGSingMostRecordFrames) [song addFrames:MIN(kSGSingMostRecordFrames, frames - at) from:at to:segment prints:prints masks:masks];
        [song flush];
        done = YES;
    });
    while (!done) turn(0.02);
}

// The light model's files, empty but of their sizes.
static void standInModel(void) {
    NSURL *folder = [SGSingModels().folder URLByAppendingPathComponent:@"separator-light.mlmodelc"];
    NSDictionary *sizes = @{@"metadata.json": @2383, @"coremldata.bin": @484, @"analytics/coremldata.bin": @243, @"model.mil": @715945, @"weights/weight.bin": @30040968};
    for (NSString *name in sizes) {
        NSURL *file = [folder URLByAppendingPathComponent:name];
        [NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [NSData.data writeToURL:file atomically:YES];
        truncate(file.fileSystemRepresentation, [sizes[name] longLongValue]);
    }
}

int main(void) {
    @autoreleasepool {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        for (NSString *key in defaults.dictionaryRepresentation.allKeys) if ([key hasPrefix:@"spotifyglass.sing"]) [defaults removeObjectForKey:key];
        SGSingCacheUse([NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"sing-songs-%d", getpid()]]], 1LL << 40);
        standInModel();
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
        puts(sg_wrong ? "FAILED" : "all passed");
        fflush(stdout);
        _exit(sg_wrong != 0);
    }
}
