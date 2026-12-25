// LRCLIB, the floor of the order. It is an open library with no key and no catalog to license, so
// it holds what the rest cannot: the tracks Apple's word by word program never reached, and the
// ones Musixmatch may show nobody. It mostly times lines and not words, which is the whole point of
// putting it last — the estimate inside a line is still a sweep, where Spotify's own lyrics only
// scroll. A record someone has timed by the word carries a Lyricsfile too (Lyricsfile.m), read first.
//
// Its /api/get wants the length to agree almost exactly and answers 404 otherwise, so a miss falls
// back to /api/search, which answers with whole recordings to pick the closest of. LRCLIB asks that
// clients say who they are, and the mod does.
#import "Core/SGCore.h"
#import "LyricsSources.h"

static NSString *const kGet = @"https://lrclib.net/api/get";
static NSString *const kSearch = @"https://lrclib.net/api/search";
// Line timing is only worth taking from a recording of about the same length as the one playing.
static const NSInteger kLengthSlack = 4;
static const NSTimeInterval kLookupHeadStart = 2;

static NSDictionary<NSString *, NSString *> *headers(void) {
    return @{@"User-Agent": @"Vitrine " @SG_VERSION};
}

// [00:34.30] Look — the timestamp in minutes, seconds and hundredths, or thousandths where a line
// carries three digits. A line may be stamped more than once when it is sung more than once, and
// the tags LRC opens with ([ar:…], [length:…]) are not timestamps, so they fall out on their own.
static NSArray<SGKaraokeLine *> *linesFromLRC(NSString *lrc) {
    static NSRegularExpression *stamp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        stamp = [NSRegularExpression regularExpressionWithPattern:@"\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]" options:0 error:nil];
    });
    NSMutableArray<NSDictionary *> *stamped = [NSMutableArray array];
    for (NSString *row in [lrc componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSArray<NSTextCheckingResult *> *found = [stamp matchesInString:row options:0 range:NSMakeRange(0, row.length)];
        // Only the stamps a line opens with are its own; one further in is part of the words.
        NSUInteger end = 0;
        NSMutableArray<NSNumber *> *at = [NSMutableArray array];
        for (NSTextCheckingResult *match in found) {
            if (match.range.location != end) break;
            end = NSMaxRange(match.range);
            NSInteger minutes = [row substringWithRange:[match rangeAtIndex:1]].integerValue;
            NSInteger seconds = [row substringWithRange:[match rangeAtIndex:2]].integerValue;
            NSInteger fraction = 0;
            NSRange part = [match rangeAtIndex:3];
            if (part.location != NSNotFound) {
                NSString *digits = [row substringWithRange:part];
                fraction = digits.integerValue * (digits.length == 1 ? 100 : digits.length == 2 ? 10 : 1);
            }
            [at addObject:@((minutes * 60 + seconds) * 1000 + fraction)];
        }
        if (!at.count) continue;
        NSString *text = [[row substringFromIndex:end] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        for (NSNumber *ms in at) [stamped addObject:@{@"ms": ms, @"text": text}];
    }
    if (!stamped.count) return nil;
    [stamped sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"ms"] compare:b[@"ms"]];
    }];
    // The empty rows stay in: they are the breaks, and each one is the end of the line before it.
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (NSDictionary *row in stamped) {
        [starts addObject:row[@"ms"]];
        [texts addObject:row[@"text"]];
    }
    return SGKaraokeEstimatedLines(starts, texts);
}

// Without word sync a record's Lyricsfile only repeats its LRC's line times, so it is not read.
static BOOL timesWords(NSDictionary *record) {
    return [record isKindOfClass:NSDictionary.class] && [record[@"hasWordSync"] isEqual:@YES] && ![record[@"instrumental"] isEqual:@YES];
}

static SGLyricsResult *syncedResult(NSArray<SGKaraokeLine *> *lines) {
    if (!lines) return nil;
    SGLyricsResult *result = [SGLyricsResult new];
    result.synced = YES;
    result.karaokeLines = lines;
    NSArray<NSNumber *> *starts;
    NSArray<NSString *> *texts;
    SGLyricsPageLines(lines, &starts, &texts);
    result.starts = starts;
    result.texts = texts;
    return result;
}

SGLyricsResult *SGLyricsLRCResult(NSString *lrc) {
    return syncedResult([lrc isKindOfClass:NSString.class] ? linesFromLRC(lrc) : nil);
}

SGLyricsResult *SGLyricsPlainResult(NSArray<NSString *> *rows) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (NSString *row in rows) {
        [starts addObject:@0];
        [texts addObject:row.length ? row : @"♪"];
    }
    SGLyricsResult *result = [SGLyricsResult new];
    result.starts = starts;
    result.texts = texts;
    result.karaokeLines = SGKaraokeStaticLines(texts);
    return result;
}

// wordLines: the record's Lyricsfile as lines, nil when it has none that reads.
static SGLyricsResult *resultFrom(NSDictionary *record, NSArray<SGKaraokeLine *> *wordLines) {
    if (![record isKindOfClass:NSDictionary.class]) return nil;
    SGLyricsResult *result = [SGLyricsResult new];
    result.instrumental = [record[@"instrumental"] isEqual:@YES];
    if (result.instrumental) return result;
    id synced = record[@"syncedLyrics"], plain = record[@"plainLyrics"];
    SGLyricsResult *worded = syncedResult(wordLines);
    if (worded) {
        worded.wordTimed = YES;
        return worded;
    }
    SGLyricsResult *timed = SGLyricsLRCResult(synced);
    if (timed) return timed;
    // Nothing timed, but the words still beat an empty page when no other source has any.
    if (![plain isKindOfClass:NSString.class] || ![plain length]) return nil;
    return SGLyricsPlainResult([plain componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]);
}

// A record's length in whole seconds, 0 when it has none. The JSON can carry `"duration": null`, and NSNull
// answers no doubleValue.
static NSInteger lengthOf(NSDictionary *record) {
    id duration = record[@"duration"];
    return [duration respondsToSelector:@selector(doubleValue)] ? (NSInteger)[duration doubleValue] : 0;
}

static NSString *stringIn(NSDictionary *record, NSString *key) {
    id value = record[key];
    return [value isKindOfClass:NSString.class] ? value : @"";
}

// A record's words with no times.
static NSString *wordsOf(NSDictionary *record) {
    NSString *plain = stringIn(record, @"plainLyrics");
    if (plain.length) return plain;
    return [stringIn(record, @"syncedLyrics") stringByReplacingOccurrencesOfString:@"\\[[0-9:.]+\\]" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, stringIn(record, @"syncedLyrics").length)];
}

static NSArray<NSString *> *rowsOf(NSString *text) {
    return [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
}

// One copy of the track, and what it is weighed by.
@interface SGLrcLibCopy : NSObject
@property (nonatomic, strong) NSDictionary *record;
@property (nonatomic, copy) NSString *words;     // letters and digits alone, to count the copies that say the same
@property (nonatomic) BOOL worded, synced, masked;
@property (nonatomic) NSInteger off;             // seconds from the track's length
@property (nonatomic) NSUInteger agreeing;       // copies with these words, itself included
@property (nonatomic) NSUInteger length;
@end
@implementation SGLrcLibCopy
@end

static NSArray<SGLrcLibCopy *> *copiesOf(NSArray<NSDictionary *> *records, NSInteger seconds) {
    NSMutableArray<SGLrcLibCopy *> *copies = [NSMutableArray array];
    NSCountedSet<NSString *> *said = [NSCountedSet set];
    NSCharacterSet *others = NSCharacterSet.alphanumericCharacterSet.invertedSet;
    for (NSDictionary *record in records) {
        SGLrcLibCopy *copy = [SGLrcLibCopy new];
        NSString *words = wordsOf(record);
        copy.record = record;
        copy.words = [[words.lowercaseString componentsSeparatedByCharactersInSet:others] componentsJoinedByString:@""];
        copy.worded = timesWords(record);
        copy.synced = stringIn(record, @"syncedLyrics").length > 0;
        copy.masked = SGLyricsMaskedWords(rowsOf(words)) > 0;
        // A record without a length is the farthest off: nothing says it is not a stub.
        NSInteger length = lengthOf(record);
        copy.off = seconds <= 0 ? 0 : length > 0 ? labs(length - seconds) : NSIntegerMax;
        copy.length = copy.synced ? stringIn(record, @"syncedLyrics").length : words.length;
        if (copy.words.length) [said addObject:copy.words];
        [copies addObject:copy];
    }
    for (SGLrcLibCopy *copy in copies) copy.agreeing = [said countForObject:copy.words];
    return copies;
}

// How good a copy is for the track: words timed beat lines timed, which beat untimed. Then one with no word starred out, the
// closest length and the text most copies share. The longest text comes last: with no length to go on, the search will happily
// rank a seventeen second stub of a song above the song.
static BOOL better(SGLrcLibCopy *copy, SGLrcLibCopy *best) {
    if (!best) return YES;
    if (copy.worded != best.worded) return copy.worded;
    if (copy.synced != best.synced) return copy.synced;
    if (copy.masked != best.masked) return best.masked;
    if (copy.off != best.off) return copy.off < best.off;
    if (copy.agreeing != best.agreeing) return copy.agreeing > best.agreeing;
    return copy.length > best.length;
}

// The search ranks by its own lights, and its first hit is often another song of the artist's or the
// song by someone else, so a record has to be the track (SongMatch.m) before its timing counts. The
// artists are written as one name, joined however the uploader's tags had them.
static NSArray<NSDictionary *> *matching(id found, SGLyricsQuery *query, NSInteger seconds) {
    NSMutableArray<NSDictionary *> *records = [NSMutableArray array];
    for (NSDictionary *record in [found isKindOfClass:NSArray.class] ? found : @[]) {
        if (![record isKindOfClass:NSDictionary.class]) continue;
        NSInteger length = lengthOf(record);
        if (seconds > 0 && length > 0 && labs(length - seconds) > kLengthSlack) continue;
        NSString *artists = [record[@"artistName"] isKindOfClass:NSString.class] ? record[@"artistName"] : @"";
        if (![record[@"trackName"] isKindOfClass:NSString.class] || !artists.length || SGLyricsRecordFit(@[record[@"trackName"]], @[artists], query.title, query.artist) < SGLyricsFitRead) continue;
        [records addObject:record];
    }
    return records;
}

static SGLrcLibCopy *bestOf(NSArray<SGLrcLibCopy *> *copies) {
    SGLrcLibCopy *best = nil;
    for (SGLrcLibCopy *copy in copies) if (better(copy, best)) best = copy;
    return best;
}

// Whether the copy has another song's words: two or more copies share a text, more than share this one's, and it is not even
// near theirs. A copy with a few words or lines of its own is no such one, and its timing is worth having.
static BOOL isOtherSong(SGLrcLibCopy *copy, NSArray<SGLrcLibCopy *> *copies) {
    SGLrcLibCopy *most = nil;
    for (SGLrcLibCopy *each in copies) if (each.agreeing > most.agreeing) most = each;
    if (most.agreeing < 2 || most.agreeing <= copy.agreeing) return NO;
    return SGLyricsAreOtherSongs([SGLyricsWordSets setsOf:rowsOf(wordsOf(copy.record))], [SGLyricsWordSets setsOf:rowsOf(wordsOf(most.record))]);
}

// The best of the records as a result. Off the main queue: a long Lyricsfile takes a good part of a second to read. A record's
// words count only once its Lyricsfile reads, so the best that says it times words is read first, and one whose file cannot be
// read is weighed again on its LRC alone, until the best is one with words read or one without.
static SGLyricsResult *resultOf(NSArray<NSDictionary *> *records, NSInteger seconds) {
    NSMutableArray<SGLrcLibCopy *> *left = [copiesOf(records, seconds) mutableCopy];
    NSArray<SGLrcLibCopy *> *all = [left copy];
    NSArray<SGKaraokeLine *> *worded = nil;
    SGLrcLibCopy *top;
    while ((top = bestOf(left))) {
        if (isOtherSong(top, all)) {
            SGLog(@"lrclib: record %@ has other words than most copies of the song", top.record[@"id"]);
            [left removeObject:top];
            continue;
        }
        if (!top.worded || (worded = SGLyricsfileLines(top.record[@"lyricsfile"]))) break;
        SGLog(@"lrclib: record %@ times words in a Lyricsfile this cannot read", top.record[@"id"]);
        top.worded = NO;
    }
    return resultFrom(top.record, worded);
}

// Which of two answers to hand on: the finer timed, `first` when they are timed alike or the other has another song's words.
static SGLyricsResult *finer(SGLyricsResult *first, SGLyricsResult *second) {
    if (!first || !second) return first ?: second;
    if (first.texts.count && second.texts.count && SGLyricsAreOtherSongs([SGLyricsWordSets setsOf:first.texts], [SGLyricsWordSets setsOf:second.texts])) return first;
    if (second.wordTimed != first.wordTimed) return second.wordTimed ? second : first;
    return second.synced && !first.synced ? second : first;
}

static NSString *kindOf(SGLyricsResult *result) {
    return !result ? @"nothing" : result.instrumental ? @"an instrumental"
         : result.synced ? [NSString stringWithFormat:@"%lu %@ lines", (unsigned long)result.karaokeLines.count, result.wordTimed ? @"word timed" : @"timed"]
         : [NSString stringWithFormat:@"%lu untimed lines", (unsigned long)result.texts.count];
}

// The exact lookup gives one copy, which can be timed by line alone while others of the same recording are timed by word. With
// Prefer word-by-word timing they are searched for then: first by every name at once, which finds copies filed under the album
// and more, then without the album, which holds back those filed under another one. Counted on 2026-12-25 for four songs, the
// first search had a word timed copy of each. The search gives 20 copies at most, so neither alone has them all.
SGLyricsAsk SGLrcLibAsk = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    if (!query.title.length || !query.artist.length) {
        SGLog(@"lrclib: nothing to search with for %@", query.trackID);
        done(nil);
        return;
    }
    // The replies are read on the session's queue. The names are set by now and stay; another source can still bring the length,
    // so each reply is read by one.
    BOOL words = SGFlag(SGKeyLyricsPreferWordTiming, NO);
    void (^soFar)(SGLyricsResult *) = query.soFar;
    NSDictionary<NSString *, NSString *> *names = @{@"track_name": query.title, @"artist_name": query.artist};
    NSMutableDictionary<NSString *, NSString *> *filed = [names mutableCopy];
    if (query.album.length) filed[@"album_name"] = query.album;
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *searches = [NSMutableArray arrayWithObject:filed];
    if (words && query.album.length) {
        [searches setArray:@[@{@"q": [@[query.title, query.artist, query.album] componentsJoinedByString:@" "]}, names]];
    }

    // Main queue only. `best`: the finest answer so far. `out`: requests on their way.
    __block SGLyricsResult *best = nil;
    __block NSUInteger out = 0;
    __block BOOL over = NO, searching = NO;
    __block void (^searchNext)(void) = nil;
    void (^answer)(void) = ^{
        over = YES;
        searchNext = nil;   // which holds itself
        done(best);
    };
    void (^search)(void) = ^{
        searching = YES;
        out++;
        NSDictionary<NSString *, NSString *> *by = searches.firstObject;
        [searches removeObjectAtIndex:0];
        SGLyricsGetJSONThen(SGLyricsURL(kSearch, by), headers(), ^id(id found) {
            NSInteger seconds = query.seconds;
            return resultOf(matching(found, query, seconds), seconds);
        }, ^(SGLyricsResult *result) {
            out--;
            SGLog(@"lrclib: search for %@ gave %@", SGLyricsLogName(query), kindOf(result));
            if (over) return;
            best = finer(best, result);
            if (searches.count && !best.wordTimed && !best.instrumental) searchNext();
            else if (!out || best) answer();
        });
    };
    searchNext = search;
    void (^begin)(void) = ^{
        if (!searching && !over) searchNext();
    };

    // With no length to match on, the exact lookup would be a guess; the search ranks by itself.
    if (query.seconds <= 0) {
        begin();
        return;
    }
    NSMutableDictionary<NSString *, NSString *> *exact = [filed mutableCopy];
    exact[@"duration"] = @(query.seconds).stringValue;
    out++;
    SGLyricsGetJSONThen(SGLyricsURL(kGet, exact), headers(), ^id(id record) {
        return resultOf([record isKindOfClass:NSDictionary.class] ? @[record] : @[], query.seconds);
    }, ^(SGLyricsResult *result) {
        out--;
        if (over) return;
        if (result) SGLog(@"lrclib: %@ matched exactly, %@", SGLyricsLogName(query), kindOf(result));
        best = finer(result, best);
        if (result.instrumental || best.wordTimed || (result && !words)) {
            answer();
            return;
        }
        if (result.synced && soFar) soFar(result);
        if (!searching) begin();
        else if (!out) answer();
    });
    // A lookup that hangs holds the search back for as long as the walk waits for a source, and no longer.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLookupHeadStart * NSEC_PER_SEC)), dispatch_get_main_queue(), begin);
};

// Uploaders dash out swear words in some copies of a song and not in others, and the exact lookup gives one copy. The
// album is left out: the copies of one album are often one uploader's.
SGLyricsAsk SGLrcLibCopiesAsk = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    SGLyricsGetJSONThen(SGLyricsURL(kSearch, @{@"track_name": query.title, @"artist_name": query.artist}), headers(), ^id(id found) {
        NSInteger seconds = query.seconds;
        NSMutableArray<NSDictionary *> *whole = [NSMutableArray array];
        for (NSDictionary *record in matching(found, query, seconds)) {
            id plain = record[@"plainLyrics"];
            if (![plain isKindOfClass:NSString.class] || SGLyricsMaskedWords(rowsOf(plain))) continue;
            [whole addObject:record];
        }
        return resultOf(whole, seconds);
    }, done);
};
