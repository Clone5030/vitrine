// How often a song without lyrics is asked for: the tweak's own KaraokeSource.x with a reader of its lines, on the Mac.
// READER=line is LockScreenLyrics.x, READER=artwork is LyricsArtwork.x, and READER=inside asks from inside the
// notification that a look ended, as LiveActivity.x and LockScreenAddonLyrics.x do. The player, the sources and
// Spotify's server are this file's, so nothing plays and nothing leaves the Mac. Exits 1 on any failure.
#import <MediaPlayer/MediaPlayer.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Headers/SPTPlayer.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/AudioEffects/AudioEffectsPresets.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "Shared/LockScreenLyrics/LockScreenLyrics.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Shared/Player/NowPlayingExtras.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Sing/Sing.h"

static BOOL reader(NSString *name) { return [@(getenv("READER") ?: "") isEqualToString:name]; }

#pragma mark - the system, underneath

static NSDictionary *sg_system;   // what the system was last given

__attribute__((constructor)) static void underneath(void) {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{SGKeyLockScreenLyrics: @(reader(@"line"))}];
    Class center = MPNowPlayingInfoCenter.class;
    class_replaceMethod(center, @selector(setNowPlayingInfo:), imp_implementationWithBlock(^(id self, NSDictionary *info) { sg_system = info; }), "v@:@");
    class_replaceMethod(center, @selector(nowPlayingInfo), imp_implementationWithBlock(^(id self) { return sg_system; }), "@@:");
}

static NSDictionary *sg_artwork;
void SGNowPlayingSetExtras(NSString *owner, NSDictionary *extras, NSString *title) { sg_artwork = extras; }
NSNotificationName const SGNowPlayingCoverDidChangeNotification = @"SGNowPlayingCoverDidChange";
UIImage *SGNowPlayingCover(NSString *title, NSString **mark) { return nil; }   // no song here has a cover

#pragma mark - the player

@implementation SPTPlayerTrack {
@public
    NSString *_title, *_name;
    NSDictionary *_metadata;
}
- (NSDictionary *)metadata { return _metadata; }
- (NSString *)trackTitle { return _name ?: _title; }
- (NSString *)artistName { return @"Artist"; }
- (id)URI { return [@"spotify:track:" stringByAppendingString:_title]; }
@end

@implementation SPTPlayerState {
@public
    SPTPlayerTrack *_track;
    CFAbsoluteTime _since;
    NSArray *_future;
}
- (NSArray *)future { return _future; }
- (SPTPlayerTrack *)track { return _track; }
- (BOOL)isPaused { return NO; }
- (double)position { return CFAbsoluteTimeGetCurrent() - _since; }
- (double)playbackSpeed { return 1; }
- (double)duration { return 200; }
@end

// KaraokeSource.x hooks this one's -state, and the loader's callbacks below.
@interface SPTEsperantoPlayer : NSObject
@end
static SPTPlayerState *sg_state;
@implementation SPTEsperantoPlayer
- (SPTPlayerState *)state { return sg_state; }
@end

static NSMutableArray<id<SGPlayerStateObserver>> *sg_observers;
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {
    if (!sg_observers) sg_observers = [NSMutableArray array];
    [sg_observers addObject:observer];
}
id SGPlayer(void) { return nil; }
SPTPlayerState *SGPlayerState(void) { return sg_state; }
NSString *SGURIString(id uri) { return uri; }

#pragma mark - the sources and Spotify's server

static NSInteger sg_asked;                       // looks at the sources
static NSArray<SGKaraokeLine *> *sg_answer;      // what they have, nil for nothing

@implementation SGLyricsResult
@end
@implementation SGLyricsQuery
@end

// Comes back later on the main queue, as LyricsSources.m does with an answer it kept.
void SGLyricsFetch(NSString *track, void (^done)(SGLyricsResult *result)) {
    sg_asked++;
    dispatch_async(dispatch_get_main_queue(), ^{
        SGLyricsResult *result = sg_answer ? [SGLyricsResult new] : nil;
        result.karaokeLines = sg_answer;
        done(result);
    });
}

static NSInteger sg_spotifyAsked;
static BOOL sg_spotifyHasNone;
// Every request of the process ends here.
@interface HarnessServer : NSURLProtocol
@end
@implementation HarnessServer
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    dispatch_async(dispatch_get_main_queue(), ^{ sg_spotifyAsked++; });
    if (sg_spotifyHasNone) {
        [self.client URLProtocol:self didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:404 HTTPVersion:nil headerFields:nil]
              cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        [self.client URLProtocolDidFinishLoading:self];
        return;
    }
    NSMutableArray *lines = [NSMutableArray array];
    for (NSInteger i = 0; i < 40; i++) [lines addObject:@{@"startTimeMs": [@(i * 1000) stringValue], @"words": @"la la la la"}];
    NSData *body = [NSJSONSerialization dataWithJSONObject:@{@"lyrics": @{@"syncType": @"LINE_SYNCED", @"lines": lines}} options:0 error:nil];
    [self.client URLProtocol:self didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:200 HTTPVersion:nil headerFields:nil]
          cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:body];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end

@interface SPTDataLoaderService : NSObject
@end
@implementation SPTDataLoaderService
- (void)URLSession:(NSURLSession *)session dataTask:(id)task didReceiveData:(NSData *)data {}
- (void)URLSession:(NSURLSession *)session task:(id)task didCompleteWithError:(NSError *)error {}
@end
@interface HarnessTask : NSObject
@property (nonatomic, strong) NSURLRequest *currentRequest;
@end
@implementation HarnessTask
@end

// Spotify's first request of the launch: from here on there is something to ask its server with.
static void spotifyAsks(void) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://spclient.invalid/other"]];
    [request setValue:@"harness" forHTTPHeaderField:@"authorization"];
    HarnessTask *task = [HarnessTask new];
    task.currentRequest = request;
    [[SPTDataLoaderService new] URLSession:NSURLSession.sharedSession dataTask:(id)task didReceiveData:NSData.data];
}

#pragma mark - what the rest of the tweak says

NSNotificationName const SGLocalFileEditsDidChangeNotification = @"harness.edits", SGImportedLRCDidChangeNotification = @"harness.lrc";
NSString *const SGLyricsOwnRequestKey = @"harness.own";
BOOL SGLyricsEnabled(void) { return YES; }
BOOL SGRedesignedUI(void) { return NO; }
SGLockArtwork SGLockScreenArtwork(void) { return reader(@"artwork") ? SGLockArtworkLyrics : SGLockArtworkOff; }
BOOL SGLockCoverLyricsWanted(void) { return NO; }
BOOL SGLockCoverLyricsPicked(void) { return NO; }
void SGLockMotionShowPlain(BOOL plain) {}
CGFloat SGMotionPixels(void) { return 320; }
BOOL SGLocalFileIs(NSString *uri) { return NO; }
NSDictionary<NSString *, id> *SGLocalFileInfo(NSString *uri) { return nil; }
NSString *SGLocalFileLyricsKey(NSString *uri) { return nil; }
SGLyricsResult *SGImportedLRCFor(NSString *track, NSString *title, NSString *artist) { return nil; }
SGLyricsProvider *SGLyricsProviderFor(NSString *key) { return nil; }
void SGLyricsPrefetch(NSString *track) {}
static NSMutableArray<NSString *> *sg_ahead;   // the songs up next that were asked for
void SGLyricsPrefetchNext(NSString *track) { [sg_ahead addObject:track]; }
static NSMutableArray<NSString *> *sg_playing;   // the names the sources were told the track plays under
void SGLyricsPlaying(NSString *trackID, SPTPlayerTrack *track) {
    if (!sg_playing) sg_playing = [NSMutableArray array];
    [sg_playing addObject:track.trackTitle];
}
void SGLyricsNoteTrackNames(NSString *track, NSString *title, NSString *artist) {}
// The sources are sure of "none" for the songs named so, until they let that go, and could not say for any other.
static BOOL sg_noneLetGo;
id SGLyricsKeptAnswer(NSString *track) { return !sg_noneLetGo && [track hasPrefix:@"surely none"] ? NSNull.null : nil; }
void SGLyricsRestoreKept(NSString *track, id kept) {}
void SGLyricsCacheDropNone(NSString *track) {}
void SGLyricsNoteSpotifyLines(NSString *track, NSArray<SGKaraokeLine *> *lines, void (^then)(void)) { if (then) then(); }
static BOOL sg_fetching;   // the sources are still out
BOOL SGLyricsFetching(NSString *track) { return sg_fetching; }
void SGLyricsSetCredit(NSString *track, NSString *credit) {}
void SGLyricsNotesEmptied(void) {}
BOOL SGLyricsReplyFailed(NSURLResponse *response, NSError *error) { return error != nil; }
NSString *SGLyricsTranslationLanguage(void) { return nil; }
void SGLyricsSyncSavedTranslationOnce(NSString *track, NSArray<SGKaraokeLine *> *lines) {}
void SGMusixmatchTranslations(NSString *track, NSString *language, void (^done)(NSDictionary<NSString *, NSString *> *byLine)) {}
NSArray<SGKaraokeLine *> *SGMusixmatchTranslatedLines(NSArray<SGKaraokeLine *> *lines, NSDictionary<NSString *, NSString *> *byLine) { return nil; }
BOOL SGPixieOfflineLyricsOn(void) { return NO; }
BOOL SGPixieSavedLines(NSString *track, void (^done)(NSArray<SGKaraokeLine *> *lines, NSString *provider)) { return NO; }
BOOL SGSingOn(void) { return NO; }
double SGSingHeldLead(void) { return 0; }
double SGSingLeadOf(SPTPlayerState *state) { return 0; }
static NSString *sg_output;
NSString *SGAutoEqOutputUID(void) { return sg_output; }
NSString *SGAutoEqOutputName(void) { return sg_output; }

#pragma mark - checks

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("  %s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    fflush(stdout);
    if (!ok) failures++;
}

static void pass(NSTimeInterval seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }

// Runs until `done`, for what comes as soon as it can: 2 s at most, well under the 5 s after which a reader looks again.
static void until(BOOL (^done)(void)) {
    for (int i = 0; i < 200 && !done(); i++) pass(0.01);
}

static NSArray<SGKaraokeLine *> *song(void) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (NSInteger i = 0; i < 40; i++) {
        [starts addObject:@(i * 1000)];
        [texts addObject:[NSString stringWithFormat:@"la %ld la la", (long)i]];
    }
    return SGKaraokeEstimatedLines(starts, texts);
}

// The player reports the track playing again, as another object, under a name of its own.
static void reports(NSString *title, NSString *name) {
    SPTPlayerTrack *track = [SPTPlayerTrack new];
    track->_title = title;
    track->_name = name;
    SPTPlayerState *state = [SPTPlayerState new];
    state->_track = track;
    state->_since = CFAbsoluteTimeGetCurrent();
    sg_state = state;
    [[SPTEsperantoPlayer new] state];
}

static void play(NSString *title) {
    SPTPlayerTrack *track = [SPTPlayerTrack new];
    track->_title = title;
    SPTPlayerState *state = [SPTPlayerState new];
    state->_track = track;
    state->_since = CFAbsoluteTimeGetCurrent();
    sg_state = state;
    sg_asked = 0;
    sg_answer = nil;
    [[SPTEsperantoPlayer new] state];
    for (id<SGPlayerStateObserver> observer in sg_observers) [observer playerStateDidChange:state];
    MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo = @{MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: @"Artist",
        MPNowPlayingInfoPropertyElapsedPlaybackTime: @0, MPNowPlayingInfoPropertyPlaybackRate: @1};
    if (reader(@"inside")) SGKaraokeRequestLyrics(title);
}

// The reader has the song's lines on the lock screen.
static BOOL shown(void) {
    if (reader(@"line")) return [sg_system[MPMediaItemPropertyArtist] hasPrefix:@"la"];
    if (reader(@"artwork")) return sg_artwork != nil;
    return SGKaraokeLinesForTrack(SGKaraokePlayingTrack()).count > 0;
}

static void playOn(NSString *output) {
    sg_output = output;
    [NSNotificationCenter.defaultCenter postNotificationName:SGAutoEqOutputsChangedNotification object:nil];
}

static BOOL sg_lowPower;

// The song up next is asked for 3 s into the one playing and once that one's own search is over. Not for a song skipped before
// that, and not on Low Power Mode.
static void checkNext(void) {
    Method power = class_getInstanceMethod(object_getClass(NSProcessInfo.processInfo), @selector(isLowPowerModeEnabled));
    method_setImplementation(power, imp_implementationWithBlock(^BOOL(id info) { return sg_lowPower; }));
    sg_ahead = [NSMutableArray array];
    void (^playBefore)(NSString *, NSString *) = ^(NSString *title, NSString *next) {
        SPTPlayerTrack *follows = [SPTPlayerTrack new];
        follows->_title = next;
        play(title);
        sg_state->_future = @[follows];
    };
    playBefore(@"n1", @"n2");
    pass(1);
    playBefore(@"n2", @"n3");
    pass(2.5);
    check(!sg_ahead.count, @"the song up next is not asked for at once, nor after a skip");
    pass(1);
    check([sg_ahead isEqualToArray:@[@"n3"]], @"it is after 3 s of the song playing, once");
    [sg_ahead removeAllObjects];
    sg_lowPower = YES;
    playBefore(@"n4", @"n5");
    pass(3.3);
    check(!sg_ahead.count, @"not on Low Power Mode");
    sg_lowPower = NO;
    sg_fetching = YES;
    playBefore(@"n6", @"n7");
    sg_asked = 0;
    pass(3.3);
    check(sg_asked >= 1 && [sg_ahead isEqualToArray:@[@"n7"]], @"with the sources still out it joins their search and follows it");
    sg_fetching = NO;
}

// The headphones have a delay of their own, a second, and the speaker the general 100 ms.
static void checkOutputs(void) {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyLyricsOutputDelays];
    SGSetInt(SGKeyLyricsDelay, 100);
    playOn(@"speaker");
    check(SGKaraokeDelayMs() == 100, @"an output without a delay of its own has the general one");
    playOn(@"headphones");
    SGLyricsSetOutputDelayMs(1000);
    SGLyricsSetTrackOffsetMs(@"output", 50);
    play(@"output");
    sg_answer = song();
    check(SGKaraokeDelayMs() == 1050, @"one with it has that, and the song's offset on top");
    pass(2.3);
    NSString *late = sg_system[MPMediaItemPropertyArtist];
    playOn(@"speaker");
    pass(0.1);
    NSString *general = sg_system[MPMediaItemPropertyArtist];
    playOn(@"headphones");
    pass(0.1);
    NSString *again = sg_system[MPMediaItemPropertyArtist];
    if (reader(@"line")) check([late hasPrefix:@"la 1 "] && [general hasPrefix:@"la 2 "] && [again hasPrefix:@"la 1 "],
                               @"the line follows a change of output at once, both ways");
    SGLyricsSetOutputDelayMs(-1);
    check(SGKaraokeDelayMs() == 150 && !SGKeptFor(SGKeyLyricsOutputDelays, @"headphones"), @"forgotten, it has the general one again");
    SGLyricsSetTrackOffsetMs(@"output", 0);
    SGSetInt(SGKeyLyricsDelay, 0);
}

// Neither the sources nor Spotify had lines. A source that could not say has the song asked for again after a pause; a
// sure "none" has not. And timed lines of Spotify's that were kept while the sources were out stand over plain text.
static void checkUnsure(void) {
    sg_spotifyHasNone = YES;
    play(@"unsure");
    pass(1);
    SGKaraokeRequestLyrics(@"unsure");
    check(sg_asked == 1, [NSString stringWithFormat:@"after a source could not say, not asked again at once: %ld", (long)sg_asked]);
    SGKaraokeRequestLyrics(@"surely none");
    pass(10);
    sg_asked = 0;
    sg_answer = song();
    SGKaraokeRequestLyrics(@"surely none");
    check(sg_asked == 0, @"a song that surely has none is not asked for again");
    SGKaraokeRequestLyrics(@"unsure");
    until(^{ return shown(); });
    check(sg_asked == 1 && shown(), @"one that a source could not say for is, after 10 s");
    SGKaraokeKeepLines(@"timed", song());   // in once the look below is out, before its answer
    play(@"timed");
    sg_answer = SGKaraokeStaticLines(@[@"la", @"la"]);
    pass(0.5);
    check(SGKaraokeLinesTiming(SGKaraokeLinesForTrack(@"timed")) == SGKaraokeTimingLine && !SGKaraokeLooking(@"timed"),
          @"plain text of the sources does not replace timed lines kept meanwhile");
    sg_spotifyHasNone = NO;
}

// A setting changed: the lines kept go, but for the ones picked, and the song playing alone is asked for again.
static void checkAskAll(void) {
    play(@"other");
    sg_answer = song();
    SGKaraokeRequestLyrics(@"other");
    SGKaraokeRequestLyrics(@"picked");
    until(^{ return (BOOL)(SGKaraokeLinesForTrack(@"other") && SGKaraokeLinesForTrack(@"picked")); });
    play(@"now");
    sg_answer = song();
    SGKaraokeRequestLyrics(@"now");
    until(^{ return (BOOL)(SGKaraokeLinesForTrack(@"now") != nil); });
    sg_asked = 0;
    NSArray<SGKaraokeLine *> *before = SGKaraokeLinesForTrack(@"now");
    sg_answer = song();
    SGKaraokeAskAllAgain([NSSet setWithObject:@"picked"]);
    check(before && !SGKaraokeLinesForTrack(@"now") && !SGKaraokeLinesForTrack(@"other") && SGKaraokeLinesForTrack(@"picked"),
          @"after a change of setting only the picked lines stay");
    until(^{ return (BOOL)(SGKaraokeLinesForTrack(@"now") != nil); });
    pass(0.3);   // no other look follows
    check(sg_asked == 1 && SGKaraokeLinesForTrack(@"now") && SGKaraokeLinesForTrack(@"now") != before && !SGKaraokeLinesForTrack(@"other"),
          [NSString stringWithFormat:@"and the song playing alone is asked for again: %ld looks", (long)sg_asked]);

    // One found to have none is asked for again only once the sources let that answer go, as their order changes.
    sg_spotifyHasNone = YES;
    sg_answer = nil;
    SGKaraokeRequestLyrics(@"surely none, too");
    pass(1);
    sg_asked = 0;
    SGKaraokeAskAllAgain(nil);
    SGKaraokeRequestLyrics(@"surely none, too");
    check(sg_asked == 1, [NSString stringWithFormat:@"a song without lyrics stays so while the sources say it: %ld looks", (long)sg_asked]);
    sg_noneLetGo = YES;
    pass(1);
    sg_asked = 0;
    SGKaraokeAskAllAgain(nil);
    SGKaraokeRequestLyrics(@"surely none, too");
    check(sg_asked == 2, [NSString stringWithFormat:@"and is asked for again once they do not: %ld looks", (long)sg_asked]);
    sg_noneLetGo = sg_spotifyHasNone = NO;
}

static void playVideo(NSString *name, NSString *length) {
    SPTPlayerTrack *video = [SPTPlayerTrack new];
    video->_title = name;
    video->_metadata = @{@"media.type": @"video", @"duration": length, @"requested_uri": [@"spotify:track:" stringByAppendingString:name],
                         @"audio_association": @"spotify:track:song"};
    SPTPlayerState *state = [SPTPlayerState new];
    state->_track = video;
    sg_state = state;
    sg_answer = nil;
    [[SPTEsperantoPlayer new] state];
    pass(0.3);
}

// A music video that nothing has lyrics for has its song's: with their times when the two are as long, without them when
// they are not. Lines of the video's own stand over those.
static void checkVideo(void) {
    sg_spotifyHasNone = YES;
    SPTPlayerTrack *audio = [SPTPlayerTrack new];
    audio->_title = @"song";
    audio->_metadata = @{@"media.type": @"audio", @"duration": @"200000"};
    SGKaraokeRememberTrack(audio, @"song");
    SGKaraokeKeepLines(@"song", song());
    pass(0.1);
    for (NSString *length in @[@"201000", @"217000"]) {
        NSString *name = [@"video of " stringByAppendingString:length];
        playVideo(name, length);
        NSArray<SGKaraokeLine *> *lines = SGKaraokeLinesForTrack(name);
        BOOL timed = SGKaraokeLinesTiming(lines) != SGKaraokeTimingNone;
        check(lines.count == 40 && [SGKaraokeLinesTrack(name) isEqualToString:@"song"] && timed == [length isEqualToString:@"201000"] && lines == SGKaraokeLinesForTrack(name),
              [NSString stringWithFormat:@"a %@ ms has the lines of its song of 200000 ms, %@", name, timed ? @"timed" : @"untimed"]);
    }
    NSArray<SGKaraokeLine *> *own = song();
    SGKaraokeKeepLines(@"video of 217000", own);
    pass(0.1);
    check(SGKaraokeLinesForTrack(@"video of 217000") == own && [SGKaraokeLinesTrack(@"video of 217000") isEqualToString:@"video of 217000"], @"and its own once they come");
    // Asked again, as after a change of the sources' order: the song's are asked for though the video plays.
    SGKaraokeAskAllAgain(nil);
    sg_answer = song();
    until(^{ return (BOOL)(SGKaraokeLinesForTrack(@"song") != nil); });
    check(SGKaraokeLinesForTrack(@"song") != nil, @"the song's lines are asked for again while its video plays");
    // Spotify's own for a video have no times, and do not take the place of times that fit.
    playVideo(@"video of 201000", @"201000");
    SGKaraokeKeepLines(@"video of 201000", SGKaraokeStaticLines(@[@"la", @"la"]));
    pass(0.1);
    check(SGKaraokeLinesTiming(SGKaraokeLinesForTrack(@"video of 201000")) == SGKaraokeTimingLine, @"untimed lines of the video's own leave the song's timed ones");
    sg_spotifyHasNone = NO;
}

// "In place of original" on: the artwork's lines are in Latin letters, the one showing at once.
static void checkLatin(void) {
    static NSString *line, *next;
    Class shownLine = NSClassFromString(@"SGLockLine");
    for (NSString *name in @[@"setLine:", @"setNext:"]) {
        Method method = class_getInstanceMethod(shownLine, NSSelectorFromString(name));
        void (*original)(id, SEL, NSString *) = (void *)method_getImplementation(method);
        BOOL first = [name isEqualToString:@"setLine:"];
        method_setImplementation(method, imp_implementationWithBlock(^(id self, NSString *text) {
            if (first) line = text;
            else next = text;
            original(self, NSSelectorFromString(name), text);
        }));
    }
    BOOL (^latin)(NSString *) = ^BOOL(NSString *text) { return text.length && [text canBeConvertedToEncoding:NSISOLatin1StringEncoding]; };
    play(@"kana");
    sg_answer = SGKaraokeEstimatedLines(@[@0, @60000, @120000], @[@"よるの ふね", @"うみの そら", @"まちの ひ"]);
    until(^{ return (BOOL)(line != nil); });
    check(line && !latin(line) && !latin(next), @"a Japanese song's artwork has its own script");
    line = next = nil;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGKeyLyricsRomanised];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGKeyLyricsRomanisedReplace];
    until(^{ return latin(line); });
    check(latin(line) && latin(next), @"and Latin letters at once with In place of original on");
    for (NSString *key in @[SGKeyLyricsRomanised, SGKeyLyricsRomanisedReplace]) [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
}

int main(void) {
    @autoreleasepool {
        printf("%s\n", getenv("READER"));
        [NSURLProtocol registerClass:HarnessServer.class];
        SPTEsperantoPlayer *player = [SPTEsperantoPlayer new];
        [player state];
        if (SGKaraokePlayer() != player) {
            printf("  KaraokeSource.x did not catch the player\n");
            return 1;
        }
        if (reader(@"inside")) {
            [NSNotificationCenter.defaultCenter addObserverForName:SGKaraokeLinesKeptNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
                NSString *track = SGKaraokePlayingTrack();
                if (!SGKaraokeLinesForTrack(track) && !SGKaraokeLooking(track)) SGKaraokeRequestLyrics(track);
            }];
        }
        BOOL again = !reader(@"inside");   // whether the reader looks again by itself

        play(@"none");
        pass(2);
        check(sg_asked == 1, [NSString stringWithFormat:@"a song without lyrics is asked for once at first: %ld in 2 s", (long)sg_asked]);
        pass(4);
        check(sg_asked == (again ? 2 : 1), [NSString stringWithFormat:@"%@: %ld in 6 s", again ? @"and once more after 5 s" : @"and not again unasked", (long)sg_asked]);

        if (again) {
            play(@"back");
            pass(1);
            sg_answer = song();
            pass(3);
            until(^{ return shown(); });
            check(shown(), [NSString stringWithFormat:@"lines the sources have by the next look are shown: %ld looks", (long)sg_asked]);
        }

        play(@"late");
        pass(0.5);
        BOOL before = shown();
        SGKaraokeKeepLines(@"late", song());
        pass(0.1);   // well under the 5 s of the next look
        check(!before && shown(), @"lines that come in between looks are shown at once");

        play(@"headers");
        pass(0.5);
        before = shown();
        spotifyAsks();
        until(^{ return shown(); });
        check(!before && shown() && sg_spotifyAsked == 1,
              [NSString stringWithFormat:@"Spotify is asked as soon as it can be, and its lines are shown: %ld requests", (long)sg_spotifyAsked]);
        [sg_playing removeAllObjects];
        reports(@"headers", @"headers");
        reports(@"headers", @"another name");
        reports(@"headers", @"another name");
        check([sg_playing isEqualToArray:@[@"another name"]] && [SGKaraokeTrackFor(@"headers").trackTitle isEqualToString:@"another name"],
              @"a name the player gives the track playing later is passed on, once");
        SPTPlayerTrack *listed = [SPTPlayerTrack new];
        listed->_title = @"headers";
        SGKaraokeRememberTrack(listed, @"headers");
        check([SGKaraokeTrackFor(@"headers").trackTitle isEqualToString:@"another name"],
              @"a list's copy of the track playing does not take that name away");
        if (!again) checkUnsure();
        if (!again) checkVideo();
        checkAskAll();
        checkOutputs();
        if (!again) checkNext();
        if (reader(@"artwork")) checkLatin();
    }
    printf(failures ? "  FAILED: %d\n" : "  all passed\n", failures);
    return failures ? 1 : 0;
}
