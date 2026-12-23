// Furigana: how the kanji of a Japanese song's lines read, in hiragana, offline. The system's tokenizer cuts a line into
// words and gives each in Latin letters, which are turned into hiragana; then the kana the word is written with are taken
// out of its reading, so that 食べる has た over 食 and nothing over べる. A line whose source spells it out
// (its pronunciation) is read the way the source has it, since a singer may sing a word another way than the dictionary.
//
// ponytail: the tokenizer picks a word's commonest reading without its sense, so 今日 is きょう even where こんにち is
// sung, and a counter's sound changes (一ヶ月 as いちかげつ) are missed. Only a source's pronunciation puts that right.
#import "Lyrics.h"
#import <objc/runtime.h>

@implementation SGLyricsReading
@end

// Kana are at least one in this many of a Japanese song's kana and kanji. A Chinese song can have a の in a title or one
// line of Japanese, and comes nowhere near it.
static const NSUInteger kKanaShare = 5;
// Longer than this many characters, a word, a line or what it is said to sound like is not laid along its reading, whose
// table (fit) is one by the other: no sung line comes near it, but lyrics from outside can hold anything.
static const NSUInteger kMostFitted = 300;
// No kanji reads longer than about this many kana (うけたまわる, こころざし): a guess past it has taken in something else.
static const NSUInteger kMostKanaPerKanji = 5;

static BOOL isHiragana(unichar c) { return c >= 0x3041 && c <= 0x3096; }
static BOOL isKana(unichar c) { return isHiragana(c) || (c >= 0x30A1 && c <= 0x30FA) || c == 0x30FC; }

// Kanji, with the marks that stand for one: 々, 〆 and 〇, and both halves of a character outside the BMP's.
static BOOL isKanji(unichar c) {
    return (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF) || (c >= 0xF900 && c <= 0xFAFF) || (c >= 0x3005 && c <= 0x3007)
        || (c >= 0x2E80 && c <= 0x2FDF)   // a radical in a kanji's place that has no ordinary one
        || (c >= 0xD840 && c <= 0xD8BF) || (c >= 0xDC00 && c <= 0xDFFF);
}

// The small ヶ of 一ヶ月 is read か, so it belongs to the kanji around it.
static BOOL isKanjiAt(NSString *text, NSUInteger i) {
    unichar c = [text characterAtIndex:i];
    return isKanji(c) || ((c == 0x30F6 || c == 0x30F5) && i > 0 && isKanji([text characterAtIndex:i - 1]));
}

static BOOL allHiragana(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (!isHiragana(c) && c != 0x30FC) return NO;
    }
    return text.length > 0;
}

// Latin letters or katakana in hiragana.
static NSString *hiraganaOf(NSString *text) {
    // The transform reads "nn" as a small っ before に.
    NSString *spelt = [text.lowercaseString stringByReplacingOccurrencesOfString:@"nn" withString:@"n'n"];
    NSString *kana = [spelt stringByApplyingTransform:NSStringTransformLatinToHiragana reverse:NO];
    return [kana stringByApplyingTransform:NSStringTransformHiraganaToKatakana reverse:YES] ?: @"";
}

#pragma mark - a reading laid along the text

// A stretch of the text and what it can sound like: kana, which sound as themselves or as a source spells them, or kanji,
// which can sound like anything but most likely like `likely`.
@interface SGReadingPiece : NSObject
@property (nonatomic) NSRange range;
@property (nonatomic) BOOL open;     // kanji, or digits and Latin letters: any kana fit
@property (nonatomic) BOOL kanji;
@property (nonatomic, copy) NSArray<NSString *> *likely;
@property (nonatomic, copy) NSString *reading;   // for likely readings, how all of them are written
@end
@implementation SGReadingPiece
@end

// A way to go on from a place in the reading: what it costs from there to the end, and how much of the reading the piece
// there takes. A guessed piece costs more than every kana of a line that changes its sound.
typedef struct {
    uint32_t cost;
    uint16_t takes;
    BOOL guesses;
} SGReadingStep;
static const uint32_t kNoFit = UINT32_MAX, kGuessCost = 1 << 12;

// What each open piece reads as, by its index, where the pieces together sound like `said`; nil where they cannot. Of the
// ways to cut it, the one that guesses the fewest pieces, then the one where the fewest kana change or drop their sound.
// Two guesses with nothing heard between them could be cut anywhere, so that is no fit. From the end back, a table
// of each piece at each place of the reading, just after a guess or not.
static NSDictionary<NSNumber *, NSString *> *fit(NSArray<SGReadingPiece *> *pieces, NSString *said) {
    NSUInteger count = pieces.count, length = said.length, wide = (length + 1) * 2;
    SGReadingStep *steps = calloc((count + 1) * wide, sizeof(SGReadingStep));
    for (NSUInteger k = 0; k < wide; k++) steps[count * wide + k].cost = k / 2 == length ? 0 : kNoFit;
    for (NSUInteger i = count; i-- > 0;) {
        SGReadingPiece *piece = pieces[i];
        SGReadingStep *after = steps + (i + 1) * wide;
        for (NSUInteger k = 0; k < wide; k++) {
            NSUInteger at = k / 2;
            BOOL guessed = k % 2;
            __block SGReadingStep best = {kNoFit, 0, NO};
            void (^offer)(NSUInteger, BOOL, uint32_t) = ^(NSUInteger takes, BOOL guesses, uint32_t cost) {
                uint32_t rest = after[(at + takes) * 2 + (guesses || (guessed && !takes))].cost;
                if (rest != kNoFit && rest + cost < best.cost) best = (SGReadingStep){rest + cost, (uint16_t)takes, guesses};
            };
            [piece.likely enumerateObjectsUsingBlock:^(NSString *likely, NSUInteger way, BOOL *stop) {
                if (at + likely.length > length || [said compare:likely options:NSLiteralSearch range:NSMakeRange(at, likely.length)] != NSOrderedSame) return;
                offer(likely.length, NO, !piece.open && way > 0);
            }];
            if (piece.open && !guessed) {
                for (NSUInteger takes = 1; at + takes <= length; takes++) offer(takes, YES, kGuessCost);
            }
            steps[i * wide + k] = best;
        }
    }
    NSMutableDictionary<NSNumber *, NSString *> *found = steps[0].cost == kNoFit ? nil : [NSMutableDictionary dictionary];
    for (NSUInteger i = 0, at = 0, guessed = 0; found && i < count; i++) {
        SGReadingStep step = steps[i * wide + at * 2 + guessed];
        if (pieces[i].open) found[@(i)] = step.guesses ? [said substringWithRange:NSMakeRange(at, step.takes)] : pieces[i].reading;
        at += step.takes;
        guessed = step.guesses || (guessed && !step.takes);
    }
    free(steps);
    return found;
}

// What a kana can be spelt as in a source's Latin letters, as those come back in hiragana: the particles as they are
// said, and a long vowel as "ō" (お twice), "o" or "ou".
static NSArray<NSString *> *soundsOf(NSString *kana) {
    static NSDictionary<NSString *, NSArray<NSString *> *> *others;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        others = @{@"は": @[@"わ"], @"へ": @[@"え"], @"を": @[@"お"], @"づ": @[@"ず"], @"ぢ": @[@"じ"], @"う": @[@"お", @""],
                   @"お": @[@""], @"い": @[@""], @"え": @[@""], @"あ": @[@""], @"ー": @[@"あ", @"い", @"う", @"え", @"お", @""]};
    });
    return [@[kana] arrayByAddingObjectsFromArray:others[kana] ?: @[]];
}

// The text in pieces: kana one at a time, and each run of kanji, or of digits and letters, as one open piece, cut also
// where a word begins. What has no sound (spaces, punctuation) is left out.
static NSArray<SGReadingPiece *> *piecesOf(NSString *text, NSIndexSet *wordStarts) {
    NSMutableArray<SGReadingPiece *> *pieces = [NSMutableArray array];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        BOOL kanji = isKanjiAt(text, i), kana = !kanji && isKana(c);
        if (!kanji && !kana && ![NSCharacterSet.alphanumericCharacterSet characterIsMember:c]) continue;
        SGReadingPiece *last = pieces.lastObject;
        if (!kana && last.open && last.kanji == kanji && NSMaxRange(last.range) == i && ![wordStarts containsIndex:i]) {
            last.range = NSMakeRange(last.range.location, last.range.length + 1);
            continue;
        }
        SGReadingPiece *piece = [SGReadingPiece new];
        piece.range = NSMakeRange(i, 1);
        piece.open = !kana;
        piece.kanji = kanji;
        if (kana) piece.likely = @[hiraganaOf([text substringWithRange:piece.range])];
        [pieces addObject:piece];
    }
    return pieces;
}

static SGLyricsReading *readingOver(NSRange range, NSString *text) {
    SGLyricsReading *reading = [SGLyricsReading new];
    reading.range = range;
    reading.text = text;
    return reading;
}

#pragma mark - the tokenizer's

// The readings the tokenizer gets wrong in nearly every song: 私 the formal way, 何 before a particle, and a mother
// spoken to (お母さん) as one spoken of.
static NSString *corrected(NSString *word, NSString *reading, NSString *after) {
    if ([word isEqualToString:@"私"]) return @"わたし";
    if ([word isEqualToString:@"何"]) return after.length && [@"をがもかに" containsString:[after substringToIndex:1]] ? @"なに" : reading;
    NSString *called = @{@"母": @"かあ", @"父": @"とう", @"兄": @"にい", @"姉": @"ねえ"}[word];
    return called && ([after hasPrefix:@"さん"] || [after hasPrefix:@"ちゃん"] || [after hasPrefix:@"さま"] || [after hasPrefix:@"様"]) ? called : reading;
}

// Every run of kanji the tokenizer has a reading for. *unread: a word with kanji has none. *starts: where its words begin.
static NSArray<SGLyricsReading *> *tokenized(NSString *text, BOOL *unread, NSIndexSet **starts) {
    NSMutableArray<SGLyricsReading *> *readings = [NSMutableArray array];
    NSMutableIndexSet *begin = [NSMutableIndexSet indexSet];
    CFLocaleRef japanese = CFLocaleCreate(NULL, CFSTR("ja"));
    CFStringTokenizerRef words = CFStringTokenizerCreate(NULL, (__bridge CFStringRef)text, CFRangeMake(0, (CFIndex)text.length),
                                                         kCFStringTokenizerUnitWord, japanese);
    while (CFStringTokenizerAdvanceToNextToken(words) != kCFStringTokenizerTokenNone) {
        CFRange token = CFStringTokenizerGetCurrentTokenRange(words);
        NSRange range = NSMakeRange((NSUInteger)token.location, (NSUInteger)token.length);
        [begin addIndex:range.location];
        NSString *word = [text substringWithRange:range];
        NSArray<SGReadingPiece *> *pieces = piecesOf(word, nil);
        if (![[pieces valueForKey:@"kanji"] containsObject:@YES]) continue;
        NSString *latin = CFBridgingRelease(CFStringTokenizerCopyCurrentTokenAttribute(words, kCFStringTokenizerAttributeLatinTranscription));
        NSString *said = corrected(word, hiraganaOf(latin ?: @""), [text substringFromIndex:NSMaxRange(range)]);
        // A character it does not know as Japanese comes in pinyin, whose accents are no hiragana.
        BOOL fits = word.length <= kMostFitted && said.length <= kMostFitted && allHiragana(said);
        NSDictionary<NSNumber *, NSString *> *found = fits ? fit(pieces, said) : nil;
        if (!found) {
            *unread = YES;
            continue;
        }
        [pieces enumerateObjectsUsingBlock:^(SGReadingPiece *piece, NSUInteger i, BOOL *stop) {
            if (piece.kanji) [readings addObject:readingOver(NSMakeRange(range.location + piece.range.location, piece.range.length), found[@(i)])];
        }];
    }
    CFRelease(words);
    CFRelease(japanese);
    *starts = begin;
    return readings;
}

#pragma mark - the source's

// The reading as sources spell it: as it is, and with its long vowels written "ō" or "o".
static NSArray<NSString *> *spellings(NSString *reading) {
    NSMutableString *twice = [NSMutableString string], *once = [NSMutableString string];
    for (NSUInteger i = 0; i < reading.length; i++) {
        NSString *kana = [reading substringWithRange:NSMakeRange(i, 1)];
        NSString *before = i ? [[reading substringWithRange:NSMakeRange(i - 1, 1)] stringByApplyingTransform:NSStringTransformLatinToHiragana reverse:YES] : @"";
        NSString *vowel = before.length ? [before substringFromIndex:before.length - 1] : @"";
        BOOL o = [vowel isEqualToString:@"o"];
        BOOL lengthens = (o && [@"うお" containsString:kana]) || ([vowel isEqualToString:@"u"] && [kana isEqualToString:@"う"])
                      || ([vowel isEqualToString:@"a"] && [kana isEqualToString:@"あ"]) || ([vowel isEqualToString:@"i"] && [kana isEqualToString:@"い"])
                      || ([vowel isEqualToString:@"e"] && [kana isEqualToString:@"え"]);
        [twice appendString:lengthens && o ? @"お" : kana];
        if (!lengthens) [once appendString:kana];
    }
    return @[reading, twice, once];
}

// The kanji of the text read as the source's pronunciation of the line has them, nil where that does not fit the text.
// Where it only spells a long vowel shorter than the tokenizer does, the reading keeps the tokenizer's kana.
static NSArray<SGLyricsReading *> *spelledOut(NSString *text, NSString *pronunciation, NSArray<SGLyricsReading *> *read, NSIndexSet *wordStarts) {
    if (text.length > kMostFitted || pronunciation.length > kMostFitted) return nil;   // before anything is made of either
    NSString *kana = hiraganaOf(pronunciation);
    NSMutableString *said = [NSMutableString string];
    for (NSUInteger i = 0; i < kana.length; i++) {
        unichar c = [kana characterAtIndex:i];
        if ([NSCharacterSet.alphanumericCharacterSet characterIsMember:c] || c == 0x30FC) [said appendFormat:@"%C", c];
    }
    NSArray<SGReadingPiece *> *pieces = piecesOf(text, wordStarts);
    for (SGReadingPiece *piece in pieces) {
        if (!piece.open) piece.likely = soundsOf(piece.likely.firstObject);
        if (piece.open && !piece.kanji) {
            piece.reading = hiraganaOf([text substringWithRange:piece.range]);
            piece.likely = @[piece.reading];
        }
        for (SGLyricsReading *reading in piece.kanji ? read : @[]) {
            if (!NSEqualRanges(reading.range, piece.range)) continue;
            piece.reading = reading.text;
            piece.likely = spellings(reading.text);
        }
    }
    NSDictionary<NSNumber *, NSString *> *found = fit(pieces, said);
    if (!found) return nil;
    NSMutableArray<SGLyricsReading *> *readings = [NSMutableArray array];
    for (NSUInteger i = 0; i < pieces.count; i++) {
        if (!pieces[i].kanji) continue;
        NSString *reading = found[@(i)];
        if (!allHiragana(reading)) return nil;
        if (![reading isEqualToString:pieces[i].reading] && reading.length > kMostKanaPerKanji * pieces[i].range.length) return nil;
        [readings addObject:readingOver(pieces[i].range, found[@(i)])];
    }
    return readings;
}

#pragma mark - a song

// Kept on the line, which nothing changes once it is built, so a song is read once however often it is laid out.
static char kReadingsKey;

static NSArray<SGLyricsReading *> *readingsOf(SGKaraokeLine *line) {
    NSArray<SGLyricsReading *> *kept = objc_getAssociatedObject(line, &kReadingsKey);
    if (kept) return kept;
    NSString *text = SGKaraokeLineText(line);
    BOOL kanji = NO, kana = NO, unread = NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        kanji = kanji || isKanji([text characterAtIndex:i]);
        kana = kana || isKana([text characterAtIndex:i]);
    }
    NSArray<SGLyricsReading *> *readings = @[];
    if (kanji) {
        NSIndexSet *starts;
        readings = tokenized(text, &unread, &starts);
        // A line of another language in the song: no kana, and characters Japanese does not have.
        if (unread && !kana) readings = @[];
        else if (line.pronunciation) readings = spelledOut(text, SGKaraokeLineText(line.pronunciation), readings, starts) ?: readings;
    }
    objc_setAssociatedObject(line, &kReadingsKey, readings, OBJC_ASSOCIATION_RETAIN);
    return readings;
}

NSMapTable<SGKaraokeLine *, NSArray<SGLyricsReading *> *> *SGLyricsFurigana(NSArray<SGKaraokeLine *> *lines) {
    NSUInteger kana = 0, kanji = 0;
    NSMutableArray<SGKaraokeLine *> *all = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) {
        [all addObject:line];
        if (line.backing) [all addObject:line.backing];
    }
    for (SGKaraokeLine *line in all) {
        for (SGKaraokeWord *word in line.words) {
            for (NSUInteger i = 0; i < word.text.length; i++) {
                unichar c = [word.text characterAtIndex:i];
                kana += isKana(c);
                kanji += isKanji(c);
            }
        }
    }
    if (!kanji || kana * kKanaShare < kana + kanji) return nil;
    NSMapTable<SGKaraokeLine *, NSArray<SGLyricsReading *> *> *readings = [NSMapTable strongToStrongObjectsMapTable];
    for (SGKaraokeLine *line in all) {
        NSArray<SGLyricsReading *> *found = readingsOf(line);
        if (found.count) [readings setObject:found forKey:line];
    }
    return readings.count ? readings : nil;
}
