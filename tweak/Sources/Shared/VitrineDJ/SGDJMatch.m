#import "SGDJMatch.h"
#import <CommonCrypto/CommonDigest.h>
#import <math.h>
#import <stdatomic.h>
#import <zlib.h>

enum { kNumbers = 64, kGaps = 4, kColumns = kGaps + kNumbers, kChunk = 1 << 14 };

typedef struct {
    char magic[4];
    uint32_t songs, numbers;
    float step, middle[kNumbers];
} Header;

typedef struct { const uint8_t *bytes; uint32_t length; } Column;

// A column unpacked a chunk at a time.
typedef struct {
    Column column;
    uint32_t songs, done, have, at;
    BOOL packed;
    z_stream stream;
    uint8_t chunk[kChunk];
} Reader;

static BOOL startReading(Reader *reader, Column column, uint32_t songs) {
    memset(reader, 0, offsetof(Reader, chunk));
    reader->column = column;
    reader->songs = songs;
    reader->packed = column.length != songs;
    if (!reader->packed) return YES;
    reader->stream.next_in = (Bytef *)column.bytes;
    reader->stream.avail_in = column.length;
    return inflateInit2(&reader->stream, -15) == Z_OK;
}

static void stopReading(Reader *reader) {
    if (reader->packed) inflateEnd(&reader->stream);
}

// The next chunk; NO when the column is shorter than it says.
static BOOL more(Reader *reader) {
    uint32_t want = MIN((uint32_t)kChunk, reader->songs - reader->done);
    if (!want) return NO;
    if (reader->packed) {
        reader->stream.next_out = reader->chunk;
        reader->stream.avail_out = want;
        int status = inflate(&reader->stream, Z_SYNC_FLUSH);
        if ((status != Z_OK && status != Z_STREAM_END) || reader->stream.avail_out) return NO;
    } else {
        memcpy(reader->chunk, reader->column.bytes + reader->done, want);
    }
    reader->done += want;
    reader->have = want;
    reader->at = 0;
    return YES;
}

static BOOL readHeader(NSData *file, Header *header, Column columns[kColumns]) {
    if (file.length < sizeof *header) return NO;
    memcpy(header, file.bytes, sizeof *header);
    if (memcmp(header->magic, "VSM1", 4) || header->numbers != kNumbers || !header->songs) return NO;
    size_t at = sizeof *header;
    for (int i = 0; i < kColumns; i++) {
        uint32_t length;
        if (file.length - at < sizeof length) return NO;
        memcpy(&length, (const uint8_t *)file.bytes + at, sizeof length);
        at += sizeof length;
        if (length > header->songs || file.length - at < length) return NO;
        columns[i] = (Column){(const uint8_t *)file.bytes + at, length};
        at += length;
    }
    return YES;
}

static uint32_t hashOf(NSString *song) {
    NSData *identifier = [[song componentsSeparatedByString:@":"].lastObject dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(identifier.bytes, (CC_LONG)identifier.length, digest);
    return digest[0] | digest[1] << 8 | digest[2] << 16 | (uint32_t)digest[3] << 24;
}

typedef struct { uint32_t hash, song, row; } Place;

static int byHash(const void *a, const void *b) {
    uint32_t x = ((const Place *)a)->hash, y = ((const Place *)b)->hash;
    return x < y ? -1 : x > y;
}

// The rows of the `count` places, sorted by hash: those found are moved to the front, still in the order of their rows.
static NSUInteger findRows(const Column gaps[kGaps], uint32_t songs, Place *places, NSUInteger count) {
    Reader *readers = calloc(kGaps, sizeof *readers);
    int started = 0;
    while (started < kGaps && startReading(&readers[started], gaps[started], songs)) started++;
    NSUInteger found = 0, next = 0;
    uint32_t hash = 0;
    for (uint32_t row = 0; started == kGaps && row < songs && next < count; row++) {
        uint32_t gap = 0;
        BOOL good = YES;
        for (int k = 0; k < kGaps && good; k++) {
            Reader *reader = &readers[k];
            if (reader->at == reader->have) good = more(reader);
            if (good) gap |= (uint32_t)reader->chunk[reader->at++] << 8 * k;
        }
        if (!good) { found = 0; break; }
        hash += gap;
        while (next < count && places[next].hash < hash) next++;
        for (; next < count && places[next].hash == hash; next++) {
            places[found] = places[next];
            places[found++].row = row;
        }
    }
    for (int k = 0; k < started; k++) stopReading(&readers[k]);
    free(readers);
    return found;
}

// Number `k` of each place's song, in steps.
static BOOL readNumbers(Column column, uint32_t songs, const Place *places, NSUInteger count, int k, float *vectors) {
    Reader *reader = malloc(sizeof *reader);
    BOOL good = startReading(reader, column, songs);
    for (NSUInteger i = 0; good && i < count; i++) {
        while (good && reader->done <= places[i].row) good = more(reader);
        if (good) vectors[i * kNumbers + k] = (int8_t)reader->chunk[places[i].row - (reader->done - reader->have)];
    }
    stopReading(reader);
    free(reader);
    return good;
}

static float dot(const float *a, const float *b) {
    float sum = 0;
    for (int k = 0; k < kNumbers; k++) sum += a[k] * b[k];
    return sum;
}

static void toUnit(float *vector) {
    float length = sqrtf(dot(vector, vector));
    for (int k = 0; length > 0 && k < kNumbers; k++) vector[k] /= length;
}

// How near each song is to the middle of those at least `least` near before; all of them for a nil `least`.
static void nearness(const float *vectors, NSUInteger count, const float *least, float *near) {
    float middle[kNumbers] = {0};
    for (NSUInteger i = 0; i < count; i++) {
        if (least && near[i] < *least) continue;
        for (int k = 0; k < kNumbers; k++) middle[k] += vectors[i * kNumbers + k];
    }
    toUnit(middle);
    for (NSUInteger i = 0; i < count; i++) near[i] = dot(&vectors[i * kNumbers], middle);
}

static int byNearness(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return x < y ? -1 : x > y;
}

NSArray<NSString *> *SGDJNearest(NSData *file, NSArray<NSString *> *songs) {
    Header header;
    Column columns[kColumns];
    if (songs.count < SGDJMatchMinimum || !readHeader(file, &header, columns)) return nil;
    NSMutableData *placeData = [NSMutableData dataWithLength:songs.count * sizeof(Place)];
    Place *places = placeData.mutableBytes;
    [songs enumerateObjectsUsingBlock:^(NSString *song, NSUInteger i, BOOL *stop) { places[i] = (Place){hashOf(song), (uint32_t)i, 0}; }];
    qsort(places, songs.count, sizeof *places, byHash);
    NSUInteger known = findRows(columns, header.songs, places, songs.count);
    if (known < SGDJMatchMinimum) return nil;

    NSMutableData *vectorData = [NSMutableData dataWithLength:known * kNumbers * sizeof(float)];
    float *vectors = vectorData.mutableBytes;
    __block atomic_int failed = 0;
    const Column *numbers = columns + kGaps;
    dispatch_apply(kNumbers, DISPATCH_APPLY_AUTO, ^(size_t k) {
        if (!readNumbers(numbers[k], header.songs, places, known, (int)k, vectors)) failed++;
    });
    if (failed) return nil;
    for (NSUInteger i = 0; i < known; i++) {
        for (int k = 0; k < kNumbers; k++) vectors[i * kNumbers + k] = vectors[i * kNumbers + k] * header.step + header.middle[k];
        toUnit(&vectors[i * kNumbers]);
    }

    NSMutableData *nearData = [NSMutableData dataWithLength:known * sizeof(float)];
    float *near = nearData.mutableBytes;
    nearness(vectors, known, NULL, near);
    NSMutableData *sortedData = [nearData mutableCopy];
    float *sorted = sortedData.mutableBytes;
    qsort(sorted, known, sizeof *sorted, byNearness);
    float quarter = sorted[(known + 2) / 4];
    nearness(vectors, known, &quarter, near);
    memcpy(sorted, near, known * sizeof *near);
    qsort(sorted, known, sizeof *sorted, byNearness);

    NSMutableArray<NSNumber *> *score = [NSMutableArray array];
    for (NSUInteger i = 0; i < songs.count; i++) [score addObject:@(sorted[known / 2])];
    for (NSUInteger i = 0; i < known; i++) score[places[i].song] = @(near[i]);
    NSMutableArray<NSNumber *> *order = [NSMutableArray array];
    for (NSUInteger i = 0; i < songs.count; i++) [order addObject:@(i)];
    [order sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        return [score[b.unsignedIntegerValue] compare:score[a.unsignedIntegerValue]];
    }];
    NSMutableArray<NSString *> *nearest = [NSMutableArray array];
    for (NSNumber *i in order) [nearest addObject:songs[i.unsignedIntegerValue]];
    return nearest;
}
