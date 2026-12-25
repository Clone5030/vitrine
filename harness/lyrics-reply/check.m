// Checks what Spotify's network delegate is handed for a lyrics request, and when (LyricsHook.x), without Spotify or
// the network: the delegate class is a stand-in the hooks go on, its tasks are made here, and every source is answered
// by key. Exits non-zero on the first wrong answer.
#import "../lyrics-words/songs.h"
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Settings/SGSourcesPage.h"
#import "Settings/SGPageStyle.h"
#import "Settings/SGModPage.h"
#import "Headers/SPTPlayer.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

// What the hook, the walk and the pick reach outside themselves for.
NSString *const SGSpicyLyricsKey = @"spicylyrics";
NSString *const SGImportedLRCKey = @"importedLRC";
NSString *SGImportedLyricsLinkFor(NSString *track) { return nil; }
NSString *SGSpicyLyricsStatus(void) { return nil; }
NSString *SGL(NSString *english) { return english; }
BOOL SGLocalFileIs(NSString *uri) { return NO; }
NSDictionary<NSString *, id> *SGLocalFileInfo(NSString *uri) { return @{@"title": @"a", @"artist": @"b", @"seconds": @200}; }
SPTPlayerTrack *SGKaraokeTrackFor(NSString *trackID) { return nil; }
BOOL SGLyricsStandAsideForEevee(void) { return NO; }
void SGRegisterFlagForcer(BOOL beatsOverride, SGFlagForcer atLaunch, SGFlagForcer locked) {}
UIViewController *SGTopController(void) { return nil; }
void SGPresentDark(UIViewController *controller) {}
SGModRow *SGStatActionRow(NSString *title, NSString *subtitle, NSString *(^value)(void), void (^action)(void)) { return nil; }
void SGMusixmatchForget(NSString *trackID) {}
BOOL SGMusixmatchQuiet(void) { return NO; }
void SGSpicyLyricsForget(NSString *trackID) {}
void SGAMLLForget(NSString *trackID) {}
BOOL SGSpicyLyricsKeySet(void) { return NO; }
BOOL SGSpicyLyricsRefused(void) { return NO; }
UIViewController *SGSourcesPageMake(NSString *title, NSString *note, NSArray<SGSource *> *all,
                                    NSArray<NSString *> *(^order)(void), void (^setOrder)(NSArray<NSString *> *keys)) { return nil; }
@implementation SGSource
+ (instancetype)sourceWithKey:(NSString *)key name:(NSString *)name detail:(NSString *)detail { return nil; }
@end
void SGLyricsCacheRead(NSString *track, NSString *order, void (^done)(SGLyricsResult *result, BOOL expired)) { done(nil, NO); }
void SGLyricsCacheSave(NSString *track, NSString *order, SGLyricsResult *result) {}
void SGLyricsCacheAskLater(NSString *trackID, NSString *order, NSDate *date) {}
void SGLyricsCacheDelete(NSString *track) {}
void SGLyricsCacheReadPick(NSString *track, void (^done)(NSString *source, SGLyricsResult *result, BOOL expired, BOOL missing)) { done(nil, nil, NO, NO); }
void SGLyricsCacheSavePick(NSString *track, NSString *source, SGLyricsResult *result, SGLyricsResult *asked) {}
void SGLyricsCachePickMissed(NSString *track, NSString *source) {}
void SGLyricsCacheDropPick(NSString *track) {}
void SGLyricsCacheDropNone(NSString *track) {}
void SGLyricsCacheSaveNone(NSString *track, NSString *order, SGLyricsResult *asked, BOOL leftToSpotify) {}
static NSString *sg_saved;   // the page's text of the words saved last
void SGLyricsCacheCutLines(NSString *track, NSArray<SGKaraokeLine *> *lines, NSRange range, SGLyricsResult *result) {}
void SGLyricsCacheSaveWords(NSString *track, SGLyricsResult *result) { sg_saved = [result.texts componentsJoinedByString:@"/"]; }
void SGLyricsCacheSaveSpaces(NSString *trackID, NSArray<SGKaraokeLine *> *lines, SGLyricsResult *result) {}
void SGLyricsCacheSaveClean(NSString *trackID, NSArray<SGKaraokeLine *> *lines, SGLyricsResult *result) {}

// The mod's own lyrics view: the lines it was given, as one text.
static NSString *sg_view;
static NSString *text(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) [texts addObject:SGKaraokeLineText(line)];
    return [texts componentsJoinedByString:@"/"];
}
static NSMutableDictionary<NSString *, NSArray<SGKaraokeLine *> *> *sg_kept;
static CFTimeInterval sg_began;
static NSMutableArray<NSString *> *sg_changes;   // what the view was given in a replay, and when
void SGKaraokeKeepLines(NSString *track, NSArray<SGKaraokeLine *> *lines) {
    sg_view = text(lines);
    if (!sg_kept) sg_kept = [NSMutableDictionary dictionary];
    sg_kept[track] = lines;
    [sg_changes addObject:[NSString stringWithFormat:@"%.1f %@ %@", CACurrentMediaTime() - sg_began, SGLyricsCreditFor(track),
                           SGKaraokeLinesTiming(lines) == SGKaraokeTimingWords ? @"words" : @"lines"]];
}
NSString *SGKaraokeLinesTrack(NSString *track) { return track; }
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *track) { return sg_kept[track]; }
void SGKaraokeTakeWords(NSString *track, NSArray<SGKaraokeLine *> *from, NSArray<SGKaraokeLine *> *to) { sg_view = text(to); }
void SGKaraokeAskSpotifyForTiming(NSString *track) {}
void SGKaraokeRememberTrack(SPTPlayerTrack *track, NSString *trackID) {}
NSString *SGKaraokePlayingTrack(void) { return nil; }
BOOL SGKaraokeLooking(NSString *track) { return NO; }
void SGKaraokeAskAgain(NSString *track) {}
void SGKaraokeAskAllAgain(NSSet<NSString *> *but) {}

// The sources: BiniLyrics stars a word out or does not, NetEase has it and can be held until sg_release runs.
static NSString *const kStars = @"I keep the gr**n lamp/Walk along the wall", *const kFull = @"I keep the green lamp/Walk along the wall";
static BOOL sg_starred, sg_hold;
static BOOL sg_plain;               // BiniLyrics has the text alone, untimed
static BOOL sg_clearText;           // the page's text is clear where the lines have a star
static BOOL sg_wrong;               // BiniLyrics has another song's words, NetEase the song's
static NSTimeInterval sg_walk;      // how long BiniLyrics takes
static NSUInteger sg_asks;
static void (^sg_release)(void);
static SGLyricsResult *result(NSString *said) {
    SGLyricsResult *result = [SGLyricsResult new];
    result.synced = YES;
    result.texts = [said componentsSeparatedByString:@"/"];
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    for (NSUInteger i = 0; i < result.texts.count; i++) [starts addObject:@(1000 * (i + 1))];
    result.starts = starts;
    result.karaokeLines = SGKaraokeEstimatedLines(result.starts, result.texts);
    return result;
}
// A replay: what each source has, "lines", "words" or nothing, and how long it takes.
static NSDictionary<NSString *, NSArray *> *sg_replay;
static void replayed(NSString *key, void (^done)(SGLyricsResult *result)) {
    NSArray *with = sg_replay[key];
    if (![with.firstObject doubleValue]) {
        done(nil);
        return;
    }
    SGLyricsResult *said = with.count > 1 ? result(kFull) : nil;
    if ([with.lastObject isEqual:@"words"]) {
        NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray array];
        for (NSUInteger i = 0; i < said.texts.count; i++) {
            NSMutableArray<SGKaraokePiece *> *pieces = [NSMutableArray array];
            NSInteger at = 1000 * (i + 1);
            for (NSString *word in [said.texts[i] componentsSeparatedByString:@" "]) {
                SGKaraokePiece *piece = [SGKaraokePiece new];
                piece.text = word;
                piece.start = at;
                piece.end = at += 100;
                [pieces addObject:piece];
                [pieces addObject:[SGKaraokePiece new]];
                pieces.lastObject.text = @"";
                pieces.lastObject.start = at;
            }
            [lines addObject:SGKaraokePieceLine(pieces, 1000 * (i + 1), 1000 * (i + 1) + 900)];
        }
        said.karaokeLines = lines;
        said.wordTimed = YES;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)([with.firstObject doubleValue] * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ done(said); });
}
#define NONE(name, key) SGLyricsAsk name = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) { replayed(key, done); };
NONE(SGAMLLAsk, @"amll") NONE(SGMusixmatchAsk, @"musixmatch") NONE(SGUnisonAsk, @"unison") NONE(SGLrcLibAsk, @"lrclib") NONE(SGLrcLibCopiesAsk, @"")
NONE(SGSpicyLyricsAsk, @"spicylyrics") NONE(SGQQMusicAsk, @"qqmusic") NONE(SGKuGouAsk, @"kugou") NONE(SGPetitLyricsAsk, @"petitlyrics")
NONE(SGImportedLRCAsk, @"importedLRC") NONE(SGGeniusAsk, @"genius")
SGLyricsAsk SGBiniLyricsAsk = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    if (sg_replay) {
        replayed(@"binilyrics", done);
        return;
    }
    SGLyricsResult *said = result(sg_wrong ? [SGMadeUpOtherSong() componentsJoinedByString:@"/"] : sg_starred ? kStars : kFull);
    if (sg_plain) {
        said.synced = NO;
        said.karaokeLines = SGKaraokeStaticLines(said.texts);
    }
    if (sg_clearText) said.texts = [kFull componentsSeparatedByString:@"/"];
    if (sg_walk) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sg_walk * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ done(said); });
    else done(said);
};
SGLyricsAsk SGNetEaseAsk = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    sg_asks++;
    if (sg_replay) {
        replayed(@"netease", done);
        return;
    }
    if (sg_wrong) {
        SGLyricsResult *song = result([SGMadeUpSong() componentsJoinedByString:@"/"]);
        if (sg_hold) sg_release = ^{ done(song); };
        else done(song);
        return;
    }
    if (sg_hold) sg_release = ^{ done(result(kFull)); };
    else done(result(kFull));
};

// A task as the delegate is handed one.
@interface Task : NSObject
@property (nonatomic, strong) NSURLRequest *originalRequest, *currentRequest;
@property (nonatomic, strong) NSURLResponse *response;
@property (nonatomic) NSURLSessionTaskState state;
@end
@implementation Task
@end

// Spotify's delegate, and what reached it.
@interface SPTDataLoaderService : NSObject
@property (nonatomic, strong) NSHTTPURLResponse *response;
@property (nonatomic, strong) NSMutableData *body;
@property (nonatomic) BOOL ended;
@property (nonatomic, strong) NSError *error;
@end
@implementation SPTDataLoaderService
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
    CHECK(!self.ended);
    self.response = (NSHTTPURLResponse *)response;
    handler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    CHECK(!self.ended && self.response);
    if (!self.body) self.body = [NSMutableData data];
    [self.body appendData:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    CHECK(!self.ended);
    self.ended = YES;
    self.error = error;
}
- (NSString *)page { return text(SGKaraokeLinesFromBody(self.body)); }
@end
@interface _TtC26Connectivity_HttpClientKit20HttpClientURLSession : SPTDataLoaderService
@end
@implementation _TtC26Connectivity_HttpClientKit20HttpClientURLSession
@end
@implementation SPTPlayerTrack
@end

static NSString *const kAddress = @"https://spclient.wg.spotify.com/color-lyrics/v2/track/";
static NSURLSession *sg_session;

static void turn(NSTimeInterval seconds) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (until.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

static Task *task(NSString *track) {
    Task *task = [Task new];
    task.originalRequest = task.currentRequest = [NSURLRequest requestWithURL:[NSURL URLWithString:[kAddress stringByAppendingString:track]]];
    task.state = NSURLSessionTaskStateRunning;
    return task;
}

// The server's answer to the task: its status, and for a 200 Spotify's own lines and the end. `chose` is what the
// session is told to do with the response.
static NSInteger sg_chose;
static BOOL sg_spotifyPlain;   // Spotify's own lines have no times
static void serve(SPTDataLoaderService *service, Task *task, NSInteger status) {
    sg_chose = -1;
    NSURLSessionDataTask *as = (NSURLSessionDataTask *)task;
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:task.currentRequest.URL statusCode:status HTTPVersion:@"HTTP/2.0" headerFields:nil];
    [service URLSession:sg_session dataTask:as didReceiveResponse:response completionHandler:^(NSURLSessionResponseDisposition choice) {
        CHECK(sg_chose == -1);
        sg_chose = choice;
    }];
    if (status != 200) return;
    NSMutableArray *fields = [NSMutableArray arrayWithObject:SGPBVarint(1, sg_spotifyPlain ? 0 : 1)];
    NSInteger at = 0;
    for (NSString *said in sg_wrong ? SGMadeUpSong() : @[@"Spotify's own"]) {
        [fields addObject:SGPBBytes(2, SGPBSerialize(@[SGPBVarint(1, sg_spotifyPlain ? 0 : (at += 1000)), SGPBString(2, said)]))];
    }
    [service URLSession:sg_session dataTask:as didReceiveData:SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(fields))])];
    [service URLSession:sg_session task:as didCompleteWithError:nil];
}

static void play(BOOL starred, BOOL hold) {
    sg_starred = starred;
    sg_hold = hold;
    sg_release = nil;
    sg_view = sg_saved = nil;
    sg_asks = 0;
}

// A song with Prefer word-by-word timing on, Spotify's reply `spotify` seconds in and each source as slow as it was on a phone.
// What the view was given, and the seconds until Spotify's page had its text.
static NSString *replay(NSString *track, NSTimeInterval spotify, NSTimeInterval lasts, NSDictionary<NSString *, NSArray *> *sources) {
    [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsPreferWordTiming: @YES} forName:NSArgumentDomain];
    SGPrefsChanged();
    play(NO, NO);
    sg_replay = sources;
    sg_changes = [NSMutableArray array];
    sg_began = CACurrentMediaTime();
    SGLyricsPrefetch(track);
    turn(spotify);
    SPTDataLoaderService *service = [SPTDataLoaderService new];
    serve(service, task(track), 200);
    NSTimeInterval page = 0;
    while (CACurrentMediaTime() - sg_began < lasts) {
        turn(0.05);
        if (!page && service.ended) page = CACurrentMediaTime() - sg_began;
    }
    NSString *seen = [sg_changes componentsJoinedByString:@", "];
    printf("%s: the view gets %s; Spotify's page its text at %.1f s\n", track.UTF8String, seen.UTF8String, page);
    sg_replay = nil;
    sg_changes = nil;
    [NSUserDefaults.standardUserDefaults setVolatileDomain:@{} forName:NSArgumentDomain];
    SGPrefsChanged();
    return seen;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        sg_session = NSURLSession.sharedSession;

        // Two songs as a phone logged them. A: three sources have lines, a later one has words. B: two servers that never answer,
        // and words from a slow one at the end. The view has lines as Spotify's reply comes and changes once, to the words.
        NSDictionary *a = @{@"spicylyrics": @[@0.36, @"lines"], @"binilyrics": @[@0.24, @"lines"], @"amll": @[@0.41, @"lines"],
                            @"musixmatch": @[@2.0], @"unison": @[@0.5], @"netease": @[@1.1, @"words"]};
        NSDictionary *b = @{@"spicylyrics": @[@6], @"binilyrics": @[@6], @"amll": @[@0.3], @"musixmatch": @[@5], @"unison": @[@0.5],
                            @"netease": @[@0.5], @"lrclib": @[@7, @"words"]};
        NSString *seenA = replay(@"songA", 0.3, 7, a), *seenB = replay(@"songB", 0.1, 16, b);
        if (argc > 1) return 0;   // the numbers alone, to compare with another version
        CHECK([seenA hasPrefix:@"0.3 Spotify lines, "] && [seenA hasSuffix:@"NetEase words"] && [seenA componentsSeparatedByString:@", "].count == 2);
        CHECK([seenB hasPrefix:@"0.1 Spotify lines, "] && [seenB hasSuffix:@"LRCLIB words"] && [seenB componentsSeparatedByString:@", "].count == 2);

        // Nothing starred out: the page is answered as soon as the sources have, and nothing more is asked.
        play(NO, YES);
        SPTDataLoaderService *service = [SPTDataLoaderService new];
        serve(service, task(@"a1"), 200);
        turn(0.2);
        CHECK(service.ended && [service.page isEqualToString:kFull] && [sg_view isEqualToString:kFull] && !sg_asks);

        // A starred word: the mod's view has the lines at once, Spotify's page waits and comes with the word.
        play(YES, YES);
        service = [SPTDataLoaderService new];
        serve(service, task(@"a2"), 200);
        turn(0.3);
        CHECK([sg_view isEqualToString:kStars] && sg_release);
        CHECK(!service.body && !service.ended);
        sg_release();
        turn(0.2);
        CHECK(service.ended && !service.error && [service.page isEqualToString:kFull] && [sg_view isEqualToString:kFull]);

        // Asked for again, the words are in: no wait.
        play(YES, YES);
        service = [SPTDataLoaderService new];
        serve(service, task(@"a2"), 200);
        turn(0.1);
        CHECK(service.ended && [service.page isEqualToString:kFull] && !sg_asks);

        // The source is slow: the page goes out with its stars, well before the 5 s Spotify gives the lyrics card, and the
        // word still goes into the saved lyrics when it comes. The page is not answered a second time.
        play(YES, YES);
        service = [SPTDataLoaderService new];
        CFTimeInterval began = CACurrentMediaTime();
        serve(service, task(@"a3"), 200);
        while (!service.ended && CACurrentMediaTime() - began < 4) turn(0.02);
        CHECK(service.ended && [service.page isEqualToString:kStars]);
        CHECK(CACurrentMediaTime() - began > 1 && CACurrentMediaTime() - began < 3);
        NSUInteger length = service.body.length;
        sg_release();
        turn(0.2);
        CHECK([sg_saved isEqualToString:kFull] && [sg_view isEqualToString:kFull] && service.body.length == length);

        // The sources themselves took that long: the page goes out with their lines and waits no more.
        play(YES, YES);
        sg_walk = 2.2;
        service = [SPTDataLoaderService new];
        serve(service, task(@"b1"), 200);
        turn(2.1);
        CHECK(!service.ended && [sg_view isEqualToString:@"Spotify's own"]);
        turn(0.4);
        CHECK(service.ended && [service.page isEqualToString:kStars] && sg_release);
        sg_walk = 0;

        // The sources take long: the view gets Spotify's timed lines as they come, its page the same after 3 s, and what the
        // sources find after all is kept for the view.
        play(NO, YES);
        sg_walk = 4;
        service = [SPTDataLoaderService new];
        serve(service, task(@"c1"), 200);
        turn(0.1);
        CHECK(!service.ended && [sg_view isEqualToString:@"Spotify's own"] && [SGLyricsCreditFor(@"c1") isEqualToString:@"Spotify"]);
        sg_view = nil;
        turn(2.6);
        CHECK(!service.ended);
        turn(0.6);
        CHECK(service.ended && !service.error && [service.page isEqualToString:@"Spotify's own"] && !sg_view);   // not a second time
        CHECK([SGLyricsCreditFor(@"c1") isEqualToString:@"Spotify"]);
        length = service.body.length;
        turn(1.2);
        CHECK([sg_view isEqualToString:kFull] && [SGLyricsCreditFor(@"c1") isEqualToString:@"BiniLyrics"] && service.body.length == length);

        // What they find is plain text: Spotify's timed lines stay, not kept a second time.
        play(NO, YES);
        sg_plain = YES;
        service = [SPTDataLoaderService new];
        serve(service, task(@"c2"), 200);
        turn(3.3);
        CHECK(service.ended && [sg_view isEqualToString:@"Spotify's own"]);
        sg_view = nil;
        turn(1.7);
        CHECK(!sg_view && [SGLyricsCreditFor(@"c2") isEqualToString:@"Spotify"]);
        sg_plain = NO;

        // Spotify's own are plain: they wait for timed ones as long as the sources take.
        play(NO, YES);
        sg_spotifyPlain = YES;
        service = [SPTDataLoaderService new];
        serve(service, task(@"c3"), 200);
        turn(3.3);
        CHECK(!service.ended && !sg_view);
        turn(1);
        CHECK(service.ended && [service.page isEqualToString:kFull]);
        sg_spotifyPlain = NO;

        // A source picked while they wait: its lines are the answer, in place of Spotify's.
        play(YES, NO);
        service = [SPTDataLoaderService new];
        serve(service, task(@"c4"), 200);
        SGLyricsAskOffers(@"c4");
        SGLyricsChooseSource(@"c4", @"netease");
        sg_hold = YES;
        turn(3.3);
        CHECK(service.ended && [service.page isEqualToString:kFull] && [sg_view isEqualToString:kFull]);
        turn(1.2);
        CHECK([sg_view isEqualToString:kFull]);
        sg_walk = 0;

        // Stars in the lines alone: the page has nothing to wait for.
        play(YES, YES);
        sg_clearText = YES;
        service = [SPTDataLoaderService new];
        serve(service, task(@"b2"), 200);
        turn(0.2);
        CHECK(service.ended && [service.page isEqualToString:kFull] && [sg_view isEqualToString:kStars] && sg_release);
        sg_clearText = NO;

        // Spotify has none (a 404): the same wait, and the 200 made for it is as long as its body.
        play(YES, YES);
        service = [SPTDataLoaderService new];
        serve(service, task(@"a4"), 404);
        turn(0.3);
        CHECK([sg_view isEqualToString:kStars] && !service.response && sg_chose == -1);
        sg_release();
        turn(0.2);
        CHECK(service.response.statusCode == 200 && [service.page isEqualToString:kFull] && sg_chose == NSURLSessionResponseAllow);
        CHECK([[service.response valueForHTTPHeaderField:@"Content-Length"] integerValue] == (NSInteger)service.body.length);

        // The request ends while its answer waits: the end goes through, and nothing after it.
        play(YES, YES);
        service = [SPTDataLoaderService new];
        Task *ending = task(@"a5");
        serve(service, ending, 404);
        turn(0.3);
        CHECK(!service.response);
        [service URLSession:sg_session task:(NSURLSessionTask *)ending didCompleteWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil]];
        CHECK(service.ended && service.error.code == NSURLErrorTimedOut);
        sg_release();
        turn(0.2);
        CHECK(!service.response && !service.body && sg_chose == -1);

        // Canceled while it waits: the session gets its disposition, and Spotify nothing.
        play(YES, YES);
        service = [SPTDataLoaderService new];
        ending = task(@"a6");
        serve(service, ending, 404);
        turn(0.3);
        ending.state = NSURLSessionTaskStateCanceling;
        sg_release();
        turn(0.2);
        CHECK(!service.response && !service.body && sg_chose == NSURLSessionResponseCancel);

        // A track Spotify's metadata has no lyrics for goes to the donor, whose 200 waits the same way.
        play(YES, YES);
        service = [SPTDataLoaderService new];
        ending = task(@"0VjIjW4GlUZAMYd2vXMi3b");
        NSMutableURLRequest *donor = [ending.originalRequest mutableCopy];
        [NSURLProtocol setProperty:@"a7" forKey:@"spotifyglass.lyricsDonorFor" inRequest:donor];
        ending.originalRequest = ending.currentRequest = donor;
        __block BOOL allowed = NO;
        NSHTTPURLResponse *ok = [[NSHTTPURLResponse alloc] initWithURL:donor.URL statusCode:200 HTTPVersion:@"HTTP/2.0" headerFields:nil];
        [service URLSession:sg_session dataTask:(NSURLSessionDataTask *)ending didReceiveResponse:ok completionHandler:^(NSURLSessionResponseDisposition choice) {
            allowed = choice == NSURLSessionResponseAllow;
        }];
        turn(0.1);
        CHECK(allowed && service.response.statusCode == 200);
        [service URLSession:sg_session dataTask:(NSURLSessionDataTask *)ending didReceiveData:[@"the donor's" dataUsingEncoding:NSUTF8StringEncoding]];
        [service URLSession:sg_session task:(NSURLSessionTask *)ending didCompleteWithError:nil];
        turn(0.2);
        CHECK([sg_view isEqualToString:kStars] && !service.body && !service.ended);
        sg_release();
        turn(0.2);
        CHECK(service.ended && !service.error && [service.page isEqualToString:kFull]);

        // With the switch off nothing is looked for, so nothing waits.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsFillWords: @NO} forName:NSArgumentDomain];
        SGPrefsChanged();
        play(YES, YES);
        service = [SPTDataLoaderService new];
        serve(service, task(@"a8"), 200);
        turn(0.2);
        CHECK(service.ended && [service.page isEqualToString:kStars] && !sg_asks);

        // The first source has another song's words: Spotify's page and the lyrics view get the next one's.
        NSString *right = [SGMadeUpSong() componentsJoinedByString:@"/"], *other = [SGMadeUpOtherSong() componentsJoinedByString:@"/"];
        sg_wrong = YES;
        play(NO, NO);
        service = [SPTDataLoaderService new];
        serve(service, task(@"w1"), 200);
        turn(0.3);
        CHECK(service.ended && [service.page isEqualToString:right] && [sg_view isEqualToString:right] && [SGLyricsCreditFor(@"w1") isEqualToString:@"NetEase"]);
        // They were shown before Spotify's reply, which puts its own up while the next source is out.
        play(NO, YES);
        SGLyricsFetch(@"w2", ^(SGLyricsResult *chain) { SGLyricsShow(@"w2", chain.provider, chain.karaokeLines); });
        turn(0.1);
        CHECK([sg_view isEqualToString:other]);
        service = [SPTDataLoaderService new];
        serve(service, task(@"w2"), 200);
        turn(0.1);
        CHECK([sg_view isEqualToString:right] && [SGLyricsCreditFor(@"w2") isEqualToString:@"Spotify"] && sg_release && !service.ended);
        sg_release();
        turn(0.3);
        CHECK(service.ended && [service.page isEqualToString:right] && [SGLyricsCreditFor(@"w2") isEqualToString:@"NetEase"]);
        sg_wrong = NO;

        // The DJ in a song's place (PlayerVoice.h) has the song's address, and says nothing of the song's lyrics.
        SPTPlayerTrack *song = [SPTPlayerTrack new];
        [song setValue:[NSURL URLWithString:@"spotify:track:0VjIjW4GlUZAMYd2vXMi3c"] forKey:@"URI"];
        [song setValue:@{@"is_narration": @"true", @"title": @"DJ"} forKey:@"metadata"];
        CHECK([song.metadata[@"title"] isEqualToString:@"DJ"] && SGLyricsSpotifyHas(@"0VjIjW4GlUZAMYd2vXMi3c") == -1);
        [song setValue:@{@"title": @"a song"} forKey:@"metadata"];
        CHECK(song.metadata && SGLyricsSpotifyHas(@"0VjIjW4GlUZAMYd2vXMi3c") == 0);

        printf("lyrics-reply: all checks passed\n");
    }
    return 0;
}
