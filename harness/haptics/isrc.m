// Shared/Haptics/SpotifyISRC.m: those who ask for a track's ISRC while a request for it is out share that request, each
// with its own number of tries. Spotify is this file, answering when told to.
#import <UIKit/UIKit.h>
#import "Shared/Haptics/Haptics.h"
#import "Shared/Haptics/SGHapticTrack.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"

static int failures;
static void check(BOOL ok, NSString *what) {
    if (!ok) failures++;
    printf("%s %s\n", ok ? "  ok  " : "FAILED", what.UTF8String);
}

typedef void (^Answer)(NSData *data, NSInteger status, NSError *error);
static NSMutableArray<Answer> *sg_requests;   // out
static NSUInteger sg_sent;
void SGSpotifyMetadata(NSData *body, Answer done) {
    sg_sent++;
    [sg_requests addObject:done];
}
NSData *SGMetadataRequest(NSArray<NSString *> *uris, NSArray<NSNumber *> *kinds) { return NSData.data; }
NSString *SGHapticISRCInReply(NSData *reply, NSString *uri, BOOL *answered) {
    *answered = YES;
    return reply.length ? [[NSString alloc] initWithData:reply encoding:NSUTF8StringEncoding] : nil;
}
void SGLogRemember(NSString *line) {}

static void pass(NSTimeInterval seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
static void answer(NSInteger status, NSString *isrc) {
    Answer done = sg_requests.firstObject;
    [sg_requests removeObjectAtIndex:0];
    done([isrc dataUsingEncoding:NSUTF8StringEncoding] ?: NSData.data, status, nil);
    pass(0.05);
}

int main(void) {
    @autoreleasepool {
        sg_requests = [NSMutableArray array];
        NSMutableArray<NSString *> *told = [NSMutableArray array];
        void (^ask)(NSString *, NSString *, NSUInteger) = ^(NSString *who, NSString *uri, NSUInteger tries) {
            SGSpotifyISRC(uri, tries, ^(NSString *isrc) { [told addObject:[NSString stringWithFormat:@"%@ %@", who, isrc ?: @"none"]]; });
        };
        ask(@"haptics", @"a", 3);
        ask(@"lyrics", @"a", 1);
        ask(@"blocked", @"a", 3);
        check(sg_sent == 1 && !told.count, @"three ask for one song: one request");
        ask(@"lyrics", @"b", 1);
        check(sg_sent == 2, @"another song has a request of its own");
        answer(200, @"AA");
        check([told isEqualToArray:@[@"haptics AA", @"lyrics AA", @"blocked AA"]], @"its answer goes to all three");
        answer(200, @"BB");
        [told removeAllObjects];
        ask(@"again", @"a", 1);
        check(sg_sent == 2 && [told isEqualToArray:@[@"again AA"]] && [SGKnownISRC(@"a") isEqualToString:@"AA"], @"kept: answered at once, nothing sent");

        [told removeAllObjects];
        ask(@"haptics", @"c", 3);
        ask(@"lyrics", @"c", 1);
        answer(0, nil);
        check([told isEqualToArray:@[@"lyrics none"]] && !sg_requests.count, @"no answer: who asked for one try is told, the other waits");
        ask(@"late", @"c", 1);
        check(sg_requests.count == 1, @"asked during the wait: sent at once");
        answer(0, nil);
        check([told isEqualToArray:@[@"lyrics none", @"late none"]], @"and told after that one try");
        pass(3);
        check(!sg_requests.count, @"the next try is 4 s after the last one");
        pass(1.5);
        check(sg_requests.count == 1, @"and is sent once");
        answer(500, nil);
        check([told.lastObject isEqualToString:@"haptics none"], @"three requests without an answer: told none");
        pass(4.5);
        check(!sg_requests.count, @"and nothing is sent for nobody");
        ask(@"new", @"c", 1);
        answer(200, nil);
        ask(@"new", @"c", 1);
        check(!sg_requests.count && [told.lastObject isEqualToString:@"new none"], @"a song Spotify says has none is not asked about again");
        printf("isrc: %d wrong\n", failures);
    }
    return failures != 0;
}
