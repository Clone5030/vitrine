#import "SGModelStore.h"
#import <CommonCrypto/CommonDigest.h>
#import "Core/SGCore.h"

static const int kRetries = 3;
// Room a download leaves on the disk besides itself.
static const long long kSpareSpace = 64ll * 1000 * 1000;

static long long totalBytes(const SGModelFiles *model) {
    long long total = 0;
    for (int i = 0; i < model->count; i++) total += model->files[i].size;
    return total;
}

static long long sizeOf(NSURL *url) {
    return [[NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil][NSFileSize] longLongValue];
}

NSString *SGModelBytes(long long bytes) {
    return [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
}

// By size only: the hashes were checked as each came in.
BOOL SGModelFilesIn(NSURL *folder, const SGModelFile *files, int count) {
    for (int i = 0; i < count; i++) {
        if (sizeOf([folder URLByAppendingPathComponent:files[i].path]) != files[i].size) return NO;
    }
    return YES;
}

static long long bytesIn(NSURL *url) {
    long long bytes = sizeOf(url);
    for (NSURL *file in [NSFileManager.defaultManager enumeratorAtURL:url includingPropertiesForKeys:@[NSURLFileSizeKey] options:0 errorHandler:nil]) bytes += sizeOf(file);
    return bytes;
}

BOOL SGModelRemoveFiles(NSArray<NSURL *> *urls, long long *freed) {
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

// The file's SHA-256, read a megabyte at a time: a model's weights are too big to read whole.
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

@class SGModelDownload;

// What the download reads and writes of its store.
@interface SGModelStore ()
@property (nonatomic, readonly) NSString *repo;
@property (nonatomic, strong) SGModelDownload *running;   // while one runs
@property (nonatomic) double progressNow;
@property (nonatomic) BOOL waitingNow, checkingNow;
@property (nonatomic, readwrite) BOOL overCellular;
- (NSInteger)indexOf:(const SGModelFiles *)model;
- (NSURL *)modelFolder:(const SGModelFiles *)model;
- (NSURL *)stagingFolder:(const SGModelFiles *)model;
- (NSURL *)resumeFile:(int)index of:(const SGModelFiles *)model;
- (NSUInteger)removalsOf:(NSInteger)model;
- (void)ended:(SGModelDownload *)download error:(NSString *)error;
- (void)keepPausedBytes;
- (void)announce;
@end

#pragma mark - the download

@interface SGModelDownload : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) SGModelStore *store;
@property (nonatomic) const SGModelFiles *model;   // the one chosen when it started, or a part of it; a switch stops it
@property (nonatomic) int file;               // the index of the file coming in
@property (nonatomic) long long received;     // its bytes so far
@property (nonatomic, copy) NSString *error;
@property (atomic, strong) NSURLSessionDownloadTask *task;   // the one running, so a stop (on the main thread) can keep what it has
@end

@implementation SGModelDownload {
    NSURLSession *_session;
    BOOL _resumed;                     // it carries on from resume data
    BOOL _restart;                     // resume data the server no longer takes: the file again from the start
    int _attempts;
    BOOL _cancelled;
    CFAbsoluteTime _reported;
}

- (void)start {
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.defaultSessionConfiguration;
    configuration.timeoutIntervalForRequest = 60;
    // Offline, a request (a retry too) waits for the network rather than failing at once; and so it does on cellular
    // or a Low Data Mode network until the user says it may use them: a model can be 210 MB, a lot of a plan.
    configuration.waitsForConnectivity = YES;
    configuration.allowsExpensiveNetworkAccess = self.store.overCellular;
    configuration.allowsConstrainedNetworkAccess = self.store.overCellular;
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 1;
    _session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:queue];
    NSError *error;
    [NSFileManager.defaultManager createDirectoryAtURL:[self.store stagingFolder:self.model] withIntermediateDirectories:YES attributes:nil error:&error];
    NSURL *folder = self.store.folder;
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
    NSURL *resume = [self.store resumeFile:self.file of:self.model];
    SGModelStore *store = self.store;
    NSInteger index = [store indexOf:self.model];
    NSUInteger removals = [store removalsOf:index];
    [task cancelByProducingResumeData:^(NSData *data) {
        [session invalidateAndCancel];
        // On the main thread, where models are removed: a removal since the stop wins, as the resume data would bring
        // back a file of the model it removed.
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL removed = [store removalsOf:index] != removals;
            if (data && !removed) [data writeToURL:resume atomically:YES];
            SGLog(@"%@: the download is stopped%@", self.store.tag, removed ? @", and what came in is dropped with its model" : data ? @", what came in is kept" : @"");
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
    return [NSURL URLWithString:[NSString stringWithFormat:@"%@%@/%@", self.store.repo, self.model->folder, self.model->files[self.file].path]];
}

// The first file not already in the staging folder from an earlier try, or the move into place.
- (void)next {
    if (_cancelled) return;
    while (self.file < self.model->count && sizeOf([[self.store stagingFolder:self.model] URLByAppendingPathComponent:self.model->files[self.file].path]) == self.model->files[self.file].size) self.file++;
    self.received = 0;
    _attempts = 0;
    [self report];
    if (self.file == self.model->count) {
        [self finish];
        return;
    }
    // The resume data of a stop or a failure is used once: if it fails, the file starts over.
    NSData *resume = [NSData dataWithContentsOfURL:[self.store resumeFile:self.file of:self.model]];
    [NSFileManager.defaultManager removeItemAtURL:[self.store resumeFile:self.file of:self.model] error:nil];
    [self download:[self fileURL] resumeData:resume];
    SGLog(@"%@: downloading %@/%@%@", self.store.tag, self.model->folder, self.model->files[self.file].path, resume ? @", carrying on from the last download" : @"");
}

- (void)finish {
    NSFileManager *files = NSFileManager.defaultManager;
    // Resume data a stop wrote after the next download had already looked for it.
    for (int i = 0; i < self.model->count; i++) [files removeItemAtURL:[self.store resumeFile:i of:self.model] error:nil];
    [files removeItemAtURL:[self.store modelFolder:self.model] error:nil];
    NSError *error;
    BOOL moved = [files moveItemAtURL:[self.store stagingFolder:self.model] toURL:[self.store modelFolder:self.model] error:&error];
    [self endWithError:moved ? nil : [NSString stringWithFormat:@"The download could not be put in place (%@)", error.localizedDescription]];
}

- (void)endWithError:(NSString *)error {
    [self endWithError:error resumeData:nil];
}

// `resume` is what came in of a file given up on, kept for the next download as a stop keeps it.
- (void)endWithError:(NSString *)error resumeData:(NSData *)resume {
    NSURL *resumeFile = [self.store resumeFile:self.file of:self.model];
    [_session finishTasksAndInvalidate];
    if (error) SGLog(@"%@: the download of %@ failed: %@", self.store.tag, self.model->folder, error);
    else SGLog(@"%@: %@ is downloaded and checked", self.store.tag, self.model->folder);
    dispatch_async(dispatch_get_main_queue(), ^{
        // Not once stopped meanwhile: the model may be removed since.
        if (resume && self.store.running == self) {
            [resume writeToURL:resumeFile atomically:YES];
            [self.store keepPausedBytes];
        }
        [self.store ended:self error:error];
    });
}

- (void)report {
    long long done = self.received;
    for (int i = 0; i < self.file && i < self.model->count; i++) done += self.model->files[i].size;
    double progress = (double)done / totalBytes(self.model);
    // A few times a second is enough for the row and the button.
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - _reported < 0.25 && progress < 1) return;
    _reported = now;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.store.progressNow = progress;
        self.store.waitingNow = NO;
        [self.store announce];
    });
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)written
 totalBytesWritten:(int64_t)totalWritten totalBytesExpectedToWrite:(int64_t)expected {
    self.received = MIN(totalWritten, self.model->files[self.file].size);
    [self report];
}

- (void)URLSession:(NSURLSession *)session taskIsWaitingForConnectivity:(NSURLSessionTask *)task {
    SGLog(@"%@: waiting for the network to download %@", self.store.tag, self.model->files[self.file].path);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.store.running != self) return;
        self.store.waitingNow = YES;
        [self.store announce];
    });
}

// The file is checked here, before the session deletes it, and kept in the staging folder if it is the one
// pinned.
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    // Stopped as the file came in: keeping it would put back a staging folder a removal may have just taken away.
    if (_cancelled) return;
    SGModelFile file = self.model->files[self.file];
    NSInteger status = [task.response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)task.response).statusCode : 0;
    BOOL answered = status == 200 || status == 206;
    if (!answered && _resumed) {
        // Resume data the server no longer takes, its signed address run out after a day: the file again.
        SGLog(@"%@: the server answered %ld to carrying on %@, so it starts over", self.store.tag, (long)status, file.path);
        _restart = YES;
        return;
    }
    long long size = sizeOf(location);
    BOOL big = file.size > 1000 * 1000;
    if (big) dispatch_async(dispatch_get_main_queue(), ^{ self.store.checkingNow = YES; [self.store announce]; });
    NSString *hash = size == file.size ? sha256Of(location) : nil;
    if (big) dispatch_async(dispatch_get_main_queue(), ^{ self.store.checkingNow = NO; [self.store announce]; });
    SGLog(@"%@: %@ came in, %ld, %lld bytes", self.store.tag, file.path, (long)status, size);
    if (!answered || size != file.size || ![hash isEqualToString:@(file.sha256)]) {
        self.error = !answered ? [NSString stringWithFormat:@"The server answered %ld for %@", (long)status, file.path]
                                 : [NSString stringWithFormat:@"%@ is not the file %@ expects (%lld bytes%@)", file.path, self.store.owner, size, hash ? @", another checksum" : @""];
        return;
    }
    NSURL *target = [[self.store stagingFolder:self.model] URLByAppendingPathComponent:file.path];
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
        SGLog(@"%@: %@ stopped (%@ %ld), trying again%@", self.store.tag, self.model->files[self.file].path, error.domain, (long)error.code, resume ? @" from where it was" : @"");
        [self download:[self fileURL] resumeData:resume];
        return;
    }
    [self endWithError:error.localizedDescription resumeData:resume];
}

@end


#pragma mark - the store

@implementation SGModelStore {
    const SGModelFiles *_models;
    NSString *_key, *_error;
    // Removals of each model, main thread: a stopped download's late resume data checks it.
    NSMutableArray<NSNumber *> *_removals;
    // The parts the running download still brings, the one coming in first; what it brings in all, and what it has.
    NSArray<NSNumber *> *_coming;
    long long _runBytes, _runDone;
    // What `urls` and `missing` last found, for this generation and this model.
    NSArray<NSURL *> *_urls;
    NSArray<NSNumber *> *_missing;
    NSMutableSet<NSURL *> *_devTold;
    NSUInteger _knownGeneration;
    NSInteger _knownModel;
}

- (instancetype)initWithModels:(const SGModelFiles *)models count:(NSInteger)count repo:(NSString *)repo folder:(NSString *)folder key:(NSString *)key {
    if (!(self = [super init])) return nil;
    _models = models;
    _count = count;
    _repo = [repo copy];
    _key = [key copy];
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    _folder = [[support URLByAppendingPathComponent:@"Vitrine" isDirectory:YES] URLByAppendingPathComponent:folder isDirectory:YES];
    _removals = [NSMutableArray array];
    for (NSInteger i = 0; i < count; i++) [_removals addObject:@0];
    _knownModel = NSNotFound;
    _devTold = [NSMutableSet set];
    return self;
}

- (NSInteger)indexOf:(const SGModelFiles *)model { return model - _models; }
- (NSUInteger)removalsOf:(NSInteger)model { return _removals[(NSUInteger)model].unsignedIntegerValue; }

- (NSArray<NSNumber *> *)partsOf:(NSInteger)model {
    const SGModelFiles *choice = &_models[model];
    if (!choice->partCount) return @[@(model)];
    NSMutableArray<NSNumber *> *parts = [NSMutableArray array];
    for (int i = 0; i < choice->partCount; i++) [parts addObject:@(choice->parts[i])];
    return parts;
}

- (long long)bytesOf:(NSArray<NSNumber *> *)parts {
    long long bytes = 0;
    for (NSNumber *part in parts) bytes += totalBytes(&_models[part.integerValue]);
    return bytes;
}

- (NSURL *)modelFolder:(const SGModelFiles *)model {
    return [_folder URLByAppendingPathComponent:model->folder isDirectory:YES];
}

- (NSURL *)devFolder:(const SGModelFiles *)model {
    return [[_folder URLByAppendingPathComponent:@"dev" isDirectory:YES] URLByAppendingPathComponent:model->folder isDirectory:YES];
}

- (NSURL *)stagingFolder:(const SGModelFiles *)model {
    return [_folder URLByAppendingPathComponent:model->staging isDirectory:YES];
}

// Beside the staging folder: everything in that folder is moved into the model.
- (NSURL *)resumeFile:(int)index of:(const SGModelFiles *)model {
    return [_folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%@-%d.resume", model->staging, index]];
}

- (void)announce {
    [NSNotificationCenter.defaultCenter postNotificationName:self.notification object:nil];
}

- (void)ended:(SGModelDownload *)download error:(NSString *)error {
    if (_running != download) return;
    _running = nil;
    _waitingNow = NO;
    _error = error;
    if (!error) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:download.model->pausedKey];
        if (self.installed) self.installed();
    }
    _generation++;
    // A choice's next missing part.
    _runDone += error ? 0 : totalBytes(download.model);
    _coming = error ? nil : [_coming subarrayWithRange:NSMakeRange(1, _coming.count - 1)];
    if (_coming.count) [self startNext];
    [self announce];
}

- (NSInteger)chosen {
    NSInteger model = [NSUserDefaults.standardUserDefaults integerForKey:_key];
    return model > 0 && model < _count ? model : 0;
}

- (void)setChosen:(NSInteger)model {
    if (model == self.chosen) return;
    // The model before's download stops, keeping what came in under its own name for when it is chosen again.
    if (_running) [self cancel];
    [NSUserDefaults.standardUserDefaults setInteger:model forKey:_key];
    _error = nil;
    _generation++;
    SGLog(@"%@: %@ is now %@ (%@)", self.tag, self.noun, _models[model].folder,
          self.url ? @"on the iPhone" : self.missing.count < [self partsOf:model].count ? @"partly on the iPhone" : @"not downloaded");
    [self announce];
}

- (BOOL)isComplete:(NSInteger)model {
    for (NSNumber *part in [self partsOf:model]) {
        const SGModelFiles *files = &_models[part.integerValue];
        if (!SGModelFilesIn([self modelFolder:files], files->files, files->count)) return NO;
    }
    return YES;
}

// A model's folder, nil until it is downloaded; reads the disk.
- (NSURL *)folderOf:(NSInteger)index {
    const SGModelFiles *model = &_models[index];
    // FLEX builds only (Diagnostics' SGIsDebugBuild, which the harnesses do not link): a copy of the chosen model
    // put in dev/ by hand, for a model not on Hugging Face yet, neither downloaded nor checked. Core ML crashes
    // the process on a compiled model with a file missing (model.mil, weights/weight.bin; a short file fails
    // cleanly), so a copy cut off halfway is not loaded.
    NSURL *folder = [self devFolder:model];
    int present = 0;
    for (int i = 0; i < model->count; i++) present += sizeOf([folder URLByAppendingPathComponent:model->files[i].path]) > 0;
    BOOL there = present == model->count, flex = NSClassFromString(@"FLEXManager") != nil;
    if (there && flex && ![_devTold containsObject:folder]) SGLog(@"%@: DEV MODEL: %@ is the unchecked copy in %@, not a download (a FLEX build)", self.tag, self.noun, folder.path);
    if (there && !flex) SGLog(@"%@: a dev model is in %@, and only a FLEX build loads it", self.tag, folder.path);
    if (present && !there) SGLog(@"%@: the dev model in %@ has %d of its %d files, so it is not loaded", self.tag, folder.path, present, model->count);
    if (there && flex) {
        [_devTold addObject:folder];
        return folder;
    }
    [_devTold removeObject:folder];
    return [self isComplete:index] ? [self modelFolder:model] : nil;
}

// Checked by size once a launch, and again after a download, a removal or a switch changes it, or the key changes by
// another way (a settings import): a folder not checked could be missing a file, which crashes Core ML.
- (void)look {
    NSInteger index = self.chosen;
    if (_knownGeneration == _generation && _knownModel == index) return;
    _knownGeneration = _generation;
    _knownModel = index;
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSMutableArray<NSNumber *> *missing = [NSMutableArray array];
    for (NSNumber *part in [self partsOf:index]) {
        NSURL *url = [self folderOf:part.integerValue];
        if (url) [urls addObject:url];
        else [missing addObject:part];
    }
    _urls = urls;
    _missing = missing;
}

- (NSArray<NSURL *> *)urls {
    [self look];
    return _missing.count ? nil : _urls;
}

- (NSArray<NSNumber *> *)missing {
    [self look];
    return _missing;
}

- (NSURL *)url { return self.urls.firstObject; }

- (SGModelState)state { return _running ? SGModelDownloading : self.url ? SGModelReady : SGModelMissing; }
- (BOOL)downloading { return _running != nil; }
- (double)progress { return _running ? (_runDone + _progressNow * totalBytes(_running.model)) / _runBytes : self.url ? 1 : 0; }
- (BOOL)waiting { return _running && _waitingNow; }
- (BOOL)checking { return _running && _checkingNow; }
- (NSString *)error { return _error; }
- (NSString *)sizeText { return [self sizeTextOf:self.chosen]; }
- (NSString *)sizeTextOf:(NSInteger)model { return SGModelBytes([self bytesOf:[self partsOf:model]]); }
- (NSString *)downloadText { return _running ? SGModelBytes(_runBytes) : self.url ? self.sizeText : SGModelBytes([self bytesOf:self.missing]); }

- (long long)pausedBytes {
    if (_running) return 0;
    long long bytes = 0;
    for (NSNumber *part in self.missing) bytes += [NSUserDefaults.standardUserDefaults integerForKey:_models[part.integerValue].pausedKey];
    return bytes;
}

- (long long)bytesToCome {
    long long left = 0;
    for (NSNumber *part in self.missing) {
        const SGModelFiles *model = &_models[part.integerValue];
        for (int i = 0; i < model->count; i++) {
            if (sizeOf([[self stagingFolder:model] URLByAppendingPathComponent:model->files[i].path]) != model->files[i].size) left += model->files[i].size;
        }
    }
    return left;
}

- (void)download {
    if (_running || self.url) return;
    // The volume Application Support is on, which the staging folder's parent may not exist on yet.
    NSURL *support = _folder.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
    NSNumber *free = [support resourceValuesForKeys:@[NSURLVolumeAvailableCapacityForImportantUsageKey] error:nil][NSURLVolumeAvailableCapacityForImportantUsageKey];
    long long wanted = [self bytesToCome] + kSpareSpace;
    if (free && free.longLongValue < wanted) {
        _error = [NSString stringWithFormat:@"The iPhone has %@ free, and %@ needs %@ more.", SGModelBytes(free.longLongValue), self.noun, SGModelBytes(wanted - free.longLongValue)];
        SGLog(@"%@: the download does not start: %@", self.tag, _error);
        [self announce];
        return;
    }
    _error = nil;
    _coming = self.missing;
    _runBytes = [self bytesOf:_coming];
    _runDone = 0;
    [self startNext];
    [self announce];
}

- (void)startNext {
    _progressNow = 0;
    _waitingNow = NO;
    _running = [SGModelDownload new];
    _running.store = self;
    _running.model = &_models[_coming.firstObject.integerValue];
    [_running start];
}

- (void)downloadOverCellular {
    if (!_running) {
        _overCellular = YES;
        [self download];
        return;
    }
    if (_overCellular) return;
    // The running download's session forbids cellular: it stops keeping what it has, and starts again allowed.
    [self cancel];
    _overCellular = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self download]; });
}

// How much of the running download is in, for when it carries on.
- (void)keepPausedBytes {
    [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)(_progressNow * totalBytes(_running.model)) forKey:_running.model->pausedKey];
}

- (void)cancel {
    SGModelDownload *download = _running;
    if (download) [self keepPausedBytes];
    [download cancel];
    _running = nil;
    _generation++;
    [self announce];
}

// Everything of a model on the iPhone: the model, its download's folder and resume data, a FLEX build's copy, and what
// the feature adds.
- (NSArray<NSURL *> *)filesOf:(NSInteger)index {
    const SGModelFiles *model = &_models[index];
    NSMutableArray<NSURL *> *urls = [NSMutableArray arrayWithObjects:[self modelFolder:model], [self stagingFolder:model], [self devFolder:model], nil];
    for (int i = 0; i < model->count; i++) [urls addObject:[self resumeFile:i of:model]];
    if (self.more) [urls addObjectsFromArray:self.more(index)];
    return urls;
}

- (void)removeModel:(NSInteger)index {
    _removals[(NSUInteger)index] = @([self removalsOf:index] + 1);
    long long freed = 0;
    SGModelRemoveFiles([self filesOf:index], &freed);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:_models[index].pausedKey];
    SGLog(@"%@: %@ is removed, %@ freed", self.tag, _models[index].folder, SGModelBytes(freed));
    _generation++;
    [self announce];
}

- (void)remove {
    [self cancel];
    for (NSNumber *part in self.url ? [self partsOf:self.chosen] : self.missing) [self removeModel:part.integerValue];
}

// The models with files that are neither the one chosen nor a part of it.
- (NSArray<NSNumber *> *)others {
    NSArray<NSNumber *> *used = [self partsOf:self.chosen];
    NSMutableArray<NSNumber *> *others = [NSMutableArray array];
    for (NSInteger i = 0; i < _count; i++) if (!_models[i].partCount && ![used containsObject:@(i)]) [others addObject:@(i)];
    return others;
}

- (long long)otherBytes {
    long long bytes = 0;
    for (NSNumber *other in self.others) {
        for (NSURL *url in [self filesOf:other.integerValue]) {
            if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) bytes += bytesIn(url);
        }
    }
    return bytes;
}

// No download of them runs: choosing another model stopped it. Every one is counted as removed, on the iPhone or not:
// the resume data of a download just stopped may still be on its way (cancel).
- (void)removeOthers {
    for (NSNumber *other in self.others) [self removeModel:other.integerValue];
}

@end
