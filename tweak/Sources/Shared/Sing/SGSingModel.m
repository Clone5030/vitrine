// The voice model on the phone (Sing.h): the one Voice model chooses (SGKeySingModel), the full separator-ane.mlmodelc
// or the light separator-light.mlmodelc, each the five files of a compiled model, downloaded one by one from the
// Hugging Face repo's folder of that name, each kept only once its size and SHA-256 are the ones pinned here, then
// moved together into Application Support/Vitrine/Sing/<folder>, which backups leave out (104 or 31 MB that can be
// downloaded again). Each model has its own staging folder, resume data and paused bytes, so either can be on the
// iPhone, downloaded or removed without the other. A dropped connection carries on from where it stopped, three times
// per file, and a stopped download keeps the file it was in the middle of (NSURLSession's resume data, kept beside the
// staging folder) for the next one to carry on from. A resumed request is answered 206, with the whole file handed
// over all the same. On a FLEX build a copy put in Sing/dev/<folder> by hand comes first.
//
// The model Karaoke downloaded before (separator.mlmodelc, 489 MB, the same checkpoint with operations in float32 that
// the Neural Engine does not run) is kept and loaded until this one is in, so Karaoke works through the update: it is
// then the model, on the CPU alone, and this one's download an update (SGSingModelUpdateAvailable). Once this one is in,
// at launch or as its download ends, the old one is deleted (SGSingRemoveOldModel); what its own download left goes at
// launch either way.
//
// Threading: main thread, but for SGSingRemoveOldModel; the session's delegate runs on a queue of its own and hands
// back to the main thread.
#import <CommonCrypto/CommonDigest.h>
#import "Core/SGCore.h"
#import "Sing.h"

static NSString *const kRepo = @"https://huggingface.co/My-Name-Is-Jeff/vitrine-sing/resolve/main/";
static const int kRetries = 3;
// Room the download leaves on the disk besides itself.
static const long long kSpareSpace = 64ll * 1000 * 1000;

typedef struct {
    NSString *__unsafe_unretained path;
    long long size;
    const char *sha256;
} SGSingFile;

// The repo's folders (each with the README's table and, for the light one, a manifest.json; upload those exact
// files, as a recompile changes coremldata.bin), the weights last so the small files fail first.
enum { kFileCount = 5 };
// The full models are anvuew's BS-RoFormer karaoke at four window lengths (its lead is what Sing takes out), each one's
// compiled five files from its own release of this repo (the path's "/" is "__" there). Test build: all four are
// listed in Settings and each lives in a folder of its own.
static const SGSingFile k35Files[kFileCount] = {
    {@"metadata.json", 2286, "f74a8373fa18b2efe895a4e527c791dfda5c1984d8296a3bbc7b4ec26b945aea"},
    {@"coremldata.bin", 431, "79b18ea04db1275a62768d4b516cebb641f3ffea92a88f894dd104dce5c57f5d"},
    {@"analytics/coremldata.bin", 243, "e9e430697ad8075702496f54d17bbd5fa21ee2dc84d345cc20461ef1804a927c"},
    {@"model.mil", 2718285, "c44e8c566be1adda180b2fa3980b3aaa4e44e47932b311fef6a627d46a1c386d"},
    {@"weights/weight.bin", 108012260, "d45eb8e2281993ea91dba3c891c0cf6ea66be3f1a163d2b3b7d94204e07c8a46"},
};
static const SGSingFile k3Files[kFileCount] = {
    {@"metadata.json", 2286, "5ccf74039b41992d0483a2b51940df5007d662a55e67de208d3360f4c62aa9df"},
    {@"coremldata.bin", 431, "d33acbb0379358c52481d609a5373cca9dde3238bde96b8af80228601f01d0fc"},
    {@"analytics/coremldata.bin", 243, "204c7af599e61a61cf9dba87d0a933c2b6a8c4fe609b5a20869e54423c9aa93e"},
    {@"model.mil", 2718279, "b53d310ede94e34bc49541e2c72dcc58639d520e71cd08cae54f341eeddd3582"},
    {@"weights/weight.bin", 107126606, "53a8f6f30ff78d06310eb18a5bb4529f0f250438a94da7d57cb048c568ea8427"},
};
static const SGSingFile k375Files[kFileCount] = {
    {@"metadata.json", 2286, "874511012bc8afd98e637d9eda73909bf90955a6edc0a2446d7357f08a9fb58a"},
    {@"coremldata.bin", 431, "7200b45752fe4fa198b6e1b8d0d3cf64546c01c4cda1a28b2dd0ee0b93a1fb06"},
    {@"analytics/coremldata.bin", 243, "ea1bf6be5f820f82b02cf394b52abd1df87ff843dd1967220923774333888439"},
    {@"model.mil", 2718290, "681006ece32250a3caa234403961f96b98d88cea1998e7b801610baaed3b846c"},
    {@"weights/weight.bin", 108456784, "79e626d1daade43c615eb791391bc0eda008b8a032a4dbc3e17ec93bea59b4f9"},
};
static const SGSingFile k4Files[kFileCount] = {
    {@"metadata.json", 2286, "57ea97f04565cadbbe344624c58a6db8b83f06dbf441c4907f02e5ad5ddc6020"},
    {@"coremldata.bin", 431, "b2d9508846fa256493491d7fd19fd76a0a4bef813996d4d6299bd77a4195fc55"},
    {@"analytics/coremldata.bin", 243, "fb7c7863ac5a6c8b207d8fe147764284eb63e0799fec015da3f8d89fe5197e45"},
    {@"model.mil", 2718292, "dfc4540c979c407323f79264da312ac530cc5f67063a7b12b2fab793e67693df"},
    {@"weights/weight.bin", 108915410, "5741039787d3a14bc78b9039824117bde6cc213f71a9d6f99b311741a4c516b2"},
};
// Kim's model: main's own, Kimberley Jensen's Mel-Band RoFormer with a 2 s window, from the Hugging Face folder.
static const SGSingFile kKimFiles[kFileCount] = {
    {@"metadata.json", 2333, "101714d1a37ad29c70bf1705ec25ec99584c3cbce27f2245858ace06dacbfb44"},
    {@"coremldata.bin", 388, "bcfd38a8b121681dfb9fdfe6f9d88ffb29068e0dd6d24d4012f4c3a7bdcbc81b"},
    {@"analytics/coremldata.bin", 243, "55f78aab64f5b1250ce4d6016dff23aee43fb97feb77bbceab4e36b3d9ccffb3"},
    {@"model.mil", 1346642, "957024c1075fe331f7ca3410b8bf5e2f83a58c61763caf154729829ce0a92d08"},
    {@"weights/weight.bin", 209077208, "bb4a0effafb5121b9aaa5ea96371fa14d0d8dc30a5ae44a93e0c15a2f4077635"},
};
static NSString *const kReleaseBase = @"https://huggingface.co/Caviar7214/ane-vocal-models/resolve/main/";
// Mini-BS-RoFormer-18M's vocals, harness/sing/export_light.py.
static const SGSingFile kLightFiles[kFileCount] = {
    {@"metadata.json", 2383, "757200c870bd4c5e5b70130c9edbd60029bd81c779b504c57ddcd624597f30e9"},
    {@"coremldata.bin", 484, "e533e0c22c3f185e5b8871d2b897111e64420736daa7dc7c239206ca2519d428"},
    {@"analytics/coremldata.bin", 243, "205b1d1d16603c69b4abdfa54b29df71164a16ca4f16a1cf436e7e33ce0b1407"},
    {@"model.mil", 715945, "d3b62a7972344d1a8eec5de8a21130a19272738bce1135871d8bab098585a841"},
    {@"weights/weight.bin", 30040968, "ad460549f68898eab7fe946e9675efaa2551d37b93f73796958c73d4881897fc"},
};

static const SGSingFile kStemsFiles[kFileCount] = {
    {@"metadata.json", 2482, "850fdd764601c0874c054b9411f7b7d22cf05e77e315f3149f4d19a06575f8a3"},
    {@"coremldata.bin", 493, "0a6d7d195483fe63f498cb6c4d882fc9f5ef591fe8f49512126e1a3101bd45d1"},
    {@"analytics/coremldata.bin", 243, "407a2872ae90b88ea28ea21fcfb3332223dd56ed31d65ae29f42db22f8497aa5"},
    {@"model.mil", 541661, "94b0158cd768985f025e1c71846162e8f648e657e68160082cabefcf792ebc62"},
    {@"weights/weight.bin", 21359424, "6bf4c786d6b21271b3da006954dde139a4702638a757693f96b1d2795a266430"},
};

typedef struct {
    NSString *__unsafe_unretained folder;      // the compiled model, in the repo and in Sing/
    NSString *__unsafe_unretained staging;     // its download's folder in Sing/, and its resume data's prefix
    NSString *__unsafe_unretained pausedKey;   // bytes a stopped download kept, for the row that offers to carry on
    const SGSingFile *files;
    NSString *__unsafe_unretained release;      // the repo release the five files come from, nil for the Hugging Face folder
} SGSingModelFiles;

// Indexed by SGSingModelKind. The full model's names are the ones it had before there was a choice.
static const SGSingModelFiles kModels[] = {
    {@"separator-anvuew-3p5s.mlmodelc", @"download-anvuew-3p5s", @"spotifyglass.sing.anvuew3p5s.downloadPaused", k35Files, @"anvuew-ane-3p5s-model"},
    {@"separator-light.mlmodelc", @"download-light", @"spotifyglass.sing.light.downloadPaused", kLightFiles, nil},
    {@"separator-anvuew-3s.mlmodelc", @"download-anvuew-3s", @"spotifyglass.sing.anvuew3s.downloadPaused", k3Files, @"anvuew-ane-3s-model"},
    {@"separator-anvuew-3p75s.mlmodelc", @"download-anvuew-3p75s", @"spotifyglass.sing.anvuew3p75s.downloadPaused", k375Files, @"anvuew-ane-3p75s-model"},
    {@"separator-anvuew-4s.mlmodelc", @"download-anvuew-4s", @"spotifyglass.sing.anvuew4s.downloadPaused", k4Files, @"anvuew-ane-4s-model"},
    {@"separator-ane.mlmodelc", @"download-ane", @"spotifyglass.sing.downloadPaused", kKimFiles, nil},
    {@"separator-stems.mlmodelc", @"download-stems", @"spotifyglass.sing.stems.downloadPaused", kStemsFiles, nil},
};
enum { kPhysicalModels = sizeof kModels / sizeof kModels[0] };
_Static_assert(kPhysicalModels == SGSingModelCombined, "Combined is virtual; physical model IDs must match kModels");
// The old model's, checked by size only: it was checked as it came in.
static const SGSingFile kOldFiles[] = {
    {@"metadata.json", 2431, NULL},
    {@"coremldata.bin", 507, NULL},
    {@"analytics/coremldata.bin", 243, NULL},
    {@"model.mil", 669061, NULL},
    {@"weights/weight.bin", 488986336, NULL},
};

NSString *const SGSingChangedNotification = @"SGSingChangedNotification";

// Counts the changes to the model's folder, so SGSingModelURL checks it again only after one.
static NSUInteger sg_modelGeneration;

SGSingModelKind SGSingChosenModel(void) {
    NSInteger kind = [NSUserDefaults.standardUserDefaults integerForKey:SGKeySingModel];
    return kind >= SGSingModelFull && kind < SGSingModelCount ? (SGSingModelKind)kind : SGSingModelFull;
}

BOOL SGSingModelHasInstruments(void) {
    SGSingModelKind kind = SGSingChosenModel();
    return kind == SGSingModelStems || kind == SGSingModelCombined;
}

static BOOL combined(void) { return SGSingChosenModel() == SGSingModelCombined; }

static const SGSingModelFiles *chosen(void) {
    return &kModels[combined() ? SGSingModelKim : SGSingChosenModel()];
}

static BOOL partOfChoice(int kind) {
    return combined() ? kind == SGSingModelKim || kind == SGSingModelStems : kind == (int)SGSingChosenModel();
}

static long long totalBytes(const SGSingModelFiles *model) {
    long long total = 0;
    for (int i = 0; i < kFileCount; i++) total += model->files[i].size;
    return total;
}

static NSURL *singFolder(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"Vitrine" isDirectory:YES] URLByAppendingPathComponent:@"Sing" isDirectory:YES];
}

static NSURL *modelFolder(const SGSingModelFiles *model) {
    return [singFolder() URLByAppendingPathComponent:model->folder isDirectory:YES];
}

// A FLEX build's hand-put copy of `model` (SGSingModelURL).
static NSURL *devFolder(const SGSingModelFiles *model) {
    return [[singFolder() URLByAppendingPathComponent:@"dev" isDirectory:YES] URLByAppendingPathComponent:model->folder isDirectory:YES];
}

static NSURL *oldFolder(void) {
    return [singFolder() URLByAppendingPathComponent:@"separator.mlmodelc" isDirectory:YES];
}

static NSURL *stagingFolder(const SGSingModelFiles *model) {
    return [singFolder() URLByAppendingPathComponent:model->staging isDirectory:YES];
}

// A stopped download's resume data for file `index`, beside the staging folder: everything in that folder is moved
// into the model.
static NSURL *resumeFile(const SGSingModelFiles *model, int index) {
    return [singFolder() URLByAppendingPathComponent:[NSString stringWithFormat:@"%@-%d.resume", model->staging, index]];
}

static long long sizeOf(NSURL *url) {
    return [[NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil][NSFileSize] longLongValue];
}

// Whether every file of `files` is in `folder` at its size; the hashes were checked as each came in.
static BOOL completeWith(NSURL *folder, const SGSingFile *files, int count) {
    for (int i = 0; i < count; i++) {
        if (sizeOf([folder URLByAppendingPathComponent:files[i].path]) != files[i].size) return NO;
    }
    return YES;
}

static BOOL complete(const SGSingModelFiles *model) {
    return completeWith(modelFolder(model), model->files, kFileCount);
}

static BOOL oldComplete(void) {
    return completeWith(oldFolder(), kOldFiles, sizeof kOldFiles / sizeof kOldFiles[0]);
}

// The file's SHA-256, read a megabyte at a time: the weights are too big to read whole.
static NSString *sha256Of(NSURL *url) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:url error:nil];
    if (!handle) return nil;
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    for (;;) {
        @autoreleasepool {
            NSData *chunk = [handle readDataUpToLength:1 << 20 error:nil];
            if (!chunk.length) break;
            CC_SHA256_Update(&context, chunk.bytes, (CC_LONG)chunk.length);
        }
    }
    [handle closeFile];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *hex = [NSMutableString stringWithCapacity:2 * CC_SHA256_DIGEST_LENGTH];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static void announce(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGSingChangedNotification object:nil];
}

#pragma mark - the download

@interface SGSingDownloader : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic) const SGSingModelFiles *model;   // the one chosen when it started; a switch stops it
@property (nonatomic) int file;               // the index of the file coming in
@property (nonatomic) long long received;     // its bytes so far
@property (nonatomic, copy) NSString *error;
@property (atomic, strong) NSURLSessionDownloadTask *task;   // the one running, so a stop (on the main thread) can keep what it has
@end

static SGSingDownloader *sg_downloader;   // while a download runs
static NSString *sg_lastError;
static double sg_progress;
static BOOL sg_waitingForNetwork;   // offline, or on cellular unless allowed: the session holds the request
static BOOL sg_cellular;            // the download may use cellular and Low Data Mode networks
static BOOL sg_checking;            // the weights' checksum is being read
// Removals of each model (kModels' order), main thread: a stopped download's late resume data checks it.
static NSUInteger sg_removals[kPhysicalModels];
static const SGSingModelFiles *downloadTarget(void);

@implementation SGSingDownloader {
    NSURLSession *_session;
    BOOL _resumed;                     // it carries on from resume data
    BOOL _restart;                     // resume data the server no longer takes: the file again from the start
    int _attempts;
    BOOL _cancelled;
}

- (void)start {
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.defaultSessionConfiguration;
    configuration.timeoutIntervalForRequest = 60;
    // Offline, a request (a retry too) waits for the network rather than failing at once; and so it does on cellular
    // or a Low Data Mode network, 104 MB being a lot of a plan, until the user says it may use them.
    configuration.waitsForConnectivity = YES;
    configuration.allowsExpensiveNetworkAccess = sg_cellular;
    configuration.allowsConstrainedNetworkAccess = sg_cellular;
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 1;
    _session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:queue];
    NSError *error;
    [NSFileManager.defaultManager createDirectoryAtURL:stagingFolder(self.model) withIntermediateDirectories:YES attributes:nil error:&error];
    NSURL *folder = singFolder();
    [folder setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    [queue addOperationWithBlock:^{ [self next]; }];
}

// Stopped, the file coming in is kept as resume data for the next download; the session goes once it is written.
- (void)cancel {
    _cancelled = YES;
    NSURLSession *session = _session;
    NSURLSessionDownloadTask *task = self.task;
    if (!task) {
        [session invalidateAndCancel];
        return;
    }
    NSURL *resume = resumeFile(self.model, self.file);
    NSUInteger index = (NSUInteger)(self.model - kModels), removals = sg_removals[index];
    [task cancelByProducingResumeData:^(NSData *data) {
        [session invalidateAndCancel];
        // On the main thread, where models are removed: a removal since the stop wins, as the resume data would bring
        // back a file of the model it removed.
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL removed = sg_removals[index] != removals;
            if (data && !removed) [data writeToURL:resume atomically:YES];
            SGLog(@"sing: the download is stopped%@", removed ? @", and what came in is dropped with its model" : data ? @", what came in is kept" : @"");
        });
    }];
}

- (void)download:(NSURL *)url resumeData:(NSData *)resume {
    _resumed = resume != nil;
    NSURLSessionDownloadTask *task = resume ? [_session downloadTaskWithResumeData:resume] : [_session downloadTaskWithURL:url];
    self.task = task;
    [task resume];
}

- (NSURL *)fileURL {
    NSString *path = self.model->files[self.file].path;
    if (self.model->release) {
        return [NSURL URLWithString:[[kReleaseBase stringByAppendingFormat:@"%@/", self.model->release] stringByAppendingString:[path stringByReplacingOccurrencesOfString:@"/" withString:@"__"]]];
    }
    return [NSURL URLWithString:[NSString stringWithFormat:@"%@%@/%@", kRepo, self.model->folder, path]];
}

// The first file not already in the staging folder from an earlier try, or the move into place.
- (void)next {
    if (_cancelled) return;
    while (self.file < kFileCount && sizeOf([stagingFolder(self.model) URLByAppendingPathComponent:self.model->files[self.file].path]) == self.model->files[self.file].size) self.file++;
    self.received = 0;
    _attempts = 0;
    [self report];
    if (self.file == kFileCount) {
        [self finish];
        return;
    }
    // A stop's resume data is used once: if it fails, the file starts over.
    NSData *resume = [NSData dataWithContentsOfURL:resumeFile(self.model, self.file)];
    [NSFileManager.defaultManager removeItemAtURL:resumeFile(self.model, self.file) error:nil];
    [self download:[self fileURL] resumeData:resume];
    SGLog(@"sing: downloading %@/%@%@", self.model->folder, self.model->files[self.file].path, resume ? @", carrying on from the last download" : @"");
}

- (void)finish {
    NSFileManager *files = NSFileManager.defaultManager;
    // Resume data a stop wrote after the next download had already looked for it.
    for (int i = 0; i < kFileCount; i++) [files removeItemAtURL:resumeFile(self.model, i) error:nil];
    [files removeItemAtURL:modelFolder(self.model) error:nil];
    NSError *error;
    BOOL moved = [files moveItemAtURL:stagingFolder(self.model) toURL:modelFolder(self.model) error:&error];
    [self endWithError:moved ? nil : [NSString stringWithFormat:@"The model could not be put in place (%@)", error.localizedDescription]];
}

- (void)endWithError:(NSString *)error {
    [_session finishTasksAndInvalidate];
    if (error) SGLog(@"sing: the download of %@ failed: %@", self.model->folder, error);
    else SGLog(@"sing: %@ is downloaded and checked", self.model->folder);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sg_downloader != self) return;
        sg_downloader = nil;
        sg_waitingForNetwork = NO;
        sg_lastError = error;
        if (!error) [NSUserDefaults.standardUserDefaults removeObjectForKey:self.model->pausedKey];
        // The update in: the old model goes now, and Sing.x loads this one the next time it wants the model.
        if (!error) SGSingRemoveOldModel();
        sg_modelGeneration++;
        // Combined downloads only the missing components, in order; each is still verified and installed on its own.
        if (!error && combined() && downloadTarget()) SGSingDownloadModel();
        else announce();
    });
}

- (void)report {
    long long done = self.received;
    for (int i = 0; i < self.file && i < kFileCount; i++) done += self.model->files[i].size;
    double progress = (double)done / totalBytes(self.model);
    // A few times a second is enough for the row and the button.
    static CFAbsoluteTime reported;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - reported < 0.25 && progress < 1) return;
    reported = now;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sg_downloader != self) return;
        sg_progress = progress;
        sg_waitingForNetwork = NO;
        announce();
    });
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)written
 totalBytesWritten:(int64_t)totalWritten totalBytesExpectedToWrite:(int64_t)expected {
    self.received = MIN(totalWritten, self.model->files[self.file].size);
    [self report];
}

- (void)URLSession:(NSURLSession *)session taskIsWaitingForConnectivity:(NSURLSessionTask *)task {
    SGLog(@"sing: waiting for the network to download %@", self.model->files[self.file].path);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sg_downloader != self) return;
        sg_waitingForNetwork = YES;
        announce();
    });
}

// The file is checked here, before the session deletes it, and kept in the staging folder if it is the one
// pinned.
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    // Stopped as the file came in: keeping it would put back a staging folder a removal may have just taken away.
    if (_cancelled) return;
    SGSingFile file = self.model->files[self.file];
    NSInteger status = [task.response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)task.response).statusCode : 0;
    BOOL answered = status == 200 || status == 206;
    if (!answered && _resumed) {
        // Resume data the server no longer takes, its signed address run out after a day: the file again.
        SGLog(@"sing: the server answered %ld to carrying on %@, so it starts over", (long)status, file.path);
        _restart = YES;
        return;
    }
    long long size = sizeOf(location);
    BOOL big = file.size > 1000 * 1000;
    if (big) dispatch_async(dispatch_get_main_queue(), ^{ sg_checking = YES; announce(); });
    NSString *hash = size == file.size ? sha256Of(location) : nil;
    if (big) dispatch_async(dispatch_get_main_queue(), ^{ sg_checking = NO; announce(); });
    SGLog(@"sing: %@ came in, %ld, %lld bytes", file.path, (long)status, size);
    if (!answered || size != file.size || ![hash isEqualToString:@(file.sha256)]) {
        self.error = !answered ? [NSString stringWithFormat:@"The server answered %ld for %@", (long)status, file.path]
                                 : [NSString stringWithFormat:@"%@ is not the file Karaoke expects (%lld bytes%@)", file.path, size, hash ? @", another checksum" : @""];
        return;
    }
    NSURL *target = [stagingFolder(self.model) URLByAppendingPathComponent:file.path];
    [NSFileManager.defaultManager createDirectoryAtURL:target.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [NSFileManager.defaultManager removeItemAtURL:target error:nil];
    NSError *error;
    if (![NSFileManager.defaultManager moveItemAtURL:location toURL:target error:&error]) {
        self.error = [NSString stringWithFormat:@"%@ could not be kept (%@)", file.path, error.localizedDescription];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (_cancelled) return;
    if (_restart) {
        _restart = NO;
        [self download:[self fileURL] resumeData:nil];
        return;
    }
    if (self.error) {
        NSString *message = self.error;
        self.error = nil;
        [self endWithError:message];
        return;
    }
    if (!error) {
        self.file++;
        [self next];
        return;
    }
    NSData *resume = error.userInfo[NSURLSessionDownloadTaskResumeData];
    if (++_attempts <= kRetries) {
        SGLog(@"sing: %@ stopped (%@), trying again%@", self.model->files[self.file].path, error.localizedDescription, resume ? @" from where it was" : @"");
        [self download:[self fileURL] resumeData:resume];
        return;
    }
    [self endWithError:error.localizedDescription];
}

@end

#pragma mark - what Sing asks

SGSingModelState SGSingModelCurrentState(void) {
    // The old model works on while its update downloads.
    if (sg_downloader && !SGSingModelUpdateAvailable()) return SGSingModelDownloading;
    return SGSingModelURL() ? SGSingModelReady : SGSingModelMissing;
}

static NSURL *singleModelURL(void) {
    // Checked by size once a launch, and again after a download, a delete or a switch changes it, or the key changes by
    // another way (a settings import): a folder not checked could be missing a file, which crashes Core ML.
    static int known = -1, oldKnown = -1;
    static NSURL *dev;
    static NSUInteger knownGeneration = NSUIntegerMax;
    static const SGSingModelFiles *knownModel;
    const SGSingModelFiles *model = chosen();
    if (knownGeneration != sg_modelGeneration || knownModel != model) {
        knownGeneration = sg_modelGeneration;
        knownModel = model;
        known = complete(model);
        // The old model stands in for the full one alone: it is the full one's earlier export.
        oldKnown = model == &kModels[SGSingModelFull] && oldComplete();
        // FLEX builds only (Diagnostics' SGIsDebugBuild, which the harnesses do not link): a copy of the chosen model
        // put in Sing/dev/ by hand, for a model not on Hugging Face yet, neither downloaded nor checked. Core ML crashes
        // the process on a compiled model with a file missing (model.mil, weights/weight.bin; a short file fails
        // cleanly), so a copy cut off halfway is not loaded.
        NSURL *folder = devFolder(model);
        int present = 0;
        for (int i = 0; i < kFileCount; i++) present += sizeOf([folder URLByAppendingPathComponent:model->files[i].path]) > 0;
        BOOL there = present == kFileCount, flex = NSClassFromString(@"FLEXManager") != nil;
        if (there && flex && ![dev isEqual:folder]) SGLog(@"sing: DEV MODEL: the voice model is the unchecked copy in %@, not a download (a FLEX build)", folder.path);
        if (there && !flex) SGLog(@"sing: a dev model is in %@, and only a FLEX build loads it", folder.path);
        if (present && !there) SGLog(@"sing: the dev model in %@ has %d of its %d files, so it is not loaded", folder.path, present, kFileCount);
        dev = there && flex ? folder : nil;
    }
    return dev ?: known ? modelFolder(model) : oldKnown ? oldFolder() : nil;
}

NSURL *SGSingModelURLOfKind(SGSingModelKind kind) {
    if (kind < SGSingModelFull || (NSInteger)kind >= kPhysicalModels) return nil;
    const SGSingModelFiles *model = &kModels[kind];
    return complete(model) ? modelFolder(model) : nil;
}

NSArray<NSURL *> *SGSingModelURLs(void) {
    if (!combined()) {
        NSURL *url = singleModelURL();
        return url ? @[url] : @[];
    }
    static NSUInteger known = NSUIntegerMax;
    static NSArray<NSURL *> *urls;
    if (known != sg_modelGeneration) {
        NSURL *voice = SGSingModelURLOfKind(SGSingModelKim), *stems = SGSingModelURLOfKind(SGSingModelStems);
        urls = voice && stems ? @[voice, stems] : @[];
        known = sg_modelGeneration;
    }
    return urls;
}

NSURL *SGSingModelURL(void) { return SGSingModelURLs().firstObject; }

static const SGSingModelFiles *downloadTarget(void) {
    if (!combined()) return chosen();
    if (!complete(&kModels[SGSingModelKim])) return &kModels[SGSingModelKim];
    if (!complete(&kModels[SGSingModelStems])) return &kModels[SGSingModelStems];
    return NULL;
}

void SGSetSingChosenModel(SGSingModelKind kind) {
    if (kind < SGSingModelFull || kind >= SGSingModelCount || kind == SGSingChosenModel()) return;
    // The other model's download stops, keeping what came in under its own name for when it is chosen again.
    if (sg_downloader) SGSingCancelModelDownload();
    [NSUserDefaults.standardUserDefaults setInteger:kind forKey:SGKeySingModel];
    sg_lastError = nil;
    sg_modelGeneration++;
    SGLog(@"sing: the voice model is now %@ (%@)", kind == SGSingModelCombined ? @"Combined" : kModels[kind].folder,
          SGSingModelURL() ? @"on the iPhone, Karaoke loads it" : @"not downloaded");
    // Sing.x loads it in place of the one before, or lets that one go if this one is not here.
    announce();
}

// This model in place, the dev copy or the download: nothing to download.
static BOOL hasModel(void) {
    return SGSingModelURL() && !SGSingModelUpdateAvailable();
}

double SGSingModelProgress(void) {
    if (!sg_downloader) return hasModel() ? 1 : 0;
    if (!combined()) return sg_progress;
    const SGSingModelFiles *model = sg_downloader.model;
    const SGSingModelFiles *other = &kModels[model == &kModels[SGSingModelKim] ? SGSingModelStems : SGSingModelKim];
    double bytes = sg_progress * totalBytes(model) + (complete(other) ? totalBytes(other) : 0);
    return bytes / (totalBytes(model) + totalBytes(other));
}

BOOL SGSingModelWaitingForNetwork(void) {
    return sg_downloader && sg_waitingForNetwork;
}

NSString *SGSingModelError(void) {
    return sg_lastError;
}

NSString *SGSingModelSizeText(void) {
    return SGSingModelSizeTextOf(SGSingChosenModel());
}

NSString *SGSingModelSizeTextOf(SGSingModelKind kind) {
    if (kind < SGSingModelFull || kind >= SGSingModelCount) return @"";
    long long size = kind == SGSingModelCombined ? totalBytes(&kModels[SGSingModelKim]) + totalBytes(&kModels[SGSingModelStems])
                                               : totalBytes(&kModels[kind]);
    return [NSByteCountFormatter stringFromByteCount:size countStyle:NSByteCountFormatterCountStyleFile];
}

static long long bytesToCome(const SGSingModelFiles *model) {
    long long left = 0;
    for (int i = 0; i < kFileCount; i++) {
        if (sizeOf([stagingFolder(model) URLByAppendingPathComponent:model->files[i].path]) != model->files[i].size) left += model->files[i].size;
    }
    return left;
}

void SGSingDownloadModel(void) {
    if (sg_downloader || hasModel()) return;
    const SGSingModelFiles *target = downloadTarget();
    if (!target) return;
    // The volume Application Support is on, which the staging folder's parent may not exist on yet.
    NSURL *support = singFolder().URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
    NSNumber *free = [support resourceValuesForKeys:@[NSURLVolumeAvailableCapacityForImportantUsageKey] error:nil][NSURLVolumeAvailableCapacityForImportantUsageKey];
    long long wanted = bytesToCome(target) + kSpareSpace;
    if (combined()) {
        const SGSingModelFiles *other = &kModels[target == &kModels[SGSingModelKim] ? SGSingModelStems : SGSingModelKim];
        if (!complete(other)) wanted += bytesToCome(other);
    }
    if (free && free.longLongValue < wanted) {
        NSByteCountFormatterCountStyle style = NSByteCountFormatterCountStyleFile;
        sg_lastError = [NSString stringWithFormat:@"The iPhone has %@ free, and the voice model needs %@ more.",
                        [NSByteCountFormatter stringFromByteCount:free.longLongValue countStyle:style],
                        [NSByteCountFormatter stringFromByteCount:wanted - free.longLongValue countStyle:style]];
        SGLog(@"sing: the download does not start: %@", sg_lastError);
        announce();
        return;
    }
    sg_lastError = nil;
    sg_progress = 0;
    sg_waitingForNetwork = NO;
    sg_downloader = [SGSingDownloader new];
    sg_downloader.model = target;
    [sg_downloader start];
    announce();
}

void SGSingDownloadModelOverCellular(void) {
    if (!sg_downloader) {
        sg_cellular = YES;
        SGSingDownloadModel();
        return;
    }
    if (sg_cellular) return;
    // The running download's session forbids cellular: it stops keeping what it has, and starts again allowed.
    SGSingCancelModelDownload();
    sg_cellular = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ SGSingDownloadModel(); });
}

BOOL SGSingModelOverCellular(void) {
    return sg_cellular;
}

BOOL SGSingModelChecking(void) {
    return sg_downloader && sg_checking;
}

long long SGSingModelPausedBytes(void) {
    if (sg_downloader || hasModel()) return 0;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (combined()) return [defaults integerForKey:kModels[SGSingModelKim].pausedKey] + [defaults integerForKey:kModels[SGSingModelStems].pausedKey];
    return [defaults integerForKey:chosen()->pausedKey];
}

void SGSingCancelModelDownload(void) {
    SGSingDownloader *downloader = sg_downloader;
    if (downloader) [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)(sg_progress * totalBytes(downloader.model)) forKey:downloader.model->pausedKey];
    [downloader cancel];
    sg_downloader = nil;
    sg_modelGeneration++;
    announce();
}

static long long bytesIn(NSURL *url) {
    long long bytes = sizeOf(url);
    for (NSURL *file in [NSFileManager.defaultManager enumeratorAtURL:url includingPropertiesForKeys:@[NSURLFileSizeKey] options:0 errorHandler:nil]) bytes += sizeOf(file);
    return bytes;
}

// Deletes what of `urls` is there, adding the bytes freed to `freed`; whether there was any.
static BOOL removeAll(NSArray<NSURL *> *urls, long long *freed) {
    NSFileManager *files = NSFileManager.defaultManager;
    BOOL found = NO;
    for (NSURL *url in urls) {
        if (![files fileExistsAtPath:url.path]) continue;
        found = YES;
        *freed += bytesIn(url);
        [files removeItemAtURL:url error:nil];
    }
    return found;
}

// What the old model's download left: its staging folder and resume data, one per file (named one by one:
// download-ane-N.resume and download-light-N.resume are the two models' own).
static NSArray<NSURL *> *oldLeftovers(void) {
    NSMutableArray<NSURL *> *leftovers = [NSMutableArray arrayWithObject:[singFolder() URLByAppendingPathComponent:@"download"]];
    for (int i = 0; i < 5; i++) [leftovers addObject:[singFolder() URLByAppendingPathComponent:[NSString stringWithFormat:@"download-%d.resume", i]]];
    return leftovers;
}

// Everything of `model` in Sing/: the compiled model, its download's folder and resume data and a FLEX build's copy,
// and for the full model the old one it replaced, with what that one's download left.
static NSArray<NSURL *> *filesOf(const SGSingModelFiles *model) {
    NSMutableArray<NSURL *> *urls = [NSMutableArray arrayWithObjects:modelFolder(model), stagingFolder(model), devFolder(model), nil];
    for (int i = 0; i < kFileCount; i++) [urls addObject:resumeFile(model, i)];
    if (model == &kModels[SGSingModelFull]) {
        [urls addObject:oldFolder()];
        [urls addObjectsFromArray:oldLeftovers()];
    }
    return urls;
}

static void removeModel(const SGSingModelFiles *model) {
    sg_removals[model - kModels]++;
    long long freed = 0;
    removeAll(filesOf(model), &freed);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:model->pausedKey];
    SGLog(@"sing: %@ is removed, %@ freed", model->folder, [NSByteCountFormatter stringFromByteCount:freed countStyle:NSByteCountFormatterCountStyleFile]);
    sg_modelGeneration++;
    announce();
}

void SGSingDeleteModel(void) {
    SGSingCancelModelDownload();
    if (combined()) {
        removeModel(&kModels[SGSingModelStems]);
        removeModel(&kModels[SGSingModelKim]);
    } else removeModel(chosen());
}

long long SGSingOtherModelBytes(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    long long bytes = 0;
    for (int k = 0; k < kPhysicalModels; k++) {
        if (partOfChoice(k)) continue;
        for (NSURL *url in filesOf(&kModels[k])) {
            if ([files fileExistsAtPath:url.path]) bytes += bytesIn(url);
        }
    }
    return bytes;
}

// No download of it runs: choosing another model stopped it. Removes every model but the chosen one.
void SGSingDeleteOtherModel(void) {
    for (int k = 0; k < kPhysicalModels; k++) {
        if (!partOfChoice(k)) removeModel(&kModels[k]);
    }
}

void SGSingRemoveOldModel(void) {
    // No model file is deleted from the phone by this build: the older models stay where they are.
    SGLog(@"sing: the older voice models are kept on the phone (this build deletes none)");
}

BOOL SGSingModelUpdateAvailable(void) {
    return [SGSingModelURL() isEqual:oldFolder()];
}

BOOL SGSingModelUpdateDownloading(void) {
    return sg_downloader && SGSingModelUpdateAvailable();
}

NSString *SGSingModelInUseSizeText(void) {
    long long total = 0;
    for (size_t i = 0; i < sizeof kOldFiles / sizeof kOldFiles[0]; i++) total += kOldFiles[i].size;
    return SGSingModelUpdateAvailable() ? [NSByteCountFormatter stringFromByteCount:total countStyle:NSByteCountFormatterCountStyleFile]
                                        : SGSingModelSizeText();
}

NSArray<NSString *> *SGSingComputeUnitNames(void) {
    return @[@"Automatic", @"CPU only"];
}

BOOL SGSingOSSupported(void) {
    if (@available(iOS 18.0, *)) return YES;
    return NO;
}
