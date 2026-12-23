#import "SGDJLines.h"
#import <NaturalLanguage/NaturalLanguage.h>
#import "Shared/ListeningStats/SGPlayLog.h"

typedef struct { SGDJFacts needs; __unsafe_unretained NSString *text; } Line;
// Each says what the set is, and ends there: it goes with every line of kFirst. Those that need nothing are for a set of which
// nothing is known. Written to be heard: a host who knows the listener, in few words. They say nothing of how the listener feels.
static const Line kSet[] = {
    {0, @"Let's get some music going."},
    {0, @"Got a fresh set for you."},
    {0, @"Here are a few I picked for you."},
    {0, @"New set, coming right up."},
    {SGDJFactAsked, @"You asked for {request}, you got it."},
    {SGDJFactAsked, @"{request}, coming right up."},
    {SGDJFactAsked, @"Here's what I found for {request}."},
    {SGDJFactAsked, @"You wanted {request}, so here we go."},
    {SGDJFactKnown, @"Here are a few you already know."},
    {SGDJFactKnown, @"Here are some of your favorites."},
    {SGDJFactKnown, @"Time for some songs you know."},
    {SGDJFactKnown, @"Let's go with a few you know."},
    {SGDJFactKnown, @"You'll know these ones."},
    {SGDJFactMostPlayed, @"Here are some of your most played songs."},
    {SGDJFactMostPlayed, @"These are the ones you keep coming back to."},
    {SGDJFactMostPlayed, @"You've had these on a lot lately."},
    {SGDJFactMostPlayed, @"Let's hear the songs you play the most."},
    {SGDJFactNew, @"Time for something new."},
    {SGDJFactNew, @"Here are some you may not have heard yet."},
    {SGDJFactNew, @"Let's find you something new."},
    {SGDJFactNew, @"I've got a few new ones for you."},
    {SGDJFactNew, @"Let's see if there's a new favorite in here."},
    {SGDJFactPopular, @"Here's what a lot of people are playing."},
    {SGDJFactPopular, @"Let's check in on the hits."},
    {SGDJFactPopular, @"Time for some of the big hits."},
    {SGDJFactPopular, @"Here are a few crowd favorites."},
    {SGDJFactListed, @"Let's dip into {playlist}."},
    {SGDJFactListed, @"Here are a few from {playlist}."},
    {SGDJFactListed, @"These come straight from {playlist}."},
    {SGDJFactListed, @"Let's see what's in {playlist}."},
    {SGDJFactDecade, @"Here's some music from the {decade}s."},
    {SGDJFactDecade, @"How about something from the {decade}s?"},
    {SGDJFactDecade, @"Let's hear a few from the {decade}s."},
    {SGDJFactPast, @"Let's go back to the {decade}s."},
    {SGDJFactPast, @"Taking it back to the {decade}s."},
    {SGDJFactGenre, @"How about some {genre}?"},
    {SGDJFactGenre, @"Time for some {genre}."},
    {SGDJFactGenre, @"Let's put on some {genre}."},
    {SGDJFactGenre, @"Here's some {genre} for you."},
    {SGDJFactMood, @"Here's some {mood} music."},
    {SGDJFactMood, @"Let's put on some {mood} music."},
    {SGDJFactMood, @"I've got a theme for this one: {mood}."},
    {SGDJFactMood, @"The theme this time: {mood}."},
    {SGDJFactUsual, @"Here's something close to what you usually play."},
    {SGDJFactUsual, @"This one should sound like you."},
    {SGDJFactUsual, @"Let's go with your kind of music."},
    {SGDJFactUsual, @"This one's right up your alley."},
    {SGDJFactLike, @"Here's more like {seed}."},
    {SGDJFactLike, @"If you like {seed}, this one's for you."},
    {SGDJFactLike, @"Here are a few in the style of {seed}."},
    {SGDJFactLike, @"How about some music like {seed}?"},
    {SGDJFactLike, @"Let's hear what goes well with {seed}."},
    {SGDJFactListening, @"I see you've been listening to {seed}. Here's more like that."},
    {SGDJFactListening, @"You've had {seed} on lately, so here's more like it."},
    {SGDJFactListening, @"Been listening to {seed}, I see. Here's more of that sound."},
    {SGDJFactAround, @"Let's build a set around one song."},
    {SGDJFactAround, @"Here's one song, and then more like it."},
    {SGDJFactAround, @"This one starts with a song and goes from there."},
    {SGDJFactAround, @"One song first, then a few that go with it."},
    {SGDJFactGoesOn, @"Here's some more of what you like."},
    {SGDJFactGoesOn, @"A few more like that."},
    {SGDJFactGoesOn, @"Let's keep this going."},
    {SGDJFactGoesOn, @"More where that came from."},
    {SGDJFactGoesOn, @"And on we go with a few more."},
    {SGDJFactGoesOn | SGDJFactAsked, @"Still going with {request}."},
    {SGDJFactGoesOn | SGDJFactAsked, @"Sticking with {request}."},
    {SGDJFactGoesOn | SGDJFactNew, @"A few more new ones."},
    {SGDJFactGoesOn | SGDJFactNew, @"Here are some more you may not know."},
    {SGDJFactGoesOn | SGDJFactKnown, @"A few more you know."},
    {SGDJFactGoesOn | SGDJFactKnown, @"And some more of your favorites."},
    {SGDJFactGoesOn | SGDJFactPopular, @"A few more of the hits."},
    {SGDJFactGoesOn | SGDJFactPopular, @"And some more that a lot of people are playing."},
};
static NSString *const kFirst[] = {
    @"First up, {song} by {artist}.",
    @"Kicking off with {song} by {artist}.",
    @"Starting with {song} by {artist}.",
    @"Here's {artist} with {song}.",
    @"This is {song} by {artist}.",
    @"Let's start with {song} by {artist}.",
};
enum { kSetCount = sizeof kSet / sizeof kSet[0], kFirstCount = sizeof kFirst / sizeof kFirst[0] };

NSArray<NSString *> *SGDJSetLines(void) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSUInteger i = 0; i < kSetCount; i++) [all addObject:kSet[i].text];
    return all;
}
NSArray<NSString *> *SGDJFirstSongLines(void) { return [NSArray arrayWithObjects:kFirst count:kFirstCount]; }

// "Here" of "Here's" and of "Here are".
static NSString *firstWord(NSString *sentence) {
    return [sentence componentsSeparatedByCharactersInSet:NSCharacterSet.letterCharacterSet.invertedSet].firstObject;
}

// One of `lines` that is not in `last` and starts with another word than the last sentence of `before`: "Here's some Rock for
// you. Here's Queen with ..." sounds read out.
static NSString *lineAfter(NSString *before, NSArray<NSString *> *lines, NSArray<NSString *> *last, double (^random)(void)) {
    NSString *word = firstWord([before componentsSeparatedByString:@". "].lastObject);
    NSMutableArray<NSString *> *able = [NSMutableArray array];
    for (NSString *line in lines) if (![last containsObject:line] && !(word.length && [firstWord(line) isEqualToString:word])) [able addObject:line];
    return able[MIN((NSUInteger)(random() * able.count), able.count - 1)];
}

NSArray<NSString *> *SGDJIntroduction(SGDJFacts facts, NSArray<NSString *> *last, double (^random)(void)) {
    NSMutableArray<NSString *> *able = [NSMutableArray array];
    for (NSUInteger i = 0; i < kSetCount; i++) {
        SGDJFacts needs = kSet[i].needs;
        if ((facts ^ needs) & SGDJFactGoesOn) continue;
        if (facts & SGDJFactGoesOn ? (needs & facts) == needs : facts & SGDJFactAsked ? needs == SGDJFactAsked : needs ? (needs & facts) != 0 : !facts) [able addObject:kSet[i].text];
    }
    NSString *set = lineAfter(nil, able, last, random);
    if (facts & SGDJFactGoesOn && random() < 0.5) return @[set];
    return @[set, lineAfter(set, SGDJFirstSongLines(), last, random)];
}

#pragma mark - What is true of a set

static BOOL matches(NSString *text, NSString *pattern) { return [text rangeOfString:pattern options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound; }

NSString *SGDJTopic(SGDJAbout about, NSString *name) {
    if (about == SGDJAboutNothing || about == SGDJAboutDaily || !matches(name ?: @"", @"^\\S.* Mix$")) return nil;
    NSString *topic = [name substringToIndex:name.length - 4];
    if (matches(topic, @"\\bmix\\b")) return nil;
    // Of two digits only those of the last century: the 20s can be either.
    if (about == SGDJAboutDecade) return matches(topic, @"^([3-9]0|(19|20)[0-9]0)s$") ? [topic substringToIndex:topic.length - 1] : nil;
    // A longer one is a title, "Songs to Sing in the Car", that no line has a place for.
    if (about == SGDJAboutMood && [topic componentsSeparatedByString:@" "].count > 2) return nil;
    return topic;
}

NSArray<SGPlay *> *SGDJOwnPlays(NSArray<SGPlay *> *plays, NSArray<SGPlay *> *chosen) {
    NSMutableDictionary<NSString *, NSMutableArray<SGPlay *> *> *byAddress = [NSMutableDictionary dictionary];
    for (SGPlay *one in chosen) {
        if (!byAddress[one.uri]) byAddress[one.uri] = [NSMutableArray array];
        [byAddress[one.uri] addObject:one];
    }
    return [plays filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SGPlay *play, NSDictionary *bindings) {
        // Both times are in whole seconds, and taken one after the other.
        for (SGPlay *one in byAddress[play.uri]) if (play.end >= one.end - one.ms / 1000 - 2 && play.end <= one.end + 2) return NO;
        return YES;
    }]];
}

NSArray<NSString *> *SGDJTopSongs(NSArray<SGPlay *> *plays, int64_t now, NSUInteger most) {
    NSCountedSet<NSString *> *counted = [NSCountedSet set];
    for (SGPlay *play in plays) if (play.end >= now - 30 * 86400 && [play.uri hasPrefix:@"spotify:track:"]) [counted addObject:play.uri];
    NSArray *uris = [counted.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [@([counted countForObject:b]) compare:@([counted countForObject:a])];
    }];
    return [uris subarrayWithRange:NSMakeRange(0, MIN(uris.count, most))];
}

NSSet<NSString *> *SGDJListened(NSArray<SGPlay *> *plays, int64_t now) {
    NSCountedSet<NSString *> *counted = [NSCountedSet set];
    for (SGPlay *play in plays) if (play.end >= now - 7 * 86400) {
        [counted addObject:play.uri];
        [counted addObject:play.artist];
    }
    return [counted objectsPassingTest:^BOOL(NSString *one, BOOL *stop) { return one.length && [counted countForObject:one] >= 3; }];
}

SGDJFacts SGDJFactsOf(SGDJSource *source, BOOL asked, NSString *song, NSSet<NSString *> *listened, NSInteger year, NSMutableDictionary<NSString *, NSString *> *names) {
    if (asked && source.name) {
        names[@"request"] = source.name;
        return SGDJFactAsked;
    }
    NSString *topic = SGDJTopic(source.about, source.name), *seed = source.seedName;
    SGDJFacts facts = 0;
    if (source.kind == SGDJKindMix) switch (topic ? source.about : SGDJAboutNothing) {
        case SGDJAboutDecade:
            names[@"decade"] = topic;
            facts = SGDJFactDecade | (topic.length == 2 || topic.integerValue < year / 10 * 10 ? SGDJFactPast : 0);
            break;
        case SGDJAboutGenre: names[@"genre"] = topic; facts = SGDJFactGenre; break;
        case SGDJAboutMood: names[@"mood"] = topic; facts = SGDJFactMood; break;
        case SGDJAboutArtist: seed = topic; break;
        default: facts = SGDJFactUsual;
    }
    if (source.kind == SGDJKindFamiliar) facts |= SGDJFactKnown;
    if ([source.uri isEqualToString:SGDJMostPlayed]) facts |= SGDJFactMostPlayed;
    if (source.kind == SGDJKindNew) facts |= SGDJFactNew;
    if (source.kind == SGDJKindPopular) facts |= SGDJFactPopular;
    if (source.kind != SGDJKindMix && [source.uri hasPrefix:@"spotify:playlist:"] && source.name && !matches(source.name, @"\\bmix\\b")) {
        names[@"playlist"] = source.name;
        facts |= SGDJFactListed;
    }
    if ([source.seed isEqualToString:song]) return facts | SGDJFactAround;
    if (!seed) return facts;
    names[@"seed"] = seed;
    // A song is known by its address, and an artist by the name, as Listening stats has no more.
    BOOL lately = [listened containsObject:[source.seed hasPrefix:@"spotify:track:"] ? source.seed : seed];
    return facts | SGDJFactLike | (lately ? SGDJFactListening : 0);
}

SGDJFacts SGDJFactsOfMore(SGDJSource *source, BOOL request, NSMutableDictionary<NSString *, NSString *> *names) {
    if (request) {
        names[@"request"] = source.name;
        return SGDJFactGoesOn | (source.name ? SGDJFactAsked : 0);
    }
    return SGDJFactGoesOn | (source.kind == SGDJKindNew ? SGDJFactNew : source.kind == SGDJKindFamiliar ? SGDJFactKnown : source.kind == SGDJKindPopular ? SGDJFactPopular : 0);
}

// Each goes before every line of kSet: none starts with a word that one of those starts with.
NSArray<NSString *> *SGDJLeadLines(SGDJLead lead) {
    return @[@[
        @"Hey, it's Vitrine, your DJ. Good to have you here.",
        @"Hi, I'm Vitrine, your DJ. Glad you're here.",
        @"Hey, I'm your DJ, Vitrine. Sit back and enjoy.",
    ], @[
        @"Okay, switching it up.",
        @"Alright, changing up the beat.",
        @"No worries, here's something different.",
        @"Not the mood? No problem.",
        @"Okay, new direction.",
        @"Fair enough, moving on.",
    ], @[
        @"Let me see what I can find.",
        @"Okay, let me look for that.",
        @"Hang on, I'll find you something.",
    ]][lead];
}

NSString *SGDJLeadLine(SGDJLead lead, NSString *last, double (^random)(void)) {
    NSMutableArray<NSString *> *lines = [SGDJLeadLines(lead) mutableCopy];
    [lines removeObject:last ?: @""];
    return lines[MIN((NSUInteger)(random() * lines.count), lines.count - 1)];
}

#pragma mark - How it is said

NSString *SGDJBaseOf(NSString *language) { return [language componentsSeparatedByString:@"-"].firstObject; }

// The language of a name in a script of its own, nil for one in Latin letters, which every voice reads.
static NSString *scriptOf(NSString *name) {
    static NSCharacterSet *other;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *letters = [NSCharacterSet.letterCharacterSet mutableCopy];
        [letters removeCharactersInRange:NSMakeRange(0, 0x370)];          // Latin
        [letters removeCharactersInRange:NSMakeRange(0x1E00, 0x100)];     // Latin with two accents, as in Vietnamese
        [letters removeCharactersInRange:NSMakeRange(0xFF21, 0x3A)];      // full-width Latin
        other = letters;
    });
    return [name rangeOfCharacterFromSet:other].location == NSNotFound ? nil : [NLLanguageRecognizer dominantLanguageForString:name];
}

NSArray<NSArray<NSString *> *> *SGDJPieces(NSString *line, NSDictionary<NSString *, NSString *> *names, NSString *voice) {
    NSMutableArray<NSArray<NSString *> *> *pieces = [NSMutableArray array];
    NSMutableString *text = [NSMutableString string];
    void (^end)(void) = ^{
        // Punctuation alone, left between two names, is not said.
        if ([text rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location != NSNotFound) [pieces addObject:@[[text copy]]];
        [text setString:@""];
    };
    NSScanner *scanner = [NSScanner scannerWithString:line];
    scanner.charactersToBeSkipped = nil;
    while (!scanner.atEnd) {
        NSString *plain, *key;
        if ([scanner scanUpToString:@"{" intoString:&plain]) [text appendString:plain];
        if (![scanner scanString:@"{" intoString:NULL]) break;
        [scanner scanUpToString:@"}" intoString:&key];
        [scanner scanString:@"}" intoString:NULL];
        NSString *name = names[key] ?: @"", *language = scriptOf(name);
        if (!language || [SGDJBaseOf(language) isEqualToString:SGDJBaseOf(voice)]) { [text appendString:name]; continue; }
        end();
        [pieces addObject:@[name, language]];
    }
    end();
    return pieces;
}

NSString *SGDJSpokenTitle(NSString *title) {
    static NSRegularExpression *extra;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *words = @"(feat\\.?|ft\\.?|with|remaster(ed)?|live|version|edit|mix|remix|mono|stereo|deluxe|from|bonus|acoustic)";
        extra = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\\s+([(\\[][^)\\]]*\\b%@\\b[^)\\]]*[)\\]]|-\\s[^-]*\\b%@\\b.*$)", words, words]
                                                          options:NSRegularExpressionCaseInsensitive error:NULL];
    });
    return !title ? nil : [extra stringByReplacingMatchesInString:title options:0 range:NSMakeRange(0, title.length) withTemplate:@""];
}

double SGDJSingingStart(id json) {
    NSDictionary *lyrics = [json isKindOfClass:NSDictionary.class] ? json[@"lyrics"] : nil;
    if (![lyrics isKindOfClass:NSDictionary.class] || ![lyrics[@"lines"] isKindOfClass:NSArray.class] || [lyrics[@"syncType"] isEqual:@"UNSYNCED"]) return -1;
    for (NSDictionary *line in lyrics[@"lines"]) {
        if (![line isKindOfClass:NSDictionary.class] || ![line[@"words"] isKindOfClass:NSString.class]) return -1;
        if ([line[@"words"] rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound) return [line[@"startTimeMs"] doubleValue] / 1000;   // not "♪"
    }
    return -1;
}
