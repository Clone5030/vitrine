// Checks what reaches the system's now playing through the mod's two hooks of the setter,
// Shared/Player/NowPlayingExtras.x and Shared/LockScreenLyrics/LockScreenLyrics.x, built as the tweak
// builds them. The system's setter and getter are replaced underneath both (this file links first, so its
// constructor runs before their %ctors), and Karaoke is a stub with two lines. Run with LSL=1 for lock
// screen lyrics on, without it for off, and with TITLE=1 beside it for Artist in the title; it exits non-zero when a
// check fails.
#import <MediaPlayer/MediaPlayer.h>
#import <objc/runtime.h>
#include <stdlib.h>
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LockScreenLyrics/LockScreenLyrics.h"
#import "Shared/Player/NowPlayingExtras.h"
#import "Headers/SPTPlayer.h"

#pragma mark - the system, underneath

static NSDictionary *sg_system;   // what the system was last given
static NSUInteger sg_sets;

static void systemSet(id self, SEL _cmd, NSDictionary *info) {
    sg_system = info;
    sg_sets++;
}

static NSDictionary *systemGet(id self, SEL _cmd) {
    return sg_system;
}

__attribute__((constructor)) static void underneath(void) {
    Class center = MPNowPlayingInfoCenter.class;
    class_replaceMethod(center, @selector(setNowPlayingInfo:), (IMP)systemSet, "v@:@");
    class_replaceMethod(center, @selector(nowPlayingInfo), (IMP)systemGet, "@@:");
}

#pragma mark - stubs

BOOL SGFlag(NSString *key, BOOL fallback) {
    if ([key isEqualToString:SGKeyLockScreenArtistInTitle]) return getenv("TITLE") != NULL;
    return getenv("LSL") != NULL;
}
void SGPrefsChanged(void) {}
void SGObservePrefs(void (^changed)(void)) {}
BOOL SGIsLiveContainer(void) { return NO; }
NSBundle *SGHostBundle(void) { return NSBundle.mainBundle; }
// The Vitrine Addon's large cover is not there.
BOOL SGLockCoverLyricsWanted(void) { return NO; }
BOOL SGLockCoverLyricsPicked(void) { return NO; }

@implementation SPTPlayerTrack {
@public
    NSString *_title;
}
- (NSString *)trackTitle { return _title; }
@end

@implementation SPTPlayerState {
@public
    SPTPlayerTrack *_track;
}
- (SPTPlayerTrack *)track { return _track; }
@end

@interface SGStubPlayer : NSObject
@property (nonatomic) SPTPlayerState *state;
@end
@implementation SGStubPlayer
@end

static SGStubPlayer *sg_player;
static NSArray<SGKaraokeLine *> *sg_lines;

id SGKaraokePlayer(void) { return sg_player; }
NSString *SGKaraokePlayingTrack(void) { return @"track"; }
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *trackID) { return sg_lines; }
void SGKaraokeRequestLyrics(NSString *trackID) {}
BOOL SGKaraokeLooking(NSString *trackID) { return NO; }
void SGLyricsSyncSavedTranslationOnce(NSString *trackID, NSArray<SGKaraokeLine *> *lines) {}
// The lines are there from the start, so nothing is posted under it.
NSNotificationName const SGKaraokeLinesKeptNotification = @"harness.karaokeLinesKept";
NSInteger SGKaraokeDelayMs(void) { return [NSUserDefaults.standardUserDefaults integerForKey:SGKeyLyricsDelay]; }

static SGKaraokeLine *lineOf(NSString *text, NSInteger start, NSInteger end) {
    SGKaraokeWord *word = [SGKaraokeWord new];
    word.text = text;
    word.start = start;
    word.end = end;
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = @[word];
    line.start = start;
    line.end = end;
    line.timing = SGKaraokeTimingWords;
    return line;
}

#pragma mark - checks

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static void runFor(NSTimeInterval seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static NSDictionary *spotifyInfo(NSString *title, double elapsed, double rate) {
    return @{MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: @"Artist",
             MPNowPlayingInfoPropertyElapsedPlaybackTime: @(elapsed), MPNowPlayingInfoPropertyPlaybackRate: @(rate)};
}

static double systemElapsed(void) {
    return [sg_system[MPNowPlayingInfoPropertyElapsedPlaybackTime] doubleValue];
}

// Lock screen lyrics: once the line is let go, the artist comes back with the clock moved on, and the
// extras' clock, which records what passes, is not pulled back by it either.
static void progressBar(void) {
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    // Rate 4, so the 4 s break after the line's end comes in about a second of wall time.
    const double rate = 4;
    CFAbsoluteTime setAt = CFAbsoluteTimeGetCurrent();
    center.nowPlayingInfo = spotifyInfo(@"Song", 0, rate);
    check([sg_system[MPMediaItemPropertyArtist] isEqual:@"Hello"], @"the line sung shows in place of the artist");
    runFor(1.6);
    double expected = rate * (CFAbsoluteTimeGetCurrent() - setAt);
    check([sg_system[MPMediaItemPropertyArtist] isEqual:@"Artist"], @"the artist comes back in the break");
    // The line is let go 4 s past its end at 0.1 s, so the info that lets it go is from 4.1 s on.
    check(systemElapsed() > 4.1 && systemElapsed() <= expected,
          [NSString stringWithFormat:@"the break's info is at %.2f s, not Spotify's 0", systemElapsed()]);
    SGNowPlayingSetExtras(@"haptics", @{MPNowPlayingInfoPropertyInternationalStandardRecordingCode: @"ISRC"}, @"Song");
    expected = rate * (CFAbsoluteTimeGetCurrent() - setAt);
    check(fabs(systemElapsed() - expected) < 1.5,
          [NSString stringWithFormat:@"an extra's resend is at %.2f s (expected about %.2f)", systemElapsed(), expected]);
    SGNowPlayingSetExtras(@"haptics", nil, nil);
}

// The title and artist while a line shows and in the break after it, with Artist in the title on or off. An extra goes
// by Spotify's own title, so the joined one must not lose it.
static void titleRow(BOOL joined) {
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    NSString *key = MPNowPlayingInfoPropertyInternationalStandardRecordingCode;
    center.nowPlayingInfo = spotifyInfo(@"Song", 0, 4);
    SGNowPlayingSetExtras(@"haptics", @{key: @"ISRC"}, @"Song");
    NSString *title = joined ? @"Song · Artist" : @"Song";
    check([sg_system[MPMediaItemPropertyTitle] isEqual:title],
          [NSString stringWithFormat:@"while a line shows the title is \"%@\"", sg_system[MPMediaItemPropertyTitle]]);
    check([sg_system[MPMediaItemPropertyArtist] isEqual:@"Hello"], @"and the artist is the line");
    check([sg_system[key] isEqual:@"ISRC"], @"and the extra is on");
    NSDictionary *read = center.nowPlayingInfo;
    check([read[MPMediaItemPropertyTitle] isEqual:@"Song"] && [read[MPMediaItemPropertyArtist] isEqual:@"Artist"],
          @"and Spotify reads its own title and artist back");
    runFor(1.6);
    check([sg_system[MPMediaItemPropertyTitle] isEqual:@"Song"] && [sg_system[MPMediaItemPropertyArtist] isEqual:@"Artist"],
          @"in the break the title and artist are Spotify's own");
    check([sg_system[key] isEqual:@"ISRC"], @"and the extra is still on");
    // The next line, at 60 s, brought in from the break by the timer rather than by an info of Spotify's. The line
    // let go stays gone right up to it.
    center.nowPlayingInfo = spotifyInfo(@"Song", 57, 4);
    check([sg_system[MPMediaItemPropertyTitle] isEqual:@"Song"] && [sg_system[MPMediaItemPropertyArtist] isEqual:@"Artist"],
          @"3 s before the next line the title and artist are still Spotify's own");
    runFor(1);
    check([sg_system[MPMediaItemPropertyTitle] isEqual:title] && [sg_system[MPMediaItemPropertyArtist] isEqual:@"Later"],
          @"the next line brings its title and itself in");
    check([sg_system[key] isEqual:@"ISRC"], @"and the extra stays on through it");
    SGNowPlayingSetExtras(@"haptics", nil, nil);
}

// Lock screen translation (on with LSL, as every flag is): a translation longer than the row is cut by its own
// length, not the line's, and its pieces follow the line's clock.
static void translation(void) {
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    NSArray<SGKaraokeLine *> *was = sg_lines;
    SGKaraokeLine *line = lineOf(@"Hola", 0, 4000);
    line.translation = @"This translation runs well past what the lock screen's artist row holds";
    sg_lines = @[line];
    center.nowPlayingInfo = spotifyInfo(@"Song", 0, 0);
    NSString *first = sg_system[MPMediaItemPropertyArtist];
    check(first.length > 0 && first.length <= 30 && [line.translation hasPrefix:first],
          [NSString stringWithFormat:@"the translation's first piece shows: \"%@\"", first]);
    center.nowPlayingInfo = spotifyInfo(@"Song", 3.9, 0);
    NSString *last = sg_system[MPMediaItemPropertyArtist];
    check(last.length > 0 && last.length <= 30 && [line.translation hasSuffix:last],
          [NSString stringWithFormat:@"its last piece shows by the line's end: \"%@\"", last]);
    sg_lines = was;
}

// A speed Spotify has no word of: the system's bar runs at it from where it is, and so do the lines.
static void newRate(BOOL lyrics) {
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    CFAbsoluteTime setAt = CFAbsoluteTimeGetCurrent();
    center.nowPlayingInfo = spotifyInfo(@"Song", 56, 1);
    runFor(0.5);
    double expected = 56 + CFAbsoluteTimeGetCurrent() - setAt;
    SGNowPlayingSetRate(8);
    check([sg_system[MPNowPlayingInfoPropertyPlaybackRate] doubleValue] == 8 && fabs(systemElapsed() - expected) < 0.2,
          [NSString stringWithFormat:@"the new rate is sent, from %.2f s", systemElapsed()]);
    if (lyrics) {
        runFor(1);
        check([sg_system[MPMediaItemPropertyArtist] isEqual:@"Later"], @"and the line 3.5 s on is up within a second");
    }
    NSUInteger sets = sg_sets;
    SGNowPlayingSetRate(8);
    check(sg_sets == sets, @"the same rate is not sent again");
    center.nowPlayingInfo = spotifyInfo(@"Song", 70, 0);
    sets = sg_sets;
    SGNowPlayingSetRate(2);
    check(sg_sets == sets, @"nor is one while the song stands still");
}

// Two tracks with one title: what the first had must not stay on the second's info once it is cleared.
static void sameTitle(void) {
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    NSString *key = MPNowPlayingInfoPropertyInternationalStandardRecordingCode;
    center.nowPlayingInfo = spotifyInfo(@"Intro", 50, 0);
    SGNowPlayingSetExtras(@"lyrics", @{key: @"first"}, @"Intro");
    check([sg_system[key] isEqual:@"first"], @"the extra rides on its title's info");
    center.nowPlayingInfo = spotifyInfo(@"Intro", 0, 0);   // the next track, also called Intro
    check([sg_system[key] isEqual:@"first"], @"it rides on the next track of that title until cleared");
    SGNowPlayingSetExtras(@"lyrics", nil, nil);
    check(sg_system && !sg_system[key], @"cleared, it is taken off the info at once");
    check(fabs(systemElapsed()) < 0.01, @"the paused clock is kept");

    // Spotify building its next info from the one it reads back, so the extra comes along under a new title.
    SGNowPlayingSetExtras(@"lyrics", @{key: @"second"}, @"Intro");
    NSMutableDictionary *copied = [center.nowPlayingInfo mutableCopy];
    copied[MPMediaItemPropertyTitle] = @"Outro";
    center.nowPlayingInfo = copied;
    check([sg_system[key] isEqual:@"second"], @"copied, it rides on another title's info");
    SGNowPlayingSetExtras(@"lyrics", nil, nil);
    check(!sg_system[key], @"cleared, it comes off an info it was copied onto");

    // Nothing to take off: nothing is sent.
    SGNowPlayingSetExtras(@"lyrics", @{key: @"third"}, @"Intro");
    NSUInteger sets = sg_sets;
    SGNowPlayingSetExtras(@"lyrics", nil, nil);
    check(sg_sets == sets, @"cleared for another title, the info is not sent again");

    // Another owner's extra for the same title stays.
    center.nowPlayingInfo = spotifyInfo(@"Intro", 0, 0);
    SGNowPlayingSetExtras(@"haptics", @{@"other": @"kept"}, @"Intro");
    SGNowPlayingSetExtras(@"lyrics", @{key: @"fourth"}, @"Intro");
    SGNowPlayingSetExtras(@"lyrics", nil, nil);
    check(!sg_system[key] && [sg_system[@"other"] isEqual:@"kept"], @"another owner's extra stays on");
    SGNowPlayingSetExtras(@"haptics", nil, nil);

    // The next song's extras, or its having none, set while the info is still the last one's.
    for (int i = 0; i < 2; i++) {
        center.nowPlayingInfo = spotifyInfo(@"Intro", 0, 0);
        SGNowPlayingSetExtras(@"lyrics", @{key: @"fifth"}, @"Intro");
        SGNowPlayingSetExtras(@"lyrics", i ? nil : @{key: @"sixth"}, @"Outro");
        center.nowPlayingInfo = spotifyInfo(@"Intro", 0, 0);
        check([sg_system[key] isEqual:@"fifth"], @"the last song's info written afresh has its extra back");
        SGNowPlayingSetExtras(@"lyrics", nil, nil);
        check(!sg_system[key], @"cleared for no song, it goes at once");
        center.nowPlayingInfo = spotifyInfo(@"Intro", 0, 0);
        check(!sg_system[key], @"and does not come back");
    }
}

static MPMediaItemArtwork *artworkOf(UIColor *color) {
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(64, 64)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [color setFill];
        [context fillRect:CGRectMake(0, 0, 64, 64)];
    }];
    return [[MPMediaItemArtwork alloc] initWithBoundsSize:image.size requestHandler:^UIImage *(CGSize size) { return image; }];
}

// Spotify's placeholder, then the cover, each a new artwork object under one title: told once each, and told apart by look.
static void coverAfterPlaceholder(void) {
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    __block NSUInteger told = 0;
    id watch = [NSNotificationCenter.defaultCenter addObserverForName:SGNowPlayingCoverDidChangeNotification object:nil queue:nil
                                                           usingBlock:^(NSNotification *note) { told++; }];
    void (^send)(MPMediaItemArtwork *) = ^(MPMediaItemArtwork *artwork) {
        NSMutableDictionary *info = [spotifyInfo(@"Song", 70, 0) mutableCopy];
        info[MPMediaItemPropertyArtwork] = artwork;
        center.nowPlayingInfo = info;
        runFor(0.1);
    };
    NSString *placeholder, *cover, *again;
    MPMediaItemArtwork *gray = artworkOf(UIColor.grayColor), *red = artworkOf(UIColor.redColor), *sameRed = artworkOf(UIColor.redColor);
    send(gray);
    check(SGNowPlayingCover(@"Song", &placeholder) != nil && told == 1, @"a placeholder is told of and read");
    send(gray);
    check(told == 1, @"the same artwork sent again is not told of");
    check(!SGNowPlayingCover(@"Other", NULL), @"nothing is read for another title");
    send(red);
    check(SGNowPlayingCover(@"Song", &cover) != nil && told == 2 && ![cover isEqualToString:placeholder], @"the cover after it is told of, with a mark of its own");
    send(sameRed);
    check(SGNowPlayingCover(@"Song", &again) != nil && [again isEqualToString:cover], @"the same cover in a new object keeps its mark");
    [NSNotificationCenter.defaultCenter removeObserver:watch];
}

int main(void) {
    @autoreleasepool {
        SPTPlayerTrack *track = [SPTPlayerTrack new];
        track->_title = @"Song";
        SPTPlayerState *state = [SPTPlayerState new];
        state->_track = track;
        sg_player = [SGStubPlayer new];
        sg_player.state = state;
        sg_lines = @[lineOf(@"Hello", 0, 100), lineOf(@"Later", 60000, 61000)];
        BOOL lyrics = getenv("LSL") != NULL;
        BOOL joined = getenv("TITLE") != NULL;
        printf("lock screen lyrics %s%s\n", lyrics ? "on" : "off", joined ? ", artist in the title" : "");
        if (lyrics) progressBar();
        if (lyrics) titleRow(joined);
        if (lyrics) translation();
        newRate(lyrics);
        sameTitle();
        coverAfterPlaceholder();
        printf(failures ? "%d failed\n" : "all passed\n", failures);
        return failures ? 1 : 0;
    }
}
