// SingParts.m on the Mac: who sings when, on lines built here and on a duet's TTML. ./run.sh
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Sing/SingParts.h"

static int failures;
#define CHECK(ok, name) do { BOOL _ok = (ok); failures += !_ok; printf("%s %s\n", _ok ? "  ok  " : "FAILED", name); } while (0)

NSArray<SGKaraokeLine *> *SGTTMLLines(NSString *xml);
NSString *SGLyricsTranslationLanguage(void) { return nil; }

static SGKaraokeLine *line(NSInteger start, NSInteger end, NSString *voice) {
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.start = start, line.end = end, line.voice = voice;
    return line;
}

static BOOL has(NSIndexSet *set, NSInteger ms) { return [set containsIndex:(NSUInteger)ms]; }

static NSIndexSet *mineOf(NSArray *lines, SGSingPart part, BOOL keepBacking) {
    NSIndexSet *mine, *others;
    SGSingWhoSings(lines, part, keepBacking, &mine, &others);
    return mine;
}

static NSIndexSet *othersOf(NSArray *lines, SGSingPart part, BOOL keepBacking) {
    NSIndexSet *mine, *others;
    SGSingWhoSings(lines, part, keepBacking, &mine, &others);
    return others;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        // As the sources have it: the line lasts until its backing vocals end, the lead's last word ends before.
        SGKaraokeLine *backed = line(20000, 27000, @"v1");
        SGKaraokeWord *last = [SGKaraokeWord new];
        last.text = @"last", last.start = 22000, last.end = 23000;
        backed.words = @[last];
        backed.backing = line(22000, 27000, @"v1");
        NSArray *lines = @[line(15000, 17000, @"v1"), line(17000, 19000, @"v2"), backed, line(30000, 32000, @"v2"), line(33000, 35000, @"v2"),
                           line(36000, 38000, @"v1000"), line(60000, 62000, @"v1")];
        SGKaraokeAlignVoices(lines);

        NSIndexSet *all = mineOf(lines, SGSingPartAll, NO);
        CHECK(has(all, 16000) && has(all, 18000) && has(all, 25000) && has(all, 31000) && !has(all, 45000), "every voice: each line and the backing");
        CHECK(!othersOf(lines, SGSingPartAll, NO).count, "every voice, nothing kept: nothing stays");

        NSIndexSet *mine = mineOf(lines, SGSingPartFirst, NO), *others = othersOf(lines, SGSingPartFirst, NO);
        CHECK(has(mine, 16000) && !has(mine, 18000) && has(others, 18000), "the first singer's part goes, the second's stays");
        CHECK(has(others, 32600), "between two of the other's lines the vocals stay in");
        CHECK(has(mine, 37000) && !has(others, 37000), "a line everyone sings is the user's too");
        CHECK(has(mine, 14900) && has(mine, 17200) && !has(others, 17200), "a line goes a little early and comes back a little late");
        NSMutableIndexSet *both = [mine mutableCopy];
        [both addIndexes:others];
        CHECK(both.count == mine.count + others.count, "the two never overlap");
        NSIndexSet *second = mineOf(lines, SGSingPartSecond, NO);
        CHECK(!has(second, 16000) && has(second, 18000) && has(second, 37000), "the second singer's part");

        NSIndexSet *lead = mineOf(lines, SGSingPartAll, YES), *backing = othersOf(lines, SGSingPartAll, YES);
        CHECK(has(lead, 22500) && !has(backing, 22500) && has(backing, 25000) && !has(backing, 18000), "backing vocals stay once the lead is sung out");

        NSArray *solo = @[line(15000, 17000, @"v1"), line(40000, 42000, @"v1")];
        CHECK(has(mineOf(solo, SGSingPartSecond, NO), 16000), "a song with one singer is all the user's, whichever part is chosen");
        // Everyone before the second singer, and before both.
        for (NSArray<NSString *> *voices in @[@[@"v1", @"v1000", @"v2"], @[@"v1000", @"v1", @"v2"]]) {
            NSMutableArray<SGKaraokeLine *> *sung = [NSMutableArray array];
            for (NSString *voice in voices) [sung addObject:line(20000 + 10000 * (NSInteger)sung.count, 22000 + 10000 * (NSInteger)sung.count, voice)];
            SGKaraokeAlignVoices(sung);
            NSIndexSet *ones = mineOf(sung, SGSingPartFirst, NO), *twos = mineOf(sung, SGSingPartSecond, NO);
            BOOL right = YES;
            for (SGKaraokeLine *l in sung) {
                right &= has(ones, l.start + 1000) == ![l.voice isEqualToString:@"v2"] && has(twos, l.start + 1000) == ![l.voice isEqualToString:@"v1"];
            }
            CHECK(right, "a line everyone sings early on changes neither singer's part");
        }
        NSArray<SGKaraokeLine *> *sided = @[line(15000, 17000, nil), line(40000, 42000, nil)];
        sided[0].align = SGKaraokeAlignTrailing;
        CHECK(has(mineOf(sided, SGSingPartFirst, NO), 16000) && has(mineOf(sided, SGSingPartSecond, NO), 41000), "with sides and no names, the first is the one heard first");
        SGKaraokeLine *plain = line(0, 0, nil);
        plain.timing = SGKaraokeTimingNone;
        CHECK(!mineOf(@[plain], SGSingPartAll, NO) && !othersOf(@[plain], SGSingPartFirst, YES), "lyrics with no times say nothing");
        CHECK(!SGSingOutside(mineOf(@[plain], SGSingPartAll, NO)).count, "nor are they a break from end to end");

        NSArray *wrong = @[line(15000, NSIntegerMax - 1000, @"v1"), line(NSIntegerMax - 2000, NSIntegerMax - 1000, @"v2"), line(9000, 8000, @"v2")];
        CHECK(has(mineOf(wrong, SGSingPartAll, NO), 16000) && has(mineOf(wrong, SGSingPartFirst, YES), 16000), "times gone wrong do no harm");

        CHECK(SGSingNextTurn(others, 0) == 17250 && SGSingNextTurn(others, 17250) == (NSInteger)19250 - 17250 && SGSingNextTurn(others, 100000) == -1, "the next turn");

        NSIndexSet *idle = SGSingOutside(all);
        NSRange gap = SGSingBreak(idle, 0, 200000);
        CHECK(gap.location == 12000 && NSMaxRange(gap) == 13850, "the intro is a break, clear of a crossfade and of the first line");
        gap = SGSingBreak(idle, 20000, 200000);
        CHECK(gap.location == 40250 && NSMaxRange(gap) == 58850, "the next break, clear of the lines around it");
        CHECK(NSEqualRanges(SGSingBreak(idle, 50000, 200000), gap), "the same one from inside it");
        gap = SGSingBreak(idle, 60000, 200000);
        CHECK(gap.location == 64250 && NSMaxRange(gap) == 188000, "the end is a break, up to where the next song may fade in");
        CHECK(!SGSingBreak(idle, 60000, 70000).length && !SGSingBreak([NSIndexSet indexSet], 0, 200000).length, "no break in a short end, nor with nothing idle");

        NSArray *duet = SGTTMLLines([NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:nil]);
        NSIndexSet *one = mineOf(duet, SGSingPartFirst, NO), *two = mineOf(duet, SGSingPartSecond, NO);
        CHECK(duet.count && one.count && two.count && ![one isEqualToIndexSet:two] && othersOf(duet, SGSingPartFirst, NO).count,
              "a duet's TTML gives each singer a part");
        printf("%s\n", failures ? "FAILED" : "all passed");
        return failures != 0;
    }
}
