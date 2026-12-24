// The voice model's download (SGSingModel.m) as the tweak compiles it, run on the Mac against Hugging Face: legacy
// model files stay on the phone; the four small files of the default separator-anvuew-3p5s.mlmodelc and part of its
// weights come in, the download is stopped, and the next one carries the weights on from where the stop left them.
//
//     ./build.sh && CFFIXED_USER_HOME=<empty dir> ../build/download [stop at, 0 to 1 of the weights]
//
// `update` starts from the old model (separator.mlmodelc, stood in by files of its sizes) instead: kept and used until
// the default model is downloaded, then retained until the Full model is removed.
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
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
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

// The dev folder for the default model: not loaded with a file missing, nor outside a FLEX build; on one it is Ready.
static int checkDev(NSURL *sing) {
    NSURL *dev = [[sing URLByAppendingPathComponent:@"dev"] URLByAppendingPathComponent:@"separator-anvuew-3p5s.mlmodelc"];
    standIn(dev, @{@"metadata.json": @2286, @"coremldata.bin": @431, @"analytics/coremldata.bin": @243, @"model.mil": @2718285});
    CHECK(!SGSingModelURL() && SGSingModelCurrentState() == SGSingModelMissing, @"a dev copy missing weights/weight.bin is not loaded");
    standIn(dev, @{@"weights/weight.bin": @108012260});
    SGSingCancelModelDownload();   // nothing to stop: it has the folders looked at again
    CHECK(!SGSingModelURL(), @"a whole dev copy is not loaded outside a FLEX build");
    objc_registerClassPair(objc_allocateClassPair(NSObject.class, "FLEXManager", 0));
    SGSingCancelModelDownload();
    CHECK(SGSingModelCurrentState() == SGSingModelReady && [SGSingModelURL().path isEqualToString:dev.path],
          @"on a FLEX build it is the model, Ready without a download (%@)", SGSingModelURL().path);
    printf("%s\n", failures ? "FAILED" : "all passed");
    return failures ? 1 : 0;
}

// The old model on the iPhone, the new one not: it stays usable while the default model downloads, then remains on disk
// until the user removes the full model.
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
    CHECK(exists(old), @"the update leaves the old model in place");
    CHECK(SGSingModelCurrentState() == SGSingModelReady && [SGSingModelURL().lastPathComponent isEqualToString:@"separator-anvuew-3p5s.mlmodelc"] && !SGSingModelUpdateAvailable(),
          @"and the default model is separator-anvuew-3p5s.mlmodelc, no update left (%@)", SGSingModelURL().lastPathComponent);
    NSArray *left = [NSFileManager.defaultManager contentsOfDirectoryAtPath:sing.path error:nil];
    CHECK(left.count == 2 && [left containsObject:@"separator-anvuew-3p5s.mlmodelc"] && [left containsObject:@"separator.mlmodelc"],
          @"both models remain in Sing/ (%@)", [left componentsJoinedByString:@", "]);
    SGSingRemoveOldModel();
    CHECK(exists(old), @"a launch with both models keeps the old one");
    SGSingDeleteModel();
    CHECK(!exists(old) && !exists([sing URLByAppendingPathComponent:@"separator-anvuew-3p5s.mlmodelc"]),
          @"removing the full model also removes its old fallback");
    CHECK(![NSFileManager.defaultManager contentsOfDirectoryAtPath:sing.path error:nil].count,
          @"removing the Full model leaves no files behind");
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
    NSURL *full = [sing URLByAppendingPathComponent:@"separator-anvuew-3p5s.mlmodelc"], *light = [sing URLByAppendingPathComponent:@"separator-light.mlmodelc"];
    NSURL *old = [sing URLByAppendingPathComponent:@"separator.mlmodelc"];
    standIn(full, @{@"metadata.json": @2286, @"coremldata.bin": @431, @"analytics/coremldata.bin": @243, @"model.mil": @2718285,
                    @"weights/weight.bin": @108012260});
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
    CHECK(SGSingOtherModelsBytes() > 111000000, @"the other model's bytes count the full model and the old one (%lld)", SGSingOtherModelsBytes());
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

        if (argc > 1 && !strcmp(argv[1], "update")) return checkUpdate(sing);

        // Leftovers from the old default model remain until the Full model is removed.
        standIn([sing URLByAppendingPathComponent:@"download"], @{@"model.mil": @669061});
        standIn(sing, @{@"download-4.resume": @1000});
        [NSUserDefaults.standardUserDefaults setInteger:97000000 forKey:@"spotifyglass.sing.downloadPaused"];
        CHECK(SGSingModelCurrentState() == SGSingModelMissing && SGSingModelPausedBytes() == 0,
              @"the default model has no paused bytes of its own (%lld)", SGSingModelPausedBytes());
        SGSingRemoveOldModel();
        CHECK(exists([sing URLByAppendingPathComponent:@"download"]) && exists([sing URLByAppendingPathComponent:@"download-4.resume"]),
              @"launch keeps the old default model's staging folder and resume data");
        printf("the model's size reads %s\n", SGSingModelSizeText().UTF8String);

        // The small files are 0.65% of the bytes, so the progress is nearly the weights' own. This Mac's network may count
        // as expensive, which the download otherwise waits out.
        SGSingDownloadModelOverCellular();
        runUntil(^BOOL { return SGSingModelProgress() >= stopAt || SGSingModelCurrentState() != SGSingModelDownloading; }, 900);
        double stopped = SGSingModelProgress();
        CHECK(SGSingModelCurrentState() == SGSingModelDownloading, @"the download runs into the weights (%.0f%%)", stopped * 100);
        SGSingCancelModelDownload();
        NSURL *resume = [sing URLByAppendingPathComponent:@"download-anvuew-3p5s-4.resume"];
        runUntil(^BOOL { return exists(resume); }, 10);
        CHECK(exists(resume), @"the stop keeps the weights' resume data");
        CHECK(SGSingModelCurrentState() == SGSingModelMissing, @"stopped, the model is still missing");
        SGSingRemoveOldModel();
        CHECK(exists(resume) && exists([sing URLByAppendingPathComponent:@"download-anvuew-3p5s"]), @"legacy cleanup leaves this model's stopped download alone");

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
        CHECK([SGSingModelURL().lastPathComponent isEqualToString:@"separator-anvuew-3p5s.mlmodelc"], @"it is separator-anvuew-3p5s.mlmodelc (%@)", SGSingModelURL().path);
        NSArray *inside = [NSFileManager.defaultManager contentsOfDirectoryAtPath:SGSingModelURL().path error:nil];
        CHECK(inside && ![[inside componentsJoinedByString:@" "] containsString:@"resume"], @"nothing but the model in its folder (%@)",
              [inside componentsJoinedByString:@", "]);
        NSArray *left = [NSFileManager.defaultManager contentsOfDirectoryAtPath:sing.path error:nil];
        CHECK(left.count == 3 && [left containsObject:@"separator-anvuew-3p5s.mlmodelc"]
              && [left containsObject:@"download"] && [left containsObject:@"download-4.resume"],
              @"the model and retained legacy files are in Sing/ (%@)", [left componentsJoinedByString:@", "]);
        SGSingDeleteModel();
        printf("%s\n", failures ? "FAILED" : "all passed");
        return failures ? 1 : 0;
    }
}
