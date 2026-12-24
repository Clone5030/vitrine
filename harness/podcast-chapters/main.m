// PodcastChapters.m on the Mac (README.md). Prints a line for each check and fails when one is wrong.
#import <Foundation/Foundation.h>
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PodcastChapters.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"

static int sg_failures;
static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok   " : "FAIL ", what.UTF8String);
    if (!ok) sg_failures++;
}

static NSString *const kEpisode = @"spotify:episode:one";

@interface SPTPlayerTrack ()
@property (nonatomic, readwrite) id URI;
@end
@implementation SPTPlayerTrack
@end
@interface SPTPlayerState ()
@property (nonatomic, readwrite) SPTPlayerTrack *track;
@property (nonatomic, readwrite) double duration;
@end
@implementation SPTPlayerState
@end
static SPTPlayerState *sg_state;
SPTPlayerState *SGPlayerState(void) { return sg_state; }
NSString *SGURIString(id uri) { return uri; }
NSInteger SGKaraokePositionMs(void) { return 70000; }

static NSUInteger sg_asked;
static void (^sg_done)(NSData *, NSInteger, NSError *);
void SGSpotifyMetadata(NSData *body, void (^done)(NSData *, NSInteger, NSError *)) {
    sg_asked++;
    sg_done = done;
}

// One DisplaySegments.Segment of type 3, a podcast chapter.
static SGPBField *segment(NSString *title, uint64_t start, uint64_t stop) {
    return SGPBBytes(2, SGPBSerialize(@[SGPBVarint(2, 3), SGPBVarint(4, start), SGPBVarint(5, stop), SGPBString(6, title)]));
}

static SGPBField *extension(uint64_t kind, uint64_t status, NSString *type, NSData *value) {
    NSMutableArray *data = [NSMutableArray arrayWithObjects:SGPBBytes(1, SGPBSerialize(@[SGPBVarint(1, status)])), SGPBString(2, kEpisode), nil];
    if (value) [data addObject:SGPBBytes(3, SGPBSerialize(@[SGPBString(1, [@"type.googleapis.com/" stringByAppendingString:type]), SGPBBytes(2, value)]))];
    return SGPBBytes(2, SGPBSerialize(@[SGPBVarint(2, kind), SGPBBytes(3, SGPBSerialize(data))]));
}

static SGPBField *display(NSArray<SGPBField *> *segments, uint64_t duration) {
    return extension(38, 200, @"spotify.displaysegments.v1.DisplaySegmentsExtension",
                     SGPBSerialize([segments arrayByAddingObject:SGPBVarint(3, duration)]));
}

static SGPBField *described(NSString *text) {
    return extension(12, 200, @"spotify.metadata.Episode", SGPBSerialize(@[SGPBVarint(7, 600000 * 2), SGPBString(64, text)]));
}

static NSString *listed(NSArray<SGPodcastChapter *> *chapters) {
    if (!chapters) return @"nil";
    NSMutableArray *parts = [NSMutableArray array];
    for (SGPodcastChapter *chapter in chapters) {
        [parts addObject:[NSString stringWithFormat:@"%@ %ld-%ld", chapter.title, (long)chapter.startMs / 1000, (long)chapter.endMs / 1000]];
    }
    return [parts componentsJoinedByString:@"|"];
}

static void reads(NSArray<SGPBField *> *reply, BOOL answers, NSString *expected, NSString *what) {
    BOOL answered = !answers;
    NSString *got = listed(SGPodcastChaptersInReply(SGPBSerialize(reply), kEpisode, &answered));
    check(answered == answers && [got isEqualToString:expected], [NSString stringWithFormat:@"%@ (%@)", what, got]);
}

static void turn(void) {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}

int main(void) {
    @autoreleasepool {
        NSString *const list = @"About the show.\n00:00 Intro\n(01:00) The secret &amp; more\n10:00 - Outro";
        reads(@[display(@[segment(@"B", 60000, 120000), segment(@"A", 0, 60000)], 120000)], YES, @"A 0-60|B 60-120", @"display segments, in order of time");
        reads(@[display(@[segment(@"A", 0, 90000), segment(@"B", 60000, 120000)], 120000)], YES, @"A 0-60|B 60-120", @"a chapter ends where the next begins");
        reads(@[display(@[segment(@"All", 0, 120000)], 120000)], YES, @"", @"one segment as long as the episode is no chapter");
        reads(@[display(@[], 1200000), described(list)], YES, @"Intro 0-60|The secret & more 60-600|Outro 600-1200", @"no segments: the description's timestamps");
        reads(@[display(@[], 1200000), described(@"00:00 Intro\n01:00 Outro")], YES, @"", @"two timestamps are no chapter list");
        reads(@[display(@[], 1200000), described(@"Out at 10:00 today\nAgain at 11:00\nand 12:00 too")], YES, @"", @"times in running text are no chapters");
        reads(@[extension(38, 404, nil, nil), extension(4, 404, nil, nil)], YES, @"", @"not found: the episode has no chapters");
        reads(@[extension(38, 503, nil, nil)], NO, @"nil", @"a server's error is no answer");
        BOOL answered = YES;
        check(!SGPodcastChaptersInReply([NSData dataWithBytes:"\xff\xff\xff" length:3], kEpisode, &answered) && !answered, @"broken bytes are no answer");

        sg_state = [SPTPlayerState new];
        sg_state.track = [SPTPlayerTrack new];
        sg_state.track.URI = kEpisode;
        sg_state.duration = 1200;
        __block NSUInteger told = 0;
        [NSNotificationCenter.defaultCenter addObserverForName:SGPodcastChaptersDidLoadNotification object:nil queue:nil usingBlock:^(NSNotification *note) { told++; }];
        SGPodcastChaptersPrefetch(kEpisode);
        SGPodcastChaptersPrefetch(kEpisode);
        SGPodcastChaptersPrefetch(@"spotify:track:one");
        check(sg_asked == 1, @"an episode is asked for once, a song never");
        sg_done(nil, 0, [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]);
        turn();
        SGPodcastChaptersPrefetch(kEpisode);
        check(told == 1 && sg_asked == 1 && SGPodcastChaptersFailedForURI(kEpisode) && !SGPodcastChaptersForURI(kEpisode),
              @"offline: told, not asked again at once, no chapters kept");
        [NSThread sleepForTimeInterval:10.1];
        SGPodcastChaptersPrefetch(kEpisode);
        sg_done(SGPBSerialize(@[display(@[], 1200000), described(list)]), 200, nil);
        turn();
        check(told == 2 && SGPodcastChaptersForURI(kEpisode).count == 3, @"asked again later: the chapters are in");
        check([SGPodcastChapterAt(sg_state, 70000).title isEqualToString:@"The secret & more"], @"the chapter at a position");
        check([SGPodcastChapterAt(sg_state, 60000).title isEqualToString:@"The secret & more"], @"a boundary is the next chapter's");

        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSString *text;
        dispatch_async(dispatch_get_global_queue(0, 0), ^{ text = SGPodcastChaptersDiagnosticsText(); dispatch_semaphore_signal(done); });
        for (int i = 0; i < 40 && dispatch_semaphore_wait(done, DISPATCH_TIME_NOW); i++) turn();
        check([text containsString:@"cached=3"] && ![text containsString:@"secret"], @"diagnostics from another thread, with no title in them");
        check([text containsString:kEpisode], @"an episode is named by its address");
        sg_state.track.URI = @"spotify:local:Someone:Something:Song:180";
        check(![SGPodcastChaptersDiagnosticsText() containsString:@"Some"], @"a local file is not");
    }
    printf("%s\n", sg_failures ? "FAILED" : "all held");
    return sg_failures ? 1 : 0;
}
