// Song match (SGDJMatch.m) against a small file made here: 40,000 songs, of which two groups are far apart.
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#import <zlib.h>
#import "Shared/VitrineDJ/SGDJMatch.h"
#import "Shared/VitrineDJ/SGDJSets.h"
#import "match.h"

#define CHECK(ok, ...) do { BOOL yes = (ok); printf(yes ? "ok    " : "FAIL  "); printf(__VA_ARGS__); printf("\n"); if (!yes) failed++; } while (0)
enum { kSongs = 40000, kNumbers = 64 };

static NSString *song(NSUInteger i) { return [NSString stringWithFormat:@"spotify:track:%022lu", (unsigned long)i]; }

static uint32_t hash(NSUInteger i) {
    NSData *identifier = [[song(i) substringFromIndex:14] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(identifier.bytes, (CC_LONG)identifier.length, digest);
    uint32_t value;
    memcpy(&value, digest, sizeof value);
    return value;
}

static void addColumn(NSMutableData *file, NSData *raw) {
    NSMutableData *small = [NSMutableData dataWithLength:raw.length * 2 + 100];
    z_stream stream = {0};
    deflateInit2(&stream, 9, Z_DEFLATED, -15, 9, Z_HUFFMAN_ONLY);
    stream.next_in = (Bytef *)raw.bytes;
    stream.avail_in = (uInt)raw.length;
    stream.next_out = small.mutableBytes;
    stream.avail_out = (uInt)small.length;
    deflate(&stream, Z_FINISH);
    small.length = stream.total_out;
    deflateEnd(&stream);
    NSData *best = small.length < raw.length ? small : raw;
    uint32_t length = (uint32_t)best.length;
    [file appendBytes:&length length:sizeof length];
    [file appendData:best];
}

// Song i points along number i % 2, and the more so the smaller i is.
static NSData *made(void) {
    NSMutableArray<NSNumber *> *order = [NSMutableArray array];
    for (NSUInteger i = 0; i < kSongs; i++) [order addObject:@((uint64_t)hash(i) << 32 | i)];
    [order sortUsingSelector:@selector(compare:)];
    NSMutableData *file = [NSMutableData dataWithBytes:"VSM1" length:4];
    uint32_t counts[] = {kSongs, kNumbers};
    float step = 0.045f, middle[kNumbers] = {0};
    [file appendBytes:counts length:sizeof counts];
    [file appendBytes:&step length:sizeof step];
    [file appendBytes:middle length:sizeof middle];
    for (int shift = 0; shift < 32; shift += 8) {
        NSMutableData *raw = [NSMutableData dataWithLength:kSongs];
        uint32_t before = 0;
        for (NSUInteger row = 0; row < kSongs; row++) {
            uint32_t value = order[row].unsignedLongLongValue >> 32;
            ((uint8_t *)raw.mutableBytes)[row] = (value - before) >> shift;
            before = value;
        }
        addColumn(file, raw);
    }
    for (int k = 0; k < kNumbers; k++) {
        NSMutableData *raw = [NSMutableData dataWithLength:kSongs];
        for (NSUInteger row = 0; row < kSongs; row++) {
            NSUInteger i = (uint32_t)order[row].unsignedLongLongValue;
            ((int8_t *)raw.mutableBytes)[row] = k == (int)(i % 2) ? 20 : k == 2 ? (int8_t)(i % 100) : 0;
        }
        addColumn(file, raw);
    }
    return file;
}

int DJMatchChecks(void) {
    int failed = 0;
    NSData *file = made();
    NSMutableArray *asked = [NSMutableArray array];
    for (NSUInteger i = 0; i < 12; i++) [asked addObject:song(20000 + (11 - i) * 2)];   // one group, those with the least of number 2 last
    [asked insertObject:song(39901) atIndex:0];                                            // one of the other
    NSArray *near = SGDJNearest(file, asked);
    CHECK(near.count == 13 && [[NSSet setWithArray:near] isEqual:[NSSet setWithArray:asked]] && [near.lastObject isEqualToString:song(39901)], "the song that does not go with the others comes last");
    NSArray *with = SGDJNearest(file, [asked arrayByAddingObject:@"spotify:track:notInTheFile0000000000"]);
    NSUInteger at = [with indexOfObject:@"spotify:track:notInTheFile0000000000"];
    CHECK(with.count == 14 && at >= 5 && at <= 8, "one the file does not know goes in the middle: %lu of 14", (unsigned long)at + 1);
    NSMutableArray *few = [[asked subarrayWithRange:NSMakeRange(1, 7)] mutableCopy];
    for (int i = 0; i < 20; i++) [few addObject:[NSString stringWithFormat:@"spotify:track:unknown%d", i]];
    CHECK(!SGDJNearest(file, few), "with seven known songs it has no say");
    NSUInteger read = 0;
    for (NSUInteger length = 0; length < file.length; length += 997) if (SGDJNearest([file subdataWithRange:NSMakeRange(0, length)], asked)) read++;
    NSMutableData *other = [file mutableCopy];
    ((uint8_t *)other.mutableBytes)[0] = 'X';
    CHECK(!read && !SGDJNearest(other, asked) && !SGDJNearest(nil, asked), "a file cut short, another file and none are not read");
    NSUInteger wild = 0;
    srandom(1);
    for (int run = 0; run < 400; run++) {   // under the address sanitizer this is the check that no bad file is read past its end
        NSMutableData *bad = [file mutableCopy];
        for (int i = 0; i < 20; i++) ((uint8_t *)bad.mutableBytes)[random() % bad.length] = (uint8_t)random();
        NSArray *answer = SGDJNearest(bad, asked);
        if (answer && ![[NSSet setWithArray:answer] isEqual:[NSSet setWithArray:asked]]) wild++;
    }
    CHECK(!wild, "a damaged file gives the same songs in some order, or nothing");

    SGDJSource *radio = [SGDJSource source:@"radio" kind:SGDJKindRadio];
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSUInteger i = 0; i < 48; i++) [tracks addObject:song(i)];
    radio.tracks = tracks;
    NSUInteger (^farthest)(void) = ^{
        NSUInteger most = 0;
        for (int run = 0; run < 200; run++) for (NSString *one in SGDJPickSongs(radio, NSSet.set, 5, ^{ return random() / 2147483648.0; })) most = MAX(most, [tracks indexOfObject:one]);
        return most;
    };
    NSUInteger all = farthest();
    radio.matched = YES;
    CHECK(all > 40 && farthest() == 15, "a radio that was matched plays from its nearest third");
    return failed;
}
