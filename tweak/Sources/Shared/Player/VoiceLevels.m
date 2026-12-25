#import <Accelerate/Accelerate.h>
#import "Shared/AdBlock/Protobuf.h"
#import "VoiceLevels.h"

NSData *SGVoiceLevels(NSData *samples, double rate) {
    NSUInteger count = samples.length / sizeof(float), values = rate > 0 ? (NSUInteger)ceil(count / (rate * kSGVoiceLevelLength)) : 0;
    NSMutableData *levels = [NSMutableData dataWithLength:values];
    for (NSUInteger i = 0; i < values; i++) {
        NSUInteger from = (NSUInteger)(i * rate * kSGVoiceLevelLength), to = MIN(count, (NSUInteger)((i + 1) * rate * kSGVoiceLevelLength));
        float level = 0;
        if (to > from) vDSP_rmsqv((const float *)samples.bytes + from, 1, &level, to - from);
        ((uint8_t *)levels.mutableBytes)[i] = (uint8_t)lrintf(fminf(level, 1) * 255);
    }
    return levels;
}

NSData *SGVoiceLoudnessResponse(NSData *levels, NSString *playbackId) {
    NSMutableData *packed = [NSMutableData data];
    for (NSUInteger i = 0; i < levels.length; i++) {
        uint8_t level = ((const uint8_t *)levels.bytes)[i], varint[] = {level, 1};   // from 128 on a varint takes two bytes
        [packed appendBytes:varint length:level < 0x80 ? 1 : 2];
    }
    return SGPBSerialize(@[SGPBBytes(1, packed), SGPBString(2, playbackId)]);
}
