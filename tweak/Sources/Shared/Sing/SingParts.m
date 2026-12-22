#import "Shared/Lyrics/Lyrics.h"
#import "SingParts.h"

// Lyrics start a line on its first word; the breath before and the reverb after are the singer's too.
static const NSInteger kEarly = 150, kLate = 250;
// The other side's lines this near each other are one stretch, and a stretch this short is left out, so the vocals do
// not blink between two lines.
static const NSInteger kJoin = 4000, kShortest = 400;
// A break: this long at least, begun this long after the last line and over this long before the next, as singing the
// lyrics leave out is mostly near the lines; and this far from the song's ends, Spotify's longest crossfade.
static const NSInteger kBreak = 8000, kBreakAfter = 2000, kBreakBefore = 1000, kCrossfade = 12000;

// Apple's name for everyone at once, in lyrics that name their singers.
static NSString *const kEveryone = @"v1000";

static void add(NSMutableIndexSet *set, NSInteger start, NSInteger end) {
    // The times come from a source: one gone wrong is no reason for a range NSIndexSet throws at.
    start = MAX(0, start), end = MIN(end, INT32_MAX);
    if (end > start) [set addIndexesInRange:NSMakeRange((NSUInteger)start, (NSUInteger)(end - start))];
}

// The lines of the singer heard second, nil with one singer. By the voices where the lyrics name them, as line.align
// takes everyone for one of the two when they sing before the second does; by align in lyrics that give only that.
static NSIndexSet *secondsLines(NSArray<SGKaraokeLine *> *lines) {
    NSMutableOrderedSet<NSString *> *voices = [NSMutableOrderedSet orderedSet];
    for (SGKaraokeLine *line in lines) {
        if (line.voice.length && ![line.voice isEqualToString:kEveryone]) [voices addObject:line.voice];
    }
    NSString *second = voices.count > 1 ? voices[1] : nil;
    if (voices.count && !second) return nil;
    SGKaraokeAlign first = lines.firstObject.align;
    NSIndexSet *found = [lines indexesOfObjectsPassingTest:^BOOL(SGKaraokeLine *line, NSUInteger i, BOOL *stop) {
        return second ? [line.voice isEqualToString:second] : line.align != first;
    }];
    return found.count ? found : nil;
}

// When the lead is sung out: a source's line lasts until its backing vocals end, so with those it is the last word's end.
static NSInteger leadEnd(SGKaraokeLine *line) {
    return line.backing && line.timing == SGKaraokeTimingWords && line.words.count ? line.words.lastObject.end : line.end;
}

static void addLead(NSMutableIndexSet *set, SGKaraokeLine *line) {
    add(set, line.start - kEarly, leadEnd(line) + kLate);
}

BOOL SGSingWhoSings(NSArray<SGKaraokeLine *> *lines, SGSingPart part, BOOL keepBacking, NSIndexSet **mine, NSIndexSet **others) {
    *mine = *others = nil;
    if (!lines.count || SGKaraokeLinesTiming(lines) == SGKaraokeTimingNone) return NO;
    NSMutableIndexSet *goes = [NSMutableIndexSet indexSet], *stays = [NSMutableIndexSet indexSet];
    NSIndexSet *seconds = part == SGSingPartAll ? nil : secondsLines(lines);
    NSUInteger i = 0;
    for (SGKaraokeLine *line in lines) {
        BOOL second = [seconds containsIndex:i++];
        if (line.timing == SGKaraokeTimingNone) continue;
        BOOL my = !seconds || [line.voice isEqualToString:kEveryone] || second == (part == SGSingPartSecond);
        addLead(my ? goes : stays, line);
        if (line.backing) addLead(my && !keepBacking ? goes : stays, line.backing);
    }
    NSMutableIndexSet *joined = [stays mutableCopy];
    __block NSUInteger last = NSNotFound;
    [stays enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        if (last != NSNotFound && range.location - last <= (NSUInteger)kJoin) [joined addIndexesInRange:NSMakeRange(last, range.location - last)];
        last = NSMaxRange(range);
    }];
    [joined removeIndexes:goes];
    NSMutableIndexSet *kept = [NSMutableIndexSet indexSet];
    [joined enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        if (range.length >= (NSUInteger)kShortest) [kept addIndexesInRange:range];
    }];
    *mine = goes;
    *others = kept;
    return YES;
}

NSInteger SGSingNextTurn(NSIndexSet *set, NSInteger ms) {
    __block NSInteger next = -1;
    [set enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        NSInteger start = (NSInteger)range.location, end = (NSInteger)NSMaxRange(range);
        if (end <= ms) return;
        next = (start > ms ? start : end) - ms;
        *stop = YES;
    }];
    return next;
}

NSIndexSet *SGSingOutside(NSIndexSet *mine) {
    if (!mine.count) return [NSIndexSet indexSet];
    NSMutableIndexSet *outside = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, INT32_MAX)];
    [outside removeIndexes:mine];
    return outside;
}

NSRange SGSingBreak(NSIndexSet *idle, NSInteger ms, NSInteger duration) {
    __block NSRange found = NSMakeRange(0, 0);
    [idle enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        NSInteger start = (NSInteger)range.location, end = MIN((NSInteger)NSMaxRange(range), duration);
        NSInteger from = MAX(kCrossfade, start + kBreakAfter), to = MIN(end - kBreakBefore, duration - kCrossfade);
        if (end - start < kBreak || to <= from || to <= ms) return;
        found = NSMakeRange((NSUInteger)from, (NSUInteger)(to - from));
        *stop = YES;
    }];
    return found;
}
