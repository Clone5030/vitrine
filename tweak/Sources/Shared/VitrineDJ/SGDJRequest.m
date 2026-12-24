#import "SGDJRequest.h"
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/LyricsSources/LyricsSources.h"

@implementation SGDJRequest
@end
@implementation SGDJFound
@end
@implementation SGDJChoice
@end
@implementation SGDJHearing
@end

enum { kLists = 3, kSmallList = 15, kTop = 5 };

#pragma mark - Words

static NSSet<NSString *> *setOf(NSString *words) { return [NSSet setWithArray:[words componentsSeparatedByString:@" "]]; }

// Say nothing about which music: English, and the words for music and for "for" in the other languages of the mod.
static NSSet<NSString *> *emptyWords(void) {
    static NSSet *words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        words = setOf(@"a an the of for to by and or but my me i im we us you your it its is are be that this some any in on with from at as so just "
                      @"music song songs track tracks tune tunes playlist playlists mix stuff something anything artist artists band bands singer "
                      @"album albums hits throwback throwbacks good best great really very like want wanna need hear listen play please put get lets help sounds sound feel vibe vibes "
                      @"musica musicas canciones cancion para de la el los las un una con que musique chansons chanson pour du des le les musik lieder fur per canzoni");
    });
    return words;
}

// Moods, genres and activities that are also titles of songs or names of artists: alone, they mean the mood.
static NSSet<NSString *> *moodWords(void) {
    static NSSet *words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        words = setOf(@"happy sad chill calm mellow cozy relax relaxing relaxed work working focus study studying sleep sleepy love romantic party dance dancing "
                      @"workout gym run running yoga summer winter autumn fall spring rain rainy sunny night morning evening day late rock pop jazz blues country metal punk "
                      @"folk soul funk disco house techno trance edm electronic indie rap classical piano guitar acoustic instrumental ambient reggae "
                      @"latin salsa slow fast upbeat energetic energy angry dark hype loud soft heavy driving drive cooking dinner christmas halloween "
                      @"old new oldies hip hop hiphop kpop k j edm reggaeton");
    });
    return words;
}

static NSArray<NSString *> *wordsIn(NSString *text) {
    NSMutableArray *words = [[SGLyricsFoldedText(text ?: @"") componentsSeparatedByString:@" "] mutableCopy];
    [words removeObject:@""];
    // "los años 80", "aus den 80ern" and "1980s" are the 80s, and "top 50" is not.
    static NSRegularExpression *decade;
    static NSSet<NSString *> *before;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        decade = [NSRegularExpression regularExpressionWithPattern:@"^(?:19|20(?!0))?([0-9]0)(s|er|ern)?$" options:0 error:nil];
        before = setOf(@"los anos annees anni den aus des degli dei dos de");
    });
    for (NSUInteger i = 0; i < words.count; i++) {
        NSString *word = words[i];
        NSTextCheckingResult *years = [decade firstMatchInString:word options:0 range:NSMakeRange(0, word.length)];
        if (!years || (![years rangeAtIndex:2].length && !(i && [setOf(@"los anos annees anni den") containsObject:words[i - 1]]))) continue;
        words[i] = [[word substringWithRange:[years rangeAtIndex:1]] stringByAppendingString:@"s"];
        while (i && [before containsObject:words[i - 1]]) [words removeObjectAtIndex:--i];
    }
    return words;
}

static BOOL all(NSArray<NSString *> *words, NSSet<NSString *> *of) { return words.count && [[NSSet setWithArray:words] isSubsetOfSet:of]; }

// The words that say which music; all of them when none does.
static NSArray<NSString *> *telling(NSString *text) {
    NSArray *words = wordsIn(text);
    NSArray *left = [words filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *word, NSDictionary *b) { return ![emptyWords() containsObject:word]; }]];
    return left.count ? left : words;
}

// drive and driving, rain and rainy read as one word.
static NSString *stem(NSString *word) {
    for (NSString *end in @[@"ing", @"es", @"s", @"e", @"y"]) if (word.length >= end.length + 3 && [word hasSuffix:end]) return [word substringToIndex:word.length - end.length];
    return word;
}

// The stems of a name, and of each two words next to each other as one: "Lo-Fi" is lo, fi and lofi.
static NSSet<NSString *> *stemsOf(NSString *text) {
    NSArray *words = wordsIn(text);
    NSMutableSet *stems = [NSMutableSet set];
    [words enumerateObjectsUsingBlock:^(NSString *word, NSUInteger i, BOOL *stop) {
        [stems addObject:stem(word)];
        if (i) [stems addObject:stem([words[i - 1] stringByAppendingString:word])];
    }];
    return stems;
}

// Whether a word is Japanese or Chinese, which have no spaces: it can be several, "90年代の邦ロック".
static BOOL unspaced(NSString *word) { return [word rangeOfString:@"[\\u3040-\\u30ff\\u3400-\\u9fff]" options:NSRegularExpressionSearch].length > 0; }

// Whether `text` has each part of such a word. The parts are between の and the like, or change from one script to another.
// Hiragana counts only right after a single kanji, "明る", as 明 alone is in 明日 too, and one on its own is no part of
// a longer word: 春 is not in 青春. "Song" is no part.
static BOOL holdsAll(NSString *text, NSString *word) {
    NSString *folded = SGLyricsFoldedText(text);
    if (word.length > 1 && [folded containsString:word]) return YES;
    static NSRegularExpression *parts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ parts = [NSRegularExpression regularExpressionWithPattern:@"[\\u30a0-\\u30ff]+|[0-9]*[\\u3400-\\u9fff]{2,}|[0-9]*[\\u3400-\\u9fff](?:(?![のをにがはでとも])[\\u3040-\\u309f])?|[a-z0-9]+" options:0 error:nil]; });
    NSArray<NSTextCheckingResult *> *found = [parts matchesInString:word options:0 range:NSMakeRange(0, word.length)];
    BOOL one = NO;
    for (NSTextCheckingResult *part in found) {
        NSString *piece = [word substringWithRange:part.range];
        if ([@[@"曲", @"歌", @"音楽"] containsObject:piece]) continue;
        BOOL kanji = [piece rangeOfString:@"^[\\u3400-\\u9fff]" options:NSRegularExpressionSearch].length && [piece rangeOfString:@"[\\u3400-\\u9fff]{2}" options:NSRegularExpressionSearch].length == 0;
        NSString *alone = kanji ? [NSString stringWithFormat:@"(?<![\\u3400-\\u9fff])%@%@", piece, piece.length == 1 ? @"(?![\\u3400-\\u9fff&&[^曲歌]])" : @""] : nil;
        if (![folded rangeOfString:alone ?: piece options:alone ? NSRegularExpressionSearch : 0].length) return NO;
        one = YES;
    }
    return one;
}

// The part of the request's words that `text` is about, 0 to 1.
static double fit(NSArray<NSString *> *words, NSString *text) {
    NSSet *stems = stemsOf(text);
    NSUInteger hits = 0;
    for (NSUInteger i = 0; i < words.count; i++) {
        if (unspaced(words[i])) { hits += holdsAll(text, words[i]); continue; }
        if ([stems containsObject:stem(words[i])] || (i && [stems containsObject:stem([words[i - 1] stringByAppendingString:words[i]])]) ||
            (i + 1 < words.count && [stems containsObject:stem([words[i] stringByAppendingString:words[i + 1]])])) hits++;
    }
    return words.count ? hits / (double)words.count : 0;
}

static NSString *bare(NSString *name) {
    NSString *text = SGLyricsFoldedText(name ?: @"");
    return [text hasPrefix:@"the "] ? [text substringFromIndex:4] : text;
}

static NSUInteger edits(NSString *a, NSString *b) {
    NSUInteger row[b.length + 1];
    for (NSUInteger j = 0; j <= b.length; j++) row[j] = j;
    for (NSUInteger i = 1; i <= a.length; i++) {
        NSUInteger corner = row[0];
        row[0] = i;
        for (NSUInteger j = 1; j <= b.length; j++) {
            NSUInteger above = row[j];
            row[j] = MIN(MIN(above, row[j - 1]) + 1, corner + ([a characterAtIndex:i - 1] != [b characterAtIndex:j - 1]));
            corner = above;
        }
    }
    return row[b.length];
}

// The same name but for a typo or two, or for words left out ("weeknd").
static BOOL near(NSString *asked, NSString *name) {
    NSString *a = bare(asked), *b = bare(name);
    if (!a.length || !b.length || a.length > 60 || b.length > 60) return NO;
    if ([a isEqualToString:b]) return YES;
    if (a.length >= 5 && edits(a, b) <= MAX(1u, a.length / 5)) return YES;
    return a.length >= 5 && [[NSSet setWithArray:wordsIn(a)] isSubsetOfSet:[NSSet setWithArray:wordsIn(b)]];
}

static BOOL holdsPhrase(NSString *text, NSString *phrase) {
    return phrase.length && [[NSString stringWithFormat:@" %@ ", SGLyricsFoldedText(text)] containsString:[NSString stringWithFormat:@" %@ ", phrase]];
}

#pragma mark - Reading

// The text after `pattern` at its start or, with a group, that group; nil when it does not match.
static NSString *after(NSString *pattern, NSString *text) {
    NSTextCheckingResult *match = [[NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil]
        firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match) return nil;
    NSString *rest = match.numberOfRanges > 1 ? [text substringWithRange:[match rangeAtIndex:1]] : [text substringFromIndex:NSMaxRange(match.range)];
    return [rest stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

#define SOME @"(?:some(?:thing)?|any(?:thing)?|stuff|things?|more|songs?|music|tracks?|tunes?|artists?|bands?|singers?|a|the|good|by|from|other|similar)"

#define TALK @"hey|dj|ok(?:ay)?|please|(?:can|could|will|would) you|i(?:'d| would) (?:like|love)(?: to)?|i (?:want|wanna|need)(?: to)?|let'?s"

// What can stand behind what is to be queued.
#define THEN @"(?:,? (?:next|please|thanks|thank you|for me|now|after (?:this|that)(?: (?:song|one|track))?))"

SGDJRequest *SGDJRead(NSString *text) {
    SGDJRequest *request = [SGDJRequest new];
    text = [text stringByReplacingOccurrencesOfString:@"’" withString:@"'"];
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\n.,!?\""]];
    NSString *queued = after(@"^(?:(?:" TALK @"),? )*(?:queue(?: up)?|add|put) (.+?) (?:to|in|into|on|at) (?:the (?:end|back|bottom|top|front|start) of )?(?:(?:the|my|your) )?queue" THEN @"*$", text)
        ?: after(@"^(?:(?:" TALK @"),? )*queue(?: up)? (.+)$", text) ?: after(@"^(?:(?:" TALK @"),? )*(?:play|put on|add) (.+? after (?:this|that)(?: (?:song|one|track))?" THEN @"*)$", text)
        ?: after(@"^(?:(?:" TALK @"),? )*add (.+? next" THEN @"*)$", text);
    NSString *next = queued ? nil : after(@"^(?:(?:" TALK @"),? )*(?:play|put on) (?!(?:the|what'?s) next)(.+? next)(?:,? please)?$", text);
    if (next) {
        request.orTitle = next;
        queued = after(@"^(.+?),? next$", next);
    }
    request.queue = queued != nil;
    NSString *whole = queued ?: text;   // "queue thank u, next" ends as a title does
    if (queued) text = after(@"^(.+?)" THEN @"+$", queued) ?: queued;
    if (queued && after(@"^(?:this|that)(?: (?:song|one|track))?(?: again)?$", text)) { request.again = YES; return request; }
    // What comes after "play" can be a title with a word that is taken off here: "play Start Me Up".
    NSString *played = after(@"^(?:(?:" TALK @"),? )*play (.+?)(?:,? (?:please|for me))?$", text);
    for (NSString *rest; (rest = after(@"^(?:hey |ok(?:ay)? )?(?:dj|please|(?:can|could|will|would) you|i(?:'d| would) (?:like|love)(?: to)?|i (?:want|wanna|need)(?: to)?|let'?s|hear|listen to|"
                                       @"give me|get me|play(?: me)?|put on|throw on|start|switch to|change (?:it )?to|make it|how about|what about)(?:,|\\b)\\s+", text)); ) text = rest;
    text = after(@"^(.+?),? (?:please|for me|now)$", text) ?: text;

    if (![text isEqualToString:whole]) request.title = [played isEqualToString:text] ? whole : played ?: whole;
    NSString *title = played ?: whole;
    // "Songs by No Doubt" leaves nobody out.
    NSString *named = after(@"^(?:" SOME @" )*(?:by|from|like|similar to) ((?:no|not|without|less|minus) (?!.*\\b(?:no|not|without|except|less|minus)\\b).+)$", text);
    if (named) {
        request.like = after(@"^(?:" SOME @" )*(like|similar to) ", text) != nil;
        request.artist = !request.like;
        request.words = named;
        request.title = title;
        return request;
    }
    text = [text stringByReplacingOccurrencesOfString:@"\\b(?:with(?:out| no)|no) (?:any )?(?:lyrics|words|vocals|singing)\\b" withString:@"instrumental" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];

    // Left out: "hip hop but no Drake", "no Drake".
    text = [text stringByReplacingOccurrencesOfString:@"^(?:any|every)thing (?:but|other than) " withString:@"no " options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
    NSString *without = after(@"\\b(?:no|not|without|except(?: for)?|less|minus)(?: more| any)?(?: (?:songs|music|anything|stuff))?(?: (?:by|from))? (.+)$", text);
    if (without.length) {
        request.without = without;
        request.title = title;
        text = after(@"^(.*?),?(?: ?\\b(?:but|and|with|just))? ?\\b(?:no|not|without|except(?: for)?|less|minus)(?: more| any)? ", [text stringByAppendingString:@" "]) ?: text;
        if (!all(wordsIn(text), emptyWords()) && text.length) request.words = text;
        if (!request.words) return request;
    }

    NSString *plain = SGLyricsFoldedText(text);
    static NSDictionary<NSString *, NSNumber *> *kinds;
    static NSDictionary<NSString *, NSString *> *changes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kinds = @{@"^(?:some(?:thing)?|any(?:thing)?|discover)? ?(?:brand )?(?:new|fresh|different|unfamiliar)(?: (?:music|songs?|stuff|things?|artists?|releases?))?(?: for me)?$": @(SGDJKindNew),
                  @"^(?:discover|(?:something|songs|music) i (?:have ?nt|have not|dont|do not) (?:heard|know).*)$": @(SGDJKindNew),
                  @"^(?:my (?:music|songs|favou?rites?(?: (?:songs|music))?|top songs|usual)|(?:something|songs|music|stuff)(?: that)? (?:familiar|i (?:already )?(?:like|love|know)))$": @(SGDJKindFamiliar),
                  @"^(?:the )?(?:top|biggest|latest|current|popular|todays?)? ?(?:hits|charts?|popular)(?: (?:songs|music|right now|today))?$|^(?:whats|something|songs) (?:popular|trending)(?: right now)?$": @(SGDJKindPopular)};
        changes = @{@"slower": @"slow", @"faster": @"fast", @"calmer": @"calm", @"happier": @"happy", @"sadder": @"sad", @"louder": @"loud", @"softer": @"soft", @"heavier": @"heavy",
                    @"darker": @"dark", @"mellower": @"mellow", @"older": @"old", @"newer": @"new", @"angrier": @"angry", @"livelier": @"energetic", @"quieter": @"calm", @"chiller": @"chill"};
    });
    if (!plain.length || after(@"^(?:surprise me|(?:any|some)(?:thing|thing else)?|whatever|random|you (?:pick|choose|decide)|(?:(?:some|any|more|a|another) )?(?:music|songs?)|next)$", plain)) { request.words = request.title = nil; return request; }
    if (after(@"^(?:shuffle )?(?:(?:some |something |songs |music )?(?:from |of |in )?(?:my |the )?(?:liked|saved) (?:songs|music|tracks)(?: playlist)?|my likes|(?:the |some )?(?:songs|music|tracks) i(?: ?ve| have)? liked)$", plain)) {
        request.liked = YES;
        request.words = request.title = nil;
        return request;
    }
    for (NSString *pattern in kinds) if (after(pattern, plain)) { request.kind = kinds[pattern]; request.title = nil; return request; }

    NSString *more = after(@"^(?:(?:something|anything|music|songs|a (?:bit|little)|even|much) )*(?:more )(?!like |than )(.+)$", plain) ?: after(@"^(?:(?:something|anything|music|songs|a (?:bit|little)|even|much) )*(\\S+er)$", plain);
    if (more && (changes[more] || (![more isEqualToString:plain] && all(wordsIn(more), moodWords())))) {
        request.title = nil;
        request.words = changes[more] ?: more;
        request.change = YES;
        return request;
    }

    NSString *like = after(@"^(?:" SOME @" )*(?:that (?:sounds?|feels?) |sounding |(?:along the lines|in the style) of |like |similar to )(?:like )?(.+)$", text) ?: after(@"^(.+?) radio$", text);
    NSString *by = after(@"^(?:" SOME @" )*(?:songs?|music|tracks?|something|anything|stuff|hits|more) (?:by|from) (?!the (?:\\d|movie|film|show))(.+)$", text);
    if (like.length) {
        request.like = YES;
        request.title = title;
        text = after(@"^(.+?),? but .+$", like) ?: like;
        if (after(@"^(?:this|that)(?: (?:song|one|track|artist))?$", text)) { request.playing = YES; request.title = nil; return request; }
    } else if (by.length) {
        request.artist = after(@"\\bby\\b", text) != nil;
        text = by;
    } else if (after(@"^(?:some|a|more) ", text).length) {
        text = after(@"^(?:some|a|more) ", text);
        if (!all(telling(text), moodWords()) && !after(@"\\b(christmas carols?)$", text)) request.title = title;   // "A Thousand Miles", but not "a love song"
    }
    NSString *album = after(@"^(?:the )?album (.+)$", text);
    request.album = album != nil;
    request.words = album ?: text;
    return request;
}

#pragma mark - Search answers

NSArray<SGDJFound *> *SGDJFoundIn(NSData *answer) {
    NSMutableArray *all = [NSMutableArray array];
    for (SGPBField *entity in SGPBParse(answer ?: NSData.data)) {
        NSArray<SGPBField *> *fields = entity.number == 1 && entity.wire == 2 ? SGPBParse(entity.payload) : nil;
        SGDJFound *found = [SGDJFound new];
        found.uri = SGPBText(SGPBFirst(fields, 1));
        found.name = SGPBText(SGPBFirst(fields, 2));
        if (!found.uri || !found.name) continue;
        // A song's artists are at 5.4, an album's at 6.7, each with its uri at 1 and its name at 2.
        BOOL song = [found.uri hasPrefix:@"spotify:track:"], playlist = [found.uri hasPrefix:@"spotify:playlist:"];
        NSMutableArray *artists = [NSMutableArray array], *tags = [NSMutableArray array];
        for (SGPBField *part in playlist ? nil : SGPBParse(SGPBFirst(fields, song ? 5 : 6).payload)) {
            if (part.number != (song ? 4 : 7) || part.wire != 2) continue;
            NSArray<SGPBField *> *artist = SGPBParse(part.payload);
            NSString *name = SGPBText(SGPBFirst(artist, 2));
            if (!name) continue;
            [artists addObject:name];
            if (!found.artist) found.artist = SGPBText(SGPBFirst(artist, 1));
        }
        // A playlist's at 7: whether it is Spotify's own (1), its songs (3) and what it is about (6).
        for (SGPBField *part in playlist ? SGPBParse(SGPBFirst(fields, 7).payload) : nil) {
            if (part.number == 1) found.made = part.varint == 1;
            if (part.number == 3) found.count = (NSUInteger)part.varint;
            if (part.number == 6 && SGPBText(part)) [tags addObject:SGPBText(part)];
        }
        found.artists = artists;
        found.tags = tags;
        [all addObject:found];
    }
    return all;
}

NSString *SGDJMixWords(NSString *words) { return [[telling(words) componentsJoinedByString:@" "] stringByAppendingString:@" mix"]; }

static BOOL isA(SGDJFound *found, NSString *kind) { return [found.uri hasPrefix:[NSString stringWithFormat:@"spotify:%@:", kind]]; }

static NSArray<SGDJFound *> *top(NSArray<SGDJFound *> *found) { return [found subarrayWithRange:NSMakeRange(0, MIN(found.count, (NSUInteger)kTop))]; }

SGDJFound *SGDJArtistNamed(NSString *words, NSArray<SGDJFound *> *found) {
    if (all(telling(words), moodWords())) return nil;
    for (SGDJFound *one in top(found)) if (isA(one, @"artist") && [bare(one.name) isEqualToString:bare(words)]) return one;
    NSString *less = after(@"^(?:los|las|os|as|les|die|den|i|gli|le) (.+)$", words);   // "los Beatles"
    if (less) for (SGDJFound *one in top(found)) if (isA(one, @"artist") && [bare(one.name) isEqualToString:bare(less)]) return one;
    for (SGDJFound *one in top(found)) if (isA(one, @"artist")) return near(words, one.name) ? one : nil;
    return nil;
}

SGDJFound *SGDJSongNamed(NSString *line, NSArray<SGDJFound *> *found) {
    for (SGDJFound *song in found) {
        if (!isA(song, @"track") || !holdsPhrase(line, SGLyricsFoldedText(SGLyricsBareTitle(song.name)))) continue;
        for (NSString *artist in song.artists) if (holdsPhrase(line, SGLyricsFoldedText(artist))) return song;
    }
    return nil;
}

#pragma mark - Choosing

static SGDJChoice *choice(SGDJHeard heard, NSString *name, NSArray<NSString *> *sources) {
    SGDJChoice *made = [SGDJChoice new];
    made.heard = heard;
    made.name = name;
    made.sources = sources;
    return made;
}

static SGDJChoice *artistChoice(SGDJFound *artist, BOOL like) {
    return like ? choice(SGDJHeardLike, artist.name, @[SGDJStation(artist.uri)]) : choice(SGDJHeardArtist, artist.name, @[artist.uri]);
}

static SGDJChoice *workChoice(SGDJFound *work, BOOL like) {
    if (isA(work, @"album")) return choice(like ? SGDJHeardLike : SGDJHeardAlbum, SGLyricsBareTitle(work.name), @[like ? SGDJStation(work.uri) : work.uri]);   // its radio is no album
    // Its artist's radio keeps closer to it than its own, which soon plays what the listener always does.
    SGDJChoice *made = choice(like ? SGDJHeardLike : SGDJHeardSong, SGLyricsBareTitle(work.name), @[SGDJStation(work.artist ?: work.uri)]);
    if (!like) made.first = work.uri;
    return made;
}

// "Afternoon pop hits with Olivia Rodrigo" wants others too.
static BOOL with(NSString *text, NSString *artist) { return holdsPhrase(text, [@"with " stringByAppendingString:SGLyricsFoldedText(artist)]); }

static BOOL isWork(SGDJFound *found) { return isA(found, @"track") || isA(found, @"album"); }

// The playlists most about the words, Spotify's own for this listener first. Nil under `least` of the words.
static SGDJChoice *playlistChoice(NSString *text, NSArray<SGDJFound *> *found, NSArray<SGDJFound *> *mixes, double least) {
    static NSSet<NSString *> *seasons;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ seasons = setOf(@"christmas xmas holiday holidays navidad noel weihnachten natale natal halloween"); });
    NSArray<NSString *> *words = telling(text);
    BOOL seasonal = [seasons intersectsSet:[NSSet setWithArray:words]];
    NSMutableDictionary<NSString *, NSNumber *> *points = [NSMutableDictionary dictionary];
    double best = 0;
    NSMutableArray<SGDJFound *> *able = [NSMutableArray array];
    for (NSArray<SGDJFound *> *answer in @[found ?: @[], mixes ?: @[]]) for (NSUInteger i = 0; i < answer.count; i++) {
        SGDJFound *list = answer[i];
        if (!isA(list, @"playlist") || points[list.uri] || (list.count && list.count < kSmallList)) continue;
        NSString *about = [[@[list.name] arrayByAddingObjectsFromArray:list.tags] componentsJoinedByString:@" / "];
        double part = fit(words, about);
        if (part < MAX(least, best) || (!seasonal && [seasons intersectsSet:[NSSet setWithArray:wordsIn(about)]])) continue;
        // One about fewer of the words than the best would only thin the set.
        if (part > best) { [able removeAllObjects]; best = part; }
        points[list.uri] = @((list.made ? 20 : 0) - (double)i / 2);
        [able addObject:list];
    }
    if (!able.count) return nil;
    [able sortUsingComparator:^NSComparisonResult(SGDJFound *a, SGDJFound *b) { return [points[b.uri] compare:points[a.uri]]; }];
    // One of the mixes Spotify makes for this listener. More of them play the listener's usual songs, whatever was asked for.
    NSMutableArray<SGDJFound *> *picked = [NSMutableArray array];
    BOOL mixed = NO;
    for (SGDJFound *list in able) {
        BOOL mix = [list.uri hasPrefix:@"spotify:playlist:37i9dQZF1E"];
        if (picked.count == kLists || (mix && mixed)) continue;
        [picked addObject:list];
        mixed = mixed || mix;
    }
    SGDJChoice *made = choice(SGDJHeardPlaylists, text, [picked valueForKey:@"uri"]);
    // What a listener called their list can be anything.
    NSArray *own = [picked filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"made == YES"]];
    made.lists = [NSDictionary dictionaryWithObjects:[own valueForKey:@"name"] forKeys:[own valueForKey:@"uri"]];
    made.loose = best < 1;
    return made;
}

NSArray<SGDJFound *> *SGDJPlayedFirst(NSArray<SGDJFound *> *found, NSString *title, BOOL (^plays)(SGDJFound *)) {
    NSString *wanted = bare(title);
    NSIndexSet *titled = [found indexesOfObjectsPassingTest:^BOOL(SGDJFound *one, NSUInteger i, BOOL *stop) { return isA(one, @"track") && [bare(SGLyricsBareTitle(one.name)) isEqualToString:wanted]; }];
    NSUInteger known = [found indexOfObjectAtIndexes:titled options:0 passingTest:^BOOL(SGDJFound *one, NSUInteger i, BOOL *stop) { return plays(one); }];
    if (known == NSNotFound || known == titled.firstIndex) return found;
    NSMutableArray<SGDJFound *> *sorted = [found mutableCopy];
    [sorted removeObjectAtIndex:known];
    [sorted insertObject:found[known] atIndex:titled.firstIndex];
    return sorted;
}

// A work with its artist: "Ohne dich von Rammstein", "Ohne dich Rammstein", "米津玄師のLemon".
static BOOL credited(NSString *text, NSString *title, SGDJFound *work) {
    NSString *all = SGLyricsFoldedText(text), *name = SGLyricsFoldedText(title);
    if (!name.length) return NO;
    for (NSString *artist in work.artists) {
        NSString *by = SGLyricsFoldedText(artist);
        if ([all isEqualToString:[NSString stringWithFormat:@"%@の%@", by, name]]) return YES;
        if (![all hasPrefix:[name stringByAppendingString:@" "]]) continue;
        NSString *rest = [all substringFromIndex:name.length + 1], *who = after(@"^(?:by|del?|de la|d[oa]s?|des|du|di|dei|degli|della|von|vom) (.+)$", rest);
        if ([rest isEqualToString:by] || (who && near(who, artist)) || [rest isEqualToString:[@"d" stringByAppendingString:by]] || [rest isEqualToString:[@"d " stringByAppendingString:by]]) return YES;
    }
    return NO;
}

SGDJChoice *SGDJTitled(NSString *title, NSArray<SGDJFound *> *found) {
    // Verbs that a title can begin with, in both: "Play No Games" is asked for as "No Games", and "put on Start Me Up" is no title.
    NSString *less = after(@"^(?:(?:" TALK @"),? )*(?:put on|throw on|hear|listen to) (.+?)(?:,? (?:please|for me))?$", title);
    if (less && all(telling(less), moodWords())) less = nil;
    // An artist goes before an album of the same name: "put on Taylor Swift".
    if (less) for (SGDJFound *one in top(found)) if (isA(one, @"artist") && [bare(one.name) isEqualToString:bare(less)]) return artistChoice(one, NO);
    for (SGDJFound *one in top(found)) {
        NSString *name = isWork(one) ? SGLyricsBareTitle(one.name) : nil, *rest = name ? after(@"^(?:play|pon|toca|mets|joue|spiel|metti|suona) (.+)$", name) : nil;
        if (name && (credited(title, name, one) || (rest && credited(title, rest, one)) || (less && credited(less, name, one)))) return workChoice(one, NO);
        if (name && ([bare(name) isEqualToString:bare(title)] || (rest && [bare(rest) isEqualToString:bare(title)]) || (less && [bare(name) isEqualToString:bare(less)]))) return workChoice(one, NO);
        if (isA(one, @"artist") && [bare(one.name) isEqualToString:bare(title)]) return artistChoice(one, NO);   // "No Doubt", "Sin Bandera"
    }
    return nil;
}

// What the request's words themselves name, nil when nothing fits.
static SGDJChoice *choose(SGDJRequest *request, NSArray<SGDJFound *> *found, NSArray<SGDJFound *> *mixes) {
    NSString *text = request.words;
    if (!text.length) return nil;
    BOOL like = request.like;
    if (!request.artist && !request.album && !like && (request.mood || all(telling(text), moodWords()))) return playlistChoice(text, found, mixes, 0.5);

    // "Work by Rihanna": the title before "by", the artist after it.
    NSString *title = after(@"^(.+?) by .+$", text), *by = after(@"^.+? by (.+)$", text);
    if (title) for (SGDJFound *work in found) {
        if (!isWork(work) || ![bare(SGLyricsBareTitle(work.name)) isEqualToString:bare(title)]) continue;
        for (NSString *artist in work.artists) if (near(by, artist)) return workChoice(work, like);
    }

    for (SGDJFound *work in top(found)) if (isWork(work) && credited(text, SGLyricsBareTitle(work.name), work)) return workChoice(work, like);
    SGDJFound *artist = SGDJArtistNamed(text, found);
    if (artist && !request.album && ([bare(artist.name) isEqualToString:bare(text)] || request.artist || artist == found.firstObject)) return artistChoice(artist, like);
    NSMutableArray<SGDJFound *> *several = [NSMutableArray array];
    NSArray<NSString *> *parts = nil;
    // The other languages' "and" only in lower case and when the English one does not do: "Eazy E and Ice Cube", "Rodrigo y Gabriela".
    for (NSString *between in @[@"(?i:,? and | & |, | x | plus )", @"(?:,? and | y a | y | e | et | und | & |と|, | x | plus )"]) {
        if (parts.count > 1 && several.count == parts.count) break;
        [several removeAllObjects];
        parts = [[text stringByReplacingOccurrencesOfString:between withString:@"\n" options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)] componentsSeparatedByString:@"\n"];
        for (NSString *part in parts) for (SGDJFound *one in found) if (isA(one, @"artist") && [bare(one.name) isEqualToString:bare(part)]) { [several addObject:one]; break; }
    }
    if (parts.count > 1 && several.count == parts.count) {
        SGDJChoice *made = artistChoice(several[0], like);
        made.name = [[several valueForKey:@"name"] componentsJoinedByString:@", "];
        NSMutableArray *sources = [NSMutableArray array];
        for (SGDJFound *one in several) [sources addObjectsFromArray:artistChoice(one, like).sources];
        made.sources = sources;
        return made;
    }

    if (request.album) for (SGDJFound *one in found) if (isA(one, @"album") && near(text, SGLyricsBareTitle(one.name))) return workChoice(one, like);

    // A title that is the request goes before a playlist when Spotify ranks it so.
    for (SGDJFound *one in top(found)) {
        if (isWork(one) && [bare(SGLyricsBareTitle(one.name)) isEqualToString:bare(text)]) return workChoice(one, like);
        if (isA(one, @"playlist") && fit(telling(text), one.name) == 1) break;
    }
    SGDJChoice *lists = like ? nil : playlistChoice(text, found, mixes, 1);
    if (lists) return lists;
    // A name inside longer words: "that song about dancing on my own", "the new Bad Bunny album".
    for (SGDJFound *one in top(found)) {
        NSString *name = SGLyricsFoldedText(isWork(one) ? SGLyricsBareTitle(one.name) : one.name);
        BOOL telling_ = wordsIn(name).count > 1 || (one == found.firstObject && name.length >= 5);
        if (!telling_ || isA(one, @"playlist") || all(wordsIn(name), moodWords()) || !holdsPhrase(text, name)) continue;
        SGDJChoice *made = isWork(one) ? workChoice(one, like) : artistChoice(one, like || with(text, one.name));
        made.loose = YES;
        return made;
    }
    return playlistChoice(text, found, mixes, 0.5);
}

NSString *SGDJNameSaid(NSArray<NSString *> *names, NSString *said) {
    for (NSString *name in names) if (holdsPhrase(said, SGLyricsFoldedText(name)) && !all(wordsIn(name), moodWords())) return name;
    return nil;
}

SGDJChoice *SGDJBestToQueue(SGDJHearing *hearing) {
    SGDJRequest *request = hearing.request;
    if (!request.like && !request.artist && !request.album && !request.mood && !all(telling(request.words), moodWords())) {
        SGDJFound *named;   // the first of the name
        for (SGDJFound *one in top(hearing.found)) {
            if (isA(one, @"playlist") || ![bare(SGLyricsBareTitle(one.name)) isEqualToString:bare(request.words)]) continue;
            if (isA(one, @"track")) return workChoice(one, NO);
            named = named ?: one;
            if (isA(one, @"artist")) break;   // Spotify puts it before a song: "queue Drake"
        }
        if (named) return isWork(named) ? workChoice(named, NO) : artistChoice(named, NO);
    }
    return SGDJBest(hearing, NSSet.set);
}

NSArray<NSString *> *SGDJSongsToQueue(SGDJChoice *choice, NSArray<NSString *> *songs, NSArray<NSString *> *recent) {
    if (choice.first) return @[choice.first];
    if (choice.heard == SGDJHeardAlbum) return songs;
    SGDJSource *source = [SGDJSource new];
    source.tracks = songs;
    return SGDJPickAsked(source, recent, NSSet.set, SGDJQueuedMost);
}

// `found` without what was tried: a source itself, its radio, or a work whose artist's radio was.
static NSArray<SGDJFound *> *untried(NSArray<SGDJFound *> *found, NSSet<NSString *> *tried) {
    if (!tried.count) return found;
    return [found filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGDJFound *one, NSDictionary *b) {
        return ![tried containsObject:one.uri] && ![tried containsObject:SGDJStation(one.uri)] && !(one.artist && [tried containsObject:SGDJStation(one.artist)]);
    }]];
}

SGDJChoice *SGDJBest(SGDJHearing *hearing, NSSet<NSString *> *tried) {
    SGDJRequest *request = hearing.request;
    SGDJChoice *plain = choose(request, untried(hearing.found, tried), untried(hearing.mixes, tried));
    if (plain && !plain.loose) return plain;

    if (plain && plain.heard != SGDJHeardPlaylists) for (NSString *name in hearing.names) if (near(name, plain.name)) return plain;
    SGDJFound *artist = hearing.artist ? untried(@[hearing.artist], tried).firstObject : nil;
    if (artist) return artistChoice(artist, request.like || with(request.words, artist.name));
    NSMutableArray<SGDJChoice *> *fitting = [NSMutableArray array];
    for (SGDJHearing *search in hearing.searched) {
        SGDJChoice *one = SGDJBest(search, tried);
        if (one && one.heard == SGDJHeardPlaylists && !one.loose) [fitting addObject:one];
    }
    if (!fitting.count) return plain;
    if (plain.heard == SGDJHeardAlbum && [setOf(@"movie film soundtrack show musical series game") intersectsSet:[NSSet setWithArray:wordsIn(request.words)]]) return plain;
    // Playlists that go with a part of the words are often about all of them, in words that do not match.
    if (plain && plain.heard == SGDJHeardPlaylists) [fitting insertObject:plain atIndex:0];
    // The best playlist of each search, then the next best of each.
    NSMutableOrderedSet<NSString *> *sources = [NSMutableOrderedSet orderedSet];
    NSMutableDictionary *lists = [NSMutableDictionary dictionary];
    for (NSUInteger rank = 0; rank < kLists; rank++) for (SGDJChoice *one in fitting) if (rank < one.sources.count && sources.count < kLists) [sources addObject:one.sources[rank]];
    for (SGDJChoice *one in fitting) [lists addEntriesFromDictionary:one.lists];
    SGDJChoice *made = choice(SGDJHeardPlaylists, request.words, sources.array);
    made.lists = lists;
    return made;
}

SGDJChoice *SGDJBestAndMore(SGDJHearing *hearing, NSSet<NSString *> *tried) {
    SGDJChoice *best = SGDJBest(hearing, tried);
    if (best.heard != SGDJHeardPlaylists || !best) return best;
    SGDJChoice *next = SGDJBest(hearing, [tried ?: NSSet.set setByAddingObjectsFromArray:best.sources]);
    if (next.heard == SGDJHeardPlaylists && (best.loose || !next.loose)) best.more = next.sources;
    return best;
}

NSArray<NSString *> *SGDJFollowing(SGDJChoice *choice, NSArray<NSString *> *set) {
    enum { kRadios = 3 };
    NSMutableOrderedSet<NSString *> *all = [NSMutableOrderedSet orderedSetWithArray:choice.more ?: @[]];
    if (choice && (choice.heard == SGDJHeardArtist || choice.heard == SGDJHeardAlbum)) for (NSString *source in choice.sources) [all addObject:SGDJStation(source)];
    for (NSString *song in [set subarrayWithRange:NSMakeRange(0, MIN(set.count, (NSUInteger)kRadios))]) [all addObject:SGDJStation(song)];
    [all minusSet:[NSSet setWithArray:choice.sources ?: @[]]];
    return all.array;
}
