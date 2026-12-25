// Checks the walk down the sources' order and a source picked from the player's ⋯ (LyricsSources.m,
// LyricsPick.m) without the phone or the network: every source is answered here, by key, so a walk, a pick,
// a later walk with the pick's request failing or answering nothing, a pick landing while the walk runs, and
// Automatic after each can be driven on the Mac. Exits non-zero on the first wrong answer.
#import "../lyrics-words/songs.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Settings/SGSourcesPage.h"
#import "Settings/SGPageStyle.h"
#import "Settings/SGModPage.h"
#import "Core/SGFlagForce.h"
#import "Core/SGPrefs.h"
#import "Headers/SPTPlayer.h"

NSString *SGL(NSString *english) { return english; }

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

// What the walk and the pick reach outside themselves for. Every track is a named local file, so the sources
// that search by name are asked at once.
NSString *const SGSpicyLyricsKey = @"spicylyrics";
NSString *const SGImportedLRCKey = @"importedLRC";
NSString *SGImportedLyricsLinkFor(NSString *track) { return nil; }
NSString *SGSpicyLyricsStatus(void) { return nil; }
BOOL SGLocalFileIs(NSString *uri) { return NO; }
static NSInteger sg_length = 200;
// A track Spotify's player has, with what its metadata says of explicit: @"true", @"false", or @"" for a mark left out.
static NSMutableDictionary<NSString *, NSString *> *sg_marks;
NSDictionary<NSString *, id> *SGLocalFileInfo(NSString *uri) { return sg_marks[uri] ? nil : @{@"title": @"a", @"artist": @"b", @"seconds": @(sg_length)}; }
BOOL SGLyricsStandAsideForEevee(void) { return NO; }
void SGRegisterFlagForcer(BOOL beatsOverride, SGFlagForcer atLaunch, SGFlagForcer locked) {}
UIViewController *SGTopController(void) { return nil; }
void SGPresentDark(UIViewController *controller) {}
SGModRow *SGStatActionRow(NSString *title, NSString *subtitle, NSString *(^value)(void), void (^action)(void)) { return nil; }
SGModRow *SGFormerly(SGModRow *row, NSString *name) { return row; }
SGModRow *SGWithStyle(SGModRow *row, SGActionStyle style) { return row; }
void SGLyricsCacheUseFolder(NSURL *folder);
static NSMutableArray<NSString *> *sg_forgotten;
static BOOL sg_quiet;
BOOL SGMusixmatchQuiet(void) { return sg_quiet; }
void SGMusixmatchForget(NSString *trackID) { [sg_forgotten addObject:trackID]; }
void SGSpicyLyricsForget(NSString *trackID) {}
void SGAMLLForget(NSString *trackID) {}
static BOOL sg_spicyKey, sg_spicyRefused;
BOOL SGSpicyLyricsKeySet(void) { return sg_spicyKey; }
BOOL SGSpicyLyricsRefused(void) { return sg_spicyRefused; }
UIViewController *SGSourcesPageMake(NSString *title, NSString *note, NSArray<SGSource *> *all,
                                    NSArray<NSString *> *(^order)(void), void (^setOrder)(NSArray<NSString *> *keys)) { return nil; }
@implementation SGSource
+ (instancetype)sourceWithKey:(NSString *)key name:(NSString *)name detail:(NSString *)detail { return nil; }
@end

// The lyrics view: the lines kept for each track, NSNull once kept as none, and the tracks asked for again.
static NSMutableDictionary<NSString *, id> *sg_shown;
static NSMutableArray<NSString *> *sg_askedAgain;
void SGKaraokeKeepLines(NSString *track, NSArray<SGKaraokeLine *> *lines) { sg_shown[track] = lines ?: NSNull.null; }
NSString *SGKaraokeLinesTrack(NSString *track) { return track; }
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *track) {
    id lines = sg_shown[track];
    return lines == NSNull.null ? nil : lines;
}
void SGKaraokeTakeWords(NSString *track, NSArray<SGKaraokeLine *> *from, NSArray<SGKaraokeLine *> *to) {
    NSArray<SGKaraokeLine *> *taken = SGKaraokeLinesTakingWords(SGKaraokeLinesForTrack(track), from, to);
    if (taken) sg_shown[track] = taken;
}
static NSString *sg_playing;
NSString *SGKaraokePlayingTrack(void) { return sg_playing; }
BOOL SGKaraokeLooking(NSString *track) { return NO; }
void SGKaraokeAskAgain(NSString *track) {
    [sg_askedAgain addObject:track];
    [sg_shown removeObjectForKey:track];
}

void SGKaraokeAskAllAgain(NSSet<NSString *> *but) {
    for (NSString *track in sg_shown.allKeys) if (![but containsObject:track]) SGKaraokeAskAgain(track);
}

// The sources, answered by key: a fresh result each ask, nil for none. One key may be held until release()
// runs, for what lands while the walk waits on it. Every ask is listed as "key:track".
typedef SGLyricsResult *(^SGAnswer)(void);
static NSMutableDictionary<NSString *, SGAnswer> *sg_answers;
static NSMutableArray<NSString *> *sg_asked;
static NSString *sg_held;
static NSURL *sg_savedIn;
static void (^sg_release)(void);
// The keys that hang, and by key what lets each answer after all. How long the others take, and the most asked at once.
static NSMutableSet<NSString *> *sg_hung;
static NSMutableDictionary<NSString *, void (^)(void)> *sg_out;
static NSTimeInterval sg_takes;
static NSUInteger sg_nowOut, sg_mostOut;

// By key, what a source has while it asks on for a finer answer.
static NSMutableDictionary<NSString *, SGAnswer> *sg_soFar;

static void answer(NSString *key, SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    [sg_asked addObject:[NSString stringWithFormat:@"%@:%@", key, query.trackID]];
    if (sg_soFar[key] && query.soFar) query.soFar(sg_soFar[key]());
    void (^now)(void) = ^{
        SGAnswer answer = sg_answers[key];
        done(answer ? answer() : nil);
    };
    if ([key isEqualToString:sg_held]) sg_release = now;
    else if ([sg_hung containsObject:key]) sg_out[key] = now;
    else if (sg_takes) {
        sg_mostOut = MAX(sg_mostOut, ++sg_nowOut);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sg_takes * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            sg_nowOut--;
            now();
        });
    } else now();
}
#define ASK(name, key) SGLyricsAsk name = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) { answer(key, query, done); };
ASK(SGBiniLyricsAsk, @"binilyrics")
ASK(SGAMLLAsk, @"amll")
ASK(SGMusixmatchAsk, @"musixmatch")
ASK(SGUnisonAsk, @"unison")
ASK(SGNetEaseAsk, @"netease")
ASK(SGLrcLibAsk, @"lrclib")
ASK(SGLrcLibCopiesAsk, @"lrclib copies")
ASK(SGSpicyLyricsAsk, @"spicylyrics")
ASK(SGQQMusicAsk, @"qqmusic")
ASK(SGKuGouAsk, @"kugou")
ASK(SGPetitLyricsAsk, @"petitlyrics")
ASK(SGImportedLRCAsk, @"importedLRC")
ASK(SGGeniusAsk, @"genius")

// The track as the player reports it: the harness's own names are "a" by "b", 200 s (SGLocalFileInfo above).
@interface SGFakeTrack : NSObject
@property (nonatomic, copy) NSString *trackTitle, *artistName;
@property (nonatomic, copy) NSDictionary *metadata;
@end
@implementation SGFakeTrack
@end
SPTPlayerTrack *SGKaraokeTrackFor(NSString *trackID) {
    NSString *mark = sg_marks[trackID];
    if (!mark) return nil;
    SGFakeTrack *track = [SGFakeTrack new];
    track.trackTitle = @"a";
    track.artistName = @"b";
    track.metadata = mark.length ? @{@"duration": @"200000", @"is_explicit": mark} : @{@"duration": @"200000"};
    return (SPTPlayerTrack *)track;
}
static void plays(NSString *track, NSString *title, NSString *artist, NSInteger seconds) {
    SGFakeTrack *playing = [SGFakeTrack new];
    playing.trackTitle = title;
    playing.artistName = artist;
    playing.metadata = @{@"duration": @(seconds * 1000).stringValue};
    SGLyricsPlaying(track, (SPTPlayerTrack *)playing);
}
// Long enough for the names to be taken for the track's own (kNamesSettle).
// The source that is out answers. Its words are read off the main queue before the walk has it.
static void comesIn(NSString *key) {
    sg_out[key]();
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];
}

static void settle(void) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]]; }

// Two lines, timed by the line or not at all, with the page's text made from them as a source would.
static SGAnswer lines(BOOL timed) {
    return ^SGLyricsResult *{
        SGLyricsResult *result = [SGLyricsResult new];
        result.karaokeLines = timed ? SGKaraokeEstimatedLines(@[@1000, @2000], @[@"a", @"b"]) : SGKaraokeStaticLines(@[@"a", @"b"]);
        result.synced = timed;
        NSArray<NSNumber *> *starts;
        NSArray<NSString *> *texts;
        SGLyricsPageLines(result.karaokeLines, &starts, &texts);
        result.starts = starts;
        result.texts = texts;
        return result;
    };
}

// A source with these lines, 1 s apart, timed or not, under its own name.
static SGAnswer saying(NSString *provider, BOOL timed, NSArray<NSString *> *said) {
    return ^SGLyricsResult *{
        SGLyricsResult *result = [SGLyricsResult new];
        NSMutableArray<NSNumber *> *at = [NSMutableArray array];
        for (NSUInteger i = 0; i < said.count; i++) [at addObject:@(1000 * (i + 1))];
        result.karaokeLines = timed ? SGKaraokeEstimatedLines(at, said) : SGKaraokeStaticLines(said);
        result.synced = timed;
        result.provider = provider;
        NSArray<NSNumber *> *starts;
        NSArray<NSString *> *texts;
        SGLyricsPageLines(result.karaokeLines, &starts, &texts);
        result.starts = starts;
        result.texts = texts;
        return result;
    };
}

// The lines as one text, to compare.
static NSString *shownText(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) [texts addObject:SGKaraokeLineText(line)];
    return [texts componentsJoinedByString:@"/"];
}

// A request lost on the way: counted as every source's are, so the walk knows nothing was not no lyrics.
static SGAnswer failing(void) {
    return ^SGLyricsResult *{
        SGLyricsNoteReply(nil, [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil]);
        return nil;
    };
}

static void pump(BOOL (^until)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!until() && deadline.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    CHECK(until());
}

static SGLyricsResult *fetch(NSString *track) {
    __block BOOL answered = NO;
    __block SGLyricsResult *got = nil;
    SGLyricsFetch(track, ^(SGLyricsResult *result) {
        got = result;
        answered = YES;
    });
    pump(^BOOL { return answered; });
    return got;
}

static NSDictionary<NSString *, SGLyricsResult *> *offers(NSString *track) {
    __block NSDictionary<NSString *, SGLyricsResult *> *got = nil;
    SGLyricsOffers(track, 0, ^(NSDictionary<NSString *, SGLyricsResult *> *offered) { got = offered; });
    pump(^BOOL { return got != nil; });
    return got;
}

// The track fetched and shown, as the lyrics view shows it, and the words waited for. The lines it was handed first
// come back.
static NSString *play(NSString *track) {
    __block NSString *first = nil;
    __block BOOL filled = NO;
    SGLyricsFetch(track, ^(SGLyricsResult *result) {
        first = shownText(result.karaokeLines);
        sg_shown[track] = result.karaokeLines ?: NSNull.null;
    });
    SGLyricsFetchFilled(track, ^(SGLyricsResult *result) { filled = YES; });
    pump(^BOOL { return filled; });
    return first;
}

// The sources in the order, and the switch for the starred words.
static void order(NSArray<NSString *> *keys, BOOL fillWords) {
    [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: keys, SGKeyLyricsFillWords: @(fillWords)} forName:NSArgumentDomain];
    SGPrefsChanged();
}

// Waits for every save queued so far, each of which may delete the files read longest ago: a read is queued behind them.
static SGLyricsResult *readSaved(NSString *track) {
    __block BOOL read = NO;
    __block SGLyricsResult *got = nil;
    SGLyricsCacheRead(track, @"x", ^(SGLyricsResult *result, BOOL expired) {
        got = result;
        read = YES;
    });
    pump(^BOOL { return read; });
    return got;
}

static void drain(void) {
    readSaved(@"none");
}

// The walk keeps its answers for 40 tracks and then forgets them all: 40 other tracks walked forget the ones
// before. The same 40 picked forget what Automatic puts back for the ones before.
static NSUInteger sg_others;
static void walkOthers(BOOL picked) {
    sg_answers[@"musixmatch"] = lines(YES);
    for (NSUInteger i = 0; i < 40; i++) {
        NSString *track = [NSString stringWithFormat:@"other%lu", (unsigned long)++sg_others];
        if (!picked) {
            fetch(track);
            continue;
        }
        offers(track);
        SGLyricsChooseSource(track, @"musixmatch");
    }
}

static void spotifySays(NSString *track, NSArray<NSString *> *texts) {
    __block BOOL looked = NO;
    SGLyricsNoteSpotifyLines(track, saying(@"Spotify", NO, texts)().karaokeLines, ^{ looked = YES; });
    pump(^BOOL { return looked; });
}

// The source whose lyrics are saved for the track under the order of these checks.
static NSString *savedFrom(NSString *track) {
    __block BOOL read = NO;
    __block NSString *provider = nil;
    SGLyricsCacheRead(track, @"musixmatch,lrclib,netease,genius", ^(SGLyricsResult *result, BOOL expired) {
        provider = result.provider;
        read = YES;
    });
    pump(^BOOL { return read; });
    return provider;
}

// In Lyrics Source a source that could not say is told from one without the song, and is asked again as the list opens.
static void checkUnanswered(void) {
    order(@[@"musixmatch", @"lrclib", @"netease", @"genius"], NO);
    sg_answers[@"lrclib"] = lines(YES);
    sg_answers[@"netease"] = sg_answers[@"genius"] = nil;
    NSString *(^why)(NSString *) = ^(NSString *track) { return [[SGLyricsOffersUnanswered(track).allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","]; };
    NSUInteger number = 0;
    NSArray<SGAnswer> *unsure = @[
        ^SGLyricsResult *{ SGLyricsNoteReply(nil, [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:@{NSURLErrorFailingURLErrorKey: [NSURL URLWithString:@"https://apic-appmobile.musixmatch.com/"]}]); return nil; },
        ^SGLyricsResult *{ SGLyricsNoteRefusal(@"musixmatch"); return nil; },
    ];
    for (SGAnswer each in unsure) {
        NSString *track = [NSString stringWithFormat:@"u%lu", (unsigned long)number++];
        sg_answers[@"musixmatch"] = each;
        CHECK([offers(track).allKeys isEqualToArray:@[@"lrclib"]] && [why(track) isEqualToString:@"musixmatch"]);
        CHECK(SGLyricsOffersUnanswered(track)[@"musixmatch"].length);
        [sg_asked removeAllObjects];
        sg_answers[@"musixmatch"] = lines(YES);
        CHECK(offers(track)[@"musixmatch"] && !why(track).length);
        CHECK([sg_asked isEqualToArray:@[[@"musixmatch:" stringByAppendingString:track]]]);   // the others have said
    }
    settle();
}

// A source that sends another song's words for the track (SGLyricsIsAnotherSong).
static void checkAnotherSong(void) {
    NSArray<NSString *> *song = SGMadeUpSong(), *other = SGMadeUpOtherSong();
    order(@[@"musixmatch", @"lrclib", @"netease", @"genius"], NO);
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, other);
    sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, song);
    sg_answers[@"netease"] = lines(YES);
    sg_answers[@"genius"] = lines(NO);

    // Spotify's words are in first: the next source's answer is the track's, and the list tells the one turned down.
    spotifySays(@"w1", song);
    [sg_asked removeAllObjects];
    CHECK([fetch(@"w1").provider isEqualToString:@"LRCLIB"] && [sg_asked isEqualToArray:(@[@"musixmatch:w1", @"lrclib:w1"])]);
    NSDictionary<NSString *, SGLyricsResult *> *offered = offers(@"w1");
    settle();
    CHECK(SGLyricsIsAnotherSong(@"w1", offered[@"musixmatch"]) && !SGLyricsIsAnotherSong(@"w1", offered[@"lrclib"]) && !SGLyricsIsAnotherSong(@"w1", offered[@"netease"]));
    // Picked by hand it stands, whatever Spotify's words are.
    SGLyricsChooseSource(@"w1", @"musixmatch");
    spotifySays(@"w1", song);
    CHECK([fetch(@"w1").provider isEqualToString:@"Musixmatch"] && fetch(@"w1").picked);
    SGLyricsChooseAutomatic(@"w1");
    CHECK([fetch(@"w1").provider isEqualToString:@"LRCLIB"]);

    // Spotify's words come after the wrong ones are shown and saved: its own go up at once, then the next source's.
    play(@"w2");
    SGLyricsSetCredit(@"w2", @"Musixmatch");
    CHECK([shownText(sg_shown[@"w2"]) hasPrefix:other[0]] && [savedFrom(@"w2") isEqualToString:@"Musixmatch"]);
    spotifySays(@"w2", song);
    CHECK([SGLyricsCreditFor(@"w2") isEqualToString:@"Spotify"] && [shownText(sg_shown[@"w2"]) hasPrefix:song[0]]);
    CHECK([fetch(@"w2").provider isEqualToString:@"LRCLIB"]);
    settle();
    CHECK([SGLyricsCreditFor(@"w2") isEqualToString:@"LRCLIB"] && [shownText(sg_shown[@"w2"]) hasPrefix:song[0]] && [savedFrom(@"w2") isEqualToString:@"LRCLIB"]);

    // Saved before: looked at as they are read, and the right ones saved in their place. Right ones ask no source.
    [sg_asked removeAllObjects];
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, other);
    fetch(@"w3");
    CHECK([savedFrom(@"w3") isEqualToString:@"Musixmatch"]);
    SGLyricsRestoreKept(@"w3", nil);
    spotifySays(@"w3", song);
    CHECK([fetch(@"w3").provider isEqualToString:@"LRCLIB"] && [savedFrom(@"w3") isEqualToString:@"LRCLIB"]);
    SGLyricsRestoreKept(@"w3", nil);
    [sg_asked removeAllObjects];
    CHECK([fetch(@"w3").provider isEqualToString:@"LRCLIB"] && !sg_asked.count);

    // The only answer is wrong: nothing of it, so Spotify's own stand, and "no lyrics" is not saved for want of a right one. What
    // is saved from before stays until something takes its place.
    sg_answers[@"lrclib"] = sg_answers[@"netease"] = sg_answers[@"genius"] = nil;
    spotifySays(@"w4", song);
    CHECK(!fetch(@"w4"));
    SGLyricsRestoreKept(@"w4", nil);
    [sg_asked removeAllObjects];
    CHECK(!fetch(@"w4") && sg_asked.count == 4);
    fetch(@"w9");
    spotifySays(@"w9", song);
    CHECK(!fetch(@"w9") && [savedFrom(@"w9") isEqualToString:@"Musixmatch"]);
    // Spotify's are the wrong ones when two sources agree on others, Musixmatch not counted, which has its words from the same
    // place. That is saved with them: no walk the next time.
    sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, other);
    spotifySays(@"wa", song);
    CHECK(!fetch(@"wa"));
    sg_answers[@"netease"] = saying(@"NetEase", YES, other);
    spotifySays(@"wb", song);
    CHECK([fetch(@"wb").provider isEqualToString:@"LRCLIB"] && fetch(@"wb").agreed);
    SGLyricsRestoreKept(@"wb", nil);
    [sg_asked removeAllObjects];
    CHECK([fetch(@"wb").provider isEqualToString:@"LRCLIB"] && !sg_asked.count);
    CHECK([fetch(@"w5").provider isEqualToString:@"Musixmatch"]);
    spotifySays(@"w6", @[@"Oh", @"Oh"]);
    CHECK([fetch(@"w6").provider isEqualToString:@"Musixmatch"]);

    // Spotify has no words: two sources that agree say that the third is wrong, one alone does not.
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", NO, other);
    sg_answers[@"lrclib"] = saying(@"LRCLIB", NO, song);
    sg_answers[@"netease"] = sg_answers[@"genius"] = nil;
    CHECK([fetch(@"w7").provider isEqualToString:@"Musixmatch"]);
    sg_answers[@"netease"] = saying(@"NetEase", NO, song);
    CHECK([fetch(@"w8").provider isEqualToString:@"LRCLIB"]);
}

// NetEase's lyrics saved before the spaces its words had lost were put back: Spotify's words give them, and no source is asked.
static void checkLostSpaces(void) {
    NSArray<NSString *> *song = SGMadeUpSong();
    // The first two words of each line run together, as they were saved.
    NSMutableArray<NSString *> *run = [NSMutableArray array];
    for (NSString *text in song) {
        NSRange space = [text rangeOfString:@" "];
        [run addObject:space.length ? [text stringByReplacingCharactersInRange:space withString:@""] : text];
    }
    NSString *right = [song componentsJoinedByString:@"/"], *wrong = [run componentsJoinedByString:@"/"];
    CHECK(![right isEqualToString:wrong]);
    NSURL *(^at)(NSString *, BOOL) = ^NSURL *(NSString *track, BOOL pick) {
        return [pick ? [sg_savedIn URLByAppendingPathComponent:@"Picked"] : sg_savedIn URLByAppendingPathComponent:[track stringByAppendingString:@".plist"]];
    };
    NSString *(^filed)(NSString *, BOOL) = ^NSString *(NSString *track, BOOL pick) {
        drain();
        return shownText(SGKaraokeLinesFromPlist([NSDictionary dictionaryWithContentsOfURL:at(track, pick)][@"lines"]));
    };
    void (^aged)(NSString *, BOOL) = ^(NSString *track, BOOL pick) {
        drain();
        NSMutableDictionary *plist = [NSMutableDictionary dictionaryWithContentsOfURL:at(track, pick)];
        CHECK(plist[@"spaced"]);
        [plist removeObjectForKey:@"spaced"];
        NSMutableArray *lines = [plist[@"lines"] mutableCopy];
        lines[0] = [lines[0] mutableCopy];
        lines[0][@"tr"] = @"hers";
        plist[@"lines"] = lines;
        CHECK([plist writeToURL:at(track, pick) error:nil]);
    };
    order(@[@"musixmatch", @"lrclib", @"netease", @"genius"], NO);
    sg_answers[@"musixmatch"] = sg_answers[@"lrclib"] = sg_answers[@"genius"] = nil;
    sg_answers[@"netease"] = saying(@"NetEase", NO, run);

    // Read before Spotify's words are in, and shown: mended where they stand, and in the file with its translation, once.
    fetch(@"s1");
    aged(@"s1", NO);
    SGLyricsRestoreKept(@"s1", nil);
    [sg_asked removeAllObjects];
    play(@"s1");
    CHECK([shownText(sg_shown[@"s1"]) isEqualToString:wrong]);
    spotifySays(@"s1", song);
    CHECK([shownText(sg_shown[@"s1"]) isEqualToString:right] && [shownText(fetch(@"s1").karaokeLines) isEqualToString:right]);
    CHECK([fetch(@"s1").texts containsObject:song[0]] && ![fetch(@"s1").texts containsObject:run[0]]);
    CHECK([filed(@"s1", NO) isEqualToString:right] && !sg_asked.count);
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfURL:at(@"s1", NO)];
    CHECK(plist[@"spaced"] && [plist[@"texts"] containsObject:song[0]] && [plist[@"lines"][0][@"tr"] isEqualToString:@"hers"]);
    // Read once they are in.
    fetch(@"s2");
    aged(@"s2", NO);
    SGLyricsRestoreKept(@"s2", nil);
    [sg_asked removeAllObjects];
    spotifySays(@"s2", song);
    CHECK([shownText(fetch(@"s2").karaokeLines) isEqualToString:right] && [filed(@"s2", NO) isEqualToString:right] && !sg_asked.count);
    // A pick, whose words are not compared with Spotify's, gets them too.
    offers(@"s3");
    SGLyricsChooseSource(@"s3", @"netease");
    aged(@"s3", YES);
    SGLyricsDropChoice(@"s3", @"netease");
    SGLyricsRestoreKept(@"s3", nil);
    [sg_asked removeAllObjects];
    CHECK(fetch(@"s3").picked && [shownText(fetch(@"s3").karaokeLines) isEqualToString:wrong]);
    spotifySays(@"s3", song);
    CHECK([shownText(fetch(@"s3").karaokeLines) isEqualToString:right] && [filed(@"s3", YES) isEqualToString:right] && !sg_asked.count);
    // So does one read from its file once they are in.
    offers(@"s5");
    SGLyricsChooseSource(@"s5", @"netease");
    aged(@"s5", YES);
    SGLyricsDropChoice(@"s5", @"netease");
    SGLyricsRestoreKept(@"s5", nil);
    spotifySays(@"s5", song);
    [sg_asked removeAllObjects];
    CHECK([shownText(fetch(@"s5").karaokeLines) isEqualToString:right] && fetch(@"s5").picked && !sg_asked.count);
    // Another source's words stay as it wrote them.
    sg_answers[@"netease"] = nil;
    sg_answers[@"lrclib"] = saying(@"LRCLIB", NO, run);
    fetch(@"s4");
    aged(@"s4", NO);
    SGLyricsRestoreKept(@"s4", nil);
    spotifySays(@"s4", song);
    CHECK([shownText(fetch(@"s4").karaokeLines) isEqualToString:wrong]);
}

static SGAnswer timingWords(NSString *provider, NSArray<NSString *> *said);
static void joining(NSArray<NSString *> *keys, BOOL on, BOOL prefer);

// The explicit version's words for a track that is not explicit: Spotify's take the strong ones' places, on the source's timing.
static void checkExplicit(void) {
    NSArray<NSString *> *clean = SGMadeUpSong(), *explicit = SGMadeUpExplicitSong();
    // What Spotify leaves out stays.
    NSMutableArray<NSString *> *swapped = [clean mutableCopy];
    swapped[7] = explicit[7];
    NSString *right = [swapped componentsJoinedByString:@"/"], *wrong = [explicit componentsJoinedByString:@"/"];
    NSString *(^from)(NSString *, NSString *) = ^NSString *(NSString *track, NSString *mark) {
        sg_marks[track] = mark;
        [sg_asked removeAllObjects];
        return fetch(track).provider;
    };
    void (^spotify)(NSString *, NSString *, NSArray<NSString *> *) = ^(NSString *track, NSString *mark, NSArray<NSString *> *texts) {
        sg_marks[track] = mark;
        spotifySays(track, texts);
    };
    NSArray<NSString *> *(^with)(NSArray<NSString *> *, NSUInteger, NSString *) = ^(NSArray<NSString *> *of, NSUInteger row, NSString *line) {
        NSMutableArray<NSString *> *other = [of mutableCopy];
        other[row] = line;
        return other;
    };
    NSString *(^said)(NSString *) = ^(NSString *track) { return shownText(fetch(track).karaokeLines); };
    NSArray<NSString *> *keys = @[@"musixmatch", @"lrclib", @"netease", @"genius"];
    SGLyricsResult *(^file)(NSString *) = ^SGLyricsResult *(NSString *track) {
        __block BOOL read = NO;
        __block SGLyricsResult *got = nil;
        SGLyricsCacheRead(track, [keys componentsJoinedByString:@","], ^(SGLyricsResult *result, BOOL expired) {
            got = result;
            read = YES;
        });
        pump(^BOOL { return read; });
        return got;
    };
    sg_marks = [NSMutableDictionary dictionary];
    order(keys, NO);
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, explicit);
    sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, explicit);
    sg_answers[@"netease"] = saying(@"NetEase", YES, clean);
    sg_answers[@"genius"] = nil;

    // The first source stays and no other is asked; the page's text has the words too, and so has the file.
    spotify(@"x1", @"false", clean);
    CHECK([from(@"x1", @"false") isEqualToString:@"Musixmatch"] && sg_asked.count == 1);
    CHECK([said(@"x1") isEqualToString:right] && [fetch(@"x1").texts containsObject:clean[1]] && ![fetch(@"x1").texts containsObject:explicit[1]]);
    CHECK([shownText(file(@"x1").karaokeLines) isEqualToString:right] && [file(@"x1").karaokeLines[1].givenText isEqualToString:explicit[1]]);
    // The list offers the source as it is, so a pick has its own words, also when Spotify's come again. Automatic has the others.
    NSDictionary<NSString *, SGLyricsResult *> *offered = offers(@"x1");
    settle();
    CHECK(!SGLyricsIsAnotherSong(@"x1", offered[@"musixmatch"]) && [shownText(offered[@"musixmatch"].karaokeLines) isEqualToString:wrong]);
    SGLyricsChooseSource(@"x1", @"musixmatch");
    spotifySays(@"x1", clean);
    CHECK(fetch(@"x1").picked && [said(@"x1") isEqualToString:wrong]);
    SGLyricsChooseAutomatic(@"x1");
    CHECK([said(@"x1") isEqualToString:right]);
    // A mark left out is Spotify's for not explicit.
    spotify(@"x2", @"", clean);
    CHECK([from(@"x2", @"") isEqualToString:@"Musixmatch"] && [said(@"x2") isEqualToString:right]);
    // An explicit track, one nothing is known of, and one whose own words are strong or starred keep the source's words.
    spotify(@"x3", @"true", clean);
    CHECK([from(@"x3", @"true") isEqualToString:@"Musixmatch"] && [said(@"x3") isEqualToString:wrong]);
    spotifySays(@"x4", clean);
    CHECK([said(@"x4") isEqualToString:wrong]);
    spotify(@"x5", @"false", with(clean, 9, explicit[1]));
    CHECK([said(@"x5") isEqualToString:wrong]);
    spotify(@"x5b", @"false", with(clean, 9, @"It has a hook, it has a n**e, it always looks at me"));
    CHECK([said(@"x5b") isEqualToString:wrong]);

    // Shown and saved before Spotify's words are in: swapped where they stand, and in the file, with no source asked.
    sg_marks[@"x6"] = @"false";
    play(@"x6");
    SGLyricsSetCredit(@"x6", @"Musixmatch");
    CHECK([shownText(sg_shown[@"x6"]) isEqualToString:wrong] && [shownText(file(@"x6").karaokeLines) isEqualToString:wrong]);
    [sg_asked removeAllObjects];
    [sg_askedAgain removeAllObjects];
    spotifySays(@"x6", clean);
    CHECK([shownText(sg_shown[@"x6"]) isEqualToString:right] && [SGLyricsCreditFor(@"x6") isEqualToString:@"Musixmatch"]);
    CHECK([shownText(file(@"x6").karaokeLines) isEqualToString:right] && !sg_asked.count && !sg_askedAgain.count);
    // Read back they are the same, before Spotify's words are known and after.
    SGLyricsRestoreKept(@"x6", nil);
    CHECK([said(@"x6") isEqualToString:right] && !sg_asked.count);
    // Saved by an older version, and read with Spotify's words known.
    sg_marks[@"x7"] = @"false";
    fetch(@"x7");
    SGLyricsRestoreKept(@"x7", nil);
    CHECK([shownText(file(@"x7").karaokeLines) isEqualToString:wrong]);
    [sg_asked removeAllObjects];
    spotifySays(@"x7", clean);
    CHECK([said(@"x7") isEqualToString:right] && [shownText(file(@"x7").karaokeLines) isEqualToString:right] && !sg_asked.count);

    // Saved past their time, with Spotify's words in while the sources are asked again: kept when one fails, with the words swapped.
    sg_marks[@"xh"] = @"false";
    fetch(@"xh");
    drain();
    SGLyricsRestoreKept(@"xh", nil);
    NSURL *url = [sg_savedIn URLByAppendingPathComponent:@"xh.plist"];
    CHECK([url setResourceValue:[NSDate dateWithTimeIntervalSinceNow:-31 * 24 * 3600.0] forKey:NSURLContentModificationDateKey error:nil]);
    SGAnswer musixmatch = sg_answers[@"musixmatch"], lrclib = sg_answers[@"lrclib"], netease = sg_answers[@"netease"];
    sg_answers[@"musixmatch"] = failing();
    sg_answers[@"lrclib"] = sg_answers[@"netease"] = nil;
    sg_held = @"musixmatch";
    sg_release = nil;
    __block SGLyricsResult *late = nil;
    SGLyricsFetch(@"xh", ^(SGLyricsResult *result) { late = result; });
    pump(^BOOL { return sg_release != nil; });
    spotifySays(@"xh", clean);
    sg_held = nil;
    sg_release();
    pump(^BOOL { return late != nil; });
    CHECK([shownText(late.karaokeLines) isEqualToString:right] && [shownText(file(@"xh").karaokeLines) isEqualToString:right]);
    sg_answers[@"musixmatch"] = musixmatch;
    sg_answers[@"lrclib"] = lrclib;
    sg_answers[@"netease"] = netease;
    // The player tells of the track after Spotify's words are in.
    fetch(@"xi");
    spotifySays(@"xi", clean);
    CHECK([said(@"xi") isEqualToString:wrong]);
    spotify(@"xi", @"false", clean);
    CHECK([said(@"xi") isEqualToString:right]);

    // Not to be swapped, as Spotify has too many words in the place: the source is turned down, however many agree, and the list tells it.
    NSArray<NSString *> *longer = with(clean, 6, @"I know the baker has a very old brass bell he only rings for you");
    sg_answers[@"netease"] = saying(@"NetEase", YES, longer);
    spotify(@"x8", @"false", longer);
    CHECK([from(@"x8", @"false") isEqualToString:@"NetEase"]);
    offered = offers(@"x8");
    settle();
    CHECK(SGLyricsIsAnotherSong(@"x8", offered[@"musixmatch"]) && offered[@"musixmatch"].explicitVersion && !SGLyricsIsAnotherSong(@"x8", offered[@"netease"]));
    // Shown before: Spotify's go up, then the right source's.
    sg_marks[@"x9"] = @"false";
    play(@"x9");
    SGLyricsSetCredit(@"x9", @"Musixmatch");
    spotifySays(@"x9", longer);
    CHECK([SGLyricsCreditFor(@"x9") isEqualToString:@"Spotify"] && [fetch(@"x9").provider isEqualToString:@"NetEase"]);

    // Stars: the clean version leaves the word out, and no other source fills it in, nor does what was filled before stay.
    NSArray<NSString *> *starred = with(clean, 7, @"So take the bread and take the salt and take the f*****g window too");
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, starred);
    sg_answers[@"netease"] = nil;
    order(keys, YES);
    spotify(@"xa", @"false", clean);
    play(@"xa");
    settle();
    CHECK([shownText(sg_shown[@"xa"]) isEqualToString:[starred componentsJoinedByString:@"/"]]);
    sg_marks[@"xb"] = @"false";
    play(@"xb");
    settle();
    CHECK([shownText(sg_shown[@"xb"]) isEqualToString:right]);
    [sg_asked removeAllObjects];
    spotifySays(@"xb", clean);
    settle();
    CHECK([shownText(sg_shown[@"xb"]) isEqualToString:[starred componentsJoinedByString:@"/"]] && !file(@"xb").fullLines && !sg_asked.count);
    // Spotify's words come while another source is still looked at for the stars: what it has is not taken.
    sg_marks[@"xg"] = @"false";
    sg_held = @"lrclib";
    sg_release = nil;
    SGLyricsFetch(@"xg", ^(SGLyricsResult *result) { sg_shown[@"xg"] = result.karaokeLines; });
    pump(^BOOL { return sg_shown[@"xg"] && sg_release; });
    spotifySays(@"xg", clean);
    sg_held = nil;
    sg_release();
    settle();
    CHECK([shownText(sg_shown[@"xg"]) isEqualToString:[starred componentsJoinedByString:@"/"]] && !file(@"xg").fullLines);
    // Spotify's own words fill one they have.
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, with(clean, 6, @"I know the baker has a b**l he only rings for you"));
    spotify(@"xc", @"false", clean);
    play(@"xc");
    settle();
    CHECK([shownText(sg_shown[@"xc"]) isEqualToString:[clean componentsJoinedByString:@"/"]]);

    // One spelled out that Spotify leaves out is no filled one: what is filled from Spotify stays as its words come again.
    NSMutableArray<NSString *> *mixed = [with(clean, 6, @"I know the baker has a b**l he only rings for you") mutableCopy];
    mixed[7] = explicit[7];
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, mixed);
    spotify(@"xe", @"false", clean);
    play(@"xe");
    settle();
    SGLyricsResult *mended = SGLyricsKeptAnswer(@"xe");
    NSArray<SGKaraokeLine *> *full = mended.fullLines;
    CHECK([shownText(full) isEqualToString:right]);
    spotifySays(@"xe", clean);
    settle();
    CHECK(mended.fullLines == full);
    // A strong word in the backing vocals alone.
    sg_answers[@"musixmatch"] = ^SGLyricsResult *{
        SGLyricsResult *result = saying(@"Musixmatch", YES, clean)();
        result.karaokeLines[5].backing = SGKaraokeEstimatedLines(@[@6200], @[@"the shit in the lamp"])[0];
        return result;
    };
    spotify(@"xf", @"false", with(clean, 5, @"There is a ladder in the shed that no one talks about the ship in the lamp"));
    CHECK([SGKaraokeLineText(fetch(@"xf").karaokeLines[5].backing) isEqualToString:@"the ship in the lamp"]);

    // Two sources joined are joined first, and swapped after.
    joining(@[@"musixmatch", @"netease"], YES, YES);
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, explicit);
    sg_answers[@"netease"] = timingWords(@"NetEase", with(explicit, 0, @"I left the cattle on the stove and you were at the door"));
    spotify(@"xd", @"false", clean);
    sg_marks[@"xd"] = @"false";
    SGLyricsResult *both = fetch(@"xd");
    CHECK([shownText(both.karaokeLines) isEqualToString:right] && both.karaokeLines[0].timing == SGKaraokeTimingWords);
    sg_marks = nil;
}

// A source with these lines and every word timed.
static SGAnswer timingWords(NSString *provider, NSArray<NSString *> *said) {
    return ^SGLyricsResult *{
        SGLyricsResult *result = saying(provider, YES, said)();
        for (SGKaraokeLine *line in result.karaokeLines) line.timing = SGKaraokeTimingWords;
        result.wordTimed = YES;
        return result;
    };
}

static void joining(NSArray<NSString *> *keys, BOOL on, BOOL prefer) {
    [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: keys, SGKeyLyricsJoinPair: @(on), SGKeyLyricsPreferWordTiming: @(prefer),
                                                             SGKeyLyricsFillWords: @NO} forName:NSArgumentDomain];
    SGPrefsChanged();
    [sg_asked removeAllObjects];
}

static BOOL gives(SGLyricsResult *got, NSString *provider, NSArray<NSString *> *said) {
    return [got.provider isEqualToString:provider] && [shownText(got.karaokeLines) isEqualToString:[said componentsJoinedByString:@"/"]] && [[got.texts componentsJoinedByString:@"/"] hasPrefix:[said componentsJoinedByString:@"/"]];
}

// The track's answer forgotten, and the day that its saved lyrics may stand for without one of the two is over.
static void aDayLater(NSString *track) {
    drain();
    SGLyricsRestoreKept(track, nil);
    NSURL *file = [sg_savedIn URLByAppendingPathComponent:[track stringByAppendingPathExtension:@"plist"]];
    NSMutableDictionary *plist = [[NSDictionary dictionaryWithContentsOfURL:file error:nil] mutableCopy];
    CHECK(plist);
    NSDate *due = plist[@"askAgain"];
    if (!due) return;
    CHECK(due.timeIntervalSinceNow > 23 * 3600 && due.timeIntervalSinceNow <= 24 * 3600);
    plist[@"askAgain"] = [NSDate dateWithTimeIntervalSinceNow:-1];
    CHECK([plist writeToURL:file error:nil]);
}

// Musixmatch's words on NetEase's timing (SGKeyLyricsJoinPair): where in the order, with what it waits for, and what it leaves alone.
static void checkJoined(void) {
    NSArray<NSString *> *right = @[@"I painted the garden gate green", @"the kettle sings beside the window"];
    NSArray<NSString *> *wrong = @[@"I painted the garden date green", @"the cattle sings beside the window"];
    NSArray<NSString *> *lrclib = @[@"I painted the garden gate greener", @"the kettle sings beside the window"];
    NSString *both = @"Musixmatch + NetEase";
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, right);
    sg_answers[@"netease"] = timingWords(@"NetEase", wrong);
    sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, lrclib);
    sg_answers[@"amll"] = sg_answers[@"unison"] = sg_answers[@"importedLRC"] = nil;

    // Off, the first timed answer is the walk's and NetEase is not asked. On, both are, once, and the song is saved as joined.
    joining(@[@"musixmatch", @"lrclib", @"netease"], NO, NO);
    CHECK(gives(fetch(@"j1"), @"Musixmatch", right) && [sg_asked isEqualToArray:@[@"musixmatch:j1"]]);
    joining(@[@"musixmatch", @"lrclib", @"netease"], YES, NO);
    SGLyricsResult *got = fetch(@"j2");
    CHECK(gives(got, both, right) && got.wordTimed && got.synced && SGKaraokeLinesTiming(got.karaokeLines) == SGKaraokeTimingWords && [got.pageProvider isEqualToString:both]);
    CHECK([[NSSet setWithArray:sg_asked] isEqualToSet:([NSSet setWithArray:@[@"musixmatch:j2", @"netease:j2"]])] && sg_asked.count == 2);
    SGLyricsRestoreKept(@"j2", nil);
    [sg_asked removeAllObjects];
    CHECK(gives(fetch(@"j2"), both, right) && !sg_asked.count);

    // A strong word of NetEase's stays, but on a track that Spotify does not mark explicit.
    sg_marks = [NSMutableDictionary dictionary];
    sg_answers[@"netease"] = timingWords(@"NetEase", @[@"I painted the garden bitch green", wrong[1]]);
    sg_marks[@"j2x"] = @"true";
    CHECK(gives(fetch(@"j2x"), both, @[@"I painted the garden bitch green", right[1]]));
    sg_marks[@"j2c"] = @"false";
    CHECK(gives(fetch(@"j2c"), both, right));
    sg_marks = nil;
    sg_answers[@"netease"] = timingWords(@"NetEase", wrong);

    // The same with NetEase first. A source above them that has timed lyrics wins and neither is asked; one that has none does not.
    joining(@[@"netease", @"lrclib", @"musixmatch"], YES, NO);
    CHECK(gives(fetch(@"j3"), both, right) && sg_asked.count == 2);
    joining(@[@"amll", @"musixmatch", @"netease"], YES, NO);
    CHECK(gives(fetch(@"j4"), both, right));
    sg_answers[@"amll"] = saying(@"AMLL", YES, lrclib);
    [sg_asked removeAllObjects];
    CHECK(gives(fetch(@"j5"), @"AMLL", lrclib) && [sg_asked isEqualToArray:@[@"amll:j5"]]);
    // With Prefer word-by-word timing a line timed source above does not end the walk, so it comes to the two.
    joining(@[@"amll", @"musixmatch", @"netease"], YES, YES);
    got = fetch(@"j6");   // the page keeps the text of the first, as under any finer timed source
    CHECK([got.provider isEqualToString:both] && [shownText(got.karaokeLines) isEqualToString:[right componentsJoinedByString:@"/"]] && [got.pageProvider isEqualToString:@"AMLL"]);
    sg_answers[@"amll"] = timingWords(@"AMLL", lrclib);
    CHECK(gives(fetch(@"j7"), @"AMLL", lrclib));
    sg_answers[@"amll"] = nil;
    // An imported file is never joined.
    sg_answers[@"importedLRC"] = ^SGLyricsResult *{ SGLyricsResult *own = saying(nil, YES, lrclib)(); own.own = YES; return own; };
    joining(@[@"importedLRC", @"musixmatch", @"netease"], YES, NO);
    CHECK(gives(fetch(@"j8"), @"Imported lyrics", lrclib) && [sg_asked isEqualToArray:@[@"importedLRC:j8"]]);
    sg_answers[@"importedLRC"] = nil;

    // One of the two off in the list: as without the switch, and saved as without it.
    joining(@[@"musixmatch", @"lrclib"], YES, NO);
    CHECK(gives(fetch(@"j9"), @"Musixmatch", right) && [sg_asked isEqualToArray:@[@"musixmatch:j9"]]);
    joining(@[@"musixmatch", @"lrclib"], NO, NO);
    SGLyricsRestoreKept(@"j9", nil);
    CHECK(gives(fetch(@"j9"), @"Musixmatch", right) && !sg_asked.count);

    // NetEase without word timing, with nothing, or with too little in common: Musixmatch's as they are. 
    joining(@[@"musixmatch", @"lrclib", @"netease"], YES, NO);
    sg_answers[@"netease"] = saying(@"NetEase", YES, wrong);
    CHECK(gives(fetch(@"k1"), @"Musixmatch", right));
    sg_answers[@"netease"] = nil;
    CHECK(gives(fetch(@"k2"), @"Musixmatch", right));
    sg_answers[@"netease"] = timingWords(@"NetEase", @[@"you carried a ladder", @"and it rained"]);
    CHECK(gives(fetch(@"k3"), @"Musixmatch", right) && !sg_nowOut);
    SGLyricsRestoreKept(@"k3", nil);
    [sg_asked removeAllObjects];
    CHECK(gives(fetch(@"k3"), @"Musixmatch", right) && !sg_asked.count);
    sg_answers[@"netease"] = failing();
    CHECK(gives(fetch(@"k4"), @"Musixmatch", right));
    // That one is saved for a day, not asked for at every play, and joined once both answer. NetEase's too, which would never
    // be asked for again by its timing.
    sg_answers[@"netease"] = timingWords(@"NetEase", wrong);
    SGLyricsRestoreKept(@"k4", nil);
    [sg_asked removeAllObjects];
    CHECK(gives(fetch(@"k4"), @"Musixmatch", right) && !sg_asked.count);
    aDayLater(@"k4");
    CHECK(gives(fetch(@"k4"), both, right));
    aDayLater(@"k4");   // nothing is missing now, so it stands
    [sg_asked removeAllObjects];
    CHECK(gives(fetch(@"k4"), both, right) && !sg_asked.count);
    joining(@[@"netease", @"musixmatch"], YES, NO);
    sg_answers[@"musixmatch"] = failing();
    CHECK(gives(fetch(@"k7"), @"NetEase", wrong));
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, right);
    aDayLater(@"k7");
    CHECK(gives(fetch(@"k7"), both, right));

    // The song's length is not known at first: NetEase, which answers nothing without it, is asked when Musixmatch has brought
    // it, and joined; when nobody does it is left to its own turn.
    NSInteger length = sg_length;
    SGAnswer byLength = ^SGLyricsResult *{ return sg_length > 0 ? timingWords(@"NetEase", wrong)() : nil; };
    joining(@[@"musixmatch", @"lrclib", @"netease"], YES, NO);
    sg_answers[@"netease"] = byLength;
    sg_length = 0;
    sg_answers[@"musixmatch"] = ^SGLyricsResult *{
        SGLyricsResult *result = saying(@"Musixmatch", YES, right)();
        result.seconds = sg_length = 200;
        return result;
    };
    CHECK(gives(fetch(@"k8"), both, right) && [sg_asked isEqualToArray:(@[@"musixmatch:k8", @"netease:k8"])]);
    joining(@[@"musixmatch", @"lrclib", @"netease"], YES, NO);
    sg_length = 0;
    sg_answers[@"musixmatch"] = nil;
    sg_answers[@"lrclib"] = ^SGLyricsResult *{
        SGLyricsResult *result = [SGLyricsResult new];
        result.seconds = sg_length = 200;
        return result;
    };
    CHECK(gives(fetch(@"k9"), @"NetEase", wrong) && [sg_asked isEqualToArray:(@[@"musixmatch:k9", @"lrclib:k9", @"netease:k9"])]);
    sg_length = length;
    sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, lrclib);
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, right);
    sg_answers[@"netease"] = timingWords(@"NetEase", wrong);
    // Musixmatch with nothing: the walk goes on in the order, and NetEase, asked already, is not asked again at its turn.
    sg_answers[@"musixmatch"] = nil;
    joining(@[@"musixmatch", @"unison", @"netease", @"lrclib"], YES, NO);
    CHECK(gives(fetch(@"k5"), @"NetEase", wrong) && [sg_asked filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF = 'netease:k5'"]].count == 1 && sg_asked.count == 3);
    sg_answers[@"unison"] = saying(@"Unison", YES, lrclib);
    CHECK(gives(fetch(@"k6"), @"Unison", lrclib));
    sg_answers[@"unison"] = nil;
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, right);

    // NetEase slow: Musixmatch's show after the wait any source above gets, and the joined lines take their place when it
    // answers. A song played since keeps its own.
    joining(@[@"musixmatch", @"lrclib", @"netease"], YES, NO);
    [sg_hung addObject:@"netease"];
    CFTimeInterval began = CACurrentMediaTime();
    CHECK([play(@"l1") isEqualToString:[right componentsJoinedByString:@"/"]] && CACurrentMediaTime() - began < 1.5 * SGLyricsSecond);
    SGLyricsSetCredit(@"l1", @"Musixmatch");
    CHECK([SGLyricsKeptAnswer(@"l1") provider].length && [[SGLyricsKeptAnswer(@"l1") provider] isEqualToString:@"Musixmatch"]);
    sg_out[@"netease"]();
    pump(^BOOL { return [SGLyricsCreditFor(@"l1") isEqualToString:both]; });
    CHECK(gives(SGLyricsKeptAnswer(@"l1"), both, right) && SGKaraokeLinesTiming(sg_shown[@"l1"]) == SGKaraokeTimingWords);
    // In within that wait, its answer is joined before anything shows.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * SGLyricsSecond * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ sg_out[@"netease"](); });
    CHECK(gives(fetch(@"l0"), both, right));
    // It never answers, or has nothing after all: Musixmatch's stay.
    play(@"l2");
    sg_answers[@"netease"] = nil;
    sg_out[@"netease"]();
    settle();
    CHECK(gives(SGLyricsKeptAnswer(@"l2"), @"Musixmatch", right));
    // Saved, now that both have had their say.
    aDayLater(@"l2");
    [sg_asked removeAllObjects];
    CHECK(gives(fetch(@"l2"), @"Musixmatch", right) && !sg_asked.count);
    // The joined lines, timed no finer than the shown ones, are saved with a source above them that could not say too, for a day.
    joining(@[@"lrclib", @"netease", @"musixmatch"], YES, NO);
    [sg_hung removeAllObjects];
    [sg_hung addObject:@"musixmatch"];
    sg_answers[@"lrclib"] = failing();
    sg_answers[@"netease"] = timingWords(@"NetEase", wrong);
    play(@"l7");
    sg_out[@"musixmatch"]();
    settle();
    drain();
    SGLyricsRestoreKept(@"l7", nil);
    [sg_asked removeAllObjects];
    CHECK(gives(fetch(@"l7"), both, right) && !sg_asked.count);
    aDayLater(@"l7");
    [sg_hung removeAllObjects];
    sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, lrclib);
    CHECK(gives(fetch(@"l7"), @"LRCLIB", lrclib));
    [sg_hung addObject:@"netease"];
    joining(@[@"musixmatch", @"lrclib", @"netease"], YES, NO);
    sg_answers[@"netease"] = timingWords(@"NetEase", wrong);
    // Switched off just as the late answer is being joined: it is not shown.
    play(@"l6");
    sg_out[@"netease"]();
    joining(@[@"musixmatch", @"lrclib", @"netease"], NO, NO);
    SGLyricsWordTimingChanged();
    settle();
    CHECK(!SGLyricsKeptAnswer(@"l6") && !sg_shown[@"l6"]);
    joining(@[@"musixmatch", @"lrclib", @"netease"], YES, NO);
    // Picked by hand meanwhile: the pick stands.
    play(@"l3");
    void (^late)(void) = sg_out[@"netease"];
    [sg_hung removeAllObjects];
    offers(@"l3");
    SGLyricsChooseSource(@"l3", @"lrclib");
    late();
    settle();
    CHECK(gives(SGLyricsKeptAnswer(@"l3"), @"LRCLIB", lrclib));
    // Musixmatch slow under NetEase: NetEase's lines show, and are not changed in mid-song for others timed no finer.
    joining(@[@"netease", @"musixmatch"], YES, NO);
    [sg_hung addObject:@"musixmatch"];
    CHECK([play(@"l4") isEqualToString:[wrong componentsJoinedByString:@"/"]]);
    sg_out[@"musixmatch"]();
    settle();
    CHECK(gives(SGLyricsKeptAnswer(@"l4"), @"NetEase", wrong) && [shownText(sg_shown[@"l4"]) isEqualToString:[wrong componentsJoinedByString:@"/"]]);
    // The next time they are read from the saved lyrics they are the joined ones.
    aDayLater(@"l4");
    [sg_asked removeAllObjects];
    CHECK(gives(fetch(@"l4"), both, right) && !sg_asked.count);
    [sg_hung removeAllObjects];
    // Both out past their head start, and the walk over with a source below: the two are joined once the second is in.
    joining(@[@"musixmatch", @"netease", @"lrclib"], YES, NO);
    for (NSArray<NSString *> *pair in @[@[@"musixmatch", @"netease"], @[@"netease", @"musixmatch"]]) {
        NSString *track = [@"l5" stringByAppendingString:pair[0]];
        [sg_hung addObjectsFromArray:pair];
        CHECK([play(track) isEqualToString:[lrclib componentsJoinedByString:@"/"]]);
        sg_out[pair[0]]();
        settle();
        sg_out[pair[1]]();
        settle();
        // NetEase's alone, in first, are timed as finely.
        NSString *expected = [pair[0] isEqualToString:@"netease"] ? @"NetEase" : both;
        CHECK([[SGLyricsKeptAnswer(track) provider] isEqualToString:expected]);
        [sg_hung removeAllObjects];
    }

    // Either picked by hand is shown as it is, and after a relaunch too.
    joining(@[@"musixmatch", @"lrclib", @"netease"], YES, NO);
    for (NSString *key in @[@"musixmatch", @"netease"]) {
        NSString *track = [@"m1" stringByAppendingString:key];
        NSArray<NSString *> *own = [key isEqualToString:@"netease"] ? wrong : right;
        CHECK(gives(fetch(track), both, right));
        CHECK(gives(offers(track)[key], SGLyricsProviderFor(key).name, own));
        SGLyricsChooseSource(track, key);
        CHECK(gives(fetch(track), SGLyricsProviderFor(key).name, own));
        SGLyricsRestoreKept(track, nil);
        CHECK(gives(fetch(track), SGLyricsProviderFor(key).name, own));
        SGLyricsChooseAutomatic(track);
        CHECK([fetch(track).provider isEqualToString:both]);
    }

    // A pick with no saved lyrics is asked again, as a local file's is: not joined by the walk that asks it.
    offers(@"spotify:local:m2");
    SGLyricsChooseSource(@"spotify:local:m2", @"musixmatch");
    SGLyricsRestoreKept(@"spotify:local:m2", nil);
    [sg_asked removeAllObjects];
    CHECK(gives(fetch(@"spotify:local:m2"), @"Musixmatch", right) && [sg_asked isEqualToArray:@[@"musixmatch:spotify:local:m2"]]);

    // Turned down as another song's words, either one: the other alone.
    NSArray<NSString *> *song = SGMadeUpSong(), *other = SGMadeUpOtherSong();
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, song);
    sg_answers[@"netease"] = timingWords(@"NetEase", other);
    spotifySays(@"n1", song);
    CHECK(gives(fetch(@"n1"), @"Musixmatch", song));
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, other);
    sg_answers[@"netease"] = timingWords(@"NetEase", song);
    joining(@[@"musixmatch", @"netease"], YES, NO);
    spotifySays(@"n2", song);
    CHECK(gives(fetch(@"n2"), @"NetEase", song));
    // Both are the other song's: none of it, joined or not.
    sg_answers[@"netease"] = timingWords(@"NetEase", other);
    spotifySays(@"n3", song);
    CHECK(!fetch(@"n3"));

    // Spotify's words come once the joined ones show: another song's, they go.
    joining(@[@"musixmatch", @"netease"], YES, NO);
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, other);
    play(@"n4");
    CHECK([[SGLyricsKeptAnswer(@"n4") provider] isEqualToString:both]);
    spotifySays(@"n4", song);
    CHECK(!fetch(@"n4") && ![[SGLyricsKeptAnswer(@"n4") class] isSubclassOfClass:SGLyricsResult.class]);

    // Switched on while a song shows: what is kept and what is saved under the old setting go, and the playing song is asked again.
    sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, right);
    sg_answers[@"netease"] = timingWords(@"NetEase", wrong);
    joining(@[@"musixmatch", @"netease"], NO, NO);
    [sg_shown removeAllObjects];
    play(@"o1");
    fetch(@"o2");
    NSString *before = sg_playing;
    sg_playing = @"o1";
    [sg_askedAgain removeAllObjects];
    joining(@[@"musixmatch", @"netease"], YES, NO);
    SGLyricsWordTimingChanged();
    CHECK([sg_askedAgain isEqualToArray:@[@"o1"]] && !SGLyricsKeptAnswer(@"o1") && !SGLyricsKeptAnswer(@"o2") && !sg_asked.count);
    CHECK(gives(fetch(@"o1"), both, right) && gives(fetch(@"o2"), both, right));
    joining(@[@"musixmatch", @"netease"], NO, NO);
    SGLyricsWordTimingChanged();
    CHECK(gives(fetch(@"o1"), @"Musixmatch", right));
    sg_playing = before;

    // A word starred out in NetEase's lines is left to the filling, which takes it from Musixmatch and asks NetEase no more.
    sg_answers[@"netease"] = timingWords(@"NetEase", @[@"I painted the g****n gate green", @"the cattle sings beside the window"]);
    [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"musixmatch", @"netease"], SGKeyLyricsJoinPair: @YES, SGKeyLyricsFillWords: @YES} forName:NSArgumentDomain];
    SGPrefsChanged();
    [sg_asked removeAllObjects];
    CHECK([play(@"q1") isEqualToString:@"I painted the g****n gate green/the kettle sings beside the window"]);
    CHECK([shownText(sg_shown[@"q1"]) isEqualToString:[right componentsJoinedByString:@"/"]] && sg_asked.count == 2);
    // The same from the saved lyrics, with NetEase first in the order.
    joining(@[@"netease", @"musixmatch"], YES, NO);
    CHECK([fetch(@"q2").provider isEqualToString:both]);
    SGLyricsRestoreKept(@"q2", nil);
    [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"netease", @"musixmatch"], SGKeyLyricsJoinPair: @YES, SGKeyLyricsFillWords: @YES} forName:NSArgumentDomain];
    SGPrefsChanged();
    [sg_asked removeAllObjects];
    play(@"q2");
    CHECK([shownText(sg_shown[@"q2"]) isEqualToString:[right componentsJoinedByString:@"/"]] && [sg_asked isEqualToArray:@[@"musixmatch:q2"]]);
    // The filled words went into the joined lines' file, line for line.
    drain();
    SGLyricsRestoreKept(@"q2", nil);
    [sg_asked removeAllObjects];
    play(@"q2");
    CHECK([shownText(sg_shown[@"q2"]) isEqualToString:[right componentsJoinedByString:@"/"]] && !sg_asked.count);
    SGLyricsResult *read = SGLyricsKeptAnswer(@"q2");
    CHECK([read.provider isEqualToString:both] && read.givenLines.count == read.fullLines.count && [shownText(read.givenLines) containsString:@"g****n"]);
}

#import <objc/runtime.h>
// The iPhone's languages, in place of this Mac's.
static NSArray<NSString *> *sg_phoneSpeaks;
static void phoneSpeaks(NSArray<NSString *> *languages) {
    sg_phoneSpeaks = languages;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        method_setImplementation(class_getClassMethod(NSLocale.class, @selector(preferredLanguages)), imp_implementationWithBlock(^(id locale) { return sg_phoneSpeaks; }));
    });
}

// Within the head start of a source that is out.
static void soon(void) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.04]]; }

static BOOL shows(NSString *track, NSString *provider, NSArray<NSString *> *said) {
    soon();
    return [shownText(SGKaraokeLinesForTrack(track)) isEqualToString:[said componentsJoinedByString:@"/"]] && [SGLyricsCreditFor(track) isEqualToString:provider];
}

// The first timed answer shows while the search for words timed goes on, once it can be judged, and what the search ends with
// takes its place.
static void checkFirst(void) {
    NSArray<NSString *> *song = SGMadeUpSong(), *other = SGMadeUpOtherSong();
    NSMutableArray<NSString *> *near = [song mutableCopy];
    near[2] = @"And if the rain is coming in we let it find the bed";
    [sg_hung removeAllObjects];
    joining(@[@"binilyrics", @"lrclib", @"netease"], NO, YES);
    void (^start)(NSString *) = ^(NSString *track) {
        [sg_asked removeAllObjects];
        [sg_hung setSet:[NSSet setWithObject:@"netease"]];
        sg_answers[@"binilyrics"] = saying(@"BiniLyrics", YES, near);
        sg_answers[@"lrclib"] = nil;
        sg_answers[@"netease"] = timingWords(@"NetEase", song);
        SGLyricsPrefetch(track);   // nobody waits for the end but what the first answer left
        soon();
    };
    // Spotify has none: nothing to judge by, and it shows at once.
    SGLyricsNoteSpotifyHas(@"f1", NO);
    start(@"f1");
    CHECK(shows(@"f1", @"BiniLyrics", near) && SGLyricsFetching(@"f1"));
    sg_out[@"netease"]();
    CHECK(shows(@"f1", @"NetEase", song) && SGKaraokeLinesTiming(sg_shown[@"f1"]) == SGKaraokeTimingWords && !SGLyricsFetching(@"f1"));
    // Whether Spotify has some is not known, or its reply is not in: it waits. Spotify's untimed words then judge it.
    start(@"f2");
    CHECK(!sg_shown[@"f2"]);
    spotifySays(@"f2", song);
    CHECK(shows(@"f2", @"BiniLyrics", near));
    sg_answers[@"netease"] = nil;   // nothing finer: it stays, and the walk's end does not keep it a second time
    id before = sg_shown[@"f2"];
    sg_out[@"netease"]();
    soon();
    CHECK(sg_shown[@"f2"] == before && [SGLyricsKeptAnswer(@"f2") karaokeLines] == before);
    // Another song's words do not show, and those of the next source do.
    [sg_asked removeAllObjects];
    sg_answers[@"binilyrics"] = saying(@"BiniLyrics", YES, other);
    sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, near);
    SGLyricsPrefetch(@"f3");
    soon();
    CHECK(!sg_shown[@"f3"]);
    spotifySays(@"f3", song);
    CHECK(shows(@"f3", @"LRCLIB", near));
    sg_answers[@"netease"] = timingWords(@"NetEase", song);
    sg_out[@"netease"]();
    CHECK(shows(@"f3", @"NetEase", song));
    // Spotify's own timed lines are the first to show (LyricsHook.x), so no source's come before the end.
    start(@"f4");
    SGLyricsNoteSpotifyLines(@"f4", saying(@"Spotify", YES, song)().karaokeLines, nil);
    soon();
    CHECK(!sg_shown[@"f4"] && SGLyricsFetching(@"f4"));
    sg_out[@"netease"]();
    soon();
    // Untimed lines are no first answer.
    SGLyricsNoteSpotifyHas(@"f5", NO);
    [sg_asked removeAllObjects];
    sg_answers[@"binilyrics"] = saying(@"BiniLyrics", NO, near);
    sg_answers[@"lrclib"] = nil;
    SGLyricsPrefetch(@"f5");
    soon();
    CHECK(!sg_shown[@"f5"] && SGLyricsFetching(@"f5"));
    sg_out[@"netease"]();
    soon();
    // One source that asks on for finer lines shows those it has, and its own end takes their place.
    SGLyricsNoteSpotifyHas(@"f6", NO);
    [sg_hung setSet:[NSSet setWithObject:@"lrclib"]];
    sg_answers[@"binilyrics"] = nil;
    sg_answers[@"lrclib"] = timingWords(@"LRCLIB", song);
    sg_soFar = [@{@"lrclib": saying(@"LRCLIB", YES, near)} mutableCopy];
    SGLyricsPrefetch(@"f6");
    soon();
    CHECK(shows(@"f6", @"LRCLIB", near) && SGLyricsFetching(@"f6"));
    sg_out[@"lrclib"]();
    CHECK(shows(@"f6", @"LRCLIB", song) && SGKaraokeLinesTiming(sg_shown[@"f6"]) == SGKaraokeTimingWords);
    sg_soFar = nil;
    [sg_hung removeAllObjects];
}

// The song up next: every source above Musixmatch is asked, and the rest once it plays. Nothing of it shows before that.
static void checkNext(void) {
    NSArray<NSString *> *song = SGMadeUpSong();
    joining(@[@"binilyrics", @"musixmatch", @"lrclib"], NO, YES);
    sg_answers[@"binilyrics"] = saying(@"BiniLyrics", YES, song);
    sg_answers[@"musixmatch"] = nil;
    sg_answers[@"lrclib"] = timingWords(@"LRCLIB", song);
    SGLyricsNoteSpotifyHas(@"g1", NO);
    [sg_asked removeAllObjects];
    SGLyricsPrefetchNext(@"g1");
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:21 * SGLyricsSecond]];   // past the walk's limit
    CHECK([sg_asked isEqualToArray:@[@"binilyrics:g1"]] && !sg_shown[@"g1"] && SGLyricsFetching(@"g1"));
    SGLyricsPlaying(@"g1", nil);
    settle();
    CHECK([sg_asked isEqualToArray:(@[@"binilyrics:g1", @"musixmatch:g1", @"lrclib:g1"])]);
    CHECK([[SGLyricsKeptAnswer(@"g1") provider] isEqualToString:@"LRCLIB"] && !SGLyricsFetching(@"g1"));
    // Another song is up next instead: the first one's search is let go of, and begins anew when it does play.
    [sg_asked removeAllObjects];
    SGLyricsPrefetchNext(@"g2");
    settle();
    SGLyricsPrefetchNext(@"g3");
    settle();
    CHECK(!SGLyricsFetching(@"g2") && SGLyricsFetching(@"g3") && [sg_asked isEqualToArray:(@[@"binilyrics:g2", @"binilyrics:g3"])]);
    CHECK([fetch(@"g2").provider isEqualToString:@"LRCLIB"] && [fetch(@"g3").provider isEqualToString:@"LRCLIB"]);
    // Asked for already, or saved, it makes no request.
    [sg_asked removeAllObjects];
    SGLyricsPrefetchNext(@"g2");
    drain();
    SGLyricsRestoreKept(@"g3", nil);
    SGLyricsPrefetchNext(@"g3");
    settle();
    CHECK(!sg_asked.count && [SGLyricsKeptAnswer(@"g3") karaokeLines].count);
    // A pair to join waits for Musixmatch with its partner. While Musixmatch is paused it is sent nothing, so nothing waits.
    joining(@[@"binilyrics", @"netease", @"musixmatch"], YES, YES);
    sg_answers[@"netease"] = timingWords(@"NetEase", song);
    [sg_asked removeAllObjects];
    SGLyricsPrefetchNext(@"g4");
    settle();
    CHECK([sg_asked isEqualToArray:@[@"binilyrics:g4"]] && SGLyricsFetching(@"g4"));
    sg_quiet = YES;
    SGLyricsPrefetchNext(@"g5");
    settle();
    CHECK([sg_asked containsObject:@"netease:g5"] && !SGLyricsFetching(@"g5"));
    sg_quiet = NO;
    // Musixmatch first in the order: nothing is asked ahead, and it is asked as soon as the song plays.
    joining(@[@"musixmatch", @"lrclib"], NO, YES);
    [sg_asked removeAllObjects];
    SGLyricsPrefetchNext(@"g6");
    settle();
    CHECK(!sg_asked.count && SGLyricsFetching(@"g6"));
    SGLyricsPlaying(@"g6", nil);
    settle();
    CHECK([sg_asked isEqualToArray:(@[@"musixmatch:g6", @"lrclib:g6"])] && [[SGLyricsKeptAnswer(@"g6") provider] isEqualToString:@"LRCLIB"]);
    // What answers before the names it plays under have settled is not shown early: it can be another recording's.
    joining(@[@"binilyrics", @"netease"], NO, YES);
    [sg_hung setSet:[NSSet setWithObject:@"netease"]];
    SGLyricsNoteSpotifyHas(@"g7", NO);
    NSDate *from = NSDate.date;
    SGLyricsPlaying(@"g7", nil);
    while (!sg_shown[@"g7"] && -from.timeIntervalSinceNow < 1) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    CHECK(-from.timeIntervalSinceNow >= 0.45 * SGLyricsSecond && shows(@"g7", @"BiniLyrics", song));
    sg_out[@"netease"]();
}

int main(int argc, char **argv) {
    @autoreleasepool {
        sg_shown = [NSMutableDictionary dictionary];
        sg_askedAgain = [NSMutableArray array];
        sg_answers = [NSMutableDictionary dictionary];
        sg_asked = [NSMutableArray array];
        sg_forgotten = [NSMutableArray array];
        sg_hung = [NSMutableSet set];
        sg_out = [NSMutableDictionary dictionary];
        // The saved lyrics in a folder of this run's own, so nothing a run before saved answers here.
        NSURL *saved = [[NSURL fileURLWithPath:@(getenv("TMPDIR") ?: "/tmp")] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        SGLyricsCacheUseFolder(sg_savedIn = saved);
        // The order, read from the defaults, without writing the Mac's.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"musixmatch", @"lrclib", @"netease", @"genius"]}
                                                       forName:NSArgumentDomain];
        sg_answers[@"musixmatch"] = lines(YES);
        sg_answers[@"lrclib"] = lines(YES);
        sg_answers[@"netease"] = lines(YES);
        sg_answers[@"genius"] = lines(NO);

        // The walk stops at the first timed answer, the order's first, and its answer is nobody's pick.
        SGLyricsResult *got = fetch(@"t1");
        CHECK([got.provider isEqualToString:@"Musixmatch"] && got.synced && !got.picked);
        CHECK([sg_asked isEqualToArray:@[@"musixmatch:t1"]]);

        // A pick from the player's ⋯: the source's answer is the track's, marked as the pick's, and shows.
        NSDictionary *offered = offers(@"t1");
        CHECK(offered[@"musixmatch"] && offered[@"lrclib"] && offered[@"netease"]);
        SGLyricsChooseSource(@"t1", @"lrclib");
        got = fetch(@"t1");
        CHECK([got.provider isEqualToString:@"LRCLIB"] && got.picked && [SGLyricsChosenSource(@"t1") isEqualToString:@"lrclib"]);
        CHECK(sg_shown[@"t1"] == got.karaokeLines && [SGLyricsCreditFor(@"t1") isEqualToString:@"LRCLIB"]);

        // A later walk asks the pick first, and its lines are the walk's answer, as the pick's. Without the pick's saved
        // lyrics, as a local file's: with them no source is asked (below).
        walkOthers(NO);
        SGLyricsCacheDropPick(@"t1");
        [sg_asked removeAllObjects];
        got = fetch(@"t1");
        CHECK([sg_asked isEqualToArray:@[@"lrclib:t1"]]);
        CHECK([got.provider isEqualToString:@"LRCLIB"] && got.picked);

        // The pick's request fails: the pick stands, the walk goes on, and its answer is kept as the order's
        // rather than as the pick's, so Spotify's own lines weigh against it. The next walk asks the pick again.
        walkOthers(NO);
        SGLyricsCacheDropPick(@"t1");
        sg_answers[@"lrclib"] = failing();
        [sg_asked removeAllObjects];
        got = fetch(@"t1");
        CHECK([sg_asked isEqualToArray:(@[@"lrclib:t1", @"musixmatch:t1"])]);
        CHECK([got.provider isEqualToString:@"Musixmatch"] && !got.picked && [SGLyricsChosenSource(@"t1") isEqualToString:@"lrclib"]);
        CHECK(fetch(@"t1") == got);   // kept
        sg_answers[@"lrclib"] = lines(YES);
        walkOthers(NO);
        got = fetch(@"t1");
        CHECK([got.provider isEqualToString:@"LRCLIB"] && got.picked);

        // The pick has nothing: dropped, and the walk's answer is the order's.
        walkOthers(NO);
        SGLyricsCacheDropPick(@"t1");
        sg_answers[@"lrclib"] = nil;
        got = fetch(@"t1");
        CHECK([got.provider isEqualToString:@"Musixmatch"] && !got.picked && !SGLyricsChosenSource(@"t1"));
        sg_answers[@"lrclib"] = lines(YES);

        // A pick made while the walk runs stands, with the walk begun on an earlier pick. That walk asked the
        // earlier pick first, so its answer is not what the order would choose: Automatic puts back what the
        // track showed before any pick, and the next request walks the order again.
        NSArray<SGKaraokeLine *> *spotify = SGKaraokeStaticLines(@[@"s"]);
        sg_shown[@"t2"] = spotify;
        offers(@"t2");
        SGLyricsChooseSource(@"t2", @"lrclib");
        CHECK(![sg_shown[@"t2"] isEqualToArray:spotify]);
        walkOthers(NO);
        SGLyricsCacheDropPick(@"t2");
        sg_held = @"lrclib";
        __block SGLyricsResult *late = nil;
        SGLyricsFetch(@"t2", ^(SGLyricsResult *result) { late = result; });
        pump(^BOOL { return sg_release != nil; });
        SGLyricsChooseSource(@"t2", @"netease");
        sg_held = nil;
        sg_release();
        sg_release = nil;
        pump(^BOOL { return late != nil; });
        CHECK([late.provider isEqualToString:@"NetEase"] && late.picked && [SGLyricsChosenSource(@"t2") isEqualToString:@"netease"]);
        SGLyricsChooseAutomatic(@"t2");
        CHECK(!SGLyricsChosenSource(@"t2") && [sg_shown[@"t2"] isEqualToArray:spotify] && [SGLyricsCreditFor(@"t2") isEqualToString:@"Spotify"]);
        [sg_asked removeAllObjects];
        got = fetch(@"t2");
        CHECK([sg_asked isEqualToArray:@[@"musixmatch:t2"]] && [got.provider isEqualToString:@"Musixmatch"] && !got.picked);

        // Automatic once what it puts back is forgotten, 40 picks later: the track is asked for again as on a
        // first play, and the lines it shows are never dropped for none.
        offers(@"t3");
        SGLyricsChooseSource(@"t3", @"lrclib");
        walkOthers(YES);
        CHECK([SGLyricsChosenSource(@"t3") isEqualToString:@"lrclib"]);
        [sg_answers removeAllObjects];
        SGLyricsChooseAutomatic(@"t3");
        pump(^BOOL { return sg_askedAgain.count > 0; });
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        CHECK(!SGLyricsChosenSource(@"t3") && [sg_askedAgain isEqualToArray:@[@"t3"]] && !sg_shown[@"t3"]);
        CHECK(!fetch(@"t3"));

        // Prefer word-by-word timing (#111): a timed imported file first in the order ends the walk, though it is
        // timed by the line. Below a source timed as finely, it does not: the first in the order among equals stays.
        sg_answers[@"importedLRC"] = lines(YES);
        sg_answers[@"musixmatch"] = lines(YES);
        sg_answers[@"lrclib"] = lines(YES);
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"importedLRC", @"musixmatch", @"lrclib"],
                                                                 SGKeyLyricsPreferWordTiming: @YES} forName:NSArgumentDomain];
        SGPrefsChanged();
        [sg_asked removeAllObjects];
        got = fetch(@"t4");
        CHECK([sg_asked isEqualToArray:@[@"importedLRC:t4"]] && [got.provider isEqualToString:@"Imported lyrics"]);
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"musixmatch", @"importedLRC", @"lrclib"],
                                                                 SGKeyLyricsPreferWordTiming: @YES} forName:NSArgumentDomain];
        SGPrefsChanged();
        [sg_asked removeAllObjects];
        got = fetch(@"t5");
        CHECK([sg_asked isEqualToArray:(@[@"musixmatch:t5", @"importedLRC:t5", @"lrclib:t5"])] && [got.provider isEqualToString:@"Musixmatch"]);

        // Saved lyrics (LyricsCache.m). A walk's answer is read back from disk once the walk has forgotten it, with
        // no source asked: the lines, their timing, the page's text and the credit as they were.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"musixmatch", @"lrclib"]} forName:NSArgumentDomain];
        SGPrefsChanged();
        sg_answers[@"importedLRC"] = nil;
        sg_answers[@"musixmatch"] = ^SGLyricsResult *{
            SGLyricsResult *result = lines(YES)();
            SGLyricsLink *link = [SGLyricsLink new];
            link.title = @"maker";
            link.url = [NSURL URLWithString:@"https://example.com/maker"];
            result.creditLinks = @[link];
            result.creditRequired = YES;
            result.provider = @"Musixmatch";
            return result;
        };
        SGLyricsResult *first = fetch(@"c1");
        walkOthers(NO);
        sg_answers[@"musixmatch"] = lines(YES);
        [sg_asked removeAllObjects];
        got = fetch(@"c1");
        CHECK(!sg_asked.count && got != first && !got.picked && got.synced && [got.provider isEqualToString:@"Musixmatch"]);
        CHECK([got.texts isEqualToArray:first.texts] && [got.starts isEqualToArray:first.starts] && got.karaokeLines.count == 2);
        CHECK(got.karaokeLines[1].start == 2000 && [SGKaraokeLineText(got.karaokeLines[1]) isEqualToString:@"b"]);
        CHECK(got.creditRequired && got.creditLinks.count == 1 && [got.creditLinks[0].url.host isEqualToString:@"example.com"] && [got.creditLinks[0].title isEqualToString:@"maker"]);
        CHECK(SGLyricsCreditRequired(@"Musixmatch"));

        // "No lyrics" is saved apart from the lyrics: once the walk has forgotten it, no source is asked for a week.
        NSURL *noneFile = [saved URLByAppendingPathComponent:@"None/c2.plist"];
        BOOL (^saysNone)(NSString *) = ^BOOL(NSString *track) {   // from its file, with sources that would have it now
            walkOthers(NO);
            sg_answers[@"musixmatch"] = nil;
            sg_answers[@"lrclib"] = lines(YES);
            [sg_asked removeAllObjects];
            SGLyricsResult *found = fetch(track);
            CHECK(!found == !sg_asked.count);
            return !found && !SGLyricsMayHave(track);
        };
        SGAnswer refusing = ^SGLyricsResult *{ SGLyricsNoteRefusal(@"musixmatch"); return nil; };
        void (^none)(NSString *) = ^(NSString *track) {
            sg_answers[@"musixmatch"] = sg_answers[@"lrclib"] = nil;
            CHECK(!fetch(track));
        };
        none(@"c2");
        CHECK(saysNone(@"c2") && saysNone(@"c2"));
        // A week later it is asked for again, and the lyrics found take the file's place.
        [noneFile setResourceValue:[NSDate dateWithTimeIntervalSinceNow:-8 * 24 * 3600.0] forKey:NSURLContentModificationDateKey error:nil];
        CHECK(!saysNone(@"c2") && SGLyricsMayHave(@"c2"));
        drain();
        CHECK(![NSFileManager.defaultManager fileExistsAtPath:noneFile.path]);
        // Nor does a file count that is damaged, or was written under another order or by another version.
        none(@"z1");
        drain();
        NSURL *damaged = [saved URLByAppendingPathComponent:@"None/z1.plist"];
        NSData *whole = [NSData dataWithContentsOfURL:damaged];
        CHECK(whole.length);
        [[whole subdataWithRange:NSMakeRange(0, whole.length / 2)] writeToURL:damaged atomically:YES];
        CHECK(!saysNone(@"z1"));
        for (NSString *key in @[@"order", @"version", @"track", @"leftToSpotify"]) {
            NSString *track = [@"z" stringByAppendingString:key];
            none(track);
            drain();
            NSURL *file = [saved URLByAppendingPathComponent:[NSString stringWithFormat:@"None/%@.plist", track]];
            NSMutableDictionary *other = [NSMutableDictionary dictionaryWithContentsOfURL:file];
            CHECK(other[key]);
            other[key] = @"another";
            [other writeToURL:file atomically:YES];
            CHECK(!saysNone(track));
        }
        // It is not saved when a request failed, or a source refused.
        for (SGAnswer unsure in @[failing(), refusing]) {
            NSString *track = unsure == refusing ? @"z3" : @"z2";
            sg_answers[@"musixmatch"] = unsure;
            sg_answers[@"lrclib"] = nil;
            CHECK(!fetch(track) && !saysNone(track));
        }
        // Nor when the song's length is not known: NetEase is not asked then.
        sg_length = 0;
        none(@"z10");
        sg_length = 200;
        CHECK(!saysNone(@"z10"));
        // Not even when another source gives it: by then NetEase may have been passed by.
        sg_length = 0;
        sg_answers[@"musixmatch"] = ^SGLyricsResult *{ SGLyricsResult *result = [SGLyricsResult new]; result.seconds = 200; return result; };
        sg_answers[@"lrclib"] = nil;
        CHECK(!fetch(@"z11").texts.count);
        sg_length = 200;
        CHECK(!saysNone(@"z11"));
        // Fetch Lyrics Again while the sources are being asked: what they answer is of a new ask.
        sg_answers[@"musixmatch"] = nil;
        sg_held = @"lrclib";
        __block SGLyricsResult *fresh = nil;
        SGLyricsFetch(@"z12", ^(SGLyricsResult *result) { fresh = result; });
        pump(^BOOL { return sg_release != nil; });
        dispatch_block_t old = sg_release;
        sg_release = nil;
        sg_held = nil;
        sg_answers[@"lrclib"] = lines(YES);
        SGLyricsFetchAgain(@"z12");
        old();
        pump(^BOOL { return fresh != nil; });
        [sg_forgotten removeAllObjects];
        CHECK(fresh.texts.count);
        // An instrumental is, unless a source above the one that says so failed.
        SGAnswer noWords = ^SGLyricsResult *{ SGLyricsResult *result = [SGLyricsResult new]; result.instrumental = YES; return result; };
        sg_answers[@"musixmatch"] = nil;
        sg_answers[@"lrclib"] = noWords;
        CHECK(!fetch(@"z4") && saysNone(@"z4"));
        sg_answers[@"musixmatch"] = failing();
        sg_answers[@"lrclib"] = noWords;
        CHECK(!fetch(@"z5") && !saysNone(@"z5"));
        // Genius is left out for a song that Spotify has lyrics for: the answer counts while Spotify does.
        order(@[@"musixmatch", @"genius"], NO);
        SGLyricsNoteSpotifyHas(@"z8", YES);
        sg_answers[@"musixmatch"] = nil;
        sg_answers[@"genius"] = lines(NO);
        CHECK(!fetch(@"z8"));
        walkOthers(NO);
        sg_answers[@"musixmatch"] = nil;
        [sg_asked removeAllObjects];
        CHECK(!fetch(@"z8") && !sg_asked.count);
        walkOthers(NO);
        sg_answers[@"musixmatch"] = nil;
        [sg_asked removeAllObjects];
        SGLyricsNoteSpotifyHas(@"z8", NO);
        CHECK(fetch(@"z8") && [sg_asked isEqualToArray:(@[@"musixmatch:z8", @"genius:z8"])]);
        // A song listed under other names than it plays under is asked for again under its own.
        order(@[@"musixmatch", @"lrclib"], NO);
        none(@"z9");
        CHECK(saysNone(@"z9"));
        plays(@"z9", @"a (Live)", @"b", 200);
        settle();
        CHECK(fetch(@"z9") && sg_asked.count);
        SGLyricsPlaying(@"z0", nil);
        settle();
        // Fetch Lyrics Again forgets it, as deleting the saved lyrics does, with what memory has.
        none(@"z6");
        CHECK(saysNone(@"z6"));
        SGLyricsFetchAgain(@"z6");
        CHECK(fetch(@"z6"));
        [sg_forgotten removeAllObjects];
        none(@"z7");
        CHECK(!SGLyricsMayHave(@"z7"));
        SGLyricsCacheDelete(nil);
        SGLyricsDropNone();
        sg_answers[@"lrclib"] = lines(YES);
        CHECK(SGLyricsMayHave(@"z7") && fetch(@"z7"));
        // The deleted folder took the lyrics this check goes on with.
        sg_answers[@"musixmatch"] = lines(YES);
        SGLyricsFetchAgain(@"c1");
        [sg_forgotten removeAllObjects];
        fetch(@"c1");

        // Nor is an answer found while a request failed, which may be the lesser one.
        sg_answers[@"musixmatch"] = failing();
        sg_answers[@"lrclib"] = lines(NO);
        CHECK(!fetch(@"c3").synced);
        walkOthers(NO);
        [sg_asked removeAllObjects];
        CHECK(fetch(@"c3").synced && [sg_asked isEqualToArray:@[@"musixmatch:c3"]]);
        // Timed lines are, for a day, and for another while the source above still cannot say. Then it has its turn.
        sg_answers[@"musixmatch"] = failing();
        sg_answers[@"lrclib"] = lines(YES);
        order(@[@"musixmatch", @"lrclib", @"netease"], NO);
        SGAnswer netease = sg_answers[@"netease"];
        sg_answers[@"netease"] = lines(YES);
        CHECK([fetch(@"c3d").provider isEqualToString:@"LRCLIB"]);
        for (NSUInteger day = 0; day < 2; day++) {
            drain();
            SGLyricsRestoreKept(@"c3d", nil);
            [sg_asked removeAllObjects];
            CHECK([fetch(@"c3d").provider isEqualToString:@"LRCLIB"] && !sg_asked.count);
            aDayLater(@"c3d");
            CHECK([fetch(@"c3d").provider isEqualToString:@"LRCLIB"] && [sg_asked isEqualToArray:(@[@"musixmatch:c3d", @"lrclib:c3d"])]);
        }
        // With their own source failing too they stand, though one below has the song; else what the walk found takes their place.
        aDayLater(@"c3d");
        sg_answers[@"lrclib"] = failing();
        CHECK([fetch(@"c3d").provider isEqualToString:@"LRCLIB"]);
        aDayLater(@"c3d");
        sg_answers[@"lrclib"] = nil;
        CHECK([fetch(@"c3d").provider isEqualToString:@"NetEase"]);
        // Line timed for a month by then, the day still holds.
        drain();
        SGLyricsRestoreKept(@"c3d", nil);
        CHECK([[saved URLByAppendingPathComponent:@"c3d.plist"] setResourceValue:[NSDate dateWithTimeIntervalSinceNow:-31 * 24 * 3600.0] forKey:NSURLContentModificationDateKey error:nil]);
        [sg_asked removeAllObjects];
        CHECK([fetch(@"c3d").provider isEqualToString:@"NetEase"] && !sg_asked.count);
        aDayLater(@"c3d");
        sg_answers[@"lrclib"] = lines(YES);
        sg_answers[@"musixmatch"] = lines(YES);
        CHECK([fetch(@"c3d").provider isEqualToString:@"Musixmatch"]);
        drain();
        CHECK(![NSDictionary dictionaryWithContentsOfURL:[saved URLByAppendingPathComponent:@"c3d.plist"]][@"askAgain"]);
        sg_answers[@"netease"] = netease;
        order(@[@"musixmatch", @"lrclib"], NO);

        // Saved while "Any" took the first translation: one the iPhone's languages do not have goes as the file is read, with no request.
        // One the listener had made stays.
        NSArray<SGKaraokeLine *> *foreign = SGKaraokeEstimatedLines(@[@1000, @5000], @[@"made up one", @"made up two"]);
        foreign[0].translation = @"那艘红色的小船今天早上静静地停在河边等着我们一起回家";
        foreign[1].translation = @"mine";
        foreign[1].translationMade = YES;
        SGLyricsResult *withChinese = [SGLyricsResult new];
        withChinese.provider = @"Musixmatch";
        withChinese.synced = withChinese.wordTimed = YES;
        withChinese.karaokeLines = foreign;
        sg_answers[@"musixmatch"] = ^{ return withChinese; };
        phoneSpeaks(@[@"zh-Hans", @"en"]);
        fetch(@"c9");
        walkOthers(NO);
        CHECK([fetch(@"c9").karaokeLines[0].translation isEqualToString:foreign[0].translation]);
        phoneSpeaks(@[@"en"]);
        walkOthers(NO);
        [sg_asked removeAllObjects];
        SGLyricsResult *left = fetch(@"c9");
        CHECK(left.karaokeLines.count == 2 && !left.karaokeLines[0].translation && [left.karaokeLines[1].translation isEqualToString:@"mine"] && !sg_asked.count);
        sg_answers[@"musixmatch"] = lines(YES);

        // KuGou's saved with its credits: without them as the file is read, with no request.
        SGLyricsResult *credited = [SGLyricsResult new];
        credited.provider = @"KuGou";
        credited.synced = credited.wordTimed = YES;
        credited.karaokeLines = SGKaraokeEstimatedLines(@[@0, @1000, @5000], @[@"词：某人", @"made up one", @"made up two"]);
        sg_answers[@"musixmatch"] = ^{ return credited; };
        fetch(@"ca");
        walkOthers(NO);
        [sg_asked removeAllObjects];
        left = fetch(@"ca");
        CHECK(left.karaokeLines.count == 2 && left.karaokeLines[0].start == 1000 && !sg_asked.count);
        // The file loses them as well, once, and keeps the day it was fetched, its language and a translation not shown here.
        NSURL *creditedFile = [saved URLByAppendingPathComponent:@"ca.plist"];
        credited = [SGLyricsResult new];
        credited.provider = @"KuGou";
        credited.synced = credited.wordTimed = YES;
        credited.karaokeLines = SGKaraokeEstimatedLines(@[@0, @1000, @5000], @[@"词：某人", @"made up one ****", @"made up two"]);
        credited.karaokeLines[1].translation = @"红船";
        SGLyricsCacheDelete(@"ca");
        phoneSpeaks(@[@"zh-Hans"]);
        walkOthers(NO);
        sg_answers[@"musixmatch"] = ^{ return credited; };
        fetch(@"ca");
        phoneSpeaks(@[@"en"]);
        pump(^BOOL { return [NSDictionary dictionaryWithContentsOfURL:creditedFile] != nil; });
        NSDate *fetchedAt = [NSDate dateWithTimeIntervalSince1970:1700000000];
        [creditedFile setResourceValue:fetchedAt forKey:NSURLContentModificationDateKey error:nil];
        NSString *fileLanguage = [NSDictionary dictionaryWithContentsOfURL:creditedFile][@"language"];
        walkOthers(NO);
        left = fetch(@"ca");
        pump(^BOOL { return [[NSDictionary dictionaryWithContentsOfURL:creditedFile][@"lines"] count] == 2; });
        NSDictionary *cut = [NSDictionary dictionaryWithContentsOfURL:creditedFile];
        CHECK([cut[@"lines"] count] == 2 && [cut[@"lines"][0][@"tr"] isEqualToString:@"红船"] && !left.karaokeLines[0].translation && [cut[@"language"] isEqualToString:fileLanguage]);
        NSDate *fetchedStill;
        [[NSURL fileURLWithPath:creditedFile.path] getResourceValue:&fetchedStill forKey:NSURLContentModificationDateKey error:nil];
        CHECK([fetchedStill isEqualToDate:fetchedAt]);
        // So filled words find their file.
        left.starsAskAgain = NSDate.date;
        SGLyricsCacheSaveWords(@"ca", left);
        pump(^BOOL { return [NSDictionary dictionaryWithContentsOfURL:creditedFile][@"starsAskAgain"] != nil; });
        CHECK([NSDictionary dictionaryWithContentsOfURL:creditedFile][@"starsAskAgain"]);
        sg_answers[@"musixmatch"] = lines(YES);

        // Lyrics saved in another translation language are asked for again.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"musixmatch", @"lrclib"], SGKeyLyricsTranslationLanguage: @1} forName:NSArgumentDomain];
        SGPrefsChanged();
        walkOthers(NO);
        sg_answers[@"musixmatch"] = lines(YES);
        [sg_asked removeAllObjects];
        CHECK(fetch(@"c1") && [sg_asked isEqualToArray:@[@"musixmatch:c1"]]);
        walkOthers(NO);
        [sg_asked removeAllObjects];
        CHECK(fetch(@"c1") && !sg_asked.count);
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"musixmatch", @"lrclib"]} forName:NSArgumentDomain];
        SGPrefsChanged();
        walkOthers(NO);
        sg_answers[@"musixmatch"] = lines(YES);
        [sg_asked removeAllObjects];
        CHECK(fetch(@"c1") && [sg_asked isEqualToArray:@[@"musixmatch:c1"]]);

        // A pick is not saved as the order's answer; a file saved under another order is not read.
        walkOthers(NO);
        offers(@"c1");
        SGLyricsChooseSource(@"c1", @"lrclib");
        SGLyricsChooseAutomatic(@"c1");
        walkOthers(NO);
        [sg_asked removeAllObjects];
        CHECK([fetch(@"c1").provider isEqualToString:@"Musixmatch"] && !sg_asked.count);
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"lrclib", @"musixmatch"]} forName:NSArgumentDomain];
        SGPrefsChanged();
        walkOthers(NO);
        sg_answers[@"lrclib"] = lines(YES);
        [sg_asked removeAllObjects];
        CHECK([fetch(@"c1").provider isEqualToString:@"LRCLIB"] && [sg_asked isEqualToArray:@[@"lrclib:c1"]]);

        // The user's own file stands over saved lyrics, imported after they were saved or not, and is not saved.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{SGKeyLyricsProviders: @[@"importedLRC", @"lrclib", @"musixmatch"]} forName:NSArgumentDomain];
        SGPrefsChanged();
        walkOthers(NO);
        [sg_asked removeAllObjects];
        CHECK([fetch(@"c1").provider isEqualToString:@"LRCLIB"] && [sg_asked isEqualToArray:@[@"importedLRC:c1"]]);
        walkOthers(NO);
        sg_answers[@"importedLRC"] = lines(YES);
        CHECK([fetch(@"c1").provider isEqualToString:@"Imported lyrics"]);
        walkOthers(NO);
        sg_answers[@"importedLRC"] = nil;
        [sg_asked removeAllObjects];
        CHECK([fetch(@"c1").provider isEqualToString:@"LRCLIB"] && [sg_asked isEqualToArray:@[@"importedLRC:c1"]]);

        // Lyrics timed by the line are asked for again 30 days after they were fetched. Until the sources answer
        // with every one heard, the saved ones stand; then the new answer is the saved one.
        NSURL *file = [saved URLByAppendingPathComponent:@"c1.plist"];
        void (^age)(void) = ^{
            walkOthers(NO);
            drain();
            CHECK([NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSinceNow:-31 * 24 * 3600.0]}
                                                 ofItemAtPath:file.path error:nil]);
            // That set the access date as well, which would make the file the first to go.
            CHECK([file setResourceValue:[NSDate date] forKey:NSURLContentAccessDateKey error:nil]);
        };
        age();
        sg_answers[@"lrclib"] = failing();
        sg_answers[@"musixmatch"] = nil;
        [sg_asked removeAllObjects];
        got = fetch(@"c1");
        CHECK([got.provider isEqualToString:@"LRCLIB"] && [sg_asked containsObject:@"lrclib:c1"]);
        sg_answers[@"lrclib"] = nil;
        sg_answers[@"musixmatch"] = lines(YES);
        walkOthers(NO);
        CHECK([fetch(@"c1").provider isEqualToString:@"Musixmatch"]);
        walkOthers(NO);
        [sg_asked removeAllObjects];
        CHECK([fetch(@"c1").provider isEqualToString:@"Musixmatch"] && [sg_asked isEqualToArray:@[@"importedLRC:c1"]]);

        // A read sets the file's access date and leaves the date it was fetched alone.
        NSDate *fetched = [NSDate dateWithTimeIntervalSinceNow:-3600], *read = nil, *modified = nil;
        walkOthers(NO);
        drain();
        CHECK([file setResourceValue:fetched forKey:NSURLContentModificationDateKey error:nil]);
        CHECK([file setResourceValue:fetched forKey:NSURLContentAccessDateKey error:nil]);
        fetch(@"c1");
        [file removeAllCachedResourceValues];
        [file getResourceValue:&read forKey:NSURLContentAccessDateKey error:nil];
        [file getResourceValue:&modified forKey:NSURLContentModificationDateKey error:nil];
        CHECK(read.timeIntervalSinceNow > -60 && fabs([modified timeIntervalSinceDate:fetched]) < 2);

        // Fetch Lyrics Again: the pick, the saved lyrics and the sources' own answers go, and the track is asked for.
        [sg_askedAgain removeAllObjects];
        offers(@"c1");
        SGLyricsChooseSource(@"c1", @"musixmatch");
        SGLyricsFetchAgain(@"c1");
        CHECK(!SGLyricsChosenSource(@"c1") && [sg_askedAgain isEqualToArray:@[@"c1"]] && [sg_forgotten isEqualToArray:@[@"c1"]]);
        sg_answers[@"lrclib"] = lines(YES);
        [sg_asked removeAllObjects];
        CHECK([fetch(@"c1").provider isEqualToString:@"LRCLIB"] && [sg_asked isEqualToArray:(@[@"importedLRC:c1", @"lrclib:c1"])]);

        // Starred words (LyricsWords.m). The lyrics go out as they are, and the words come in after them, in the lines
        // shown and in the page's text, from the next source that has them. The credit and the timing stay.
        NSArray *keys = @[@"binilyrics", @"musixmatch", @"netease", @"lrclib", @"genius"];
        NSString *stars = @"I keep the gr**n lamp/Walk along the wall", *full = @"I keep the green lamp/Walk along the wall";
        SGAnswer starred = saying(@"BiniLyrics", YES, [stars componentsSeparatedByString:@"/"]);
        SGAnswer clear = saying(@"NetEase", YES, [full componentsSeparatedByString:@"/"]);
        void (^sources)(void) = ^{
            sg_answers[@"binilyrics"] = nil;   // the others have nothing starred out to look for
            walkOthers(NO);
            sg_answers[@"importedLRC"] = nil;
            sg_answers[@"binilyrics"] = starred;
            sg_answers[@"musixmatch"] = nil;
            sg_answers[@"netease"] = clear;
            sg_answers[@"lrclib"] = clear;
            sg_answers[@"genius"] = nil;
            [sg_asked removeAllObjects];
        };
        order(keys, YES);
        sources();
        CHECK([play(@"w1") isEqualToString:stars]);
        got = fetch(@"w1");
        CHECK([shownText(got.karaokeLines) isEqualToString:full] && [shownText(sg_shown[@"w1"]) isEqualToString:full]);
        CHECK([got.texts isEqualToArray:(@[@"I keep the green lamp", @"Walk along the wall", @""])] && [got.provider isEqualToString:@"BiniLyrics"]);
        CHECK(got.karaokeLines[1].start == 2000 && got.karaokeLines.count == 2);
        CHECK([sg_asked isEqualToArray:(@[@"binilyrics:w1", @"musixmatch:w1", @"netease:w1"])]);   // and no further

        // Played again after a relaunch: the words are read back with the lyrics, no source asked, and switching it off
        // shows what the source gave.
        drain();
        sources();
        CHECK([play(@"w1") isEqualToString:full] && !sg_asked.count);
        order(keys, NO);
        SGLyricsFillWordsChanged();
        got = fetch(@"w1");
        CHECK([shownText(got.karaokeLines) isEqualToString:stars] && [shownText(sg_shown[@"w1"]) isEqualToString:stars] && [got.texts[0] containsString:@"**"]);
        sources();
        CHECK([play(@"w1") isEqualToString:stars] && !sg_asked.count);
        order(keys, YES);
        SGLyricsFillWordsChanged();
        CHECK([shownText(fetch(@"w1").karaokeLines) isEqualToString:full] && [shownText(sg_shown[@"w1"]) isEqualToString:full] && !sg_asked.count);

        // Off, no other source is asked. Switched on, the playing song's are looked for at once.
        order(keys, NO);
        sources();
        play(@"w2");
        CHECK([sg_asked isEqualToArray:@[@"binilyrics:w2"]] && [shownText(sg_shown[@"w2"]) isEqualToString:stars]);
        sg_playing = @"w2";
        order(keys, YES);
        SGLyricsFillWordsChanged();
        play(@"w2");
        CHECK([shownText(sg_shown[@"w2"]) isEqualToString:full]);
        sg_playing = nil;

        // Nothing starred out, nothing asked.
        sources();
        sg_answers[@"binilyrics"] = clear;
        play(@"w3");
        CHECK([sg_asked isEqualToArray:@[@"binilyrics:w3"]]);

        // Dashes that pause ask nothing; one that stands for a word asks as a star does.
        sources();
        sg_answers[@"binilyrics"] = saying(@"BiniLyrics", YES, @[@"I keep the – green lamp", @"Walk– along the wall -"]);
        play(@"d1");
        CHECK([sg_asked isEqualToArray:@[@"binilyrics:d1"]]);
        sources();
        sg_answers[@"binilyrics"] = saying(@"BiniLyrics", YES, @[@"I keep the –, lamp", @"Walk along the wall"]);
        play(@"d2");
        CHECK([shownText(sg_shown[@"d2"]) isEqualToString:@"I keep the green, lamp/Walk along the wall"]);
        CHECK([sg_asked isEqualToArray:(@[@"binilyrics:d2", @"musixmatch:d2", @"netease:d2"])]);
        // LRCLIB the only source: another of its own copies has the word. Saved before dashes were looked at (the file
        // has no date to ask again after), the song is filled when it next plays, its lyrics not fetched again.
        order(@[@"lrclib"], NO);
        sources();
        sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, @[@"I keep the –, lamp", @"Walk along the wall"]);
        sg_answers[@"lrclib copies"] = clear;
        play(@"d3");
        drain();
        CHECK(![NSDictionary dictionaryWithContentsOfURL:[saved URLByAppendingPathComponent:@"d3.plist"]][@"starsAskAgain"]);
        sources();
        order(@[@"lrclib"], YES);
        play(@"d3");
        CHECK([shownText(sg_shown[@"d3"]) isEqualToString:@"I keep the green, lamp/Walk along the wall"] && [sg_asked isEqualToArray:@[@"lrclib copies:d3"]]);
        drain();
        sources();
        CHECK([play(@"d3") isEqualToString:@"I keep the green, lamp/Walk along the wall"] && !sg_asked.count);
        sg_answers[@"lrclib copies"] = nil;
        order(keys, YES);

        // A date to ask again after from a build whose matcher knew fewer forms (no number beside it, or a lower one) does
        // not hold a saved song back: the order's answer or a pick, past its time or not. It is asked about once.
        for (int kind = 0; kind < 8; kind++) {
            BOOL pick = kind & 1, expired = kind & 2, numbered = kind & 4;
            NSString *track = [NSString stringWithFormat:@"o%d", kind], *dashes = @"I keep the –, lamp/Walk along the wall";
            order(@[@"lrclib"], NO);
            sources();
            sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, [dashes componentsSeparatedByString:@"/"]);
            if (pick) {
                offers(track);
                SGLyricsChooseSource(track, @"lrclib");
            } else play(track);
            drain();
            NSURL *url = [pick ? [saved URLByAppendingPathComponent:@"Picked"] : saved URLByAppendingPathComponent:[track stringByAppendingString:@".plist"]];
            NSMutableDictionary *before = [[NSDictionary dictionaryWithContentsOfURL:url] mutableCopy];
            before[@"starsAskAgain"] = [NSDate dateWithTimeIntervalSinceNow:20 * 24 * 3600];
            if (numbered) before[@"starsMatcher"] = @(SGLyricsMatcherForms - 1);
            CHECK([before writeToURL:url error:nil]);
            sources();
            if (expired) CHECK([url setResourceValue:[NSDate dateWithTimeIntervalSinceNow:-31 * 24 * 3600.0] forKey:NSURLContentModificationDateKey error:nil]);
            sg_answers[@"lrclib"] = failing();
            order(@[@"lrclib"], YES);
            CHECK([play(track) isEqualToString:dashes]);   // the saved lyrics, not thrown away
            NSString *copies = [@"lrclib copies:" stringByAppendingString:track];
            CHECK([sg_asked.lastObject isEqualToString:copies] && sg_asked.count == (expired ? 2 : 1) && [shownText(sg_shown[track]) isEqualToString:dashes]);
            drain();
            CHECK([[NSDictionary dictionaryWithContentsOfURL:url][@"starsMatcher"] isEqual:@(SGLyricsMatcherForms)]);
            walkOthers(YES);
            sources();
            sg_answers[@"lrclib copies"] = clear;
            play(track);
            CHECK(![sg_asked containsObject:copies] && (!pick || fetch(track).picked));
            // With a word to be had, the first of those plays fills it.
            drain();
            CHECK([before writeToURL:url error:nil]);
            walkOthers(NO);
            [sg_asked removeAllObjects];
            play(track);
            CHECK([sg_asked isEqualToArray:@[copies]] && [shownText(sg_shown[track]) isEqualToString:@"I keep the green, lamp/Walk along the wall"]);
            sg_answers[@"lrclib copies"] = nil;
        }
        order(keys, YES);

        // No source has the word: every one is asked once, and none on the next play, after a relaunch too.
        sources();
        sg_answers[@"netease"] = saying(@"NetEase", YES, @[@"I keep the brown lamp", @"Walk along the wall"]);
        sg_answers[@"lrclib"] = starred;
        play(@"w4");
        CHECK([sg_asked isEqualToArray:(@[@"binilyrics:w4", @"musixmatch:w4", @"netease:w4", @"lrclib:w4", @"genius:w4"])]);
        CHECK([shownText(sg_shown[@"w4"]) isEqualToString:stars]);
        [sg_asked removeAllObjects];
        play(@"w4");
        drain();
        sources();
        play(@"w4");
        CHECK(!sg_asked.count && [shownText(sg_shown[@"w4"]) isEqualToString:stars]);

        // One source fails and the next has it. The song's lyrics stay saved.
        sources();
        sg_answers[@"musixmatch"] = failing();
        play(@"w5");
        CHECK([shownText(sg_shown[@"w5"]) isEqualToString:full] && [sg_asked containsObject:@"netease:w5"]);
        // All fail: not asked again on the next play, but the day after.
        sources();
        sg_answers[@"musixmatch"] = sg_answers[@"netease"] = sg_answers[@"lrclib"] = sg_answers[@"genius"] = failing();
        play(@"w6");
        CHECK([shownText(sg_shown[@"w6"]) isEqualToString:stars]);
        drain();
        sources();
        play(@"w6");
        CHECK(!sg_asked.count);
        NSURL *unsure = [saved URLByAppendingPathComponent:@"w6.plist"];
        NSMutableDictionary *plist = [[NSDictionary dictionaryWithContentsOfURL:unsure] mutableCopy];
        CHECK(fabs([plist[@"starsAskAgain"] timeIntervalSinceNow] - 24 * 3600) < 60);
        plist[@"starsAskAgain"] = [NSDate dateWithTimeIntervalSinceNow:-1];
        CHECK([plist writeToURL:unsure error:nil]);
        sources();
        play(@"w6");
        CHECK([shownText(sg_shown[@"w6"]) isEqualToString:full] && ![sg_asked containsObject:@"binilyrics:w6"]);

        // The words put in the file leave the date the lyrics were fetched, which has them asked for again in time.
        sources();
        sg_held = @"netease";
        SGLyricsFetch(@"w7", ^(SGLyricsResult *result) {});
        pump(^BOOL { return sg_release != nil; });
        drain();
        NSURL *dated = [saved URLByAppendingPathComponent:@"w7.plist"];
        CHECK([dated setResourceValue:fetched forKey:NSURLContentModificationDateKey error:nil]);
        sg_held = nil;
        sg_release();
        sg_release = nil;
        play(@"w7");
        drain();
        [dated removeAllCachedResourceValues];
        [dated getResourceValue:&modified forKey:NSURLContentModificationDateKey error:nil];
        CHECK([NSDictionary dictionaryWithContentsOfURL:dated][@"fullLines"] && fabs([modified timeIntervalSinceDate:fetched]) < 2);

        // The user's own file is shown as it is, and no source is asked for it.
        sources();
        order([@[@"importedLRC"] arrayByAddingObjectsFromArray:keys], YES);
        sg_answers[@"importedLRC"] = ^SGLyricsResult *{
            SGLyricsResult *result = starred();
            result.provider = @"Imported lyrics";
            result.own = YES;
            return result;
        };
        play(@"w8");
        CHECK([shownText(sg_shown[@"w8"]) isEqualToString:stars] && [sg_asked isEqualToArray:@[@"importedLRC:w8"]]);
        order(keys, YES);

        // Lines from one source and the page's text from another, starred out both: they come to agree.
        sources();
        sg_answers[@"binilyrics"] = ^SGLyricsResult *{
            SGLyricsResult *result = starred();
            result.starts = nil;
            result.texts = nil;
            return result;
        };
        sg_answers[@"musixmatch"] = saying(@"Musixmatch", YES, @[@"I keep the **** lamp", @"Walk along the wall"]);
        play(@"w9");
        got = fetch(@"w9");
        CHECK([got.pageProvider isEqualToString:@"Musixmatch"] && [got.texts[0] isEqualToString:@"I keep the green lamp"] && [shownText(got.karaokeLines) isEqualToString:full]);

        // A pick takes the words from what the menu's sources already said, and Automatic puts back the order's
        // answer with its own. A pick made while the words are looked for ends the look.
        sources();
        sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, @[@"I keep the g***n lamp", @"Walk along the wall"]);
        play(@"wa");
        offers(@"wa");
        [sg_asked removeAllObjects];
        SGLyricsChooseSource(@"wa", @"lrclib");
        CHECK([shownText(sg_shown[@"wa"]) isEqualToString:@"I keep the g***n lamp/Walk along the wall"]);
        play(@"wa");
        CHECK([shownText(fetch(@"wa").karaokeLines) isEqualToString:full] && ![sg_asked containsObject:@"netease:wa"]);
        SGLyricsChooseAutomatic(@"wa");
        CHECK([shownText(sg_shown[@"wa"]) isEqualToString:full] && [fetch(@"wa").provider isEqualToString:@"BiniLyrics"]);
        // The switch flipped while another answer was picked: the pick made again has its words as the switch is now.
        order(keys, NO);
        SGLyricsFillWordsChanged();
        SGLyricsChooseSource(@"wa", @"lrclib");
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        CHECK([shownText(sg_shown[@"wa"]) isEqualToString:@"I keep the g***n lamp/Walk along the wall"] && [fetch(@"wa").texts[0] containsString:@"***"]);
        SGLyricsChooseAutomatic(@"wa");
        order(keys, YES);
        SGLyricsFillWordsChanged();
        SGLyricsChooseSource(@"wa", @"lrclib");
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        CHECK([shownText(sg_shown[@"wa"]) isEqualToString:full] && [fetch(@"wa").texts[0] isEqualToString:@"I keep the green lamp"]);
        // Filled words in the file that are not its lines' say nothing about its stars, which are looked for.
        drain();
        NSURL *mixed = [saved URLByAppendingPathComponent:@"w4.plist"];
        plist = [[NSDictionary dictionaryWithContentsOfURL:mixed] mutableCopy];
        CHECK([plist[@"starsAskAgain"] timeIntervalSinceNow] > 0);
        plist[@"fullTexts"] = @[@"one line"];
        CHECK([plist writeToURL:mixed error:nil]);
        sources();
        play(@"w4");
        CHECK([shownText(sg_shown[@"w4"]) isEqualToString:full]);

        sources();
        sg_held = @"netease";
        SGLyricsFetch(@"wb", ^(SGLyricsResult *result) {
            sg_shown[@"wb"] = result.karaokeLines;
            SGLyricsSetCredit(@"wb", result.provider);
        });
        pump(^BOOL { return sg_release != nil; });
        void (^late2)(void) = sg_release;
        sg_held = nil;
        offers(@"wb");
        SGLyricsChooseSource(@"wb", @"lrclib");
        late2();
        sg_release = nil;
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        CHECK([fetch(@"wb").provider isEqualToString:@"NetEase"] && fetch(@"wb").picked && [shownText(sg_shown[@"wb"]) isEqualToString:full]);
        SGLyricsChooseAutomatic(@"wb");
        CHECK([shownText(sg_shown[@"wb"]) isEqualToString:stars]);
        play(@"wb");
        CHECK([shownText(sg_shown[@"wb"]) isEqualToString:full] && [SGLyricsCreditFor(@"wb") isEqualToString:@"BiniLyrics"]);
        order(@[@"importedLRC", @"lrclib", @"musixmatch"], YES);

        // A slow connection. build.sh makes the walk's second a tenth of one: a source has 0.2 s to itself, one above
        // the answer 0.05 s more, and a walk ends after 2 s.
        NSArray *slow = @[@"binilyrics", @"amll", @"musixmatch", @"lrclib", @"netease"];
        __block NSUInteger songs = 0;
        // A new song with nothing out from the last one and every source having nothing.
        NSString *(^song)(void) = ^NSString *{
            [sg_out removeAllObjects];
            [sg_hung removeAllObjects];
            [sg_answers removeAllObjects];
            [sg_asked removeAllObjects];
            return [NSString stringWithFormat:@"slow%lu", (unsigned long)++songs];
        };
        NSArray *(^askedFor)(NSString *, NSArray *) = ^NSArray *(NSString *track, NSArray *keys) {
            NSMutableArray *all = [NSMutableArray array];
            for (NSString *key in keys) [all addObject:[NSString stringWithFormat:@"%@:%@", key, track]];
            return all;
        };
        BOOL (^isSaved)(NSString *) = ^BOOL(NSString *track) {
            drain();
            return [NSFileManager.defaultManager fileExistsAtPath:[saved URLByAppendingPathComponent:[track stringByAppendingString:@".plist"]].path];
        };
        order(slow, NO);

        // Every source answering: one is asked at a time, in the order, and none after the first with timed lyrics.
        NSString *at = song();
        sg_answers[@"lrclib"] = lines(YES);
        CHECK([fetch(at).provider isEqualToString:@"LRCLIB"] && isSaved(at));
        CHECK([sg_asked isEqualToArray:askedFor(at, @[@"binilyrics", @"amll", @"musixmatch", @"lrclib"])]);
        // The same with each taking a while, inside its head start.
        at = song();
        sg_answers[@"lrclib"] = lines(YES);
        sg_takes = 0.05;
        CHECK([fetch(at).provider isEqualToString:@"LRCLIB"] && isSaved(at) && sg_mostOut == 1);
        CHECK([sg_asked isEqualToArray:askedFor(at, @[@"binilyrics", @"amll", @"musixmatch", @"lrclib"])]);
        sg_takes = 0;

        // The first hangs: the next is asked after the head start, and its answer goes out. Not saved, as after a failed
        // request. The first answers after all, with lines timed no finer: everything stays as it is, though it is above in
        // the order, so no two places name different sources.
        at = song();
        [sg_hung addObject:@"binilyrics"];
        sg_answers[@"binilyrics"] = sg_answers[@"amll"] = lines(YES);
        CFTimeInterval began = CACurrentMediaTime();
        got = fetch(at);
        CFTimeInterval took = CACurrentMediaTime() - began;
        CHECK([got.provider isEqualToString:@"AMLL"] && took > 0.2 && took < 0.5);
        CHECK([sg_asked isEqualToArray:askedFor(at, @[@"binilyrics", @"amll"])]);
        CHECK(!isSaved(at) && !sg_shown[at]);
        comesIn(@"binilyrics");
        CHECK(fetch(at) == got && [got.provider isEqualToString:@"AMLL"] && !isSaved(at) && !sg_shown[at]);

        // Two hang.
        at = song();
        [sg_hung addObjectsFromArray:@[@"binilyrics", @"amll"]];
        sg_answers[@"musixmatch"] = lines(YES);
        began = CACurrentMediaTime();
        CHECK([fetch(at).provider isEqualToString:@"Musixmatch"]);
        took = CACurrentMediaTime() - began;
        CHECK(took > 0.4 && took < 0.8);

        // The first answers just after the second: the order is still the priority, and every source had its say.
        at = song();
        [sg_hung addObject:@"binilyrics"];
        sg_answers[@"binilyrics"] = lines(YES);
        sg_answers[@"amll"] = ^SGLyricsResult *{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.01 * NSEC_PER_SEC)), dispatch_get_main_queue(), sg_out[@"binilyrics"]);
            return lines(YES)();
        };
        CHECK([fetch(at).provider isEqualToString:@"BiniLyrics"] && isSaved(at));

        // A late plain answer from above is not better than a timed one from below; both plain, the higher one stands.
        for (NSNumber *timed in @[@YES, @NO]) {
            at = song();
            [sg_hung addObject:@"binilyrics"];
            sg_answers[@"binilyrics"] = lines(NO);
            sg_answers[@"amll"] = ^SGLyricsResult *{
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.01 * NSEC_PER_SEC)), dispatch_get_main_queue(), sg_out[@"binilyrics"]);
                return lines(timed.boolValue)();
            };
            CHECK([fetch(at).provider isEqualToString:timed.boolValue ? @"AMLL" : @"BiniLyrics"]);
        }

        // All hang: the walk ends at its limit with nothing, which is not "no lyrics", and the next request asks again.
        at = song();
        [sg_hung addObjectsFromArray:slow];
        began = CACurrentMediaTime();
        CHECK(!fetch(at));
        took = CACurrentMediaTime() - began;
        CHECK(took > 1.8 && took < 2.6);
        CHECK([sg_asked isEqualToArray:askedFor(at, slow)] && !SGLyricsKeptAnswer(at) && SGLyricsMayHave(at));
        [sg_hung removeAllObjects];
        sg_answers[@"binilyrics"] = lines(YES);
        CHECK(fetch(at).synced);
        // One hangs and the rest have nothing: the same, as the one could not say.
        at = song();
        [sg_hung addObject:@"amll"];
        CHECK(!fetch(at) && !SGLyricsKeptAnswer(at) && SGLyricsMayHave(at));
        // Each has nothing just inside its head start, until the limit comes with one out that was only just asked.
        at = song();
        NSArray *everyone = @[@"binilyrics", @"amll", @"musixmatch", @"unison", @"netease", @"lrclib", @"spicylyrics", @"qqmusic", @"kugou", @"petitlyrics", @"importedLRC", @"genius"];
        order(everyone, NO);
        sg_takes = 0.19;
        CHECK(!fetch(at) && !SGLyricsKeptAnswer(at) && SGLyricsMayHave(at));
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];   // the one still out
        sg_takes = 0;
        order(slow, NO);
        // One below says the song is instrumental, which is not kept while one above it could have lyrics.
        SGAnswer instrumental = ^SGLyricsResult *{
            SGLyricsResult *result = [SGLyricsResult new];
            result.instrumental = YES;
            return result;
        };
        at = song();
        [sg_hung addObject:@"binilyrics"];
        sg_answers[@"amll"] = instrumental;
        CHECK(!fetch(at) && !SGLyricsKeptAnswer(at) && SGLyricsMayHave(at));
        // With none above it out, it is.
        at = song();
        sg_answers[@"amll"] = instrumental;
        CHECK(!fetch(at) && SGLyricsKeptAnswer(at) == NSNull.null && !SGLyricsMayHave(at));
        // Plain text is in: it does not wait for the limit, and is not saved.
        at = song();
        [sg_hung addObject:@"amll"];
        sg_answers[@"binilyrics"] = lines(NO);
        began = CACurrentMediaTime();
        got = fetch(at);
        CHECK([got.provider isEqualToString:@"BiniLyrics"] && !got.synced && CACurrentMediaTime() - began < 0.6 && !isSaved(at));

        // The picked source hangs: it is waited for until 0.4 s after the walk began. Then the order's answer goes out, not as the
        // pick's, and the pick stands.
        NSString *(^pickedSong)(void) = ^NSString *{
            NSString *track = song();
            sg_answers[@"binilyrics"] = sg_answers[@"lrclib"] = lines(YES);
            offers(track);
            SGLyricsChooseSource(track, @"lrclib");
            SGLyricsCacheDropPick(track);   // so its source is asked, as for a local file
            walkOthers(NO);
            [sg_asked removeAllObjects];
            [sg_hung addObject:@"lrclib"];
            return track;
        };
        at = pickedSong();
        began = CACurrentMediaTime();
        got = fetch(at);
        took = CACurrentMediaTime() - began;
        CHECK([got.provider isEqualToString:@"BiniLyrics"] && !got.picked && [SGLyricsChosenSource(at) isEqualToString:@"lrclib"] && took > 0.35 && took < 0.6);
        CHECK([sg_asked isEqualToArray:askedFor(at, @[@"lrclib", @"binilyrics"])]);
        // Shown as the pick it is when it answers after that.
        comesIn(@"lrclib");
        got = fetch(at);
        CHECK([got.provider isEqualToString:@"LRCLIB"] && got.picked && sg_shown[at] == got.karaokeLines);
        // It answers in time, after the order's: it is the walk's answer. Its request fails: the order's is, at once.
        for (NSNumber *fails in @[@NO, @YES]) {
            at = pickedSong();
            if (fails.boolValue) sg_answers[@"lrclib"] = failing();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ comesIn(@"lrclib"); });
            began = CACurrentMediaTime();
            got = fetch(at);
            took = CACurrentMediaTime() - began;
            CHECK([got.provider isEqualToString:fails.boolValue ? @"BiniLyrics" : @"LRCLIB"] && got.picked == !fails.boolValue && took > 0.25 && took < 0.39);
        }
        // Back to Automatic while it hangs: the order's answer waits for it no longer.
        at = pickedSong();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.26 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ SGLyricsChooseAutomatic(at); });
        began = CACurrentMediaTime();
        got = fetch(at);
        took = CACurrentMediaTime() - began;
        CHECK([got.provider isEqualToString:@"BiniLyrics"] && !got.picked && took > 0.22 && took < 0.39);

        // What comes after the walk's end. A song whose first source hangs and whose second has these lines, with the walk
        // over and answered once however late the first is.
        __block NSUInteger answers = 0;
        NSString *(^over)(BOOL) = ^NSString *(BOOL timed) {
            NSString *track = song();
            [sg_hung addObject:@"binilyrics"];
            sg_answers[@"amll"] = lines(timed);
            answers = 0;
            SGLyricsFetch(track, ^(SGLyricsResult *result) { answers++; });
            pump(^BOOL { return answers == 1; });
            return track;
        };
        // Plain text over timed lines changes nothing, nor does nothing at all, a failure or "instrumental".
        for (SGAnswer worse in @[lines(NO), ^SGLyricsResult *{ return nil; }, failing(), instrumental]) {
            at = over(YES);
            got = fetch(at);
            sg_answers[@"binilyrics"] = worse;
            comesIn(@"binilyrics");
            CHECK(fetch(at) == got && [got.provider isEqualToString:@"AMLL"] && !sg_shown[at] && answers == 1);
        }
        // Timed lines over plain text do, and are saved now that every source had its say.
        at = over(NO);
        sg_answers[@"binilyrics"] = lines(YES);
        comesIn(@"binilyrics");
        CHECK(fetch(at).synced && sg_shown[at] == fetch(at).karaokeLines && answers == 1 && isSaved(at));
        CHECK([SGLyricsCreditFor(at) isEqualToString:@"BiniLyrics"]);
        // Plain text over plain text does not, and does not stand in the way of timed lines from the next source.
        at = song();
        [sg_hung addObjectsFromArray:@[@"binilyrics", @"amll"]];
        sg_answers[@"binilyrics"] = sg_answers[@"musixmatch"] = lines(NO);
        sg_answers[@"amll"] = lines(YES);
        got = fetch(at);
        comesIn(@"binilyrics");
        CHECK(fetch(at) == got && [got.provider isEqualToString:@"Musixmatch"]);
        comesIn(@"amll");
        CHECK([fetch(at).provider isEqualToString:@"AMLL"] && fetch(at).synced);
        // The first of two that hang answers and ends the walk. The second, below it, has words timed: not asked for.
        at = song();
        [sg_hung addObjectsFromArray:@[@"binilyrics", @"amll"]];
        sg_answers[@"binilyrics"] = lines(YES);
        sg_answers[@"amll"] = ^SGLyricsResult *{
            SGLyricsResult *result = lines(YES)();
            for (SGKaraokeLine *line in result.karaokeLines) line.timing = SGKaraokeTimingWords;
            return result;
        };
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ comesIn(@"binilyrics"); });
        got = fetch(at);
        comesIn(@"amll");
        CHECK(fetch(at) == got && [got.provider isEqualToString:@"BiniLyrics"] && !sg_shown[at]);
        // Lines kept with no text for Spotify's page take the late source's text and stay the lines.
        at = song();
        [sg_hung addObject:@"binilyrics"];
        sg_answers[@"binilyrics"] = lines(YES);
        sg_answers[@"amll"] = ^SGLyricsResult *{
            SGLyricsResult *result = lines(YES)();
            result.starts = nil;
            result.texts = nil;
            return result;
        };
        got = fetch(at);
        comesIn(@"binilyrics");
        CHECK(fetch(at).karaokeLines == got.karaokeLines && [fetch(at).provider isEqualToString:@"AMLL"]);
        CHECK(fetch(at).texts.count && [fetch(at).pageProvider isEqualToString:@"BiniLyrics"] && !sg_shown[at]);
        // Spotify's own finer lines stay in the views over plain text that comes in after nothing.
        at = song();
        [sg_hung addObjectsFromArray:slow];
        CHECK(!fetch(at));
        id spotifys = sg_shown[at] = lines(YES)().karaokeLines;
        SGLyricsSetCredit(at, @"Spotify");
        sg_answers[@"binilyrics"] = lines(NO);
        comesIn(@"binilyrics");
        CHECK([fetch(at).provider isEqualToString:@"BiniLyrics"] && sg_shown[at] == spotifys && [SGLyricsCreditFor(at) isEqualToString:@"Spotify"]);
        // A pick made meanwhile stands.
        at = over(YES);
        [sg_hung removeAllObjects];
        void (^lateFirst)(void) = sg_out[@"binilyrics"];
        sg_answers[@"lrclib"] = lines(YES);
        offers(at);
        SGLyricsChooseSource(at, @"lrclib");
        got = fetch(at);
        sg_answers[@"binilyrics"] = lines(YES);
        lateFirst();
        CHECK(fetch(at) == got && got.picked && sg_shown[at] == got.karaokeLines);
        // So does a newer walk of the song, under way or over.
        at = over(YES);
        lateFirst = sg_out[@"binilyrics"];
        SGLyricsFetchAgain(at);
        SGLyricsFetch(at, ^(SGLyricsResult *result) { answers++; });
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        sg_answers[@"binilyrics"] = lines(YES);
        lateFirst();
        CHECK(!SGLyricsKeptAnswer(at) && !sg_shown[at] && answers == 1);
        pump(^BOOL { return answers == 2; });
        got = fetch(at);
        lateFirst();
        CHECK(fetch(at) == got && [got.provider isEqualToString:@"AMLL"]);
        // Nothing by the limit, and then lyrics after all.
        at = song();
        [sg_hung addObjectsFromArray:slow];
        CHECK(!fetch(at));
        sg_answers[@"musixmatch"] = lines(YES);
        comesIn(@"musixmatch");
        CHECK([SGLyricsKeptAnswer(at) synced] && sg_shown[at] == [SGLyricsKeptAnswer(at) karaokeLines]);
        // The pick answers after another late source that changed nothing.
        at = pickedSong();
        [sg_hung addObject:@"binilyrics"];
        sg_answers[@"amll"] = lines(YES);
        CHECK([fetch(at).provider isEqualToString:@"AMLL"]);
        comesIn(@"binilyrics");
        CHECK([fetch(at).provider isEqualToString:@"AMLL"] && !fetch(at).picked);
        comesIn(@"lrclib");
        CHECK([fetch(at).provider isEqualToString:@"LRCLIB"] && fetch(at).picked && sg_shown[at] == fetch(at).karaokeLines);

        // A request of one source fails while another, asked beside it, says it has nothing: that one is certain. The
        // pick it was is dropped, and it is not asked again for a starred word.
        order(slow, YES);
        at = song();
        sg_answers[@"lrclib"] = lines(YES);
        offers(at);
        SGLyricsChooseSource(at, @"lrclib");
        SGLyricsCacheDropPick(at);
        walkOthers(NO);
        [sg_answers removeAllObjects];
        [sg_asked removeAllObjects];
        [sg_hung addObject:@"lrclib"];
        sg_answers[@"binilyrics"] = ^SGLyricsResult *{
            NSURL *url = [NSURL URLWithString:@"https://lyrics-api.binimum.org/"];
            SGLyricsNoteReply([[NSHTTPURLResponse alloc] initWithURL:url statusCode:503 HTTPVersion:nil headerFields:nil], nil);
            comesIn(@"lrclib");
            return nil;
        };
        sg_answers[@"amll"] = saying(@"AMLL", YES, @[@"I keep the gr**n lamp", @"Walk along the wall"]);
        play(at);
        CHECK([shownText(sg_shown[at]) isEqualToString:@"I keep the gr**n lamp/Walk along the wall"] && !SGLyricsChosenSource(at) && !isSaved(at));
        CHECK([sg_asked isEqualToArray:askedFor(at, @[@"lrclib", @"binilyrics", @"amll", @"binilyrics", @"musixmatch", @"netease"])]);
        song();
        order(@[@"importedLRC", @"lrclib", @"musixmatch"], YES);

        // A track that plays under another name or length than it was asked for under is asked for again, and the lines
        // that show are replaced. Its lead artist alone, or a second's difference, is no other name.
        order(@[@"musixmatch", @"lrclib"], NO);
        sg_answers[@"musixmatch"] = nil;
        sg_answers[@"lrclib"] = lines(YES);
        got = fetch(@"n1");
        CHECK([got.provider isEqualToString:@"LRCLIB"]);
        sg_shown[@"n1"] = got.karaokeLines;
        [sg_asked removeAllObjects];
        plays(@"n1", @"a", @"b, c", 201);
        settle();
        CHECK(fetch(@"n1") == got && !sg_asked.count);
        sg_answers[@"musixmatch"] = lines(YES);
        plays(@"n1", @"a", @"b", 191);
        pump(^BOOL { return [SGLyricsCreditFor(@"n1") isEqualToString:@"Musixmatch"]; });
        got = fetch(@"n1");
        CHECK([got.provider isEqualToString:@"Musixmatch"] && sg_shown[@"n1"] == got.karaokeLines);
        // As it starts, the player gives the names it was listed under first: they are not asked under.
        [sg_asked removeAllObjects];
        plays(@"n1", @"a (Live)", @"b", 300);
        plays(@"n1", @"a", @"b", 191);
        settle();
        CHECK(fetch(@"n1") == got && !sg_asked.count);

        // What was saved says which names it was asked for under: right ones are used whatever the track is listed as.
        walkOthers(NO);
        [sg_asked removeAllObjects];
        got = fetch(@"n1");
        plays(@"n1", @"a", @"b", 191);
        settle();
        CHECK(fetch(@"n1") == got && !sg_asked.count && got.seconds == 191);
        // Back and forth between two names, it is asked for again three times and no more.
        for (NSUInteger i = 0; i < 8; i++) {
            plays(@"n1", i % 2 ? @"a" : @"a (Live)", @"b", 191);
            settle();
        }
        CHECK(sg_asked.count == 3);

        // With no lyrics under the new name, or no connection, the ones there were stand.
        fetch(@"n2");
        sg_answers[@"musixmatch"] = sg_answers[@"lrclib"] = failing();
        [sg_asked removeAllObjects];
        plays(@"n2", @"a2", @"b", 200);
        pump(^BOOL { return sg_asked.count == 2; });
        CHECK([fetch(@"n2").provider isEqualToString:@"Musixmatch"]);

        // "No lyrics" under the old name is asked again too.
        sg_answers[@"musixmatch"] = sg_answers[@"lrclib"] = nil;
        CHECK(!fetch(@"n3") && !SGLyricsMayHave(@"n3"));
        sg_answers[@"lrclib"] = lines(YES);
        plays(@"n3", @"a2", @"b", 200);
        pump(^BOOL { return SGLyricsMayHave(@"n3"); });
        got = fetch(@"n3");
        CHECK([got.provider isEqualToString:@"LRCLIB"] && sg_shown[@"n3"] == got.karaokeLines);

        // The other version's lines go however finely they are timed. Spotify's own, timed finer than the new ones, stay.
        for (NSString *track in @[@"n6", @"n7"]) {
            sg_answers[@"lrclib"] = lines(YES);
            got = fetch(track);
            NSArray<SGKaraokeLine *> *before = sg_shown[track] = got.karaokeLines;
            SGLyricsSetCredit(track, [track isEqualToString:@"n6"] ? got.provider : @"Spotify");
            sg_answers[@"lrclib"] = lines(NO);
            plays(track, @"a2", @"b", 200);
            settle();
            got = fetch(track);
            CHECK(SGKaraokeLinesTiming(got.karaokeLines) == SGKaraokeTimingNone);
            CHECK(sg_shown[track] == ([track isEqualToString:@"n6"] ? got.karaokeLines : before));
        }
        sg_answers[@"lrclib"] = lines(YES);

        // Renamed while its walk runs: who waits gets the new walk's answer, and the old walk's late one is let go.
        sg_answers[@"musixmatch"] = lines(YES);
        sg_held = @"musixmatch";
        sg_release = nil;
        __block SGLyricsResult *renamed = nil;
        __block NSUInteger answered = 0;
        SGLyricsFetch(@"n4", ^(SGLyricsResult *result) { renamed = result; answered++; });
        pump(^BOOL { return sg_release != nil; });
        void (^oldRelease)(void) = sg_release;
        sg_held = nil;
        sg_answers[@"musixmatch"] = nil;
        plays(@"n4", @"a2", @"b", 200);
        pump(^BOOL { return answered > 0; });
        CHECK([renamed.provider isEqualToString:@"LRCLIB"]);
        sg_answers[@"musixmatch"] = lines(YES);
        oldRelease();
        CHECK(fetch(@"n4") == renamed && answered == 1);

        // Spotify's page, which reads its text once, gets the lyrics of the track's own names as it begins; any other
        // track's come at once.
        sg_answers[@"musixmatch"] = nil;
        sg_answers[@"lrclib"] = lines(YES);
        SGLyricsResult *listed = fetch(@"n8");
        __block SGLyricsResult *page = nil, *other = nil;
        plays(@"n8", @"a2", @"b", 200);
        SGLyricsFetchForPage(@"n8", ^(SGLyricsResult *result) { page = result; });
        SGLyricsFetchForPage(@"n4", ^(SGLyricsResult *result) { other = result; });
        pump(^BOOL { return other != nil; });
        CHECK(!page);
        pump(^BOOL { return page != nil; });
        CHECK(page != listed && page == fetch(@"n8"));

        // A source picked for the track stands, asked under the track's own names.
        offers(@"n5");
        fetch(@"n5");
        SGLyricsChooseSource(@"n5", @"lrclib");
        [sg_asked removeAllObjects];
        plays(@"n5", @"a2", @"b", 200);
        settle();
        CHECK([fetch(@"n5").provider isEqualToString:@"LRCLIB"] && fetch(@"n5").picked && [sg_asked isEqualToArray:@[@"lrclib:n5"]]);

        // Lyrics found later take the track off the ones without lyrics, also once the walk has let go of its "none".
        order(@[@"musixmatch", @"lrclib"], NO);
        sg_answers[@"musixmatch"] = sg_answers[@"lrclib"] = nil;
        CHECK(!fetch(@"m1") && !SGLyricsMayHave(@"m1"));
        walkOthers(NO);
        SGLyricsCacheDelete(@"m1");
        CHECK(!SGLyricsKeptAnswer(@"m1") && fetch(@"m1") && SGLyricsMayHave(@"m1"));

        // While Spicy Lyrics refuses the key nothing is saved, so once it takes it the song is asked for again.
        order(@[@"spicylyrics", @"musixmatch"], NO);
        sg_spicyKey = sg_spicyRefused = YES;
        CHECK([fetch(@"r1").provider isEqualToString:@"Musixmatch"]);
        walkOthers(NO);
        sg_spicyRefused = NO;
        sg_answers[@"spicylyrics"] = saying(@"Spicy", YES, @[@"a"]);
        CHECK([fetch(@"r1").provider isEqualToString:@"Spicy"]);
        // Refused but not asked, as it is below the source that answered: the lyrics are saved.
        order(@[@"musixmatch", @"spicylyrics"], NO);
        sg_spicyRefused = YES;
        fetch(@"r2");
        walkOthers(NO);
        [sg_asked removeAllObjects];
        CHECK(fetch(@"r2") && !sg_asked.count);
        sg_spicyKey = sg_spicyRefused = NO;
        sg_answers[@"spicylyrics"] = nil;

        // The translation language or the timing asked for changes: what is kept goes, but for "no lyrics" and what the
        // user picked, and a walk under way starts over, its old answer let go.
        order(@[@"musixmatch", @"lrclib"], NO);
        sg_answers[@"lrclib"] = lines(YES);
        [sg_shown removeAllObjects];
        play(@"w1");
        play(@"w2");
        offers(@"w2");
        SGLyricsChooseSource(@"w2", @"lrclib");
        SGLyricsResult *pickedBefore = fetch(@"w2");
        sg_answers[@"musixmatch"] = sg_answers[@"lrclib"] = nil;
        fetch(@"w3");
        sg_answers[@"musixmatch"] = saying(nil, YES, @[@"old"]);
        sg_held = @"musixmatch";
        sg_release = nil;
        __block SGLyricsResult *restarted = nil;
        SGLyricsFetch(@"w4", ^(SGLyricsResult *result) { restarted = result; });
        pump(^BOOL { return sg_release != nil; });
        void (^before)(void) = sg_release;
        sg_playing = @"w1";
        __block NSMutableArray<NSString *> *told = [NSMutableArray array];
        id teller = [NSNotificationCenter.defaultCenter addObserverForName:SGLyricsSourceChosenNotification object:nil queue:nil
                                                                usingBlock:^(NSNotification *note) { [told addObject:note.object]; }];
        [sg_askedAgain removeAllObjects];
        sg_held = nil;
        sg_answers[@"musixmatch"] = saying(nil, YES, @[@"new"]);
        SGLyricsTranslationLanguageChanged();
        CHECK([sg_askedAgain isEqualToArray:@[@"w1"]] && [told isEqualToArray:@[@"w1"]]);
        CHECK(!SGLyricsKeptAnswer(@"w1") && SGLyricsKeptAnswer(@"w2") == pickedBefore && SGLyricsKeptAnswer(@"w3") == NSNull.null);
        pump(^BOOL { return restarted != nil; });
        before();
        CHECK([shownText(restarted.karaokeLines) isEqualToString:@"new"] && fetch(@"w4") == restarted);
        play(@"w1");
        [sg_askedAgain removeAllObjects];
        SGLyricsWordTimingChanged();
        CHECK([sg_askedAgain isEqualToArray:@[@"w1"]] && !SGLyricsKeptAnswer(@"w1") && SGLyricsKeptAnswer(@"w2") == pickedBefore);
        [NSNotificationCenter.defaultCenter removeObserver:teller];

        // The sources in another order: what the old one gave goes, a "no lyrics" too, but not the user's pick, and the song
        // playing is asked for again. The same order set again changes nothing.
        play(@"w1");
        CHECK(SGLyricsKeptAnswer(@"w3") == NSNull.null && SGLyricsKeptAnswer(@"w1"));
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{} forName:NSArgumentDomain];
        [NSUserDefaults.standardUserDefaults setObject:@[@"musixmatch", @"lrclib"] forKey:SGKeyLyricsProviders];
        [sg_askedAgain removeAllObjects];
        SGLyricsSetOrder(@[@"musixmatch", @"lrclib"]);
        CHECK(!sg_askedAgain.count && SGLyricsKeptAnswer(@"w3") == NSNull.null && SGLyricsKeptAnswer(@"w1"));
        SGLyricsSetOrder(@[@"unison", @"musixmatch", @"lrclib"]);
        CHECK([sg_askedAgain isEqualToArray:@[@"w1"]] && !SGLyricsKeptAnswer(@"w1") && !SGLyricsKeptAnswer(@"w3") && SGLyricsKeptAnswer(@"w2") == pickedBefore);
        sg_answers[@"unison"] = saying(@"Unison", YES, @[@"c"]);
        CHECK([fetch(@"w3").provider isEqualToString:@"Unison"]);
        sg_answers[@"unison"] = nil;
        [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyLyricsProviders];
        sg_playing = nil;

        // A pick is on disk with its lyrics. After a relaunch, which here is the pick let go in memory and the walk's
        // answers forgotten, it is the track's again, with no source asked.
        order(@[@"musixmatch", @"lrclib"], NO);
        sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, @[@"p", @"q"]);
        void (^relaunched)(NSString *) = ^(NSString *track) {
            SGLyricsDropChoice(track, SGLyricsChosenSource(track));
            walkOthers(NO);
            drain();
            [sg_asked removeAllObjects];
        };
        NSURL *(^pickOf)(NSString *) = ^NSURL *(NSString *track) { return [saved URLByAppendingPathComponent:[NSString stringWithFormat:@"Picked/%@.plist", track]]; };
        BOOL (^onDisk)(NSString *) = ^BOOL(NSString *track) { drain(); return [NSFileManager.defaultManager fileExistsAtPath:pickOf(track).path]; };
        void (^pick)(NSString *) = ^(NSString *track) {
            sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, @[@"p", @"q"]);
            fetch(track);
            offers(track);
            SGLyricsChooseSource(track, @"lrclib");
            relaunched(track);
        };
        BOOL (^isPick)(NSString *) = ^BOOL(NSString *track) {
            SGLyricsResult *result = fetch(track);
            return result.picked && [shownText(result.karaokeLines) isEqualToString:@"p/q"] && [SGLyricsChosenSource(track) isEqualToString:@"lrclib"];
        };
        // The dates a file carries once it is this many days old. The access date goes last: the others set it.
        void (^daysOld)(NSURL *, NSString *, double) = ^(NSURL *file, NSString *key, double days) {
            drain();
            NSDate *then = [NSDate dateWithTimeIntervalSinceNow:-days * 24 * 3600];
            NSMutableDictionary *plist = [NSMutableDictionary dictionaryWithContentsOfURL:file];
            CHECK(plist);
            if (key) plist[key] = then;
            CHECK([plist writeToURL:file atomically:YES]);
            if (!key) CHECK([file setResourceValue:then forKey:NSURLContentModificationDateKey error:nil]);
            CHECK([file setResourceValue:[NSDate date] forKey:NSURLContentAccessDateKey error:nil]);
        };
        pick(@"p1");
        CHECK(isPick(@"p1") && !sg_asked.count);
        // Its source is switched off: the order's answer, and the pick waits for it to be on again.
        order(@[@"musixmatch"], NO);
        relaunched(@"p1");
        CHECK([fetch(@"p1").provider isEqualToString:@"Musixmatch"] && !fetch(@"p1").picked && !SGLyricsChosenSource(@"p1"));
        order(@[@"musixmatch", @"lrclib"], NO);
        relaunched(@"p1");
        CHECK(isPick(@"p1") && !sg_asked.count);
        // A month old, it is asked for again; with no answer its lyrics stand, as the pick's.
        relaunched(@"p1");
        daysOld(pickOf(@"p1"), nil, 31);
        sg_answers[@"lrclib"] = failing();
        CHECK(isPick(@"p1") && [sg_asked containsObject:@"lrclib:p1"] && onDisk(@"p1"));
        // The source no longer has the song: the order's answer for a week, the pick asked for again after it, and gone
        // when it has nothing then either.
        relaunched(@"p1");
        sg_answers[@"lrclib"] = nil;
        CHECK([fetch(@"p1").provider isEqualToString:@"Musixmatch"] && !fetch(@"p1").picked && !SGLyricsChosenSource(@"p1") && onDisk(@"p1"));
        relaunched(@"p1");
        CHECK(!fetch(@"p1").picked && ![sg_asked containsObject:@"lrclib:p1"] && onDisk(@"p1"));
        relaunched(@"p1");
        daysOld(pickOf(@"p1"), @"missed", 8);
        daysOld(pickOf(@"p1"), nil, 31);
        CHECK(!fetch(@"p1").picked && [sg_asked containsObject:@"lrclib:p1"] && !onDisk(@"p1"));
        // Or it has the song again by then, and the pick is as good as new.
        pick(@"p2");
        daysOld(pickOf(@"p2"), @"missed", 8);
        daysOld(pickOf(@"p2"), nil, 31);
        CHECK(isPick(@"p2") && [sg_asked isEqualToArray:@[@"lrclib:p2"]]);
        relaunched(@"p2");
        CHECK(isPick(@"p2") && !sg_asked.count);
        // A refusal is no answer, so the pick is asked again the next time.
        relaunched(@"p2");
        daysOld(pickOf(@"p2"), nil, 31);
        sg_answers[@"lrclib"] = ^SGLyricsResult *{ SGLyricsNoteRefusal(@"lrclib"); return nil; };
        fetch(@"p2");
        relaunched(@"p2");
        sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, @[@"p", @"q"]);
        CHECK(isPick(@"p2"));
        // Automatic takes it off the disk, also while its source is off; so do Fetch Lyrics Again and the row's Delete.
        SGLyricsChooseAutomatic(@"p2");
        CHECK(!onDisk(@"p2"));
        pick(@"p3");
        SGLyricsChooseAutomatic(@"p3");
        CHECK(!onDisk(@"p3") && !fetch(@"p3").picked);
        pick(@"p4");
        CHECK(isPick(@"p4"));
        SGLyricsFetchAgain(@"p4");
        CHECK(!onDisk(@"p4") && !fetch(@"p4").picked);
        // Spotify renames the song as it plays: the source is asked under the new names, and the pick stays.
        pick(@"p5");
        CHECK(isPick(@"p5"));
        sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, @[@"r", @"s"]);
        plays(@"p5", @"a (Live)", @"b", 200);
        settle();
        CHECK([shownText(fetch(@"p5").karaokeLines) isEqualToString:@"r/s"] && fetch(@"p5").picked && [sg_asked isEqualToArray:@[@"lrclib:p5"]]);
        CHECK([shownText(sg_shown[@"p5"]) isEqualToString:@"r/s"]);
        // Saved under the names it plays under, so it is not asked for again when it is listed under others first.
        relaunched(@"p5");
        CHECK([shownText(fetch(@"p5").karaokeLines) isEqualToString:@"r/s"]);
        plays(@"p5", @"a (Live)", @"b", 200);
        settle();
        CHECK(fetch(@"p5").picked && !sg_asked.count);
        SGLyricsPlaying(@"p0", nil);
        settle();
        // Asked under a name it is not known by, the source has nothing; under its own it is asked again at once.
        pick(@"p6");
        daysOld(pickOf(@"p6"), nil, 31);
        sg_answers[@"lrclib"] = nil;
        CHECK(!fetch(@"p6").picked);
        sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, @[@"r", @"s"]);
        plays(@"p6", @"a (Live)", @"b", 200);
        settle();
        CHECK(fetch(@"p6").picked && [SGLyricsChosenSource(@"p6") isEqualToString:@"lrclib"]);
        SGLyricsPlaying(@"p0", nil);
        settle();
        // Listed under another name and never played: that the source has nothing for it does not count against the pick.
        pick(@"p10");
        NSMutableDictionary *named = [NSMutableDictionary dictionaryWithContentsOfURL:pickOf(@"p10")];
        named[@"title"] = @"another";
        [named writeToURL:pickOf(@"p10") atomically:YES];
        daysOld(pickOf(@"p10"), nil, 31);
        sg_answers[@"lrclib"] = nil;
        CHECK(!fetch(@"p10").picked);
        drain();
        CHECK([NSDictionary dictionaryWithContentsOfURL:pickOf(@"p10")] && ![NSDictionary dictionaryWithContentsOfURL:pickOf(@"p10")][@"missed"]);
        // The pick's old lyrics stand while its source is out, and go when it says at last that it has none.
        pick(@"p11");
        daysOld(pickOf(@"p11"), nil, 31);
        [sg_hung addObject:@"lrclib"];
        CHECK(isPick(@"p11"));
        sg_answers[@"lrclib"] = nil;
        comesIn(@"lrclib");
        [sg_hung removeAllObjects];
        CHECK([fetch(@"p11").provider isEqualToString:@"Musixmatch"] && !fetch(@"p11").picked && !SGLyricsChosenSource(@"p11"));
        CHECK([sg_shown[@"p11"] isEqualToArray:fetch(@"p11").karaokeLines]);
        // A pick taken back while the walk reads it does not come back.
        pick(@"p12");
        __block SGLyricsResult *raced = nil;
        SGLyricsCacheReadPick(@"p12", ^(NSString *source, SGLyricsResult *result, BOOL expired, BOOL missing) { CHECK(!source); });
        SGLyricsFetch(@"p12", ^(SGLyricsResult *result) { raced = result; });
        SGLyricsChooseAutomatic(@"p12");
        pump(^BOOL { return raced != nil; });
        CHECK(!raced.picked && !onDisk(@"p12"));
        // A damaged file is no pick. The words filled into a pick's lyrics are saved with them.
        pick(@"p7");
        [[@"bplist" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:pickOf(@"p7") atomically:YES];
        CHECK(!fetch(@"p7").picked && !SGLyricsChosenSource(@"p7"));
        order(@[@"netease", @"lrclib"], YES);
        sg_answers[@"lrclib"] = saying(@"LRCLIB", YES, @[@"I keep the gr**n lamp", @"Walk along the wall"]);
        sg_answers[@"netease"] = saying(@"NetEase", YES, @[@"I keep the green lamp", @"Walk along the wall"]);
        play(@"p8");
        offers(@"p8");
        SGLyricsChooseSource(@"p8", @"lrclib");
        play(@"p8");
        CHECK([shownText(fetch(@"p8").karaokeLines) isEqualToString:@"I keep the green lamp/Walk along the wall"]);
        relaunched(@"p8");
        [sg_asked removeAllObjects];
        CHECK([play(@"p8") isEqualToString:@"I keep the green lamp/Walk along the wall"] && fetch(@"p8").picked && !sg_asked.count);
        // The user's own file as the pick is read anew, never saved.
        order(@[@"musixmatch", @"importedLRC"], NO);
        sg_answers[@"importedLRC"] = ^SGLyricsResult *{ SGLyricsResult *own = lines(NO)(); own.own = YES; return own; };
        fetch(@"p9");
        offers(@"p9");
        SGLyricsChooseSource(@"p9", @"importedLRC");
        relaunched(@"p9");
        CHECK(![NSDictionary dictionaryWithContentsOfURL:pickOf(@"p9")][@"lines"]);
        CHECK(fetch(@"p9").picked && [sg_asked containsObject:@"importedLRC:p9"]);
        sg_answers[@"importedLRC"] = nil;
        // Musixmatch's translations are saved for the language they were asked in, "none" for a week and others for a month.
        __block NSDictionary *byLine = nil;
        __block BOOL old30 = NO;
        void (^readIn)(NSString *, NSString *) = ^(NSString *track, NSString *language) {
            __block BOOL read = NO;
            SGLyricsCacheReadTranslations(track, language, ^(NSDictionary *found, BOOL expired) { byLine = found; old30 = expired; read = YES; });
            pump(^BOOL { return read; });
        };
        SGLyricsCacheSaveTranslations(@"p5", @"de", @{@"hello": @"hallo"});
        SGLyricsCacheSaveTranslations(@"p7", @"de", @{});
        readIn(@"p5", @"de");
        CHECK([byLine isEqualToDictionary:@{@"hello": @"hallo"}] && !old30);
        readIn(@"p5", @"fr");
        CHECK(!byLine);
        readIn(@"p7", @"de");
        CHECK(byLine && !byLine.count && !old30);
        NSURL *(^translationsOf)(NSString *) = ^NSURL *(NSString *track) { return [saved URLByAppendingPathComponent:[NSString stringWithFormat:@"Translations/%@.plist", track]]; };
        daysOld(translationsOf(@"p5"), nil, 8);
        daysOld(translationsOf(@"p7"), nil, 8);
        readIn(@"p7", @"de");
        CHECK(byLine && old30);
        readIn(@"p5", @"de");
        CHECK(byLine.count && !old30);
        daysOld(translationsOf(@"p5"), nil, 31);
        readIn(@"p5", @"de");
        CHECK(byLine.count && old30);
        [@{@"track": @"p7", @"language": @"de", @"byLine": @{@"hello": @3}} writeToURL:translationsOf(@"p7") atomically:YES];
        readIn(@"p7", @"de");
        CHECK(!byLine);
        SGLyricsFetchAgain(@"p5");
        readIn(@"p5", @"de");
        CHECK(!byLine);
        // Every pick goes back to Automatic when the saved lyrics are deleted, and nothing in memory stands in for the files.
        sg_answers[@"musixmatch"] = lines(YES);
        play(@"p1");
        CHECK(SGLyricsKeptAnswer(@"p1"));
        SGLyricsCacheDelete(nil);
        SGLyricsForgetChoices();
        CHECK(!SGLyricsKeptAnswer(@"p1") && !SGLyricsKeptAnswer(@"p5") && !sg_shown.count);
        CHECK(!SGLyricsChosenSource(@"p5") && !SGLyricsChosenSource(@"p9") && !onDisk(@"p5"));

        checkUnanswered();
        checkAnotherSong();
        checkExplicit();
        checkLostSpaces();
        checkJoined();
        checkFirst();
        checkNext();
        SGLyricsCacheDelete(nil);
        drain();

        // The 500 read last stay: of 501 saved one after another, the first goes unless it was read since.
        for (NSUInteger i = 0; i < 500; i++) {
            SGLyricsCacheSave([NSString stringWithFormat:@"fill%lu", (unsigned long)i], @"x", lines(YES)());
        }
        CHECK(readSaved(@"fill0"));
        SGLyricsCacheSave(@"fill500", @"x", lines(YES)());
        CHECK(readSaved(@"fill500"));
        for (NSString *apart in @[@"None", @"Picked", @"Translations"]) [NSFileManager.defaultManager removeItemAtURL:[saved URLByAppendingPathComponent:apart] error:nil];
        NSArray<NSString *> *kept = [NSFileManager.defaultManager contentsOfDirectoryAtPath:saved.path error:nil];
        CHECK(kept.count == 500 && [kept containsObject:@"fill0.plist"] && ![kept containsObject:@"fill1.plist"] && ![kept containsObject:@"c1.plist"]);
        // A local file's lyrics are not saved, nor anything that could name a path.
        SGLyricsCacheSave(@"../escape", @"x", lines(YES)());
        SGLyricsCacheSave(@"spotify:local:a", @"x", lines(YES)());
        drain();
        CHECK([NSFileManager.defaultManager contentsOfDirectoryAtPath:saved.path error:nil].count == 500);
        CHECK(![NSFileManager.defaultManager fileExistsAtPath:[saved.path.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"escape.plist"]]);
        [NSFileManager.defaultManager removeItemAtURL:saved error:nil];

        printf("lyrics-walk: all checks passed\n");
    }
    return 0;
}
