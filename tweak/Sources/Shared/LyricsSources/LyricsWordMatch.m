// The words a source stars out (f**k, ****), taken from the same place in another source's lyrics. The two songs are
// laid against each other word by word, and a starred word takes the one opposite it only when that fits the letters
// that show and stands between the same words. Nothing is guessed: a word no source has there stays starred.
//
// Measured on 2026-12-23 over 26 explicit songs: Apple's lyrics (BiniLyrics, Unison) star some words on half of them,
// NetEase, QQ Music and KuGou on most, PetitLyrics on a few, Musixmatch and LRCLIB on none; 97 % of BiniLyrics' could
// be filled. Known words starred out on purpose, over three rounds, came back as another word in 1 of 3186 with letters
// showing and in 118 of 3159 (4 %) with none, most of those the same word spelled another way.
//
// A **** stays when the word right beside it is written another way in the other source, though the rest of the line
// agrees (samePlace). Taking the word there too filled 20 more of the known ones, 5 of them with another word.
//
// Words are measured and cut in letters as they are read (letterAt), never in unichars, so an accent written apart
// from its letter, ß or a ligature is one letter in both. Two words with another number of them do not fit.
//
// Some LRCLIB copies have a dash for the word, with its ending or without (–ed, –). A dash can as well be a pause, so
// it counts only in a song that also has a dash no pause leaves behind (dashesIn), and then as **** does. Of 36 songs'
// LRCLIB copies looked at on 2026-12-24, four had copies with words dashed out, by an en dash or a hyphen. The em dash (one
// song) and two hyphens (one) were punctuation. Copies of one of the four had lone dashes only, and stay as they are.
//
// Which sources are asked, and when, is LyricsWords.m's.
#import <NaturalLanguage/NaturalLanguage.h>
#import <simd/simd.h>
#import "LyricsSources.h"

// Two sources time the same line up to a few seconds apart. Past this it is another turn of a chorus.
static const NSInteger kFarMs = 8000;
// Two songs' words multiplied: about ten times the longest rap's. A reply past it is no song, and is not laid out.
static const NSUInteger kMostCells = 1 << 25;

typedef struct {
    uint32_t word, stem;   // numbers of the folded word and of its first four letters, 0 for no stem
    uint32_t row, count;   // how many letters it has
    int32_t start;         // the line's, in ms, -1 when it has none
    NSRange range;         // in the row's text
    BOOL masked, leads;    // starred out; the first word of its row
    BOOL dash;             // starred out with a dash
    BOOL spelled;          // letters alone, as a word that can fill a starred one is
} SGToken;

// A song as its rows, a line's backing vocals a row after the line's own, and the words in them.
@interface SGWordSheet : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *rows;
@property (nonatomic, strong) NSMutableData *tokens;
@property (nonatomic, strong) NSMutableArray<NSArray<NSString *> *> *letters;   // each word's, folded
@property (nonatomic) NSUInteger masked;
@property (nonatomic) BOOL single;   // each Chinese or Japanese letter is a word, compared in its simplified form
@end

@implementation SGWordSheet
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _rows = [NSMutableArray array];
    _tokens = [NSMutableData data];
    _letters = [NSMutableArray array];
    return self;
}
- (const SGToken *)words { return _tokens.bytes; }
- (NSUInteger)count { return _tokens.length / sizeof(SGToken); }
@end

// Of a script or the punctuation most lyrics are in, and no accent: two side by side are two letters.
static BOOL standsAlone(unichar c) {
    return c < 0x80 || (c >= 0xC0 && c < 0x250) || (c >= 0x2010 && c < 0x2028) || (c >= 0x3041 && c < 0x3097) || (c >= 0x30A1 && c < 0x30FB)
        || (c >= 0x4E00 && c < 0xA000) || (c >= 0xAC00 && c < 0xD7A4);
}

// The letter at `i` with the accents written after it.
static NSRange letterAt(NSString *text, NSUInteger i) {
    BOOL plain = standsAlone([text characterAtIndex:i]) && (i + 1 == text.length || standsAlone([text characterAtIndex:i + 1]));
    return plain ? NSMakeRange(i, 1) : [text rangeOfComposedCharacterSequenceAtIndex:i];
}

static BOOL isStar(NSString *letter) {
    return [letter isEqualToString:@"*"] || [letter isEqualToString:@"\uFF0A"];
}

static BOOL isDash(NSString *letter) {
    return [letter isEqualToString:@"\u2013"] || [letter isEqualToString:@"-"];
}

static BOOL isApostrophe(NSString *letter) {
    return [letter isEqualToString:@"'"] || [letter isEqualToString:@"\u2019"];
}

static NSCharacterSet *lettersAndDigits(void) {
    return NSCharacterSet.alphanumericCharacterSet;
}

// Of a folded letter, which is empty for an accent alone and two characters for ß.
static BOOL isLetter(NSString *letter) {
    static NSCharacterSet *others;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ others = NSCharacterSet.letterCharacterSet.invertedSet; });
    return letter.length && [letter rangeOfCharacterFromSet:others].location == NSNotFound;
}

// Whether the letter is part of a word. A star with an accent on it is: it hides nothing, but cuts no word in two.
static BOOL inWord(NSString *letter) {
    unichar c = [letter characterAtIndex:0];
    if (isStar(letter) || isApostrophe(letter) || c == '*') return YES;
    UTF32Char whole = letter.length > 1 && CFStringIsSurrogateHighCharacter(c) ? CFStringGetLongCharacterForSurrogatePair(c, [letter characterAtIndex:1]) : c;
    return [lettersAndDigits() longCharacterIsMember:whole];
}

// Of a script written without spaces: kana, Han and its repetition mark.
static BOOL isIdeograph(NSString *letter) {
    unichar c = [letter characterAtIndex:0];
    return c == 0x3005 || (c >= 0x3040 && c < 0x3100) || (c >= 0x3400 && c < 0xA000) || (c >= 0xF900 && c < 0xFB00);
}

// The letters of a word without its apostrophes, as they are written.
static NSArray<NSString *> *lettersOf(NSString *word) {
    NSMutableArray<NSString *> *letters = [NSMutableArray arrayWithCapacity:word.length];
    for (NSUInteger i = 0; i < word.length;) {
        NSRange range = letterAt(word, i);
        NSString *letter = [word substringWithRange:range];
        if (!isApostrophe(letter)) [letters addObject:letter];
        i = NSMaxRange(range);
    }
    return letters;
}

// A letter as two sources are compared by: small, without accents, a star as *. An accented star stays as it is.
static NSString *folded(NSString *letter) {
    if (isStar(letter)) return @"*";
    NSString *bare = [letter stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil];
    return [bare isEqualToString:@"*"] ? letter : bare;
}

// What the functions above say of a Latin letter, a digit or a mark, worked out once.
typedef struct {
    __unsafe_unretained NSString *folded;
    unichar characters[2];   // the folded one's
    uint8_t length;
    BOOL inWord, star, apostrophe, letter;   // `letter` is of the folded one
} SGKnownLetter;

enum { kLatinEnd = 0x250, kMarks = 0x2010, kMarksEnd = 0x2028 };

// NULL for a letter that is none of those.
static const SGKnownLetter *knownLetter(unichar c) {
    static SGKnownLetter known[kLatinEnd + kMarksEnd - kMarks];
    static NSMutableArray<NSString *> *kept;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kept = [NSMutableArray array];
        for (NSUInteger i = 0; i < sizeof known / sizeof *known; i++) {
            unichar each = (unichar)(i < kLatinEnd ? i : i - kLatinEnd + kMarks);
            NSString *letter = [NSString stringWithCharacters:&each length:1], *bare = folded(letter);
            [kept addObject:bare];
            known[i] = (SGKnownLetter){bare, {0}, (uint8_t)bare.length, inWord(letter), isStar(bare), isApostrophe(letter), isLetter(bare)};
            [bare getCharacters:known[i].characters range:NSMakeRange(0, bare.length)];
        }
    });
    return c < kLatinEnd ? &known[c] : c >= kMarks && c < kMarksEnd ? &known[kLatinEnd + c - kMarks] : NULL;
}

static BOOL hasEither(NSString *text, unichar a, unichar b) {
    CFIndex length = (CFIndex)text.length;
    CFStringInlineBuffer buffer;
    CFStringInitInlineBuffer((__bridge CFStringRef)text, &buffer, CFRangeMake(0, length));
    for (CFIndex i = 0; i < length; i++) {
        unichar c = CFStringGetCharacterFromInlineBuffer(&buffer, i);
        if (c == a || c == b) return YES;
    }
    return NO;
}

// The dashes in the text that can stand for a whole word: one with nothing before it but a space or an opening mark,
// and after it at most the word's ending (the match's first group) and closing marks. A cut-off word (I–), a hyphen and
// a dash before another word (–and) are none.
static NSArray<NSTextCheckingResult *> *dashesIn(NSString *text) {
    static NSRegularExpression *dash;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dash = [NSRegularExpression regularExpressionWithPattern:@"(?<![^\\s(\\[\"\u201C])[\u2013-](ed|s|['\u2019]s|in['\u2019])?(?=[,.!?;:)\\]\"\u201D\u2026]*(?:\\s|$))"
                                                         options:NSRegularExpressionCaseInsensitive error:nil];
    });
    if (!hasEither(text, 0x2013, '-')) return @[];
    return [dash matchesInString:text options:0 range:NSMakeRange(0, text.length)];
}

// Whether dashes stand for words in the song: one keeps a word's ending, or has a comma right after it. A pause does
// neither. A song with nothing but dashes alone is taken to pause.
static BOOL dashesHideWords(NSArray<NSString *> *texts) {
    for (NSString *text in texts) {
        for (NSTextCheckingResult *dash in dashesIn(text)) {
            NSUInteger end = NSMaxRange(dash.range);
            if (dash.range.length > 1 || (end < text.length && [text characterAtIndex:end] == ',')) return YES;
        }
    }
    return NO;
}

// Two stars or more in a word, or one between two letters. A single star at a word's end marks a footnote, and stars
// at both ends set a word apart (*hums*).
static BOOL isMasked(NSArray<NSString *> *letters) {
    NSUInteger count = letters.count, stars = 0;
    for (NSString *letter in letters) stars += isStar(letter);
    if (!stars || count < 2) return NO;
    if (stars < count && isStar(letters.firstObject) && isStar(letters.lastObject)) return NO;
    for (NSUInteger i = 0; i + 1 < count; i++) {
        if (!isStar(letters[i])) continue;
        if (isStar(letters[i + 1]) || (i && isLetter(letters[i - 1]) && isLetter(letters[i + 1]))) return YES;
    }
    return NO;
}

static uint32_t numberOf(NSString *word, NSMutableDictionary<NSString *, NSNumber *> *numbers) {
    NSNumber *number = numbers[word];
    if (!number) numbers[word] = number = @(numbers.count + 1);
    return number.unsignedIntValue;
}

// `numbers` is shared by the two songs compared, so the same word has the same number in both. `dashes`: they stand for
// words in this song.
static void addRow(SGWordSheet *sheet, NSString *text, NSInteger start, BOOL dashes, NSMutableDictionary<NSString *, NSNumber *> *numbers) {
    uint32_t row = (uint32_t)sheet.rows.count;
    [sheet.rows addObject:text];
    BOOL leads = YES;
    NSMutableDictionary<NSNumber *, NSNumber *> *hiding = [NSMutableDictionary dictionary];   // each dash's place, to its token's length
    if (dashes) for (NSTextCheckingResult *each in dashesIn(text)) hiding[@(each.range.location)] = @(each.range.length);
    NSUInteger length = text.length;
    // The row's characters, and after them a word's folded ones, of which a known letter has two at most.
    NSMutableData *characters = [NSMutableData dataWithLength:3 * length * sizeof(unichar)];
    unichar *of = characters.mutableBytes, *said = of + length;
    [text getCharacters:of range:NSMakeRange(0, length)];
    NSRange (^letterOf)(NSUInteger) = ^NSRange(NSUInteger i) {
        BOOL alone = standsAlone(of[i]) && (i + 1 == length || standsAlone(of[i + 1]));
        return alone ? NSMakeRange(i, 1) : [text rangeOfComposedCharacterSequenceAtIndex:i];
    };
    for (NSUInteger i = 0; i < length;) {
        NSUInteger from = i;
        NSRange letter = letterOf(i);
        NSUInteger dash = hiding[@(i)].unsignedIntegerValue;
        i += dash;
        // Of letters known alone, with no star.
        BOOL plain = !dash;
        while (!dash) {
            const SGKnownLetter *known = letter.length == 1 ? knownLetter(of[letter.location]) : NULL;
            NSString *written = known ? nil : [text substringWithRange:letter];
            if (!(known ? known->inWord : inWord(written))) break;
            BOOL alone = !known && sheet.single && isIdeograph(written);
            if (alone && i > from) break;
            plain = plain && known && !known->star;
            i = NSMaxRange(letter);
            if (alone || i == length) break;
            letter = letterOf(i);
        }
        if (i == from) {
            i = NSMaxRange(letter);
            continue;
        }
        NSRange range = NSMakeRange(from, i - from);
        NSMutableArray<NSString *> *letters = [NSMutableArray arrayWithCapacity:range.length];
        BOOL masked = NO, spelled = YES;
        NSString *bare;
        if (plain) {
            NSUInteger count = 0;
            for (NSUInteger at = from; at < i; at++) {
                const SGKnownLetter *known = knownLetter(of[at]);
                if (known->apostrophe) continue;
                [letters addObject:known->folded];
                for (int k = 0; k < known->length; k++) said[count++] = known->characters[k];
                spelled = spelled && known->letter;
            }
            bare = [NSString stringWithCharacters:said length:count];
        } else {
            for (NSString *each in lettersOf([text substringWithRange:range])) [letters addObject:folded(each)];
            if (dash) [letters replaceObjectsInRange:NSMakeRange(0, 1) withObjectsFromArray:@[@"*", @"*", @"*", @"*"]];   // any length
            masked = isMasked(letters);
            if (!masked) [letters removeObject:@"*"];
            for (NSString *each in letters) spelled = spelled && isLetter(each);
            bare = [letters componentsJoinedByString:@""];
        }
        if (!bare.length) continue;
        if (sheet.single && isIdeograph(bare)) bare = [bare stringByApplyingTransform:@"Hant-Hans" reverse:NO] ?: bare;
        SGToken token = {numberOf(bare, numbers), bare.length >= 4 ? numberOf([bare substringToIndex:4], numbers) : 0, row, (uint32_t)letters.count, (int32_t)start, range, masked, leads, dash > 0, spelled};
        [sheet.tokens appendBytes:&token length:sizeof token];
        [sheet.letters addObject:letters];
        sheet.masked += masked;
        leads = NO;
    }
}

static SGWordSheet *sheetOfTexts(NSArray<NSString *> *texts, NSArray<NSNumber *> *starts, BOOL single, NSMutableDictionary<NSString *, NSNumber *> *numbers) {
    SGWordSheet *sheet = [SGWordSheet new];
    sheet.single = single;
    BOOL dashes = dashesHideWords(texts);
    for (NSUInteger i = 0; i < texts.count; i++) addRow(sheet, texts[i], starts ? starts[i].integerValue : -1, dashes, numbers);
    return sheet;
}

static void rowsOf(NSArray<SGKaraokeLine *> *lines, NSMutableArray<NSString *> *texts, NSMutableArray<NSNumber *> *starts) {
    for (SGKaraokeLine *line in lines) {
        for (SGKaraokeLine *row in line.backing ? @[line, line.backing] : @[line]) {
            [texts addObject:SGKaraokeLineText(row)];
            [starts addObject:line.timing != SGKaraokeTimingNone ? @(row.start) : @-1];
        }
    }
}

static SGWordSheet *sheetOf(NSArray<SGKaraokeLine *> *lines, BOOL single, NSMutableDictionary<NSString *, NSNumber *> *numbers) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    rowsOf(lines, texts, starts);
    return sheetOfTexts(texts, starts, single, numbers);
}

NSUInteger SGLyricsMaskedWords(NSArray<NSString *> *texts) {
    NSUInteger masked = 0;
    BOOL dashes = dashesHideWords(texts);
    for (NSString *text in texts) {
        if (!hasEither(text, '*', 0xFF0A) && !(dashes && dashesIn(text).count)) continue;
        SGWordSheet *sheet = [SGWordSheet new];
        addRow(sheet, text, -1, dashes, [NSMutableDictionary dictionary]);
        masked += sheet.masked;
    }
    return masked;
}

// Four stars with at most two letters after them (an 's) are Apple's mark for a word of any length.
static BOOL ofAnyLength(NSArray<NSString *> *mask) {
    NSUInteger stars = 0, count = mask.count;
    while (stars < count && [mask[stars] isEqualToString:@"*"]) stars++;
    return stars == 4 && count - stars <= 2 && [mask indexOfObject:@"*" inRange:NSMakeRange(stars, count - stars)] == NSNotFound;
}

// Whether the word, a spelled one, can be the starred one, both in folded letters: as many, with the ones that show where they show.
static BOOL fits(NSArray<NSString *> *mask, BOOL any, NSArray<NSString *> *word) {
    NSUInteger count = mask.count;
    if (any ? word.count < count - 2 : word.count != count) return NO;
    for (NSUInteger i = any ? 4 : 0; i < count; i++) {
        if (![mask[i] isEqualToString:@"*"] && ![mask[i] isEqualToString:word[word.count - count + i]]) return NO;
    }
    return YES;
}

enum { kSame = 6, kFits = 4, kNear = 2, kGap = -2, kOther = -3, kNever = -100 };

enum { kPair = 0, kSkipOurs, kSkipTheirs };

static simd_int4 four(const int32_t *from) { return *(const simd_packed_int4 *)from; }

// What a pair of our word, no starred one, and each of theirs is worth. `count` is a multiple of four here and below.
static void weigh(int32_t *pairs, const int32_t *words, const int32_t *stems, NSUInteger count, SGToken ours) {
    simd_int4 word = (int32_t)ours.word, stem = ours.stem ? (int32_t)ours.stem : -1;   // -1: no word's stem
    for (NSUInteger j = 0; j < count; j += 4) {
        simd_int4 other = simd_bitselect((simd_int4)kOther, (simd_int4)kNear, stem == four(stems + j));
        *(simd_packed_int4 *)(pairs + j) = simd_bitselect(other, (simd_int4)kSame, word == four(words + j));
    }
}

static void forbidFar(int32_t *pairs, const int32_t *starts, NSUInteger count, int32_t start) {
    for (NSUInteger j = 0; j < count; j += 4) {
        simd_int4 their = four(starts + j), far = (their >= 0) & (simd_abs((simd_int4)start - their) > (int32_t)kFarMs);
        *(simd_packed_int4 *)(pairs + j) = simd_bitselect(four(pairs + j), (simd_int4)kNever, far);
    }
}

// A row of the table from the one above: the scores in `row`, whose first is set, and the step that gave each.
static void fillRow(int32_t *row, uint8_t *steps, const int32_t *above, const int32_t *pairs, NSUInteger count) {
    simd_int4 last = row[0];
    const simd_int4 none = INT32_MIN / 2;
    for (NSUInteger j = 0; j < count; j += 4) {
        simd_int4 up = four(above + j + 1), paired = four(above + j) + four(pairs + j);
        // The best without leaving out one of theirs last, then with one to four of them left out.
        simd_int4 best = simd_max(up + kGap, paired);
        best = simd_max(best, simd_make_int4(none.x, best.xyz) + kGap);
        best = simd_max(best, simd_make_int4(none.xy, best.xy) + 2 * kGap);
        best = simd_max(best, last.wwww + kGap * simd_make_int4(1, 2, 3, 4));
        simd_int4 before = simd_make_int4(last.w, best.xyz);
        simd_int4 step = simd_bitselect(simd_bitselect((simd_int4)kSkipOurs, (simd_int4)kSkipTheirs, before > up), (simd_int4)kPair, best == paired);
        *(simd_packed_int4 *)(row + j + 1) = best;
        *(simd_packed_uchar4 *)(steps + j + 1) = simd_uchar(step);
        last = best;
    }
}

// For each word of `a`, the word of `b` opposite it in the best way to lay the two songs side by side in order, -1 for
// none. nil when the two together are too long to be songs.
static NSData *opposites(SGWordSheet *a, SGWordSheet *b) {
    NSUInteger n = a.count, m = b.count;
    if (!n || !m || n > kMostCells / m) return nil;
    const SGToken *of = a.words, *from = b.words;
    NSUInteger count = (m + 3) / 4 * 4, width = count + 1;   // the words past the end reach none before them
    NSMutableData *path = [NSMutableData dataWithLength:(n + 1) * width];
    NSMutableData *scores = [NSMutableData dataWithLength:2 * width * sizeof(int32_t)];
    // Their words, stems and starts side by side, so that four are weighed at a time.
    NSMutableData *columns = [NSMutableData dataWithLength:4 * count * sizeof(int32_t)];
    int32_t *words = columns.mutableBytes, *stems = words + count, *starts = stems + count, *pairs = starts + count;
    for (NSUInteger j = 0; j < m; j++) words[j] = (int32_t)from[j].word, stems[j] = (int32_t)from[j].stem, starts[j] = from[j].start;
    uint8_t *steps = path.mutableBytes;
    int32_t *above = scores.mutableBytes, *row = above + width;
    for (NSUInteger j = 1; j <= m; j++) {
        above[j] = (int32_t)j * kGap;
        steps[j] = kSkipTheirs;
    }
    for (NSUInteger i = 1; i <= n; i++) {
        SGToken ours = of[i - 1];
        uint8_t *step = steps + i * width;
        row[0] = (int32_t)i * kGap;
        step[0] = kSkipOurs;
        if (ours.masked) {
            NSArray<NSString *> *mask = a.letters[i - 1];
            BOOL any = ofAnyLength(mask);
            for (NSUInteger j = 0; j < m; j++) {
                BOOL fit = !from[j].masked && from[j].spelled && (any || from[j].count == ours.count) && fits(mask, any, b.letters[j]);
                pairs[j] = ours.word == from[j].word ? kNear : fit ? kFits : kNever;
            }
        } else {
            weigh(pairs, words, stems, count, ours);
        }
        if (ours.start >= 0) forbidFar(pairs, starts, count, ours.start);
        fillRow(row, step, above, pairs, count);
        int32_t *spare = above;
        above = row;
        row = spare;
    }
    NSMutableData *found = [NSMutableData dataWithLength:n * sizeof(int32_t)];
    int32_t *opposite = found.mutableBytes;
    memset(opposite, 0xFF, found.length);
    for (NSUInteger i = n, j = m; i && j;) {
        uint8_t step = steps[i * width + j];
        if (step == kPair) opposite[--i] = (int32_t)--j;
        else if (step == kSkipOurs) i--;
        else j--;
    }
    return found;
}

// Whether the words around ours at `i` and theirs at `j` say it is the same place: the nearest one either side that is
// not starred itself is the same word in both, or the song ends there. With a letter of the word showing, one side
// and another word close by will do.
static BOOL samePlace(SGWordSheet *a, SGWordSheet *b, const int32_t *opposite, NSInteger i, NSInteger j, BOOL letters) {
    const SGToken *of = a.words, *from = b.words;
    NSInteger n = (NSInteger)a.count, m = (NSInteger)b.count;
    BOOL (^same)(NSInteger, NSInteger) = ^BOOL(NSInteger x, NSInteger y) {
        return x >= 0 && x < n && y >= 0 && y < m && opposite[x] == y && !of[x].masked && !from[y].masked
            && (of[x].word == from[y].word || (of[x].stem && of[x].stem == from[y].stem));
    };
    NSUInteger sides = 0, close = 0;
    for (NSInteger way = -1; way <= 1; way += 2) {
        NSInteger x = i + way, y = j + way;
        while (x >= 0 && x < n && of[x].masked && opposite[x] == y) {
            x += way;
            y += way;
        }
        sides += x < 0 || x >= n || same(x, y);
        for (NSInteger d = 1; d <= 3; d++) close += same(i + way * d, j + way * d);
    }
    return letters ? sides && close >= 2 : sides == 2 && close;
}

#pragma mark - writing the word

static BOOL isUpper(NSString *letter) {
    return ![letter isEqualToString:letter.lowercaseString];
}

// A line in capitals gives its words capitals.
static BOOL shouts(NSString *row) {
    NSUInteger upper = 0;
    for (NSString *letter in lettersOf(row)) {
        if (![letter isEqualToString:letter.uppercaseString]) return NO;
        upper += isUpper(letter);
    }
    return upper >= 2;
}

// The letters of `theirs` that go in for the stars of ours, by the place of each star in our row: a run of stars
// shares its letters out along itself, so a word in timed pieces gets each piece's own. The case is our line's. NO,
// with nothing in `into`, when the word has not the letters for the stars, as when its case changes how many it has
// (STRASSE for straße).
static BOOL spell(NSString *row, SGToken ours, NSString *theirs, BOOL theyLead, NSMutableDictionary<NSNumber *, NSString *> *into) {
    // A dash is one star for all the letters it hides.
    BOOL (^hides)(NSString *) = ^BOOL(NSString *letter) { return isStar(letter) || (ours.dash && isDash(letter)); };
    NSArray<NSString *> *mask = lettersOf([row substringWithRange:ours.range]);
    NSUInteger stars = 0;
    for (NSString *letter in mask) stars += hides(letter);
    NSUInteger shown = mask.count - stars;
    NSMutableArray<NSString *> *written = [lettersOf(theirs) mutableCopy];
    [written removeObject:@"*"];
    [written removeObject:@"\uFF0A"];
    NSString *word = [written componentsJoinedByString:@""];
    BOOL capital = NO;
    if (shouts(row)) {
        word = word.uppercaseString;
    } else if (!hides(mask.firstObject)) {
        word = word.lowercaseString;
    } else {
        // The first letter is a star, so its case is theirs, less what it owes to their line: capitals throughout, or
        // the start of a line that is not one here.
        if ((written.count > 1 && [word isEqualToString:word.uppercaseString]) || (theyLead && !ours.leads)) word = word.lowercaseString;
        capital = ours.leads;
    }
    NSMutableArray<NSString *> *letters = [lettersOf(word) mutableCopy];
    if (capital) letters[0] = letters[0].uppercaseString;
    if (letters.count != written.count || lettersOf(letters[0]).count != 1) return NO;
    NSUInteger hidden = letters.count - shown, at = 0;   // letters under the stars; the next of theirs
    NSUInteger end = NSMaxRange(ours.range);
    for (NSUInteger i = ours.range.location; i < end;) {
        NSRange range = letterAt(row, i);
        NSString *letter = [row substringWithRange:range];
        if (!hides(letter)) {
            at += !isApostrophe(letter);
            i = NSMaxRange(range);
            continue;
        }
        NSUInteger run = 1;
        while (i + run < end && hides([row substringWithRange:letterAt(row, i + run)])) run++;
        // Apple's mark is one run: four stars with an apostrophe among them are as long as they look.
        if (run != stars && hidden != stars) return NO;
        NSUInteger share = run == stars ? hidden : run;
        for (NSUInteger k = 0; k < run; k++) {
            // Rounded up, so with fewer letters than stars it is a later star that gets none.
            NSUInteger first = (k * share + run - 1) / run, last = ((k + 1) * share + run - 1) / run;
            into[@(i + k)] = [[letters subarrayWithRange:NSMakeRange(at + first, last - first)] componentsJoinedByString:@""];
        }
        at += share;
        i += run;
    }
    return YES;
}

// The letters for the stars of `a`, a row's by the row's number; nil when `b` fills none.
static NSDictionary<NSNumber *, NSDictionary<NSNumber *, NSString *> *> *lettersFrom(SGWordSheet *a, SGWordSheet *b) {
    if (!a.masked || !b.count) return nil;
    NSData *found = opposites(a, b);
    if (!found) return nil;
    const int32_t *opposite = found.bytes;
    const SGToken *of = a.words, *from = b.words;
    NSMutableDictionary<NSNumber *, NSMutableDictionary<NSNumber *, NSString *> *> *rows = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < a.count; i++) {
        SGToken ours = of[i];
        if (!ours.masked || opposite[i] < 0) continue;
        SGToken theirs = from[opposite[i]];
        NSString *mask = [a.letters[i] componentsJoinedByString:@""];
        if (theirs.masked || !theirs.spelled || !fits(a.letters[i], ofAnyLength(a.letters[i]), b.letters[(NSUInteger)opposite[i]])) continue;
        BOOL letters = [mask rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound && ![mask hasPrefix:@"****"];
        if (!samePlace(a, b, opposite, (NSInteger)i, opposite[i], letters)) continue;
        NSString *said = [b.rows[theirs.row] substringWithRange:theirs.range];
        NSMutableDictionary<NSNumber *, NSString *> *into = rows[@(ours.row)] ?: [NSMutableDictionary dictionary];
        if (spell(a.rows[ours.row], ours, said, theirs.leads, into)) rows[@(ours.row)] = into;
    }
    return rows.count ? rows : nil;
}

// `text`, which starts `offset` into its row, with its stars written over. The rest is copied as it stands, so an
// accent whose letter is in the piece before stays where it was.
static NSString *rewritten(NSString *text, NSUInteger offset, NSDictionary<NSNumber *, NSString *> *letters) {
    NSMutableString *full = [text mutableCopy];
    for (NSUInteger i = text.length; i-- > 0;) {
        NSString *letter = letters[@(offset + i)];
        if (letter) [full replaceCharactersInRange:NSMakeRange(i, 1) withString:letter];
    }
    return full;
}

static SGKaraokeLine *filledLine(SGKaraokeLine *line, NSDictionary<NSNumber *, NSString *> *letters) {
    NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray arrayWithCapacity:line.words.count];
    NSUInteger offset = 0;   // in the line as SGKaraokeLineText writes it
    for (SGKaraokeWord *word in line.words) {
        if (offset && !word.joined) offset++;
        SGKaraokeWord *full = [SGKaraokeWord new];
        full.text = rewritten(word.text ?: @"", offset, letters);
        full.start = word.start;
        full.end = word.end;
        full.joined = word.joined;
        offset += word.text.length;
        // A word shorter than its stars can leave a later piece with no letter: the piece before is sung through it.
        if (word.text.length && !full.text.length) words.lastObject.end = word.end;
        else [words addObject:full];
    }
    SGKaraokeLine *copy = [line copy];
    copy.words = words;
    copy.givenText = line.givenText ?: SGKaraokeLineText(line);
    return copy;
}

NSArray<SGKaraokeLine *> *SGLyricsFilledLines(NSArray<SGKaraokeLine *> *lines, NSArray<SGKaraokeLine *> *from) {
    NSMutableDictionary<NSString *, NSNumber *> *numbers = [NSMutableDictionary dictionary];
    SGWordSheet *ours = sheetOf(lines, NO, numbers), *theirs = sheetOf(from, NO, numbers);
    NSDictionary<NSNumber *, NSDictionary<NSNumber *, NSString *> *> *letters = lettersFrom(ours, theirs);
    if (!letters) return nil;
    NSMutableArray<SGKaraokeLine *> *full = [NSMutableArray arrayWithCapacity:lines.count];
    NSUInteger row = 0;
    for (SGKaraokeLine *line in lines) {
        NSDictionary *own = letters[@(row++)], *backing = line.backing ? letters[@(row++)] : nil;
        SGKaraokeLine *copy = own ? filledLine(line, own) : backing ? [line copy] : line;
        if (backing) copy.backing = filledLine(line.backing, backing);
        [full addObject:copy];
    }
    return full;
}

NSArray<NSString *> *SGLyricsFilledTexts(NSArray<NSString *> *texts, NSArray<NSNumber *> *starts, NSArray<SGKaraokeLine *> *from) {
    NSMutableDictionary<NSString *, NSNumber *> *numbers = [NSMutableDictionary dictionary];
    // Not synced, every start is 0.
    BOOL timed = starts.count == texts.count && [[starts valueForKeyPath:@"@max.integerValue"] integerValue] > 0;
    SGWordSheet *ours = sheetOfTexts(texts, timed ? starts : nil, NO, numbers);
    NSDictionary<NSNumber *, NSDictionary<NSNumber *, NSString *> *> *letters = lettersFrom(ours, sheetOf(from, NO, numbers));
    if (!letters) return nil;
    NSMutableArray<NSString *> *full = [texts mutableCopy];
    [letters enumerateKeysAndObjectsUsingBlock:^(NSNumber *row, NSDictionary<NSNumber *, NSString *> *own, BOOL *stop) {
        full[row.unsignedIntegerValue] = rewritten(texts[row.unsignedIntegerValue], 0, own);
    }];
    return full;
}

#pragma mark - another song's words

// Of the shorter song's runs of three words, the part the other song has too, below which the two are other songs; how many
// it needs for that to say anything; and how much of the shorter one's words the other must know. By the letter two songs
// share more. Romanised another way it shares few words but most of its consonants. A translation shares the song and no runs, so the two must be in one language as well.
//
// Measured on 2026-12-25. One song's words: 238 pairs of 23 copies of two songs, remixes among them, had 79 % of the runs or
// more in common, and none was turned down. Two songs' words: at most 0.7 %, and 160 of 168 pairs were. For translations, of
// which there were none at hand, 24 pieces of the mod's own texts in 13 languages: none of 1872 pairs was turned down.
static const double kSameSong = 0.04, kSameSongLetters = 0.1, kSameConsonants = 0.15;
// And above which they are surely one.
static const double kOneSong = 0.4;
static const NSUInteger kLeastRuns = 40, kLeastShared = 12;
static const double kSameLanguage = 0.15;

// Of the shorter song's words, the part that has to be the same in the other. Below it the two are not one text.
static const double kLeastSame = 0.5;

typedef NS_ENUM(NSInteger, SGScript) { SGScriptWords, SGScriptCyrillic, SGScriptHan, SGScriptKana, SGScriptHangul, SGScriptOther, SGScriptCount };

static SGScript scriptOf(unichar c) {
    if (c < 0x370) return SGScriptWords;
    if (c >= 0x400 && c < 0x530) return SGScriptCyrillic;
    if (c >= 0x3040 && c < 0x3100) return SGScriptKana;
    if (c >= 0x3400 && c < 0xA000) return SGScriptHan;
    if (c >= 0xAC00 && c < 0xD7B0) return SGScriptHangul;
    return SGScriptOther;
}

// The song's different words and runs of three, and the script most of it is in. A script written without spaces, and
// Hangul, whose spaces two copies set differently, count by the letter. A starred word ends a run, and a run of one word
// said over ("la la la") is no run.
static SGScript wordsIn(NSArray<NSString *> *texts, NSMutableSet<NSString *> *words, NSMutableSet<NSString *> *runs) {
    NSString *text = [[texts componentsJoinedByString:@"\n"] stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil];
    NSUInteger counts[SGScriptCount] = {0};
    for (NSUInteger i = 0; i < text.length; i++) counts[scriptOf([text characterAtIndex:i])]++;
    if (counts[SGScriptHan]) text = [text stringByApplyingTransform:@"Hant-Hans" reverse:NO] ?: text;
    NSUInteger length = text.length, end = 0;
    NSMutableData *written = [NSMutableData dataWithLength:(length + 2 * (length + 1)) * sizeof(unichar)];
    unichar *out = written.mutableBytes;   // the words, a space after each, so that a run is a piece of it
    __block NSRange first = {0, 0}, second = {0, 0};   // the two words before; no length for none
    BOOL (^same)(NSRange, NSRange) = ^BOOL(NSRange a, NSRange b) { return a.length == b.length && !memcmp(out + a.location, out + b.location, a.length * sizeof(unichar)); };
    void (^add)(NSRange) = ^(NSRange word) {
        if (word.length) {
            [words addObject:[NSString stringWithCharacters:out + word.location length:word.length]];
            if (first.length && !(same(first, second) && same(second, word))) [runs addObject:[NSString stringWithCharacters:out + first.location length:NSMaxRange(word) - first.location]];
        }
        first = word.length ? second : word;
        second = word;
    };
    BOOL starred = NO;
    NSUInteger start = 0;
    CFCharacterSetRef letters = CFCharacterSetGetPredefined(kCFCharacterSetAlphaNumeric);
    CFStringInlineBuffer buffer;
    CFStringInitInlineBuffer((__bridge CFStringRef)text, &buffer, CFRangeMake(0, (CFIndex)length));
    for (NSUInteger i = 0; i <= length; i++) {
        unichar c = i < length ? CFStringGetCharacterFromInlineBuffer(&buffer, (CFIndex)i) : ' ';
        if (c == '\'' || c == 0x2019) continue;
        if (c == '*') {
            starred = YES;
            continue;
        }
        BOOL letter = CFCharacterSetIsCharacterMember(letters, c);
        if (letter && scriptOf(c) <= SGScriptCyrillic) {
            out[end++] = c;
            continue;
        }
        if (end > start || starred) {
            if (starred) end = start;
            add(NSMakeRange(start, end - start));
            if (end > start) out[end++] = ' ';
            start = end;
        }
        starred = NO;
        if (letter) {
            out[end++] = c;
            add(NSMakeRange(start, 1));
            out[end++] = ' ';
            start = end;
        }
    }
    // Japanese is told from Chinese by its kana, however many of its letters are Han.
    if (counts[SGScriptKana] * 10 > counts[SGScriptHan]) counts[SGScriptKana] += counts[SGScriptHan];
    SGScript most = SGScriptWords;
    counts[SGScriptWords] /= 4;   // a word's letters against one letter
    counts[SGScriptCyrillic] /= 4;
    for (SGScript script = SGScriptWords; script < SGScriptCount; script++) if (counts[script] > counts[most]) most = script;
    return most;
}

static NSUInteger sharedBy(NSSet<NSString *> *a, NSSet<NSString *> *b) {
    if (a.count > b.count) return sharedBy(b, a);
    NSUInteger shared = 0;
    for (NSString *each in a) if ([b containsObject:each]) shared++;
    return shared;
}

// The consonants of the text in runs of seven, those the systems of romanisation mix up made one, so that one song romanised in
// two ways ("tum hi ho", "tum hee ho") shares them where it shares few words.
static NSSet<NSString *> *consonantsIn(NSArray<NSString *> *texts) {
    static char classes[128];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *of[] = {"bpfvw", "dt", "gkcqx", "szj", "lr", "m", "n"};
        for (NSUInteger i = 0; i < sizeof(of) / sizeof(*of); i++) for (const char *c = of[i]; *c; c++) classes[(int)*c] = of[i][0];
    });
    NSString *text = [[texts componentsJoinedByString:@" "] stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil];
    NSUInteger length = text.length, count = 0;
    NSMutableData *written = [NSMutableData dataWithLength:length];
    char *bones = written.mutableBytes, last = 0;
    CFStringInlineBuffer buffer;
    CFStringInitInlineBuffer((__bridge CFStringRef)text, &buffer, CFRangeMake(0, (CFIndex)length));
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = CFStringGetCharacterFromInlineBuffer(&buffer, (CFIndex)i);
        char bone = c < 128 ? classes[c] : 0;
        if (bone && bone != last) bones[count++] = bone;
        if (bone || c == 'a' || c == 'e' || c == 'i' || c == 'o' || c == 'u') last = bone;
    }
    NSMutableSet<NSString *> *runs = [NSMutableSet set];
    for (NSUInteger i = 0; i + 7 <= count; i++) [runs addObject:[[NSString alloc] initWithBytes:bones + i length:7 encoding:NSASCIIStringEncoding]];
    return runs;
}

// Strong words a clean version replaces, as a word stands folded: whole words, and beginnings no other word has. English only.
// "shit" is no beginning, as romanised Japanese has words that start with it.
static BOOL isStrong(NSString *word) {
    static NSSet<NSString *> *whole;
    static NSArray<NSString *> *beginnings;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        whole = [NSSet setWithArray:[@"ass asses asshole assholes badass badasses dumbass dumbasses jackass bullshit shit shits shitty shitting shittin shithead "
                                     @"shitload dick dicks cock cocks pussy pussies cunt cunts hoe hoes whore whores slut sluts weed cocaine goddamn fck fckin fcking "
                                     @"mf mfs mofo mofos muthafucka muthafuckas muthafuckin mothafucka mothafuckas mothafuckin muhfucka muhfuckas" componentsSeparatedByString:@" "]];
        beginnings = @[@"fuck", @"motherfuck", @"bitch", @"nigga", @"nigger"];
    });
    if ([whole containsObject:word]) return YES;
    unichar first = word.length ? [word characterAtIndex:0] : 0;
    if (first != 'f' && first != 'm' && first != 'b' && first != 'n') return NO;
    for (NSString *beginning in beginnings) if ([word hasPrefix:beginning]) return YES;
    return NO;
}

// A strong word, or one made up from it ("dicktionary"), which a source that does not know it writes as the tame word it sounds like.
// Names and other words that only begin alike are none, and "ass", "cock", "hoe", "weed" and "shit" begin too many to go by.
static BOOL isMadeOfStrong(NSString *word) {
    if (isStrong(word)) return YES;
    for (NSString *other in @[@"dicken", @"dickin", @"dickson", @"dicker", @"dickie", @"dickey"]) if ([word hasPrefix:other]) return NO;
    for (NSString *beginning in @[@"dick", @"pussy", @"cunt", @"slut", @"whore"]) if ([word hasPrefix:beginning]) return YES;
    return NO;
}

// f--k. It is none of the forms the filling knows, but says that the words are censored.
static BOOL dashesInWord(NSArray<NSString *> *texts) {
    for (NSString *text in texts) {
        if ([text rangeOfString:@"\\b[a-z][-\u2013\u2014]{2,}[a-z]" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

@implementation SGLyricsWordSets {
    @package
    NSArray<NSString *> *_texts;
    BOOL _strong;
    NSMutableSet<NSString *> *_words, *_runs;
    NSSet<NSString *> *_consonants;
    NSString *_language;
    SGScript _script;
}
+ (instancetype)setsOf:(NSArray<NSString *> *)texts {
    if (!texts.count) return nil;
    SGLyricsWordSets *sets = [self new];
    sets->_words = [NSMutableSet set];
    sets->_runs = [NSMutableSet set];
    sets->_script = wordsIn(texts, sets->_words, sets->_runs);
    for (NSString *word in sets->_words) sets->_strong |= isStrong(word);
    sets->_strong |= SGLyricsMaskedWords(texts) > 0 || dashesInWord(texts);
    sets->_texts = [texts copy];
    if (sets->_script == SGScriptWords) sets->_consonants = consonantsIn(texts);
    // A model's work, so it is done here, off the main queue, and not where two are compared.
    NSString *language = [NLLanguageRecognizer dominantLanguageForString:[texts componentsJoinedByString:@"\n"]];
    sets->_language = [language hasPrefix:@"zh"] ? @"zh" : language;
    return sets;
}
@end

NSUInteger SGLyricsStrongWords(NSArray<NSString *> *texts) {
    NSUInteger strong = 0;
    for (NSArray<NSString *> *letters in sheetOfTexts(texts, nil, NO, [NSMutableDictionary dictionary]).letters) strong += isStrong([letters componentsJoinedByString:@""]);
    return strong;
}

BOOL SGLyricsAreOtherSongs(SGLyricsWordSets *a, SGLyricsWordSets *b) {
    if (!a || !b || a->_script != b->_script || !a->_language || ![a->_language isEqualToString:b->_language]) return NO;
    NSUInteger least = MIN(a->_runs.count, b->_runs.count), known = sharedBy(a->_words, b->_words);
    if (least < kLeastRuns || known < kLeastShared || known < kSameLanguage * MIN(a->_words.count, b->_words.count)) return NO;
    BOOL letters = a->_script != SGScriptWords && a->_script != SGScriptCyrillic;
    if (sharedBy(a->_runs, b->_runs) >= (letters ? kSameSongLetters : kSameSong) * least) return NO;
    return sharedBy(a->_consonants, b->_consonants) < kSameConsonants * MAX(1, MIN(a->_consonants.count, b->_consonants.count)) || !a->_consonants;
}

BOOL SGLyricsAreOneSong(SGLyricsWordSets *a, SGLyricsWordSets *b) {
    if (!a || !b || a->_script != b->_script) return NO;
    NSUInteger least = MIN(a->_runs.count, b->_runs.count);
    return least >= kLeastRuns && sharedBy(a->_runs, b->_runs) >= kOneSong * least;
}

#pragma mark - one source's words on another's timing

// Measured on 2026-12-25 for Musixmatch's words on NetEase's times. A run of up to three words that differ, as many in both,
// between two words that are the same, takes the other source's; longer runs and runs of another length did more harm.
static const NSUInteger kLongestRun = 3;

// `theirs` in the case our line would write it in: capitals in a line of capitals, and a line's first word as ours was. Their
// capital at the start of a line that is not one here goes, but for I and I'm.
static NSString *cased(NSString *theirs, BOOL theyLead, BOOL theyShout, NSString *mine, BOOL weLead, BOOL weShout) {
    if (weShout) return theirs.uppercaseString;
    if (theyShout) theirs = theirs.lowercaseString;
    if (!theyLead && !theyShout && !weLead) return theirs;
    NSArray<NSString *> *letters = lettersOf(theirs);
    NSRange first = [theirs rangeOfString:letters.firstObject];
    BOOL alone = letters.count == 1 || (NSMaxRange(first) < theirs.length && isApostrophe([theirs substringWithRange:NSMakeRange(NSMaxRange(first), 1)]));
    BOOL capital = (weLead && isUpper(lettersOf(mine).firstObject)) || (alone && [letters.firstObject.lowercaseString isEqualToString:@"i"]);
    return [theirs stringByReplacingCharactersInRange:first withString:capital ? letters.firstObject.uppercaseString : letters.firstObject.lowercaseString];
}

// Hands on each run of words of `a` that differs from the run of `b` at its place, between two words that are the same in both or an
// end of the song. `b`'s can be empty. The number of words that are the same.
static NSUInteger eachOtherRun(SGWordSheet *a, SGWordSheet *b, const int32_t *opposite, void (NS_NOESCAPE ^run)(NSRange ours, NSRange theirs)) {
    const SGToken *of = a.words, *from = b.words;
    NSUInteger n = a.count, m = b.count, same = 0;
    NSUInteger i = 0, j = 0;   // where the run that is open begins in each
    for (NSUInteger x = 0; x <= n; x++) {
        NSUInteger y = m;
        if (x < n) {
            if (opposite[x] < 0) continue;
            y = (NSUInteger)opposite[x];
            if (of[x].word != from[y].word || of[x].masked || from[y].masked) continue;
            same++;
        }
        if (x > i) run(NSMakeRange(i, x - i), NSMakeRange(j, y - j));
        i = x + 1;
        j = y + 1;
    }
    return same;
}

NSArray<SGKaraokeLine *> *SGLyricsJoinedLines(NSArray<SGKaraokeLine *> *timed, NSArray<SGKaraokeLine *> *words, BOOL clean) {
    if (SGKaraokeLinesTiming(timed) != SGKaraokeTimingWords) return nil;
    NSMutableDictionary<NSString *, NSNumber *> *numbers = [NSMutableDictionary dictionary];
    SGWordSheet *a = sheetOf(timed, YES, numbers), *b = sheetOf(words, YES, numbers);
    NSData *found = opposites(a, b);
    if (!found) return nil;
    const int32_t *opposite = found.bytes;
    const SGToken *of = a.words, *from = b.words;
    // The other source can write Chinese in traditional letters where ours is simplified.
    NSString *(^simplified)(NSString *) = ^(NSString *text) { return [text canBeConvertedToEncoding:NSASCIIStringEncoding] ? text : [text stringByApplyingTransform:@"Hant-Hans" reverse:NO] ?: text; };
    NSString *whole = [a.rows componentsJoinedByString:@"\n"];
    BOOL kana = [whole rangeOfString:@"[\u3040-\u30FF]" options:NSRegularExpressionSearch].location != NSNotFound;
    BOOL simplify = !kana && [simplified(whole) isEqualToString:whole];
    NSMutableDictionary<NSNumber *, NSMutableDictionary<NSNumber *, NSString *> *> *letters = [NSMutableDictionary dictionary];
    NSUInteger same = eachOtherRun(a, b, opposite, ^(NSRange run, NSRange other) {
        NSUInteger i = run.location, j = other.location, count = run.length;
        BOOL takes = count == other.length && count <= kLongestRun && of[i].row == of[i + count - 1].row;
        for (NSUInteger k = 0; takes && k < count; k++) takes = !of[i + k].masked && !from[j + k].masked;
        for (NSUInteger k = 0; takes && k < count; k++) {
            if (!clean && isMadeOfStrong([a.letters[i + k] componentsJoinedByString:@""]) && !isMadeOfStrong([b.letters[j + k] componentsJoinedByString:@""])) continue;
            SGToken ours = of[i + k], theirs = from[j + k];
            NSString *mine = a.rows[ours.row], *row = b.rows[theirs.row];
            NSString *said = cased([row substringWithRange:theirs.range], theirs.leads, shouts(row), [mine substringWithRange:ours.range], ours.leads, shouts(mine));
            if (simplify) said = simplified(said);
            // Shared out along our word's letters, so each timed piece of it keeps a part, and written over the row as the
            // letters of a starred word are.
            NSMutableArray<NSString *> *spelled = [NSMutableArray array];
            for (NSUInteger at = 0; at < said.length; at = NSMaxRange(letterAt(said, at))) [spelled addObject:[said substringWithRange:letterAt(said, at)]];
            NSMutableDictionary<NSNumber *, NSString *> *into = letters[@(ours.row)] ?: (letters[@(ours.row)] = [NSMutableDictionary dictionary]);
            NSUInteger length = ours.range.length, count = spelled.count;
            for (NSUInteger at = 0; at < length; at++) {
                NSUInteger first = (at * count + length - 1) / length, last = ((at + 1) * count + length - 1) / length;
                into[@(ours.range.location + at)] = [[spelled subarrayWithRange:NSMakeRange(first, last - first)] componentsJoinedByString:@""];
            }
        }
    });
    if (same < kLeastSame * MIN(a.count, b.count)) return nil;
    NSMutableArray<SGKaraokeLine *> *joined = [NSMutableArray arrayWithCapacity:timed.count];
    NSUInteger row = 0;   // a line's backing vocals have the row after its own, and stay as they are
    for (SGKaraokeLine *line in timed) {
        NSDictionary *own = letters[@(row)];
        row += line.backing ? 2 : 1;
        SGKaraokeLine *full = own ? filledLine(line, own) : line;
        if (own) full.givenText = line.givenText;   // a translation saved for the misheard words is none of the corrected line's
        [joined addObject:full];
    }
    return joined;
}

#pragma mark - Spotify's words for strong ones

// Spotify's words for some of a row.
@interface SGWordSwap : NSObject
@property (nonatomic) NSRange range;   // in the row's text
@property (nonatomic, copy) NSArray<NSString *> *words;
@end

@implementation SGWordSwap
@end

// A longer run that differs is another verse, and says nothing of the version. One in between cannot be swapped.
static const NSUInteger kLongestReplaced = 4;
// The lines of an explicit version cut otherwise than the clean one start this far from Spotify's.
static const NSInteger kOffMs = 1000;
static const NSUInteger kLeastLines = 6;

// Whether the lines that begin with the same word in both are away from Spotify's, in the first, the middle or the last third of them:
// all along, from a cut on, or more and more.
static BOOL isOff(SGWordSheet *a, NSArray<NSNumber *> *starts, SGWordSheet *b, NSArray<NSNumber *> *spotify, const int32_t *opposite) {
    if (!spotify.count) return NO;
    const SGToken *of = a.words, *from = b.words;
    NSMutableArray<NSNumber *> *away = [NSMutableArray array];
    for (NSUInteger x = 0; x < a.count; x++) {
        if (!of[x].leads || opposite[x] < 0) continue;
        SGToken theirs = from[opposite[x]];
        if (!theirs.leads || theirs.word != of[x].word || starts[of[x].row].integerValue < 0) continue;
        [away addObject:@(starts[of[x].row].integerValue - spotify[theirs.row].integerValue)];
    }
    if (away.count < kLeastLines) return NO;
    for (NSUInteger third = 0; third < 3; third++) {
        NSUInteger first = third * away.count / 3, end = (third + 1) * away.count / 3;
        NSArray<NSNumber *> *part = [[away subarrayWithRange:NSMakeRange(first, end - first)] sortedArrayUsingSelector:@selector(compare:)];
        if (labs((long)part[part.count / 2].integerValue) > kOffMs) return YES;
    }
    return NO;
}

// The swaps for the rows of `a`, by the row's number, in order. A run with a strong word takes Spotify's, up to three words on either
// side, when the words around it are the same and one more close by is, as for a starred word (samePlace). What Spotify leaves out
// stays. A starred word that Spotify's fits is left to the filling (LyricsWords.m), any other counts as strong but turns nothing
// down. As many words for as many can go over a line's end, each into its own row, but for the rows with no strong one.
//
// `backed`: the rows of `a` whose line has a backing vocal, which `a` leaves out; nil when the rows are backing vocals too, and a run
// then stays in its row. `doubt`: a strong word has no place, or more words end a row of `backed`, which can be its backing vocal.
// `laid`: opposites(), when the two are one text. Without `of` the two need not be. `unfit`: it is the explicit version, and a strong word has no such place, the two have too little in common, or `starts`, the
// rows' when they are timed, are not Spotify's.
static NSDictionary<NSNumber *, NSArray<SGWordSwap *> *> *swapsFor(SGWordSheet *a, NSArray<NSNumber *> *starts, SGWordSheet *b, SGLyricsWordSets *of,
                                                                  SGLyricsWordSets *spotify, NSIndexSet *backed, BOOL *unfit, BOOL *doubt, NSData **laid) {
    NSData *found = opposites(a, b);
    if (!found) return nil;
    const int32_t *opposite = found.bytes;
    const SGToken *ours = a.words, *theirs = b.words;
    NSInteger n = (NSInteger)a.count, m = (NSInteger)b.count;
    BOOL (^agree)(NSInteger, NSInteger) = ^BOOL(NSInteger x, NSInteger y) {
        return x >= 0 && x < n && y >= 0 && y < m && opposite[x] == y && ours[x].word == theirs[y].word;
    };
    NSMutableDictionary<NSNumber *, NSMutableArray<SGWordSwap *> *> *rows = [NSMutableDictionary dictionary];
    __block BOOL explicit = NO, placeless = NO, grows = NO;
    NSUInteger same = eachOtherRun(a, b, opposite, ^(NSRange run, NSRange other) {
        BOOL strong = NO, starred = NO;
        NSMutableString *mine = [NSMutableString string], *said = [NSMutableString string];
        for (NSUInteger k = run.location; k < NSMaxRange(run); k++) {
            NSString *word = [a.letters[k] componentsJoinedByString:@""];
            [mine appendString:word];
            strong |= !ours[k].masked && isStrong(word);
            starred |= ours[k].masked && opposite[k] < 0;
        }
        for (NSUInteger k = other.location; k < NSMaxRange(other); k++) [said appendString:[b.letters[k] componentsJoinedByString:@""]];
        // One word written as two is the same.
        if (!(strong || starred) || !other.length || [mine isEqualToString:said]) return;
        NSInteger i = (NSInteger)run.location, j = (NSInteger)other.location, x = (NSInteger)NSMaxRange(run), y = (NSInteger)NSMaxRange(other);
        BOOL place = (agree(i - 2, j - 2) || agree(i - 3, j - 3) || agree(x + 1, y + 1) || agree(x + 2, y + 2))
            && run.length <= kLongestReplaced && other.length <= kLongestReplaced;
        explicit |= strong && place;
        SGToken first = ours[i], last = ours[x - 1];
        BOOL each = run.length == other.length, across = first.row != last.row;
        if (!place || run.length > kLongestRun || other.length > kLongestRun || (across && !(each && backed))) {
            placeless |= strong;
            return;
        }
        grows |= other.length > run.length && [backed containsIndex:first.row] && (x == n || ours[x].row != first.row);
        NSMutableIndexSet *wanting = [NSMutableIndexSet indexSet];
        for (NSUInteger k = run.location; k < NSMaxRange(run); k++) {
            if (ours[k].masked ? opposite[k] < 0 : isStrong([a.letters[k] componentsJoinedByString:@""])) [wanting addIndex:ours[k].row];
        }
        NSMutableArray<NSString *> *words = [NSMutableArray array];
        for (NSUInteger k = 0; k < other.length; k++) {
            SGToken their = theirs[(NSUInteger)j + k], our = each ? ours[(NSUInteger)i + k] : first;
            NSString *row = a.rows[our.row], *theirRow = b.rows[their.row], *was = [row substringWithRange:our.range];
            if (isStar([was substringToIndex:1])) was = @"A";   // nothing to tell its case by but its place
            [words addObject:cased([theirRow substringWithRange:their.range], their.leads, shouts(theirRow), was, our.leads && (each || !k), shouts(row))];
        }
        for (NSUInteger k = 0; k < (each ? run.length : 1); k++) {
            NSNumber *row = @(ours[(NSUInteger)i + k].row);
            if (![wanting containsIndex:row.unsignedIntegerValue]) continue;
            NSMutableArray<SGWordSwap *> *swaps = rows[row] ?: (rows[row] = [NSMutableArray array]);
            SGWordSwap *swap = [SGWordSwap new];
            swap.range = each ? ours[(NSUInteger)i + k].range : NSMakeRange(first.range.location, NSMaxRange(last.range) - first.range.location);
            swap.words = each ? @[words[k]] : words;
            [swaps addObject:swap];
        }
    });
    if (!of) return rows;
    if (same < kLeastSame * MIN(n, m)) return nil;
    if (laid) *laid = found;
    if (doubt) *doubt = placeless || grows;
    BOOL apart = sharedBy(of->_runs, spotify->_runs) < kOneSong * MIN(of->_runs.count, spotify->_runs.count);
    *unfit = explicit && (placeless || apart || isOff(a, starts, b, spotify.starts, opposite));
    return *unfit || !rows.count ? nil : rows;
}

// The line with the swaps made: one word for one takes its time, and others share the time of those they replace by their letters.
// The rest of the line, and its start and end, stay. nil when a timed word holds a part of what goes and a word that stays.
static SGKaraokeLine *swappedLine(SGKaraokeLine *line, NSArray<SGWordSwap *> *swaps) {
    NSMutableArray<SGKaraokeWord *> *words = [line.words mutableCopy];
    NSMutableArray<NSNumber *> *at = [NSMutableArray arrayWithCapacity:words.count];   // each word's place in the line's text
    NSUInteger offset = 0;
    for (SGKaraokeWord *word in words) {
        if (offset && !word.joined) offset++;
        [at addObject:@(offset)];
        offset += word.text.length;
    }
    // From the last one, so the places before it hold.
    for (SGWordSwap *swap in swaps.reverseObjectEnumerator) {
        NSUInteger first = NSNotFound, last = 0, end = NSMaxRange(swap.range);
        for (NSUInteger w = 0; w < words.count; w++) {
            NSUInteger start = at[w].unsignedIntegerValue;
            if (start >= end || start + words[w].text.length <= swap.range.location) continue;
            first = MIN(first, w);
            last = w;
        }
        if (first == NSNotFound) return nil;
        SGKaraokeWord *from = words[first], *to = words[last];
        NSString *before = [from.text substringToIndex:swap.range.location - at[first].unsignedIntegerValue];
        NSString *after = [to.text substringFromIndex:end - at[last].unsignedIntegerValue];
        if (swap.words.count > 1 && [[before stringByAppendingString:after] rangeOfCharacterFromSet:lettersAndDigits()].location != NSNotFound) return nil;
        NSUInteger letters = 0, sung = 0;
        for (NSString *word in swap.words) letters += word.length;
        NSMutableArray<SGKaraokeWord *> *into = [NSMutableArray array];
        NSMutableArray<NSNumber *> *places = [NSMutableArray array];
        for (NSString *text in swap.words) {
            SGKaraokeWord *word = [SGKaraokeWord new];
            BOOL leads = !into.count, ends = into.count + 1 == swap.words.count;
            word.text = [NSString stringWithFormat:@"%@%@%@", leads ? before : @"", text, ends ? after : @""];
            word.joined = leads && from.joined;
            word.start = from.start + (to.end - from.start) * (NSInteger)sung / (NSInteger)letters;
            sung += text.length;
            word.end = from.start + (to.end - from.start) * (NSInteger)sung / (NSInteger)letters;
            [into addObject:word];
            [places addObject:leads ? at[first] : @(swap.range.location)];
        }
        [words replaceObjectsInRange:NSMakeRange(first, last - first + 1) withObjectsFromArray:into];
        [at replaceObjectsInRange:NSMakeRange(first, last - first + 1) withObjectsFromArray:places];
    }
    SGKaraokeLine *copy = [line copy];
    copy.words = words;
    copy.givenText = line.givenText ?: SGKaraokeLineText(line);
    return copy;
}

NSArray<SGKaraokeLine *> *SGLyricsCleanLines(NSArray<SGKaraokeLine *> *lines, SGLyricsWordSets *of, SGLyricsWordSets *spotify, BOOL *unfit) {
    *unfit = NO;
    // The lines are laid first and the backing vocals beside what is left of Spotify's words, which can leave them out. Else one that
    // sings a line's end again could take its place.
    NSMutableArray<NSString *> *texts = [NSMutableArray array], *backing = [NSMutableArray array];
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableIndexSet *backed = [NSMutableIndexSet indexSet];
    for (SGKaraokeLine *line in lines) {
        if (line.backing) {
            [backed addIndex:texts.count];
            [backing addObject:SGKaraokeLineText(line.backing)];
        }
        [texts addObject:SGKaraokeLineText(line)];
        [starts addObject:line.timing != SGKaraokeTimingNone ? @(line.start) : @-1];
    }
    // Laid out without the times, which are what is to be told: a chorus that lands on another turn is off by it.
    NSMutableDictionary<NSString *, NSNumber *> *numbers = [NSMutableDictionary dictionary];
    SGWordSheet *theirs = sheetOfTexts(spotify.texts, nil, NO, numbers);
    BOOL doubt = NO;
    NSData *laid = nil;
    NSDictionary<NSNumber *, NSArray<SGWordSwap *> *> *swaps = swapsFor(sheetOfTexts(texts, nil, NO, numbers), starts, theirs, of, spotify, backed, unfit, &doubt, &laid), *behind = nil;
    if (backing.count && doubt) {
        // Spotify can have the backing vocals in the line: they are laid where they are sung.
        NSMutableArray<NSString *> *sung = [NSMutableArray array];
        NSMutableArray<NSNumber *> *from = [NSMutableArray array];
        rowsOf(lines, sung, from);
        BOOL not = NO;
        NSDictionary<NSNumber *, NSArray<SGWordSwap *> *> *inside = swapsFor(sheetOfTexts(sung, nil, NO, numbers), from, theirs, of, spotify, nil, &not, NULL, NULL);
        if (inside && !not) {
            NSMutableDictionary<NSNumber *, NSArray<SGWordSwap *> *> *own = [NSMutableDictionary dictionary], *others = [NSMutableDictionary dictionary];
            NSUInteger row = 0, back = 0;
            for (NSUInteger i = 0; i < lines.count; i++) {
                own[@(i)] = inside[@(row++)];
                if (lines[i].backing) others[@(back++)] = inside[@(row++)];
            }
            *unfit = NO;
            swaps = own;
            behind = others;
        }
    }
    if (*unfit) return nil;
    if (backing.count && laid && !behind) {
        NSMutableIndexSet *taken = [NSMutableIndexSet indexSet];
        const int32_t *opposite = laid.bytes;
        for (NSUInteger x = 0; x < laid.length / sizeof(int32_t); x++) if (opposite[x] >= 0) [taken addIndex:(NSUInteger)opposite[x]];
        SGWordSheet *left = [SGWordSheet new];
        [left.rows addObjectsFromArray:theirs.rows];
        for (NSUInteger y = 0; y < theirs.count; y++) {
            if ([taken containsIndex:y]) continue;
            [left.tokens appendBytes:&theirs.words[y] length:sizeof(SGToken)];
            [left.letters addObject:theirs.letters[y]];
        }
        BOOL not = NO;   // no backing vocal turns the lines down
        behind = swapsFor(sheetOfTexts(backing, nil, NO, numbers), nil, left, nil, spotify, nil, &not, NULL, NULL);
    }
    if (!swaps.count && !behind.count) return nil;
    NSMutableArray<SGKaraokeLine *> *clean = [NSMutableArray arrayWithCapacity:lines.count];
    NSUInteger row = 0, back = 0;
    for (SGKaraokeLine *line in lines) {
        NSArray<SGWordSwap *> *own = swaps[@(row++)], *others = line.backing ? behind[@(back++)] : nil;
        SGKaraokeLine *copy = own ? swappedLine(line, own) : others ? [line copy] : line;
        if (copy && others) copy.backing = swappedLine(line.backing, others);
        if (!copy || (others && !copy.backing)) {
            *unfit = YES;
            return nil;
        }
        [clean addObject:copy];
    }
    return clean;
}

NSArray<NSString *> *SGLyricsCleanTexts(NSArray<NSString *> *texts, SGLyricsWordSets *of, SGLyricsWordSets *spotify, BOOL *unfit) {
    *unfit = NO;
    NSMutableDictionary<NSString *, NSNumber *> *numbers = [NSMutableDictionary dictionary];
    SGWordSheet *ours = sheetOfTexts(texts, nil, NO, numbers), *theirs = sheetOfTexts(spotify.texts, nil, NO, numbers);
    NSMutableArray<NSNumber *> *untimed = [NSMutableArray array];
    for (NSUInteger i = 0; i < texts.count; i++) [untimed addObject:@-1];
    NSDictionary<NSNumber *, NSArray<SGWordSwap *> *> *swaps = swapsFor(ours, untimed, theirs, of, spotify, NSIndexSet.indexSet, unfit, NULL, NULL);
    if (!swaps) return nil;
    NSMutableArray<NSString *> *clean = [texts mutableCopy];
    [swaps enumerateKeysAndObjectsUsingBlock:^(NSNumber *row, NSArray<SGWordSwap *> *own, BOOL *stop) {
        NSMutableString *text = [texts[row.unsignedIntegerValue] mutableCopy];
        for (SGWordSwap *swap in own.reverseObjectEnumerator) [text replaceCharactersInRange:swap.range withString:[swap.words componentsJoinedByString:@" "]];
        clean[row.unsignedIntegerValue] = text;
    }];
    return clean;
}
