#import "SGDJSets.h"
#import "SGDJTaste.h"

NSString *const SGDJMostPlayed = @"vitrine:most-played";
NSString *const SGDJThrowback = @"vitrine:throwback";
NSString *const SGDJLiked = @"spotify:collection:tracks";
NSString *const SGDJRequested = @"vitrine:request";
NSString *const SGDJTasters = @"vitrine:tasters";

@implementation SGDJSource
+ (instancetype)source:(NSString *)uri kind:(SGDJKind)kind {
    SGDJSource *source = [self new];
    source.uri = uri;
    source.kind = kind;
    source.share = 1;
    return source;
}
@end

// A radio is made from each familiar set, and comes next.
static const SGDJKind kTurns[] = { SGDJKindNow, SGDJKindFamiliar, SGDJKindRadio, SGDJKindNew, SGDJKindMix, SGDJKindFamiliar, SGDJKindRadio, SGDJKindNew, SGDJKindMix, SGDJKindPopular };
enum { kTurnCount = sizeof(kTurns) / sizeof(kTurns[0]) };

static SGDJSource *weighted(NSArray<SGDJSource *> *sources, NSDictionary<NSString *, NSNumber *> *taste, double (^random)(void)) {
    double total = 0;
    for (SGDJSource *source in sources) total += source.share * exp2([taste[source.uri] doubleValue]);
    double at = random() * total;
    for (SGDJSource *source in sources) {
        at -= source.share * exp2([taste[source.uri] doubleValue]);
        if (at < 0) return source;
    }
    return sources.lastObject;
}

SGDJSource *SGDJNextSource(NSArray<SGDJSource *> *sources, NSUInteger set, NSString *last,
                           NSDictionary<NSString *, NSNumber *> *taste, double (^random)(void)) {
    SGDJSource *again;
    NSMutableArray<SGDJSource *> *leaning = [NSMutableArray array];
    for (SGDJSource *source in sources) {
        if (source.spent || source.missed) continue;
        if ([source.uri isEqualToString:last]) again = source;
        if (!source.leaning || source.leaning < leaning.firstObject.leaning) continue;
        if (source.leaning > leaning.firstObject.leaning) [leaning removeAllObjects];
        [leaning addObject:source];
    }
    if (leaning.count) return weighted(leaning, taste, random);
    // A kind that is skipped a lot gives up some of its turns, unless there is no other.
    NSMutableIndexSet *passes = [NSMutableIndexSet indexSet];
    for (NSInteger kind = 0; kind < SGDJKinds; kind++) {
        NSNumber *keeps = taste[SGDJKindSubject(kind)];
        if (keeps && keeps.doubleValue < 1 && random() >= keeps.doubleValue) [passes addIndex:kind];
    }
    for (SGDJKind kind = SGDJKindHoliday; kind <= SGDJKindYear; kind++) {
        if ([passes containsIndex:kind]) continue;
        NSMutableArray *able = [NSMutableArray array];
        BOOL before = NO;
        for (SGDJSource *source in sources) {
            if (source.kind != kind) continue;
            before |= [source.uri isEqualToString:last];
            if (!source.held && !source.spent && !source.missed) [able addObject:source];
        }
        // For holiday music, one in four of the sets that can be.
        if (able.count && !before && random() * ((kind == SGDJKindHoliday ? SGDJHolidayEvery : SGDJYearEvery) - 1) < 1) return weighted(able, taste, random);
    }
    for (int held = 0; held < 2; held++) {
        for (NSUInteger turn = 0; turn < 2 * kTurnCount; turn++) {
            SGDJKind kind = kTurns[(set + turn) % kTurnCount];
            if (turn < kTurnCount && [passes containsIndex:kind]) continue;
            NSMutableArray *able = [NSMutableArray array];
            for (SGDJSource *source in sources) if (source.kind == kind && source.held == held && !source.spent && !source.missed && source != again) [able addObject:source];
            if (able.count) return weighted(able, taste, random);
        }
        if (again && again.held == held) return again;
    }
    return nil;
}

NSArray<SGDJSource *> *SGDJUnalike(NSArray<SGDJSource *> *sources, NSString *last, NSUInteger most, double (^random)(void)) {
    static const SGDJKind order[] = { SGDJKindMix, SGDJKindPopular, SGDJKindNew, SGDJKindRadio, SGDJKindFamiliar, SGDJKindNow, SGDJKindHoliday, SGDJKindYear };
    NSMutableArray<NSMutableArray<SGDJSource *> *> *kinds = [NSMutableArray array];
    NSMutableArray<SGDJSource *> *late;
    for (NSUInteger i = 0; i < SGDJKinds; i++) {
        NSMutableArray<SGDJSource *> *kind = [NSMutableArray array];
        BOOL lasts = NO;
        for (SGDJSource *source in sources) if (source.kind == order[i]) {
            if ([source.uri isEqualToString:last]) lasts = YES;
            else if (!source.held && !source.spent) [kind addObject:source];
        }
        if (lasts) late = kind;
        else [kinds addObject:kind];
    }
    if (late) [kinds addObject:late];
    NSMutableArray<SGDJSource *> *unalike = [NSMutableArray array];
    for (BOOL some = YES; some;) {
        some = NO;
        for (NSMutableArray<SGDJSource *> *kind in kinds) {
            if (!kind.count || unalike.count == most) continue;
            SGDJSource *source = weighted(kind, nil, random);
            [kind removeObjectIdenticalTo:source];
            [unalike addObject:source];
            some = YES;
        }
    }
    return unalike;
}

NSUInteger SGDJKnownSongs(SGDJSource *mix, NSArray<SGDJSource *> *sources) {
    NSMutableSet<NSString *> *known = [NSMutableSet set];
    for (SGDJSource *source in sources) if (source.kind == SGDJKindFamiliar) [known addObjectsFromArray:source.artists ?: @[]];
    NSUInteger songs = 0;
    for (NSString *artist in mix.artists) songs += [known containsObject:artist];
    return songs;
}

BOOL SGDJWanted(NSArray<SGDJSource *> *sources) {
    for (SGDJSource *source in sources) if (source.leaning && !source.spent && !source.missed) return YES;
    return NO;
}

double SGDJFitting(NSArray<SGDJSource *> *sources) {
    double fit = 0, others = 0;
    if (SGDJWanted(sources)) return 0;
    for (SGDJSource *source in sources) if (source.kind == SGDJKindMix && !source.spent && !source.missed) *(source.fits ? &fit : &others) += source.share;
    return fit > 0 && others > fit ? log2(others / fit) : 0;
}

void SGDJJudge(SGDJSource *mix, NSMutableArray<SGDJSource *> *sources, BOOL complete, NSUInteger looks) {
    BOOL some = NO;
    for (SGDJSource *source in sources) if (source.kind == SGDJKindFamiliar) {
        some |= source.artists.count > 0;
        complete &= source.artists.count > 0;
    }
    BOOL told = some && mix.artists.count;
    if (told && SGDJKnownSongs(mix, sources) * 100 >= SGDJKnownPercent * mix.tracks.count) {
        mix.unproven = NO;
        return;
    }
    told &= complete;
    if (told) [sources removeObject:mix];
    if (told && looks < SGDJLooks) return;
    for (SGDJSource *source in sources) if (source.unproven) source.missed = YES;
}

NSArray<NSString *> *SGDJPickSongs(SGDJSource *source, NSSet<NSString *> *recent, NSUInteger most, double (^random)(void)) {
    if (source.ordered) {
        NSArray *tracks = source.tracks;
        NSUInteger count = MIN(tracks.count, most);
        source.tracks = [tracks subarrayWithRange:NSMakeRange(count, tracks.count - count)];
        return [tracks subarrayWithRange:NSMakeRange(0, count)];
    }
    NSMutableOrderedSet<NSString *> *left = [NSMutableOrderedSet orderedSetWithArray:source.tracks ?: @[]];
    [left minusSet:recent];
    NSMutableArray *songs = [NSMutableArray array];
    if (source.first) {
        [songs addObject:source.first];
        [left removeObject:source.first];
        source.first = nil;
    } else if (left.count < SGDJSetMinimum) return songs;
    NSUInteger from = source.matched ? MAX(most, left.count / 3) : left.count;
    for (; songs.count < most && left.count; from--) {
        NSUInteger count = MIN(from, left.count), i = MIN((NSUInteger)(random() * count), count - 1);
        [songs addObject:left[i]];
        [left removeObjectAtIndex:i];
    }
    return songs;
}

static const double kLeanMost = 1.6;
NSArray<NSString *> *SGDJLeaned(NSArray<NSString *> *songs, BOOL stays, NSUInteger most, double (^lean)(NSString *), double (^random)(void)) {
    if (songs.count <= most) return songs;
    NSMutableArray<NSString *> *left = [songs mutableCopy], *some = [NSMutableArray array];
    if (stays) {
        [some addObject:left[0]];
        [left removeObjectAtIndex:0];
    }
    // Against the others here, so that a listener who skips a lot does not make them all alike.
    NSMutableArray<NSNumber *> *leans = [NSMutableArray array], *chances = [NSMutableArray array];
    for (NSString *song in left) [leans addObject:@(lean(song))];
    double middle = [[leans valueForKeyPath:@"@avg.self"] doubleValue];
    for (NSNumber *one in leans) [chances addObject:@(exp2(MIN(kLeanMost, MAX(-kLeanMost, one.doubleValue - middle))))];
    while (some.count < most) {
        double at = random() * [[chances valueForKeyPath:@"@sum.self"] doubleValue];
        NSUInteger i = 0;
        while (i + 1 < left.count && (at -= chances[i].doubleValue) >= 0) i++;
        [some addObject:left[i]];
        [left removeObjectAtIndex:i];
        [chances removeObjectAtIndex:i];
    }
    return some;
}

NSArray<NSString *> *SGDJPickAsked(SGDJSource *request, NSArray<NSString *> *recent, NSSet<NSString *> *given, NSUInteger most) {
    if (request.ordered) return SGDJPickSongs(request, NSSet.set, most, ^{ return 0.0; });
    NSMutableOrderedSet<NSString *> *all = [NSMutableOrderedSet orderedSetWithArray:request.tracks ?: @[]];
    [all minusSet:given];
    NSMutableOrderedSet<NSString *> *songs = [all mutableCopy];
    [songs minusSet:[NSSet setWithArray:recent]];
    if (request.first) [songs insertObject:request.first atIndex:0];   // it stays where it is when it is there
    if (request.first) [songs moveObjectsAtIndexes:[NSIndexSet indexSetWithIndex:[songs indexOfObject:request.first]] toIndex:0];
    NSMutableOrderedSet<NSString *> *newest = [NSMutableOrderedSet orderedSet];   // each where it was played last
    for (NSString *song in recent.reverseObjectEnumerator) if ([all containsObject:song]) [newest addObject:song];
    for (NSString *song in newest.reverseObjectEnumerator) {
        if (songs.count >= MIN(most, (NSUInteger)SGDJAskedLeast)) break;
        [songs addObject:song];
    }
    if (given.count && !request.first && songs.count < SGDJSetMinimum) return @[];
    request.first = nil;
    return [songs.array subarrayWithRange:NSMakeRange(0, MIN(songs.count, most))];
}

SGDJSource *SGDJFollow(SGDJSource *request, NSArray<NSString *> *songs) {
    SGDJSource *source = [SGDJSource source:request.uri kind:request.kind];
    source.tracks = songs ?: @[];   // not nil, which would have the request itself looked up as a list
    source.name = request.name;
    source.seed = request.seed;
    source.seedName = request.seedName;
    source.near = [request.following.firstObject hasPrefix:@"spotify:station:"];
    NSArray<NSString *> *others = [request.following subarrayWithRange:NSMakeRange(1, request.following.count - 1)];
    source.following = songs ? others : [others arrayByAddingObject:request.following[0]];
    return source;
}

NSArray<NSString *> *SGDJSetOf(NSArray<NSString *> *songs, NSDictionary<NSString *, NSNumber *> *lengths, BOOL asked, double (^random)(void)) {
    double target = (asked ? 30 + 10 * random() : 14 + 6 * random()) * 60, sum = 0, nearest = INFINITY;
    NSUInteger least = MIN(songs.count, (NSUInteger)(asked ? SGDJAskedLeast : SGDJSetLeast)), most = MIN(songs.count, (NSUInteger)(asked ? SGDJAskedMost : SGDJSetMost)), count = least;
    for (NSUInteger i = 0; i < most; i++) {
        sum += [lengths[songs[i]] ?: @(3.5 * 60) doubleValue];
        if (i + 1 < least || fabs(sum - target) >= nearest) continue;
        nearest = fabs(sum - target);
        count = i + 1;
    }
    return [songs subarrayWithRange:NSMakeRange(0, count)];
}

NSArray<NSString *> *SGDJSpread(NSArray<NSString *> *songs, NSUInteger most) {
    if (songs.count <= most) return songs;
    NSMutableArray<NSString *> *some = [NSMutableArray array];
    for (NSUInteger i = 0; i < most; i++) [some addObject:songs[i * songs.count / most]];
    return some;
}

NSArray<NSString *> *SGDJShuffled(NSArray<NSString *> *songs, double (^random)(void)) {
    NSMutableArray<NSString *> *left = [songs mutableCopy];
    for (NSUInteger i = left.count; i > 1; i--) [left exchangeObjectAtIndex:i - 1 withObjectAtIndex:(NSUInteger)(random() * i)];
    return left;
}

NSArray<NSString *> *SGDJTurns(NSArray<NSArray<NSString *> *> *lists) {
    NSMutableOrderedSet<NSString *> *songs = [NSMutableOrderedSet orderedSet];
    NSUInteger longest = [[lists valueForKeyPath:@"@max.@count"] unsignedIntegerValue];
    for (NSUInteger i = 0; i < longest; i++) for (NSArray *list in lists) if (i < list.count) [songs addObject:list[i]];
    return songs.array;
}

NSString *SGDJStation(NSString *uri) { return [uri stringByReplacingOccurrencesOfString:@"spotify:" withString:@"spotify:station:"]; }

static SGDJSource *radioOf(NSString *uri) {
    SGDJSource *radio = [SGDJSource source:SGDJStation(uri) kind:SGDJKindRadio];
    radio.seed = uri;
    return radio;
}

SGDJSource *SGDJRadio(SGDJSource *known, NSSet<NSString *> *recent, NSString *heard, double (^random)(void)) {
    NSMutableOrderedSet<NSString *> *left = [NSMutableOrderedSet orderedSetWithArray:known.tracks ?: @[]];
    [left minusSet:recent];
    NSString *opening = left.count && !(heard && random() < 0.5) ? left[MIN((NSUInteger)(random() * left.count), left.count - 1)] : nil;
    NSString *seed = opening ?: heard;
    if (!seed) return nil;
    SGDJSource *radio = radioOf(seed);
    radio.first = opening;
    return radio;
}

SGDJSource *SGDJArtistRadio(NSCountedSet<NSString *> *artists, NSString *last, double (^draw)(NSString *artist), double (^random)(void)) {
    NSMutableArray<SGDJSource *> *able = [NSMutableArray array];
    for (NSString *artist in [artists.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        NSUInteger songs = [artists countForObject:artist];
        if (songs < 2 || [artist isEqualToString:last]) continue;
        SGDJSource *radio = radioOf(artist);
        radio.share = songs * draw(artist);
        [able addObject:radio];
    }
    SGDJSource *radio = weighted(able, nil, random);
    radio.share = 1;
    return radio;
}

NSString *SGDJArtistURI(NSData *identifier) {
    if (identifier.length != 16) return nil;
    static const char digits[] = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    uint8_t number[16];
    [identifier getBytes:number length:sizeof number];
    char text[23] = {0};
    for (int at = 21; at >= 0; at--) {   // the number divided by 62, for each digit from the last
        unsigned rest = 0;
        for (int i = 0; i < 16; i++) {
            rest = rest << 8 | number[i];
            number[i] = (uint8_t)(rest / 62);
            rest %= 62;
        }
        text[at] = digits[rest];
    }
    return [@"spotify:artist:" stringByAppendingString:@(text)];
}

static NSArray *listIn(id json, NSString *key) {
    id list = [json isKindOfClass:NSDictionary.class] ? json[key] : nil;
    return [list isKindOfClass:NSArray.class] ? list : nil;
}

static void addURIs(NSArray *items, NSString *prefix, NSMutableArray *to) {
    for (id item in items) {
        id uri = [item isKindOfClass:NSDictionary.class] ? item[@"uri"] : nil;
        if ([uri isKindOfClass:NSString.class] && [uri hasPrefix:prefix]) [to addObject:uri];
    }
}

BOOL SGDJIsAutoplay(id<SGDJQueued> song) {
    return [song.provider isEqualToString:@"autoplay"] || [[song.metadata[@"autoplay.is_autoplay"] description] isEqualToString:@"true"];
}

NSSet<NSString *> *SGDJWaiting(NSArray<id<SGDJQueued>> *next, NSString *mark, NSSet<NSString *> *played) {
    NSMutableSet *behind = [NSMutableSet set], *seen = [NSMutableSet setWithSet:played];
    for (id<SGDJQueued> song in next) {
        if (!song.UID || SGDJIsAutoplay(song)) continue;
        if (![song.UID hasPrefix:mark]) [behind addObject:song.UID];
        else if (![seen containsObject:song.UID]) {
            [seen addObject:song.UID];
            [behind removeAllObjects];
        }
    }
    return behind;
}

NSArray *SGDJQueue(NSArray<id<SGDJQueued>> *next, NSArray<id<SGDJQueued>> *added, NSString *mark, NSString *context, NSSet<NSString *> *waiting, NSSet<NSString *> *played) {
    NSMutableArray *front = [NSMutableArray array], *back = [NSMutableArray array], *last = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet setWithSet:played];
    for (id<SGDJQueued> song in next) {
        BOOL ours = [song.UID hasPrefix:mark];
        if (ours && (!context || ![song.UID hasPrefix:context] || [seen containsObject:song.UID])) continue;
        if (ours) [seen addObject:song.UID];
        [!context || ours ? front : SGDJIsAutoplay(song) ? last : [waiting containsObject:song.UID] ? back : front addObject:song];
    }
    for (id<SGDJQueued> song in added) if (![seen containsObject:song.UID]) [front addObject:song];
    [front addObjectsFromArray:back];
    [front addObjectsFromArray:last];
    return front;
}

NSUInteger SGDJLeft(NSArray<id<SGDJQueued>> *next, NSString *context, NSSet<NSString *> *played) {
    NSMutableSet *left = [NSMutableSet set];
    for (id<SGDJQueued> song in next) if ([song.UID hasPrefix:context]) [left addObject:song.UID];
    [left minusSet:played];
    return left.count;
}

static double partOf(double time, NSTimeZone *zone) {
    return floor((time + [zone secondsFromGMTForDate:[NSDate dateWithTimeIntervalSince1970:time]]) / (3 * 3600));
}
BOOL SGDJSamePart(double one, double other, NSTimeZone *zone) { return partOf(one, zone) == partOf(other, zone); }

NSString *SGDJNameIn(id json) {
    NSDictionary *metadata = [json isKindOfClass:NSDictionary.class] ? json[@"metadata"] : nil;
    NSString *name = [metadata isKindOfClass:NSDictionary.class] ? metadata[@"context_description"] : nil;
    return [name isKindOfClass:NSString.class] && name.length ? name : nil;
}

NSArray<NSString *> *SGDJTracksIn(id json) {
    NSMutableArray *uris = [NSMutableArray array];
    for (id page in listIn(json, @"pages")) addURIs(listIn(page, @"tracks"), @"spotify:track:", uris);
    return [NSOrderedSet orderedSetWithArray:uris].array;
}

NSArray<NSString *> *SGDJPlaylistsIn(id json) {
    NSMutableArray *uris = [NSMutableArray array];
    id contents = [json isKindOfClass:NSDictionary.class] ? json[@"contents"] : nil;
    addURIs(listIn(contents, @"items"), @"spotify:playlist:", uris);
    return uris;
}

NSArray<NSString *> *SGDJOwnPlaylistsIn(NSData *answer) {
    NSString *text = [[NSString alloc] initWithData:answer ?: NSData.data encoding:NSISOLatin1StringEncoding];
    NSRegularExpression *own = [NSRegularExpression regularExpressionWithPattern:@"spotify:playlist:37i9dQZEVX[A-Za-z0-9]{12}" options:0 error:nil];
    NSMutableOrderedSet *uris = [NSMutableOrderedSet orderedSet];
    for (NSTextCheckingResult *match in [own matchesInString:text options:0 range:NSMakeRange(0, text.length)]) [uris addObject:[text substringWithRange:match.range]];
    return uris.array;
}
