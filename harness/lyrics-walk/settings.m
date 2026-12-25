// Checks the Lyrics page's row for Musixmatch's words on NetEase's timing (Shared/Lyrics/LyricsSettings.m), which both looks
// show: where it stands, what it says, its key and that a flip asks again. The rows are plain ones made here.
#import <UIKit/UIKit.h>
#import "Settings/SGModPage.h"
#import "Shared/AudioEffects/AudioEffectsPresets.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

@implementation SGModRow
@end
@implementation SGModSection
@end
@implementation SGLyricsProvider
@end

static NSMutableSet<NSString *> *sg_offAtFirst, *sg_atOnce;
static NSUInteger sg_askedAgain;

static SGModRow *row(NSString *title, NSString *subtitle, NSString *key) {
    SGModRow *row = [SGModRow new];
    row.title = title;
    row.subtitle = subtitle;
    row.key = key;
    return row;
}
SGModRow *SGOptionRow(NSString *title, NSString *subtitle, NSString *key) {
    [sg_offAtFirst addObject:key];
    return row(title, subtitle, key);
}
SGModRow *SGSwitchRow(NSString *title, NSString *subtitle, NSString *key) { return row(title, subtitle, key); }
SGModRow *SGPageRow(NSString *title, UIViewController *(^page)(void)) { return row(title, nil, nil); }
SGModRow *SGStatRow(NSString *title, NSString *(^value)(void)) { return row(title, nil, nil); }
SGModRow *SGMenuRow(NSString *title, NSArray<NSString *> *choices, NSString *(^value)(void), void (^chosen)(NSInteger index)) { return row(title, nil, nil); }
SGModRow *SGPickRow(NSString *title, NSString *subtitle, NSString *key, NSArray<NSString *> *choices, NSInteger fallback) { return row(title, subtitle, key); }
SGModRow *SGSliderRow(NSString *title, NSString *subtitle, double minimum, double maximum, double step,
                      double (^get)(void), void (^set)(double value), NSString *(^format)(double value)) { return row(title, subtitle, nil); }
SGModRow *SGFormerly(SGModRow *row, NSString *name) { return row; }
SGModRow *SGNeedsRestart(SGModRow *row) { return row; }
SGModRow *SGAppliesAtOnce(SGModRow *row) {
    [sg_atOnce addObject:row.key];
    return row;
}
SGModRow *SGSavedLyricsRow(void) { return row(@"Saved lyrics", nil, nil); }
SGModSection *SGSection(NSString *title, NSArray<SGModRow *> *rows) {
    SGModSection *section = [SGModSection new];
    section.rows = rows;
    return section;
}
SGModSection *SGNotedSection(NSString *title, NSArray<SGModRow *> *rows, NSString *footer) { return SGSection(title, rows); }

NSNotificationName const SGLyricsDisplayDidChangeNotification = @"display";
NSInteger SGInt(NSString *key, NSInteger fallback) { return fallback; }
void SGSetInt(NSString *key, NSInteger value) {}
BOOL SGEeveeLyricsOn(void) { return NO; }
NSString *SGAutoEqOutputUID(void) { return nil; }
NSString *SGAutoEqOutputName(void) { return nil; }
NSArray<NSString *> *SGImportedLRCFiles(void) { return @[]; }
UIViewController *SGImportedLRCPage(void) { return nil; }
UIViewController *SGLyricsSourcesPage(void) { return nil; }
NSInteger SGLyricsOutputDelayMs(void) { return 0; }
void SGLyricsSetOutputDelayMs(NSInteger ms) {}
NSInteger SGLyricsDelayMs(void) { return 0; }
void SGLyricsDelayMoved(void) {}
NSArray<SGLyricsProvider *> *SGLyricsAllProviders(void) { return @[]; }
SGLyricsProvider *SGLyricsProviderFor(NSString *key) { return nil; }
NSArray<NSString *> *SGLyricsOrder(void) { return @[]; }
NSArray<NSString *> *SGLyricsTranslationLanguageNames(void) { return @[]; }
void SGLyricsTranslationLanguageChanged(void) {}
void SGLyricsFillWordsChanged(void) {}
void SGLyricsWordTimingChanged(void) { sg_askedAgain++; }

int main(void) {
    @autoreleasepool {
        for (NSNumber *namingSource in @[@NO, @YES]) {   // the redesign's page and the native look's
            sg_offAtFirst = [NSMutableSet set];
            sg_atOnce = [NSMutableSet set];
            NSArray<SGModRow *> *rows = SGLyricsSourcesSection(namingSource.boolValue).rows;
            NSUInteger at = [[rows valueForKey:@"title"] indexOfObject:@"Musixmatch's words on NetEase's timing"];
            CHECK(at != NSNotFound && at > 0 && [rows[at - 1].title isEqualToString:@"Prefer word-by-word timing"]);
            SGModRow *joined = rows[at];
            CHECK([joined.key isEqualToString:@"spotifyglass.lyricsMusixmatchOnNetEase"] && [sg_offAtFirst containsObject:joined.key] && [sg_atOnce containsObject:joined.key]);
            CHECK(joined.subtitle.length && [joined.info containsString:@"both are asked"] && [joined.info containsString:@"NetEase has word timing"] && [joined.info containsString:@"left to Fill in censored words"]);
            sg_askedAgain = 0;
            joined.changed(YES);
            CHECK(sg_askedAgain == 1);
        }
        printf("lyrics-walk settings: all checks passed\n");
    }
    return 0;
}
