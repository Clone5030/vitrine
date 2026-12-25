// The Lyrics page's parts; App/Pages.m assembles the page.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Lyrics.h"
#import "Shared/AudioEffects/AudioEffectsPresets.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "Shared/LockScreenLyrics/LockScreenLyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"

SGModSection *SGLyricsSourcesSection(BOOL namingSource) {
    SGModRow *sources = SGFormerly(SGPageRow(@"Lyrics sources", ^UIViewController *{ return SGLyricsSourcesPage(); }), @"Sources");
    NSMutableArray<NSString *> *providerNames = [NSMutableArray array];
    for (SGLyricsProvider *provider in SGLyricsAllProviders()) if (provider.name.length) [providerNames addObject:provider.name];
    sources.searchAliases = [providerNames arrayByAddingObjectsFromArray:sources.searchAliases];
    sources.value = ^NSString *{
        // The first one asked and how many follow it, short enough to sit beside the title.
        NSArray<NSString *> *order = SGLyricsOrder();
        if (!order.count) return @"Off";
        NSString *first = SGLyricsProviderFor(order.firstObject).name;
        return order.count == 1 ? first : [NSString stringWithFormat:@"%@ +%lu", first, (unsigned long)order.count - 1];
    };
    SGModRow *imported = SGPageRow(@"Imported lyrics", ^UIViewController *{ return SGImportedLRCPage(); });
    imported.value = ^NSString *{
        NSUInteger count = SGImportedLRCFiles().count;
        return count ? @(count).stringValue : @"None";
    };
    SGModRow *words = SGAppliesAtOnce(SGOptionRow(@"Prefer word-by-word timing", @"Tries every source for it before settling for whole lines", SGKeyLyricsPreferWordTiming));
    words.changed = ^(BOOL on) { SGLyricsWordTimingChanged(); };
    SGModRow *joined = SGAppliesAtOnce(SGOptionRow(@"Musixmatch's words on NetEase's timing", @"Corrects misheard words in NetEase's lyrics", SGKeyLyricsJoinPair));
    joined.info = @"Where one of these two sources would be used, both are asked, and NetEase's lyrics show with Musixmatch's words "
                  @"where a word differs. It only helps with songs NetEase has word timing for; others stay as they are. Both have "
                  @"to be on in Lyrics sources, and sources above them still come first. Starred-out "
                  @"words are left to Fill in censored words.";
    joined.changed = ^(BOOL on) { SGLyricsWordTimingChanged(); };
    SGModRow *starred = SGAppliesAtOnce(SGSwitchRow(@"Fill in censored words", @"Takes starred-out words from another source", SGKeyLyricsFillWords));
    starred.changed = ^(BOOL on) { SGLyricsFillWordsChanged(); };
    NSMutableArray<SGModRow *> *rows = [NSMutableArray arrayWithObjects:sources, words, joined, starred, imported,
        SGNeedsRestart(SGSwitchRow(@"Lyrics for every track", @"Even where Spotify has none", SGKeyLyricsAllTracks)),
        SGSavedLyricsRow(), nil];
    // Spicy Lyrics' terms ask for its credit wherever its lines show (Shared/LyricsSources/SpicyLyrics.m), so the switch
    // says so, or its credit under the lyrics reads as the switch not working (issue #20).
    if (namingSource) [rows addObject:SGNeedsRestart(SGOptionRow(@"Show source", @"Spicy Lyrics is always credited after the last line: its terms ask for it", SGKeyLyricsCredit))];
    if (SGEeveeLyricsOn()) {
        [rows addObject:SGNeedsRestart(SGOptionRow(@"Use these sources anyway", @"Only if EeveeSpotify's lyrics are really off", SGKeyLyricsBesideEevee))];
        return SGNotedSection(@"Sources", rows, @"EeveeSpotify's lyrics are on, so it answers Spotify's lyrics and these sources stay "
                                                @"off: both answering froze Spotify after launch. Turn its lyrics off in its own "
                                                @"settings to use these.");
    }
    return SGSection(@"Sources", rows);
}

SGModRow *SGLockScreenLyricsRow(void) {
    return SGNeedsRestart(SGOptionRow(@"Lock screen lyrics", @"Current line in place of the artist", SGKeyLockScreenLyrics));
}

SGModRow *SGLockScreenArtistInTitleRow(void) {
    SGModRow *row = SGOptionRow(@"Artist in the title", @"While a line is sung, the title reads Song · Artist and the row under it holds the line", SGKeyLockScreenArtistInTitle);
    row.waitsOn = SGKeyLockScreenLyrics;
    return SGNeedsRestart(row);
}

SGModRow *SGLockScreenTranslationRow(void) {
    SGModRow *row = SGOptionRow(@"Lock screen translation", @"The line's translation in its place, when the lyrics have one", SGKeyLockScreenTranslation);
    row.waitsOn = SGKeyLockScreenLyrics;
    return SGNeedsRestart(row);
}

SGModRow *SGLyricsTranslationLanguageRow(void) {
    SGModRow *row = SGPickRow(@"Translation language", nil, SGKeyLyricsTranslationLanguage, SGLyricsTranslationLanguageNames(), 0);
    row.info = @"A language brings Musixmatch's community translations to lyrics that have none, "
               @"which sends Musixmatch each song's ID. Any shows the translation the lyrics come with when it is in one of the iPhone's languages. "
               @"It is also the language the lyrics' translate menu translates into, offered only for songs in another one; "
               @"with Any, the iPhone's own language.";
    __block NSInteger before = 0;
    row.willChange = ^{ before = SGInt(SGKeyLyricsTranslationLanguage, 0); };
    row.chosen = ^(NSInteger index) { if (index != before) SGLyricsTranslationLanguageChanged(); };
    return row;
}

// Only the redesign's lyrics view draws these, and every one there is redrawn as the switch flips.
static SGModRow *redrawsLyrics(SGModRow *row) {
    row.changed = ^(BOOL on) {
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsDisplayDidChangeNotification object:nil];
    };
    return row;
}

SGModRow *SGLyricsRomanisedRow(void) {
    return redrawsLyrics(SGOptionRow(@"Romanized lyrics", @"Lines in other alphabets, again in Latin letters", SGKeyLyricsRomanised));
}

SGModRow *SGLyricsRomanisedReplaceRow(void) {
    SGModRow *row = SGOptionRow(@"In place of original", @"Show the Latin letters instead of the original script", SGKeyLyricsRomanisedReplace);
    row.waitsOn = SGKeyLyricsRomanised;
    return redrawsLyrics(row);
}

SGModRow *SGLyricsFuriganaRow(void) {
    return redrawsLyrics(SGOptionRow(@"Furigana", @"Small hiragana over the kanji in Japanese lyrics", SGKeyLyricsFurigana));
}

SGModRow *SGLyricsRhymesRow(void) {
    return redrawsLyrics(SGOptionRow(@"Highlight rhymes", @"Rhyming words in English lyrics share a color", SGKeyLyricsRhymes));
}

// Only the redesign's lyrics view sweeps words.
SGModRow *SGLyricsWordTimingRow(void) {
    return SGNeedsRestart(SGOptionRow(@"Simulate word timing", @"Estimates each word when a song only has line timing", SGKeyLyricsSimulateWords));
}

// Read wherever lines are timed, so it applies as the thumb moves.
static SGModRow *delayRow(NSString *title, NSInteger (^get)(void), void (^set)(NSInteger ms)) {
    return SGSliderRow(title, nil, 0, 1000, 25, ^double { return get(); }, ^(double value) { set(lround(value)); },
                       ^NSString *(double value) { return [NSString stringWithFormat:@"%ld ms", lround(value)]; });
}

NSArray<SGModRow *> *SGLyricsDelayRows(void) {
    SGModRow *general = delayRow(@"General delay", ^NSInteger { return SGInt(SGKeyLyricsDelay, 0); }, ^(NSInteger ms) {
        SGSetInt(SGKeyLyricsDelay, ms);
        SGLyricsDelayMoved();
    });
    // The page asks for the values and the rows that show each second, so they follow a change of output.
    BOOL (^known)(void) = ^BOOL { return SGAutoEqOutputUID() != nil; };
    SGModRow *output = SGStatRow(@"Playing on", ^NSString *{ return SGAutoEqOutputName(); });
    output.visible = known;
    NSArray<NSString *> *choices = @[@"General", @"Custom"];
    SGModRow *which = SGMenuRow(@"Delay for this output", choices, ^NSString *{ return choices[SGLyricsOutputDelayMs() >= 0]; }, ^(NSInteger index) {
        if (index == (SGLyricsOutputDelayMs() >= 0)) return;
        SGLyricsSetOutputDelayMs(index ? SGLyricsDelayMs() : -1);
    });
    which.visible = known;
    SGModRow *own = delayRow(@"Custom delay", ^NSInteger { return SGLyricsDelayMs(); }, ^(NSInteger ms) { SGLyricsSetOutputDelayMs(ms); });
    own.visible = ^BOOL { return SGLyricsOutputDelayMs() >= 0; };
    return @[general, output, which, own];
}
