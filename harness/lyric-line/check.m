// Checks when the player's lyrics line shows which line, and how far it is lit and moved on (LyricLineTiming.m), on the
// Mac. Every line here is made up. Exits non-zero on the first wrong answer.
#import "SGRLyricLine.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)
#define NEAR(a, b) CHECK(fabs((double)(a) - (double)(b)) < 0.51)

// A line of `count` words, each `each` ms long, one after the other.
static SGKaraokeLine *line(NSInteger start, NSInteger count, NSInteger each) {
    NSMutableArray *words = [NSMutableArray array];
    for (NSInteger i = 0; i < count; i++) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = @"word";
        word.start = start + i * each;
        word.end = word.start + each;
        [words addObject:word];
    }
    SGKaraokeLine *made = [SGKaraokeLine new];
    made.words = words;
    made.start = start;
    made.end = start + count * each;
    made.timing = SGKaraokeTimingWords;
    return made;
}

// Words 40 wide with 10 between them.
static NSArray<NSNumber *> *ends(SGKaraokeLine *line) {
    NSMutableArray *ends = [NSMutableArray array];
    for (NSUInteger i = 0; i < line.words.count; i++) [ends addObjectsFromArray:@[@(i * 50), @(i * 50 + 40)]];
    return ends;
}

static void checkMoments(void) {
    // Sung 10-12 s, 14-16 s, then nothing until 30-32 s, and the song goes on after it.
    NSArray *lines = @[line(10000, 4, 500), line(14000, 4, 500), line(30000, 4, 500)];
    SGRLyricMoment m = SGRLyricMomentAt(lines, 0);
    CHECK(m.line == -1 && m.restFrom == 0 && m.restTo == 10000 && m.change == 10000);
    m = SGRLyricMomentAt(lines, 9999);
    CHECK(m.line == -1);
    m = SGRLyricMomentAt(lines, 10000);
    CHECK(m.line == 0 && m.change == 12000);
    CHECK(SGRLyricMomentAt(lines, 13900).line == 0);   // a short pause keeps the line
    CHECK(SGRLyricMomentAt(lines, 14000).line == 1);
    m = SGRLyricMomentAt(lines, 16100);
    CHECK(m.line == 1 && m.change == 16600);           // sung out, and the row empties a moment later
    m = SGRLyricMomentAt(lines, 16600);
    CHECK(m.line == -1 && m.restFrom == 16000 && m.restTo == 30000 && m.change == 30000);
    m = SGRLyricMomentAt(lines, 40000);
    CHECK(m.line == -1 && m.restTo == -1 && m.change == -1);   // after the last line: nothing, and nothing to wake for
    // Every change named is later than now, or the timer would run in place.
    for (NSInteger ms = 0; ms < 40000; ms += 37) {
        NSInteger change = SGRLyricMomentAt(lines, ms).change;
        CHECK(change == -1 || change > ms);
    }
    // Between two changes nothing changes.
    for (NSInteger ms = 0; ms < 40000; ms += 101) {
        SGRLyricMoment a = SGRLyricMomentAt(lines, ms);
        if (a.change > 0) CHECK(SGRLyricMomentAt(lines, a.change - 1).line == a.line);
    }
    // Two voices at once: one of them, and never none while either is sung.
    NSArray *both = @[line(1000, 8, 500), line(3000, 2, 500), line(20000, 2, 500)];
    CHECK(SGRLyricMomentAt(both, 4500).line >= 0);
    CHECK(SGRLyricMomentAt(both, 5700).line == -1);
}

static void checkLines(void) {
    SGKaraokeLine *note = line(0, 1, 500);
    note.words.firstObject.text = @"♪";
    CHECK(SGRLyricRowLines(@[note]) == nil);
    CHECK(SGRLyricRowLines((@[note, line(1000, 2, 500)])).count == 1);
    SGKaraokeLine *untimed = line(0, 3, 0);
    untimed.timing = SGKaraokeTimingNone;
    CHECK(SGRLyricRowLines(@[untimed]) == nil);
    CHECK(SGRLyricRowLines(nil) == nil);
}

static void checkSweep(void) {
    SGKaraokeLine *sung = line(5000, 4, 500);
    // A gap between two words holds the edge.
    sung.words[2].start = 6300;
    NSArray *sweep = SGRLyricSweep(sung, ends(sung));
    NEAR(SGRLyricSweepAt(sweep, 0), 0);
    NEAR(SGRLyricSweepAt(sweep, 0.25), 20);
    NEAR(SGRLyricSweepAt(sweep, 99), 190);
    double last = 0, before = -1;
    for (NSValue *value in sweep) {
        CGPoint p = value.CGPointValue;
        CHECK(p.x >= last && p.y >= before);
        last = p.x;
        before = p.y;
    }
    // Words that a source has out of order still never take the light back.
    sung.words[1].start = 4000;
    sung.words[1].end = 4100;
    last = 0;
    for (NSValue *value in SGRLyricSweep(sung, ends(sung))) {
        CHECK(value.CGPointValue.x >= last);
        last = value.CGPointValue.x;
    }
}

static void checkGlide(void) {
    SGKaraokeLine *sung = line(0, 16, 300);
    CGFloat width = 16 * 50 - 10, room = 300;
    NSArray *sweep = SGRLyricSweep(sung, ends(sung)), *glide = SGRLyricGlide(sweep, width, room);
    NEAR([glide.firstObject CGPointValue].y, 0);
    NEAR([glide.lastObject CGPointValue].y, width - room);   // the end of the line is reached
    CGFloat before = 0;
    for (NSValue *value in glide) {
        CGPoint p = value.CGPointValue;
        CHECK(p.y >= before - 0.001);
        CHECK(p.y - before < 0.1 * (50 / 0.3) * 1.2);        // no faster than the singing
        before = p.y;
        CGFloat edge = SGRLyricSweepAt(sweep, p.x) - p.y;
        CHECK(edge >= 0 && edge <= room);                    // the singing stays in the row
    }
    CHECK(SGRLyricGlide(sweep, 200, 300).count == 1);        // one that fits stands still
}

static void checkParts(void) {
    SGKaraokeLine *sung = line(0, 16, 300);
    NSArray<NSNumber *> *at = ends(sung);
    CGFloat width = 16 * 50 - 10, room = 300;
    NSArray<NSValue *> *parts = SGRLyricParts(sung, at, width, room), *sweep = SGRLyricSweep(sung, at);
    CHECK(parts.count > 1);
    for (NSUInteger i = 1; i < parts.count; i++) {
        CHECK([at containsObject:@(parts[i].CGPointValue.y)]);                              // from a word's start
        CHECK(parts[i].CGPointValue.y - parts[i - 1].CGPointValue.y <= room);               // with nothing left out
        NEAR(SGRLyricSweepAt(sweep, parts[i].CGPointValue.x), parts[i].CGPointValue.y);      // as that word begins
    }
    CHECK(width - parts.lastObject.CGPointValue.y <= room);
    // One endless word goes on in steps.
    SGKaraokeLine *longWord = line(0, 1, 3000);
    parts = SGRLyricParts(longWord, @[@0, @1000], 1000, 300);
    CHECK(parts.count == 4 && parts.lastObject.CGPointValue.y == 900);
    CHECK(SGRLyricParts(sung, at, 200, 300).count == 1);
}

int main(void) {
    @autoreleasepool {
        checkMoments();
        checkLines();
        checkSweep();
        checkGlide();
        checkParts();
        puts("lyric line: all right");
    }
    return 0;
}
