// Highlight rhymes against verses of our own: each word that should be colored is written word/n, n naming its rhyme.
#import "Shared/Lyrics/Lyrics.h"

static NSString *marked(NSArray<NSString *> *texts) {
    NSArray<SGKaraokeLine *> *lines = SGKaraokeStaticLines(texts);
    NSMapTable<SGKaraokeWord *, NSNumber *> *rhymes = SGLyricsRhymes(lines);
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) {
        NSMutableArray<NSString *> *words = [NSMutableArray array];
        for (SGKaraokeWord *word in line.words) {
            NSNumber *color = [rhymes objectForKey:word];
            [words addObject:color ? [NSString stringWithFormat:@"%@/%@", word.text, color] : word.text];
        }
        [out addObject:[words componentsJoinedByString:@" "]];
    }
    return [out componentsJoinedByString:@"\n"];
}

static int failed;

static void check(NSString *name, NSArray<NSString *> *expected) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSRegularExpression *mark = [NSRegularExpression regularExpressionWithPattern:@"/\\d" options:0 error:nil];
    for (NSString *line in expected) {
        [texts addObject:[mark stringByReplacingMatchesInString:line options:0 range:NSMakeRange(0, line.length) withTemplate:@""]];
    }
    NSString *got = marked(texts), *want = [expected componentsJoinedByString:@"\n"];
    if ([got isEqualToString:want]) return;
    failed++;
    printf("FAIL %s\nwanted:\n%s\ngot:\n%s\n\n", name.UTF8String, want.UTF8String, got.UTF8String);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1) {
            NSString *text = [NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:nil];
            NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
            CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
            NSString *out = marked(lines);
            printf("%s\n%.1f ms\n", out.UTF8String, (CFAbsoluteTimeGetCurrent() - start) * 1000);
            return 0;
        }
        check(@"pairs, by sound and not by spelling", @[
            @"We walked along the river through the snow/0", @"I never told you what I had to know/0",
            @"The morning comes and all the birds have flown/1", @"I hang my coat and sit here on my own/1"]);
        check(@"every other line", @[
            @"There is a road that runs beside the sea/0", @"And every summer it is lined with gold/1",
            @"You left your jacket hanging on the tree/0", @"The evening wind is turning rather cold/1"]);
        check(@"alike in spelling only", @[@"They say that every winter has to move", @"But no one ever told me about love"]);
        check(@"the same word again", @[@"I want to stay with you tonight", @"There is no one else I want tonight"]);
        check(@"a near rhyme, side by side", @[@"We never had the money or the time/0", @"But every star above was in a line/0"]);
        check(@"inside a line", @[@"The light/0 was low and we were flying through the night/0", @"I held the wheel and kept the river on my right/0"]);
        check(@"dropped letters and marks", @[@"All of the people in the street are lovin’,/0", @"The kind of trouble you were never shoving/0"]);
        check(@"a word the dictionary lacks", @[@"She walked into the party with that frizz/0", @"And everybody said the girl had rizz/0"]);
        check(@"another language", @[@"La noche se termina en la ciudad", @"Y yo te digo siempre la verdad"]);
        check(@"nothing", @[]);
        // "cei", "ling" is one word, both its pieces colored.
        NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray array];
        for (NSArray<NSString *> *words in @[@[@"I", @"was", @"looking", @"at", @"the", @"cei", @"ling"], @[@"With", @"a", @"rather", @"funny", @"old", @"fee", @"ling"]]) {
            NSMutableArray<SGKaraokeWord *> *cut = [NSMutableArray array];
            for (NSString *text in words) {
                SGKaraokeWord *word = [SGKaraokeWord new];
                word.text = text;
                word.joined = [text isEqualToString:@"ling"];
                [cut addObject:word];
            }
            SGKaraokeLine *line = [SGKaraokeLine new];
            line.words = cut;
            [lines addObject:line];
        }
        NSMapTable *rhymes = SGLyricsRhymes(lines);
        if (rhymes.count != 4 || ![rhymes objectForKey:lines[0].words[5]] || ![rhymes objectForKey:lines[1].words[6]]) {
            failed++;
            printf("FAIL a word in syllables: %lu pieces colored, not 4\n", (unsigned long)rhymes.count);
        }
        printf(failed ? "rhymes: %d failed\n" : "rhymes: ok\n", failed);
        return failed != 0;
    }
}
