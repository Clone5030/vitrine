#import <CommonCrypto/CommonDigest.h>
#import <fcntl.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <sys/stat.h>
#import <unistd.h>
#import <zlib.h>
#import "Core/SGLog.h"
#import "SGSingCache.h"
#import "SGSingSeparator.h"

// About 200 songs of the vocals alone, or 90 with the drums and the bass (2.4 and 5.5 MB for four minutes).
static long long sg_limit = 500LL * 1000 * 1000;
static NSURL *sg_folder;

enum {
    kVersion = 1,                        // the file's layout and what its bytes mean: another one is not read
    kMostSegments = 64,
    kMostFrames = 2 * 3600 * 44100LL / kSGSingMaskHop,
    kDecoded = 4,                        // records kept unpacked: a window of two seconds spans three at most
    kWriteRecords = 24,                  // about 40 s of the song in one write
    kMostFileBytes = 64 * 1024 * 1024,
    kPacking = 4,                        // zlib's level: 6 took four times as long for 2 to 6% less
};
static const double kFramesPerSecond = 44100.0 / kSGSingMaskHop;
// How far two readings of Spotify's position may be apart, in seconds.
static const double kSlack = 0.7;

typedef struct __attribute__((packed)) {
    char magic[4];
    uint16_t version, stems, bands, hop;
    uint8_t key[CC_SHA256_DIGEST_LENGTH];
} FileHeader;

typedef struct __attribute__((packed)) {
    uint32_t magic;
    uint16_t segment, count;
    int32_t first;
    float start;
    uint32_t length;     // of the packed frames, which follow `count` prints
    uint32_t crc;        // of this header with 0 here, the prints and the packed frames
} RecordHeader;
static const uint32_t kRecordMagic = 0x31524753;   // "SGR1"

typedef struct {
    double start;
    int frames;
    int32_t *record;     // the record each frame is in, -1 for none
    uint8_t *prints;
} Segment;

static uint32_t checksum(RecordHeader header, const uint8_t *body, size_t length) {
    header.crc = 0;
    uLong crc = crc32(0, (const Bytef *)&header, sizeof header);
    return (uint32_t)crc32(crc, body, (uInt)length);
}

#pragma mark - the files

static NSURL *folder(void) {
    if (sg_folder) return sg_folder;
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [[caches URLByAppendingPathComponent:@"Vitrine" isDirectory:YES] URLByAppendingPathComponent:@"Sing" isDirectory:YES];
}

// Reads, writes and deletes one at a time, in the order asked.
static dispatch_queue_t queue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("vitrine.sing.cache", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
    return queue;
}

static NSString *sg_summary;   // main thread

static void changed(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ sg_summary = nil; });
}

static NSArray<NSURL *> *files(void) {
    NSArray<NSURL *> *all = [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder() includingPropertiesForKeys:@[NSURLContentAccessDateKey, NSURLFileSizeKey]
                                                                          options:NSDirectoryEnumerationSkipsHiddenFiles error:nil] ?: @[];
    return [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSURL *file, NSDictionary *bindings) {
        return [file.pathExtension isEqualToString:@"sing"];
    }]];
}

static long long sizeOf(NSURL *file) {
    NSNumber *size;
    [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    return size.longLongValue;
}

static atomic_uint sg_deletes;   // how often all of it was deleted: a write asked for before one is dropped

// The songs open now, by file name; they are not deleted for room.
static NSMapTable<NSString *, SGSingSong *> *sg_open;
static os_unfair_lock sg_openLock = OS_UNFAIR_LOCK_INIT;

static BOOL isOpen(NSString *name) {
    os_unfair_lock_lock(&sg_openLock);
    BOOL open = [sg_open objectForKey:name] != nil;
    os_unfair_lock_unlock(&sg_openLock);
    return open;
}

// Least recently played first, until the rest fit. The system does not keep access dates on its own: a file's is set as
// its song is opened and written.
static void makeRoom(void) {
    NSArray<NSURL *> *all = files();
    long long bytes = 0;
    for (NSURL *file in all) bytes += sizeOf(file);
    if (bytes <= sg_limit) return;
    NSMutableDictionary<NSURL *, NSDate *> *played = [NSMutableDictionary dictionary];
    for (NSURL *file in all) {
        NSDate *date;
        [file getResourceValue:&date forKey:NSURLContentAccessDateKey error:nil];
        played[file] = date ?: NSDate.distantPast;
    }
    int gone = 0;
    for (NSURL *file in [all sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) { return [played[a] compare:played[b]]; }]) {
        if (bytes <= sg_limit) break;
        if (isOpen(file.lastPathComponent)) continue;
        long long size = sizeOf(file);
        if (![NSFileManager.defaultManager removeItemAtURL:file error:nil]) continue;
        bytes -= size;
        gone++;
    }
    if (gone) SGLog(@"sing: %d saved results, the ones not played for longest, are deleted for room", gone);
}

static void append(NSURL *file, FileHeader header, NSData *records) {
    [NSFileManager.defaultManager createDirectoryAtURL:folder() withIntermediateDirectories:YES attributes:nil error:nil];
    int handle = open(file.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (handle < 0) return;
    struct stat info;
    BOOL ok = fstat(handle, &info) == 0 && info.st_size + (off_t)records.length <= kMostFileBytes;
    if (ok) {
        // iOS may have cleared the folder since the song was opened: the file starts again, each record good by itself.
        NSMutableData *data = [NSMutableData data];
        if (!info.st_size) [data appendBytes:&header length:sizeof header];
        [data appendData:records];
        // The disk is full: what went in of it is taken back.
        if (write(handle, data.bytes, data.length) != (ssize_t)data.length) ftruncate(handle, info.st_size);
    }
    close(handle);
    [[NSURL fileURLWithPath:file.path] setResourceValue:NSDate.date forKey:NSURLContentAccessDateKey error:nil];
    makeRoom();
    changed();
}

#pragma mark - a song

@interface SGSingSong ()
@property (nonatomic, readonly) unsigned deletes;   // sg_deletes as the song was asked for
@property (nonatomic, readonly) NSURL *file;
@property (nonatomic, readonly) BOOL full;          // in as many pieces as it may be
@end

@implementation SGSingSong {
    FileHeader _header;
    os_unfair_lock _lock;                    // the stretches and what waits to be written; the worker reads its own without
    Segment _segments[2 * kMostSegments];    // the file's own, then from kMostSegments on those of the fuller model's
    int _own, _fuller;                       // how many of each
    NSData *_data, *_fullerData;             // the files as they were opened, mapped
    NSMutableArray<NSData *> *_packed;       // each record's packed frames
    NSMutableArray<NSNumber *> *_places;     // each record's first frame, whether it is the fuller model's, and count: first << 9 | fuller << 8 | count - 1
    NSMutableData *_waiting;
    int _waitingRecords, _framesKept[2];     // the file's own, and the fuller model's
    BOOL _deleted;
    uint8_t *_decoded[kDecoded];
    int _decodedRecord[kDecoded], _nextDecoded;
}

- (instancetype)initWithFile:(NSURL *)file header:(FileHeader)header model:(NSString *)model deletes:(unsigned)deletes {
    if (!(self = [super init])) return nil;
    _file = file;
    _header = header;
    _deletes = deletes;
    _model = [model copy];
    _stems = header.stems;
    _lock = OS_UNFAIR_LOCK_INIT;
    _packed = [NSMutableArray array];
    _places = [NSMutableArray array];
    _waiting = [NSMutableData data];
    for (int i = 0; i < kDecoded; i++) _decodedRecord[i] = -1;
    return self;
}

- (void)dealloc {
    [self flush];
    for (int s = 0; s < self.segmentCount; s++) {
        free(_segments[s].record);
        free(_segments[s].prints);
    }
    for (int i = 0; i < kDecoded; i++) free(_decoded[i]);
}

- (size_t)frameBytes {
    return (size_t)_stems * kSGSingMaskBands * 2;
}

- (int)segmentCount { return _fuller ? kMostSegments + _fuller : _own; }
- (BOOL)takes:(int)segment { return segment < kMostSegments; }

// Room for `frames` frames in a stretch. NO without the memory for it.
static BOOL grow(Segment *segment, int frames) {
    if (frames <= segment->frames) return YES;
    int32_t *record = realloc(segment->record, frames * sizeof(int32_t));
    if (record) segment->record = record;
    uint8_t *prints = realloc(segment->prints, (size_t)frames * kSGSingPrintBytes);
    if (prints) segment->prints = prints;
    if (!record || !prints) return NO;
    memset(record + segment->frames, 0xff, (frames - segment->frames) * sizeof(int32_t));
    memset(prints + (size_t)segment->frames * kSGSingPrintBytes, kSGSingNoPrint, (size_t)(frames - segment->frames) * kSGSingPrintBytes);
    segment->frames = frames;
    return YES;
}

// A record's frames into its stretch, those already there left as they are. Under the lock.
- (void)take:(RecordHeader)header fuller:(BOOL)fuller prints:(const uint8_t *)prints packed:(NSData *)packed {
    Segment *segment = &_segments[header.segment + (fuller ? kMostSegments : 0)];
    if (!grow(segment, header.first + header.count)) return;
    int32_t record = (int32_t)_packed.count;
    [_packed addObject:packed];
    [_places addObject:@((int64_t)header.first << 9 | (int64_t)fuller << 8 | (header.count - 1))];
    for (int i = 0; i < header.count; i++) {
        int frame = header.first + i;
        if (segment->record[frame] >= 0) continue;
        segment->record[frame] = record;
        memcpy(segment->prints + (size_t)frame * kSGSingPrintBytes, prints + (size_t)i * kSGSingPrintBytes, kSGSingPrintBytes);
        _framesKept[fuller]++;
    }
}

// Reads the file, on the queue and before anyone else has the song. Whatever does not check out ends it: that much is cut
// off, and a file of another key, version or layout is deleted. The `fuller` model's is left as it is.
- (void)read:(NSURL *)file header:(FileHeader)expected fuller:(BOOL)fuller {
    NSData *data = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nil];
    if (!data) return;
    if (data.length < sizeof expected || data.length > kMostFileBytes || memcmp(data.bytes, &expected, sizeof expected)) {
        if (fuller) return;
        SGLog(@"sing: a saved result does not read, so it is deleted");
        [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        return;
    }
    if (fuller) _fullerData = data;
    else _data = data;
    int *segments = fuller ? &_fuller : &_own;
    const uint8_t *bytes = data.bytes;
    size_t at = sizeof expected;
    while (data.length - at >= sizeof(RecordHeader)) {
        RecordHeader header;
        memcpy(&header, bytes + at, sizeof header);
        size_t left = data.length - at - sizeof header, prints = (size_t)header.count * kSGSingPrintBytes;
        if (header.magic != kRecordMagic || !header.count || header.count > kSGSingMostRecordFrames || header.segment >= kMostSegments
            || header.first < 0 || header.first > kMostFrames - header.count || !isfinite(header.start) || fabsf(header.start) > 1e5f
            || prints > left || header.length > left - prints) break;
        const uint8_t *body = bytes + at + sizeof header;
        if (checksum(header, body, prints + header.length) != header.crc) break;
        // A file started again after iOS cleared the folder has stretches without a frame.
        if (header.segment >= *segments) *segments = header.segment + 1;
        Segment *segment = &_segments[header.segment + (fuller ? kMostSegments : 0)];
        if (!segment->frames) segment->start = header.start;
        // The bytes stay the mapped file's, which the song holds.
        [self take:header fuller:fuller prints:body packed:[NSData dataWithBytesNoCopy:(void *)(body + prints) length:header.length freeWhenDone:NO]];
        at += sizeof header + prints + header.length;
    }
    if (at < data.length && !fuller) {
        SGLog(@"sing: %lu bytes at the end of a saved result are damaged and cut off", (unsigned long)(data.length - at));
        truncate(file.fileSystemRepresentation, (off_t)at);
    }
    [file setResourceValue:NSDate.date forKey:NSURLContentAccessDateKey error:nil];
}

- (double)savedSeconds {
    os_unfair_lock_lock(&_lock);
    double seconds = MAX(_framesKept[0], _framesKept[1]) / kFramesPerSecond;
    os_unfair_lock_unlock(&_lock);
    return seconds;
}

- (double)gapAfter:(double)seconds {
    os_unfair_lock_lock(&_lock);
    int slack = (int)(kSlack * kFramesPerSecond);
    for (BOOL moved = YES; moved;) {
        moved = NO;
        for (int s = 0; s < self.segmentCount; s++) {
            Segment *segment = &_segments[s];
            double place = (seconds - segment->start) * kFramesPerSecond;
            if (place < -slack || place >= segment->frames) continue;
            // Each run of frames that starts by then, two readings of the position apart at most, carries on to its end.
            int from = (int)place, frame = MAX(0, from - slack);
            while (frame < segment->frames) {
                while (frame < segment->frames && segment->record[frame] < 0) frame++;
                if (frame >= segment->frames || frame > from + slack) break;
                while (frame < segment->frames && segment->record[frame] >= 0) frame++;
                double end = segment->start + frame / kFramesPerSecond;
                if (end > seconds + 0.05) seconds = end, from = frame, moved = YES;
            }
        }
    }
    os_unfair_lock_unlock(&_lock);
    return seconds;
}

- (double)startOf:(int)segment { return _segments[segment].start; }
- (int)framesOf:(int)segment { return _segments[segment].frames; }
- (const uint8_t *)printsOf:(int)segment { return _segments[segment].prints; }

- (BOOL)has:(int)frame of:(int)segment {
    return frame >= 0 && frame < _segments[segment].frames && _segments[segment].record[frame] >= 0;
}

- (const uint8_t *)masksOf:(int)segment frame:(int)frame {
    if (![self has:frame of:segment]) return NULL;
    int record = _segments[segment].record[frame];
    int64_t place = _places[record].longLongValue;
    int first = (int)(place >> 9), count = (int)(place & 0xff) + 1;
    // The vocals are the first of a frame's parts, so a fuller frame's bytes begin with them.
    size_t frameBytes = place & 0x100 ? (size_t)kSGSingMostStems * kSGSingMaskBands * 2 : self.frameBytes;
    int slot = 0;
    while (slot < kDecoded && _decodedRecord[slot] != record) slot++;
    if (slot == kDecoded) {
        slot = _nextDecoded++ % kDecoded;
        _decodedRecord[slot] = -1;
        if (!_decoded[slot] && !(_decoded[slot] = malloc(kSGSingMostRecordFrames * (_fuller ? (size_t)kSGSingMostStems * kSGSingMaskBands * 2 : self.frameBytes)))) return NULL;
        uLongf length = count * frameBytes;
        NSData *packed = _packed[record];
        if (uncompress(_decoded[slot], &length, packed.bytes, packed.length) != Z_OK || length != count * frameBytes) return NULL;
        _decodedRecord[slot] = record;
    }
    return _decoded[slot] + (frame - first) * frameBytes;
}

- (int)addSegmentAt:(double)seconds {
    if (_own == kMostSegments) return -1;
    os_unfair_lock_lock(&_lock);
    _segments[_own].start = seconds;
    int segment = _own++;
    os_unfair_lock_unlock(&_lock);
    return segment;
}

- (void)addFrames:(int)count from:(int)first to:(int)segment prints:(const uint8_t *)prints masks:(const uint8_t *)masks {
    if (count <= 0 || count > kSGSingMostRecordFrames || first < 0 || first > kMostFrames - count) return;
    uLong plain = count * self.frameBytes;
    uLongf length = compressBound(plain);
    NSMutableData *packed = [NSMutableData dataWithLength:length];
    if (compress2(packed.mutableBytes, &length, masks, plain, kPacking) != Z_OK) return;
    packed.length = length;
    RecordHeader header = {kRecordMagic, (uint16_t)segment, (uint16_t)count, first, (float)_segments[segment].start, (uint32_t)length, 0};
    NSMutableData *body = [NSMutableData dataWithBytes:prints length:(size_t)count * kSGSingPrintBytes];
    [body appendData:packed];
    header.crc = checksum(header, body.bytes, body.length);
    os_unfair_lock_lock(&_lock);
    [self take:header fuller:NO prints:prints packed:packed];
    if (!_deleted) {
        [_waiting appendBytes:&header length:sizeof header];
        [_waiting appendData:body];
        _waitingRecords++;
    }
    BOOL full = _waitingRecords >= kWriteRecords;
    os_unfair_lock_unlock(&_lock);
    if (full) [self flush];
}

- (BOOL)full { return _own == kMostSegments; }

- (void)deleted {
    os_unfair_lock_lock(&_lock);
    _deleted = YES;
    _waiting = [NSMutableData data];
    _waitingRecords = 0;
    os_unfair_lock_unlock(&_lock);
}

- (void)flush {
    os_unfair_lock_lock(&_lock);
    NSData *records = _waitingRecords ? _waiting : nil;
    if (records) _waiting = [NSMutableData data];
    _waitingRecords = 0;
    os_unfair_lock_unlock(&_lock);
    if (!records) return;
    NSURL *file = _file;
    FileHeader header = _header;
    unsigned deletes = _deletes;
    dispatch_async(queue(), ^{ if (atomic_load(&sg_deletes) == deletes) append(file, header, records); });
}

@end

#pragma mark - the songs

static FileHeader headerOf(NSString *track, NSString *model, int stems) {
    FileHeader header = {{'S', 'G', 'S', 'C'}, kVersion, (uint16_t)stems, kSGSingMaskBands, kSGSingMaskHop, {0}};
    NSData *text = [[NSString stringWithFormat:@"%@|%@", model, track] dataUsingEncoding:NSUTF8StringEncoding];
    CC_SHA256(text.bytes, (CC_LONG)text.length, header.key);
    return header;
}

static NSString *nameOf(FileHeader header) {
    NSMutableString *name = [NSMutableString string];
    for (int i = 0; i < 16; i++) [name appendFormat:@"%02x", header.key[i]];
    return [name stringByAppendingString:@".sing"];
}

void SGSingCacheOpen(NSString *track, NSString *model, int stems, NSString *fuller, void (^done)(SGSingSong *)) {
    FileHeader header = headerOf(track, model, stems), fullerHeader = headerOf(track, fuller, kSGSingMostStems);
    NSString *name = nameOf(header), *fullerName = fuller ? nameOf(fullerHeader) : nil;
    unsigned deletes = atomic_load(&sg_deletes);
    // The user waits for the vocals to go.
    dispatch_async(queue(), dispatch_block_create_with_qos_class(DISPATCH_BLOCK_ENFORCE_QOS_CLASS, QOS_CLASS_USER_INITIATED, 0, ^{
        os_unfair_lock_lock(&sg_openLock);
        SGSingSong *song = [sg_open objectForKey:name];
        os_unfair_lock_unlock(&sg_openLock);
        // One whose reading was under way as all of it was deleted writes nothing any more.
        if (!song || song.stems != stems || song.deletes != deletes) {
            song = [[SGSingSong alloc] initWithFile:[folder() URLByAppendingPathComponent:name] header:header model:model deletes:deletes];
            [song read:song.file header:header fuller:NO];
            // In as many pieces as it may be: it starts over, or its gaps would be the model's for good.
            if (song.full) {
                [NSFileManager.defaultManager removeItemAtURL:[folder() URLByAppendingPathComponent:name] error:nil];
                song = [[SGSingSong alloc] initWithFile:[folder() URLByAppendingPathComponent:name] header:header model:model deletes:deletes];
            }
            if (fullerName) [song read:[folder() URLByAppendingPathComponent:fullerName] header:fullerHeader fuller:YES];
            os_unfair_lock_lock(&sg_openLock);
            if (!sg_open) sg_open = [NSMapTable strongToWeakObjectsMapTable];
            [sg_open setObject:song forKey:name];
            os_unfair_lock_unlock(&sg_openLock);
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(song); });
    }));
}

void SGSingCacheReopen(SGSingSong *song) {
    NSString *name = song.file.lastPathComponent;
    [song flush];
    os_unfair_lock_lock(&sg_openLock);
    if (song && [sg_open objectForKey:name] == song) [sg_open removeObjectForKey:name];
    os_unfair_lock_unlock(&sg_openLock);
}

void SGSingCacheDelete(void) {
    NSURL *url = folder();
    atomic_fetch_add(&sg_deletes, 1);
    os_unfair_lock_lock(&sg_openLock);
    NSArray<SGSingSong *> *open = sg_open.objectEnumerator.allObjects;
    [sg_open removeAllObjects];
    os_unfair_lock_unlock(&sg_openLock);
    [open makeObjectsPerformSelector:@selector(deleted)];
    dispatch_async(queue(), ^{
        [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        changed();
    });
}

NSString *SGSingCacheSummary(void) {
    if (sg_summary) return sg_summary;
    NSArray<NSURL *> *all = files();
    if (!all.count) return sg_summary = @"None";
    long long bytes = 0;
    for (NSURL *file in all) bytes += sizeOf(file);
    return sg_summary = [NSString stringWithFormat:@"%lu · %@", (unsigned long)all.count,
            [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile]];
}

void SGSingCacheUse(NSURL *url, long long limit) {
    dispatch_sync(queue(), ^{
        sg_folder = url;
        sg_limit = limit;
    });
}

void SGSingCacheWait(void) {
    dispatch_sync(queue(), ^{});
}
