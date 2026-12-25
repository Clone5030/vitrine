#import "Lyrics.h"

// Some sources write a kanji with the code point of the radical that looks like it (⼼ U+2F3C for 心 U+5FC3) or of its
// compatibility twin, which no dictionary, tokenizer or saved text knows: the ordinary kanji, one character for one.
// The radicals with none by Unicode's own mapping, nearly all of the supplement at U+2E80, stay as they are.
static NSString *ordinaryKanji(NSString *text) {
    NSMutableString *folded = nil;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (!((c >= 0x2E80 && c <= 0x2FDF) || (c >= 0xF900 && c <= 0xFAFF))) continue;
        NSString *kanji = [NSString stringWithCharacters:&c length:1].precomposedStringWithCompatibilityMapping;
        if (kanji.length != 1) continue;   // a few of the twins stand for one outside the BMP
        folded = folded ?: [text mutableCopy];
        [folded replaceCharactersInRange:NSMakeRange(i, 1) withString:kanji];
    }
    return folded ?: text;
}

@implementation SGKaraokeWord
// Every source's lines, and their pronunciations, are made of these, so nothing that reads a line's text meets the others.
- (void)setText:(NSString *)text {
    _text = [ordinaryKanji(text) copy];
}
@end

@implementation SGKaraokeLine
- (id)copyWithZone:(NSZone *)zone {
    SGKaraokeLine *copy = [SGKaraokeLine new];
    copy.words = _words;
    copy.start = _start;
    copy.end = _end;
    copy.voice = _voice;
    copy.align = _align;
    copy.timing = _timing;
    copy.backing = _backing;
    copy.pronunciation = _pronunciation;
    copy.translation = self.translation;
    copy.translationMade = _translationMade;
    copy.givenText = _givenText;
    copy.chorus = _chorus;
    return copy;
}
@end

// A line is sung at about this pace and never takes longer than the gap to the next one. A slow
// line gets at least 60 % of its gap, but not more than 1.8x the estimate, so a long instrumental
// after it does not stretch its last word across the break.
static const NSInteger kLineBaseMs = 350, kMsPerLetter = 75;
static const double kMinGapShare = 0.6, kMaxStretch = 1.8;
// Added to every word's letters, for the breath between words and so a one-letter word still shows.
static const NSUInteger kWordWeight = 2;
// A syllable of an unspaced script is one character but a whole beat, so it counts for this many
// letters; without it a Japanese line reads as a handful of letters and its sweep finishes early.
static const NSUInteger kSyllableLetters = 3;

#pragma mark - the model

NSString *SGKaraokeLineText(SGKaraokeLine *line) {
    NSMutableString *text = [NSMutableString string];
    for (SGKaraokeWord *word in line.words) {
        if (text.length && !word.joined) [text appendString:@" "];
        [text appendString:word.text ?: @""];
    }
    return text;
}

NSInteger SGKaraokeSungEnd(SGKaraokeLine *line) {
    return line.backing ? MAX(line.end, line.backing.end) : line.end;
}

NSInteger SGKaraokeLeadLine(NSArray<SGKaraokeLine *> *lines, NSInteger ms) {
    NSInteger last = -1;
    while (last + 1 < (NSInteger)lines.count && lines[(NSUInteger)last + 1].start <= ms) last++;
    for (NSInteger i = 0; i < last; i++) {
        if (SGKaraokeSungEnd(lines[(NSUInteger)i]) > ms) return i;
    }
    return last;
}

BOOL SGKaraokeInBreak(NSArray<SGKaraokeLine *> *lines, NSInteger index, NSInteger ms) {
    NSInteger sungEnd = SGKaraokeSungEnd(lines[(NSUInteger)index]);
    if (ms <= sungEnd + SGKaraokeBreakMs) return NO;
    // The whole gap, not what is left of it: measured from `ms`, the line came back for the last SGKaraokeBreakMs.
    return index + 1 == (NSInteger)lines.count || lines[(NSUInteger)index + 1].start - sungEnd > 2 * SGKaraokeBreakMs;
}

NSInteger SGKaraokeMsToChange(NSArray<SGKaraokeLine *> *lines, NSInteger position, NSInteger wordsOf) {
    NSInteger next = NSIntegerMax;
    for (SGKaraokeLine *line in lines) {
        NSInteger sungEnd = SGKaraokeSungEnd(line);
        NSInteger ats[] = {line.start, sungEnd, sungEnd + SGKaraokeBreakMs + 1};
        for (size_t i = 0; i < sizeof ats / sizeof *ats; i++) {
            if (ats[i] > position && ats[i] < next) next = ats[i];
        }
    }
    if (wordsOf >= 0) {
        for (SGKaraokeWord *word in lines[(NSUInteger)wordsOf].words) {
            if (word.start > position && word.start < next) next = word.start;
        }
    }
    return next == NSIntegerMax ? -1 : next - position;
}

// The letters and digits alone, lowercased: a pronunciation or a translation that reads the same as its
// line is the line again, as an English line of a Japanese song is spelled out as itself.
NSString *SGLyricsBareText(NSString *text) {
    NSMutableString *bare = [NSMutableString string];
    NSCharacterSet *kept = NSCharacterSet.alphanumericCharacterSet;
    NSString *lower = text.lowercaseString;
    for (NSUInteger i = 0; i < lower.length; i++) {
        unichar c = [lower characterAtIndex:i];
        if ([kept characterIsMember:c]) [bare appendFormat:@"%C", c];
    }
    return bare;
}

static id lineInPlist(SGKaraokeLine *line) {
    if (!line) return nil;
    NSMutableArray *words = [NSMutableArray arrayWithCapacity:line.words.count];
    for (SGKaraokeWord *word in line.words) [words addObject:@[word.text ?: @"", @(word.start), @(word.end), @(word.joined)]];
    NSMutableDictionary *plist = [@{@"w": words, @"s": @(line.start), @"e": @(line.end), @"a": @(line.align), @"t": @(line.timing)} mutableCopy];
    if (line.voice) plist[@"v"] = line.voice;
    if (line.backing) plist[@"b"] = lineInPlist(line.backing);
    if (line.pronunciation) plist[@"p"] = lineInPlist(line.pronunciation);
    if (line.translation) plist[@"tr"] = line.translation;
    if (line.translationMade) plist[@"tm"] = @YES;
    if (line.givenText) plist[@"g"] = line.givenText;
    if (line.chorus) plist[@"c"] = @(line.chorus);
    return plist;
}

// A number of the plist, or nil for anything else: a file another process reads may hold anything.
static NSNumber *numberIn(id value) {
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

// `depth` keeps a line's backing and pronunciation, which hold lines of their own, from nesting past what a line has.
static SGKaraokeLine *lineFromPlist(id plist, int depth) {
    if (depth > 2 || ![plist isKindOfClass:NSDictionary.class] || ![plist[@"w"] isKindOfClass:NSArray.class]) return nil;
    NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
    for (NSArray *fields in plist[@"w"]) {
        if (![fields isKindOfClass:NSArray.class] || fields.count < 4 || ![fields[0] isKindOfClass:NSString.class]) return nil;
        NSNumber *start = numberIn(fields[1]), *end = numberIn(fields[2]), *joined = numberIn(fields[3]);
        if (!start || !end || !joined) return nil;
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = fields[0];
        word.start = start.integerValue;
        word.end = end.integerValue;
        word.joined = joined.boolValue;
        [words addObject:word];
    }
    NSNumber *start = numberIn(plist[@"s"]), *end = numberIn(plist[@"e"]);
    if (!start || !end) return nil;
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = words;
    line.start = start.integerValue;
    line.end = end.integerValue;
    line.align = numberIn(plist[@"a"]).unsignedIntegerValue == SGKaraokeAlignTrailing ? SGKaraokeAlignTrailing : SGKaraokeAlignLeading;
    line.timing = MIN(numberIn(plist[@"t"]).unsignedIntegerValue, (NSUInteger)SGKaraokeTimingNone);
    if ([plist[@"v"] isKindOfClass:NSString.class]) line.voice = plist[@"v"];
    line.backing = lineFromPlist(plist[@"b"], depth + 1);
    line.pronunciation = lineFromPlist(plist[@"p"], depth + 1);
    if ([plist[@"tr"] isKindOfClass:NSString.class]) line.translation = plist[@"tr"];
    line.translationMade = numberIn(plist[@"tm"]).boolValue;
    if ([plist[@"g"] isKindOfClass:NSString.class]) line.givenText = plist[@"g"];
    line.chorus = numberIn(plist[@"c"]).integerValue;
    return line;
}

NSArray *SGKaraokeLinesPlist(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray *plist = [NSMutableArray arrayWithCapacity:lines.count];
    for (SGKaraokeLine *line in lines) [plist addObject:lineInPlist(line)];
    return plist;
}

NSArray<SGKaraokeLine *> *SGKaraokeLinesFromPlist(id plist) {
    if (![plist isKindOfClass:NSArray.class]) return nil;
    NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray arrayWithCapacity:[plist count]];
    for (id entry in plist) {
        SGKaraokeLine *line = lineFromPlist(entry, 0);
        if (!line) return nil;
        [lines addObject:line];
    }
    return lines;
}

// Japanese, Chinese and Korean, and the punctuation set with them. Kana and Hangul are listed as
// well as the ideographs: a line of either is written without spaces just the same.
static NSCharacterSet *unspacedScript(void) {
    static NSCharacterSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *building = [NSMutableCharacterSet new];
        [building addCharactersInRange:NSMakeRange(0x2E80, 0x160)];   // radicals, which stand in for ideographs
        [building addCharactersInRange:NSMakeRange(0x3000, 0x40)];    // CJK punctuation
        [building addCharactersInRange:NSMakeRange(0x3040, 0xC0)];    // hiragana and katakana
        [building addCharactersInRange:NSMakeRange(0x3400, 0x19C0)];  // ideographs, extension A
        [building addCharactersInRange:NSMakeRange(0x4E00, 0x5200)];  // ideographs
        [building addCharactersInRange:NSMakeRange(0xAC00, 0x2BA4)];  // hangul syllables
        [building addCharactersInRange:NSMakeRange(0xF900, 0x200)];   // compatibility ideographs
        [building addCharactersInRange:NSMakeRange(0xFF66, 0x38)];    // halfwidth katakana
        set = [building copy];
    });
    return set;
}

BOOL SGKaraokeUnspacedScript(NSString *text) {
    return text.length && [text rangeOfCharacterFromSet:unspacedScript()].location != NSNotFound;
}

@implementation SGKaraokePiece
@end

SGKaraokeLine *SGKaraokePieceLine(NSArray<SGKaraokePiece *> *pieces, NSInteger start, NSInteger end) {
    NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
    SGKaraokeWord *open = nil;   // the word the next piece runs on into
    SGKaraokePiece *before = nil;   // the first piece of that word
    BOOL spaced = YES;           // a space has gone by, so the next word is not joined to the last
    for (SGKaraokePiece *piece in pieces) {
        if (piece.spaceBefore) {
            open = nil;
            spaced = YES;
        }
        // A source times a Chinese or Japanese syllable a piece at a time and never spaces them, so
        // running them together would light a line up whole instead of sweeping it.
        BOOL unspaced = SGKaraokeUnspacedScript(piece.text);
        if (piece.text.length && open && !unspaced) {
            open.pieces = [open.pieces ?: @[before] arrayByAddingObject:piece];
            open.text = [open.text stringByAppendingString:piece.text];
            open.end = MAX(open.end, piece.end);
        } else if (piece.text.length) {
            SGKaraokeWord *word = [SGKaraokeWord new];
            word.text = piece.text;
            word.start = piece.start;
            word.end = piece.end;
            word.joined = !spaced;
            [words addObject:word];
            open = unspaced ? nil : word;
            before = piece;
            spaced = NO;
        }
        if (!piece.text.length || piece.spaceAfter) {
            open = nil;
            spaced = YES;
        }
    }
    if (!words.count) return nil;
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = words;
    line.start = start;
    line.end = MAX(end, words.lastObject.end);
    return line;
}

// Thai, Lao, Burmese and Khmer, which leave no space between words either, but whose syllables are a
// letter with marks around it: they are split where the system's dictionary finds a word, not a
// character at a time.
static NSCharacterSet *dictionaryScripts(void) {
    static NSCharacterSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *building = [NSMutableCharacterSet new];
        [building addCharactersInRange:NSMakeRange(0x0E00, 0x100)];   // Thai and Lao
        [building addCharactersInRange:NSMakeRange(0x1000, 0xA0)];    // Myanmar
        [building addCharactersInRange:NSMakeRange(0x1780, 0x80)];    // Khmer
        set = [building copy];
    });
    return set;
}

static BOOL dictionaryScript(NSString *text) {
    return [text rangeOfCharacterFromSet:dictionaryScripts()].location != NSNotFound;
}

BOOL SGKaraokeWrapsBetweenPieces(NSString *text) {
    static NSCharacterSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *building = [unspacedScript() mutableCopy];
        [building removeCharactersInRange:NSMakeRange(0xAC00, 0x2BA4)];   // Korean spaces its words
        [building formUnionWithCharacterSet:dictionaryScripts()];
        set = [building copy];
    });
    return [text rangeOfCharacterFromSet:set].location != NSNotFound;
}

#pragma mark - spaces a source left out

// The text's letters and digits, folded, as two spellings of a line are compared, and where each is in the text.
static NSString *lettersAt(NSString *text, NSMutableArray<NSValue *> *places) {
    // Characters that are each a letter of their own and folded are only lowercased, if at all: ASCII, dashes, quotes and Chinese.
    NSUInteger length = text.length, count = 0;
    unichar some[256];
    if (length <= sizeof(some) / sizeof(*some)) {
        [text getCharacters:some range:NSMakeRange(0, length)];
        NSUInteger i = 0;
        for (; i < length; i++) {
            unichar c = some[i];
            BOOL plain = c < 0x80, han = c >= 0x4E00 && c <= 0x9FA5;
            if (!plain && !han && !(c >= 0x2010 && c <= 0x2027)) break;
            if (plain && c >= 'A' && c <= 'Z') c += 'a' - 'A';
            else if (!han && !(plain && ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')))) continue;
            if (places) [places addObject:[NSValue valueWithRange:NSMakeRange(i, 1)]];
            some[count++] = c;
        }
        if (i == length) return [NSString stringWithCharacters:some length:count];
        [places removeAllObjects];
    }
    NSMutableString *letters = [NSMutableString string];
    NSCharacterSet *kept = NSCharacterSet.alphanumericCharacterSet;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *letter, NSRange range, NSRange around, BOOL *stop) {
        if ([letter rangeOfCharacterFromSet:kept].location != 0) return;
        NSString *folded = [letter stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil];
        // One place a character of the letters, as a folded letter can be two.
        for (NSUInteger i = 0; i < folded.length; i++) [places addObject:[NSValue valueWithRange:range]];
        [letters appendString:folded];
    }];
    return letters;
}

// The characters between the letter before `at` and that letter.
static NSString *between(NSString *text, NSArray<NSValue *> *places, NSUInteger at) {
    NSUInteger from = NSMaxRange(places[at - 1].rangeValue), to = places[at].rangeValue.location;
    return to > from ? [text substringWithRange:NSMakeRange(from, to - from)] : @"";
}

// Where in `mine`, the characters between two letters, the space goes that `theirs` has there; NSNotFound for nowhere. It goes after
// what closes the word before. A hyphen is the source's own way to write the two, and an apostrophe the start of an ending ('m), but
// where the other text has it before the space.
static NSUInteger spaceIn(NSString *mine, NSString *theirs) {
    static NSCharacterSet *closing, *opening, *apostrophes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        closing = [NSCharacterSet characterSetWithCharactersInString:@",.!?;:)]}\u2026\u201D\u3001\u3002\uFF0C"];
        opening = [NSCharacterSet characterSetWithCharactersInString:@"([{\u201C"];
        apostrophes = [NSCharacterSet characterSetWithCharactersInString:@"'\u2019\u2018"];
    });
    NSUInteger space = [theirs rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location;
    BOOL ends = [[theirs substringToIndex:space] rangeOfCharacterFromSet:apostrophes].location != NSNotFound;
    NSUInteger at = 0;
    while (at < mine.length) {
        unichar c = [mine characterAtIndex:at];
        if (![closing characterIsMember:c] && !(ends && [apostrophes characterIsMember:c])) break;
        at++;
    }
    for (NSUInteger i = at; i < mine.length; i++) if (![opening characterIsMember:[mine characterAtIndex:i]]) return NSNotFound;
    return at;
}

// The word parted at these places in its text, each with its time.
static NSArray<SGKaraokeWord *> *parted(SGKaraokeWord *word, NSArray<NSNumber *> *cuts, NSArray<NSNumber *> *times) {
    NSMutableArray<SGKaraokeWord *> *parts = [NSMutableArray array];
    for (NSUInteger i = 0; i <= cuts.count; i++) {
        NSUInteger from = i ? cuts[i - 1].unsignedIntegerValue : 0, to = i < cuts.count ? cuts[i].unsignedIntegerValue : word.text.length;
        SGKaraokeWord *part = [SGKaraokeWord new];
        part.text = [word.text substringWithRange:NSMakeRange(from, to - from)];
        part.joined = !i && word.joined;
        part.start = i ? times[i - 1].integerValue : word.start;
        part.end = i < cuts.count ? times[i].integerValue : word.end;
        NSMutableArray<SGKaraokePiece *> *own = [NSMutableArray array];
        NSUInteger at = 0;
        NSInteger end = 0;
        for (SGKaraokePiece *piece in word.pieces) {
            if (at >= from && at < to) {
                [own addObject:piece];
                end = MAX(end, piece.end);
            }
            at += piece.text.length;
        }
        // A pause between two pieces is no part of the word before it.
        if (own.count) part.end = MAX(MIN(end, part.end), part.start);
        if (own.count > 1) part.pieces = own;
        [parts addObject:part];
    }
    return parts;
}

// The line with the spaces of `text`, which has the same letters; nil when it has them all.
static SGKaraokeLine *spacedLine(SGKaraokeLine *line, NSString *text, BOOL whole) {
    if ([SGKaraokeLineText(line) isEqualToString:text]) return nil;   // mostly none is missing
    NSMutableArray<NSValue *> *theirs = [NSMutableArray array];
    lettersAt(text, theirs);
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
    BOOL changed = NO;
    NSUInteger letters = 0;   // those of the words before
    for (SGKaraokeWord *word in line.words) {
        NSMutableArray<NSValue *> *places = [NSMutableArray array];
        lettersAt(word.text, places);
        NSMutableArray<NSNumber *> *cuts = [NSMutableArray array], *times = [NSMutableArray array];
        for (NSUInteger i = 1; i < places.count && (whole || word.pieces) && !SGKaraokeWrapsBetweenPieces(word.text); i++) {
            NSString *gap = between(text, theirs, letters + i);
            if ([gap rangeOfCharacterFromSet:space].location == NSNotFound) continue;
            NSUInteger cut = spaceIn(between(word.text, places, i), gap);
            if (cut == NSNotFound) continue;
            cut += NSMaxRange(places[i - 1].rangeValue);
            NSInteger time = word.start + (word.end - word.start) * (NSInteger)i / (NSInteger)places.count;
            if (word.pieces) {
                NSUInteger at = 0;
                SGKaraokePiece *starts = nil;
                for (SGKaraokePiece *piece in word.pieces) {
                    if (at == cut) starts = piece;
                    at += piece.text.length;
                }
                if (!starts) continue;
                time = starts.start;
            }
            [cuts addObject:@(cut)];
            [times addObject:@(time)];
        }
        if (cuts.count) {
            [words addObjectsFromArray:parted(word, cuts, times)];
            changed = YES;
        } else {
            [words addObject:word];
        }
        letters += places.count;
    }
    if (!changed) return nil;
    SGKaraokeLine *copy = [line copy];
    copy.words = words;
    // A translation made for the line before is still its own.
    copy.givenText = line.givenText ?: SGKaraokeLineText(line);
    return copy;
}

NSArray<SGKaraokeLine *> *SGKaraokeSpacedLines(NSArray<SGKaraokeLine *> *lines, NSArray<NSString *> *texts, BOOL whole) {
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *byLetters = [NSMutableDictionary dictionary];
    for (NSString *text in texts) {
        NSString *letters = lettersAt(text, nil);
        if (!letters.length) continue;
        NSMutableArray<NSString *> *same = byLetters[letters] ?: (byLetters[letters] = [NSMutableArray array]);
        [same addObject:text];
    }
    NSMutableDictionary<NSString *, NSNumber *> *sung = [NSMutableDictionary dictionary];
    // A line sung again goes with the text's own turn of it.
    SGKaraokeLine *(^spaced)(SGKaraokeLine *) = ^SGKaraokeLine *(SGKaraokeLine *line) {
        NSString *letters = line ? lettersAt(SGKaraokeLineText(line), nil) : @"";
        NSArray<NSString *> *same = byLetters[letters];
        if (!same) return nil;
        NSUInteger turn = sung[letters].unsignedIntegerValue;
        sung[letters] = @(turn + 1);
        return spacedLine(line, same[MIN(turn, same.count - 1)], whole);
    };
    NSMutableArray<SGKaraokeLine *> *all = nil;
    for (NSUInteger i = 0; i < lines.count; i++) {
        SGKaraokeLine *own = spaced(lines[i]), *backing = spaced(lines[i].backing);
        if (!own && !backing) continue;
        if (!all) all = [lines mutableCopy];
        SGKaraokeLine *copy = own ?: [lines[i] copy];
        if (backing) copy.backing = backing;
        all[i] = copy;
    }
    return all;
}

void SGKaraokeAlignVoices(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray<NSString *> *heard = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) {
        if (!line.voice.length || [heard containsObject:line.voice]) continue;
        [heard addObject:line.voice];
    }
    if (heard.count < 2) return;   // one voice, or none named: every line leads, as it already does
    NSString *trailing = heard[1];
    for (SGKaraokeLine *line in lines) {
        line.align = [line.voice isEqualToString:trailing] ? SGKaraokeAlignTrailing : SGKaraokeAlignLeading;
        line.backing.align = line.align;
    }
}

#pragma mark - estimating the words inside a line

static NSUInteger lettersIn(NSString *text) {
    __block NSUInteger count = 0;
    NSCharacterSet *letters = NSCharacterSet.alphanumericCharacterSet, *unspaced = unspacedScript();
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *piece, NSRange a, NSRange b, BOOL *stop) {
        if ([unspaced characterIsMember:[piece characterAtIndex:0]]) count += kSyllableLetters;
        else if ([letters characterIsMember:[piece characterAtIndex:0]]) count++;
    }];
    return count;
}

static void appendPiece(NSMutableArray<SGKaraokeWord *> *pieces, NSString *text) {
    if (!text.length) return;
    SGKaraokeWord *word = [SGKaraokeWord new];
    word.text = text;
    [pieces addObject:word];
}

// A token cut at the start of every word the system finds in it, so the pieces still make up the
// whole token: whatever comes between two words stays with the first, whatever comes before the
// first word with it.
static void appendWords(NSMutableArray<SGKaraokeWord *> *pieces, NSString *token) {
    NSMutableArray<NSNumber *> *cuts = [NSMutableArray arrayWithObject:@0];
    __block BOOL first = YES;
    [token enumerateSubstringsInRange:NSMakeRange(0, token.length)
                              options:NSStringEnumerationByWords | NSStringEnumerationSubstringNotRequired
                           usingBlock:^(NSString *word, NSRange range, NSRange enclosing, BOOL *stop) {
        if (!first && range.location > cuts.lastObject.unsignedIntegerValue) [cuts addObject:@(range.location)];
        first = NO;
    }];
    [cuts addObject:@(token.length)];
    for (NSUInteger i = 0; i + 1 < cuts.count; i++) {
        NSUInteger from = cuts[i].unsignedIntegerValue;
        appendPiece(pieces, [token substringWithRange:NSMakeRange(from, cuts[i + 1].unsignedIntegerValue - from)]);
    }
}

// The line split into what the sweep lights one at a time: words where the script spaces them, a
// syllable at a time where it does not, so a Japanese line sweeps instead of lighting up whole, and
// the dictionary's words in Thai and its neighbors, so a long line wraps between them.
// Everything a token holds past its first piece is joined to the one before it.
static NSArray<SGKaraokeWord *> *piecesOf(NSString *line) {
    NSMutableArray<SGKaraokeWord *> *pieces = [NSMutableArray array];
    for (NSString *token in [line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if (!token.length) continue;
        NSUInteger first = pieces.count;
        if (!SGKaraokeUnspacedScript(token)) {
            if (dictionaryScript(token)) appendWords(pieces, token);
            else appendPiece(pieces, token);
        } else {
            // Latin letters or digits caught between two syllables stay together as one piece.
            NSMutableString *run = [NSMutableString string];
            NSCharacterSet *unspaced = unspacedScript();
            [token enumerateSubstringsInRange:NSMakeRange(0, token.length)
                                      options:NSStringEnumerationByComposedCharacterSequences
                                   usingBlock:^(NSString *piece, NSRange a, NSRange b, BOOL *stop) {
                if (![unspaced characterIsMember:[piece characterAtIndex:0]]) {
                    [run appendString:piece];
                    return;
                }
                appendPiece(pieces, [run copy]);
                [run setString:@""];
                appendPiece(pieces, piece);
            }];
            appendPiece(pieces, [run copy]);
        }
        for (NSUInteger i = first + 1; i < pieces.count; i++) pieces[i].joined = YES;
    }
    return pieces;
}

static BOOL isBreak(NSString *text) {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return trimmed.length == 0 || [trimmed isEqualToString:@"♪"];
}

// gap is the time to the next line, 0 for the last one.
static SGKaraokeLine *timedLine(NSString *text, NSInteger start, NSInteger gap) {
    NSArray<SGKaraokeWord *> *words = piecesOf(text);
    NSUInteger weight = 0, letters = 0;
    for (SGKaraokeWord *word in words) {
        NSUInteger count = lettersIn(word.text);
        letters += count;
        weight += count + kWordWeight;
    }
    NSInteger estimate = kLineBaseMs + (NSInteger)letters * kMsPerLetter;
    NSInteger sung = estimate;
    if (gap > 0) {
        sung = MAX((NSInteger)(gap * kMinGapShare), estimate);
        sung = MIN(sung, (NSInteger)(estimate * kMaxStretch));
        sung = MIN(sung, gap);
    }

    double at = start;
    for (SGKaraokeWord *word in words) {
        word.start = (NSInteger)at;
        at += weight ? (double)sung * (lettersIn(word.text) + kWordWeight) / weight : 0;
        word.end = (NSInteger)at;
    }
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = words;
    line.start = start;
    line.end = start + sung;
    line.timing = SGKaraokeTimingLine;
    return line;
}

NSArray<SGKaraokeLine *> *SGKaraokeEstimatedLines(NSArray<NSNumber *> *starts, NSArray<NSString *> *texts) {
    // A line listed out of time order is given the gap to the line sung after it, not the one listed after
    // it. The lines stay in the order they were listed: a source pairs them up with its own by position, and
    // the lines are put in time order where they are kept (SGKaraokeInTimeOrder).
    NSUInteger count = MIN(texts.count, starts.count);
    NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        if (isBreak(texts[i])) continue;
        NSInteger start = starts[i].integerValue, gap = 0;
        for (NSUInteger j = 0; j < count; j++) {   // ponytail: quadratic, a song's few hundred lines at most
            NSInteger after = starts[j].integerValue - start;
            if (after > 0 && (!gap || after < gap)) gap = after;
        }
        [lines addObject:timedLine(texts[i], start, gap)];
    }
    return lines.count ? lines : nil;
}

NSArray<SGKaraokeLine *> *SGKaraokeStaticLines(NSArray<NSString *> *texts) {
    NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray array];
    for (NSString *text in texts) {
        if (![text isKindOfClass:NSString.class] || isBreak(text)) continue;
        NSArray<SGKaraokeWord *> *words = piecesOf(text);
        if (!words.count) continue;
        SGKaraokeLine *line = [SGKaraokeLine new];
        line.words = words;
        line.timing = SGKaraokeTimingNone;
        [lines addObject:line];
    }
    return lines.count ? lines : nil;
}

NSArray<SGKaraokeLine *> *SGKaraokeLinesUntimed(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray<SGKaraokeLine *> *untimed = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) {
        SGKaraokeLine *plain = SGKaraokeStaticLines(@[SGKaraokeLineText(line)]).firstObject;
        if (!plain) continue;
        plain.translation = line.translation;
        plain.translationMade = line.translationMade;
        [untimed addObject:plain];
    }
    return untimed.count ? untimed : nil;
}

SGKaraokeTiming SGKaraokeLinesTiming(NSArray<SGKaraokeLine *> *lines) {
    SGKaraokeTiming finest = SGKaraokeTimingNone;
    for (SGKaraokeLine *line in lines) finest = MIN(finest, line.timing);
    return finest;
}

// Some sources list a line out of its place in time: a chorus written once with its repeats after it,
// or one voice's lines listed after the other's. Everything that reads lines takes them in time order.
NSArray<SGKaraokeLine *> *SGKaraokeInTimeOrder(NSArray<SGKaraokeLine *> *lines) {
    for (NSUInteger i = 1; i < lines.count; i++) {
        if (lines[i].start >= lines[i - 1].start) continue;
        return [lines sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(SGKaraokeLine *a, SGKaraokeLine *b) {
            return a.start < b.start ? NSOrderedAscending : a.start > b.start ? NSOrderedDescending : NSOrderedSame;
        }];
    }
    return lines;
}

BOOL SGKaraokeHasTranslations(NSArray<SGKaraokeLine *> *lines) {
    for (SGKaraokeLine *line in lines) {
        if (line.translation.length) return YES;
    }
    return NO;
}

NSString *SGLanguageBase(NSString *tag) {
    NSString *base = [tag componentsSeparatedByString:@"-"].firstObject.lowercaseString;
    return [base isEqualToString:@"yue"] ? @"zh" : base;
}

// Chinese by its script alone: Chinese characters for most of its letters, and no Japanese or Korean ones.
static BOOL readsChinese(NSString *text) {
    NSUInteger han = 0, letters = 0;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if ((c >= 0x3041 && c <= 0x30FA) || (c >= 0xAC00 && c <= 0xD7A3)) return NO;
        han += c >= 0x3400 && c <= 0x9FFF;
        letters += [NSCharacterSet.letterCharacterSet characterIsMember:c];
    }
    return han * 2 > letters;
}

// Fewer characters than this say too little: a wrong guess would hide every translation of the song.
static const NSUInteger kTellsLanguage = 200;

void SGKaraokeDropForeignTranslations(NSArray<SGKaraokeLine *> *lines) {
    NSMutableString *text = [NSMutableString string];
    for (SGKaraokeLine *line in lines) {
        if (line.translation.length && !line.translationMade && text.length < 1000) [text appendFormat:@"%@\n", line.translation];
    }
    if (!text.length) return;
    NSMutableSet<NSString *> *own = [NSMutableSet set];
    for (NSString *tag in NSLocale.preferredLanguages) [own addObject:SGLanguageBase(tag)];
    if (!readsChinese(text) || [own containsObject:@"zh"] || [own containsObject:@"ja"]) {
        if (text.length < kTellsLanguage) return;
        NSString *language = CFBridgingRelease(CFStringTokenizerCopyBestStringLanguage((__bridge CFStringRef)text, CFRangeMake(0, (CFIndex)text.length)));
        if (!language || [own containsObject:SGLanguageBase(language)]) return;
    }
    for (SGKaraokeLine *line in lines) {
        if (!line.translationMade) line.translation = nil;
    }
}

NSArray<SGKaraokeLine *> *SGKaraokeLinesTakingWords(NSArray<SGKaraokeLine *> *lines, NSArray<SGKaraokeLine *> *from, NSArray<SGKaraokeLine *> *to) {
    // A copy of a line shares its words, so they tell which line it was copied from.
    NSMapTable<NSArray<SGKaraokeWord *> *, SGKaraokeLine *> *taking = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality | NSPointerFunctionsStrongMemory
                                                                                            valueOptions:NSPointerFunctionsStrongMemory];
    void (^note)(SGKaraokeLine *, SGKaraokeLine *) = ^(SGKaraokeLine *was, SGKaraokeLine *is) {
        if (was.words && is.words && was.words != is.words) [taking setObject:is forKey:was.words];
    };
    for (NSUInteger i = 0; i < MIN(from.count, to.count); i++) {
        note(from[i], to[i]);
        note(from[i].backing, to[i].backing);
    }
    NSMutableArray<SGKaraokeLine *> *taken = nil;
    for (NSUInteger i = 0; i < lines.count; i++) {
        SGKaraokeLine *own = [taking objectForKey:lines[i].words];
        SGKaraokeLine *backing = lines[i].backing ? [taking objectForKey:lines[i].backing.words] : nil;
        if (!own && !backing) continue;
        if (!taken) taken = [lines mutableCopy];
        SGKaraokeLine *copy = [lines[i] copy];
        if (own) {
            copy.words = own.words;
            copy.givenText = own.givenText;
        }
        if (backing) {
            copy.backing = [copy.backing copy];
            copy.backing.words = backing.words;
        }
        taken[i] = copy;
    }
    return taken;
}

BOOL SGKaraokeOnlyWordsDiffer(NSArray<SGKaraokeLine *> *a, NSArray<SGKaraokeLine *> *b) {
    if (a.count != b.count || SGKaraokeLinesTiming(a) != SGKaraokeLinesTiming(b)) return NO;
    BOOL (^differ)(SGKaraokeLine *, SGKaraokeLine *) = ^BOOL(SGKaraokeLine *x, SGKaraokeLine *y) {
        return x.words != y.words && ![SGKaraokeLineText(x) isEqualToString:SGKaraokeLineText(y)];
    };
    BOOL found = NO;
    for (NSUInteger i = 0; i < a.count; i++) {
        if (a[i].start != b[i].start) return NO;
        found = found || differ(a[i], b[i]) || differ(a[i].backing, b[i].backing);
    }
    return found;
}
