// Karaoke's voice models and their downloads (Sing.h). SGModelStore keeps each model in its own folder and
// supports Combined as Kim's voice model followed by Instruments.
#import "Core/SGCore.h"
#import "Shared/ModelDownload/SGModelStore.h"
#import "Sing.h"

enum { kFileCount = 5 };

// Anvuew's BS-RoFormer karaoke models; the slash in a release file path is flattened to "__".
static const SGModelFile k35Files[kFileCount] = {
    {@"metadata.json", 2286, "f74a8373fa18b2efe895a4e527c791dfda5c1984d8296a3bbc7b4ec26b945aea"},
    {@"coremldata.bin", 431, "79b18ea04db1275a62768d4b516cebb641f3ffea92a88f894dd104dce5c57f5d"},
    {@"analytics/coremldata.bin", 243, "e9e430697ad8075702496f54d17bbd5fa21ee2dc84d345cc20461ef1804a927c"},
    {@"model.mil", 2718285, "c44e8c566be1adda180b2fa3980b3aaa4e44e47932b311fef6a627d46a1c386d"},
    {@"weights/weight.bin", 108012260, "d45eb8e2281993ea91dba3c891c0cf6ea66be3f1a163d2b3b7d94204e07c8a46"},
};
static const SGModelFile k3Files[kFileCount] = {
    {@"metadata.json", 2286, "5ccf74039b41992d0483a2b51940df5007d662a55e67de208d3360f4c62aa9df"},
    {@"coremldata.bin", 431, "d33acbb0379358c52481d609a5373cca9dde3238bde96b8af80228601f01d0fc"},
    {@"analytics/coremldata.bin", 243, "204c7af599e61a61cf9dba87d0a933c2b6a8c4fe609b5a20869e54423c9aa93e"},
    {@"model.mil", 2718279, "b53d310ede94e34bc49541e2c72dcc58639d520e71cd08cae54f341eeddd3582"},
    {@"weights/weight.bin", 107126606, "53a8f6f30ff78d06310eb18a5bb4529f0f250438a94da7d57cb048c568ea8427"},
};
static const SGModelFile k375Files[kFileCount] = {
    {@"metadata.json", 2286, "874511012bc8afd98e637d9eda73909bf90955a6edc0a2446d7357f08a9fb58a"},
    {@"coremldata.bin", 431, "7200b45752fe4fa198b6e1b8d0d3cf64546c01c4cda1a28b2dd0ee0b93a1fb06"},
    {@"analytics/coremldata.bin", 243, "ea1bf6be5f820f82b02cf394b52abd1df87ff843dd1967220923774333888439"},
    {@"model.mil", 2718290, "681006ece32250a3caa234403961f96b98d88cea1998e7b801610baaed3b846c"},
    {@"weights/weight.bin", 108456784, "79e626d1daade43c615eb791391bc0eda008b8a032a4dbc3e17ec93bea59b4f9"},
};
static const SGModelFile k4Files[kFileCount] = {
    {@"metadata.json", 2286, "57ea97f04565cadbbe344624c58a6db8b83f06dbf441c4907f02e5ad5ddc6020"},
    {@"coremldata.bin", 431, "b2d9508846fa256493491d7fd19fd76a0a4bef813996d4d6299bd77a4195fc55"},
    {@"analytics/coremldata.bin", 243, "fb7c7863ac5a6c8b207d8fe147764284eb63e0799fec015da3f8d89fe5197e45"},
    {@"model.mil", 2718292, "dfc4540c979c407323f79264da312ac530cc5f67063a7b12b2fab793e67693df"},
    {@"weights/weight.bin", 108915410, "5741039787d3a14bc78b9039824117bde6cc213f71a9d6f99b311741a4c516b2"},
};
static const SGModelFile kKimFiles[kFileCount] = {
    {@"metadata.json", 2333, "101714d1a37ad29c70bf1705ec25ec99584c3cbce27f2245858ace06dacbfb44"},
    {@"coremldata.bin", 388, "bcfd38a8b121681dfb9fdfe6f9d88ffb29068e0dd6d24d4012f4c3a7bdcbc81b"},
    {@"analytics/coremldata.bin", 243, "55f78aab64f5b1250ce4d6016dff23aee43fb97feb77bbceab4e36b3d9ccffb3"},
    {@"model.mil", 1346642, "957024c1075fe331f7ca3410b8bf5e2f83a58c61763caf154729829ce0a92d08"},
    {@"weights/weight.bin", 209077208, "bb4a0effafb5121b9aaa5ea96371fa14d0d8dc30a5ae44a93e0c15a2f4077635"},
};
static const SGModelFile kLightFiles[kFileCount] = {
    {@"metadata.json", 2383, "757200c870bd4c5e5b70130c9edbd60029bd81c779b504c57ddcd624597f30e9"},
    {@"coremldata.bin", 484, "e533e0c22c3f185e5b8871d2b897111e64420736daa7dc7c239206ca2519d428"},
    {@"analytics/coremldata.bin", 243, "205b1d1d16603c69b4abdfa54b29df71164a16ca4f16a1cf436e7e33ce0b1407"},
    {@"model.mil", 715945, "d3b62a7972344d1a8eec5de8a21130a19272738bce1135871d8bab098585a841"},
    {@"weights/weight.bin", 30040968, "ad460549f68898eab7fe946e9675efaa2551d37b93f73796958c73d4881897fc"},
};
static const SGModelFile kStemsFiles[kFileCount] = {
    {@"metadata.json", 2482, "850fdd764601c0874c054b9411f7b7d22cf05e77e315f3149f4d19a06575f8a3"},
    {@"coremldata.bin", 493, "0a6d7d195483fe63f498cb6c4d882fc9f5ef591fe8f49512126e1a3101bd45d1"},
    {@"analytics/coremldata.bin", 243, "407a2872ae90b88ea28ea21fcfb3332223dd56ed31d65ae29f42db22f8497aa5"},
    {@"model.mil", 541661, "94b0158cd768985f025e1c71846162e8f648e657e68160082cabefcf792ebc62"},
    {@"weights/weight.bin", 21359424, "6bf4c786d6b21271b3da006954dde139a4702638a757693f96b1d2795a266430"},
};
static const SGModelFile kOldFiles[] = {
    {@"metadata.json", 2431, NULL},
    {@"coremldata.bin", 507, NULL},
    {@"analytics/coremldata.bin", 243, NULL},
    {@"model.mil", 669061, NULL},
    {@"weights/weight.bin", 488986336, NULL},
};

static NSString *const kReleaseBase = @"https://huggingface.co/Caviar7214/ane-vocal-models/resolve/main/";
static const int kCombinedParts[] = {SGSingModelKim, SGSingModelStems};
static const SGModelFiles kModels[] = {
    {@"separator-anvuew-3p5s.mlmodelc", @"download-anvuew-3p5s", @"spotifyglass.sing.anvuew3p5s.downloadPaused", k35Files, kFileCount,
     .repo = kReleaseBase, .release = @"anvuew-ane-3p5s-model"},
    {@"separator-light.mlmodelc", @"download-light", @"spotifyglass.sing.light.downloadPaused", kLightFiles, kFileCount},
    {@"separator-stems.mlmodelc", @"download-stems", @"spotifyglass.sing.stems.downloadPaused", kStemsFiles, kFileCount},
    {.folder = @"Kim's model with Instruments", .partCount = 2, .parts = kCombinedParts},
    {@"separator-anvuew-3s.mlmodelc", @"download-anvuew-3s", @"spotifyglass.sing.anvuew3s.downloadPaused", k3Files, kFileCount,
     .repo = kReleaseBase, .release = @"anvuew-ane-3s-model"},
    {@"separator-anvuew-3p75s.mlmodelc", @"download-anvuew-3p75s", @"spotifyglass.sing.anvuew3p75s.downloadPaused", k375Files, kFileCount,
     .repo = kReleaseBase, .release = @"anvuew-ane-3p75s-model"},
    {@"separator-anvuew-4s.mlmodelc", @"download-anvuew-4s", @"spotifyglass.sing.anvuew4s.downloadPaused", k4Files, kFileCount,
     .repo = kReleaseBase, .release = @"anvuew-ane-4s-model"},
    {@"separator-ane.mlmodelc", @"download-ane", @"spotifyglass.sing.downloadPaused", kKimFiles, kFileCount},
};
_Static_assert(sizeof kModels / sizeof kModels[0] == SGSingModelCount, "model kinds must match the store indexes");

NSString *const SGSingChangedNotification = @"SGSingChangedNotification";

static NSURL *oldFolder(void) {
    return [SGSingModels().folder URLByAppendingPathComponent:@"separator.mlmodelc" isDirectory:YES];
}

static NSArray<NSURL *> *oldLeftovers(void) {
    NSURL *folder = SGSingModels().folder;
    NSMutableArray<NSURL *> *leftovers = [NSMutableArray arrayWithObject:[folder URLByAppendingPathComponent:@"download"]];
    for (int i = 0; i < 5; i++) {
        [leftovers addObject:[folder URLByAppendingPathComponent:[NSString stringWithFormat:@"download-%d.resume", i]]];
    }
    return leftovers;
}

SGModelStore *SGSingModels(void) {
    static SGModelStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        store = [[SGModelStore alloc] initWithModels:kModels count:sizeof kModels / sizeof kModels[0]
                                                repo:@"https://huggingface.co/My-Name-Is-Jeff/vitrine-sing/resolve/main/"
                                              folder:@"Sing" key:SGKeySingModel];
        store.notification = SGSingChangedNotification;
        store.tag = @"sing";
        store.owner = @"Karaoke";
        store.noun = @"the voice model";
        store.more = ^NSArray<NSURL *> *(NSInteger model) {
            return model == SGSingModelFull ? [@[oldFolder()] arrayByAddingObjectsFromArray:oldLeftovers()] : @[];
        };
    });
    return store;
}

SGSingModelKind SGSingChosenModel(void) {
    return (SGSingModelKind)SGSingModels().chosen;
}

void SGSetSingChosenModel(SGSingModelKind kind) {
    if (kind < SGSingModelFull || kind >= SGSingModelCount) return;
    SGSingModels().chosen = kind;
}

BOOL SGSingModelHasInstruments(void) {
    SGSingModelKind kind = SGSingChosenModel();
    return kind == SGSingModelStems || kind == SGSingModelCombined;
}

SGSingModelState SGSingModelCurrentState(void) {
    SGModelStore *store = SGSingModels();
    if (store.downloading && !SGSingModelUpdateAvailable()) return SGSingModelDownloading;
    return SGSingModelURL() ? SGSingModelReady : SGSingModelMissing;
}

NSArray<NSURL *> *SGSingModelURLs(void) {
    SGModelStore *store = SGSingModels();
    NSArray<NSURL *> *urls = store.urls;
    if (urls || store.chosen != SGSingModelFull) return urls;
    static BOOL old;
    static NSUInteger known = NSUIntegerMax;
    if (known != store.generation) {
        known = store.generation;
        old = SGModelFilesIn(oldFolder(), kOldFiles, sizeof kOldFiles / sizeof kOldFiles[0]);
    }
    return old ? @[oldFolder()] : nil;
}

NSURL *SGSingModelURL(void) {
    return SGSingModelURLs().firstObject;
}

NSURL *SGSingModelURLOfKind(SGSingModelKind kind) {
    if (kind < SGSingModelFull || kind >= SGSingModelCount || kModels[kind].partCount || ![SGSingModels() isComplete:kind]) return nil;
    return [SGSingModels().folder URLByAppendingPathComponent:kModels[kind].folder isDirectory:YES];
}

double SGSingModelProgress(void) { return SGSingModels().progress; }
BOOL SGSingModelWaitingForNetwork(void) { return SGSingModels().waiting; }
BOOL SGSingModelOverCellular(void) { return SGSingModels().overCellular; }
BOOL SGSingModelChecking(void) { return SGSingModels().checking; }
long long SGSingModelPausedBytes(void) { return SGSingModels().pausedBytes; }
NSString *SGSingModelError(void) { return SGSingModels().error; }
NSString *SGSingModelSizeText(void) { return SGSingModels().downloadText; }

NSString *SGSingModelSizeTextOf(SGSingModelKind kind) {
    if (kind < SGSingModelFull || kind >= SGSingModelCount) return @"";
    return [SGSingModels() sizeTextOf:kind];
}

void SGSingDownloadModel(void) { [SGSingModels() download]; }
void SGSingDownloadModelOverCellular(void) { [SGSingModels() downloadOverCellular]; }
void SGSingCancelModelDownload(void) { [SGSingModels() cancel]; }
void SGSingDeleteModel(void) { [SGSingModels() remove]; }
long long SGSingOtherModelsBytes(void) { return SGSingModels().otherBytes; }
void SGSingDeleteOtherModels(void) { [SGSingModels() removeOthers]; }

void SGSingRemoveOldModel(void) {
    SGLog(@"sing: the older voice models are kept on the phone (this build deletes none)");
}

BOOL SGSingModelUpdateAvailable(void) {
    return [SGSingModelURL() isEqual:oldFolder()];
}

BOOL SGSingModelUpdateDownloading(void) {
    return SGSingModels().downloading && SGSingModelUpdateAvailable();
}

NSString *SGSingModelInUseSizeText(void) {
    if (!SGSingModelUpdateAvailable()) return SGSingModelSizeText();
    long long total = 0;
    for (size_t i = 0; i < sizeof kOldFiles / sizeof kOldFiles[0]; i++) total += kOldFiles[i].size;
    return SGModelBytes(total);
}

NSArray<NSString *> *SGSingComputeUnitNames(void) {
    return @[@"Automatic", @"CPU only"];
}

BOOL SGSingOSSupported(void) {
    if (@available(iOS 18.0, *)) return YES;
    return NO;
}
