// The words the winning source stars out, filled in from the other sources (LyricsWordMatch.m) once the lyrics show.
//
// The lyrics do not wait for them: the walk's answer goes out as it is, and only when it has a starred word are the
// other sources asked, one after another in the user's order until every word is filled, those the walk or the
// player's ⋯ already asked not again. The source of the lines is asked too when it holds several copies of a song
// (LRCLIB), for one with the words. The one thing that waits, and not for long, is the text of Spotify's own page,
// which Spotify reads once (SGLyricsWaitForWords). The result keeps the lines as the source gave them beside the
// filled ones, so the switch goes both ways at once, and both go into the saved lyrics with the date the sources may
// be asked about the stars again. The credit stays: the timing is still the first source's.
//
// A track that is not explicit has its stars filled from Spotify's own words alone, once those are known: another source could have
// the explicit version's.
//
// Main queue only, but for the matching.
#import "Core/SGCore.h"
#import "LyricsSources.h"
#import "Shared/Lyrics/Lyrics.h"

// Words no source had are asked for again this long after: a source may have added the song since. Sooner when a
// request was lost on the way or a source could not be asked for want of the track's name.
static const NSTimeInterval kAskAgain = 30 * 24 * 3600, kAskAgainUnsure = 24 * 3600;

// One track's words being looked for.
@interface SGWordFill : NSObject
@property (nonatomic, copy) NSString *trackID;
@property (nonatomic, strong) SGLyricsResult *result;
@property (nonatomic, strong) SGLyricsQuery *query;
// What the sources asked already said, by key, NSNull for nothing.
@property (nonatomic, copy) NSDictionary<NSString *, id> *answers;
@property (nonatomic, strong) NSMutableArray<NSString *> *order;   // the sources not looked at yet
@property (nonatomic, copy) NSString *own;   // the key of the source of the lines, asked for its other copies
@property (nonatomic) BOOL unsure;
@property (nonatomic) BOOL clean;   // from Spotify's words alone (SGLyricsSpotifyCleanWords)
@property (nonatomic, strong) NSMutableArray<void (^)(void)> *waiting;
@end

@implementation SGWordFill
@end

static NSMutableDictionary<NSString *, SGWordFill *> *sg_fills;

static NSUInteger starred(NSArray<SGKaraokeLine *> *lines, NSArray<NSString *> *texts) {
    NSMutableArray<NSString *> *all = [NSMutableArray arrayWithArray:texts ?: @[]];
    for (SGKaraokeLine *line in lines) {
        [all addObject:SGKaraokeLineText(line)];
        if (line.backing) [all addObject:SGKaraokeLineText(line.backing)];
    }
    return SGLyricsMaskedWords(all);
}

static void end(SGWordFill *fill) {
    if (sg_fills[fill.trackID] == fill) [sg_fills removeObjectForKey:fill.trackID];
    NSArray *waiting = [fill.waiting copy];
    [fill.waiting removeAllObjects];
    for (void (^done)(void) in waiting) done();
}

// Every source has been looked at, or every word is filled.
static void finish(SGWordFill *fill) {
    fill.result.starsAskAgain = [NSDate dateWithTimeIntervalSinceNow:fill.unsure ? kAskAgainUnsure : kAskAgain];
    SGLog(@"lyrics: %@ has %lu starred words left%@", fill.trackID, (unsigned long)starred(fill.result.karaokeLines, fill.result.texts),
          fill.unsure ? @", not every source could say" : @"");
    SGLyricsCacheSaveWords(fill.trackID, fill.result);
    end(fill);
}

// Whether the words are still wanted: the switch is on, and the track's answer has not become another (a pick, Fetch
// Lyrics Again), nor have its words changed meanwhile (SGLyricsTakeClean).
static BOOL wanted(SGWordFill *fill) {
    return SGEnabled(SGKeyLyricsFillWords) && SGLyricsKeptAnswer(fill.trackID) == fill.result && sg_fills[fill.trackID] == fill;
}

static void next(SGWordFill *fill);

static void take(SGWordFill *fill, id answer) {
    SGLyricsResult *other = [answer isKindOfClass:SGLyricsResult.class] ? answer : nil;
    NSArray<SGKaraokeLine *> *from = other.karaokeLines;
    if (!from.count) from = other.synced ? SGKaraokeEstimatedLines(other.starts, other.texts) : SGKaraokeStaticLines(other.texts);
    if (!from.count) {
        next(fill);
        return;
    }
    SGLyricsResult *result = fill.result;
    NSArray<SGKaraokeLine *> *lines = result.karaokeLines;
    NSArray<NSString *> *texts = result.texts;
    NSArray<NSNumber *> *starts = result.starts;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray<SGKaraokeLine *> *fullLines = SGLyricsFilledLines(lines, from) ?: lines;
        // The page's text takes the lines' own words first, so the two agree, and the rest from the source: it can be
        // another source's text than the lines, with stars of its own.
        NSArray<NSString *> *fullTexts = SGLyricsFilledTexts(texts, starts, fullLines) ?: texts;
        fullTexts = SGLyricsFilledTexts(fullTexts, starts, from) ?: fullTexts;
        NSUInteger left = starred(fullLines, fullTexts);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!wanted(fill)) {
                end(fill);
                return;
            }
            // Their lost spaces were put back meanwhile.
            if (result.karaokeLines != lines) {
                take(fill, answer);
                return;
            }
            if (fullLines != lines || fullTexts != texts) {
                if (!result.givenLines && !result.givenTexts) {
                    result.givenLines = lines;
                    result.givenTexts = texts;
                }
                result.karaokeLines = result.fullLines = fullLines;
                result.texts = result.fullTexts = fullTexts;
                if (fullLines != lines) SGKaraokeTakeWords(fill.trackID, lines, fullLines);
            }
            if (left) next(fill);
            else finish(fill);
        });
    });
}

static void next(SGWordFill *fill) {
    if (!wanted(fill)) {
        end(fill);
        return;
    }
    NSString *key = fill.order.firstObject;
    if (!key) {
        finish(fill);
        return;
    }
    [fill.order removeObjectAtIndex:0];
    BOOL own = [key isEqualToString:fill.own];   // what it said is the lines themselves
    id known = own ? nil : fill.answers[key] ?: SGLyricsOffersSoFar(fill.trackID, NULL)[key];
    if (known) {
        take(fill, known);
        return;
    }
    SGLyricsProvider *provider = SGLyricsProviderFor(key);
    if (provider.needsName && !(fill.query.title.length && fill.query.artist.length)) {
        fill.unsure = YES;
        next(fill);
        return;
    }
    SGLog(@"lyrics: asking %@ for the starred words of %@", key, fill.trackID);
    NSUInteger failures = SGLyricsFailures(key);
    (own ? provider.askCopies : provider.ask)(fill.query, ^(SGLyricsResult *fresh) {
        if (!fresh.karaokeLines.count && !fresh.texts.count && SGLyricsFailures(key) != failures) fill.unsure = YES;
        take(fill, fresh);
    });
}

void SGLyricsFillWords(NSString *trackID, SGLyricsResult *result, SGLyricsQuery *query, NSDictionary<NSString *, id> *answers) {
    if (!result || result.own) return;
    // An answer kept by its source or by the player's ⋯ can have its words as the switch was before.
    SGLyricsUseWords(trackID, result);
    if (result.starsAskAgain.timeIntervalSinceNow > 0 || sg_fills[trackID].result == result) return;
    if (!starred(result.karaokeLines, result.texts)) return;
    SGWordFill *fill = [SGWordFill new];
    fill.trackID = trackID;
    fill.result = result;
    fill.query = query;
    fill.answers = answers;
    fill.waiting = [NSMutableArray array];
    fill.order = [SGLyricsOrder() mutableCopy];
    // The source of the lines has the same stars again, but for another copy of the song.
    for (SGLyricsProvider *provider in SGLyricsAllProviders()) {
        // Of two joined, the one that timed the lines, named last (join() in LyricsSources.m): its starred words are still in them.
        if (![provider.name isEqualToString:result.provider] && ![result.provider hasSuffix:[@" + " stringByAppendingString:provider.name]]) continue;
        if (provider.askCopies) fill.own = provider.key;
        else [fill.order removeObject:provider.key];
    }
    if (!sg_fills) sg_fills = [NSMutableDictionary dictionary];
    sg_fills[trackID] = fill;
    SGLyricsResult *spotify = SGLyricsSpotifyCleanWords(trackID);
    if (!spotify) {
        next(fill);
        return;
    }
    [fill.order removeAllObjects];
    fill.clean = YES;
    take(fill, spotify);
}

BOOL SGLyricsTakeClean(NSString *trackID, SGLyricsResult *result) {
    SGLyricsResult *clean = result.clean;
    NSArray<SGKaraokeLine *> *given = result.givenLines ?: result.karaokeLines, *shown = result.karaokeLines;
    NSArray<NSString *> *texts = result.givenTexts ?: result.texts;
    SGWordFill *fill = sg_fills[trackID];
    BOOL filling = fill.result == result && !fill.clean;   // from the other sources, which can have the strong word
    BOOL refill = !clean && (filling || result.fullLines || result.fullTexts) && SGLyricsSpotifyCleanWords(trackID)
        && (filling || SGLyricsStrongWords(SGLyricsTextsOf(result.fullLines)) > SGLyricsStrongWords(SGLyricsTextsOf(given))
            || SGLyricsStrongWords(result.fullTexts) > SGLyricsStrongWords(texts));
    if (!clean && !refill) return NO;
    result.karaokeLines = clean ? clean.karaokeLines : given;
    result.texts = clean ? clean.texts : texts;
    if (clean) {
        result.starts = clean.starts;
        result.wordSets = clean.wordSets;
    }
    result.clean = nil;
    result.givenLines = result.fullLines = nil;
    result.givenTexts = result.fullTexts = nil;
    result.starsAskAgain = nil;
    SGLyricsCacheSaveClean(trackID, given, result);
    if (result.karaokeLines != shown) SGKaraokeTakeWords(trackID, shown, result.karaokeLines);
    if (fill.result == result) end(fill);
    return YES;
}

void SGLyricsFetchFilled(NSString *trackID, void (^done)(SGLyricsResult *result)) {
    SGLyricsFetch(trackID, ^(SGLyricsResult *result) {
        SGWordFill *fill = sg_fills[trackID];
        if (result && fill.result == result) [fill.waiting addObject:^{ done(result); }];
        else done(result);
    });
}

void SGLyricsWaitForWords(NSString *trackID, SGLyricsResult *result, NSTimeInterval most, void (^done)(void)) {
    SGWordFill *fill = sg_fills[trackID];
    if (!result || fill.result != result || !SGLyricsMaskedWords(result.texts)) {
        done();
        return;
    }
    __block BOOL over = NO;
    void (^once)(void) = ^{
        if (over) return;
        over = YES;
        done();
    };
    [fill.waiting addObject:once];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(most * NSEC_PER_SEC)), dispatch_get_main_queue(), once);
}

void SGLyricsUseWords(NSString *trackID, SGLyricsResult *result) {
    if (!result.fullLines && !result.fullTexts) return;
    BOOL on = SGEnabled(SGKeyLyricsFillWords);
    result.karaokeLines = on ? result.fullLines : result.givenLines;
    result.texts = on ? result.fullTexts : result.givenTexts;
    SGKaraokeTakeWords(trackID, on ? result.givenLines : result.fullLines, result.karaokeLines);
}

void SGLyricsFillWordsChanged(void) {
    SGLyricsEachKept(^(NSString *trackID, SGLyricsResult *result) { SGLyricsUseWords(trackID, result); });
    // The playing song now; the others as they are next asked for.
    NSString *playing = SGKaraokePlayingTrack();
    id kept = playing ? SGLyricsKeptAnswer(playing) : nil;
    if ([kept isKindOfClass:SGLyricsResult.class]) SGLyricsFillWords(playing, kept, SGLyricsQueryFor(playing), nil);
}
