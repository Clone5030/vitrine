// Checks the words filled in for the ones a source stars out (LyricsWordMatch.m), on the Mac and with no network. Every
// line here is made up, with harmless words starred out. Exits non-zero on the first wrong answer.
#import <UIKit/UIKit.h>
#import "Shared/LyricsSources/LyricsSources.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

// Lines timed by the line, 3 s apart.
static NSArray<SGKaraokeLine *> *timed(NSArray<NSString *> *texts) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    for (NSUInteger i = 0; i < texts.count; i++) [starts addObject:@(1000 + 3000 * i)];
    return SGKaraokeEstimatedLines(starts, texts);
}

static NSArray<NSString *> *textsOf(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) [texts addObject:SGKaraokeLineText(line)];
    return texts;
}

// One line filled from another, "" when nothing was.
static NSString *filled(NSString *masked, NSString *from) {
    return textsOf(SGLyricsFilledLines(timed(@[masked]), timed(@[from]))).firstObject ?: @"";
}
#define FILLS(masked, from, to) CHECK([filled(masked, from) isEqualToString:to])
#define LEAVES(masked, from) FILLS(masked, from, @"")

static NSUInteger maskedIn(NSString *text) {
    return SGLyricsMaskedWords(@[text]);
}

static SGKaraokeWord *word(NSString *text, NSInteger start, NSInteger end, BOOL joined) {
    SGKaraokeWord *word = [SGKaraokeWord new];
    word.text = text;
    word.start = start;
    word.end = end;
    word.joined = joined;
    return word;
}

static void checkMasks(void) {
    // The forms the sources send, and the signs in lyrics that are no mask.
    CHECK(maskedIn(@"a gr**n lamp in the ****") == 2 && maskedIn(@"a l*mp") == 1 && maskedIn(@"a la**, a lam*") == 1);
    CHECK(maskedIn(@"the ****'s lamp") == 1 && maskedIn(@"a lamp-gr**n door") == 1 && maskedIn(@"＊＊＊＊ lamp") == 1 && maskedIn(@"****in' lamp") == 1);
    CHECK(maskedIn(@"a lamp*") == 0 && maskedIn(@"* a footnote") == 0 && maskedIn(@"*hums* a lamp") == 0 && maskedIn(@"**hums** a lamp") == 0);
    CHECK(maskedIn(@"5 * 5") == 0 && maskedIn(@"♪") == 0 && maskedIn(@"") == 0);

    // First letters and last, a middle letter, one star, first letters alone, stars alone.
    FILLS(@"I keep a gr**n lamp by the door", @"I keep a green lamp by the door", @"I keep a green lamp by the door");
    FILLS(@"I keep a gre*n lamp by the door", @"I keep a green lamp by the door", @"I keep a green lamp by the door");
    FILLS(@"I keep a g**** lamp by the door", @"I keep a green lamp by the door", @"I keep a green lamp by the door");
    FILLS(@"I keep a ***** lamp by the door", @"I keep a green lamp by the door", @"I keep a green lamp by the door");
    FILLS(@"I keep a c**d**sti*k by the door", @"I keep a candlestick by the door", @"I keep a candlestick by the door");
    // Four stars alone are Apple's mark for a word of any length, before an 's too.
    FILLS(@"I keep a **** lamp by the door", @"I keep a purple lamp by the door", @"I keep a purple lamp by the door");
    FILLS(@"I keep the ****'s lamp by the door", @"I keep the captain’s lamp by the door", @"I keep the captain's lamp by the door");
    // Whatever stands around the word stays, and so do the letters that show.
    FILLS(@"I keep a lamp, (gr**n), by the door", @"i keep a lamp GREEN by the door", @"I keep a lamp, (green), by the door");
    FILLS(@"I'm turnin' the hea***' lamp", @"I’m turnin’ the heavin' lamp", @"I'm turnin' the heavin' lamp");
    FILLS(@"I keep a lamp-gr**n door", @"I keep a lamp green door", @"I keep a lamp-green door");

    // The case is the line's own.
    FILLS(@"KEEP THE GR**N LAMP", @"keep the green lamp", @"KEEP THE GREEN LAMP");
    FILLS(@"**** lamp by the door", @"purple lamp by the door", @"Purple lamp by the door");
    FILLS(@"Keep the **** lamp by the door", @"KEEP THE PURPLE LAMP BY THE DOOR", @"Keep the purple lamp by the door");
    // The other source breaks the line before the word and starts it with a capital.
    NSArray *broken = SGLyricsFilledLines(timed(@[@"I keep the **** lamp by the door"]), SGKaraokeEstimatedLines(@[@1000, @2000], @[@"I keep the", @"Purple lamp by the door"]));
    CHECK([textsOf(broken).firstObject isEqualToString:@"I keep the purple lamp by the door"]);
}

// A song with one line more, whose dash no pause leaves behind, so that dashes stand for words in it.
static NSString *dashed(NSString *masked, NSString *from) {
    NSArray *full = SGLyricsFilledLines(timed(@[masked, @"we –ed along the shore"]), timed(@[from, @"we walked along the shore"]));
    return textsOf(full)[0];
}
#define DASHED(masked, from, to) CHECK([dashed(masked, from) isEqualToString:to])
#define STAYS(masked, from) DASHED(masked, from, masked)

static void checkDashes(void) {
    // Each form LRCLIB's copies have: the word's ending kept, a comma after it, and the dash alone or in brackets beside those.
    CHECK(maskedIn(@"I –ed the lamp") == 1 && maskedIn(@"the –s, the -s") == 2 && maskedIn(@"–, keep the lamp") == 1 && maskedIn(@"keep it -, now") == 1);
    CHECK(maskedIn(@"we were –in' and the –'s lamp") == 2);
    CHECK(SGLyricsMaskedWords(@[@"I keep a – lamp", @"(– yes)", @"I –ed it", @"a lamp, –"]) == 4);
    FILLS(@"I –ed the lamp by the door", @"I painted the lamp by the door", @"I painted the lamp by the door");
    FILLS(@"I keep the –s by the door", @"I keep the lanterns by the door", @"I keep the lanterns by the door");
    FILLS(@"I keep the –'s lamp by the door", @"I keep the captain’s lamp by the door", @"I keep the captain's lamp by the door");
    FILLS(@"–, keep the lamp by the door", @"captain, keep the lamp by the door", @"Captain, keep the lamp by the door");
    FILLS(@"keep the lamp -, by the door", @"keep the lamp captain by the door", @"keep the lamp captain, by the door");
    FILLS(@"KEEP THE –S BY THE DOOR", @"keep the lanterns by the door", @"KEEP THE LANTERNS BY THE DOOR");
    DASHED(@"I keep a – lamp by the door", @"I keep a purple lamp by the door", @"I keep a purple lamp by the door");
    DASHED(@"I keep a - lamp by the door", @"I keep a purple lamp by the door", @"I keep a purple lamp by the door");
    DASHED(@"I keep a lamp (– by the door)", @"I keep a lamp (purple by the door)", @"I keep a lamp (purple by the door)");
    // An ending that does not fit, another word beside it, and a dash or a star for it there too.
    LEAVES(@"I –ed the lamp by the door", @"I paint the lamp by the door");
    LEAVES(@"I –ed the lamp by the door", @"I painted a candle by the door");
    LEAVES(@"I –ed the lamp by the door", @"I –ed the lamp by the door");
    LEAVES(@"I –ed the lamp by the door", @"I ****ed the lamp by the door");

    // Pauses, cut-off words, hyphens, a line of dialogue and a dash typed onto the next word. None is a word left out, so
    // no source is asked for one.
    NSArray *pauses = @[@"I keep a lamp – by the door", @"I– I keep it", @"uh-huh, a well-lit door", @"- who is there?", @"wait -", @"the lamp —, the door", @"a lamp --, a door",
                        @"now –and then", @"–in the end", @"a lamp-, a door", @"so (I said –)", @"5 - 4"];
    CHECK(!SGLyricsMaskedWords(pauses));
    CHECK(!SGLyricsFilledLines(timed(pauses), timed(@[@"I keep a lamp right by the door", @"I know I keep it"])));
    // In a song where dashes do stand for words, the same ones stay: a pause has no word opposite it.
    STAYS(@"I keep a lamp – by the door", @"I keep a lamp by the door");
    STAYS(@"I– I keep a well-lit lamp", @"I I keep a well lit lamp");
    STAYS(@"I keep a lamp –and a door", @"I keep a lamp and a door");
    STAYS(@"I keep a lamp — by the door", @"I keep a lamp right by the door");

    // The page's text, and a word in timed pieces.
    NSArray *page = SGLyricsFilledTexts(@[@"I –ed the lamp", @"♪", @"–, walk along", @""], @[@1000, @2500, @4000, @6000], timed(@[@"I painted the lamp", @"captain, walk along"]));
    CHECK([page isEqualToArray:(@[@"I painted the lamp", @"♪", @"Captain, walk along", @""])]);
    SGKaraokeLine *pieces = [SGKaraokeLine new];
    pieces.words = @[word(@"we", 0, 100, NO), word(@"–", 100, 200, NO), word(@"ed,", 200, 300, YES), word(@"here", 300, 400, NO)];
    pieces.end = 400;
    SGKaraokeLine *whole = SGLyricsFilledLines(@[pieces], timed(@[@"we painted here"])).firstObject;
    CHECK(whole.words.count == 4 && [whole.words[1].text isEqualToString:@"paint"] && [whole.words[2].text isEqualToString:@"ed,"] && whole.words[2].start == 200);
    CHECK([whole.givenText isEqualToString:@"we –ed, here"]);
}

static void checkRefusals(void) {
    // A word that does not fit the letters that show, or their number.
    LEAVES(@"I keep a gr**n lamp by the door", @"I keep a brown lamp by the door");
    LEAVES(@"I keep a g**n lamp by the door", @"I keep a green lamp by the door");
    LEAVES(@"I keep a ****** lamp by the door", @"I keep a green lamp by the door");
    LEAVES(@"I keep a ***** lamp by the door", @"I keep a purple lamp by the door");
    LEAVES(@"I keep the ****'s lamp by the door", @"I keep the captain lamp by the door");
    // The other source has it starred out as well, or has not got the word at all.
    LEAVES(@"I keep a gr**n lamp by the door", @"I keep a gr**n lamp by the door");
    LEAVES(@"I keep a gr**n lamp by the door", @"I keep a **** lamp by the door");
    LEAVES(@"I keep a gr**n lamp by the door", @"I keep a lamp by the door");
    LEAVES(@"I keep a **** lamp by the door", @"I keep a 12 lamp by the door");
    // A word that fits in another line altogether.
    LEAVES(@"I keep a gr**n lamp by the door", @"Nobody ever painted those fences green again");
    LEAVES(@"The **** sings", @"Under a bridge the river turns");
    // A fitting word beside another word than here: with no letter to tell, both neighbors have to agree.
    LEAVES(@"I keep a **** lamp by the door", @"I keep a purple candle by the door");
    // Nothing starred out, and nothing to take from.
    LEAVES(@"I keep a green lamp", @"I keep a green lamp");
    CHECK(!SGLyricsFilledLines(timed(@[@"a gr**n lamp"]), nil));
}

static void checkRepeats(void) {
    // A chorus sung three times with another word each time: each line takes the word of its own turn.
    NSArray *masked = timed(@[@"Raise the **** lantern high", @"Walk along the wall", @"Raise the **** lantern high", @"Walk along the shore", @"Raise the **** lantern high"]);
    NSArray *from = timed(@[@"Raise the copper lantern high", @"Walk along the wall", @"Raise the silver lantern high", @"Walk along the shore", @"Raise the golden lantern high"]);
    NSArray *want = @[@"Raise the copper lantern high", @"Walk along the wall", @"Raise the silver lantern high", @"Walk along the shore", @"Raise the golden lantern high"];
    CHECK([textsOf(SGLyricsFilledLines(masked, from)) isEqualToArray:want]);
    // The same from untimed text, by order alone.
    CHECK([textsOf(SGLyricsFilledLines(masked, SGKaraokeStaticLines(want))) isEqualToArray:want]);
    // A source that leaves the first chorus out: its time says whose turn the word is, and the first stays starred.
    NSArray *late = SGKaraokeEstimatedLines(@[@7000, @10000, @13000], [want subarrayWithRange:NSMakeRange(2, 3)]);
    NSArray *got = textsOf(SGLyricsFilledLines(masked, late));
    CHECK([got[0] isEqualToString:@"Raise the **** lantern high"] && [got[2] isEqualToString:want[2]] && [got[4] isEqualToString:want[4]]);
    NSArray *far = SGKaraokeEstimatedLines(@[@61000], @[@"Raise the silver lantern high"]);
    CHECK(!SGLyricsFilledLines(timed(@[@"Raise the **** lantern high"]), far));
    // Two in a row, and one that the source has not got: the rest are filled, that one stays.
    FILLS(@"I keep a gr**n **** lamp by the door", @"I keep a green copper lamp by the door", @"I keep a green copper lamp by the door");
    FILLS(@"I keep a gr**n lamp and a bl** door", @"I keep a green lamp and a white door", @"I keep a green lamp and a bl** door");
}

static void checkLines(void) {
    // A line timed by the word keeps its times, its backing, its voice and its translation; the backing is filled too.
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = @[word(@"keep", 1000, 1200, NO), word(@"the", 1200, 1300, NO), word(@"gr**n", 1300, 1900, NO), word(@"lamp", 1900, 2400, NO)];
    line.start = 1000;
    line.end = 2500;
    line.voice = @"v2";
    line.align = SGKaraokeAlignTrailing;
    line.translation = @"garde la lampe";
    line.backing = [SGKaraokeLine new];
    line.backing.words = @[word(@"(oh", 2000, 2100, NO), word(@"the", 2100, 2200, NO), word(@"****", 2200, 2300, NO), word(@"lamp)", 2300, 2500, NO)];
    line.backing.start = 2000;
    line.backing.end = 2500;
    line.pronunciation = SGKaraokeStaticLines(@[@"kip de"]).firstObject;
    SGKaraokeLine *other = timed(@[@"walk along the shore"]).firstObject;
    NSArray<SGKaraokeLine *> *given = @[line, other];
    NSArray<SGKaraokeLine *> *got = SGLyricsFilledLines(given, timed(@[@"Keep the green lamp (oh, the copper lamp)", @"Walk along the shore"]));
    CHECK(got.count == 2 && got[0] != line && got[1] == other);
    CHECK([SGKaraokeLineText(got[0]) isEqualToString:@"keep the green lamp"] && [SGKaraokeLineText(got[0].backing) isEqualToString:@"(oh the copper lamp)"]);
    CHECK(got[0].words[2].start == 1300 && got[0].words[2].end == 1900 && got[0].words.count == 4 && got[0].timing == SGKaraokeTimingWords);
    CHECK(got[0].backing.words[2].start == 2200 && got[0].start == 1000 && got[0].end == 2500 && got[0].align == SGKaraokeAlignTrailing);
    CHECK([got[0].voice isEqualToString:@"v2"] && [got[0].translation isEqualToString:@"garde la lampe"] && got[0].pronunciation == line.pronunciation);
    // What was given is left as it was.
    CHECK([SGKaraokeLineText(line) isEqualToString:@"keep the gr**n lamp"] && [SGKaraokeLineText(line.backing) isEqualToString:@"(oh the **** lamp)"]);

    // A word in timed pieces: each piece takes its own letters at its own time.
    SGKaraokeLine *pieces = [SGKaraokeLine new];
    pieces.words = @[word(@"a", 0, 100, NO), word(@"can", 100, 200, NO), word(@"***", 200, 300, YES), word(@"*tick", 300, 400, YES), word(@"here", 400, 500, NO)];
    pieces.end = 500;
    SGKaraokeLine *whole = SGLyricsFilledLines(@[pieces], timed(@[@"a candlestick here"])).firstObject;
    CHECK(whole.words.count == 5 && [SGKaraokeLineText(whole) isEqualToString:@"a candlestick here"]);
    CHECK([whole.words[1].text isEqualToString:@"can"] && [whole.words[2].text isEqualToString:@"dle"] && [whole.words[3].text isEqualToString:@"stick"]);
    CHECK(whole.words[2].joined && whole.words[3].joined && whole.words[3].start == 300 && whole.words[3].end == 400);
    // Four stars in two pieces for a longer word, and in four for a shorter one: no piece is left empty.
    pieces.words = @[word(@"a", 0, 100, NO), word(@"**", 100, 200, NO), word(@"**", 200, 300, YES), word(@"lamp", 300, 400, NO)];
    whole = SGLyricsFilledLines(@[pieces], timed(@[@"a purple lamp"])).firstObject;
    CHECK(whole.words.count == 4 && [whole.words[1].text isEqualToString:@"pur"] && [whole.words[2].text isEqualToString:@"ple"]);
    pieces.words = @[word(@"a", 0, 100, NO), word(@"*", 100, 150, NO), word(@"*", 150, 200, YES), word(@"*", 200, 250, YES), word(@"*", 250, 300, YES), word(@"lamp", 300, 400, NO)];
    whole = SGLyricsFilledLines(@[pieces], timed(@[@"a red lamp"])).firstObject;
    CHECK([SGKaraokeLineText(whole) isEqualToString:@"a red lamp"] && whole.words.count == 5 && whole.words[3].end == 300);
    for (SGKaraokeWord *part in whole.words) CHECK(part.text.length > 0);

    // The page's own text, its breaks and its empty last line kept.
    NSArray *texts = @[@"Keep the gr**n lamp (oh the **** lamp)", @"♪", @"Walk along the shore", @""];
    NSArray *page = SGLyricsFilledTexts(texts, @[@1000, @2500, @4000, @6000], got);
    CHECK([page isEqualToArray:(@[@"Keep the green lamp (oh the copper lamp)", @"♪", @"Walk along the shore", @""])]);
    CHECK(!SGLyricsFilledTexts(@[@"Walk along the shore"], @[@4000], got));
}

// The lines kept for the lyrics view, which can be copies with a translation put on them, take the words by the line
// they were copied from.
static void checkKept(void) {
    NSArray<SGKaraokeLine *> *given = timed(@[@"a gr**n lamp", @"walk along"]);
    NSArray<SGKaraokeLine *> *full = SGLyricsFilledLines(given, timed(@[@"a green lamp", @"walk along"]));
    SGKaraokeLine *translated = [given[0] copy];
    translated.translation = @"une lampe";
    NSArray<SGKaraokeLine *> *kept = SGKaraokeLinesTakingWords(@[translated, given[1]], given, full);
    CHECK([SGKaraokeLineText(kept[0]) isEqualToString:@"a green lamp"] && [kept[0].translation isEqualToString:@"une lampe"] && kept[1] == given[1]);
    CHECK(SGKaraokeOnlyWordsDiffer(@[translated, given[1]], kept) && !SGKaraokeOnlyWordsDiffer(kept, kept));
    // Back again, and lines of another source left alone.
    NSArray *back = SGKaraokeLinesTakingWords(kept, full, given);
    CHECK([SGKaraokeLineText(back[0]) isEqualToString:@"a gr**n lamp"]);
    // A filled line keeps the text it came with, on its copies, in a file and through a second source's words, and
    // loses it with the words.
    CHECK([full[0].givenText isEqualToString:@"a gr**n lamp"] && !full[1].givenText && [kept[0].givenText isEqualToString:@"a gr**n lamp"]);
    CHECK([SGKaraokeLinesFromPlist(SGKaraokeLinesPlist(kept))[0].givenText isEqualToString:@"a gr**n lamp"]);
    CHECK(!((SGKaraokeLine *)back[0]).givenText);
    NSArray<SGKaraokeLine *> *half = SGLyricsFilledLines(timed(@[@"I keep a gr**n lamp and a bl** door"]), timed(@[@"I keep a green lamp and a white door"]));
    CHECK([SGKaraokeLineText(half[0]) isEqualToString:@"I keep a green lamp and a bl** door"]);
    CHECK([SGLyricsFilledLines(half, timed(@[@"I keep a green lamp and a blue door"]))[0].givenText isEqualToString:@"I keep a gr**n lamp and a bl** door"]);
    CHECK(!SGKaraokeLinesTakingWords(timed(@[@"a gr**n lamp", @"walk along"]), given, full));
    CHECK(!SGKaraokeOnlyWordsDiffer(given, timed(@[@"a green lamp"])));
    CHECK(!SGKaraokeOnlyWordsDiffer(given, SGKaraokeEstimatedLines(@[@1500, @4000], @[@"a green lamp", @"walk along"])));
}

// Letters whose length changes on the way: written as a letter and its accent, folded to two (ß, a ligature), or
// outside the 16 bits of a unichar. A word is counted in letters as read, and is left starred when the two disagree.
static void checkLetters(void) {
#define IN(word) (@"we go " word @" to the sea")
#define ACUTE @"\u0301"
#define BOLD @"\U0001D41B"
    FILLS(IN(@"e" ACUTE @"e" ACUTE @"e" ACUTE @"**"), IN(@"\u00e9\u00e9\u00e9xy"), IN(@"e" ACUTE @"e" ACUTE @"e" ACUTE @"xy"));
    FILLS(IN(@"a*b*c"), IN(@"ae" ACUTE @"be" ACUTE @"c"), IN(@"ae" ACUTE @"be" ACUTE @"c"));
    FILLS(IN(@"a*b*c"), IN(@"a\u00e9b\u00e9c"), IN(@"a\u00e9b\u00e9c"));
    FILLS(IN(@"****"), IN(@"e" ACUTE @"abe" ACUTE), IN(@"e" ACUTE @"abe" ACUTE));
    // ß is one letter, which folds to two and has two as a capital.
    FILLS(IN(@"stra*e"), IN(@"stra\u00dfe"), IN(@"stra\u00dfe"));
    FILLS(IN(@"****"), IN(@"s\u00fc\u00dfen"), IN(@"s\u00fc\u00dfen"));
    LEAVES(IN(@"s*ra**e"), IN(@"stra\u00dfe"));
    LEAVES(@"WE GO S*RA*E TO THE SEA", IN(@"stra\u00dfe"));
    LEAVES(@"WE GO STRA*E TO THE SEA", IN(@"stra\u00dfe"));
    LEAVES(@"WE GO STRA\u1e9e*N TO THE SEA", IN(@"stra\u00dfen"));
    // A ligature is one letter too, a full width letter the same letter.
    FILLS(IN(@"\ufb01***"), IN(@"\ufb01nal"), IN(@"\ufb01nal"));
    LEAVES(IN(@"\ufb01***"), IN(@"final"));
    LEAVES(IN(@"f**al"), IN(@"\ufb01nal"));
    FILLS(IN(@"\uff47\uff52**\uff4e"), IN(@"green"), IN(@"\uff47\uff52ee\uff4e"));
    FILLS(IN(@"gr**n"), IN(@"\uff47\uff52\uff45\uff45\uff4e"), IN(@"gr\uff45\uff45n"));
    // Outside the BMP: a letter that shows counts, so the stars after it are not a word of their own.
    LEAVES(IN(BOLD @"**"), IN(@"at"));
    FILLS(IN(BOLD @"**"), IN(BOLD @"at"), IN(BOLD @"at"));
    FILLS(IN(@"a*t*"), IN(@"a" BOLD @"t" BOLD), IN(@"a" BOLD @"t" BOLD));
    // Four stars in two are no mark for any length.
    LEAVES(IN(@"**'**"), IN(@"bad"));
    FILLS(IN(@"**'**"), IN(@"ba'de"), IN(@"ba'de"));
    // An accent on a star is no letter to fill.
    LEAVES(IN(@"b*" ACUTE @"*"), IN(@"b\u00e9d"));

    // A timed word cut between a letter and its accent.
    SGKaraokeLine *line = [SGKaraokeLine new];
    line.words = @[word(@"we", 0, 100, NO), word(@"be", 100, 200, NO), word(ACUTE @"*", 200, 300, YES), word(@"*", 300, 400, YES), word(@"sea", 400, 500, NO)];
    line.end = 500;
    SGKaraokeLine *full = SGLyricsFilledLines(@[line], timed(@[@"we b\u00e9xy sea"])).firstObject;
    CHECK(full.words.count == 5 && [full.words[1].text isEqualToString:@"be"] && [full.words[2].text isEqualToString:ACUTE @"x"] && [full.words[3].text isEqualToString:@"y"]);
    // A star whose accent is the next piece's.
    line.words = @[word(@"we", 0, 100, NO), word(@"b**", 100, 200, NO), word(ACUTE @"d", 200, 300, YES), word(@"sea", 400, 500, NO)];
    CHECK(!SGLyricsFilledLines(@[line], timed(@[@"we baed sea"])));
}

static int upTo(int n) {
    return (int)(drand48() * n);
}

// Whether `full` is `masked` with something for each run of stars and nothing else touched.
static BOOL onlyStars(NSString *masked, NSString *full) {
    NSMutableString *pattern = [NSMutableString stringWithString:@"^"];
    NSScanner *scanner = [NSScanner scannerWithString:masked];
    scanner.charactersToBeSkipped = nil;
    NSCharacterSet *star = [NSCharacterSet characterSetWithCharactersInString:@"*"];
    while (!scanner.atEnd) {
        NSString *part = nil;
        if ([scanner scanCharactersFromSet:star intoString:&part]) [pattern appendString:@"[\\s\\S]*"];
        else if ([scanner scanUpToCharactersFromSet:star intoString:&part]) [pattern appendString:[NSRegularExpression escapedPatternForString:part]];
    }
    [pattern appendString:@"\\z"];
    NSRegularExpression *expression = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    return [expression numberOfMatchesInString:full options:0 range:NSMakeRange(0, full.length)] == 1;
}

// Without its apostrophes, which a word loses on its way into the stars.
static NSString *foldedAll(NSString *text) {
    return [[text stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping
            stringByReplacingOccurrencesOfString:@"'" withString:@""];
}

// Made-up words of such letters, starred out anywhere, cut into pieces anywhere, against the word itself written
// another way, the word with a letter less, and other words: only stars change, and to nothing but the word.
static void checkRandomWords(void) {
    NSArray<NSString *> *letters = @[@"a", @"b", @"k", @"E", @"\u00e9", @"e\u0301", @"n\u0303", @"\u00df", @"\ufb01", @"\uff47", @"\U0001D41B", @"\u0130", @"\u0149",
                                     @"\u03a3", @"\u01f0", @"\u1100\u1161", @"\uac00", @"\u0915\u093f", @"o\u0302\u0301", @"'", @"*\u0301", @"7"];
    srand48(20261223);
    NSUInteger filledIn = 0, withLetters = 0;
    for (int round = 0; round < 40000; round++) @autoreleasepool {
        NSMutableArray<NSString *> *whole = [NSMutableArray array];
        for (int i = 0, n = 2 + upTo(6); i < n; i++) [whole addObject:letters[(NSUInteger)upTo(round % 2 ? 9 : (int)letters.count)]];
        NSMutableArray<NSString *> *shown = [whole mutableCopy];
        for (NSUInteger i = 0; i < shown.count; i++) if (upTo(2)) shown[i] = @"*";
        NSString *said = [whole componentsJoinedByString:@""], *mask = upTo(8) ? [shown componentsJoinedByString:@""] : @"****";
        BOOL itself = NO;
        NSString *theirs = said;
        switch (upTo(5)) {
            case 0: theirs = [[whole subarrayWithRange:NSMakeRange(1, whole.count - 1)] componentsJoinedByString:@""]; break;
            case 1: theirs = [[whole reverseObjectEnumerator].allObjects componentsJoinedByString:@""]; break;
            case 2: theirs = said.decomposedStringWithCanonicalMapping; itself = YES; break;
            case 3: theirs = said.precomposedStringWithCanonicalMapping; itself = YES; break;
            default: itself = YES;
        }
        NSString *before = upTo(4) ? @"we go " : @"WE GO ", *after = [before isEqualToString:@"WE GO "] ? @" TO" : @" to";
        NSString *row = [NSString stringWithFormat:@"%@%@%@", before, mask, after];
        NSArray<SGKaraokeLine *> *from = timed(@[[NSString stringWithFormat:@"we go %@ to", theirs]]);

        NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
        for (NSString *each in @[before, after]) for (NSString *part in [each componentsSeparatedByString:@" "]) if (part.length) [words addObject:word(part, 1000, 1100, NO)];
        NSUInteger at = 2;
        for (NSUInteger i = 0; i < mask.length;) {
            NSUInteger cut = MIN(mask.length, i + 1 + (NSUInteger)upTo(3));
            if (cut < mask.length && CFStringIsSurrogateLowCharacter([mask characterAtIndex:cut])) cut++;
            [words insertObject:word([mask substringWithRange:NSMakeRange(i, cut - i)], 1000, 1100, i > 0) atIndex:at++];
            i = cut;
        }
        SGKaraokeLine *line = [SGKaraokeLine new];
        line.words = words;
        line.start = 1000;
        line.end = 1100;
        CHECK([SGKaraokeLineText(line) isEqualToString:row]);
        SGKaraokeLine *full = SGLyricsFilledLines(@[line], from).firstObject;
        NSString *text = SGLyricsFilledTexts(@[row], @[@1000], from).firstObject;
        CHECK(!full == !text && (!full || [SGKaraokeLineText(full) isEqualToString:text]));
        if (!full) continue;
        CHECK(onlyStars(row, text));
        for (SGKaraokeWord *part in full.words) CHECK(part.text.length);
        if (!itself || [text containsString:@"*"]) continue;
        CHECK([foldedAll(text) isEqualToString:foldedAll([NSString stringWithFormat:@"we go %@ to", said])]);
        filledIn++;
        withLetters += [mask rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound;
    }
    CHECK(filledIn > 4000 && withLetters > 3000);   // the words that fit did go in
}

int main(void) {
    @autoreleasepool {
        checkMasks();
        checkDashes();
        checkRefusals();
        checkRepeats();
        checkLines();
        checkKept();
        checkLetters();
        checkRandomWords();
        printf("lyrics-words: all checks passed\n");
    }
    return 0;
}
