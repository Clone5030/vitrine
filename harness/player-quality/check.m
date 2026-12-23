// Host check for the redesigned player's streaming quality names (Redesigned/Player/PlayerQuality.h): only the levels
// whose meaning is known are named.
#import "Redesigned/Player/PlayerQuality.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

int main(void) {
    @autoreleasepool {
        CHECK([SGRQualityName(@"low") isEqual:@"Low"]);
        CHECK([SGRQualityName(@"normal") isEqual:@"Normal"]);
        CHECK([SGRQualityName(@"high") isEqual:@"High"]);
        CHECK([SGRQualityName(@"very_high") isEqual:@"Very High"]);
        CHECK([SGRQualityName(@"hifi") isEqual:@"Lossless"]);
        CHECK([SGRQualityName(@"hifi_24") isEqual:@"Lossless"]);
        for (NSString *unproved in @[@"unknown_bitrate_level", @"petrel", @"", @"hifi_32"]) CHECK(!SGRQualityName(unproved));
        CHECK(!SGRQualityName(nil));
    }
    printf("player quality: ok\n");
    return 0;
}
