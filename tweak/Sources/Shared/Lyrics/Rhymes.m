// Highlight rhymes: which words of a song's lyrics rhyme. How a word sounds from its last stressed vowel on is read
// from Rhymes.bin, which scripts/make-rhymes.py makes of the CMU Pronouncing Dictionary and describes. A rhyme is
// looked for between the ends of lines near each other, and the words inside those lines that rhyme with it join in.
#import <NaturalLanguage/NaturalLanguage.h>
#import "Lyrics.h"

// Built into the binary, so it is paged in only where it is read.
#pragma clang diagnostic ignored "-Wc23-extensions"
_Alignas(uint32_t) static const unsigned char kTable[] = {
#embed "Rhymes.bin"
};

// How many lines apart two line ends may rhyme, and how many when they only nearly do (time, line).
static const NSUInteger kReach = 4, kNearReach = 2;

typedef struct { uint16_t sound, near; } Ending;

// shortcut: one reading for each word, so live, wind and tear can miss; upgrade if users report wrong pairs.
// The longest ending of the word the table knows: hashed from the last letter to the first, then the start.
static Ending endingOf(NSString *word) {
    const uint32_t *table = (const uint32_t *)kTable, *hashes = table + 2;
    uint32_t count = table[0];
    const uint16_t *sounds = (const uint16_t *)(hashes + count), *nears = sounds + count;
    uint32_t hash = 0x811C9DC5;
    uint16_t sound = 0;
    for (NSInteger i = (NSInteger)word.length - 1; i >= -1; i--) {
        hash = (hash ^ (i < 0 ? '^' : [word characterAtIndex:(NSUInteger)i])) * 0x01000193;
        uint32_t low = 0, high = count;
        while (low < high) {
            uint32_t middle = (low + high) / 2;
            if (hashes[middle] < hash) low = middle + 1;
            else high = middle;
        }
        if (low < count && hashes[low] == hash) sound = sounds[low];
    }
    return (Ending){sound, nears[sound]};
}

// The word as the dictionary spells it: "Lovin’," is loving, "(all-night" is night. Empty for one with no letters a-z.
static NSString *spelling(NSString *text) {
    NSString *word = [text.lowercaseString stringByReplacingOccurrencesOfString:@"’" withString:@"'"];
    static NSCharacterSet *others;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ others = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz'"].invertedSet; });
    for (NSString *part in [word componentsSeparatedByCharactersInSet:others].reverseObjectEnumerator) {
        NSString *bare = [part stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"'"]];
        if (!bare.length) continue;
        return bare.length > 3 && [part hasSuffix:@"in'"] ? [bare stringByAppendingString:@"g"] : bare;
    }
    return @"";
}

// The line's words, each whole: a source that times syllables sends one in pieces.
static NSArray<NSArray<SGKaraokeWord *> *> *wholeWords(SGKaraokeLine *line) {
    NSMutableArray<NSMutableArray<SGKaraokeWord *> *> *whole = [NSMutableArray array];
    for (SGKaraokeWord *word in line.words) {
        if (word.joined && whole.count) [whole.lastObject addObject:word];
        else [whole addObject:[NSMutableArray arrayWithObject:word]];
    }
    return whole;
}

static NSString *spelled(NSArray<SGKaraokeWord *> *pieces) {
    return spelling([[pieces valueForKey:@"text"] componentsJoinedByString:@""]);
}

static BOOL english(NSArray<SGKaraokeLine *> *lines) {
    NLLanguageRecognizer *recognizer = [NLLanguageRecognizer new];
    for (SGKaraokeLine *line in lines) [recognizer processString:[SGKaraokeLineText(line) stringByAppendingString:@"\n"]];
    return [recognizer.dominantLanguage isEqualToString:NLLanguageEnglish];
}

// The words that carry no rhyme inside a line, however they sound: there would be one in every line.
static BOOL small(NSString *word) {
    static NSSet<NSString *> *words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        words = [NSSet setWithArray:[@"the and for but you your she they her his him our who are was were has had have that this then than "
                                     @"them there with from what when can not all out too its i'm i'll it's you're don't" componentsSeparatedByString:@" "]];
    });
    return word.length < 3 || [words containsObject:word];
}

NSMapTable<SGKaraokeWord *, NSNumber *> *SGLyricsRhymes(NSArray<SGKaraokeLine *> *lines) {
    if (!lines.count || !english(lines)) return nil;
    // The lines that end in a word, and that word. rhyme: the first line of those it rhymes with, itself while alone.
    NSUInteger count = 0;
    NSMutableArray<NSArray<NSArray<SGKaraokeWord *> *> *> *sung = [NSMutableArray array];
    NSMutableArray<NSString *> *ends = [NSMutableArray array];
    // The rhymes with two different words in them: a word said again does not rhyme with itself.
    NSMutableIndexSet *rhyming = [NSMutableIndexSet indexSet];
    Ending *endings = calloc(lines.count, sizeof(Ending));
    NSUInteger *rhyme = calloc(lines.count, sizeof(NSUInteger));
    for (SGKaraokeLine *line in lines) {
        NSArray<NSArray<SGKaraokeWord *> *> *words = wholeWords(line);
        NSString *end = spelled(words.lastObject);
        if (!end.length) continue;
        [sung addObject:words];
        [ends addObject:end];
        endings[count] = endingOf(end);
        rhyme[count] = count;
        // The nearest full rhyme, else the nearest near one.
        NSUInteger full = 0, almost = 0;
        for (NSUInteger back = MIN(kReach, count); back > 0; back--) {
            Ending other = endings[count - back];
            if (!other.sound) continue;
            if (other.sound == endings[count].sound) full = back;
            else if (back <= kNearReach && other.near == endings[count].near) almost = back;
        }
        if (full || almost) {
            rhyme[count] = rhyme[count - (full ?: almost)];
            if (![end isEqualToString:ends[rhyme[count]]]) [rhyming addIndex:rhyme[count]];
        }
        count++;
    }
    // Each rhyme takes the color seen longest ago, so two near each other never share one.
    NSMutableDictionary<NSNumber *, NSNumber *> *colors = [NSMutableDictionary dictionary];
    NSInteger seen[SGLyricsRhymeColors];
    for (NSInteger c = 0; c < SGLyricsRhymeColors; c++) seen[c] = c - SGLyricsRhymeColors;
    NSMapTable<SGKaraokeWord *, NSNumber *> *found = [NSMapTable strongToStrongObjectsMapTable];
    for (NSUInteger i = 0; i < count; i++) {
        if (![rhyming containsIndex:rhyme[i]]) continue;
        NSNumber *first = @(rhyme[i]);
        if (!colors[first]) {
            NSInteger oldest = 0;
            for (NSInteger c = 1; c < SGLyricsRhymeColors; c++) if (seen[c] < seen[oldest]) oldest = c;
            colors[first] = @(oldest);
        }
        seen[colors[first].integerValue] = (NSInteger)i;
        for (SGKaraokeWord *piece in sung[i].lastObject) [found setObject:colors[first] forKey:piece];
    }
    // Inside a line only a full rhyme counts, with the end of its own line or of one beside it.
    for (NSUInteger i = 0; i < count && found.count; i++) {
        for (NSArray<SGKaraokeWord *> *word in sung[i]) {
            if (word == sung[i].lastObject) continue;
            NSString *text = spelled(word);
            if (small(text)) continue;
            uint16_t sound = endingOf(text).sound;
            for (NSUInteger near = i ? i - 1 : 0; sound && near <= i + 1 && near < count; near++) {
                NSNumber *color = colors[@(rhyme[near])];
                if (!color || endings[near].sound != sound) continue;
                for (SGKaraokeWord *piece in word) [found setObject:color forKey:piece];
                break;
            }
        }
    }
    free(endings);
    free(rhyme);
    return found.count ? found : nil;
}
