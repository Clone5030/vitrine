// What Cancel on Pixie's Lyrics page leaves of the song whose lyrics are being asked for (OfflineLyrics.x). The sources, the
// store and Pixie stand in; a request stays out until the check ends it. One case a run, as the queue starts empty once.
#import <Network/Network.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "PixieDownloads.h"

#define CHECK(c, what) do { if (!(c)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, what); exit(1); } printf("  ok  %s\n", what); } while (0)

// In memory, as a Mac binary's are the Mac's.
static NSMutableDictionary *sg_store;
__attribute__((constructor)) static void keepSettingsHere(void) {
    sg_store = [NSMutableDictionary dictionary];
    void (^put)(SEL, id) = ^(SEL name, id block) {
        method_setImplementation(class_getInstanceMethod(NSUserDefaults.class, name), imp_implementationWithBlock(block));
    };
    for (NSString *name in @[@"objectForKey:", @"arrayForKey:", @"stringForKey:"])
        put(NSSelectorFromString(name), ^id(id self, NSString *key) { return sg_store[key]; });
    put(@selector(setObject:forKey:), ^(id self, id value, NSString *key) { sg_store[key] = value; });
    put(@selector(removeObjectForKey:), ^(id self, NSString *key) { [sg_store removeObjectForKey:key]; });
}

BOOL SAPOfflineLyricsPatched(void);
__attribute__((used, visibility("default"))) BOOL SAPOfflineLyricsPatched(void) { return YES; }
BOOL SGPixieLoaded(void) { return YES; }

static nw_path_monitor_update_handler_t sg_network;
static nw_path_status_t sg_status = nw_path_status_satisfied;
void SGHarnessNetwork(nw_path_monitor_t monitor, nw_path_monitor_update_handler_t handler) { sg_network = handler; }
nw_path_status_t SGHarnessStatus(nw_path_t path) { return sg_status; }
static void network(nw_path_status_t status) {
    sg_status = status;
    sg_network((nw_path_t)[NSObject new]);
}

@implementation SGLyricsResult
@end
static NSMutableArray<NSString *> *sg_asked, *sg_kept;
static void (^sg_out)(SGLyricsResult *);
void SGLyricsFetchFilled(NSString *trackID, void (^done)(SGLyricsResult *result)) {
    [sg_asked addObject:trackID];
    sg_out = done;
}

@interface SGOfflineLyricsStore : NSObject
@end
@implementation SGOfflineLyricsStore
+ (void)save:(NSString *)trackID texts:(NSArray *)texts starts:(NSArray *)starts synced:(BOOL)synced provider:(NSString *)provider done:(void (^)(NSString *))done {
    [sg_kept addObject:trackID];
    done(nil);
}
+ (void)remove:(NSArray *)trackIDs done:(void (^)(NSString *))done { done(nil); }
+ (void)lines:(NSString *)trackID done:(void (^)(NSArray *, NSArray *, BOOL, NSString *))done { done(nil, nil, NO, nil); }
+ (void)statistics:(void (^)(NSArray<NSString *> *, int64_t))done { done(sg_kept, 0); }
@end

NSString *const SGImportedLRCKey = @"lrc";
NSNotificationName const SGImportedLRCDidChangeNotification = @"imported", SGLyricsRenamedNotification = @"renamed";
NSArray<NSString *> *SGImportedLRCFiles(void) { return @[]; }
NSArray<NSString *> *SGLyricsOrder(void) { return @[@"source"]; }
SGLyricsProvider *SGLyricsProviderFor(NSString *key) { return nil; }
BOOL SGLyricsEnabled(void) { return YES; }
BOOL SGSpicyLyricsKeySet(void) { return NO; }
BOOL SGLyricsJoinsPair(void) { return NO; }
void SGLyricsNoteTrackNames(NSString *trackID, NSString *title, NSString *artist) {}
id SGLyricsKeptAnswer(NSString *trackID) { return nil; }
void SGLyricsRestoreKept(NSString *trackID, id kept) {}
NSString *SGKaraokePlayingTrack(void) { return nil; }
NSArray<SGKaraokeLine *> *SGKaraokeEstimatedLines(NSArray<NSNumber *> *starts, NSArray<NSString *> *texts) { return nil; }
NSArray<SGKaraokeLine *> *SGKaraokeStaticLines(NSArray<NSString *> *texts) { return nil; }
NSString *SGL(NSString *english) { return english; }
BOOL SGFlag(NSString *key, BOOL fallback) { return fallback; }
void SGPrefsWriteUnmemoized(void (^write)(void)) { write(); }
void SGLogRemember(NSString *line) {}

@interface SGPixieLyricsBridge : NSObject
+ (void)downloadForTracks:(NSArray<NSDictionary *> *)tracks;
+ (void)cancelDownloads;
@end

static NSArray *again(void) { return sg_store[@"spotifyglass.pixieOfflineLyricsRefresh"]; }
static void run(NSTimeInterval seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *what = @(argv[1]);
        sg_asked = [NSMutableArray array];
        sg_kept = [NSMutableArray array];
        if ([what isEqualToString:@"refresh"]) [sg_kept addObjectsFromArray:@[@"three", @"four"]];
        run(0.2);
        NSArray *page = @[@{@"uri": @"spotify:track:one", @"name": @"One"}, @{@"uri": @"spotify:track:two", @"name": @"Two"}];
        if ([what isEqualToString:@"refresh"]) {
            CHECK(sg_asked.count == 1 && again().count == 2, "with other sources the saved songs are asked about again");
            [SGPixieLyricsBridge downloadForTracks:page];
            [SGPixieLyricsBridge cancelDownloads];
            sg_out(nil);
            run(1.3);
            CHECK(!again() && sg_asked.count == 1, "and Cancel ends that too, after a download was begun beside it");
            return 0;
        }
        if ([what isEqualToString:@"offline"]) {
            [SGPixieLyricsBridge downloadForTracks:page];
            [NSNotificationCenter.defaultCenter postNotificationName:@"SAPOfflineLyricsRequested" object:nil userInfo:@{@"tracks": @[@"spotify:track:own"]}];
            network(nw_path_status_unsatisfied);
            sg_out(nil);
            run(1.3);
            CHECK([sg_asked isEqual:@[@"one"]] && again().count == 3, "with no network nothing is asked about, and all is kept");
            [SGPixieLyricsBridge cancelDownloads];
            network(nw_path_status_satisfied);
            run(1.3);
            CHECK([sg_asked isEqual:(@[@"one", @"own"])], "after Cancel only a download's own song is asked about once the network is back");
            return 0;
        }
        if ([what isEqualToString:@"download"]) {
            [NSNotificationCenter.defaultCenter postNotificationName:@"SAPOfflineLyricsRequested" object:nil userInfo:@{@"tracks": @[@"spotify:track:own"]}];
            [SGPixieLyricsBridge downloadForTracks:page];
            [SGPixieLyricsBridge cancelDownloads];
            CHECK([sg_asked isEqual:@[@"own"]], "a download's own song is asked about first");
            sg_out(nil);
            CHECK([again() isEqual:@[@"own"]], "Cancel on the page leaves a download's own song, which is asked about again");
            run(1.3);
            CHECK(sg_asked.count == 1, "and none of the page's");
            return 0;
        }
        [SGPixieLyricsBridge downloadForTracks:page];
        CHECK([sg_asked isEqual:@[@"one"]], "one song at a time is asked about");
        if ([what isEqualToString:@"fail"]) {
            sg_out(nil);
            CHECK([again() isEqual:@[@"one"]], "a song whose request failed is kept for later");
            run(1.3);
            CHECK([sg_asked isEqual:(@[@"one", @"two"])], "and the next one asked about");
            [SGPixieLyricsBridge cancelDownloads];
            SGLyricsResult *result = [SGLyricsResult new];
            result.texts = @[@"a line"];
            sg_out(result);
            CHECK([sg_kept isEqual:@[@"two"]], "lyrics that arrive after Cancel are saved");
            CHECK(!again(), "and nothing is left to ask about");
        } else {
            [SGPixieLyricsBridge cancelDownloads];
            sg_out(nil);
            CHECK(!again(), "a song whose request fails after Cancel is not asked about again");
            run(1.3);
            CHECK(sg_asked.count == 1, "nor are the others");
            [SGPixieLyricsBridge downloadForTracks:page];
            sg_out(nil);
            CHECK([again() isEqual:@[@"one"]], "asked for anew, it is kept again");
        }
    }
    return 0;
}
