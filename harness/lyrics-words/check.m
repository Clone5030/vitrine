// Checks the words filled in for the ones a source stars out (LyricsWordMatch.m), on the Mac and with no network. Every
// line here is made up, with harmless words starred out. Exits non-zero on the first wrong answer.
#import "songs.h"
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

static BOOL otherSongs(NSArray<NSString *> *a, NSArray<NSString *> *b) {
    return SGLyricsAreOtherSongs([SGLyricsWordSets setsOf:a], [SGLyricsWordSets setsOf:b]);
}

// Another song's words are told from the song's own, and nothing else is taken for them.
static void checkOtherSongs(void) {
    NSArray<NSString *> *song = SGMadeUpSong(), *other = SGMadeUpOtherSong();
    CHECK(otherSongs(song, other) && otherSongs(other, song));
    NSArray<NSString *> *(^each)(NSString *(^)(NSString *)) = ^(NSString *(^change)(NSString *)) {
        NSMutableArray<NSString *> *changed = [NSMutableArray array];
        for (NSString *line in song) [changed addObject:change(line)];
        return changed;
    };
    // Starred words, and all of it starred; other letters, marks and line breaks; a part of it, a verse more, another order.
    CHECK(!otherSongs(song, each(^(NSString *line) { return [[line stringByReplacingOccurrencesOfString:@"kettle" withString:@"k****e"] stringByReplacingOccurrencesOfString:@"take" withString:@"****"]; })));
    CHECK(!otherSongs(song, each(^(NSString *line) { return @"**** *** ****"; })));
    CHECK(!otherSongs(song, each(^(NSString *line) { return [line.uppercaseString stringByReplacingOccurrencesOfString:@" AND " withString:@", & "]; })));
    CHECK(!otherSongs(song, [[song componentsJoinedByString:@" "] componentsSeparatedByString:@" the "]));
    CHECK(!otherSongs(song, [song subarrayWithRange:NSMakeRange(6, 4)]));
    CHECK(!otherSongs(song, song.reverseObjectEnumerator.allObjects));
    // A remix or live version with new verses round the old chorus.
    CHECK(!otherSongs(song, [other arrayByAddingObjectsFromArray:[song subarrayWithRange:NSMakeRange(4, 2)]]));
    // Too little to tell by: a short song, and one of few words said over.
    CHECK(!otherSongs(song, [other subarrayWithRange:NSMakeRange(0, 3)]));
    CHECK(!otherSongs(song, each(^(NSString *line) { return @"La la la la la la oh oh oh, na na na na"; })));
    CHECK(!otherSongs(song, @[]) && !otherSongs(@[], @[]));
    // A translation, in the same letters and in others, and words written out in Latin letters.
    NSArray<NSString *> *spanish = @[@"Dejé la tetera en el fuego y tú estabas en la puerta", @"Contamos todos los barcos de papel en la cocina abierta",
        @"Y si la lluvia quiere entrar que encuentre nuestra cama", @"Dijiste que el techo aguantará y eso dijo tu mama", @"Llévame por el patio antes de que apaguen las luces",
        @"Hay una escalera vieja de la que nadie habla en las noches", @"Yo sé que el panadero tiene una campana para ti", @"Así que toma el pan y la sal y la ventana de aquí",
        @"Mi hermano guarda un pez de madera que nunca vio el mar", @"Tiene un gancho, tiene un nombre y no me deja de mirar"];
    NSArray<NSString *> *russian = @[@"Я оставил чайник на плите, а ты стояла у дверей", @"Мы считали лодки из бумаги на полу и ждали дней", @"И если дождь идёт сюда, то пусть найдёт кровать",
        @"Ты говорила, крыша держит, и не надо больше ждать", @"Неси меня через весь двор, пока горят огни", @"Там лестница стоит в сарае, мы с тобой одни"];
    NSArray<NSString *> *romanised = @[@"watashi wa yakan o hi ni kaketa mama anata wa tobira no mae ni ita", @"kami no fune o zenbu kazoeta daidokoro no yuka no ue de futari de",
        @"ame ga haitte kuru nara beddo o mitsukete mo ii yo to itta", @"yane wa mada motsu to anata wa itta sore ga anata no kotoba datta", @"akari ga kieru mae ni niwa o koete watashi o hakonde hoshii"];
    for (NSArray<NSString *> *another in @[spanish, russian, romanised]) CHECK(!otherSongs(song, another));
    // Two languages with many words in common are still two languages.
    NSArray<NSString *> *portuguese = @[@"Deixei a chaleira no fogo e tu estavas parada de frente para a porta", @"Contamos todos os barcos de papel na cozinha aberta",
        @"E se a chuva quer entrar que encontre a nossa cama", @"Disseste que o teto aguenta e isso disse a tua mama", @"Leva-me pelo quintal antes de que apaguem as luzes",
        @"Tem uma escada velha de que ninguém fala nas noites", @"Eu sei que o padeiro tem uma campainha para ti", @"Assim que toma o pan e o sal e a janela de aqui",
        @"Meu irmão guarda um peixe de madeira que nunca viu o mar", @"Tem um gancho, tem um nome e não me deixa de olhar"];
    CHECK(!otherSongs(spanish, portuguese));
    // Chinese by the letter: the same words in the other letters stay, another song's do not.
    NSArray<NSString *> *chinese = @[@"我把水壶放在炉子上你站在门口等着我", @"我们数着厨房地上所有的纸船一直到天亮", @"如果雨要进来就让它找到那张旧床", @"你说屋顶现在还撑得住这就是你说的话",
                                     @"在灯熄灭以前请带我走过那个院子", @"仓库里有一把梯子从来没有人提起它"];
    NSArray<NSString *> *chineseOther = @[@"早晨田里的拖拉机涂得像天空一样蓝", @"你戴着手套向我挥手从来不说是为什么", @"我的口袋里有钉子和锤子还有一个计划", @"要给所有的鹅造一座桥再给每个人一座",
                                          @"黄色的外套你可以留着它对两个人太小", @"让我开车带你去湖边那个湖是用铁做的"];
    NSMutableArray<NSString *> *traditional = [NSMutableArray array];
    for (NSString *line in chinese) [traditional addObject:[line stringByApplyingTransform:@"Hant-Hans" reverse:YES]];
    CHECK(![traditional isEqualToArray:chinese] && !otherSongs(chinese, traditional));
    CHECK(otherSongs(chinese, chineseOther) && otherSongs(traditional, chineseOther));
    CHECK(!otherSongs(song, chinese));
    // One song in two systems of romanising: the words differ, the consonants do not.
    NSArray<NSString *> *hindi = @[@"Meri raat ki khidki se tum hi dikhte ho", @"Yeh deewar bhi kehti hai ki tum yahan rehte ho", @"Neeli patang udti rahi dheere dheere se", @"Hum ne baarish ko pakda tha apne haathon se",
        @"Chhote se ghar mein ek purani ghadi bolti hai", @"Woh har subah tumhare naam ki khushboo gholti hai", @"Chalo nadi ke paar chalein jahan phool khilte hain", @"Do raaste door jaakar bhi kabhi to milte hain"];
    NSArray<NSString *> *hindiAgain = @[@"Meree rat kee khirkee se tum hee dikhate ho", @"Ye divaar bhee kahatee hai ke tum yahaan rahate ho", @"Nili patang udatee rahee dhire dhire se", @"Ham ne barish ko pakada tha apane hathon se",
        @"Chote se ghar me ek puraanee ghadee bolatee hai", @"Vo har subaha tumhaare nam kee khushabu gholatee hai", @"Chalo nadee ke par chalen jahaan phul khilate hain", @"Do raste dur jaakar bhee kabhee to milate hain"];
    CHECK(!otherSongs(hindi, hindiAgain));
    NSArray<NSString *> *arabic = @[@"Habibi ya nour el ein ya sakin khayali", @"Ana fi el beit el adeem w el bab maftouh", @"El amar fo2 el sath shayef kol haga", @"W enta ba3eed w el tareeq taweel awy", @"Katabt esmak 3ala el hayt b lon el bahr", @"W el reeh gat w masahet kol el kalam", @"Erga3 ya habibi el shay lessa sokhn", @"W el korsy fady men yom ma mshet", @"Kol leila as2al el negoum 3annak", @"W te2ol el negoum enta fi el tareeq"];
    NSArray<NSString *> *arabicAgain = @[@"Habibi ya noor il ein ya saken khayali", @"Ana fil beit il qadim w il bab maftooh", @"El qamar fouq el sateh shayef kull haga", @"Winta baeed w it tareeq tawil awy", @"Katabt ismak ala el heit b loun el bahr", @"Wel reeh gat wi masahet kull el kalaam", @"Irgaa ya habibi ish shay lissa sokhn", @"Wel korsy faadi men yoom ma mishet", @"Kull leila asal el nugoom annak", @"Wi tiqool el nugoom enta fit tareeq"];
    CHECK(!otherSongs(arabic, arabicAgain));
    CHECK(otherSongs(song, other));
    SGLyricsWordSets *mine = [SGLyricsWordSets setsOf:song];
    CHECK(SGLyricsAreOneSong(mine, [SGLyricsWordSets setsOf:[song.reverseObjectEnumerator.allObjects arrayByAddingObject:@"One more line"]]) && !SGLyricsAreOneSong(mine, [SGLyricsWordSets setsOf:other]));
}

// Lines with every word timed, 3 s apart and 200 ms a word. A | cuts a word into joined pieces.
static NSArray<SGKaraokeLine *> *wordTimed(NSArray<NSString *> *texts) {
    NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray array];
    [texts enumerateObjectsUsingBlock:^(NSString *text, NSUInteger n, BOOL *stop) {
        NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
        NSInteger at = 1000 + 3000 * (NSInteger)n;
        for (NSString *each in [text componentsSeparatedByString:@" "]) {
            BOOL joined = NO;
            for (NSString *piece in [each componentsSeparatedByString:@"|"]) {
                [words addObject:word(piece, at, at + 180, joined)];
                at += 200;
                joined = YES;
            }
        }
        SGKaraokeLine *line = [SGKaraokeLine new];
        line.words = words;
        line.start = words.firstObject.start;
        line.end = words.lastObject.end;
        line.timing = SGKaraokeTimingWords;
        [lines addObject:line];
    }];
    return lines;
}

// Each word with its time, to see that none moved.
static NSString *timesOf(NSArray<SGKaraokeLine *> *lines) {
    NSMutableString *times = [NSMutableString string];
    for (SGKaraokeLine *line in lines) {
        [times appendFormat:@"[%ld %ld", (long)line.start, (long)line.end];
        for (SGKaraokeWord *word in line.words) [times appendFormat:@" %ld-%ld%@", (long)word.start, (long)word.end, word.joined ? @"j" : @""];
        [times appendString:@"]"];
    }
    return times;
}

// The first line joined with another source's, both between two lines that agree; "" when nothing is joined.
static NSString *joined(NSString *mine, NSString *theirs) {
    NSArray<SGKaraokeLine *> *ours = wordTimed(@[mine, @"the kettle sings beside the window", @"and every spoon is counted twice"]);
    NSArray<SGKaraokeLine *> *lines = SGLyricsJoinedLines(ours, timed(@[theirs, @"the kettle sings beside the window", @"and every spoon is counted twice"]), NO);
    if (!lines) return @"";
    CHECK([timesOf(lines) isEqualToString:timesOf(ours)]);
    return SGKaraokeLineText(lines[0]);
}
#define JOINS(mine, theirs, to) CHECK([joined(mine, theirs) isEqualToString:to])

static void checkJoined(void) {
    // One, two and three words that differ between words that agree take the other's, at the song's start too.
    JOINS(@"I painted the garden date green today", @"I painted the garden gate green today", @"I painted the garden gate green today");
    JOINS(@"I pointed a garden gate green today", @"I painted the garden gate green today", @"I painted the garden gate green today");
    JOINS(@"I pointed a garter gate green today", @"I painted the garden gate green today", @"I painted the garden gate green today");
    JOINS(@"We painted the garden gate green today", @"I painted the garden gate green today", @"I painted the garden gate green today");
    // Four are left, and so is another number of words: none is added, dropped or moved.
    JOINS(@"I pointed a garter date green today", @"I painted the garden gate green today", @"I pointed a garter date green today");
    JOINS(@"I painted the car den gate green today", @"I painted the garden gate green today", @"I painted the car den gate green today");
    JOINS(@"I painted the gate green today", @"I painted the garden gate green today", @"I painted the gate green today");
    JOINS(@"I painted the old garden gate green today", @"I painted the garden gate green today", @"I painted the old garden gate green today");
    JOINS(@"I painted the carden gate green today", @"I painted the car den gate green today", @"I painted the carden gate green today");
    // A starred word stays, with the run it is in. It is the filling's to do.
    JOINS(@"I painted the g****n gate green today", @"I painted the garden gate green today", @"I painted the g****n gate green today");
    JOINS(@"I painted a g****n gate green today", @"I painted the garden gate green today", @"I painted a g****n gate green today");
    JOINS(@"I painted the garden gate green today", @"I painted the g****n gate green today", @"I painted the garden gate green today");
    // The same word written another way is ours. What stands around a word stays, and so does our line's case.
    JOINS(@"Dont paint the garden gate, green today", @"Don't paint the garden gate green today", @"Dont paint the garden gate, green today");
    JOINS(@"I painted the garden (date), green today", @"I painted the garden gate green today", @"I painted the garden (gate), green today");
    JOINS(@"I PAINTED THE GARDEN DATE GREEN", @"I painted the garden gate green", @"I PAINTED THE GARDEN GATE GREEN");
    JOINS(@"I painted the garden date green", @"I PAINTED THE GARDEN GATE GREEN", @"I painted the garden gate green");
    JOINS(@"Pointed the garden gate green", @"painted the garden gate green", @"Painted the garden gate green");
    JOINS(@"pointed the garden gate green", @"Painted the garden gate green", @"painted the garden gate green");
    JOINS(@"Your painting the garden gate", @"I'm painting the garden gate", @"I'm painting the garden gate");
    // A word sung in pieces keeps each piece and its time. With fewer letters than pieces the one before is held.
    NSArray<SGKaraokeLine *> *pieces = wordTimed(@[@"I painted the gar|ter gate green", @"the kettle sings beside the win|d|ow"]);
    NSArray<SGKaraokeLine *> *one = SGLyricsJoinedLines(pieces, timed(@[@"I painted the garden gate green", @"the kettle sings beside the window"]), NO);
    CHECK([textsOf(one)[0] isEqualToString:@"I painted the garden gate green"] && [timesOf(one) isEqualToString:timesOf(pieces)]);
    CHECK([one[0].words[3].text isEqualToString:@"gar"] && [one[0].words[4].text isEqualToString:@"den"] && one[0].words[4].joined);
    one = SGLyricsJoinedLines(wordTimed(@[@"I painted a|n|y gate green"]), timed(@[@"I painted my gate green"]), NO);
    CHECK([textsOf(one)[0] isEqualToString:@"I painted my gate green"] && one[0].words.count == 6 && one[0].words[3].end == 1980);

    // A run that crosses from one of our lines into the next is left; one inside a line that the other source breaks is not.
    NSArray *crossing = @[@"we carried the ladder over", @"their hill before the rain came"];
    CHECK([textsOf(SGLyricsJoinedLines(wordTimed(crossing), timed(@[@"we carried the ladder up", @"the hill before the rain came"]), NO)) isEqualToArray:crossing]);
    NSArray *broken = SGLyricsJoinedLines(wordTimed(@[@"we carried the ladder over a hill before the rain came"]), timed(@[@"we carried the ladder", @"Up the hill before the rain came"]), NO);
    CHECK([textsOf(broken) isEqualToArray:@[@"we carried the ladder up the hill before the rain came"]]);

    // Backing vocals, the translation and the romanised line stay ours.
    NSArray<SGKaraokeLine *> *own = wordTimed(@[@"I painted the garden date green", @"the kettle sings beside the window"]);
    own[0].backing = wordTimed(@[@"painted it grin"])[0];
    SGKaraokeLine *roman = timed(@[@"romanised"])[0];
    own[0].translation = @"t";
    own[0].pronunciation = roman;
    NSArray<SGKaraokeLine *> *theirs = wordTimed(@[@"I painted the garden gate green", @"the kettle sings beside the window"]);
    theirs[0].backing = wordTimed(@[@"painted it green"])[0];
    theirs[0].translation = @"u";
    one = SGLyricsJoinedLines(own, theirs, NO);
    CHECK([textsOf(one)[0] isEqualToString:@"I painted the garden gate green"] && [SGKaraokeLineText(one[0].backing) isEqualToString:@"painted it grin"]);
    CHECK([one[0].translation isEqualToString:@"t"] && one[0].pronunciation == roman);
    // A translation saved for the misheard line is not the corrected one's: only words filled in keep the given text.
    CHECK(!one[0].givenText);
    CHECK([textsOf(own)[0] isEqualToString:@"I painted the garden date green"] && one[1] == own[1]);

    // Chinese goes by the letter, whichever of its two scripts the other source writes, and keeps ours.
    one = SGLyricsJoinedLines(wordTimed(@[@"我把花园的们漆成绿色", @"水壶在窗边唱歌"]), timed(@[@"我把花園的門漆成綠色", @"水壺在窗邊唱歌"]), NO);
    CHECK([textsOf(one) isEqualToArray:(@[@"我把花园的门漆成绿色", @"水壶在窗边唱歌"])]);

    NSArray *unlike = @[@"我把花园的木头门漆成绿色", @"水壶在窗边唱歌"];
    CHECK([textsOf(SGLyricsJoinedLines(wordTimed(unlike), timed(@[@"我把花园的水泥墙面漆成绿色", @"水壶在窗边唱歌"]), NO)) isEqualToArray:unlike]);

    // Not joined: no word timing, too little in common, another song. The same words are joined, though nothing changes.
    CHECK(!SGLyricsJoinedLines(timed(@[@"I painted the garden date green"]), timed(@[@"I painted the garden gate green"]), NO));
    CHECK(!SGLyricsJoinedLines(wordTimed(@[@"I painted the garden gate green"]), timed(@[@"you carried a ladder and the rain"]), NO));
    CHECK(!SGLyricsJoinedLines(wordTimed(@[@"I painted the garden gate green"]), @[], NO) && !SGLyricsJoinedLines(@[], timed(@[@"I painted"]), NO));
    CHECK(!SGLyricsJoinedLines(wordTimed(SGMadeUpSong()), timed(SGMadeUpOtherSong()), NO));
    CHECK([textsOf(SGLyricsJoinedLines(wordTimed(SGMadeUpSong()), timed(SGMadeUpSong()), NO)) isEqualToArray:SGMadeUpSong()]);

    // A strong word of ours, or one made up from it, stays when theirs is tame, and the rest of the line is theirs. A clean track
    // takes the tame one. A name and a word that begins alike are taken as any other, and so is a strong word for our tame one.
    NSArray *strong = @[@"what a dicktionary on the garden date", @"the damn shit sings beside the winter", @"we met Dickens at the cocktail bar tonight"];
    NSArray *tame = @[@"what a dictionary on the garden gate", @"the damn ship sings beside the window", @"we met chickens at the cockpit bar tonight"];
    CHECK([textsOf(SGLyricsJoinedLines(wordTimed(strong), timed(tame), NO)) isEqualToArray:(@[@"what a dicktionary on the garden gate", @"the damn shit sings beside the window", tame[2]])]);
    CHECK([textsOf(SGLyricsJoinedLines(wordTimed(strong), timed(tame), YES)) isEqualToArray:tame]);
    CHECK([textsOf(SGLyricsJoinedLines(wordTimed(tame), timed(strong), NO)) isEqualToArray:strong]);
    // Two side by side, one of them strong: each for itself.
    CHECK([textsOf(SGLyricsJoinedLines(wordTimed(@[@"I painted the bitch date green today"]), timed(@[@"I painted the beach gate green today"]), NO)) isEqualToArray:@[@"I painted the bitch gate green today"]]);
}

// The strong words of an explicit version swapped for Spotify's, and what is not swapped.
static void checkExplicit(void) {
    SGLyricsWordSets *(^sets)(NSArray<NSString *> *) = ^(NSArray<NSString *> *texts) {
        SGLyricsWordSets *made = [SGLyricsWordSets setsOf:texts];
        NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
        for (NSUInteger i = 0; i < texts.count; i++) [starts addObject:@(wordTimed(texts)[i].start)];
        made.starts = starts;
        return made;
    };
    __block BOOL unfit = NO;
    NSArray<SGKaraokeLine *> *(^swapped)(NSArray<SGKaraokeLine *> *, NSArray<NSString *> *) = ^(NSArray<SGKaraokeLine *> *lines, NSArray<NSString *> *spotify) {
        return SGLyricsCleanLines(lines, [SGLyricsWordSets setsOf:textsOf(lines)], sets(spotify), &unfit);
    };
    NSArray<NSString *> *song = SGMadeUpSong(), *explicit = SGMadeUpExplicitSong();
    NSArray<NSString *> *(^with)(NSArray<NSString *> *, NSUInteger, NSString *) = ^(NSArray<NSString *> *of, NSUInteger row, NSString *line) {
        NSMutableArray<NSString *> *other = [of mutableCopy];
        other[row] = line;
        return other;
    };

    // Every place gets Spotify's words; the one word that Spotify leaves out stays.
    NSArray<SGKaraokeLine *> *own = wordTimed(explicit), *clean = swapped(own, song);
    CHECK(!unfit && [textsOf(clean) isEqualToArray:with(song, 7, explicit[7])]);
    CHECK([textsOf(own) isEqualToArray:explicit]);
    for (NSUInteger i = 0; i < own.count; i++) {
        CHECK(clean[i].start == own[i].start && clean[i].end == own[i].end && clean[i].timing == SGKaraokeTimingWords);
        CHECK((clean[i] == own[i]) == [explicit[i] isEqualToString:clean[i].givenText ? @"" : explicit[i]]);
        if (clean[i] != own[i]) CHECK([clean[i].givenText isEqualToString:explicit[i]]);
    }
    // One for one takes the time of the word, and every other word keeps its own: the end of a line, its start.
    for (NSNumber *row in @[@1, @3, @6]) {
        NSArray<SGKaraokeWord *> *now = clean[row.unsignedIntegerValue].words, *was = own[row.unsignedIntegerValue].words;
        CHECK(now.count == was.count);
        for (NSUInteger w = 0; w < now.count; w++) CHECK(now[w].start == was[w].start && now[w].end == was[w].end);
    }
    // Two for one ("this shit"), one for two ("bitch"): the time of what goes, by the letters, and the others' as they were.
    NSArray<SGKaraokeWord *> *now = clean[4].words, *was = own[4].words;
    CHECK(now.count + 1 == was.count && [now[2].text isEqualToString:@"me"] && now[2].start == was[2].start && now[2].end == was[3].end);
    for (NSUInteger w = 3; w < now.count; w++) CHECK(now[w].start == was[w + 1].start && now[w].end == was[w + 1].end);
    now = clean[8].words;
    was = own[8].words;
    NSInteger length = was[1].end - was[1].start;
    CHECK(now.count == was.count + 1 && now[1].start == was[1].start && now[1].end == was[1].start + length * 6 / 13 && now[2].start == now[1].end && now[2].end == was[1].end);
    for (NSUInteger w = 3; w < now.count; w++) CHECK(now[w].start == was[w - 1].start && now[w].end == was[w - 1].end);

    // A page's text the same way.
    CHECK([SGLyricsCleanTexts(explicit, sets(explicit), sets(song), &unfit) isEqualToArray:with(song, 7, explicit[7])] && !unfit);
    // Nothing to swap: the same words, a word that only looks strong, and one in Japanese.
    CHECK(!swapped(wordTimed(song), song) && !unfit);
    CHECK(!swapped(wordTimed(with(song, 6, @"I know the baker has a shita he only rings for you")), song) && !unfit);
    CHECK(!swapped(wordTimed(with(song, 6, @"I know the baker has a cocktail he only rings for you")), song) && !unfit);
    // The punctuation, a translation, a pronunciation and the backing vocals stay; those have their words swapped too.
    own = wordTimed(with(song, 6, @"I know the baker has a weed, he only rings for you"));
    own[6].translation = @"t";
    own[6].pronunciation = own[0];
    own[5].backing = wordTimed(@[@"the shit in the lamp"])[0];
    NSArray<NSString *> *spotify = with(song, 5, @"There is a ladder in the shed that no one talks about the ship in the lamp");
    clean = swapped(own, spotify);
    CHECK([SGKaraokeLineText(clean[6]) isEqualToString:@"I know the baker has a bell, he only rings for you"]);
    CHECK([clean[6].translation isEqualToString:@"t"] && clean[6].pronunciation == own[0]);
    CHECK([SGKaraokeLineText(clean[5].backing) isEqualToString:@"the ship in the lamp"] && [SGKaraokeLineText(own[5].backing) isEqualToString:@"the shit in the lamp"] && clean[5].words == own[5].words);
    // Sung twice, both are swapped.
    NSArray<NSString *> *twice = [explicit arrayByAddingObject:explicit[6]];
    clean = swapped(wordTimed(twice), [song arrayByAddingObject:song[6]]);
    CHECK([SGKaraokeLineText(clean[6]) isEqualToString:song[6]] && [SGKaraokeLineText(clean[10]) isEqualToString:song[6]]);
    // A word in timed pieces is one; a compound timed as one keeps its other half. A part of it for two words cannot be done.
    own = wordTimed(explicit);
    NSMutableArray<SGKaraokeWord *> *pieces = [own[6].words mutableCopy];
    SGKaraokeWord *we = [SGKaraokeWord new], *ed = [SGKaraokeWord new];
    we.text = @"we", ed.text = @"ed", ed.joined = YES;
    we.start = pieces[6].start, we.end = ed.start = pieces[6].start + 10, ed.end = pieces[6].end;
    [pieces replaceObjectsInRange:NSMakeRange(6, 1) withObjectsFromArray:@[we, ed]];
    own[6].words = pieces;
    now = swapped(own, song)[6].words;
    CHECK([now[6].text isEqualToString:@"bell"] && now[6].start == we.start && now[6].end == ed.end && now.count + 1 == pieces.count);
    CHECK([SGKaraokeLineText(swapped(wordTimed(with(song, 6, @"I know the baker has-weed he only rings for you")), with(song, 6, @"I know the baker has-bell he only rings for you"))[6]) isEqualToString:@"I know the baker has-bell he only rings for you"]);
    CHECK(!swapped(wordTimed(with(song, 6, @"I know the baker has-weed he only rings for you")), with(song, 6, @"I know the baker has a bell he only rings for you")) && unfit);
    // A starred word that Spotify's cannot be is swapped; one that it can be is left to the filling, and neither turns lines down.
    CHECK([SGKaraokeLineText(swapped(wordTimed(with(song, 6, @"I know the baker has a s******t he only rings for you")), song)[6]) isEqualToString:song[6]]);
    CHECK(!swapped(wordTimed(with(song, 6, @"I know the baker has a b**l he only rings for you")), song) && !unfit);

    // Over the end of a line as many words for as many go each into its own row, and one in a row without a strong word stays.
    CHECK([textsOf(swapped(wordTimed(with(explicit, 2, @"Bitch if the rain is coming in then let it find the bed")), song)) isEqualToArray:with(song, 7, explicit[7])] && !unfit);
    clean = swapped(wordTimed(with(explicit, 2, @"But if the rain is coming in then let it find the bed")), song);
    CHECK(!unfit && [SGKaraokeLineText(clean[1]) isEqualToString:song[1]] && [SGKaraokeLineText(clean[2]) hasPrefix:@"But if"]);
    CHECK(!swapped(wordTimed(with(explicit, 2, @"Bitch please if the rain is coming in then let it find the bed")), song) && unfit);
    // A backing vocal that Spotify leaves out stays and is in no one's way, also one that sings the line's end again.
    for (NSString *backing in @[@"oh yeah", @"along the kitchen shit"]) {
        own = wordTimed(explicit);
        own[1].backing = wordTimed(@[backing])[0];
        clean = swapped(own, song);
        CHECK(!unfit && [textsOf(clean) isEqualToArray:with(song, 7, explicit[7])] && [SGKaraokeLineText(clean[1].backing) isEqualToString:backing]);
    }
    // Spotify has it in the line: both have their words, and the line none of the backing vocal's.
    own = wordTimed(explicit);
    own[1].backing = wordTimed(@[@"yeah shit"])[0];
    clean = swapped(own, with(song, 1, [song[1] stringByAppendingString:@" yeah floor"]));
    CHECK(!unfit && [SGKaraokeLineText(clean[1]) isEqualToString:song[1]] && [SGKaraokeLineText(clean[1].backing) isEqualToString:@"yeah floor"]);
    // Not to be done: Spotify has too many words there, or most of the song is another text. The lines are not the clean version's.
    NSArray<NSString *> *longer = with(song, 6, @"I know the baker has a very old brass bell he only rings for you");
    CHECK(!swapped(wordTimed(explicit), longer) && unfit);
    // Times off Spotify's by more than a second: all along, from a cut on, or more and more; half a second is no matter.
    NSArray<SGKaraokeLine *> *(^late)(NSInteger (^)(NSUInteger)) = ^(NSInteger (^by)(NSUInteger)) {
        NSArray<SGKaraokeLine *> *lines = wordTimed(explicit);
        for (NSUInteger i = 0; i < lines.count; i++) lines[i].start += by(i);
        return lines;
    };
    CHECK(!swapped(late(^NSInteger(NSUInteger i) { return 1500; }), song) && unfit);
    CHECK(!swapped(late(^NSInteger(NSUInteger i) { return i < 6 ? 0 : -4000; }), song) && unfit);
    CHECK(!swapped(late(^NSInteger(NSUInteger i) { return (NSInteger)i * 200; }), song) && unfit);
    CHECK(swapped(late(^NSInteger(NSUInteger i) { return 500; }), song) && !unfit);
    CHECK(swapped(SGKaraokeStaticLines(explicit), song) && !unfit);
    // The words on both sides alone are too little.
    CHECK(!swapped(wordTimed(with(song, 7, @"Nobody ever told me the shit was always painted blue")), with(song, 7, @"Every single evening brings the window was never quite green")) && !unfit);
    // Every third word of the rest is another one, so few runs of three are the same: another text, though most words are.
    NSMutableArray<NSString *> *rewritten = [NSMutableArray array];
    for (NSString *line in song) {
        NSMutableArray<NSString *> *words = [[line componentsSeparatedByString:@" "] mutableCopy];
        for (NSUInteger w = 2; w < words.count; w += 3) words[w] = @"zebra";
        [rewritten addObject:[words componentsJoinedByString:@" "]];
    }
    rewritten[6] = explicit[6];
    CHECK(!swapped(wordTimed(rewritten), song) && unfit);
    // Another song or another verse is no explicit version.
    CHECK(!swapped(wordTimed([SGMadeUpOtherSong() arrayByAddingObject:@"the shit and the weed"]), song) && !unfit);
    CHECK(!swapped(wordTimed(with(song, 7, @"So nobody ever told me what the shit was all about in town too")), song) && !unfit);
    // Spotify's words with a strong or a censored word are not clean.
    CHECK(!sets(song).strong && sets(explicit).strong && sets(with(song, 6, @"I know the b****r")).strong && sets(with(song, 6, @"the f--k he rings")).strong);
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
        checkOtherSongs();
        checkExplicit();
        checkJoined();
        printf("lyrics-words: all checks passed\n");
    }
    return 0;
}
