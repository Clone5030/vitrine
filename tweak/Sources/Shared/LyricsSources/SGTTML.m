// TTML, the shape Apple Music writes its lyrics in and the one BiniLyrics, Unison and AMLL serve.
//
// <p begin="0:13.148" end="0:15.705" ttm:agent="v1">
//   <span begin="0:13.148" end="0:13.385">You</span> <span …>called</span>
//   <span ttm:role="x-bg"><span begin="0:15.083" end="0:15.401">(Aye,</span> …</span>
// </p>
//
// Two things here exist in no other source the mod reads. ttm:agent names the voice, which is how a
// duet ends up on two sides of the page; a span with the x-bg role holds the backing vocals sung
// under the line. The third is quieter but matters more: the spans of a Japanese or Chinese line sit
// flush against each other with no whitespace between them, and that is the only way to tell that a
// syllable continues a word rather than starting one.
//
// The head can carry the lines again in two more ways, each keyed to its line by the itunes:key of
// the <p> (lrc:key in lrc.red's copies): Apple's translations, as text, and its pronunciations (transliterations), spelled in the
// Latin alphabet and timed by spans that start with the words of the line they spell out.
//
// <iTunesMetadata><translations><translation xml:lang="en-US"><text for="L1">I'm so drunk …
// <transliterations><transliteration xml:lang="ja-Latn"><text for="L1"><span begin=…>zenbu</span> …
//
// Apple Music's <div> names the part of the song its lines are: itunes:songPart="Verse", "Chorus", "PreChorus" and so on
// (lrc:songPart in lrc.red's copies).
//
// Files made with AMLL's TTML tool carry the same two inside the line instead, as untimed spans after its
// words, and name the song in the head:
//
// <p begin=… end=…><span …>Hello</span> <span ttm:role="x-translation" xml:lang="zh-CN">你好</span>
//   <span ttm:role="x-roman">…</span></p>
// <amll:meta key="musicName" value="FENCES"/> <amll:meta key="artists" value="Oblé Reed"/>
#import "LyricsSources.h"
#import "Shared/LyricsTranslation/SGTranslationCodes.h"

static NSString *translationLanguage(NSArray<NSString *> *languages, BOOL any);

// Here rather than beside SpicyLyrics' requests, since LocalLyrics.m and its harness build this file too.
BOOL SGLyricsIsSpotifyID(NSString *trackID) {
    if (trackID.length != 22) return NO;
    static NSCharacterSet *other;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        other = [NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"].invertedSet;
    });
    return [trackID rangeOfCharacterFromSet:other].location == NSNotFound;
}

// Whitespace as it would read: text set out over lines like any XML, one space between its words.
static NSString *spacedOut(NSString *text) {
    NSArray<NSString *> *pieces = [text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray<NSString *> *words = [NSMutableArray arrayWithCapacity:pieces.count];
    for (NSString *piece in pieces) {
        if (piece.length) [words addObject:piece];
    }
    return [words componentsJoinedByString:@" "];
}

// A begin or end: seconds ("1.241"), minutes ("0:01.241"), hours ("1:02:03.456"), or a clock value
// with a unit after it ("1.5s", "500ms"). Negative on a value that is none of these.
static NSInteger msOfClock(NSString *clock) {
    NSString *text = [clock stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length) return -1;
    double scale = 1000;
    if ([text hasSuffix:@"ms"]) {
        scale = 1;
        text = [text substringToIndex:text.length - 2];
    } else if ([text hasSuffix:@"s"]) {
        text = [text substringToIndex:text.length - 1];
    }
    double total = 0;
    NSArray<NSString *> *parts = [text componentsSeparatedByString:@":"];
    if (parts.count > 3) return -1;
    static NSCharacterSet *nonClock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        nonClock = [NSCharacterSet characterSetWithCharactersInString:@"0123456789."].invertedSet;
    });
    for (NSString *part in parts) {
        if (!part.length || [part rangeOfCharacterFromSet:nonClock].location != NSNotFound) return -1;
        total = total * 60 + part.doubleValue;
    }
    return (NSInteger)llround(total * (parts.count > 1 ? 1000 : scale));
}

// The words of one container: a <p>, or the x-bg span inside it.
@interface SGTTMLContainer : NSObject
@property (nonatomic, strong) NSMutableArray<SGKaraokeWord *> *words;
@property (nonatomic) BOOL spaced;   // whitespace has gone by, so the next word is not joined
@property (nonatomic) BOOL timed;    // at least one span with a time
@property (nonatomic) NSInteger begins, ends;   // its own times, -1 where it names none
- (void)addText:(NSString *)text start:(NSInteger)start end:(NSInteger)end;
- (void)addUntimed:(NSString *)text;
- (void)settleTo:(NSInteger)to;
- (NSString *)text;
- (BOOL)says;
@end

@implementation SGTTMLContainer {
    NSUInteger _loose;   // the last words, which came with no time
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _words = [NSMutableArray array];
    _spaced = YES;
    _begins = _ends = -1;
    return self;
}

static BOOL blankAt(NSString *text, NSUInteger i) {
    return [NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[text characterAtIndex:i]];
}

- (SGKaraokeWord *)add:(NSString *)text {
    SGKaraokeWord *word = [SGKaraokeWord new];
    word.text = text;
    word.joined = _words.count > 0 && !_spaced;
    [_words addObject:word];
    _spaced = YES;
    return word;
}

// A span's characters, whose own spaces part it from its neighbours too.
- (void)addText:(NSString *)text start:(NSInteger)start end:(NSInteger)end {
    if (!text.length) return;
    NSString *said = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (blankAt(text, 0)) _spaced = YES;
    if (!said.length) return;
    // An opening bracket or quote before the span is part of its word.
    if (_loose && !_spaced) {
        SGKaraokeWord *before = _words.lastObject;
        said = [before.text stringByAppendingString:said];
        _spaced = YES;
        [_words removeLastObject];
        _loose--;
    }
    [self settleTo:start];
    SGKaraokeWord *word = [self add:said];
    word.start = start;
    word.end = end;
    _timed = YES;
    _spaced = blankAt(text, text.length - 1);
}

// Characters between the spans: what touches the word before is part of it, the rest are words without a time.
- (void)addUntimed:(NSString *)text {
    if (blankAt(text, 0)) _spaced = YES;
    for (NSString *piece in [spacedOut(text) componentsSeparatedByString:@" "]) {
        if (_words.count && !_spaced) {
            _words.lastObject.text = [_words.lastObject.text stringByAppendingString:piece];
            _spaced = YES;
        } else {
            [self add:piece];
            _loose++;
        }
    }
    _spaced = blankAt(text, text.length - 1);
}

// The words without a time share what is left between their neighbours, up to `to`.
- (void)settleTo:(NSInteger)to {
    if (!_loose) return;
    NSUInteger first = _words.count - _loose;
    NSInteger from = first ? _words[first - 1].end : _begins >= 0 ? MIN(_begins, to) : to;
    NSInteger room = MAX(0, to - from), count = (NSInteger)_loose;
    for (NSInteger i = 0; i < count; i++) {
        _words[first + (NSUInteger)i].start = from + room * i / count;
        _words[first + (NSUInteger)i].end = from + room * (i + 1) / count;
    }
    _loose = 0;
}

- (NSString *)text {
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = _words;
    return SGKaraokeLineText(line);
}

// Whether there is a word in it, and not only the brackets around another container.
- (BOOL)says {
    return [self.text rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location != NSNotFound;
}
@end

// A translation's or a pronunciation's text for one line, as read from the head.
@interface SGTTMLText : NSObject
@property (nonatomic, copy) NSArray<SGKaraokeWord *> *words, *backingWords;   // the timed spans
@property (nonatomic, copy) NSString *plain;                                  // every character
@property (nonatomic) BOOL backingOnly;                                       // it has the backing's words and none of the line's
@end

@implementation SGTTMLText
@end

// A line's own translation and pronunciation, from the x-translation and x-roman spans inside its <p>, and
// the backing's from those inside its x-bg span.
@interface SGTTMLAside : NSObject
@property (nonatomic, copy) NSString *translation, *pronunciation, *backingTranslation, *backingPronunciation;
@end

@implementation SGTTMLAside
@end

// What a <text> of the head is: a line again, in another language or spelled out.
typedef NS_ENUM(NSInteger, SGTTMLPart) {
    SGTTMLPartNone,
    SGTTMLPartTranslation,
    SGTTMLPartPronunciation,
};

@interface SGTTMLReader : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableArray<SGKaraokeLine *> *lines;
@property (nonatomic, strong) NSMutableArray *keys;   // each line's itunes:key, NSNull where it has none
@property (nonatomic, strong) NSMutableArray *asides;   // each line's SGTTMLAside, NSNull where it has none
// The head's <amll:meta>, each key's values in the document's order: a key such as artists comes once an artist.
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *meta;
// By language, in the order the document lists them, then by the key of the line.
@property (nonatomic, strong) NSMutableArray<NSString *> *translationLanguages, *pronunciationLanguages;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, SGTTMLText *> *> *translations, *pronunciations;
@property (nonatomic) BOOL translated;   // a translation, in the head or in a line, in any language
@property (nonatomic) BOOL anyTranslation;   // take one in any language, with "Any" on the Lyrics page
@property (nonatomic) BOOL unnamed;   // a translation taken names no language
@end

@implementation SGTTMLReader {
    NSMutableArray<SGTTMLContainer *> *_stack;   // the <p>, then its x-bg span while one is open
    SGTTMLContainer *_backing;                   // the x-bg container of the line being read
    NSInteger _lineStart, _lineEnd;
    NSString *_voice;
    NSString *_key;                              // the <p>'s itunes:key, or the <text>'s for
    SGTTMLPart _part, _reading;                  // the head's list open, and what the <text> read belongs to
    NSString *_language;                         // the xml:lang of that list
    NSMutableString *_plain;                     // every character of the line, for a line-timed <p>
    NSMutableString *_word;                      // the characters of the span being read
    NSInteger _wordStart, _wordEnd;
    NSUInteger _spanDepth, _bgDepth, _wordDepth;
    // An x-translation or x-roman span being read: its depth, what it is, and its characters, which belong to
    // neither the words nor the plain text of the line.
    NSUInteger _asideDepth;
    BOOL _asideTranslation, _asideBacking;
    NSString *_asideLanguage;
    NSMutableString *_asideText;
    SGTTMLAside *_aside;
    NSInteger _choruses;                         // the choruses begun so far
    BOOL _inChorus;                              // the <div> open is one
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _lines = [NSMutableArray array];
    _keys = [NSMutableArray array];
    _asides = [NSMutableArray array];
    _meta = [NSMutableDictionary dictionary];
    _stack = [NSMutableArray array];
    _translationLanguages = [NSMutableArray array];
    _pronunciationLanguages = [NSMutableArray array];
    _translations = [NSMutableDictionary dictionary];
    _pronunciations = [NSMutableDictionary dictionary];
    return self;
}

// A <p>, or a <text> of the head, starts: both are read into the same containers.
- (void)openLine {
    [_stack removeAllObjects];
    [_stack addObject:[SGTTMLContainer new]];
    _backing = nil;
    _word = nil;
    _spanDepth = _bgDepth = _wordDepth = _asideDepth = 0;
    _plain = [NSMutableString string];
    _aside = nil;
}

- (SGTTMLContainer *)top {
    return _stack.lastObject;
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)element namespaceURI:(NSString *)uri
 qualifiedName:(NSString *)qualified attributes:(NSDictionary<NSString *, NSString *> *)attributes {
    if ([element isEqualToString:@"p"]) {
        [self openLine];
        _reading = SGTTMLPartNone;
        _lineStart = msOfClock(attributes[@"begin"]);
        _lineEnd = msOfClock(attributes[@"end"]);
        self.top.begins = _lineStart;
        _voice = attributes[@"ttm:agent"] ?: attributes[@"agent"];
        _key = attributes[@"itunes:key"] ?: attributes[@"lrc:key"] ?: attributes[@"key"];
        return;
    }
    if ([element isEqualToString:@"div"]) {
        _inChorus = [@"Chorus" caseInsensitiveCompare:attributes[@"itunes:songPart"] ?: attributes[@"lrc:songPart"] ?: @""] == NSOrderedSame;
        if (_inChorus) _choruses++;
        return;
    }
    if ([element isEqualToString:@"meta"] || [element hasSuffix:@":meta"]) {
        NSString *key = attributes[@"key"], *value = attributes[@"value"];
        if (!key.length || !value.length) return;
        if (!_meta[key]) _meta[key] = [NSMutableArray array];
        [_meta[key] addObject:value];
        return;
    }
    BOOL translation = [element isEqualToString:@"translation"];
    if (translation || [element isEqualToString:@"transliteration"]) {
        if (translation) _translated = YES;
        _part = translation ? SGTTMLPartTranslation : SGTTMLPartPronunciation;
        _language = attributes[@"xml:lang"] ?: attributes[@"lang"] ?: @"";
        return;
    }
    if ([element isEqualToString:@"text"] && _part != SGTTMLPartNone && attributes[@"for"].length) {
        [self openLine];
        _reading = _part;
        _key = attributes[@"for"];
        return;
    }
    if (![element isEqualToString:@"span"] || !_stack.count) return;
    _spanDepth++;
    if (_asideDepth) return;
    NSString *role = attributes[@"ttm:role"] ?: attributes[@"role"];
    BOOL translated = [role isEqualToString:@"x-translation"];
    if (translated || [role isEqualToString:@"x-roman"]) {
        if (translated) _translated = YES;
        _asideDepth = _spanDepth;
        _asideTranslation = translated;
        _asideBacking = _bgDepth != 0;
        _asideLanguage = attributes[@"xml:lang"] ?: attributes[@"lang"];
        _asideText = [NSMutableString string];
        return;
    }
    if ([role isEqualToString:@"x-bg"] && !_backing) {
        _backing = [SGTTMLContainer new];
        _backing.begins = msOfClock(attributes[@"begin"]);
        _backing.ends = msOfClock(attributes[@"end"]);
        [_stack addObject:_backing];
        _bgDepth = _spanDepth;
        return;
    }
    // A span nested inside one that is already being read is ruby or a translation: its characters
    // belong to the word around it rather than making a word of their own.
    if (_word) return;
    NSInteger start = msOfClock(attributes[@"begin"]), end = msOfClock(attributes[@"end"]);
    if (start < 0) return;
    _word = [NSMutableString string];
    _wordStart = start;
    _wordEnd = MAX(end, start);
    _wordDepth = _spanDepth;
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)characters {
    if (!_stack.count) return;
    if (_asideDepth) {
        [_asideText appendString:characters];
        return;
    }
    [_plain appendString:characters];
    if (_word) {
        [_word appendString:characters];
        return;
    }
    if ([characters stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
        // In a span that has no time and no role known here, it is left out.
        if (_spanDepth == _bgDepth) [self.top addUntimed:characters];
        return;
    }
    // Whitespace between two spans is the only record that a space belongs between the words.
    if (characters.length) self.top.spaced = YES;
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)element namespaceURI:(NSString *)uri
 qualifiedName:(NSString *)qualified {
    if ([element isEqualToString:@"p"]) {
        [self finishLine];
        [_stack removeAllObjects];
        return;
    }
    if ([element isEqualToString:@"text"] && _reading != SGTTMLPartNone) {
        [self finishText];
        [_stack removeAllObjects];
        _reading = SGTTMLPartNone;
        return;
    }
    if ([element isEqualToString:@"translation"] || [element isEqualToString:@"transliteration"]) {
        _part = SGTTMLPartNone;
        return;
    }
    if (![element isEqualToString:@"span"] || !_stack.count) return;
    if (_asideDepth) {
        if (_spanDepth == _asideDepth) [self finishAside];
        if (_spanDepth) _spanDepth--;
        return;
    }
    if (_word && _spanDepth == _wordDepth) {
        [self.top addText:_word start:_wordStart end:_wordEnd];
        _word = nil;
        _wordDepth = 0;
    }
    if (_bgDepth && _spanDepth == _bgDepth) {
        [_stack removeLastObject];
        _bgDepth = 0;
    }
    if (_spanDepth) _spanDepth--;
}

// The line of a container's words, nil where none has a time.
- (SGKaraokeLine *)lineFrom:(SGTTMLContainer *)container to:(NSInteger)end {
    if (!container.timed) return nil;
    [container settleTo:container.ends >= 0 ? container.ends : end];
    NSArray<SGKaraokeWord *> *words = container.words;
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = words;
    line.start = words.firstObject.start;
    line.end = MAX(words.lastObject.end, line.start);
    return line;
}

// Text without times over a part of the song: its words are estimated, as Spotify's are.
static SGKaraokeLine *estimated(NSString *text, NSInteger start, NSInteger end) {
    if (!text.length || start < 0) return nil;
    return [SGKaraokeEstimatedLines(@[@(start), @(MAX(end, start))], @[text, @""]) firstObject];
}

- (void)finishLine {
    SGTTMLContainer *main = _stack.firstObject;
    SGKaraokeLine *line = [self lineFrom:main to:_lineEnd], *backing = [self lineFrom:_backing to:_lineEnd];
    if (line && !backing) {
        BOOL own = _backing.begins >= 0;
        backing = estimated(_backing.text, own ? _backing.begins : _lineStart, own ? _backing.ends : _lineEnd);
    } else if (!line && backing && !main.says) {
        // Backing vocals with no line over them are the line, and what is said of them is said of it.
        line = backing;
        backing = nil;
        _aside.translation = _aside.translation ?: _aside.backingTranslation;
        _aside.pronunciation = _aside.pronunciation ?: _aside.backingPronunciation;
    }
    // A document timed only by the line has no spans.
    if (!line) line = estimated(backing ? main.text : [_plain stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet], _lineStart, _lineEnd);
    if (!line) return;
    if (_lineStart >= 0) line.start = _lineStart;
    if (_lineEnd > line.start) line.end = _lineEnd;
    line.voice = _voice;
    line.chorus = _inChorus ? _choruses : 0;
    line.backing = backing;
    [_lines addObject:line];
    [_keys addObject:_key ?: (id)NSNull.null];
    [_asides addObject:_aside ?: (id)NSNull.null];
}

// The first translation in a language the Lyrics page asks for (a span that names none is taken), and the
// first pronunciation, each for the line or for its backing.
- (void)finishAside {
    _asideDepth = 0;
    NSString *text = spacedOut(_asideText);
    if (!text.length || _reading != SGTTMLPartNone) return;
    if (_asideTranslation && _asideLanguage.length && !translationLanguage(@[_asideLanguage], _anyTranslation)) return;
    if (_asideTranslation && !_asideLanguage.length) _unnamed = YES;
    if (!_aside) _aside = [SGTTMLAside new];
    if (_asideTranslation && _asideBacking) _aside.backingTranslation = _aside.backingTranslation ?: text;
    else if (_asideTranslation) _aside.translation = _aside.translation ?: text;
    else if (_asideBacking) _aside.backingPronunciation = _aside.backingPronunciation ?: text;
    else _aside.pronunciation = _aside.pronunciation ?: text;
}

- (void)finishText {
    BOOL translation = _reading == SGTTMLPartTranslation;
    NSMutableArray<NSString *> *languages = translation ? _translationLanguages : _pronunciationLanguages;
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, SGTTMLText *> *> *byLanguage = translation ? _translations : _pronunciations;
    if (!byLanguage[_language]) {
        byLanguage[_language] = [NSMutableDictionary dictionary];
        [languages addObject:_language];
    }
    SGTTMLText *text = [SGTTMLText new];
    SGTTMLContainer *main = _stack.firstObject;
    text.words = [self lineFrom:main to:-1].words;
    text.backingWords = [self lineFrom:_backing to:-1].words;
    text.backingOnly = text.backingWords.count && !text.words.count && !main.says;
    text.plain = spacedOut(_plain);
    byLanguage[_language][_key] = text;
}

@end

#pragma mark - what the head adds to the lines

static BOOL traditional(NSString *language) {
    SGLanguageTag tag;
    return SGLanguageTagParse(language.UTF8String, &tag) && SGLanguageTagTraditionalChinese(&tag);
}

// The one of the languages that is the wanted one, whichever the region ("en" takes "en-US") and for Chinese the script asked for
// before the other one, and none in any other.
static NSString *languageLike(NSString *wanted, NSArray<NSString *> *languages) {
    NSString *base = SGLanguageBase(wanted);
    for (NSString *language in languages) {
        if ([language caseInsensitiveCompare:wanted] == NSOrderedSame) return language;
    }
    NSString *otherScript = nil;
    for (NSString *language in languages) {
        if (![SGLanguageBase(language) isEqualToString:base]) continue;
        if (![base isEqualToString:@"zh"] || traditional(language) == traditional(wanted)) return language;
        otherScript = otherScript ?: language;
    }
    return otherScript;
}

// The language to take the translation in: the Lyrics page's, or with "Any" the first of the iPhone's the document has. One that
// names no language ("") comes last there, and is looked at once the lines are read (SGKaraokeDropForeignTranslations). `any`
// takes the document's first whatever it is.
static NSString *translationLanguage(NSArray<NSString *> *languages, BOOL any) {
    NSString *chosen = SGLyricsTranslationLanguage();
    if (chosen.length) return languageLike(chosen, languages);
    if (any) return languages.firstObject;
    for (NSString *own in NSLocale.preferredLanguages) {
        NSString *language = languageLike(own, languages);
        if (language) return language;
    }
    return [languages containsObject:@""] ? @"" : nil;
}

// A pronunciation in the Latin alphabet over any other ("ja-Latn" before "ja-Hira").
static NSString *pronunciationLanguage(NSArray<NSString *> *languages) {
    for (NSString *language in languages) {
        if ([language.lowercaseString hasSuffix:@"-latn"]) return language;
    }
    return languages.firstObject;
}

SGKaraokeLine *SGLyricsPronunciation(NSArray<SGKaraokeWord *> *words, NSString *plain, SGKaraokeLine *of) {
    NSString *said = words.count ? nil : plain;
    SGKaraokeLine *line = nil;
    if (words.count) {
        line = [SGKaraokeLine new];
        line.words = words;
    } else if (said.length) {
        // Spelled out without spans: its words are estimated across the time of the line they spell.
        line = [SGKaraokeEstimatedLines(@[@(of.start), @(MAX(of.end, of.start))], @[said, @""]) firstObject];
    }
    if (!line || [SGLyricsBareText(SGKaraokeLineText(line)) isEqualToString:SGLyricsBareText(SGKaraokeLineText(of))]) return nil;
    line.start = of.start;
    line.end = MAX(of.end, line.words.lastObject.end);
    line.align = of.align;
    return line;
}

// The translation, set on the line unless it reads the same as the line and its backing.
static void setTranslation(SGKaraokeLine *line, NSString *translation) {
    if (!translation.length) return;
    NSString *said = SGKaraokeLineText(line);
    if (line.backing) said = [said stringByAppendingFormat:@" %@", SGKaraokeLineText(line.backing)];
    if (![SGLyricsBareText(translation) isEqualToString:SGLyricsBareText(said)]) line.translation = translation;
}

// What the lines carry inside them, before the head's, which stands over it where it has the line too. The
// backing's translation reads after the line's, as a line's translation takes the backing's words with it.
static void addAsides(SGTTMLReader *reader) {
    [reader.lines enumerateObjectsUsingBlock:^(SGKaraokeLine *line, NSUInteger i, BOOL *stop) {
        SGTTMLAside *aside = reader.asides[i];
        if ((id)aside == NSNull.null) return;
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        if (aside.translation) [parts addObject:aside.translation];
        if (aside.backingTranslation && line.backing) [parts addObject:aside.backingTranslation];
        setTranslation(line, [parts componentsJoinedByString:@" "]);
        if (aside.pronunciation) line.pronunciation = SGLyricsPronunciation(nil, aside.pronunciation, line);
        if (line.backing && aside.backingPronunciation) line.backing.pronunciation = SGLyricsPronunciation(nil, aside.backingPronunciation, line.backing);
    }];
}

static void addHead(SGTTMLReader *reader) {
    NSString *translated = translationLanguage(reader.translationLanguages, reader.anyTranslation);
    if (translated && !translated.length) reader.unnamed = YES;
    NSString *spelt = pronunciationLanguage(reader.pronunciationLanguages);
    NSDictionary<NSString *, SGTTMLText *> *translations = translated ? reader.translations[translated] : nil;
    NSDictionary<NSString *, SGTTMLText *> *pronunciations = spelt ? reader.pronunciations[spelt] : nil;
    if (!translations.count && !pronunciations.count) return;
    [reader.lines enumerateObjectsUsingBlock:^(SGKaraokeLine *line, NSUInteger i, BOOL *stop) {
        id key = reader.keys[i];
        if (key == NSNull.null) return;
        setTranslation(line, translations[key].plain);
        SGTTMLText *pronunciation = pronunciations[key];
        if (!pronunciation) return;
        // The backing's alone belongs to the line only where the line is its backing.
        if (!pronunciation.backingOnly) line.pronunciation = SGLyricsPronunciation(pronunciation.words, pronunciation.plain, line);
        else if (!line.backing) line.pronunciation = SGLyricsPronunciation(pronunciation.backingWords, nil, line);
        if (line.backing && pronunciation.backingWords.count) line.backing.pronunciation = SGLyricsPronunciation(pronunciation.backingWords, nil, line.backing);
    }];
}

// The document goes to the parser as UTF-8 whatever it was read from, so an XML declaration that names another
// encoding (a file saved as UTF-16) would stop the parser at its first line. Such a declaration is left out: without
// one, XML is read as UTF-8.
static NSString *asUTF8Document(NSString *xml) {
    NSRange head = NSMakeRange(0, MIN(xml.length, (NSUInteger)200));
    NSRange open = [xml rangeOfString:@"<?xml" options:0 range:head];
    if (open.location == NSNotFound) return xml;
    NSRange close = [xml rangeOfString:@"?>" options:0 range:NSMakeRange(NSMaxRange(open), NSMaxRange(head) - NSMaxRange(open))];
    if (close.location == NSNotFound) return xml;
    NSRange declaration = NSMakeRange(open.location, NSMaxRange(close) - open.location);
    NSString *text = [xml substringWithRange:declaration];
    if (![text containsString:@"encoding"] || [text rangeOfString:@"utf-8" options:NSCaseInsensitiveSearch].location != NSNotFound) return xml;
    return [xml stringByReplacingCharactersInRange:declaration withString:@""];
}

static SGTTMLReader *readerOf(NSString *xml, BOOL anyTranslation) {
    if (![xml isKindOfClass:NSString.class] || !xml.length) return nil;
    NSData *data = [asUTF8Document(xml) dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;
    SGTTMLReader *reader = [SGTTMLReader new];
    reader.anyTranslation = anyTranslation;
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data];
    parser.delegate = reader;
    // The TTML namespaces carry nothing the reader needs, and the prefixes it matches on
    // ("ttm:agent") only survive while they are left alone.
    parser.shouldProcessNamespaces = NO;
    // A file the user imported is read too: nothing outside the document is fetched.
    parser.shouldResolveExternalEntities = NO;
    [parser parse];
    if (!reader.lines.count) return nil;
    SGKaraokeAlignVoices(reader.lines);
    addAsides(reader);
    addHead(reader);
    if (reader.unnamed && !anyTranslation && !SGLyricsTranslationLanguage()) SGKaraokeDropForeignTranslations(reader.lines);
    return reader;
}

NSArray<SGKaraokeLine *> *SGTTMLLines(NSString *xml) {
    return readerOf(xml, NO).lines;
}

NSArray<SGKaraokeLine *> *SGTTMLLinesWithMeta(NSString *xml, NSDictionary<NSString *, NSArray<NSString *> *> **meta, BOOL *translated) {
    SGTTMLReader *reader = readerOf(xml, NO);
    // The listener chose this file: a translation in a language that is not the iPhone's is better than none of its own.
    if (reader.translated && !SGLyricsTranslationLanguage() && !SGKaraokeHasTranslations(reader.lines)) reader = readerOf(xml, YES);
    if (meta) *meta = reader.meta.count ? [reader.meta copy] : nil;
    if (translated) *translated = reader.translated;
    return reader.lines;
}
