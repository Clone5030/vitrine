// Where a song's choruses are, from the parts its lyrics name (SGKaraokeLine.chorus).
#import "Lyrics.h"

// Between two choruses that follow each other there is a breath, not a part of the song.
static const NSInteger kBreathMs = 3000;
static const NSInteger kReachedMs = 1000;

NSArray<NSValue *> *SGLyricsChoruses(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray<NSValue *> *choruses = [NSMutableArray array];
    NSInteger last = 0;        // the chorus the last range ends in
    BOOL between = NO;         // a line of another part has begun since
    for (SGKaraokeLine *line in SGKaraokeInTimeOrder(lines)) {
        if (line.timing == SGKaraokeTimingNone) continue;
        if (!line.chorus) {
            between = YES;
            continue;
        }
        NSInteger start = MAX(0, line.start), end = MAX(SGKaraokeSungEnd(line), start);
        NSRange before = choruses.lastObject.rangeValue;
        if (last && (line.chorus == last || (!between && start - (NSInteger)NSMaxRange(before) <= kBreathMs))) {
            start = (NSInteger)before.location;
            end = MAX(end, (NSInteger)NSMaxRange(before));
            [choruses removeLastObject];
        }
        [choruses addObject:[NSValue valueWithRange:NSMakeRange((NSUInteger)start, (NSUInteger)(end - start))]];
        last = line.chorus;
        between = NO;
    }
    return choruses.count ? choruses : nil;
}

NSInteger SGLyricsNextChorus(NSArray<NSValue *> *choruses, NSInteger ms) {
    for (NSValue *chorus in choruses) {
        NSInteger start = (NSInteger)chorus.rangeValue.location;
        if (start > ms + kReachedMs) return start;
    }
    return NSNotFound;
}
