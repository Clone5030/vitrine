// The voice model on the phone (Sing.h): the one Voice model chooses (SGKeySingModel), the full separator-ane.mlmodelc,
// the light separator-light.mlmodelc or Instruments' separator-stems.mlmodelc, each the five files of a compiled model,
// in Application Support/Vitrine/Sing/ (210, 31 or 22 MB); or Combined, the full one and then Instruments', with no files
// of its own. Shared/ModelDownload/SGModelStore.m downloads, checks, keeps
// and removes them. On a FLEX build a copy put in Sing/dev/<folder> by hand comes first.
//
// The model Karaoke downloaded before (separator.mlmodelc, 489 MB, the same checkpoint with operations in float32 that
// the Neural Engine does not run) is kept and loaded until this one is in, so Karaoke works through the update: it is
// then the model, on the CPU alone, and this one's download an update (SGSingModelUpdateAvailable). Once this one is in,
// at launch or as its download ends, the old one is deleted (SGSingRemoveOldModel); what its own download left goes at
// launch either way.
//
// Threading: main thread, but for SGSingRemoveOldModel.
#import "Core/SGCore.h"
#import "Shared/ModelDownload/SGModelStore.h"
#import "Sing.h"

// The repo's folders (each with the README's table and, for the light one, a manifest.json; upload those exact
// files, as a recompile changes coremldata.bin), the weights last so the small files fail first.
enum { kFileCount = 5 };
static const SGModelFile kFullFiles[kFileCount] = {
    {@"metadata.json", 2333, "101714d1a37ad29c70bf1705ec25ec99584c3cbce27f2245858ace06dacbfb44"},
    {@"coremldata.bin", 388, "bcfd38a8b121681dfb9fdfe6f9d88ffb29068e0dd6d24d4012f4c3a7bdcbc81b"},
    {@"analytics/coremldata.bin", 243, "55f78aab64f5b1250ce4d6016dff23aee43fb97feb77bbceab4e36b3d9ccffb3"},
    {@"model.mil", 1346642, "957024c1075fe331f7ca3410b8bf5e2f83a58c61763caf154729829ce0a92d08"},
    {@"weights/weight.bin", 209077208, "bb4a0effafb5121b9aaa5ea96371fa14d0d8dc30a5ae44a93e0c15a2f4077635"},
};
// Mini-BS-RoFormer-18M's vocals, harness/sing/export_light.py.
static const SGModelFile kLightFiles[kFileCount] = {
    {@"metadata.json", 2383, "757200c870bd4c5e5b70130c9edbd60029bd81c779b504c57ddcd624597f30e9"},
    {@"coremldata.bin", 484, "e533e0c22c3f185e5b8871d2b897111e64420736daa7dc7c239206ca2519d428"},
    {@"analytics/coremldata.bin", 243, "205b1d1d16603c69b4abdfa54b29df71164a16ca4f16a1cf436e7e33ce0b1407"},
    {@"model.mil", 715945, "d3b62a7972344d1a8eec5de8a21130a19272738bce1135871d8bab098585a841"},
    {@"weights/weight.bin", 30040968, "ad460549f68898eab7fe946e9675efaa2551d37b93f73796958c73d4881897fc"},
};
// SCNet's vocals, drums and bass, harness/sing/export_stems.py.
static const SGModelFile kStemsFiles[kFileCount] = {
    {@"metadata.json", 2482, "850fdd764601c0874c054b9411f7b7d22cf05e77e315f3149f4d19a06575f8a3"},
    {@"coremldata.bin", 493, "0a6d7d195483fe63f498cb6c4d882fc9f5ef591fe8f49512126e1a3101bd45d1"},
    {@"analytics/coremldata.bin", 243, "407a2872ae90b88ea28ea21fcfb3332223dd56ed31d65ae29f42db22f8497aa5"},
    {@"model.mil", 541661, "94b0158cd768985f025e1c71846162e8f648e657e68160082cabefcf792ebc62"},
    {@"weights/weight.bin", 21359424, "6bf4c786d6b21271b3da006954dde139a4702638a757693f96b1d2795a266430"},
};

// The voice taken out first, then the drums and the bass out of what is left.
static const int kCombined[] = {SGSingModelFull, SGSingModelStems};

// Indexed by SGSingModelKind. The full model's names are the ones it had before there was a choice.
static const SGModelFiles kModels[] = {
    {@"separator-ane.mlmodelc", @"download-ane", @"spotifyglass.sing.downloadPaused", kFullFiles, .count = kFileCount},
    {@"separator-light.mlmodelc", @"download-light", @"spotifyglass.sing.light.downloadPaused", kLightFiles, .count = kFileCount},
    {@"separator-stems.mlmodelc", @"download-stems", @"spotifyglass.sing.stems.downloadPaused", kStemsFiles, .count = kFileCount},
    {.folder = @"separator-ane.mlmodelc with separator-stems.mlmodelc", .partCount = 2, .parts = kCombined},
};
// The old model's, checked by size only: it was checked as it came in.
static const SGModelFile kOldFiles[] = {
    {@"metadata.json", 2431, NULL},
    {@"coremldata.bin", 507, NULL},
    {@"analytics/coremldata.bin", 243, NULL},
    {@"model.mil", 669061, NULL},
    {@"weights/weight.bin", 488986336, NULL},
};

NSString *const SGSingChangedNotification = @"SGSingChangedNotification";

static NSURL *oldFolder(void) {
    return [SGSingModels().folder URLByAppendingPathComponent:@"separator.mlmodelc" isDirectory:YES];
}

// What the old model's download left: its staging folder and resume data, one per file (named one by one:
// download-ane-N.resume and its like are the models' own).
static NSArray<NSURL *> *oldLeftovers(void) {
    NSURL *folder = SGSingModels().folder;
    NSMutableArray<NSURL *> *leftovers = [NSMutableArray arrayWithObject:[folder URLByAppendingPathComponent:@"download"]];
    for (int i = 0; i < 5; i++) [leftovers addObject:[folder URLByAppendingPathComponent:[NSString stringWithFormat:@"download-%d.resume", i]]];
    return leftovers;
}

SGModelStore *SGSingModels(void) {
    static SGModelStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        store = [[SGModelStore alloc] initWithModels:kModels count:sizeof kModels / sizeof kModels[0]
                                                repo:@"https://huggingface.co/My-Name-Is-Jeff/vitrine-sing/resolve/main/" folder:@"Sing" key:SGKeySingModel];
        store.notification = SGSingChangedNotification;
        store.tag = @"sing";
        store.owner = @"Karaoke";
        store.noun = @"the voice model";
        // The full model goes with the old one it replaced, and with what that one's download left.
        store.more = ^NSArray<NSURL *> *(NSInteger model) {
            return model == SGSingModelFull ? [@[oldFolder()] arrayByAddingObjectsFromArray:oldLeftovers()] : @[];
        };
        // The update in: the old model goes now, and Sing.x loads this one the next time it wants the model.
        store.installed = ^{ SGSingRemoveOldModel(); };
    });
    return store;
}

__attribute__((constructor)) static void registerStore(void) { SGModelRegister(@"Sing", SGSingModels); }

SGSingModelKind SGSingChosenModel(void) { return SGSingModels().chosen; }
// Sing.x loads it in place of the one before, or lets that one go if this one is not here.
void SGSetSingChosenModel(SGSingModelKind kind) { SGSingModels().chosen = kind; }

SGSingModelState SGSingModelCurrentState(void) {
    // The old model works on while its update downloads.
    if (SGSingModels().downloading && !SGSingModelUpdateAvailable()) return SGSingModelDownloading;
    return SGSingModelURL() ? SGSingModelReady : SGSingModelMissing;
}

NSArray<NSURL *> *SGSingModelURLs(void) {
    SGModelStore *store = SGSingModels();
    NSArray<NSURL *> *urls = store.urls;
    // The old model stands in for the full one alone: it is the full one's earlier export.
    if (urls || store.chosen != SGSingModelFull) return urls;
    static BOOL old;
    static NSUInteger known = NSUIntegerMax;
    if (known != store.generation) {
        known = store.generation;
        old = SGModelFilesIn(oldFolder(), kOldFiles, sizeof kOldFiles / sizeof kOldFiles[0]);
    }
    return old ? @[oldFolder()] : nil;
}

NSString *SGSingModelIdentity(NSArray<NSURL *> *urls) {
    // Combined asks for its own and for its voice model's by turns.
    static NSMutableDictionary<NSArray<NSURL *> *, NSString *> *known;
    if (!urls || known[urls]) return urls ? known[urls] : nil;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSURL *url in urls) {
        NSString *name = nil;
        // One downloaded is known by its files' checksums.
        for (size_t i = 0; i < sizeof kModels / sizeof kModels[0]; i++) {
            if (kModels[i].partCount || ![url.path isEqualToString:[SGSingModels().folder URLByAppendingPathComponent:kModels[i].folder].path]) continue;
            NSMutableString *sums = [NSMutableString string];
            for (int f = 0; f < kModels[i].count; f++) [sums appendString:[@(kModels[i].files[f].sha256) substringToIndex:16]];
            name = sums;
        }
        if (!name) {
            // The old one, and a copy put there by hand, by its weights' size and date.
            NSDictionary *weights = [NSFileManager.defaultManager attributesOfItemAtPath:[url URLByAppendingPathComponent:@"weights/weight.bin"].path error:nil];
            name = [NSString stringWithFormat:@"%@ %llu %.0f", url.lastPathComponent, weights.fileSize, weights.fileModificationDate.timeIntervalSince1970];
        }
        [names addObject:name];
    }
    if (!known) known = [NSMutableDictionary dictionary];
    return known[urls] = [names componentsJoinedByString:@"+"];
}

NSURL *SGSingModelURL(void) { return SGSingModelURLs().firstObject; }

double SGSingModelProgress(void) { return SGSingModels().progress; }
BOOL SGSingModelWaitingForNetwork(void) { return SGSingModels().waiting; }
NSString *SGSingModelError(void) { return SGSingModels().error; }
NSString *SGSingModelSizeText(void) { return SGSingModels().downloadText; }
void SGSingDownloadModel(void) { [SGSingModels() download]; }
void SGSingDownloadModelOverCellular(void) { [SGSingModels() downloadOverCellular]; }
BOOL SGSingModelOverCellular(void) { return SGSingModels().overCellular; }
BOOL SGSingModelChecking(void) { return SGSingModels().checking; }
long long SGSingModelPausedBytes(void) { return SGSingModels().pausedBytes; }
void SGSingCancelModelDownload(void) { [SGSingModels() cancel]; }
void SGSingDeleteModel(void) { [SGSingModels() remove]; }
long long SGSingOtherModelsBytes(void) { return SGSingModels().otherBytes; }
void SGSingDeleteOtherModels(void) { [SGSingModels() removeOthers]; }

void SGSingRemoveOldModel(void) {
    // The bytes a stopped download kept were the old model's.
    long long freed = 0;
    BOOL left = SGModelRemoveFiles(oldLeftovers(), &freed);
    if (left) [NSUserDefaults.standardUserDefaults removeObjectForKey:kModels[SGSingModelFull].pausedKey];
    // The old model itself only once the full model is in: until then Karaoke runs on it. The other models are left alone.
    BOOL there = [NSFileManager.defaultManager fileExistsAtPath:oldFolder().path], replaced = [SGSingModels() isComplete:SGSingModelFull];
    BOOL old = there && replaced && SGModelRemoveFiles(@[oldFolder()], &freed);
    NSString *size = SGModelBytes(freed);
    if (old) SGLog(@"sing: the old voice model (separator.mlmodelc) is deleted, %@ freed; the full model is separator-ane.mlmodelc", size);
    else if (left) SGLog(@"sing: what the old voice model's download left is deleted, %@ freed", size);
    // Which model is in use: a FLEX build's dev copy of the new one comes before the old, and the other models need neither.
    // Asked on the main thread, which the store is for: at launch this runs on another.
    if (there && !replaced) dispatch_async(dispatch_get_main_queue(), ^{
        SGLog(SGSingModelUpdateAvailable()
              ? @"sing: the old voice model (separator.mlmodelc) is kept until separator-ane.mlmodelc is downloaded, and Karaoke runs on it, on the CPU alone"
              : SGSingChosenModel() != SGSingModelFull
              ? @"sing: the old voice model (separator.mlmodelc) is kept until separator-ane.mlmodelc is downloaded; Voice model is another, so it is not in use"
              : @"sing: the old voice model (separator.mlmodelc) is kept until separator-ane.mlmodelc is downloaded; the dev copy is in use");
    });
}

BOOL SGSingModelUpdateAvailable(void) {
    return [SGSingModelURL() isEqual:oldFolder()];
}

BOOL SGSingModelUpdateDownloading(void) {
    return SGSingModels().downloading && SGSingModelUpdateAvailable();
}

NSString *SGSingModelInUseSizeText(void) {
    long long total = 0;
    for (size_t i = 0; i < sizeof kOldFiles / sizeof kOldFiles[0]; i++) total += kOldFiles[i].size;
    return SGSingModelUpdateAvailable() ? SGModelBytes(total) : SGSingModelSizeText();
}

NSArray<NSString *> *SGSingComputeUnitNames(void) {
    return @[@"Automatic", @"CPU only"];
}

BOOL SGSingOSSupported(void) {
    if (@available(iOS 18.0, *)) return YES;
    return NO;
}
