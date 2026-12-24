// The segments of an earlier play, read from disk: saved [server] [what build-saved.sh has the mock do].
#import <UIKit/UIKit.h>
#import "Shared/SponsorBlock/SGSponsorBlockAPI.h"

#define CHECK(condition) do { if (!(condition)) { printf("FAIL %s, line %d: %s\n", argv[2], __LINE__, #condition); return 1; } } while (0)

static NSString *server;
NSString *SGString(NSString *key) { return [key isEqualToString:SGKeySponsorBlockServerURL] ? server : nil; }
void SGPrefsChanged(void) {}
void SGPrefsWriteUnmemoized(void (^write)(void)) { write(); }

static NSArray<NSString *> *const kCategories(void) { return @[@"sponsor", @"selfpromo"]; }

static void pump(BOOL *done) {
    while (!*done) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}

static NSArray<SGSponsorBlockSegment *> *savedOf(NSString *episode, NSArray<NSString *> *categories) {
    __block BOOL done = NO;
    __block NSArray *got = nil;
    [SGSponsorBlockAPI savedSegmentsForEpisode:episode categories:categories completion:^(NSArray<SGSponsorBlockSegment *> *segments) { got = segments; done = YES; }];
    pump(&done);
    return got;
}

static NSError *problem;
static NSArray<SGSponsorBlockSegment *> *fetched(NSArray<NSString *> *actions) {
    __block BOOL done = NO;
    __block NSArray *got = nil;
    [SGSponsorBlockAPI fetchSegmentsForEpisode:@"ep" categories:kCategories() actionTypes:actions completion:^(NSArray<SGSponsorBlockSegment *> *segments, NSError *error) {
        got = segments;
        problem = error;
        done = YES;
    }];
    pump(&done);
    return got;
}

static NSArray<NSURL *> *files(void) {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [NSFileManager.defaultManager contentsOfDirectoryAtURL:[caches URLByAppendingPathComponent:@"Vitrine/Catalog"] includingPropertiesForKeys:nil options:0 error:nil];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3 || ![@(argv[1]) hasPrefix:@"http://127.0.0.1:"]) return 2;
        server = @(argv[1]);
        NSString *what = @(argv[2]);
        if ([what isEqualToString:@"online"]) {
            // The editor's answer has more kinds in it and is not the skipper's.
            NSUInteger before = savedOf(@"ep", kCategories()).count;
            CHECK(fetched(@[@"skip", @"mute", @"full"]).count == 4 && savedOf(@"ep", kCategories()).count == before);
            NSArray<SGSponsorBlockSegment *> *segments = fetched(nil);
            CHECK(segments.count == 2 && !problem);
            CHECK([savedOf(@"ep", kCategories()) isEqualToArray:segments]);
            // Of this episode, for these categories, from this server.
            CHECK(!savedOf(@"other", kCategories()).count && !savedOf(@"ep", @[@"sponsor"]).count);
            server = @"http://127.0.0.1:1";
            CHECK(!savedOf(@"ep", kCategories()).count);
        } else if ([what isEqualToString:@"offline"]) {
            CHECK(!fetched(nil).count && problem);
            NSArray<SGSponsorBlockSegment *> *segments = savedOf(@"ep", kCategories());
            CHECK(segments.count == 2 && segments[0].start == 60 && segments[0].end == 90 && [segments[0].category isEqualToString:@"sponsor"]
                  && [segments[0].actionType isEqualToString:@"skip"] && [segments[0].uuid isEqualToString:@"mock-sponsor-skip"]);
        } else if ([what isEqualToString:@"old"]) {
            CHECK(files().count == 1);
            [files()[0] setResourceValue:[NSDate dateWithTimeIntervalSinceNow:-31 * 24 * 3600.0] forKey:NSURLContentModificationDateKey error:nil];
            CHECK(!savedOf(@"ep", kCategories()).count && !files().count);
        } else if ([what isEqualToString:@"damaged"]) {
            NSURL *file = files()[0];
            NSMutableDictionary *plist = [NSMutableDictionary dictionaryWithContentsOfURL:file];
            for (id bad in @[@"text", @[@[@1]], @[@[@"60", @90, @"sponsor", @"skip", @"id"]], @[@[@90, @60, @"sponsor", @"skip", @"id"]]]) {
                plist[@"value"] = bad;
                CHECK([plist writeToURL:file atomically:YES]);
                CHECK(!savedOf(@"ep", kCategories()).count);
            }
        } else if ([what isEqualToString:@"gone"]) {
            CHECK(savedOf(@"ep", kCategories()).count == 2 && !fetched(nil).count && !problem);
            CHECK(!savedOf(@"ep", kCategories()).count);
        } else if ([what isEqualToString:@"nothing"]) {
            CHECK(!savedOf(@"ep", kCategories()).count && !fetched(nil).count && problem);
        } else return 2;
    }
    return 0;
}
