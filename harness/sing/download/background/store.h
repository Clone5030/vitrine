// The store both checks download into: a model of two files, one of one, and the choice of both, as server.py serves them.
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#import "Shared/ModelDownload/SGModelStore.h"

// The bytes server.py sends for a file: its name over and over.
static const char *hashOf(NSString *path, long long size) {
    NSData *name = [[path stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *body = [NSMutableData dataWithCapacity:(NSUInteger)size + name.length];
    while ((long long)body.length < size) [body appendData:name];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(body.bytes, (CC_LONG)size, digest);
    char *hex = malloc(2 * CC_SHA256_DIGEST_LENGTH + 1);
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(hex + 2 * i, 3, "%02x", digest[i]);
    return hex;
}

static NSString *sg_repo;
static SGModelStore *store(void) {
    static SGModelStore *store;
    if (store) return store;
    static SGModelFile one[2], two[1];
    one[0] = (SGModelFile){@"small", 2000, hashOf(@"one/small", 2000)};
    one[1] = (SGModelFile){@"weights/big", 24000000, hashOf(@"one/weights/big", 24000000)};
    two[0] = (SGModelFile){@"big", 6000000, hashOf(@"two/big", 6000000)};
    static const int both[] = {0, 1};
    static SGModelFiles models[3];
    models[0] = (SGModelFiles){.folder = @"one", .staging = @"download-one", .pausedKey = @"harness.one.paused", .files = one, .count = 2};
    models[1] = (SGModelFiles){.folder = @"two", .staging = @"download-two", .pausedKey = @"harness.two.paused", .files = two, .count = 1};
    models[2] = (SGModelFiles){.folder = @"both", .partCount = 2, .parts = both};
    store = [[SGModelStore alloc] initWithModels:models count:3 repo:sg_repo folder:@"Background" key:@"harness.model"];
    store.notification = @"harness";
    store.tag = @"harness";
    store.owner = @"the harness";
    store.noun = @"the file";
    return store;
}

static BOOL exists(NSString *name) {
    return [NSFileManager.defaultManager fileExistsAtPath:[store().folder URLByAppendingPathComponent:name].path];
}
