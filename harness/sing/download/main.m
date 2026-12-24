// The voice model's download (SGSingModel.m) as the tweak compiles it, run on the Mac against Hugging Face: what the
// old model's download left, stood in by files of their sizes, is deleted at launch; the four small files of
// separator-ane.mlmodelc and part of its weights come in, the download is stopped, and the next one carries the weights
// on from where the stop left them (a 206 from the server) through to the move into place.
//
//     ./build.sh && CFFIXED_USER_HOME=<empty dir> ../build/download [stop at, 0 to 1 of the weights]
//
// `update` starts from the old model (separator.mlmodelc, stood in by files of its sizes) instead: kept and used until
// the new one is downloaded, then deleted.
//
//     ./build.sh && CFFIXED_USER_HOME=<empty dir> ../build/download update
//
// `dev` checks the dev folder instead: used only with every file in it and only on a FLEX build (a FLEXManager class),
// the model then Ready without a download.
//
//     ./build.sh && CFFIXED_USER_HOME=<empty dir> ../build/download dev
//
// `light` chooses the light model (separator-light.mlmodelc) with the full one on the iPhone, downloads it, switches
// back and forth and removes each (checkLight).
//
//     ./build.sh && CFFIXED_USER_HOME=<empty dir> ../build/download light
//
// `combined` checks Combined, the full model and Instruments together, with stand-ins of their sizes and no download:
// what is missing, the sizes it says, and what each removal takes (checkCombined).
//
//     ./build.sh && CFFIXED_USER_HOME=<empty dir> ../build/download combined
// `drops` checks a connection that keeps breaking, against a server of its own on this Mac: the fourth break ends the
// download, and the next one carries on from there (checkDrops).
//
//     ./build.sh && CFFIXED_USER_HOME=<empty dir> ../build/download drops
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#import <netinet/in.h>
#import <objc/runtime.h>
#import <sys/socket.h>
#import "Shared/ModelDownload/SGModelStore.h"
#import "Shared/Sing/Sing.h"

static int failures;
#define CHECK(ok, ...) do { BOOL _ok = (ok); if (!_ok) failures++; printf("%s %s\n", _ok ? "PASS" : "FAIL", [NSString stringWithFormat:__VA_ARGS__].UTF8String); } while (0)

static void runUntil(BOOL (^done)(void), NSTimeInterval limit) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:limit];
    while (!done() && end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, false);
}

// Files of these sizes, sparse, at these paths under `folder`.
static void standIn(NSURL *folder, NSDictionary<NSString *, NSNumber *> *files) {
    for (NSString *path in files) {
        NSURL *file = [folder URLByAppendingPathComponent:path];
        [NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [NSFileManager.defaultManager createFileAtPath:file.path contents:nil attributes:nil];
        truncate(file.fileSystemRepresentation, files[path].longLongValue);
    }
}

static BOOL exists(NSURL *url) {
    return [NSFileManager.defaultManager fileExistsAtPath:url.path];
}

// The dev folder: not loaded with a file missing (Core ML would crash on it), nor outside a FLEX build; on one it is
// the model, Ready without a download.
static int checkDev(NSURL *sing) {
    NSURL *dev = [[sing URLByAppendingPathComponent:@"dev"] URLByAppendingPathComponent:@"separator-ane.mlmodelc"];
    standIn(dev, @{@"metadata.json": @2333, @"coremldata.bin": @388, @"analytics/coremldata.bin": @243, @"model.mil": @1346642});
    CHECK(!SGSingModelURL() && SGSingModelCurrentState() == SGSingModelMissing, @"a dev copy missing weights/weight.bin is not loaded");
    standIn(dev, @{@"weights/weight.bin": @209077208});
    SGSingCancelModelDownload();   // nothing to stop: it has the folders looked at again
    CHECK(!SGSingModelURL(), @"a whole dev copy is not loaded outside a FLEX build");
    objc_registerClassPair(objc_allocateClassPair(NSObject.class, "FLEXManager", 0));
    SGSingCancelModelDownload();
    CHECK(SGSingModelCurrentState() == SGSingModelReady && [SGSingModelURL().path isEqualToString:dev.path],
          @"on a FLEX build it is the model, Ready without a download (%@)", SGSingModelURL().path);
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures ? 1 : 0;
}

// The old model on the iPhone, the new one not: the old one is kept, is the model Karaoke loads and reads as an update
// available; it stays so while the update downloads, and goes as soon as the update is in. A launch that finds both
// deletes the old one.
static int checkUpdate(NSURL *sing) {
    NSURL *old = [sing URLByAppendingPathComponent:@"separator.mlmodelc"];
    NSDictionary *oldFiles = @{@"metadata.json": @2431, @"coremldata.bin": @507, @"analytics/coremldata.bin": @243, @"model.mil": @669061,
                               @"weights/weight.bin": @488986336};
    standIn(old, oldFiles);
    SGSingRemoveOldModel();
    CHECK(exists(old), @"at launch, with the new model not in, the old one is kept");
    CHECK(SGSingModelCurrentState() == SGSingModelReady && [SGSingModelURL().path isEqualToString:old.path] && SGSingModelUpdateAvailable(),
          @"it is the model, Ready, and the download reads as its update (%@)", SGSingModelURL().lastPathComponent);
    CHECK(SGSingModelProgress() == 0 && SGSingModelPausedBytes() == 0, @"the update is not downloaded");
    printf("the model on the iPhone reads %s, its update %s\n", SGSingModelInUseSizeText().UTF8String, SGSingModelSizeText().UTF8String);

    SGSingDownloadModelOverCellular();
    __block BOOL readyThroughout = YES, sawUpdating = NO;
    runUntil(^BOOL {
        readyThroughout &= SGSingModelCurrentState() == SGSingModelReady;
        if (SGSingModelUpdateDownloading()) {
            sawUpdating = YES;
            readyThroughout &= [SGSingModelURL().path isEqualToString:old.path];
        }
        return !SGSingModelUpdateDownloading() && sawUpdating;
    }, 1800);
    CHECK(sawUpdating && readyThroughout, @"while the update downloads the old model stays the model, Ready");
    CHECK(!exists(old), @"the update in, the old model is deleted at once (%@)", SGSingModelError() ?: @"no error");
    CHECK(SGSingModelCurrentState() == SGSingModelReady && [SGSingModelURL().lastPathComponent isEqualToString:@"separator-ane.mlmodelc"] && !SGSingModelUpdateAvailable(),
          @"and the model is separator-ane.mlmodelc, no update left (%@)", SGSingModelURL().lastPathComponent);
    NSArray *left = [NSFileManager.defaultManager contentsOfDirectoryAtPath:sing.path error:nil];
    CHECK([left isEqualToArray:@[@"separator-ane.mlmodelc"]], @"nothing else in Sing/ (%@)", [left componentsJoinedByString:@", "]);

    standIn(old, oldFiles);
    SGSingRemoveOldModel();
    CHECK(!exists(old) && exists([sing URLByAppendingPathComponent:@"separator-ane.mlmodelc"]), @"a launch that finds both deletes the old one");
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures ? 1 : 0;
}

// Combined has no files of its own: Ready with both of its models in, their folders in the order they run; missing the one
// that is not, whose size is what the next download brings. The other models are never its parts.
static int checkCombined(NSURL *sing) {
    NSURL *full = [sing URLByAppendingPathComponent:@"separator-ane.mlmodelc"], *stems = [sing URLByAppendingPathComponent:@"separator-stems.mlmodelc"];
    NSDictionary *fullFiles = @{@"metadata.json": @2333, @"coremldata.bin": @388, @"analytics/coremldata.bin": @243, @"model.mil": @1346642,
                                @"weights/weight.bin": @209077208};
    NSDictionary *stemsFiles = @{@"metadata.json": @2482, @"coremldata.bin": @493, @"analytics/coremldata.bin": @243, @"model.mil": @541661,
                                 @"weights/weight.bin": @21359424};
    SGModelStore *store = SGSingModels();
    NSString *both = SGModelBytes(210426814 + 21904303);
    SGSetSingChosenModel(SGSingModelCombined);
    CHECK(SGSingModelCurrentState() == SGSingModelMissing && !SGSingModelURLs() && store.missing.count == 2 && [store.sizeText isEqualToString:both] && [store.downloadText isEqualToString:both],
          @"with neither model it is missing both, %@ in all", store.sizeText);

    standIn(full, fullFiles);
    standIn([sing URLByAppendingPathComponent:@"separator-light.mlmodelc"], @{@"weights/weight.bin": @30040968});
    SGSingCancelModelDownload();   // nothing to stop: it has the folders looked at again
    CHECK(SGSingModelCurrentState() == SGSingModelMissing && [store.missing isEqualToArray:@[@(SGSingModelStems)]] && [store.sizeText isEqualToString:both]
          && [store.downloadText isEqualToString:SGModelBytes(21904303)], @"with the full model in it is missing Instruments, %@ of %@", store.downloadText, store.sizeText);
    [NSUserDefaults.standardUserDefaults setInteger:5000000 forKey:@"spotifyglass.sing.stems.downloadPaused"];
    CHECK(SGSingModelPausedBytes() == 5000000, @"and what came in of Instruments alone is what it carries on from");

    standIn(stems, stemsFiles);
    SGSingCancelModelDownload();
    NSArray *order = @[full.path, stems.path];
    CHECK(SGSingModelCurrentState() == SGSingModelReady && [[SGSingModelURLs() valueForKey:@"path"] isEqual:order] && [SGSingModelInUseSizeText() isEqualToString:both],
          @"with both in it is Ready, the full model first (%@)", [[SGSingModelURLs() valueForKey:@"lastPathComponent"] componentsJoinedByString:@", "]);
    // The folders count a few bytes of their own.
    CHECK(SGSingOtherModelsBytes() >= 30040968 && SGSingOtherModelsBytes() < 30100000, @"only Light is another model (%lld bytes)", SGSingOtherModelsBytes());
    SGSingDeleteOtherModels();
    CHECK(exists(full) && exists(stems) && !SGSingOtherModelsBytes(), @"removing the others leaves both of its models");

    SGSetSingChosenModel(SGSingModelStems);
    CHECK(SGSingModelCurrentState() == SGSingModelReady && SGSingModelURLs().count == 1, @"Instruments alone is the same copy");
    SGSingDeleteModel();
    SGSetSingChosenModel(SGSingModelCombined);
    CHECK(exists(full) && [store.missing isEqualToArray:@[@(SGSingModelStems)]], @"and with Instruments removed, Combined is missing it");
    SGSingDeleteModel();
    CHECK(exists(full), @"removing what came in of the missing one leaves the full model");
    standIn(stems, stemsFiles);
    SGSingCancelModelDownload();
    SGSingDeleteModel();
    CHECK(!exists(full) && !exists(stems) && store.missing.count == 2, @"removing Combined with both in takes both");

    // Every file already in the staging folders, so the run asks the server for none: it puts one model in and goes on to the other.
    standIn([sing URLByAppendingPathComponent:@"download-ane"], fullFiles);
    standIn([sing URLByAppendingPathComponent:@"download-stems"], stemsFiles);
    __block double least = 1, half = 0;
    __block BOOL throughout = YES;
    id watch = [NSNotificationCenter.defaultCenter addObserverForName:SGSingChangedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (store.downloading) least = MIN(least, store.progress), throughout &= [store.downloadText isEqualToString:both];
        if (store.downloading && exists(full) && !exists(stems)) half = store.progress;
    }];
    SGSingDownloadModel();
    runUntil(^BOOL { return !store.downloading; }, 30);
    [NSNotificationCenter.defaultCenter removeObserver:watch];
    CHECK(SGSingModelCurrentState() == SGSingModelReady && exists(full) && exists(stems) && !store.error, @"one download brings both models, one after the other (%@)", store.error ?: @"no error");
    CHECK(least == 0 && half > 0.9 && throughout, @"its progress is both's (%.3f with the full model in) and it reads %@ throughout", half, both);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeySingModel];
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures ? 1 : 0;
}

// Light chosen, with the full model and the old one on the iPhone (stood in by files of their sizes): the light model
// downloads from its own folder and is the model; the launch's cleanup leaves it alone; switching back and forth needs
// no download; removing the other model leaves the chosen one, and removing the chosen one leaves Sing/ empty.
static int checkLight(NSURL *sing) {
    NSURL *full = [sing URLByAppendingPathComponent:@"separator-ane.mlmodelc"], *light = [sing URLByAppendingPathComponent:@"separator-light.mlmodelc"];
    NSURL *old = [sing URLByAppendingPathComponent:@"separator.mlmodelc"];
    standIn(full, @{@"metadata.json": @2333, @"coremldata.bin": @388, @"analytics/coremldata.bin": @243, @"model.mil": @1346642,
                    @"weights/weight.bin": @209077208});
    standIn(old, @{@"model.mil": @669061});
    CHECK(SGSingChosenModel() == SGSingModelFull && [SGSingModelURL().path isEqualToString:full.path], @"the full model is the default");
    // The key changed another way (a settings import), with no generation bump: Light, not downloaded, is checked anyway.
    [NSUserDefaults.standardUserDefaults setInteger:SGSingModelLight forKey:SGKeySingModel];
    CHECK(!SGSingModelURL(), @"a key changed by another way is checked again: Light reads missing, not its folder unchecked (%@)", SGSingModelURL().path);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeySingModel];
    CHECK([SGSingModelURL().path isEqualToString:full.path], @"and the full model again once the key goes back");

    // Light's download stopped by a switch and Light removed at once: the stop's resume data, written later, does not
    // bring a file of it back.
    SGSetSingChosenModel(SGSingModelLight);
    SGSingDownloadModelOverCellular();
    runUntil(^BOOL { return SGSingModelProgress() >= 0.3 || SGSingModelCurrentState() != SGSingModelDownloading; }, 600);
    CHECK(SGSingModelCurrentState() == SGSingModelDownloading, @"Light's download runs into its weights (%.0f%%)", SGSingModelProgress() * 100);
    SGSetSingChosenModel(SGSingModelFull);
    SGSingDeleteOtherModels();
    runUntil(^BOOL { return NO; }, 5);
    NSArray *after = [NSFileManager.defaultManager contentsOfDirectoryAtPath:sing.path error:nil];
    CHECK(SGSingOtherModelsBytes() == 0 && ![[after componentsJoinedByString:@" "] containsString:@"light"],
          @"switched and removed mid-download, nothing of Light is left (%@)", [after componentsJoinedByString:@", "]);
    SGSetSingChosenModel(SGSingModelLight);
    CHECK(SGSingModelPausedBytes() == 0, @"and Light has no paused bytes");
    CHECK(SGSingModelCurrentState() == SGSingModelMissing && !SGSingModelURL(), @"chosen, Light reads missing: the full model does not stand in for it");
    CHECK(SGSingOtherModelsBytes() > 209077208, @"the other model's bytes count the full model and the old one (%lld)", SGSingOtherModelsBytes());
    printf("Light's size reads %s, the full model's %s\n", SGSingModelSizeText().UTF8String, [SGSingModels() sizeTextOf:SGSingModelFull].UTF8String);

    SGSingDownloadModelOverCellular();
    runUntil(^BOOL { return SGSingModelCurrentState() != SGSingModelDownloading; }, 900);
    CHECK(SGSingModelCurrentState() == SGSingModelReady && [SGSingModelURL().path isEqualToString:light.path],
          @"Light downloads from separator-light.mlmodelc, checked, and is the model (%@)", SGSingModelError() ?: SGSingModelURL().lastPathComponent);
    CHECK(exists(full), @"the full model is kept");
    SGSingRemoveOldModel();
    CHECK(exists(light) && SGSingModelCurrentState() == SGSingModelReady, @"the launch's cleanup leaves the light model alone");

    SGSetSingChosenModel(SGSingModelFull);
    CHECK([SGSingModelURL().path isEqualToString:full.path] && SGSingModelPausedBytes() == 0, @"switched back, the full model is the model at once");
    SGSetSingChosenModel(SGSingModelLight);
    CHECK([SGSingModelURL().path isEqualToString:light.path], @"and Light again");

    SGSingDeleteOtherModels();
    CHECK(!exists(full) && !exists(old) && exists(light) && SGSingOtherModelsBytes() == 0, @"removing the other model removes the full one and the old one, not Light");
    SGSingDeleteModel();
    NSArray *left = [NSFileManager.defaultManager contentsOfDirectoryAtPath:sing.path error:nil];
    CHECK(!left.count && SGSingModelCurrentState() == SGSingModelMissing, @"removing Light leaves Sing/ empty (%@)", [left componentsJoinedByString:@", "]);
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures ? 1 : 0;
}

// Serves `body` on a port of its own, which it returns: each of the first `drops` answers breaks off after `most` bytes.
static int sg_served;
static long long sg_from[16];   // where each answer began
static int serve(NSData *body, int drops, long long most) {
    int listener = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in address = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t length = sizeof address;
    if (bind(listener, (struct sockaddr *)&address, length) || listen(listener, 8) || getsockname(listener, (struct sockaddr *)&address, &length)) return 0;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        for (;;) {
            int client = accept(listener, NULL, NULL);
            if (client < 0) return;
            int on = 1;
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
            char request[8192];
            size_t got = 0;
            ssize_t n;
            while (got < sizeof request - 1 && (n = read(client, request + got, sizeof request - 1 - got)) > 0) {
                got += (size_t)n;
                request[got] = 0;
                if (strstr(request, "\r\n\r\n")) break;
            }
            const char *range = strcasestr(request, "range: bytes=");
            long long total = (long long)body.length, from = range ? atoll(range + strlen("range: bytes=")) : 0;
            int number = sg_served++;
            if (number < 16) sg_from[number] = from;
            NSMutableString *head = [NSMutableString stringWithFormat:@"HTTP/1.1 %@\r\nContent-Type: application/octet-stream\r\nAccept-Ranges: bytes\r\n"
                                     @"ETag: \"weights\"\r\nContent-Length: %lld\r\nConnection: close\r\n", range ? @"206 Partial Content" : @"200 OK", total - from];
            if (range) [head appendFormat:@"Content-Range: bytes %lld-%lld/%lld\r\n", from, total - 1, total];
            [head appendString:@"\r\n"];
            write(client, head.UTF8String, strlen(head.UTF8String));
            long long end = number < drops ? MIN(total, from + most) : total;
            while (from < end && (n = write(client, (const char *)body.bytes + from, (size_t)(end - from))) > 0) from += n;
            // What was sent is read before the connection goes.
            usleep(300000);
            close(client);
        }
    });
    return ntohs(address.sin_port);
}

static int checkDrops(void) {
    NSMutableData *body = [NSMutableData dataWithLength:8 << 20];
    arc4random_buf(body.mutableBytes, body.length);
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(body.bytes, (CC_LONG)body.length, digest);
    static char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(hex + 2 * i, 3, "%02x", digest[i]);
    static SGModelFile file;
    file = (SGModelFile){.path = @"weights.bin", .size = (long long)body.length, .sha256 = hex};
    static SGModelFiles model;
    model = (SGModelFiles){.folder = @"m", .staging = @"download-m", .pausedKey = @"spotifyglass.harness.paused", .files = &file, .count = 1};
    [NSUserDefaults.standardUserDefaults removeObjectForKey:model.pausedKey];
    int port = serve(body, 4, 1 << 20);
    SGModelStore *store = [[SGModelStore alloc] initWithModels:&model count:1 repo:[NSString stringWithFormat:@"http://127.0.0.1:%d/", port]
                                                       folder:@"Drops" key:@"spotifyglass.harness.model"];
    store.notification = @"harness";
    store.tag = @"drops";
    store.owner = @"the harness";
    store.noun = @"the file";
    [store downloadOverCellular];
    runUntil(^BOOL { return !store.downloading; }, 60);
    CHECK(store.error && sg_served == 4, @"the fourth break ends the download (%d answers, %@)", sg_served, store.error);
    CHECK(store.pausedBytes > 0, @"what came in counts as paused (%lld bytes)", store.pausedBytes);
    [store download];
    runUntil(^BOOL { return !store.downloading; }, 60);
    CHECK(sg_served == 5 && sg_from[4] > sg_from[3], @"the next download carries on from byte %lld, not from the start", sg_from[4]);
    CHECK(store.url && !store.error && !store.pausedBytes, @"and the file is in place and checked (%@)", store.error ?: @"no error");
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures ? 1 : 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        double stopAt = argc > 1 ? atof(argv[1]) : 0.2;
        NSURL *sing = [[[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject
            URLByAppendingPathComponent:@"Vitrine"] URLByAppendingPathComponent:@"Sing"];
        printf("the model goes to %s\n", sing.path.UTF8String);
        // The defaults outlive CFFIXED_USER_HOME's folder (cfprefsd keeps them): every check starts on the full model.
        [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeySingModel];
        if (argc > 1 && !strcmp(argv[1], "dev")) return checkDev(sing);
        if (argc > 1 && !strcmp(argv[1], "combined")) return checkCombined(sing);
        if (argc > 1 && !strcmp(argv[1], "light")) return checkLight(sing);

        if (argc > 1 && !strcmp(argv[1], "drops")) return checkDrops();

        if (argc > 1 && !strcmp(argv[1], "update")) return checkUpdate(sing);

        // A paused download of the old model, never finished.
        standIn([sing URLByAppendingPathComponent:@"download"], @{@"model.mil": @669061});
        standIn(sing, @{@"download-4.resume": @1000});
        [NSUserDefaults.standardUserDefaults setInteger:97000000 forKey:@"spotifyglass.sing.downloadPaused"];
        CHECK(SGSingModelCurrentState() == SGSingModelMissing && SGSingModelPausedBytes() == 97000000,
              @"no model, and the old model's paused download reads %lld bytes", SGSingModelPausedBytes());
        SGSingRemoveOldModel();
        CHECK(!exists([sing URLByAppendingPathComponent:@"download"]) && !exists([sing URLByAppendingPathComponent:@"download-4.resume"]),
              @"at launch the old download's staging folder and resume data are deleted");
        CHECK(SGSingModelPausedBytes() == 0, @"and the paused bytes, which were the old model's, are forgotten");
        printf("the model's size reads %s\n", SGSingModelSizeText().UTF8String);

        // The small files are 0.65% of the bytes, so the progress is nearly the weights' own. This Mac's network may count
        // as expensive, which the download otherwise waits out.
        SGSingDownloadModelOverCellular();
        runUntil(^BOOL { return SGSingModelProgress() >= stopAt || SGSingModelCurrentState() != SGSingModelDownloading; }, 900);
        double stopped = SGSingModelProgress();
        CHECK(SGSingModelCurrentState() == SGSingModelDownloading, @"the download runs into the weights (%.0f%%)", stopped * 100);
        SGSingCancelModelDownload();
        NSURL *resume = [sing URLByAppendingPathComponent:@"download-ane-4.resume"];
        runUntil(^BOOL { return exists(resume); }, 10);
        CHECK(exists(resume), @"the stop keeps the weights' resume data");
        CHECK(SGSingModelCurrentState() == SGSingModelMissing, @"stopped, the model is still missing");
        SGSingRemoveOldModel();
        CHECK(exists(resume) && exists([sing URLByAppendingPathComponent:@"download-ane"]), @"the launch's cleanup leaves this model's stopped download alone");

        // Started over, the first bytes read well under 1%; carried on, the stop's share.
        SGSingDownloadModel();
        __block double first = -1;
        runUntil(^BOOL {
            if (first < 0 && SGSingModelProgress() > 0.01) first = SGSingModelProgress();
            return SGSingModelCurrentState() != SGSingModelDownloading;
        }, 1800);
        CHECK(first >= stopped - 0.01, @"the next download carries on from %.0f%%, not from the start", first * 100);
        CHECK(!exists(resume), @"the resume data is used once");
        CHECK(SGSingModelCurrentState() == SGSingModelReady, @"the model is in place and checked (%@)", SGSingModelError() ?: @"no error");
        CHECK([SGSingModelURL().lastPathComponent isEqualToString:@"separator-ane.mlmodelc"], @"it is separator-ane.mlmodelc (%@)", SGSingModelURL().path);
        NSArray *inside = [NSFileManager.defaultManager contentsOfDirectoryAtPath:SGSingModelURL().path error:nil];
        CHECK(inside && ![[inside componentsJoinedByString:@" "] containsString:@"resume"], @"nothing but the model in its folder (%@)",
              [inside componentsJoinedByString:@", "]);
        NSArray *left = [NSFileManager.defaultManager contentsOfDirectoryAtPath:sing.path error:nil];
        CHECK([left isEqualToArray:@[@"separator-ane.mlmodelc"]], @"and nothing else in Sing/ (%@)", [left componentsJoinedByString:@", "]);
        printf("%s\n", failures ? "FAILED" : "all passed");
        return failures ? 1 : 0;
    }
}
