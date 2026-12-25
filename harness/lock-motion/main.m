// Checks what reaches the system's now playing as songs change while the lock screen's artwork moves:
// Shared/AnimatedArtwork/LockScreenMotion.x, SGMotionFollower.m and Shared/Player/NowPlayingExtras.x as the tweak builds
// them. The system's setter and getter are replaced underneath (this file links first, so its constructor runs before
// their %ctors); the player, the sources and the store are stubs. It exits non-zero when a check fails.
#import <MediaPlayer/MediaPlayer.h>
#import <objc/runtime.h>
#import "AnimatedArtwork.h"
#import "Shared/Player/NowPlayingExtras.h"
#import "Shared/Player/PlayerState.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static void run(void) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
}

#pragma mark - songs

@implementation SPTPlayerTrack {
@public
    NSString *_uri, *_title, *_picture;
}
- (id)URI { return _uri; }
- (NSString *)trackTitle { return _title; }
- (NSString *)artistName { return @"Artist"; }
- (NSDictionary *)metadata { return _picture ? @{@"image_url": _picture} : @{}; }
@end

@implementation SPTPlayerState {
@public
    SPTPlayerTrack *_track;
    NSArray *_future;
}
- (SPTPlayerTrack *)track { return _track; }
- (NSArray *)future { return _future; }
@end

static NSMutableDictionary<NSString *, NSURL *> *sg_clips;   // by URI, the clip its walk finds
static NSMutableSet<NSString *> *sg_late;       // walks of these answer only when told (answerLate)
static NSMutableSet<NSString *> *sg_refused;    // these are not kept when fetched ahead, as over cellular
static NSMutableDictionary<NSString *, dispatch_block_t> *sg_answers;

static SPTPlayerTrack *song(NSString *name, NSString *title, NSString *clip) {
    SPTPlayerTrack *track = [SPTPlayerTrack new];
    track->_uri = [@"spotify:track:" stringByAppendingString:name];
    track->_title = title;
    sg_clips[track->_uri] = clip ? [NSURL fileURLWithPath:[@"/clips" stringByAppendingPathComponent:clip]] : nil;
    return track;
}

#pragma mark - the system, underneath

static NSDictionary *sg_system;   // what the system was last given
static NSMutableArray<NSString *> *sg_given;   // each info given since the last skip began: title and clip
static char kFileKey;

static id motion(void) { return sg_system[MPNowPlayingInfoProperty3x4AnimatedArtwork]; }

// The file an artwork was made for, which SGMotionHold is told.
static NSString *fileOf(id artwork) {
    return artwork ? [objc_getAssociatedObject(artwork, &kFileKey) lastPathComponent] ?: @"?" : @"still";
}

static void systemSet(id self, SEL _cmd, NSDictionary *info) {
    sg_system = info;
    [sg_given addObject:[NSString stringWithFormat:@"%@ %@", info[MPMediaItemPropertyTitle], fileOf(motion())]];
}
static NSDictionary *systemGet(id self, SEL _cmd) { return sg_system; }
static NSArray *systemKeys(id self, SEL _cmd) { return @[MPNowPlayingInfoProperty3x4AnimatedArtwork]; }

// The artwork's handler for its video, kept so a check can ask as the lock screen does.
typedef void (^SGAskVideo)(CGSize size, void (^completion)(NSURL *url));
static char kAskKey;
static id (*sg_initArtwork)(id, SEL, NSString *, id, SGAskVideo);
static id initArtwork(id self, SEL _cmd, NSString *artworkID, id preview, SGAskVideo video) {
    id made = sg_initArtwork(self, _cmd, artworkID, preview, video);
    objc_setAssociatedObject(made, &kAskKey, video, OBJC_ASSOCIATION_COPY);
    return made;
}

static BOOL sg_lowPower;
static NSProcessInfoThermalState sg_heat;
static BOOL lowPower(id self, SEL _cmd) { return sg_lowPower; }
static NSProcessInfoThermalState heat(id self, SEL _cmd) { return sg_heat; }

__attribute__((constructor)) static void underneath(void) {
    Class center = MPNowPlayingInfoCenter.class;
    class_replaceMethod(center, @selector(setNowPlayingInfo:), (IMP)systemSet, "v@:@");
    class_replaceMethod(center, @selector(nowPlayingInfo), (IMP)systemGet, "@@:");
    class_replaceMethod(object_getClass(center), @selector(supportedAnimatedArtworkKeys), (IMP)systemKeys, "@@:");
    Method init = class_getInstanceMethod(MPMediaItemAnimatedArtwork.class,
                                          @selector(initWithArtworkID:previewImageRequestHandler:videoAssetFileURLRequestHandler:));
    sg_initArtwork = (void *)method_setImplementation(init, (IMP)initArtwork);
    Class phone = object_getClass(NSProcessInfo.processInfo);
    class_replaceMethod(phone, @selector(isLowPowerModeEnabled), (IMP)lowPower, "B@:");
    class_replaceMethod(phone, @selector(thermalState), (IMP)heat, "q@:");
    sg_clips = [NSMutableDictionary dictionary];
    sg_late = [NSMutableSet set];
    sg_refused = [NSMutableSet set];
    sg_answers = [NSMutableDictionary dictionary];
    sg_given = [NSMutableArray array];
}

#pragma mark - the store and the sources

static NSUInteger sg_posters, sg_cuts, sg_stopped;
static NSString *sg_slowCut;   // the cut of this clip goes on until it is stopped

void SGMotionHold(id owner, NSURL *file) { objc_setAssociatedObject(owner, &kFileKey, file, OBJC_ASSOCIATION_RETAIN); }
CGFloat SGMotionPixels(void) { return 900; }
CGSize SGLyricsClipSize(CGFloat pixels) { return CGSizeMake(pixels, pixels / 0.75); }

NSURL *SGMotionMadeFile(NSString *key) {
    NSArray<NSString *> *lines = [key componentsSeparatedByString:@"\n"];
    NSString *folder = [NSTemporaryDirectory() stringByAppendingFormat:@"lock-motion-%d", getpid()];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return [NSURL fileURLWithPath:[folder stringByAppendingFormat:@"/%@-of-%@", [lines[0] componentsSeparatedByString:@" "][0], lines[1]]];
}

// A clip named tall… is 9:16, any other 3:4.
void SGMotionPoster(NSURL *file, void (^done)(UIImage *poster)) {
    sg_posters++;
    CGSize size = [file.lastPathComponent hasPrefix:@"tall"] ? CGSizeMake(90, 160) : CGSizeMake(90, 120);
    UIImage *poster = [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {}];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ done(poster); });
}

BOOL SGMotionClipShapeUnless(NSURL *file, CGFloat ratio, NSURL *out, BOOL (^stop)(void)) {
    sg_cuts++;
    while ([file.lastPathComponent isEqual:sg_slowCut] && !stop()) [NSThread sleepForTimeInterval:0.005];
    if (stop()) {
        sg_stopped++;
        return NO;
    }
    return [NSData.data writeToURL:out atomically:YES];
}
BOOL SGMotionClipShape(NSURL *file, CGFloat ratio, NSURL *out) { return SGMotionClipShapeUnless(file, ratio, out, ^{ return NO; }); }
CGImageRef SGFluidClipFrame(CGImageRef cover, CGSize size) { return NULL; }
BOOL SGFluidClipWrite(NSURL *file, CGImageRef cover, CGSize size) { return NO; }

NSArray<NSString *> *SGMotionSourceOrder(void) { return @[@"canvas"]; }
BOOL SGMotionCanvasOutranks(NSArray<NSString *> *order, NSString *source) { return NO; }
NSURL *SGMotionCanvasIn(NSDictionary *metadata) { return nil; }
void SGMotionServiceCanvas(NSString *uri, void (^done)(NSURL *canvas)) { done(nil); }
void SGSpclientHeaders(void (^use)(NSDictionary<NSString *, NSString *> *headers)) {}

void SGMotionClipFor(NSString *uri, NSURL *canvas, NSString *artist, NSString *album, SGMotionShape shape, CGFloat pixels, BOOL ahead,
                     void (^done)(NSURL *file, NSString *source)) {
    dispatch_block_t answer = ^{
        NSURL *file = ahead && [sg_refused containsObject:uri] ? nil : sg_clips[uri];
        done(file, file ? @"canvas" : nil);
    };
    if (!ahead && [sg_late containsObject:uri]) sg_answers[uri] = answer;
    else answer();
}

static void answerLate(SPTPlayerTrack *track) {
    dispatch_block_t answer = sg_answers[track->_uri];
    [sg_answers removeObjectForKey:track->_uri];
    if (answer) answer();
}

#pragma mark - the settings and the player

static SGLockArtwork sg_artwork = SGLockArtworkMotion;
SGLockArtwork SGLockScreenArtwork(void) { return sg_artwork; }
BOOL SGFlag(NSString *key, BOOL fallback) { return fallback; }
void SGPrefsChanged(void) {}
void SGObservePrefs(void (^changed)(void)) {
    [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) { changed(); }];
}
BOOL SGIsLiveContainer(void) { return NO; }
NSBundle *SGHostBundle(void) { return NSBundle.mainBundle; }
static NSURL *sg_lyricsMotion;
void SGLyricsArtworkSetMotion(NSString *uri, NSURL *file) { sg_lyricsMotion = file; }

NSString *SGURIString(id uri) { return uri; }
static id<SGPlayerStateObserver> sg_observer;
static SPTPlayerState *sg_state;
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) { sg_observer = observer; }
SPTPlayerState *SGPlayerState(void) { return sg_state; }

static void tellState(SPTPlayerTrack *track, SPTPlayerTrack *next) {
    SPTPlayerState *state = [SPTPlayerState new];
    state->_track = track;
    state->_future = next ? @[next] : @[];
    sg_state = state;
    [sg_observer playerStateDidChange:state];
}

static MPMediaItemArtwork *sg_cover;   // the cover Spotify hands over with each info, nil for none

static void tellInfo(SPTPlayerTrack *track) {
    NSMutableDictionary *info = [@{MPMediaItemPropertyTitle: track->_title, MPNowPlayingInfoPropertyElapsedPlaybackTime: @0,
                                   MPNowPlayingInfoPropertyPlaybackRate: @1} mutableCopy];
    info[MPMediaItemPropertyArtwork] = sg_cover;
    MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo = info;
}

// A skip as far as one turn of the main queue goes.
static void skip(SPTPlayerTrack *track, SPTPlayerTrack *next, BOOL infoFirst) {
    [sg_given removeAllObjects];
    if (infoFirst) tellInfo(track);
    tellState(track, next);
    if (!infoFirst) tellInfo(track);
}

static BOOL shows(NSString *title, NSString *file) {
    return [sg_system[MPMediaItemPropertyTitle] isEqual:title] && [fileOf(motion()) isEqual:file];
}

static BOOL gave(NSString *what) { return [sg_given containsObject:what]; }

static NSString *given(void) { return [sg_given componentsJoinedByString:@", "]; }

#pragma mark - checks

static void nextReady(BOOL infoFirst) {
    printf("-- the next song made ready, %s\n", infoFirst ? "Spotify's info first" : "the player's state first");
    NSString *tag = infoFirst ? @"i" : @"s";
    SPTPlayerTrack *a = song([@"a" stringByAppendingString:tag], @"A", [@"tallA" stringByAppendingString:tag]);
    SPTPlayerTrack *b = song([@"b" stringByAppendingString:tag], @"B", [@"tallB" stringByAppendingString:tag]);
    NSString *cutA = [@"cut-of-tallA" stringByAppendingString:tag], *cutB = [@"cut-of-tallB" stringByAppendingString:tag];
    skip(a, b, infoFirst);
    run();
    check(shows(@"A", cutA), @"the first song's clip shows");
    NSUInteger posters = sg_posters, cuts = sg_cuts;
    check([NSFileManager.defaultManager fileExistsAtPath:SGMotionMadeFile([@"cut 2\ntallB" stringByAppendingString:tag]).path], @"the next one's cut is there");
    skip(b, nil, infoFirst);
    check(shows(@"B", cutB), [NSString stringWithFormat:@"the next one's clip is handed over in the turn of the skip (%@)", given()]);
    if (!infoFirst) check(!gave(@"A still") && !gave(@"B still"), @"and the still cover is never given");
    run();
    check(sg_posters == posters && sg_cuts == cuts, @"nothing is made again");
}

static void notReady(void) {
    printf("-- a next song not kept ahead\n");
    SPTPlayerTrack *a = song(@"nr-a", @"A", @"nrA"), *b = song(@"nr-b", @"B", @"nrB");
    [sg_refused addObject:b->_uri];
    skip(a, b, YES);
    run();
    check(shows(@"A", @"nrA"), @"the first song's clip shows");
    skip(b, nil, YES);
    check(shows(@"B", @"still"), @"the still cover shows");
    run();
    check(shows(@"B", @"nrB"), @"then its own clip");
}

static void oneClip(BOOL infoFirst, BOOL late) {
    printf("-- two songs with one clip, %s%s\n", infoFirst ? "Spotify's info first" : "the player's state first", late ? ", the second's walk late" : ", none made ready");
    SPTPlayerTrack *a = song(@"one-a", @"A", @"album"), *b = song(@"one-b", @"B", @"album");
    if (late) [sg_late addObject:b->_uri];
    sg_lowPower = !late;
    skip(a, b, infoFirst);
    run();
    id artwork = motion();
    skip(b, nil, infoFirst);
    check(shows(@"B", @"album") && motion() == artwork, [NSString stringWithFormat:@"the same artwork stays in the turn of the skip (%@)", given()]);
    if (!infoFirst) check(!gave(@"A still") && !gave(@"B still"), @"and the still cover is never given");
    answerLate(b);
    run();
    check(motion() == artwork, @"and is still the same after");
    [sg_late removeAllObjects];
    sg_lowPower = NO;
}

static void quickSkips(void) {
    printf("-- two quick skips, the first one's answer late\n");
    SPTPlayerTrack *a = song(@"q-a", @"A", @"qA"), *b = song(@"q-b", @"B", @"qB"), *c = song(@"q-c", @"C", @"qC");
    [sg_refused addObjectsFromArray:@[b->_uri, c->_uri]];
    [sg_late addObject:b->_uri];
    skip(a, b, YES);
    run();
    skip(b, c, YES);
    check(shows(@"B", @"still"), @"the first skip shows the still cover");
    skip(c, nil, YES);
    answerLate(b);
    check(shows(@"C", @"still"), @"the late answer is not the second's");
    run();
    check(shows(@"C", @"qC"), @"which ends on its own clip");
    // The first answered, but its still not made yet.
    [sg_late removeAllObjects];
    skip(b, c, YES);
    skip(a, nil, YES);
    run();
    check(shows(@"A", @"qA") && !gave(@"A qB"), @"nor is a still that comes late");
}

static void nextChanged(void) {
    printf("-- the next song changed after it was made ready\n");
    SPTPlayerTrack *a = song(@"nc-a", @"A", @"ncA"), *b = song(@"nc-b", @"B", @"tallNcB"), *d = song(@"nc-d", @"D", @"ncD");
    sg_slowCut = @"tallNcB";
    skip(a, b, NO);
    run();
    NSUInteger stopped = sg_stopped;
    skip(d, b, NO);
    check(shows(@"D", @"still"), [NSString stringWithFormat:@"another song shows the still cover (%@)", given()]);
    run();
    check(shows(@"D", @"ncD"), @"then its own clip");
    check(sg_stopped == stopped + 1, @"the cut made ahead is stopped");
    sg_slowCut = nil;
    skip(b, a, NO);
    check(shows(@"B", @"cut-of-tallNcB"), @"the song made ready before it still has its clip at once");
    run();
    skip(a, nil, NO);
    check(shows(@"A", @"ncA"), @"and the one after it");
    run();
}

static void asked(void) {
    printf("-- the lock screen asks while the next song's cut is made\n");
    SPTPlayerTrack *a = song(@"k-a", @"A", @"tallKA"), *b = song(@"k-b", @"B", @"tallKB");
    sg_slowCut = @"tallKB";
    skip(a, b, YES);
    run();
    __block NSURL *given = nil;
    SGAskVideo ask = objc_getAssociatedObject(motion(), &kAskKey);
    ask(CGSizeMake(90, 120), ^(NSURL *url) { given = url; });
    run();
    check([given.lastPathComponent isEqual:@"cut-of-tallKA"], @"the playing song's cut does not wait for it");
    sg_slowCut = nil;
    run();
    check([NSFileManager.defaultManager fileExistsAtPath:SGMotionMadeFile(@"cut 2\ntallKB").path], @"and the next one's is made after it");
    sg_slowCut = @"tallKC";
    SPTPlayerTrack *c = song(@"k-c", @"C", @"tallKC");
    skip(b, c, YES);
    run();
    NSUInteger cuts = sg_cuts;
    skip(c, nil, YES);
    given = nil;
    ask = objc_getAssociatedObject(motion(), &kAskKey);
    ask(CGSizeMake(90, 120), ^(NSURL *url) { given = url; });
    run();
    check(!given && sg_cuts == cuts, @"asked for the one being made, that cut goes on");
    sg_slowCut = nil;
    run();
    check([given.lastPathComponent isEqual:@"cut-of-tallKC"] && sg_cuts == cuts, @"and is the one given");
}

static void back(void) {
    printf("-- going back\n");
    SPTPlayerTrack *a = song(@"back-a", @"A", @"backA"), *b = song(@"back-b", @"B", @"backB"), *c = song(@"back-c", @"C", @"backC");
    skip(a, b, YES);
    run();
    skip(b, c, YES);
    run();
    skip(a, b, YES);
    check(shows(@"A", @"still"), @"the song before shows the still cover");
    run();
    check(shows(@"A", @"backA"), @"then its own clip");
}

static void noClip(void) {
    printf("-- a next song with no clip, and an ad\n");
    SPTPlayerTrack *a = song(@"no-a", @"A", @"noA"), *b = song(@"no-b", @"B", nil), *ad = song(@"no-ad", @"Ad", nil);
    ad->_uri = @"spotify:ad:1";
    [sg_late addObject:ad->_uri];
    for (SPTPlayerTrack *next in @[b, ad]) {
        skip(a, next, NO);
        run();
        check(shows(@"A", @"noA"), @"the first song's clip shows");
        skip(next, nil, NO);
        check(shows(next->_title, @"still"), [NSString stringWithFormat:@"the still cover shows (%@)", given()]);
        answerLate(next);
        run();
        check(shows(next->_title, @"still"), @"and stays");
    }
    [sg_late removeAllObjects];
}

static void walkLate(void) {
    printf("-- the next song made ready, but its walk takes longer\n");
    SPTPlayerTrack *a = song(@"w-a", @"A", @"wA"), *b = song(@"w-b", @"B", @"wB");
    skip(a, b, YES);
    run();
    [sg_late addObject:b->_uri];
    skip(b, nil, YES);
    check(shows(@"B", @"wB"), @"its clip is handed over in the turn of the skip");
    sg_clips[b->_uri] = [NSURL fileURLWithPath:@"/clips/wOther"];
    answerLate(b);
    run();
    check(shows(@"B", @"wOther"), @"and gives way to another the walk finds");
    [sg_late removeAllObjects];
}

static void oneTitle(void) {
    printf("-- two songs with one title\n");
    SPTPlayerTrack *a = song(@"t-a", @"Intro", @"tA"), *b = song(@"t-b", @"Intro", @"tB"), *c = song(@"t-c", @"Intro", nil);
    skip(a, b, NO);
    run();
    skip(b, c, NO);
    check(shows(@"Intro", @"tB") && [sg_given.lastObject isEqual:@"Intro tB"] && !gave(@"Intro tA"), [NSString stringWithFormat:@"the second has its own clip (%@)", given()]);
    run();
    skip(c, nil, NO);
    check(shows(@"Intro", @"still"), @"the third, without one, the still cover");
}

static void copied(void) {
    printf("-- Spotify builds the next info from the last one\n");
    SPTPlayerTrack *a = song(@"c-a", @"A", @"cA"), *b = song(@"c-b", @"B", @"cB");
    skip(a, b, NO);
    run();
    [sg_given removeAllObjects];
    tellState(b, nil);
    check(!gave(@"A still"), @"the last song's info keeps its clip until the next one comes");
    NSMutableDictionary *info = [MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo mutableCopy];
    info[MPMediaItemPropertyTitle] = @"Neither";
    MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo = info;
    check(shows(@"Neither", @"still"), @"and does not pass it on");
}

// As on the phone: some 20 ms after the player tells of the next song Spotify writes the last one's info again, afresh, and
// the next one's half a second later.
static void writtenAgain(void) {
    printf("-- Spotify writes the last song's info again after a skip\n");
    SPTPlayerTrack *a = song(@"wa-a", @"A", @"waA"), *ready = song(@"wa-b", @"B", @"waB"), *refused = song(@"wa-c", @"C", @"waC"),
                   *none = song(@"wa-d", @"D", nil);
    [sg_refused addObject:refused->_uri];
    for (SPTPlayerTrack *next in @[ready, refused, none]) {
        NSString *what = next == ready ? @"made ready" : next == refused ? @"not kept ahead" : @"with no clip";
        skip(a, next, NO);
        run();
        id artwork = motion();
        [sg_given removeAllObjects];
        tellState(next, nil);
        tellInfo(a);
        run();
        tellInfo(a);
        check(!gave(@"A still") && motion() == artwork, [NSString stringWithFormat:@"a next song %@: the last one's info keeps its clip (%@)", what, given()]);
        tellInfo(next);
        check(shows(next->_title, next == ready ? @"waB" : next == refused ? @"waC" : @"still"), @"and the next one's has its own, or none");
        tellInfo(a);
        check(shows(@"A", @"still"), @"after which the last one's clip is gone");
    }
    printf("-- and skips again before the next info\n");
    skip(a, ready, NO);
    run();
    [sg_given removeAllObjects];
    tellState(ready, none);
    tellInfo(a);
    tellState(none, nil);
    tellInfo(a);
    check(!gave(@"A still"), [NSString stringWithFormat:@"the info on show keeps its clip through both (%@)", given()]);
    tellInfo(none);
    check(shows(@"D", @"still"), @"and the last skip's song has none");
    skip(a, ready, NO);
    run();
    tellState(ready, a);
    tellInfo(a);
    run();
    [sg_given removeAllObjects];
    tellState(a, ready);
    tellInfo(a);
    run();
    check(shows(@"A", @"waA") && !gave(@"A still") && !gave(@"A waB"), [NSString stringWithFormat:@"back on the song still on show, its clip stays (%@)", given()]);
    printf("-- and the choice goes Off before the next info\n");
    tellState(ready, nil);
    sg_artwork = SGLockArtworkOff;
    [NSNotificationCenter.defaultCenter postNotificationName:NSUserDefaultsDidChangeNotification object:nil];
    run();
    tellInfo(a);
    tellInfo(ready);
    check(shows(@"B", @"still"), @"the next song has no clip");
    sg_artwork = SGLockArtworkMotion;
    [NSNotificationCenter.defaultCenter postNotificationName:NSUserDefaultsDidChangeNotification object:nil];
    run();
}

static MPMediaItemArtwork *coverOf(UIColor *color) {
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(64, 64)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [color setFill];
        [context fillRect:CGRectMake(0, 0, 64, 64)];
    }];
    return [[MPMediaItemArtwork alloc] initWithBoundsSize:image.size requestHandler:^UIImage *(CGSize size) { return image; }];
}

static void everySong(void) {
    printf("-- Every song: the clip made from the cover\n");
    sg_artwork = SGLockArtworkEverySong;
    SPTPlayerTrack *a = song(@"e-a", @"A", nil), *b = song(@"e-b", @"B", nil), *c = song(@"e-c", @"C", nil);
    a->_picture = b->_picture = @"red";
    c->_picture = @"blue";
    sg_cover = coverOf(UIColor.redColor);
    skip(a, b, YES);
    run();
    check(shows(@"A", @"fluid-of-red"), @"the cover's clip shows");
    id artwork = motion();
    skip(b, c, NO);
    check(shows(@"B", @"fluid-of-red") && motion() == artwork && !gave(@"B still"), [NSString stringWithFormat:@"it stays for the album's next song (%@)", given()]);
    run();
    check(motion() == artwork, @"and is not made again");
    sg_cover = coverOf(UIColor.blueColor);
    skip(c, nil, NO);
    check(!gave(@"C fluid-of-red"), @"another album's song never has it");
    run();
    check(shows(@"C", @"fluid-of-blue"), @"and gets its own cover's");
    sg_cover = nil;
    sg_artwork = SGLockArtworkMotion;
}

static void withLyrics(void) {
    printf("-- Moving artwork with lyrics\n");
    sg_artwork = SGLockArtworkMotionLyrics;
    SPTPlayerTrack *a = song(@"l-a", @"A", @"lA"), *b = song(@"l-b", @"B", @"tallLB");
    NSUInteger cuts = sg_cuts;
    SGLockMotionShowPlain(YES);
    skip(a, b, YES);
    run();
    check(shows(@"A", @"lA"), @"a song with no synced lines shows its clip plain");
    check(sg_cuts == cuts, @"no cut is made ahead");
    skip(b, nil, YES);
    check(shows(@"B", @"cut-of-tallLB"), @"the next one's plain clip is handed over in the turn of the skip");
    check([sg_lyricsMotion.lastPathComponent isEqual:@"tallLB"], @"and the lyrics have it too");
    SGLockMotionShowPlain(NO);
    check(shows(@"B", @"still"), @"it goes for the lyrics' clips");
    run();
    check(shows(@"B", @"still"), @"and stays away");
    sg_artwork = SGLockArtworkMotion;
}

static void atRest(void) {
    printf("-- Low Power Mode, a hot phone and Off\n");
    for (int i = 0; i < 3; i++) {
        SPTPlayerTrack *a = song([NSString stringWithFormat:@"r-a%d", i], @"A", [NSString stringWithFormat:@"rA%d", i]);
        SPTPlayerTrack *b = song([NSString stringWithFormat:@"r-b%d", i], @"B", [NSString stringWithFormat:@"tallRB%d", i]);
        sg_lowPower = i == 0;
        sg_heat = i == 1 ? NSProcessInfoThermalStateSerious : NSProcessInfoThermalStateNominal;
        sg_artwork = i == 2 ? SGLockArtworkOff : SGLockArtworkMotion;
        NSUInteger posters = sg_posters, cuts = sg_cuts;
        skip(a, b, YES);
        run();
        check(sg_posters == posters + (i == 2 ? 0 : 1) && sg_cuts == cuts, @"nothing is made ahead");
        check(shows(@"A", i == 2 ? @"still" : [NSString stringWithFormat:@"rA%d", i]), @"the playing song is as before");
    }
    sg_artwork = SGLockArtworkMotion;
}

int main(void) {
    @autoreleasepool {
        nextReady(YES);
        nextReady(NO);
        notReady();
        oneClip(YES, NO);
        oneClip(NO, NO);
        oneClip(NO, YES);
        quickSkips();
        nextChanged();
        asked();
        back();
        noClip();
        walkLate();
        oneTitle();
        copied();
        writtenAgain();
        everySong();
        withLyrics();
        atRest();
        [NSFileManager.defaultManager removeItemAtPath:[NSTemporaryDirectory() stringByAppendingFormat:@"lock-motion-%d", getpid()] error:nil];
        printf(failures ? "%d failed\n" : "all passed\n", failures);
        return failures ? 1 : 0;
    }
}
