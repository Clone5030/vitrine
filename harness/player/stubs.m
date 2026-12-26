#import "substrate.h"
// What the player harness does not compile: the Kit's hooks (SGRAccent.x, SGRRepaint.x), the rest of
// the player's hooks, the lyrics store and the haptics. Everything here answers the way the phone would
// for one track with lyrics, so the redesign's own code is what is being looked at. The player itself
// is a mock the harness drives: SGRHarnessSetTrack reports a track change to every observer.
#import <UIKit/UIKit.h>
#import "Shared/Lyrics/Lyrics.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Player/PlayerState.h"

#pragma mark - SGRAccent.x, SGRRepaint.x

UIColor *SGRAccentColor(void) { return nil; }
// Spotify's own green is kept, so no color is swapped (PlayerCoverAccent.x asks).
NSInteger SGRAccentRGB(void) { return 0x1ED760; }
BOOL SGRAccentSwap(CGFloat *r, CGFloat *g, CGFloat *b) { return NO; }
__weak UIView *sgr_nowPlayingRoot = nil;
NSHashTable<UIView *> *sgr_nowPlayingPainted = nil;
__weak UIView *sgr_lyricsPageRoot = nil;
__weak UIView *sgr_playlistRoot = nil;

#pragma mark - Shared/Player/PlayerEvents.x

NSString *const SGPlayerTransitionNotification = @"spotifyglass.playerTransition";
NSString *const SGPlayerTransitionEndedNotification = @"spotifyglass.playerTransitionEnded";
CFTimeInterval SGPlayerTransitionEnds(void) { return 0; }

#pragma mark - Shared/Player/PlayerState.x

NSString *SGURIString(id uri) {
    if ([uri isKindOfClass:NSString.class]) return uri;
    if ([uri isKindOfClass:NSURL.class]) return ((NSURL *)uri).absoluteString;
    return nil;
}

// A player that plays what the harness tells it to, reporting on the main thread the way
// Shared/Player/PlayerState.x moves Spotify's reports onto it.
@implementation SPTPlayerTrack
- (id)copyWithZone:(NSZone *)zone {
    SPTPlayerTrack *copy = [SPTPlayerTrack new];
    for (NSString *key in @[@"URI", @"metadata", @"artistName"]) [copy setValue:[self valueForKey:key] forKey:key];
    return copy;
}
@end
@implementation SPTPlayerOptions
@end
static NSString *sg_named;   // see SGRHarnessNames
NSInteger SGKaraokePositionMs(void);
@implementation SPTPlayerState
// The harness' own clock, which in `next` is still the song before's.
- (id)copyWithZone:(NSZone *)zone {
    SPTPlayerState *copy = [SPTPlayerState new];
    for (NSString *key in @[@"track", @"isPaused", @"isPlaying", @"playbackSpeed", @"duration"]) [copy setValue:[self valueForKey:key] forKey:key];
    return copy;
}
- (double)position { return sg_named ? 0 : SGKaraokePositionMs() / 1000.0; }
@end

static NSHashTable *sg_observers;
static SPTPlayerState *sg_state;

void SGAddPlayerStateObserver(id observer) {
    if (!sg_observers) sg_observers = [NSHashTable weakObjectsHashTable];
    [sg_observers addObject:observer];
}
SPTPlayerState *SGPlayerState(void) { return sg_state; }

// `imageURI` is the xlarge picture as Spotify's metadata has it, spotify:image:<40 hex digits>, or nil for
// a track whose metadata names none.
void SGRHarnessSetTrack(NSString *uri, NSString *imageURI, BOOL paused) {
    SPTPlayerTrack *track = [SPTPlayerTrack new];
    [track setValue:uri forKey:@"URI"];
    NSMutableDictionary *metadata = [@{@"title": uri} mutableCopy];
    if (imageURI) {
        // The four sizes share the picture's last 24 digits (out/karaoke-diag.log:174-177 on the phone).
        NSString *hash = [imageURI substringFromIndex:imageURI.length - 24];
        metadata[@"image_xlarge_url"] = imageURI;
        metadata[@"image_large_url"] = imageURI;
        metadata[@"image_url"] = [@"spotify:image:ab67616d00001e02" stringByAppendingString:hash];
        metadata[@"image_small_url"] = [@"spotify:image:ab67616d00004851" stringByAppendingString:hash];
    }
    // HARNESS_ARTIST, HARNESS_ALBUM and HARNESS_CANVAS (a video URL) give Animated artwork something to find.
    NSDictionary<NSString *, NSString *> *env = NSProcessInfo.processInfo.environment;
    if (env[@"HARNESS_ARTIST"]) [track setValue:env[@"HARNESS_ARTIST"] forKey:@"artistName"];
    if (env[@"HARNESS_ALBUM"]) metadata[@"album_title"] = env[@"HARNESS_ALBUM"];
    if (env[@"HARNESS_CANVAS"]) {
        metadata[@"canvas.type"] = @"VIDEO_LOOPING_RANDOM";
        metadata[@"canvas.url"] = env[@"HARNESS_CANVAS"];
    }
    [track setValue:metadata forKey:@"metadata"];
    SPTPlayerState *state = [SPTPlayerState new];
    [state setValue:track forKey:@"track"];
    [state setValue:@(paused) forKey:@"isPaused"];
    [state setValue:@(!paused) forKey:@"isPlaying"];
    [state setValue:@(paused ? 0 : 1) forKey:@"playbackSpeed"];
    sg_state = state;
    // Their order is a hash table's. HARNESS_KIT_LAST puts the Kit's artwork after everybody who asks for it.
    NSArray *observers = sg_observers.allObjects;
    if (env[@"HARNESS_KIT_LAST"]) {
        observers = [observers sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
            Class kit = NSClassFromString(@"SGRArtworkFollower");
            return [@([a isKindOfClass:kit]) compare:@([b isKindOfClass:kit])];
        }];
    }
    for (id<SGPlayerStateObserver> observer in observers) [observer playerStateDidChange:state];
}
// The state as it is now, as the player reports one with another context.
void SGReportPlayerStateAgain(void) {
    for (id<SGPlayerStateObserver> observer in sg_observers.allObjects) {
        if ([observer respondsToSelector:@selector(playerStateDidReport:)]) [observer playerStateDidReport:sg_state];
        [observer playerStateDidChange:sg_state];
    }
}

#pragma mark - Shared/Haptics

void SGPlayFeedback(NSInteger feedback) {}
void SGPrepareFeedback(NSInteger feedback) {}

#pragma mark - Shared/LyricsSources

NSString *SGLyricsCreditFor(NSString *trackID) { return @"the harness"; }
BOOL SGLyricsCreditRequired(NSString *credit) { return NO; }
NSArray *SGLyricsCreditLinks(NSString *text) { return nil; }
void SGLyricsOpenCreditLinks(NSArray *links, UIView *from) {}
@class SGLyricsResult;
BOOL SGLyricsFetching(NSString *trackID) { return NO; }
void SGLyricsFetch(NSString *trackID, void (^done)(SGLyricsResult *result)) {}

#pragma mark - Shared/Lyrics/KaraokeSource.x

static NSArray<SGKaraokeLine *> *sg_lines;
static NSString *sg_track = @"harness";
static NSInteger sg_position;
static CFTimeInterval sg_started;

// The `next` scenario: each song's own lines, and the song the player itself still names as another is reported.
static NSDictionary<NSString *, NSArray<SGKaraokeLine *> *> *sg_linesOf;
void SGRHarnessNames(NSString *track, NSDictionary<NSString *, NSArray<SGKaraokeLine *> *> *linesOf) {
    sg_named = track;
    sg_linesOf = linesOf;
}

NSString *SGKaraokePlayingTrack(void) { return sg_named ?: sg_track; }
NSString *SGKaraokeTrackIn(SPTPlayerState *state) {
    return sg_named ? [SGURIString(state.track.URI) componentsSeparatedByString:@":"].lastObject : sg_track;
}
NSInteger SGLyricsDelayMs(void) { return [NSUserDefaults.standardUserDefaults integerForKey:SGKeyLyricsDelay]; }
NSInteger SGLyricsTrackOffsetMs(NSString *trackID) { return 0; }
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *trackID) { return sg_linesOf ? sg_linesOf[trackID] : sg_lines; }
void SGKaraokeKeepLines(NSString *trackID, NSArray<SGKaraokeLine *> *lines) { sg_lines = lines; }
void SGKaraokeRequestLyrics(NSString *trackID) {}
NSNotificationName const SGKaraokeLinesKeptNotification = @"harness.karaokeLinesKept";
static BOOL sg_looking;   // the `late` scenario: the lines are still being looked for
void SGRHarnessLooking(BOOL looking) { sg_looking = looking; }
BOOL SGKaraokeLooking(NSString *trackID) { return sg_looking; }
id sg_harnessPlayer;   // `turnedtitle`: what is asked of the player
id SGKaraokePlayer(void) { return sg_harnessPlayer; }
SPTPlayerTrack *SGKaraokeTrackFor(NSString *trackID) { return nil; }
void SGKaraokeRememberTrack(SPTPlayerTrack *track, NSString *trackID) {}

// The song runs on from the moment the harness started it, so the sweep is alive in a screenshot.
NSInteger SGKaraokeDelayMs(void) { return [NSUserDefaults.standardUserDefaults integerForKey:SGKeyLyricsDelay]; }

NSInteger SGKaraokePositionMs(void) {
    if (!sg_started) return sg_position;
    return sg_position + (NSInteger)((CACurrentMediaTime() - sg_started) * 1000);
}
void SGKaraokeSeek(NSInteger ms) {
    sg_position = ms;
    sg_started = CACurrentMediaTime();
}
void SGRHarnessPlayFrom(NSInteger ms) { SGKaraokeSeek(ms); }

// Line meanings: Genius is not asked in the harness. The sheet itself is the real one (MeaningSheet.m).
#import "Shared/LyricsMeanings/Meanings.h"
@implementation SGLyricsMeaning
@end
void SGLyricsMeaningsFor(NSString *trackID, NSArray<SGKaraokeLine *> *lines,
                         void (^done)(NSDictionary<NSNumber *, NSArray<SGLyricsMeaning *> *> *byLine)) {}

// AI translation and the settings framework's top controller: not part of the harness.
#import "Shared/LyricsTranslation/LyricsTranslation.h"
BOOL SGAITranslatorReady(void) { return NO; }
NSString *SGLyricsTranslationTarget(void) { return @"en"; }
void SGLyricsTranslateWithAI(NSString *trackID, NSArray<SGKaraokeLine *> *lines, NSString *languageTag,
                             void (^done)(NSArray<NSString *> *translations, NSString *error)) { done(nil, @"harness"); }
// No translation language is asked for, so none of these is reached past its name.
NSString *SGLyricsTranslationLanguage(void) { return nil; }
NSString *SGAITranslatorName(void) { return @"Gemini"; }
NSString *SGAITranslatorRecipient(void) { return @"Google"; }
NSString *SGLyricsSongName(NSString *trackID) { return @"the harness's song"; }
@implementation SGTranslationSource
+ (instancetype)by:(NSString *)by model:(NSString *)model made:(NSDate *)made { return [self new]; }
- (NSString *)name { return @"Unknown"; }
- (BOOL)deletable { return NO; }
@end
SGTranslationSource *SGAITranslatorSource(void) { return [SGTranslationSource by:@"gemini" model:nil made:nil]; }
@implementation SGOnDeviceTranslation
+ (BOOL)translationAvailable { return NO; }
+ (BOOL)appleIntelligenceAvailable:(NSString *)languageTag { return NO; }
+ (void)translate:(NSArray<NSString *> *)lines to:(NSString *)languageTag done:(void (^)(NSArray<NSString *> *, NSString *))done { done(nil, @"harness"); }
+ (void)translateWithAppleIntelligence:(NSArray<NSString *> *)lines to:(NSString *)languageTag song:(NSString *)song
                              progress:(void (^)(NSArray<NSString *> *))progress done:(void (^)(NSArray<NSString *> *, NSString *))done { done(nil, @"harness"); }
@end
NSNotificationName const SGLyricsTranslationsDidChangeNotification = @"harness.lyricsTranslationsDidChange";
SGTranslationSource *SGLyricsSyncSavedTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines) { return nil; }
SGTranslationSource *SGLyricsSaveTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines, SGTranslationSource *source, void (^saved)(BOOL written)) {
    if (saved) dispatch_async(dispatch_get_main_queue(), ^{ saved(YES); });
    return source;
}
void SGLyricsDeleteSavedTranslation(NSString *track, NSString *language) {}
// LyricsPick.m: no source is picked by hand in the harness.
NSNotificationName const SGLyricsSourceChosenNotification = @"harness.lyricsSourceChosen";

// Local files: no edits in the harness, so the name is all PlayerLyrics.x needs to watch for one.
#import "Shared/LocalFiles/LocalFiles.h"
NSNotificationName const SGLocalFileEditsDidChangeNotification = @"harness.localFileEditsDidChange";
NSString *SGLocalFileCoverInURL(NSString *url) { return nil; }
UIImage *SGLocalFileFallbackCover(SPTPlayerTrack *track) { return nil; }

// Speed and pitch: a number the harness keeps, with no audio behind it.
static double sg_speed = 1;
double SGPlayerSpeed(void) { return sg_speed; }
BOOL SGPlayerSpeedAllowed(void) { return YES; }
void SGPlayerHoldSpeed(double speed) { sg_speed = speed ?: 1; NSLog(@"[harness] speed %.2f", speed); }

// The audio effects' reader (AudioEffects.x): a song of the harness's own, 120 beats a minute at 48 kHz, a kick on
// every beat, hats between, a bass line, a chord and a tune, handed to the reader in buffers of 1024 on a queue of
// its own, as the render thread would, for as long as one is set.
#import <stdatomic.h>
#import "Shared/AudioEffects/AudioEffects.h"

static _Atomic(SGAudioOutputReader) sg_reader;
static dispatch_source_t sg_audio;
_Atomic(BOOL) sgr_harnessNoSound;   // the song plays on, but nothing reaches the reader, as when another device plays it

BOOL SGRHarnessReading(void) { return atomic_load(&sg_reader) != NULL; }

static void synthesize(float *out, uint64_t start, int count, double rate) {
    static const double bass[] = {55, 73.42, 65.41, 49}, tune[] = {440, 523.25, 587.33, 659.25, 783.99, 659.25, 587.33, 523.25};
    for (int i = 0; i < count; i++) {
        double t = (start + i) / rate, beat = fmod(t, 0.5), half = fmod(t + 0.25, 0.5);
        int bar = (int)(t / 2) % 4, note = (int)(t / 0.5) % 8;
        double kick = 0.55 * sin(2 * M_PI * 52 * beat) * exp(-9 * beat);
        double hat = 0.12 * (2.0 * arc4random_uniform(1 << 16) / (1 << 16) - 1) * exp(-50 * half);
        double low = 0.22 * sin(2 * M_PI * bass[bar] * t);
        double chord = 0.05 * (0.6 + 0.4 * sin(2 * M_PI * 0.25 * t)) * (sin(2 * M_PI * 220 * t) + sin(2 * M_PI * 277.18 * t) + sin(2 * M_PI * 329.63 * t));
        double lead = 0.08 * sin(2 * M_PI * tune[note] * t) * (1 - exp(-20 * beat));
        out[i] = (float)(kick + hat + low + chord + lead);
    }
}

void SGAudioSetOutputReader(SGAudioOutputReader reader) {
    atomic_store(&sg_reader, reader);
    NSLog(@"[harness] output reader %@", reader ? @"on" : @"off");
    if (sg_audio) return;
    __block uint64_t played = 0;
    sg_audio = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_queue_create("harness.audio", DISPATCH_QUEUE_SERIAL));
    dispatch_source_set_timer(sg_audio, DISPATCH_TIME_NOW, (uint64_t)(1024 / 48000.0 * NSEC_PER_SEC), NSEC_PER_MSEC);
    dispatch_source_set_event_handler(sg_audio, ^{
        if (atomic_load(&sgr_harnessNoSound)) return;
        static float buffer[1024];
        synthesize(buffer, played, 1024, 48000);
        played += 1024;
        SGAudioOutputReader now = atomic_load(&sg_reader);
        if (now) now(buffer, 1024, 48000);
    });
    dispatch_resume(sg_audio);
}

// Sing (the mic on the lyrics, SGRSingButton.m): never available, as on a phone that cannot run it.
#import "Shared/Sing/Sing.h"
NSString *const SGSingChangedNotification = @"harness.singChanged";
SGSingState SGSingCurrentState(void) { return SGSingStateUnavailable; }
NSString *SGSingStatusText(void) { return @"Unavailable"; }
NSString *SGSingStatusDetail(void) { return nil; }
NSString *SGSingMissing(void) { return @"the harness"; }
BOOL SGSingOn(void) { return NO; }
void SGSetSingOn(BOOL on) {}
float SGSingLevel(void) { return 0; }
void SGSetSingLevel(float level) {}
NSString *SGSingLevelText(double level) { return @""; }
double SGSingModelProgress(void) { return 0; }
BOOL SGSingModelWaitingForNetwork(void) { return NO; }
NSString *SGSingModelError(void) { return nil; }
NSString *SGSingModelSizeText(void) { return @""; }
void SGSingDownloadModel(void) {}
void SGSingCancelModelDownload(void) {}
NSNotificationName const SGSingButtonDidChangeNotification = @"harness.singButtonDidChange";

// MotionSources.m: the default order, Canvas then Apple Music, over the catalog the harness builds. No
// Canvas service: a track whose metadata names no Canvas goes to Apple Music.
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
NSArray<NSString *> *SGMotionSourceOrder(void) { return @[@"canvas", @"applemusic"]; }
NSURL *SGMotionCanvasIn(NSDictionary *metadata) {
    // PlayerField.x moves the keys under SGMotionHiddenCanvas, as on the phone.
    id type = metadata[@"canvas.type"] ?: metadata[SGMotionHiddenCanvas @"canvas.type"];
    id address = metadata[@"canvas.url"] ?: metadata[SGMotionHiddenCanvas @"canvas.url"];
    return [type hasPrefix:@"VIDEO"] && [address isKindOfClass:NSString.class] ? [NSURL URLWithString:address] : nil;
}
void SGMotionClipFor(NSString *uri, NSURL *canvas, NSString *artist, NSString *album, SGMotionShape shape, CGFloat pixels, BOOL ahead,
                     void (^done)(NSURL *file, NSString *source)) {
    void (^apple)(void) = ^{ SGMotionAlbumCover(nil, artist, album, shape, pixels, ahead, ^(NSURL *file) { done(file, file ? @"applemusic" : nil); }); };
    if (!canvas) { apple(); return; }
    SGMotionFile(canvas, ahead, ^(NSURL *file) { if (file) done(file, @"canvas"); else apple(); });
}
// SGMotionFollower.m asks the service again at Spotify's first request, which never comes here.
void SGSpclientHeaders(void (^use)(NSDictionary<NSString *, NSString *> *headers)) {}
void SGMotionServiceCanvas(NSString *uri, void (^done)(NSURL *canvas)) { done(nil); }
// The Artwork sources row as a link to nowhere, so the Player page's rows under the card can be counted.
#import "Settings/SGModPage.h"
SGModRow *SGMotionSourcesRow(void) { return SGPageRow(@"Artwork sources", ^UIViewController *{ return nil; }); }
BOOL SGMotionAppleMusicOn(void) { return YES; }

// TabBar.x: the Mini player section's Apple Music style switch lays the tab bar out again; there is none here.
void SGRSetTabBarMinimized(BOOL minimized, BOOL animated) {}
void SGRRefreshTabBar(void) {}

// The ⋯'s system menu (PlayerMenu.m, ContextMenu.x), which this harness does not build; PlayerHeader.x hands it
// the ⋯, and with no button of the mod's over it the ⋯'s own touches press its circle.
void SGRPlayerMenuWatch(UIView *button) {}
void SGRPlayerLandscapeMenuWatch(UIView *button, void (^turnBack)(void)) {}
// The hold on the lyrics button (PlayerMenu.m), which PlayerFooter.x hands the button: no menu here either.
void SGRPlayerLyricsMenuWatch(UIView *button) {}
UIControl *SGRSystemMenuFront(UIView *button) { return nil; }
BOOL SGRSystemMenuHolds(UIViewController *sheet) { return NO; }
BOOL SGRSystemMenuShowsSheet(void) { return NO; }

// Cydia Substrate's hook (substrate.h here), as the runtime does it: the class gets its own copy of an inherited
// method, so its superclass is left alone.
void MSHookMessageEx(Class _class, SEL message, IMP hook, IMP *old) {
    Method method = class_getInstanceMethod(_class, message);
    if (!method) return;
    if (old) *old = method_getImplementation(method);
    if (!class_addMethod(_class, message, hook, method_getTypeEncoding(method))) method_setImplementation(method, hook);
}

#pragma mark - reached from the sources build.sh lists, defined in ones it does not

#import "Settings/SGPage.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/SponsorBlock/SGSponsorBlockOverlay.h"
#import "Redesigned/Kit/SGRRepaint.h"
#import "Redesigned/Kit/SGRRestyle.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Redesigned/Player/Player.h"

void SGOpenModSettings(UIView *source) {}
NSURL *sgr_harnessOpened;   // the last one, for queue.m
BOOL SGOpenSpotifyURI(NSURL *uri) { NSLog(@"[harness] open %@", uri); sgr_harnessOpened = uri; return NO; }
// The harness's player is the whole screen from the start.
BOOL SGPlayerIsOpen(void) { return YES; }
void SGPlayerRememberSpeedPitchChanged(BOOL on) {}
// SingSettings.m's default where Sing runs: the mic is on the lyrics.
BOOL SGSingButtonShown(void) { return YES; }
BOOL SGKaraokeInAnotherLanguage(NSArray<SGKaraokeLine *> *lines, NSString *language) { return NO; }
NSString *SGLyricsErrorTitle(NSString *error) { return @"Translation Failed"; }
@implementation SGSponsorBlockOverlay
+ (void)attachToSlider:(UIView *)slider {}
+ (void)sliderLaidOut:(UIView *)slider {}
+ (void)refreshAll {}
@end

// SGREdgeEffect.x and SGRRepaint.x.
void SGRHideTopEdge(UIView *view) {
    if (@available(iOS 26.0, *)) {
        if ([view isKindOfClass:UIScrollView.class]) ((UIScrollView *)view).topEdgeEffect.hidden = YES;
    }
}
void SGRHoldClear(UIView *view) {}
void SGRSetSheetPaintRoot(UIView *root) {}

// The tab bar and now playing bar, which are not in this harness.
BOOL SGRLegacyTabBarOn(void) { return NO; }
void SGRSetTabBarScrollSquish(CGFloat progress, BOOL animated) {}
void SGRNowPlayingBarFollowTabBar(void) {}
void SGRRefreshNowPlayingBar(void) {}

// PlayerPhoto.m: no photo picked, and what the picker would run once one is.
UIImage *SGRPlayerPhoto(void) { return nil; }
BOOL SGRPlayerHasPhoto(void) { return NO; }
void (^sgr_harnessPhotoPicked)(void);
void SGRPlayerPickPhoto(void (^done)(void)) { sgr_harnessPhotoPicked = done; }
// PlayerMenu.m: no system menu over the header in the harness.
void SGRDJPlayerMenuWatch(UIView *button) {}
// Shared/LyricsPiP.
void SGLyricsPiPWatch(UIView *lyrics) { NSLog(@"harness: the Picture in Picture window is told of the lyrics in %@", lyrics.window.class); }
// SGRPlainCheck.x.
static BOOL starLook(void) { return NSProcessInfo.processInfo.environment[@"HARNESS_STAR"] != nil; }
BOOL SGRPlainCheckOn(void) { return starLook() || NSProcessInfo.processInfo.environment[@"HARNESS_PLAIN"] != nil; }
NSString *SGRSaveSymbol(BOOL saved) {
    if (starLook()) return saved ? @"star.fill" : @"star";
    return saved ? @"checkmark" : @"plus";
}
// ArtistBlock.m: the mock tracks have one artist each, which the landscape player reads from the track itself.
NSString *const SGArtistName = @"name";
NSArray<NSDictionary *> *SGArtistsOfTrack(id track) { return @[]; }
// ControlHaptics.x.
void SGScrubBegan(float position) {}
void SGScrubMoved(float position) {}
BOOL SGScrubPassedMark(float *at, float to) { return NO; }
void SGScrubSetMarks(NSArray<NSNumber *> *marks) {}
// AppLandscape.x: the harness' own window doesn't turn with the player.
BOOL SGRAppTurns(void) { return NO; }
BOOL SGRWideBothWays(CGSize size) { return MIN(size.width, size.height) > 500; }
void SGRAppPlaceUnderPlayer(void) {}

// Theme/PlayerSkin.x: the Standard player style, or in `styled` another, which the open lyrics take away.
BOOL sgr_harnessStyled;
BOOL SGRPlayerSkinShowing(void) { return sgr_harnessStyled && !SGRPlayerLyricsOpen(); }
void SGRPlayerSkinUpdate(void) {}
BOOL SGRPlayerSkinFits(void) { return YES; }
void SGRPlayerSkinFollowStyle(void) {}

// PlayerQuality.x: what `retro` has Spotify report.
NSString *sgr_harnessQuality;
NSString *SGRPlayerQualityNow(void) { return sgr_harnessQuality; }

UIFont *SGRLookFont(UIFont *font) { return font; }

// NowPlayingBar.x: what the mini player's rows say until they are set, as on an iPhone.
BOOL SGRBarSlim(UIWindow *window) { return YES; }
BOOL SGRBarCompactByDefault(UIWindow *window) { return YES; }

#pragma mark - Shared/VitrineDJ/VitrineDJ.x

// HARNESS_DJ: the DJ plays, in its own header unit. HARNESS_REASON is why the set was picked, unset for one of which nothing is known.
static NSUInteger sg_djMenus;
BOOL SGVitrineDJOn(void) { return NSProcessInfo.processInfo.environment[@"HARNESS_DJ"] != nil; }
BOOL SGVitrineDJPlays(void) { return SGVitrineDJOn(); }
// The song is one that the DJ chose, but for HARNESS_ASKED=1 and until the harness says otherwise.
static BOOL sg_djAsked;
static NSUInteger sg_djRefused;
BOOL SGVitrineDJCanRefuse(void) { return SGVitrineDJOn() && !sg_djAsked && !NSProcessInfo.processInfo.environment[@"HARNESS_ASKED"]; }
void SGVitrineDJRefuse(void) { sg_djRefused++; }
NSUInteger SGRHarnessDJRefused(void) { return sg_djRefused; }
void SGRHarnessDJAsked(BOOL asked) { sg_djAsked = asked; }
NSString *SGVitrineDJReason(void) { return NSProcessInfo.processInfo.environment[@"HARNESS_REASON"]; }
NSArray<UIMenuElement *> *SGVitrineDJMenu(void) {
    sg_djMenus++;
    UIAction *(^row)(NSString *, NSString *) = ^(NSString *title, NSString *symbol) { return [UIAction actionWithTitle:title image:[UIImage systemImageNamed:symbol] identifier:nil handler:^(UIAction *chosen) {}]; };
    return @[[UIMenu menuWithTitle:SGVitrineDJReason() ?: @"" image:nil identifier:nil options:UIMenuOptionsDisplayInline
                          children:@[row(@"More like this", @"hand.thumbsup"), row(@"Less like this", @"hand.thumbsdown"), row(@"Previous set", @"arrow.uturn.backward")]]];
}
NSUInteger SGRHarnessDJMenus(void) { return sg_djMenus; }   // how many times it was asked for

#pragma mark - Shared/Player/SGAccount.x

NSString *SGAccount(void) { return @"account"; }

// TabBarUIKit.x, Apple's tab bar as an option: off here.
BOOL SGRSystemTabBarAvailable(void) { return NO; }
void SGRUIKitTabBarMinimizeChanged(void) {}
BOOL SGRUIKitTabBarOn(void) { return NO; }
