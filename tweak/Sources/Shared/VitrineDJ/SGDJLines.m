#import "SGDJLines.h"
#import "SGDJSeason.h"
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
    {0, @"I've got a set lined up for you."},
    {0, @"Time for some music."},
    {0, @"How about a few songs?"},
    {0, @"Ready for some music?"},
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
    {SGDJFactBefore, @"Here are some songs you used to play a lot."},
    {SGDJFactBefore, @"Let's go back to songs you played a lot before."},
    {SGDJFactBefore, @"Do you remember these?"},
    {SGDJFactSaved, @"Here are some of your Liked Songs."},
    {SGDJFactSaved, @"You liked all of these."},
    {SGDJFactSaved, @"Let's play some songs you liked."},
    {SGDJFactFind, @"Let's start with one I played you before."},
    {SGDJFactFind, @"I played you this first one before. After it, songs you know."},
    {SGDJFactFind, @"One from an earlier set first, then songs you know."},
    {SGDJFactFind, @"You heard this first one from me before. The rest you know."},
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
    {SGDJFactMoment, @"This one fits the moment."},
    {SGDJFactMoment, @"Here's something for right now."},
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
    {SGDJFactQueued, @"You put on {seed}, so here's more like it."},
    {SGDJFactQueued, @"Good pick, {seed}. Let's stay with that."},
    {SGDJFactQueued, @"You chose {seed}, and these go well with it."},
    {SGDJFactLiked, @"You liked {seed}, so here's more like it."},
    {SGDJFactLiked, @"Since you liked {seed}, try these."},
    {SGDJFactLiked, @"I saw you liked {seed}. Here's more of that."},
    {SGDJFactEnded, @"That was {seed}. Here's more like it."},
    {SGDJFactEnded, @"That was {seed}, and these go well with it."},
    {SGDJFactEnded, @"You just heard {seed}. Let's stay with that sound."},
    {SGDJFactBest, @"Here are some of the best {genre} songs of {year}."},
    {SGDJFactBest, @"Let's look back at the {genre} songs of {year}."},
    {SGDJFactBest, @"These {genre} songs stood out in {year}."},
    {SGDJFactBest, @"Did you hear these {genre} songs in {year}?"},
    {SGDJFactChristmas, @"It's December, so here's some Christmas music."},
    {SGDJFactChristmas, @"How about some Christmas songs?"},
    {SGDJFactChristmas, @"Let's put on some Christmas music."},
    {SGDJFactChristmas, @"Time for a few Christmas songs."},
    {SGDJFactHalloween, @"Halloween is close, so here are some songs for it."},
    {SGDJFactHalloween, @"How about some Halloween music?"},
    {SGDJFactHalloween, @"Let's put on some Halloween music."},
    {SGDJFactHalloween, @"Time for a few Halloween songs."},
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
    {SGDJFactGoesOn | SGDJFactNear, @"More songs close to what you asked for."},
    {SGDJFactGoesOn | SGDJFactNear, @"These go well with what you asked for."},
    {SGDJFactGoesOn | SGDJFactNear | SGDJFactAsked, @"Staying close to {request}."},
    {SGDJFactGoesOn | SGDJFactNear | SGDJFactAsked, @"Here's more that goes with {request}."},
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
    @"We open with {song} by {artist}.",
    @"The first one is {song} by {artist}.",
    @"Up first, {artist} with {song}.",
    @"And now, {song} by {artist}.",
    @"Next, {song} by {artist}.",
    @"Coming up, {song} by {artist}.",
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

// One of `lines` that is not in `said`, nil when all are. It starts with another word than the last sentence of `before` if it can: "Here's some
// Rock for you. Here's Queen with ..." sounds read out.
static NSString *lineAfter(NSString *before, NSArray<NSString *> *lines, NSArray<NSString *> *said, double (^random)(void)) {
    NSString *word = firstWord([before componentsSeparatedByString:@". "].lastObject);
    NSMutableArray<NSString *> *able = [NSMutableArray array], *alike = [NSMutableArray array];
    for (NSString *line in lines) if (![said containsObject:line]) [word.length && [firstWord(line) isEqualToString:word] ? alike : able addObject:line];
    if (!able.count) able = alike;
    return able.count ? able[MIN((NSUInteger)(random() * able.count), able.count - 1)] : nil;
}

NSArray<NSString *> *SGDJIntroduction(SGDJFacts facts, NSArray<NSString *> *said, double (^random)(void)) {
    NSMutableArray<NSString *> *able = [NSMutableArray array], *any = [NSMutableArray array];
    for (NSUInteger i = 0; i < kSetCount; i++) {
        SGDJFacts needs = kSet[i].needs;
        if (!needs) [any addObject:kSet[i].text];
        if ((facts ^ needs) & (SGDJFactGoesOn | SGDJFactNear)) continue;
        if (facts & SGDJFactGoesOn ? (needs & facts) == needs : facts & SGDJFactAsked ? needs == SGDJFactAsked : needs ? (needs & facts) != 0 : !facts) [able addObject:kSet[i].text];
    }
    NSString *set = lineAfter(nil, able, said, random);
    if (!set && !(facts & SGDJFactGoesOn)) set = lineAfter(nil, any, said, random);
    if (set && facts & SGDJFactGoesOn && random() < 0.5) return @[set];
    // There are more of these than sets whose lines are kept, so one is always left.
    NSString *song = lineAfter(set, SGDJFirstSongLines(), said, random);
    return set ? @[set, song] : @[song];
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

// Those counted `least` times or more, the most counted first.
static NSArray<NSString *> *mostOf(NSCountedSet<NSString *> *counted, NSUInteger least) {
    NSSet *enough = [counted objectsPassingTest:^BOOL(NSString *uri, BOOL *stop) { return [counted countForObject:uri] >= least; }];
    return [enough.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [@([counted countForObject:b]) compare:@([counted countForObject:a])];
    }];
}

NSArray<NSString *> *SGDJTopSongs(NSArray<SGPlay *> *plays, int64_t now, NSUInteger most) {
    NSCountedSet<NSString *> *counted = [NSCountedSet set];
    for (SGPlay *play in plays) if (play.end >= now - 30 * 86400 && [play.uri hasPrefix:@"spotify:track:"]) [counted addObject:play.uri];
    NSArray<NSString *> *uris = mostOf(counted, 1);
    return [uris subarrayWithRange:NSMakeRange(0, MIN(uris.count, most))];
}

NSArray<NSString *> *SGDJThrowbacks(NSArray<SGPlay *> *own, NSArray<SGPlay *> *all, int64_t now, NSUInteger most) {
    enum { kPlays = 5, kDays = 180 };
    NSCountedSet<NSString *> *counted = [NSCountedSet set];
    NSMutableDictionary<NSString *, SGPlay *> *any = [NSMutableDictionary dictionary];
    for (SGPlay *play in own) if ([play.uri hasPrefix:@"spotify:track:"]) {
        [counted addObject:play.uri];
        any[play.uri] = play;
    }
    // By name too: a play from the short history has no address, and a single and its album are two addresses.
    NSString *(^name)(SGPlay *) = ^(SGPlay *play) { return [NSString stringWithFormat:@"%@\n%@", play.title, play.artist].lowercaseString; };
    NSMutableSet<NSString *> *lately = [NSMutableSet set];
    for (SGPlay *play in all) if (play.end >= now - kDays * 86400) [lately addObjectsFromArray:@[play.uri, name(play)]];
    NSMutableArray<NSString *> *songs = [NSMutableArray array];
    for (NSString *song in mostOf(counted, kPlays)) {
        if (songs.count == most) break;
        if (![lately containsObject:song] && ![lately containsObject:name(any[song])]) [songs addObject:song];
    }
    return songs;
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
    if (source.cause && source.seedName) {
        names[@"seed"] = source.seedName;
        return source.cause == SGDJCauseLiked ? SGDJFactLiked : source.cause == SGDJCauseEnded ? SGDJFactEnded : SGDJFactQueued;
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
    if (source.kind == SGDJKindMix && source.fits) facts = (facts & ~SGDJFactUsual) | SGDJFactMoment;
    if (source.kind == SGDJKindYear) {
        NSArray<NSString *> *best = SGDJBestOf(source.name);
        names[@"genre"] = best.firstObject;
        names[@"year"] = best.lastObject;
        return best ? SGDJFactBest : 0;
    }
    if (source.kind == SGDJKindHoliday) return source.about == SGDJAboutHalloween ? SGDJFactHalloween : SGDJFactChristmas;
    if (source.kind == SGDJKindFamiliar) facts |= SGDJFactKnown;
    if ([source.uri isEqualToString:SGDJMostPlayed]) facts |= SGDJFactMostPlayed;
    if ([source.uri isEqualToString:SGDJThrowback]) facts |= SGDJFactBefore;
    if ([source.uri isEqualToString:SGDJLiked]) facts |= SGDJFactSaved;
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
        return SGDJFactGoesOn | (source.near ? SGDJFactNear : 0) | (source.name ? SGDJFactAsked : 0);
    }
    return SGDJFactGoesOn | (source.kind == SGDJKindNew ? SGDJFactNew : source.kind == SGDJKindFamiliar ? SGDJFactKnown : source.kind == SGDJKindPopular ? SGDJFactPopular : 0);
}

NSString *SGDJReason(SGDJSource *source, BOOL asked, NSMutableDictionary<NSString *, NSString *> *names) {
    names[@"seed"] = source.seedName;
    if ([source.uri isEqualToString:SGDJRequested]) {
        names[@"request"] = source.name;
        if (source.near) return source.name ? @"Close to {request}" : @"Close to what you asked for";
        return source.seedName ? @"You asked for more like {seed}" : source.name ? @"You asked for {request}" : @"What you asked for";
    }
    if (asked && source.kind == SGDJKindNew) return @"You asked for something new";
    if (asked && source.kind == SGDJKindFamiliar) return @"You asked for songs you know";
    if (asked && source.kind == SGDJKindPopular) return @"You asked for what is popular";
    if (source.cause && source.cause != SGDJCauseEnded && source.seedName) return source.cause == SGDJCauseLiked ? @"Because you liked {seed}" : @"Because you queued {seed}";
    if ([source.uri isEqualToString:SGDJTasters]) return @"Finding out what you're in the mood for";
    if ([source.uri isEqualToString:SGDJMostPlayed]) return @"Songs you played the most lately";
    if ([source.uri isEqualToString:SGDJThrowback]) return @"Songs you used to play a lot";
    if ([source.uri isEqualToString:SGDJLiked]) return @"From your Liked Songs";
    if (source.name && !matches(source.name, @"\\bmix\\b")) names[@"playlist"] = source.name;
    BOOL listed = names[@"playlist"] != nil;
    NSString *topic = SGDJTopic(source.about, source.name);
    switch (source.kind) {
        case SGDJKindNow: return @"From your daylist";
        case SGDJKindFamiliar: return listed ? @"Songs you know, from {playlist}" : @"Songs you know";
        case SGDJKindNew: return listed ? @"New picks for you, from {playlist}" : @"New picks for you";
        case SGDJKindPopular: return listed ? @"Popular songs, from {playlist}" : @"Popular songs";
        case SGDJKindRadio: return source.seedName ? @"More like {seed}" : @"More like a song you know";
        case SGDJKindHoliday: return source.about == SGDJAboutHalloween ? @"Halloween music" : @"Christmas music";
        case SGDJKindYear: {
            NSArray<NSString *> *best = SGDJBestOf(source.name);
            names[@"genre"] = best.firstObject;
            names[@"year"] = best.lastObject;
            return best ? @"The best {genre} songs of {year}" : @"Popular songs";
        }
        case SGDJKindMix: break;
    }
    if (!topic && source.fits) return @"Picked for right now";
    if (!topic) return @"Close to what you usually play";
    switch (source.about) {
        case SGDJAboutDecade: names[@"decade"] = topic; return @"The {decade}s, made for you";
        case SGDJAboutGenre: names[@"genre"] = topic; return @"{genre}, made for you";
        case SGDJAboutMood: names[@"mood"] = topic; return @"{mood}, made for you";
        default: names[@"seed"] = topic; return @"More like {seed}";   // an artist's
    }
}

// Each goes before every line of kSet: none starts with a word that one of those starts with.
NSArray<NSString *> *SGDJLeadLines(SGDJLead lead) {
    return @[@[
        @"Hey, it's Vitrine, your DJ. Good to have you here.",
        @"Hi, I'm Vitrine, your DJ. Glad you're here.",
        @"Hey, I'm your DJ, Vitrine. Sit back and enjoy.",
        @"Hello, this is Vitrine, your DJ. Nice of you to stop by.",
        @"Vitrine here, your DJ. Great to have you along.",
        @"Hello there, it's Vitrine, your DJ. Music is on its way.",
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
        @"Sure, give me a second.",
        @"On it, just a moment.",
        @"Alright, I'm looking for that.",
    ]][lead];
}

NSArray<NSString *> *SGDJNamedLines(void) {
    return @[
        @"Hey {name}, it's Vitrine, your DJ. Good to have you here.",
        @"Hi {name}, I'm Vitrine, your DJ. Glad you're here.",
        @"Hello {name}, this is Vitrine, your DJ. Nice of you to stop by.",
        @"Vitrine here, your DJ. Great to have you along, {name}.",
    ];
}

NSString *SGDJLeadLine(SGDJLead lead, BOOL named, NSArray<NSString *> *said, double (^random)(void)) {
    NSString *line = named && lead == SGDJLeadGreeting && random() < 0.5 ? lineAfter(nil, SGDJNamedLines(), said, random) : nil;
    return line ?: lineAfter(nil, SGDJLeadLines(lead), said, random);
}

NSString *SGDJNameOf(id stored) {
    if (![stored isKindOfClass:NSString.class]) return nil;
    NSArray<NSString *> *words = [stored componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *name = [[words filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]] componentsJoinedByString:@" "];
    enum { kLongest = 40 };
    if (name.length > kLongest) name = [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:kLongest].location];
    return name.length ? name : nil;
}

#pragma mark - Written by an AI

NSString *SGDJWritingAsked(NSString *text, NSString *language) {
    return [NSString stringWithFormat:@"You are a warm radio DJ who speaks to one listener. Say this introduction in your own fresh words, in %@, as natural spoken text. "
        @"Keep its meaning, and every name of a song, artist, genre or playlist exactly as written. Add no facts, no opinions about the music and no other names. "
        @"Never call it a mix. One or two short sentences, at most 30 words. Answer with the introduction only.\n\nThe introduction: %@", language, text];
}

NSString *SGDJWritten(NSString *answer, NSString *line, NSDictionary<NSString *, NSString *> *names, NSString *language) {
    // Stars and lines are how a model sets off names and parts, and are not said.
    NSString *plain = [answer stringByReplacingOccurrencesOfString:@"*" withString:@""];
    plain = [plain stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, plain.length)];
    NSMutableString *text = [[plain stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \"“”„«»"]] mutableCopy];
    if (!text.length || [text containsString:@"{"]) return nil;
    NSMutableArray<NSString *> *places = [NSMutableArray array];
    for (NSString *key in names) if (names[key].length && [line containsString:[NSString stringWithFormat:@"{%@}", key]]) [places addObject:key];
    // The longest first: a title can hold the artist's name. A name put in its place is out of the way of the next.
    [places sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [@(names[b].length) compare:@(names[a].length)]; }];
    BOOL unspaced = [@[@"ja", @"zh", @"ko"] containsObject:SGDJBaseOf(language)];   // no space, or an ending, after a name
    unichar mark = 0xE000;   // of no script
    for (NSString *key in places) {
        NSString *pattern = [NSRegularExpression escapedPatternForString:names[key]];
        if (!unspaced) {
            // As a whole word ("90s" and "90er" hold the decade), and with the quotation marks around it, which are not said. The apostrophe of
            // "d'Angèle" is none.
            pattern = [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])%@(?!%@)", pattern, [key isEqualToString:@"decade"] ? @"\\p{N}" : @"[\\p{L}\\p{N}]"];
            pattern = [NSString stringWithFormat:@"(?<![\\p{L}\\p{N}])['‘’]%@['’](?!\\p{L})|(?:«\\s|[\"“”„«»])?%@(?:\\s»|[\"“”«»])?", pattern, pattern];
        }
        NSRange found = [text rangeOfString:pattern options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
        if (found.location == NSNotFound) return nil;
        [text replaceCharactersInRange:found withString:[NSString stringWithCharacters:&mark length:1]];
        mark++;
    }
    NSString *left = [[NSRegularExpression regularExpressionWithPattern:@"\\{\\w+\\}" options:0 error:NULL] stringByReplacingMatchesInString:line options:0 range:NSMakeRange(0, line.length) withTemplate:@""];
    if (text.length > 60 + 2 * left.length || matches(text, @"\\bmix(es)?\\b|\\d|[\"“”„«»]|https?:")) return nil;
    if (![language hasPrefix:@"de"]) {
        // A word with a capital that starts no sentence, and is not in the line.
        NSRegularExpression *capital = [NSRegularExpression regularExpressionWithPattern:@"(?<![.!?…:—–-])(?<=\\s)\\p{Lu}\\p{L}+" options:0 error:NULL];
        for (NSTextCheckingResult *one in [capital matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
            NSString *before = [[text substringToIndex:one.range.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (matches(before, @"[.!?…:—–-]$")) continue;
            if (![left containsString:[text substringWithRange:one.range]]) return nil;
        }
    }
    mark = 0xE000;
    for (NSString *key in places) {
        [text replaceOccurrencesOfString:[NSString stringWithCharacters:&mark length:1] withString:[NSString stringWithFormat:@"{%@}", key] options:0 range:NSMakeRange(0, text.length)];
        mark++;
    }
    return text;
}

#pragma mark - How it is said

NSString *SGDJFilled(NSString *line, NSDictionary<NSString *, NSString *> *names) {
    // One pass: a title can hold what looks like the place of another name.
    NSMutableString *text = [NSMutableString string];
    NSUInteger from = 0;
    for (NSTextCheckingResult *place in [[NSRegularExpression regularExpressionWithPattern:@"\\{(\\w+)\\}" options:0 error:NULL] matchesInString:line options:0 range:NSMakeRange(0, line.length)]) {
        [text appendString:[line substringWithRange:NSMakeRange(from, place.range.location - from)]];
        [text appendString:names[[line substringWithRange:[place rangeAtIndex:1]]] ?: @""];
        from = NSMaxRange(place.range);
    }
    [text appendString:[line substringFromIndex:from]];
    return text;
}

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
        if ([line[@"words"] rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound)   // not "♪"
            return [line[@"startTimeMs"] respondsToSelector:@selector(doubleValue)] ? [line[@"startTimeMs"] doubleValue] / 1000 : -1;
    }
    return -1;
}
