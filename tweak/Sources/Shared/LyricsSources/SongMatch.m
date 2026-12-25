// Whether a song a catalog offers is the track playing, for the searches that answer with whole songs
// and no id to match on: Genius's (Genius.m, LyricsMeanings/Meanings.m) and LRCLIB's (LrcLib.m). Genius's
// search is here too, since both of its askers share it.
#import "Core/SGCore.h"
#import "LyricsSources.h"
#import "Shared/Lyrics/Lyrics.h"

NSString *SGLyricsMatchKey(NSString *text) {
    static NSCharacterSet *dropped;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *building = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
        [building formUnionWithCharacterSet:NSCharacterSet.punctuationCharacterSet];
        [building formUnionWithCharacterSet:NSCharacterSet.symbolCharacterSet];
        dropped = [building copy];
    });
    if (![text isKindOfClass:NSString.class]) return @"";
    NSString *lower = text.lowercaseString;
    // Spotify writes a Taiwanese or Hong Kong title in traditional characters, these catalogs in simplified.
    if (![lower canBeConvertedToEncoding:NSASCIIStringEncoding]) lower = [lower stringByApplyingTransform:@"Hant-Hans" reverse:NO];
    return [[lower componentsSeparatedByCharactersInSet:dropped] componentsJoinedByString:@""];
}

NSString *SGLyricsLeadArtist(NSString *artist) {
    NSRange featuring = [artist rangeOfString:@" feat" options:NSCaseInsensitiveSearch];
    return featuring.location == NSNotFound ? artist : [artist substringToIndex:featuring.location];
}

// Of two match keys: the track's artist is written in a to z (digits allowed beside them) and the credited name in
// another script with none of those letters. One way only: these catalogs name a Chinese artist in Chinese, so a
// Latin name there against a Chinese one from Spotify is somebody else.
static BOOL otherScript(NSString *name, NSString *lead) {
    static NSCharacterSet *letters;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ letters = [NSCharacterSet characterSetWithRange:NSMakeRange('a', 26)]; });
    return [lead canBeConvertedToEncoding:NSASCIIStringEncoding] && [lead rangeOfCharacterFromSet:letters].location != NSNotFound
        && ![name canBeConvertedToEncoding:NSASCIIStringEncoding] && [name rangeOfCharacterFromSet:letters].location == NSNotFound;
}

BOOL SGLyricsOtherScript(NSString *credited, NSString *artist) {
    return otherScript(SGLyricsMatchKey(credited), SGLyricsMatchKey(SGLyricsLeadArtist(artist)));
}

BOOL SGLyricsSameArtist(NSString *credited, NSString *artist) {
    NSString *name = SGLyricsMatchKey(credited), *lead = SGLyricsMatchKey(SGLyricsLeadArtist(artist));
    if (!name.length || !lead.length) return NO;
    return [name containsString:lead] || [lead containsString:name] || otherScript(name, lead);
}

NSString *SGLyricsFoldedText(NSString *text) {
    CFCharacterSetRef kept = CFCharacterSetGetPredefined(kCFCharacterSetAlphaNumeric);
    NSString *plain = [text stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch
                                                locale:nil];
    NSUInteger length = plain.length, end = 0;
    NSMutableData *written = [NSMutableData dataWithLength:2 * length * sizeof(unichar)];
    unichar *of = written.mutableBytes, *out = of + length;
    [plain getCharacters:of range:NSMakeRange(0, length)];
    BOOL space = NO;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = of[i];
        if (c == '\'' || c == 0x2019 || c == 0x2018 || c == '`') continue;
        if (CFCharacterSetIsCharacterMember(kept, c)) {
            if (space && end) out[end++] = ' ';
            space = NO;
            out[end++] = c;
        } else {
            space = YES;
        }
    }
    return [NSString stringWithCharacters:out length:end];
}

NSString *SGLyricsBareTitle(NSString *title) {
    NSString *bare = title ?: @"";
    NSRange dash = [bare rangeOfString:@" - "];
    if (dash.location != NSNotFound) bare = [bare substringToIndex:dash.location];
    static NSRegularExpression *brackets;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ brackets = [NSRegularExpression regularExpressionWithPattern:@"\\s*[\\(\\[][^\\)\\]]*[\\)\\]]" options:0 error:nil]; });
    bare = [brackets stringByReplacingMatchesInString:bare options:0 range:NSMakeRange(0, bare.length) withTemplate:@""];
    return [bare stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

// What a title says beyond the song's name: "Old Town Road - Remix" is {remix}, "Blinding Lights (Live)" {live}.
static NSSet<NSString *> *versionOf(NSString *title) {
    NSMutableSet<NSString *> *words = [NSMutableSet setWithArray:[SGLyricsFoldedText(title) componentsSeparatedByString:@" "]];
    [words minusSet:[NSSet setWithArray:[SGLyricsFoldedText(SGLyricsBareTitle(title)) componentsSeparatedByString:@" "]]];
    [words removeObject:@""];
    return words;
}

// The track's title without Spotify's "(feat. Billy Ray Cyrus)" or "(with Diplo)": who sings with the lead
// is not which recording it is. A catalog's titles keep theirs, so a version of its own with a guest stays apart.
static NSString *withoutGuests(NSString *title) {
    static NSRegularExpression *guests;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        guests = [NSRegularExpression regularExpressionWithPattern:@"\\s*[\\(\\[](feat\\.?|ft\\.?|featuring|with)\\s[^\\)\\]]*[\\)\\]]"
                                                            options:NSRegularExpressionCaseInsensitive error:nil];
    });
    return [guests stringByReplacingMatchesInString:title options:0 range:NSMakeRange(0, title.length) withTemplate:@""];
}

NSSet<NSString *> *SGLyricsTitleVersion(NSString *title) {
    return versionOf(withoutGuests(title ?: @""));
}

// Spotify joins a track's artists with ", ", which a name can hold too ("Tyler, The Creator"), so the
// lead artist is any run of the first names; a local file's tag may name the lead before " feat." instead.
static NSSet<NSString *> *leadNames(NSString *artist) {
    NSMutableSet<NSString *> *names = [NSMutableSet setWithObject:SGLyricsFoldedText(SGLyricsLeadArtist(artist))];
    NSString *run = @"";
    for (NSString *part in [artist componentsSeparatedByString:@", "]) {
        run = run.length ? [run stringByAppendingFormat:@" %@", SGLyricsFoldedText(part)] : SGLyricsFoldedText(part);
        if (run.length) [names addObject:run];
    }
    return names;
}

// A catalog writes several artists as one name, joined by punctuation ("A & B", "A/B", "A; B", "A, B") or a
// word ("A and B", "A x B"), in either order; LRCLIB has every one of these. Lowercase " x " only: " X " ends
// Lil Nas X.
static NSArray<NSString *> *namesJoinedIn(NSString *name) {
    NSMutableString *split = [name mutableCopy];
    for (NSString *joiner in @[@"&", @"/", @";", @"+", @"•", @"、", @",", @" and ", @" with ", @" vs ", @" vs. "]) {
        [split replaceOccurrencesOfString:joiner withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, split.length)];
    }
    [split replaceOccurrencesOfString:@" x " withString:@"\n" options:0 range:NSMakeRange(0, split.length)];
    return [split componentsSeparatedByString:@"\n"];
}

static BOOL byLead(NSArray<NSString *> *songArtists, NSSet<NSString *> *leads) {
    for (NSString *name in songArtists) {
        if (![name isKindOfClass:NSString.class]) continue;
        NSArray<NSString *> *parts = [name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"()"]];
        parts = [parts arrayByAddingObjectsFromArray:@[name, SGLyricsLeadArtist(name)]];
        for (NSString *part in [parts arrayByAddingObjectsFromArray:namesJoinedIn(name)]) {
            if ([leads containsObject:SGLyricsFoldedText(part)]) return YES;
        }
    }
    return NO;
}

NSInteger SGLyricsSongRank(NSString *title, NSString *artist, NSString *songTitle, NSArray<NSString *> *songArtists) {
    if (!title.length || !artist.length || ![songTitle isKindOfClass:NSString.class]) return 0;
    NSString *wantTitle = SGLyricsFoldedText(SGLyricsBareTitle(title));
    if (!wantTitle.length || ![SGLyricsFoldedText(SGLyricsBareTitle(songTitle)) isEqualToString:wantTitle]) return 0;
    if (!byLead(songArtists, leadNames(artist))) return 0;
    NSSet<NSString *> *version = versionOf(songTitle);
    return [version isEqualToSet:SGLyricsTitleVersion(title)] ? 3 : version.count == 0 ? 2 : 1;
}

#pragma mark - one song under two ways of writing its title

static NSRegularExpression *pattern(NSString *text) {
    return [NSRegularExpression regularExpressionWithPattern:text options:NSRegularExpressionCaseInsensitive error:nil];
}

static NSString *without(NSRegularExpression *what, NSString *text, NSString *with) {
    return [what stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:with];
}

// A title taken apart: `name` without guests, brackets, " - ..." and the part it is of; `others` the names written beside it, in
// brackets, after a slash or in another script; `part` its number, "" for none. Tags ("Live", "2011 Remaster") are no names.
@interface SGTitle : NSObject
@property (nonatomic, copy) NSString *whole, *name, *part;
@property (nonatomic, strong) NSMutableArray<NSString *> *others;
@end
@implementation SGTitle
@end

static BOOL isAscii(NSString *text) { return [text canBeConvertedToEncoding:NSASCIIStringEncoding]; }

static BOOL hasLatin(NSString *text) {
    return [text rangeOfString:@"[a-z]" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound;
}

// In no Latin letters: accents are folded first, so é is Latin.
static BOOL isForeign(NSString *text) {
    NSString *folded = SGLyricsFoldedText(text);
    return !isAscii(folded) && !hasLatin(folded);
}

// What `make` gives for the text, kept: a search's records are each compared with the one track.
static id keptFor(NSCache *kept, NSString *text, id (NS_NOESCAPE ^make)(void)) {
    id had = [kept objectForKey:text];
    if (!had) [kept setObject:had = make() forKey:text];
    return had;
}

static NSCache *cacheOf(NSUInteger most) {
    NSCache *cache = [NSCache new];
    cache.countLimit = most;
    return cache;
}

static SGTitle *readTitle(NSString *title) {
    static NSRegularExpression *guests, *part, *tag, *bracket, *language;
    static NSArray<NSString *> *numbers, *romans;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        guests = pattern(@"\\s(feat\\.?|ft\\.?|featuring)\\s.*$");
        part = pattern(@"[,:]?\\s*[\\(\\[]?\\b(?:part|pt)\\b\\.?\\s*(\\d+|one|two|three|four|five|vi{0,3}|i{1,3}|iv)\\b[\\)\\]]?");
        tag = pattern(@"\\b(remix|mix|remaster(ed)?|version|ver|live|edit|acoustic|instrumental|inst|karaoke|cover|demo|bonus|mono|stereo|deluxe|sped|slowed|"
                      @"nightcore|extended|original|radio|session|interlude|intro|outro|reprise|explicit|clean)\\b|^(from|with|feat|ft|prod|theme|ost)\\b|版|バージョン|ライブ|リミックス");
        language = pattern(@"\\b(japanese|korean|english|chinese|mandarin|spanish)\\s+ver(\\.|sion)?\\b");
        bracket = pattern(@"[\\(\\[]([^\\)\\]]*)[\\)\\]]");
        numbers = @[@"", @"one", @"two", @"three", @"four", @"five"];
        romans = @[@"", @"i", @"ii", @"iii", @"iv", @"v", @"vi", @"vii", @"viii"];
    });
    NSMutableString *even = [[title stringByFoldingWithOptions:NSWidthInsensitiveSearch locale:nil] mutableCopy];
    for (NSArray<NSString *> *pair in @[@[@"\u3010", @"["], @[@"\u3011", @"]"], @[@"\u300C", @"["], @[@"\u300D", @"]"], @[@" & ", @" and "], @[@"\u301C", @"~"]]) {
        [even replaceOccurrencesOfString:pair[0] withString:pair[1] options:0 range:NSMakeRange(0, even.length)];
    }
    SGTitle *read = [SGTitle new];
    read.others = [NSMutableArray array];
    read.part = @"";
    NSString *plain = without(guests, withoutGuests(even), @"");
    NSTextCheckingResult *numbered = [part firstMatchInString:plain options:0 range:NSMakeRange(0, plain.length)];
    if (numbered && [plain stringByReplacingCharactersInRange:numbered.range withString:@""].length) {
        NSString *number = [plain substringWithRange:[numbered rangeAtIndex:1]].lowercaseString;
        NSUInteger at = [numbers containsObject:number] ? [numbers indexOfObject:number] : [romans indexOfObject:number];
        read.part = at == NSNotFound ? @(number.integerValue).stringValue : @(at).stringValue;
        plain = [plain stringByReplacingCharactersInRange:numbered.range withString:@" "];
    }
    // A version in another language has other words, as another part does.
    NSTextCheckingResult *sung = [language firstMatchInString:plain options:0 range:NSMakeRange(0, plain.length)];
    if (sung) read.part = [read.part stringByAppendingString:[plain substringWithRange:[sung rangeAtIndex:1]].lowercaseString];
    read.whole = plain;
    NSMutableArray<NSString *> *beside = [NSMutableArray array];
    for (NSTextCheckingResult *each in [bracket matchesInString:plain options:0 range:NSMakeRange(0, plain.length)]) [beside addObject:[plain substringWithRange:[each rangeAtIndex:1]]];
    NSArray<NSString *> *names = [SGLyricsBareTitle(plain) componentsSeparatedByString:@" / "];
    read.name = names[0];
    if (names.count > 1) [beside addObjectsFromArray:[names subarrayWithRange:NSMakeRange(1, names.count - 1)]];
    // "夜曲 Nocturne": the words of one script, then those of the other.
    NSArray<NSString *> *words = [read.name componentsSeparatedByString:@" "];
    for (NSUInteger i = 1; i < words.count; i++) {
        NSString *before = [[words subarrayWithRange:NSMakeRange(0, i)] componentsJoinedByString:@" "];
        NSString *after = [[words subarrayWithRange:NSMakeRange(i, words.count - i)] componentsJoinedByString:@" "];
        if ((isForeign(before) && isAscii(SGLyricsFoldedText(after)) && hasLatin(after)) || (isForeign(after) && isAscii(SGLyricsFoldedText(before)) && hasLatin(before))) {
            [beside addObjectsFromArray:@[before, after]];
            break;
        }
    }
    for (NSString *each in beside) {
        if (![tag firstMatchInString:each options:0 range:NSMakeRange(0, each.length)]) [read.others addObject:each];
    }
    return read;
}

static SGTitle *titleOf(NSString *title) {
    static NSCache<NSString *, SGTitle *> *kept;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ kept = cacheOf(16); });
    return keptFor(kept, title, ^{ return readTitle(title); });
}

// The letters and digits alone, simplified, without accents, a censored letter as *.
static NSString *titleKey(NSString *title) {
    NSMutableArray<NSString *> *pieces = [NSMutableArray array];
    for (NSString *piece in [title componentsSeparatedByString:@"*"]) [pieces addObject:SGLyricsMatchKey(SGLyricsFoldedText(piece))];
    return [pieces componentsJoinedByString:@"*"];
}

static BOOL sameKey(NSString *a, NSString *b) {
    if ([a isEqualToString:b]) return a.length > 0;
    if (a.length != b.length || !([a containsString:@"*"] || [b containsString:@"*"])) return NO;
    NSUInteger shown = 0;
    for (NSUInteger i = 0; i < a.length; i++) {
        unichar x = [a characterAtIndex:i], y = [b characterAtIndex:i];
        if (x == '*' || y == '*') continue;
        if (x != y) return NO;
        shown++;
    }
    return shown > 0;
}

// Words in Latin letters as any of the usual systems would write them: Japanese long vowels, tu for tsu, wo for o. The Korean
// systems differ in the consonants too (Bom/Pom), which would make Bride of Pride, so those count only beside a vowel that
// Korean alone is written with.
static NSString *looseKey(NSString *text, BOOL korean) {
    static NSArray<NSArray<NSString *> *> *letters, *vowels, *consonants;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        letters = @[@[@"ø", @"o"], @[@"đ", @"d"], @[@"ł", @"l"], @[@"ı", @"i"], @[@"ŏ", @"eo"], @[@"ŭ", @"eu"], @[@"lü", @"lv"]];
        vowels = @[@[@"(?<= )wo(?= )", @"o"], @[@"ou", @"o"], @[@"tu", @"tsu"], @[@"si", @"shi"], @[@"ti", @"chi"], @[@"hu", @"fu"], @[@"(.)\\1+", @"$1"]];
        consonants = @[@[@"eo|eu", @"u"], @[@"ch", @"j"], @[@"k", @"g"], @[@"p", @"b"], @[@"t", @"d"], @[@"(.)\\1+", @"$1"]];
    });
    NSString *key = [text.lowercaseString stringByFoldingWithOptions:NSWidthInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping;
    for (NSArray<NSString *> *pair in letters) key = [key stringByReplacingOccurrencesOfString:pair[0] withString:pair[1]];
    key = [NSString stringWithFormat:@" %@ ", SGLyricsFoldedText(key)];
    for (NSArray<NSString *> *pair in korean ? [vowels arrayByAddingObjectsFromArray:consonants] : vowels) {
        key = [key stringByReplacingOccurrencesOfString:pair[0] withString:pair[1] options:NSRegularExpressionSearch range:NSMakeRange(0, key.length)];
    }
    return [key stringByReplacingOccurrencesOfString:@" " withString:@""];
}

static BOOL soundAlike(NSString *a, NSString *b) {
    BOOL korean = NO;
    for (NSString *text in @[a, b]) korean |= [text rangeOfString:@"eo|eu|ŏ|ŭ" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound;
    NSString *key = looseKey(a, korean);
    return key.length > 3 && isAscii(key) && hasLatin(key) && [key isEqualToString:looseKey(b, korean)];
}

// How the text is read, in Latin letters: Han the Japanese way and the Chinese.
static NSArray<NSString *> *readingsOf(NSString *text) {
    NSMutableArray<NSString *> *readings = [NSMutableArray array];
    for (NSNumber *japanese in @[@YES, @NO]) {
        NSString *reading = SGLyricsRomanised(text, japanese.boolValue);
        if (reading) [readings addObject:reading];
    }
    return readings;
}

static BOOL readAlike(NSString *a, NSString *b) {
    if (isAscii(SGLyricsFoldedText(a)) == isAscii(SGLyricsFoldedText(b))) return NO;
    for (NSString *x in [readingsOf(a) arrayByAddingObject:a]) {
        for (NSString *y in [readingsOf(b) arrayByAddingObject:b]) if (soundAlike(x, y)) return YES;
    }
    return NO;
}

SGLyricsFit SGLyricsTitleFit(NSString *found, NSString *title) {
    if (![found isKindOfClass:NSString.class] || !found.length || !title.length) return SGLyricsFitNone;
    SGTitle *a = titleOf(found), *b = titleOf(title);
    if (![a.part isEqualToString:b.part]) return SGLyricsFitNone;
    // Of symbols alone ("$$$"), which leave no key.
    if ([found caseInsensitiveCompare:title] == NSOrderedSame) return SGLyricsFitSame;
    if (sameKey(titleKey(a.whole), titleKey(b.whole))) return SGLyricsFitSame;
    // A name beside the title counts against the other's own name, never against another beside it: two songs "(From ...)" one film.
    NSMutableArray<NSArray<NSString *> *> *pairs = [NSMutableArray arrayWithObject:@[a.name, b.name]];
    for (NSString *other in a.others) [pairs addObject:@[other, b.name]];
    for (NSString *other in b.others) [pairs addObject:@[a.name, other]];
    BOOL script = NO;
    for (NSArray<NSString *> *pair in pairs) if (sameKey(titleKey(pair[0]), titleKey(pair[1]))) return SGLyricsFitName;
    for (NSArray<NSString *> *pair in pairs) if (soundAlike(pair[0], pair[1])) return SGLyricsFitName;
    for (NSArray<NSString *> *pair in pairs) {
        if (readAlike(pair[0], pair[1])) return SGLyricsFitRead;
        script |= (isForeign(pair[0]) && isAscii(SGLyricsFoldedText(pair[1]))) || (isForeign(pair[1]) && isAscii(SGLyricsFoldedText(pair[0])));
    }
    return script ? SGLyricsFitUnread : SGLyricsFitNone;
}

// A Latin name's words in any order: "Hikaru Utada", "Utada Hikaru".
static NSString *inOrder(NSString *name) {
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *word in [SGLyricsFoldedText(name) componentsSeparatedByString:@" "]) if (![word isEqualToString:@"the"]) [words addObject:looseKey(word, NO)];
    return [[words sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "];
}

// The names' words, without "the".
static NSArray<NSString *> *wordsOf(NSString *name) {
    return [[SGLyricsFoldedText(name) componentsSeparatedByString:@" "] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0 AND SELF != 'the'"]];
}

// "Bob Marley & The Wailers" and "Bob Marley", "Ms. Lauryn Hill" and "Lauryn Hill": one of several joined names, or two words or
// more of a longer name. One word of a name is anybody's: "b key" is not b.
static BOOL nameWithin(NSString *a, NSString *b) {
    for (NSString *x in namesJoinedIn(a)) for (NSString *y in namesJoinedIn(b)) if (inOrder(x).length && [inOrder(x) isEqualToString:inOrder(y)]) return YES;
    NSArray<NSString *> *one = wordsOf(a), *other = wordsOf(b);
    if (one.count > other.count) {
        NSArray<NSString *> *longer = one;
        one = other;
        other = longer;
    }
    for (NSUInteger i = 0; one.count > 1 && i + one.count <= other.count; i++) if ([[other subarrayWithRange:NSMakeRange(i, one.count)] isEqualToArray:one]) return YES;
    return NO;
}

// "晴天 (Jay Chou Cover)", "原唱：周杰伦": somebody else sings it, whoever is named.
static BOOL isCover(NSArray<NSString *> *names) {
    static NSRegularExpression *cover;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cover = pattern(@"\\bcover\\b|originally performed|\\bkaraoke\\b|\\btribute\\b|カラオケ|翻自|翻唱|原唱"); });
    NSString *all = [names componentsJoinedByString:@"\n"];
    return [cover firstMatchInString:all options:0 range:NSMakeRange(0, all.length)] != nil;
}

SGLyricsFit SGLyricsRecordFit(NSArray<NSString *> *titles, NSArray<NSString *> *artists, NSString *title, NSString *artist) {
    // The artist's own record of somebody's song is no cover of it by somebody else.
    BOOL own = NO;
    for (NSString *name in artists) {
        if (!artist.length || ![name isKindOfClass:NSString.class]) continue;
        // In any case: NetEase.m asks with the artist in small letters.
        own |= [name caseInsensitiveCompare:artist] == NSOrderedSame || [name caseInsensitiveCompare:SGLyricsLeadArtist(artist)] == NSOrderedSame;
    }
    if (!own && title.length && artist.length && isCover([titles arrayByAddingObjectsFromArray:artists]) && !isCover(@[title, artist])) return SGLyricsFitNone;
    SGLyricsFit best = titles.count && title.length ? SGLyricsFitNone : SGLyricsFitUnread;
    for (NSString *each in title.length ? titles : @[]) best = MAX(best, SGLyricsTitleFit(each, title));
    if (!best || !artists.count || !artist.length) return best;
    NSString *lead = SGLyricsLeadArtist(artist);
    BOOL unread = NO;
    for (NSString *name in artists) {
        if (![name isKindOfClass:NSString.class]) continue;
        if (SGLyricsOtherScript(name, lead) || SGLyricsOtherScript(lead, name)) unread = YES;
        // "G.E.M.邓紫棋" is G.E.M.; "b key" is not b.
        else if (!(isAscii(SGLyricsFoldedText(name)) && isAscii(SGLyricsFoldedText(lead))) && SGLyricsSameArtist(name, lead)) return best;
        else if (SGLyricsMatchKey(name).length && [SGLyricsMatchKey(SGLyricsFoldedText(name)) isEqualToString:SGLyricsMatchKey(SGLyricsFoldedText(lead))]) return best;
        // Spotify joins a track's artists with ", ": the first is who the record has to be by.
        if (nameWithin(name, [lead componentsSeparatedByString:@", "].firstObject)) return best;
        if (readAlike(name, lead)) return best;
    }
    if (byLead(artists, leadNames(artist))) return best;
    // Names in two scripts say nothing ("JJ Lin", 林俊杰), so the title has to be the track's (issue #264), and a record that
    // names the artist as the track does goes before it.
    return unread && best > SGLyricsFitUnread ? SGLyricsFitRead : SGLyricsFitNone;
}

NSArray<NSDictionary *> *SGLyricsBestFirst(NSArray<NSDictionary *> *records, SGLyricsFit least, SGLyricsFit (^fit)(NSDictionary *record), NSInteger (^off)(NSDictionary *record)) {
    NSMutableArray<NSDictionary *> *kept = [NSMutableArray array];
    NSMapTable<NSDictionary *, NSNumber *> *fits = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:0];
    SGLyricsFit best = SGLyricsFitNone;
    for (NSDictionary *record in records) {
        SGLyricsFit each = fit(record);
        if (each < least || each == SGLyricsFitNone) continue;
        best = MAX(best, each);
        [fits setObject:@(each) forKey:record];
        [kept addObject:record];
    }
    // Titles that cannot be compared are taken only when none can.
    if (best > SGLyricsFitUnread) [kept filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *record, id bindings) { return [fits objectForKey:record].integerValue > SGLyricsFitUnread; }]];
    [kept sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSNumber *x = [fits objectForKey:a], *y = [fits objectForKey:b];
        if (![x isEqual:y]) return [y compare:x];
        // By length only where the title is known to be the track's: else the artist's other song could be the nearest.
        return x.integerValue > SGLyricsFitRead && off ? [@(off(a)) compare:@(off(b))] : NSOrderedSame;
    }];
    return kept;
}

static NSString *stringIn(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

NSDictionary<NSString *, NSString *> *SGGeniusSearchQuery(NSString *title, NSString *artist) {
    return @{@"q": [NSString stringWithFormat:@"%@ %@", SGLyricsBareTitle(title), artist], @"per_page": @"10"};
}

NSNumber *SGGeniusSongIn(NSDictionary *response, NSString *title, NSString *artist) {
    if (![response isKindOfClass:NSDictionary.class] || !title.length || !artist.length) return nil;
    // Genius files a song's words under the song; a track with none sung would get them anyway.
    NSSet<NSString *> *version = SGLyricsTitleVersion(title);
    if ([version containsObject:@"instrumental"] || [version containsObject:@"karaoke"]) return nil;
    // Best first: the same version, then the plain song, then any other version of it.
    NSNumber *best = nil;
    NSInteger bestRank = 0;
    id sections = response[@"sections"];
    for (NSDictionary *section in [sections isKindOfClass:NSArray.class] ? sections : @[]) {
        id hits = [section isKindOfClass:NSDictionary.class] ? section[@"hits"] : nil;
        for (NSDictionary *hit in [hits isKindOfClass:NSArray.class] ? hits : @[]) {
            NSDictionary *song = [hit isKindOfClass:NSDictionary.class] ? hit[@"result"] : nil;
            if (![song isKindOfClass:NSDictionary.class] || ![song[@"id"] isKindOfClass:NSNumber.class]) continue;
            if ([song[@"instrumental"] isEqual:@YES]) continue;
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            id primaries = song[@"primary_artists"];
            for (NSDictionary *primary in [primaries isKindOfClass:NSArray.class] ? primaries : @[]) {
                NSString *name = [primary isKindOfClass:NSDictionary.class] ? stringIn(primary[@"name"]) : nil;
                if (name) [names addObject:name];
            }
            NSInteger rank = SGLyricsSongRank(title, artist, stringIn(song[@"title"]), names);
            if (rank > bestRank) {
                best = song[@"id"];
                bestRank = rank;
            }
        }
    }
    return best;
}
