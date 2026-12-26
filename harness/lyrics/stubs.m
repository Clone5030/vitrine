// What SGRKaraokeView.m links against, answering the way the phone would for one track playing on a
// clock of the harness's own: the lines are whatever main.m keeps, the position runs from the launch
// line's -at at -rate, and holds at -pauseAt for -holdFor seconds before it runs on.
#import <UIKit/UIKit.h>
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Core/SGPrefs.h"
#import "Shared/Sing/Sing.h"

UIColor *SGRAccentColor(void) { return nil; }
BOOL SGRAccentSwap(CGFloat *r, CGFloat *g, CGFloat *b) { return NO; }

// The lyrics harness links the real PlayerEvents.x, for its check of a close that is let go of; ../lyrics-page has no player.
#ifndef SG_REAL_PLAYER_EVENTS
NSString *const SGPlayerTransitionNotification = @"spotifyglass.playerTransition";
NSString *const SGPlayerTransitionEndedNotification = @"spotifyglass.playerTransitionEnded";
CFTimeInterval SGPlayerTransitionEnds(void) { return 0; }
BOOL SGPlayerIsOpen(void) { return YES; }
#endif
double SGPlayerSpeed(void) { return 1; }
NSNotificationName const SGRCoveringWindowDidChangeNotification = @"spotifyglass.coveringWindow";
BOOL SGRCoveredByWindow(UIView *view) { return NO; }
void SGRSetSheetPaintRoot(UIView *root) {}

void SGRPlayFeedback(NSInteger feedback) {}
void SGPlayFeedback(NSInteger feedback) {}
// -credit names the source (Show source is -spotifyglass.lyricsCredit 1); one naming Spicy Lyrics is
// required, so it shows either way, and links to two people, as SpicyLyrics.m's community syncs do.
NSString *SGLyricsCreditFor(NSString *trackID) { return [NSUserDefaults.standardUserDefaults stringForKey:@"credit"] ?: @"the harness"; }
NSNotificationName const SGLyricsSourceChosenNotification = @"spotifyglass.lyricsSourceChosen";
// LyricsSources.h's, declared here: that header's SPTPlayerTrack clashes with the track stub below.
@interface SGLyricsLink : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSURL *url;
@end
@implementation SGLyricsLink
@end
BOOL SGLyricsCreditRequired(NSString *credit) { return [credit hasPrefix:@"Spicy Lyrics"]; }
NSArray<SGLyricsLink *> *SGLyricsCreditLinks(NSString *text) {
    if (![text containsString:@"Spicy Lyrics"]) return nil;
    NSMutableArray<SGLyricsLink *> *links = [NSMutableArray array];
    for (NSString *who in @[@"Uploader", @"Maker"]) {
        SGLyricsLink *link = [SGLyricsLink new];
        link.title = [who stringByAppendingString:@": harness"];
        link.url = [NSURL URLWithString:@"https://example.org/"];
        [links addObject:link];
    }
    return links;
}
void SGLyricsOpenCreditLinks(NSArray<SGLyricsLink *> *links, UIView *from) { NSLog(@"harness: credit opens %lu links", (unsigned long)links.count); }
// -translateTo es: the language the Lyrics page would ask translations for.
NSString *SGLyricsTranslationLanguage(void) { return [NSUserDefaults.standardUserDefaults stringForKey:@"translateTo"]; }

// -gemini 1: a Gemini key is set, and Translate with Gemini answers each line with itself, marked.
BOOL SGAITranslatorReady(void) { return [NSUserDefaults.standardUserDefaults boolForKey:@"gemini"]; }
NSString *SGAITranslatorName(void) { return @"Gemini"; }
NSString *SGAITranslatorRecipient(void) { return @"Google"; }
@implementation SGTranslationSource
+ (instancetype)by:(NSString *)by model:(NSString *)model made:(NSDate *)made {
    SGTranslationSource *source = [self new];
    [source setValue:by forKey:@"by"];
    [source setValue:model forKey:@"model"];
    [source setValue:made forKey:@"made"];
    return source;
}
- (NSString *)name { return self.model ? [NSString stringWithFormat:@"%@ (%@)", self.by, self.model] : self.by ?: @"Unknown"; }
- (BOOL)deletable { return YES; }
@end
SGTranslationSource *SGAITranslatorSource(void) { return [SGTranslationSource by:@"gemini" model:@"harness" made:nil]; }
NSString *SGLyricsTranslationTarget(void) { return SGLyricsTranslationLanguage() ?: @"en"; }
// -foreign 0: the song is in the language translations are asked in, so no translation is offered.
BOOL SGKaraokeInAnotherLanguage(NSArray<SGKaraokeLine *> *lines, NSString *language) {
    return lines.count && language.length && SGFlag(@"foreign", YES);
}
// The harness's translators never fail, so the alert's title is never read.
NSString *SGLyricsErrorTitle(NSString *error) { return @"Translation Failed"; }
void SGLyricsTranslateWithAI(NSString *trackID, NSArray<SGKaraokeLine *> *lines, NSString *languageTag,
                             void (^done)(NSArray<NSString *> *translations, NSString *error)) {
    NSMutableArray<NSString *> *translations = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) [translations addObject:[@"Gemini: " stringByAppendingString:SGKaraokeLineText(line)]];
    // -geminiDelay S: as late as a whole song through the real API can be.
    double delay = [NSUserDefaults.standardUserDefaults doubleForKey:@"geminiDelay"];
    if (delay <= 0) {
        done(translations, nil);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ done(translations, nil); });
}

// -onDevice 1 / -intelligence 1: Translate on iPhone and Apple Intelligence are offered, each answering every
// line with itself, marked.
@interface SGOnDeviceTranslation (Harness)
+ (void)answer:(NSArray<NSString *> *)lines as:(NSString *)mark done:(void (^)(NSArray<NSString *> *, NSString *))done;
@end
@implementation SGOnDeviceTranslation
+ (BOOL)translationAvailable { return [NSUserDefaults.standardUserDefaults boolForKey:@"onDevice"]; }
+ (BOOL)appleIntelligenceAvailable:(NSString *)languageTag { return [NSUserDefaults.standardUserDefaults boolForKey:@"intelligence"]; }
+ (void)answer:(NSArray<NSString *> *)lines as:(NSString *)mark done:(void (^)(NSArray<NSString *> *, NSString *))done {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *line in lines) [out addObject:line.length ? [mark stringByAppendingString:line] : @""];
    dispatch_async(dispatch_get_main_queue(), ^{ done(out, nil); });
}
+ (void)openTranslateSettings { NSLog(@"harness: Translate settings open"); }
+ (void)translate:(NSArray<NSString *> *)lines to:(NSString *)languageTag from:(UIView *)view done:(void (^)(NSArray<NSString *> *, NSString *))done {
    [self answer:lines as:@"iPhone: " done:done];
}
// A batch at a time, as the model works: the first half shows a second before the rest.
+ (void)translateWithAppleIntelligence:(NSArray<NSString *> *)lines to:(NSString *)languageTag song:(NSString *)song progress:(void (^)(NSArray<NSString *> *))progress
                                  done:(void (^)(NSArray<NSString *> *, NSString *))done {
    NSMutableArray<NSString *> *half = [NSMutableArray array];
    [lines enumerateObjectsUsingBlock:^(NSString *line, NSUInteger i, BOOL *stop) {
        [half addObject:i < lines.count / 2 && line.length ? [@"Intelligence: " stringByAppendingString:line] : @""];
    }];
    dispatch_async(dispatch_get_main_queue(), ^{ progress(half); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self answer:lines as:@"Intelligence: " done:done]; });
}
@end
// Nothing is kept between runs of the harness.
SGTranslationSource *SGLyricsSyncSavedTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines) { return nil; }
NSNotificationName const SGLyricsTranslationsDidChangeNotification = @"spotifyglass.lyricsTranslationsDidChange";
SGTranslationSource *SGLyricsSaveTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines, SGTranslationSource *source, void (^saved)(BOOL written)) {
    if (saved) dispatch_async(dispatch_get_main_queue(), ^{ saved(YES); });
    return [SGTranslationSource by:source.by model:source.model made:[NSDate date]];
}
void SGLyricsDeleteSavedTranslation(NSString *track, NSString *language) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:nil];
}

// Line meanings: -title and -artist name the track Genius is searched for, and the setting's key
// (-spotifyglass.lyricsMeanings 3) turns them on.
@interface SGHarnessTrack : NSObject
@property (nonatomic, copy) NSString *trackTitle, *artistName;
@end
@implementation SGHarnessTrack
@end
id SGKaraokeTrackFor(NSString *trackID) {
    SGHarnessTrack *track = [SGHarnessTrack new];
    track.trackTitle = [NSUserDefaults.standardUserDefaults stringForKey:@"title"];
    track.artistName = [NSUserDefaults.standardUserDefaults stringForKey:@"artist"];
    return track;
}
// Share Lyrics asks the player for the song and its cover; here there is no cover.
id SGPlayerState(void) { return nil; }
NSString *SGURIString(id uri) { return nil; }
UIImage *SGRNowPlayingArtwork(NSString **trackURI, NSString **identity) { return nil; }
// lyrics-page links the real Settings/ framework, which has these.
#ifndef SG_HARNESS_SETTINGS
id SGPickRow(NSString *title, NSString *subtitle, NSString *key, NSArray *choices, NSInteger fallback) { return nil; }
UIViewController *SGTopController(void) {
    UIWindowScene *scene = (UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject;
    UIViewController *top = scene.windows.firstObject.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}
void SGPresentAfterMenu(UIViewController *controller) { [SGTopController() presentViewController:controller animated:YES completion:nil]; }
void SGShareFile(NSURL *file, UIActivityViewControllerCompletionWithItemsHandler done) { NSLog(@"harness: shares %@", file.path); }
void SGShowNotice(UIViewController *owner, NSString *title, NSString *message) { NSLog(@"harness: %@, %@", title, message); }
UITableViewCell *SGDequeueCell(UITableView *table, NSString *identifier) {
    return [table dequeueReusableCellWithIdentifier:identifier] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
}
void SGCheckCell(UITableViewCell *cell, BOOL checked, UIColor *color) {
    cell.accessoryType = checked ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
}
#endif

static NSArray<SGKaraokeLine *> *sg_lines;
static double sg_from = -1, sg_rate = 1, sg_pauseAt = -1, sg_holdFor = 0;
static CFTimeInterval sg_since, sg_heldAt;

void SGHarnessStartClock(double at, double rate, double pauseAt, double holdFor) {
    sg_from = at;
    sg_rate = rate;
    sg_pauseAt = pauseAt;
    sg_holdFor = holdFor;
    sg_since = CACurrentMediaTime();
    sg_heldAt = 0;
}

NSString *SGKaraokePlayingTrack(void) { return @"harness"; }
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *trackID) { return sg_lines; }
void SGKaraokeKeepLines(NSString *trackID, NSArray<SGKaraokeLine *> *lines) { sg_lines = lines; }

void SGAddPlayerStateObserver(id observer) {}
NSInteger SGKaraokeDelayMs(void) { return [NSUserDefaults.standardUserDefaults integerForKey:SGKeyLyricsDelay]; }

NSInteger SGKaraokePositionMs(void) {
    if (sg_from < 0) return -1;
    CFTimeInterval now = CACurrentMediaTime();
    double at = sg_from + (now - sg_since) * 1000 * sg_rate;
    if (sg_pauseAt >= 0 && at >= sg_pauseAt) {
        // Held where it was asked to stop, then on from there as if never stopped.
        if (!sg_heldAt) sg_heldAt = now;
        if (sg_holdFor <= 0 || now - sg_heldAt < sg_holdFor) return (NSInteger)sg_pauseAt;
        SGHarnessStartClock(sg_pauseAt, sg_rate, -1, 0);
        return (NSInteger)sg_pauseAt;
    }
    return (NSInteger)at;
}

// -seekLag S: the player reports a seek S seconds after it is asked for, as Spotify's takes a few frames.
void SGKaraokeSeek(NSInteger ms) {
    double lag = [NSUserDefaults.standardUserDefaults doubleForKey:@"seekLag"];
    if (lag <= 0) {
        SGHarnessStartClock(ms, sg_rate, -1, 0);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(lag * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGHarnessStartClock(ms, sg_rate, -1, 0);
    });
}
// "“Title” by Artist" the translators are told.
NSString *SGLyricsSongName(NSString *trackID) { return @"“Sample” by Harness"; }
// Karaoke's settings tell the lyrics to show or hide the mic: -spotifyglass.sing.button 0 hides it.
NSNotificationName const SGSingButtonDidChangeNotification = @"SGSingButtonDidChangeNotification";
BOOL SGSingButtonShown(void) { return SGFlag(SGKeySingButton, YES); }
void SGOpenModSettings(UIView *source) { NSLog(@"harness: Mod Settings opens"); }

// SGRGlass.m's sheet and field upkeep; the harness has no Spotify views to repaint.
__weak UIView *sgr_sheetChromeRoot = nil;
void SGRWatchSheetPaint(UIView *root) {}
void SGRHoldClear(UIView *view) {}
BOOL SGRSetTemporaryAlphaGuard(UIView *view, BOOL (^guard)(void)) { return NO; }
BOOL SGRWatchLayout(UIView *view, void (^laidOut)(UIView *view)) { return NO; }
// Shared/LyricsPiP.
void SGLyricsPiPWatch(UIView *lyrics) { NSLog(@"harness: the Picture in Picture window is told of the lyrics in %@", lyrics.window.class); }

__attribute__((weak)) void SGAskToErase(NSString *title, NSString *message, NSString *button, void (^then)(void)) { then(); }   // the page's confirmation, where SGPageStyle.m is not compiled
