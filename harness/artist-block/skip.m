// ArtistSkip.x's hooks run for real, on Mac Catalyst, over a player and a metadata server that do as they are told:
// blocked recordings skipped by URI and by ISRC.
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Headers/SPTPlayer.h"
#import "Shared/ArtistBlock/ArtistBlock.h"

static int failures;
static void expect(BOOL ok, NSString *what) {
    if (!ok) failures++;
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
}

#pragma mark - what the tweak has elsewhere

BOOL SGFlag(NSString *key, BOOL fallback) { return fallback; }
NSArray *SGArray(NSString *key) { return [NSUserDefaults.standardUserDefaults arrayForKey:key]; }
void SGLogRemember(NSString *line) {}
NSString *SGURIString(id uri) { return [uri description]; }
void SGRequireClasses(NSArray<NSString *> *names) {}

// The ISRCs Spotify would answer, what has been answered, and the answers held back.
static NSDictionary<NSString *, NSString *> *isrcs;
static NSMutableDictionary<NSString *, NSString *> *known;
static NSMutableArray<dispatch_block_t> *held;
static NSMutableArray<NSString *> *asked;
static BOOL hold, offline;

NSString *SGKnownISRC(NSString *uri) { return known[uri]; }
void SGSpotifyISRC(NSString *uri, NSUInteger tries, void (^done)(NSString *isrc)) {
    if (known[uri]) {
        done(known[uri]);
        return;
    }
    [asked addObject:uri];
    dispatch_block_t answer = ^{
        if (!offline && isrcs[uri]) known[uri] = isrcs[uri];
        done(known[uri]);
    };
    if (hold) [held addObject:answer];
    else answer();
}

@implementation SPTPlayerTrack
@synthesize URI = _URI, artistURI, artistName, trackTitle, metadata, provider, UID;
- (instancetype)initWithURI:(NSString *)uri {
    if ((self = [super init])) _URI = [NSURL URLWithString:uri];
    return self;
}
@end

@implementation SPTPlayerState
@synthesize track = _track, sleepTimer, contextURI, options, isPaused, isPlaying, isLoading, isBuffering, position,
    positionAsOfTimestamp, timestamp, playbackSpeed, duration, future, reverse;
- (instancetype)initWithTrack:(SPTPlayerTrack *)track {
    if ((self = [super init])) _track = track;
    return self;
}
@end

static NSString *playing;
static NSInteger skips;
@interface SPTEsperantoPlayer : NSObject
@end
@implementation SPTEsperantoPlayer
- (id)state { return [[SPTPlayerState alloc] initWithTrack:[[SPTPlayerTrack alloc] initWithURI:playing]]; }
- (id)skipToNextTrackWithOptions:(id)options {
    skips++;
    return nil;
}
@end
@interface SPTNowPlayingPlaybackControllerImplementation : NSObject
@end
@implementation SPTNowPlayingPlaybackControllerImplementation
- (id)initWithPlayer:(id)player testManager:(id)manager inStreamClient:(id)client { return [super init]; }
@end
// The system's own is not linked: the check must not show up in the Mac's Now Playing.
@interface MPNowPlayingInfoCenter : NSObject
@end
@implementation MPNowPlayingInfoCenter
- (void)setNowPlayingInfo:(NSDictionary *)info {}
@end

#pragma mark - the checks

static MPNowPlayingInfoCenter *center;

// The player moves onto a track; the skips it brought at once.
static NSInteger start(NSString *track) {
    playing = [@"spotify:track:" stringByAppendingString:track];
    skips = 0;
    [center performSelector:@selector(setNowPlayingInfo:) withObject:@{}];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    return skips;
}

static void answer(void) {
    NSArray<dispatch_block_t> *answers = [held copy];
    [held removeAllObjects];
    for (dispatch_block_t done in answers) done();
}

static void fresh(void) {
    known = [NSMutableDictionary dictionary];
    held = [NSMutableArray array];
    asked = [NSMutableArray array];
    hold = offline = NO;
    // Before the list is emptied: with nothing blocked the track is not looked at.
    start(@"other");
    [asked removeAllObjects];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeySongBlockList];
}

static void block(NSString *track) { SGBlockSong([@"spotify:track:" stringByAppendingString:track], track, @"Artist"); }
static void unblock(NSString *track) { SGUnblockSong([@"spotify:track:" stringByAppendingString:track]); }

int main(void) {
    @autoreleasepool {
        isrcs = @{@"spotify:track:single": @"A", @"spotify:track:album": @"A", @"spotify:track:best-of": @"A", @"spotify:track:live": @"B"};
        SPTEsperantoPlayer *player = [SPTEsperantoPlayer new];
        [player state];
        center = [MPNowPlayingInfoCenter new];

        fresh();
        start(@"album");
        expect(!asked.count, @"nothing is asked with no song blocked");

        fresh();
        block(@"single");
        expect([SGBlockedSongs().firstObject[SGSongISRC] isEqual:@"A"], @"a blocked song is kept with its ISRC");
        [asked removeAllObjects];
        expect(start(@"single") == 1 && !asked.count, @"it is skipped by its URI, with nothing asked");
        expect(start(@"album") == 1, @"and so is the recording on another album");
        expect(start(@"live") == 0, @"another recording plays");
        expect(start(@"none") == 0, @"so does a song with no ISRC");

        fresh();
        offline = YES;
        block(@"single");
        expect(!SGBlockedSongs().firstObject[SGSongISRC] && start(@"single") == 1, @"a song blocked offline is skipped by its URI");
        [asked removeAllObjects];
        start(@"album");
        expect(![asked containsObject:@"spotify:track:album"], @"a track's ISRC is not asked for with none on the list");
        offline = NO;
        start(@"other");
        expect([SGBlockedSongs().firstObject[SGSongISRC] isEqual:@"A"] && start(@"album") == 1, @"the ISRC is filled in when it can be");

        fresh();
        offline = YES;
        block(@"single");
        block(@"live");
        [asked removeAllObjects];
        SGFillSongISRCs();
        SGFillSongISRCs();
        expect(asked.count == 2 && [NSSet setWithArray:asked].count == 2, @"songs without one are asked for in turn, one a call");
        offline = NO;

        fresh();
        block(@"single");
        hold = YES;
        expect(start(@"album") == 0, @"nothing is skipped before the answer");
        answer();
        expect(skips == 1, @"a late answer skips the track still playing");
        start(@"best-of");
        start(@"live");
        answer();
        expect(skips == 0, @"but not the one that came after it");
        known = [NSMutableDictionary dictionary];
        start(@"best-of");
        start(@"live");
        start(@"best-of");
        answer();
        expect(skips == 1, @"a track come back to is skipped once");
        known = [NSMutableDictionary dictionary];
        start(@"best-of");
        unblock(@"single");
        answer();
        expect(skips == 0, @"nor one unblocked meanwhile");

        // A long list of copies, each known only once it has been asked for.
        fresh();
        NSMutableDictionary *many = [isrcs mutableCopy];
        for (int i = 0; i < 30; i++) many[[NSString stringWithFormat:@"spotify:track:copy%d", i]] = @"A";
        isrcs = many;
        block(@"single");
        start(@"none");
        hold = YES;
        NSInteger row = 0;
        for (int i = 0; i < 30; i++) {
            start([NSString stringWithFormat:@"copy%d", i]);
            answer();
            if (!skips) break;
            row++;
        }
        expect(row == SGSkipsInARow, [NSString stringWithFormat:@"copies only stop after %ld skips", (long)row]);

        fresh();
        block(@"single");
        start(@"album");
        expect(SGSongBlocked(@"spotify:track:album") && !SGSongBlocked(@"spotify:track:best-of"), @"a copy counts as blocked once its ISRC is known");
        block(@"album");
        expect(SGBlockedSongs().count == 1, @"and is not put on the list a second time");
        unblock(@"album");
        expect(!SGBlockedSongs().count && start(@"single") == 0, @"unblocked from a copy, the recording plays again");
        [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeySongBlockList];
        printf(failures ? "%d failed\n" : "all hold\n", failures);
        return failures != 0;
    }
}
