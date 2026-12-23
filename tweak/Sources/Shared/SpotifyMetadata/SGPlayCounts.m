#import "SGPlayCounts.h"
#import "SGExtendedMetadata.h"

static const uint32_t kReputationPlays = 3;

NSDictionary<NSString *, NSNumber *> *SGPlayCountsIn(NSData *reply) {
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    SGMetadataEach(reply, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *message) {
        uint64_t plays = kind == SGMetadataReputation ? SGPBFirst(message, kReputationPlays).varint : 0;
        if (plays) counts[uri] = @(plays);
    });
    return counts;
}
