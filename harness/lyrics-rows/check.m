// Checks how a line is broken into rows and what a stored lyrics look reads as. Exits non-zero on the first failure.
#import <UIKit/UIKit.h>
#import "Shared/Lyrics/KaraokeLines.h"
#import "Redesigned/Lyrics/LyricsLook.h"

#define CHECK(cond, ...) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: ", __LINE__); fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); exit(1); } } while (0)

// Pieces between spaces; "+" runs on from the piece before.
static SGKaraokeLine *line(NSString *text) {
    SGKaraokeLine *line = [SGKaraokeLine new];
    NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
    for (NSString *piece in [text componentsSeparatedByString:@" "]) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.joined = [piece hasPrefix:@"+"];
        word.text = word.joined ? [piece substringFromIndex:1] : piece;
        word.start = 1000 + 300 * (NSInteger)words.count;
        word.end = word.start + 300;
        [words addObject:word];
    }
    line.words = words;
    line.start = 1000;
    line.end = words.lastObject.end;
    return line;
}

static SGKaraokeStyle *styleOf(CGFloat size, BOOL pronunciation, BOOL translation, BOOL romanised) {
    return [[SGKaraokeStyle alloc] initWithSize:size order:@[@(SGKaraokeTextLyrics), @(SGKaraokeTextPronunciation), @(SGKaraokeTextTranslation)]
                                  pronunciation:pronunciation translation:translation romanised:romanised];
}

static SGKaraokeLineView *viewOf(SGKaraokeLine *line, CGFloat width, SGKaraokeStyle *style) {
    SGKaraokeLineView *view = [[SGKaraokeLineView alloc] initWithLine:line width:width style:style under:nil blurred:NO sweepsEstimates:NO];
    CHECK(view.bounds.size.height == SGKaraokeLineTops(@[line], width, style, 0, NULL)[1].doubleValue, "%s: not the height it was stacked with", SGKaraokeLineText(line).UTF8String);
    return view;
}

// The rows of word views as text, "/" between them; each has to stay inside the width and run in reading order.
static NSString *rowsOf(NSArray<UIView *> *words, CGFloat width, BOOL rightToLeft) {
    NSMutableString *read = [NSMutableString string];
    UIView *before = nil;
    for (UIView *view in words) {
        SGKaraokeWord *word = [view valueForKey:@"word"];
        CHECK(CGRectGetMinX(view.frame) >= 0 && CGRectGetMaxX(view.frame) <= width, "%s is outside the row", word.text.UTF8String);
        BOOL down = before && view.center.y > before.center.y + 1;
        if (before && !down) CHECK(rightToLeft ? CGRectGetMaxX(view.frame) <= CGRectGetMinX(before.frame) : CGRectGetMinX(view.frame) >= CGRectGetMaxX(before.frame),
                                   "%s runs into the word before", word.text.UTF8String);
        if (down) [read appendString:@"/"];
        else if (before && !word.joined) [read appendString:@" "];
        [read appendString:word.text];
        before = view;
    }
    return read;
}

static CGFloat widthOf(NSString *text, UIFont *font) {
    return ceil([text sizeWithAttributes:@{NSFontAttributeName: font}].width);
}

static void checkNamed(void) {
    SGKaraokeStyle *style = styleOf(34, NO, NO, NO);
    for (NSArray *c in @[
        @[@"And every lamp we ever lit", @370, @"And every lamp/we ever lit"],
        @[@"The kettle sits by the win +dow, on, off", @365, @"The kettle sits by/the window, on, off"],
        @[@"One row of it", @370, @"One row of it"],
        @[@"cold wa +ter", @130, @"cold/water"],                                   // two words, a row each: no other way
        @[@"oh un +be +liev +a +ble", @120, @"oh un/believ/able"],                 // wider than a row, so broken inside
        @[@"君 +の +名 +前 +を", @150, @"君の名/前を"],
        @[@"青 +い +空 +を +見 +た +よ", @215, @"青い空を/見たよ"],
        @[@"สวัสดี +ครับ +ฉัน +รัก", @190, @"สวัสดีครับ/ฉันรัก"],
        @[@"너를 사 +랑 +해 +요 영원히 너를", @260, @"너를 사랑해요/영원히 너를"],
        @[@"مرحبا بالعالم الجميل يا صديقي", @300, @"مرحبا بالعالم/الجميل يا صديقي"],
    ]) {
        SGKaraokeLine *sung = line(c[0]);
        CGFloat width = [c[1] doubleValue];
        NSString *read = rowsOf(viewOf(sung, width, style).lyricWords, width, SGKaraokeReadsRightToLeft(SGKaraokeLineText(sung)));
        CHECK([read isEqualToString:c[2]], "\"%s\" at %.0f, not \"%s\"", read.UTF8String, width, [c[2] UTF8String]);
        // A second voice, against the other edge, has the same rows.
        sung.align = SGKaraokeAlignTrailing;
        SGKaraokeLineView *other = viewOf(sung, width, style);
        CHECK([rowsOf(other.lyricWords, width, SGKaraokeReadsRightToLeft(SGKaraokeLineText(sung))) isEqualToString:read], "a second voice breaks \"%s\" another way", read.UTF8String);
    }
}

// Every way to break a line of up to nine words, against the rows it is given.
static void checkRandom(void) {
    SGKaraokeStyle *style = styleOf(34, NO, NO, NO);
    CGFloat space = widthOf(@" ", style.lyrics);
    NSArray<NSString *> *stock = @[@"I", @"we", @"lamp", @"river", @"paper", @"lanterns", @"everything", @"extraordinarily"];
    srand(7);
    NSUInteger several = 0;
    for (int n = 0; n < 400; n++) {
        NSUInteger count = 2 + (NSUInteger)rand() % 8;
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        CGFloat widths[9], width = 280 + rand() % 120;
        for (NSUInteger i = 0; i < count; i++) {
            [texts addObject:stock[(NSUInteger)rand() % stock.count]];
            widths[i] = widthOf(texts[i], style.lyrics);
        }
        NSUInteger fewest = NSUIntegerMax, leastAlone = NSUIntegerMax;
        for (NSUInteger breaks = 0; breaks < 1u << (count - 1); breaks++) {
            NSUInteger rows = 1, alone = 0, held = 1;
            CGFloat wide = widths[0];
            BOOL fits = YES;
            for (NSUInteger i = 1; i < count; i++) {
                if (breaks >> (i - 1) & 1) {
                    alone += held == 1;
                    rows++;
                    held = 1;
                    wide = widths[i];
                } else {
                    held++;
                    wide += space + widths[i];
                }
                fits = fits && wide <= width;
            }
            alone += held == 1;
            if (!fits || rows > fewest) continue;
            leastAlone = rows < fewest ? alone : MIN(alone, leastAlone);
            fewest = rows;
        }
        NSString *text = [texts componentsJoinedByString:@" "];
        NSArray<NSString *> *rows = [rowsOf(viewOf(line(text), width, style).lyricWords, width, NO) componentsSeparatedByString:@"/"];
        NSUInteger alone = 0;
        for (NSString *row in rows) alone += ![row containsString:@" "];
        CHECK(rows.count == fewest, "\"%s\" at %.0f takes %lu rows, not %lu", text.UTF8String, width, (unsigned long)rows.count, (unsigned long)fewest);
        CHECK(alone == leastAlone, "\"%s\" at %.0f has %lu words alone, not %lu", text.UTF8String, width, (unsigned long)alone, (unsigned long)leastAlone);
        several += rows.count > 1;
    }
    CHECK(several > 200, "only %lu lines had more than a row", (unsigned long)several);
}

// The label with this text, its rows between "/".
static NSString *asideRows(SGKaraokeLineView *view, NSString *key, CGFloat width) {
    UILabel *label = [view valueForKey:key];
    CHECK([label isKindOfClass:UILabel.class], "no %s", key.UTF8String);
    NSArray<NSString *> *rows = [label.text componentsSeparatedByString:@"\u2028"];
    // As many rows in the label as in the text: none of them wraps again.
    CHECK(fabs([label sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height - rows.count * label.font.lineHeight) < rows.count + 1, "%s wraps again", label.text.UTF8String);
    CHECK(CGRectGetMaxY(label.frame) <= view.bounds.size.height, "%s is cut", label.text.UTF8String);
    return [rows componentsJoinedByString:@"/"];
}

static void checkAsides(void) {
    for (NSArray *c in @[
        @[@"The old ferry leaves the harbor again tonight", @300, @"The old ferry leaves the/harbor again tonight"],
        @[@"A short one", @300, @"A short one"],
        @[@"古い船は今夜もまた静かな港を出て行く", @300, @"古い船は今夜もまた/静かな港を出て行く"],
        @[@"오래된 배가 오늘 밤에도 다시 항구를 떠나네", @250, @"오래된 배가 오늘 밤에도/다시 항구를 떠나네"],
    ]) {
        SGKaraokeLine *sung = line(@"la la");
        sung.translation = c[0];
        SGKaraokeLineView *view = viewOf(sung, [c[1] doubleValue], styleOf(34, NO, YES, NO));
        NSString *read = asideRows(view, @"_translation", [c[1] doubleValue]);
        printf("translation: %s\n", read.UTF8String);
        CHECK([read isEqualToString:c[2]], "\"%s\", not \"%s\"", read.UTF8String, [c[2] UTF8String]);
        CHECK([view.accessibilityValue isEqualToString:c[0]], "VoiceOver reads \"%s\"", view.accessibilityValue.UTF8String);
    }
    // A label breaks after a hyphen, which can save a row: the text never takes more rows than it takes there.
    NSString *hyphens = @"The well-known half-forgotten long-lost never-ending evening";
    for (CGFloat width = 150; width < 420; width += 5) {
        SGKaraokeLine *sung = line(@"la la");
        sung.translation = hyphens;
        UILabel *label = [viewOf(sung, width, styleOf(34, NO, YES, NO)) valueForKey:@"_translation"], *plain = [UILabel new];
        plain.font = label.font;
        plain.numberOfLines = 0;
        plain.text = hyphens;
        CGSize most = CGSizeMake(width, CGFLOAT_MAX);
        CHECK([label sizeThatFits:most].height <= [plain sizeThatFits:most].height, "hyphens at %.0f take a row more", width);
    }
    SGKaraokeLine *arabic = line(@"la la");
    arabic.translation = @"Spotify أغنية جديدة عن البحر والليل الطويل في المدينة";
    asideRows(viewOf(arabic, 260, styleOf(34, NO, YES, NO)), @"_translation", 260);
    SGKaraokeLine *russian = line(@"Старый паром снова уходит из тихой гавани сегодня");
    NSString *latin = asideRows(viewOf(russian, 330, styleOf(34, NO, NO, YES)), @"_romanised", 330);
    CHECK([latin containsString:@"/"], "the Latin letters are on one row: %s", latin.UTF8String);
    for (NSString *row in [latin componentsSeparatedByString:@"/"]) CHECK([row containsString:@" "], "the Latin letters have a word alone: %s", latin.UTF8String);

    // A pronunciation wider than its row, as Korean's is, is set in rows of its own under it.
    SGKaraokeLine *korean = line(@"너를 사랑해 정말");
    korean.pronunciation = line(@"neoreullllll saranghaeyoooo jeongmallllll");
    SGKaraokeStyle *style = styleOf(34, YES, NO, NO);
    CGFloat width = 330;
    SGKaraokeLineView *view = viewOf(korean, width, style);
    CHECK([rowsOf(view.lyricWords, width, NO) isEqualToString:@"너를 사랑해 정말"], "the Korean line wraps");
    NSArray<UIView *> *all = [view valueForKey:@"_words"];
    NSString *said = rowsOf([all subarrayWithRange:NSMakeRange(3, 3)], width, NO);
    printf("pronunciation: %s\n", said.UTF8String);
    CHECK([said containsString:@"/"], "the pronunciation is on one row: %s", said.UTF8String);
}

// The words as they stand on the screen, from the left, "/" between rows and "+" before a piece that touches the one left of it.
static NSString *seen(NSArray<UIView *> *words) {
    NSArray<UIView *> *across = [words sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat down = a.center.y - b.center.y;
        return fabs(down) > 1 ? (down < 0 ? NSOrderedAscending : NSOrderedDescending) : CGRectGetMinX(a.frame) < CGRectGetMinX(b.frame) ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableString *read = [NSMutableString string];
    UIView *left = nil;
    for (UIView *view in across) {
        BOOL down = left && view.center.y > left.center.y + 1;
        CGFloat gap = left && !down ? CGRectGetMinX(view.frame) - CGRectGetMaxX(left.frame) : 0;
        CHECK(gap >= 0, "%s lies over the word left of it", [[view valueForKeyPath:@"word.text"] UTF8String]);
        [read appendString:!left ? @"" : down ? @"/" : gap > 0 ? @" " : @"+"];
        [read appendString:[view valueForKeyPath:@"word.text"]];
        left = view;
    }
    return read;
}

// A line of two directions: the words written the other way read their own way among the rest.
static void checkTwoWays(void) {
    SGKaraokeStyle *style = styleOf(34, NO, NO, NO);
    for (NSArray<NSString *> *c in @[
        @[@"يا صديقي we go home", @"we go home صديقي يا"],
        @[@"Oh يا صديقي yes", @"Oh صديقي يا yes"],
        @[@"يا la +mp +light", @"la+mp+light يا"],
        @[@"ليلة Road 66", @"Road 66 ليلة"],
        @[@"ليلة 66 Road", @"Road 66 ليلة"],
        @[@"يا one - two - ليلة", @"ليلة - one - two يا"],
        @[@"שלום my old friend שלום", @"שלום my old friend שלום"],
    ]) {
        NSString *read = seen(viewOf(line(c[0]), 700, style).lyricWords);
        CHECK([read isEqualToString:c[1]], "\"%s\" stands as \"%s\", not \"%s\"", c[0].UTF8String, read.UTF8String, c[1].UTF8String);
    }
    // Each row turns its own words.
    NSString *rows = seen(viewOf(line(@"يا صديقي we go home"), 240, style).lyricWords);
    CHECK([rows isEqualToString:@"صديقي يا/we go home"] || [rows isEqualToString:@"we صديقي يا/go home"], "two rows stand as \"%s\"", rows.UTF8String);

    // Spelled out in Latin letters, each word stands under its own, its pieces from the left.
    SGKaraokeLine *arabic = line(@"مرحبا يا صديقي");
    arabic.pronunciation = line(@"mar +haba ya sadiqi");
    arabic.pronunciation.words[1].start = 1100;
    arabic.pronunciation.words[2].start = 1300;
    arabic.pronunciation.words[3].start = 1600;
    NSArray<UIView *> *all = [viewOf(arabic, 700, styleOf(34, YES, NO, NO)) valueForKey:@"_words"];
    NSString *said = seen([all subarrayWithRange:NSMakeRange(3, 4)]);
    CHECK([said isEqualToString:@"sadiqi ya mar+haba"], "the pronunciation stands as \"%s\"", said.UTF8String);
    CHECK(fabs(CGRectGetMaxX(all[4].frame) - CGRectGetMaxX(all[0].frame)) < 1, "the first word's is not under it");
    // Too wide for that, it is a text of its own, read from the left.
    arabic.pronunciation = line(@"marhabaaaaaaaaaa yaaaaaaaaaa sadiqiiiiiiiii");
    all = [viewOf(arabic, 330, styleOf(34, YES, NO, NO)) valueForKey:@"_words"];
    said = seen([all subarrayWithRange:NSMakeRange(3, 3)]);
    CHECK([[said stringByReplacingOccurrencesOfString:@"/" withString:@" "] isEqualToString:@"marhabaaaaaaaaaa yaaaaaaaaaa sadiqiiiiiiiii"], "a wide pronunciation stands as \"%s\"", said.UTF8String);

    // Only a word written left to right is set a letter at a time, whatever its line.
    SGKaraokeLine *held = line(@"Oh صديقي yes");
    for (SGKaraokeWord *word in held.words) word.end = word.start + 1500;
    NSArray<UIView *> *words = viewOf(held, 700, style).lyricWords;
    CHECK([[words[0] valueForKey:@"_litLetters"] count] == 2 && ![words[1] valueForKey:@"_litLetters"], "a held Arabic word is cut into letters");
}

// A line shown in Latin letters keeps the times of its own words.
static void checkLatinTimes(void) {
    SGKaraokeLine *russian = line(@"снова поёт река");
    russian.words[2].start = 5000;
    russian.words[2].end = russian.end = 9000;
    SGKaraokeLine *latin = SGLyricsRomanisedLine(russian, NO);
    CHECK(latin.timing == SGKaraokeTimingWords && latin.words.count == 3 && latin.end == 9000, "\"%s\" is not timed by the word", SGKaraokeLineText(latin).UTF8String);
    for (NSUInteger i = 0; i < 3; i++) {
        CHECK(latin.words[i].start == russian.words[i].start && latin.words[i].end == russian.words[i].end, "%s goes %ld to %ld", latin.words[i].text.UTF8String,
              (long)latin.words[i].start, (long)latin.words[i].end);
    }
    // Written a syllable at a time and read by the word: in order, inside the line, the first and the last on time.
    SGKaraokeLine *japanese = line(@"ふ +る +い +ふ +ね +が +で +る");
    latin = SGLyricsRomanisedLine(japanese, YES);
    CHECK(latin.timing == SGKaraokeTimingWords && latin.words.count > 1, "\"%s\"", SGKaraokeLineText(latin).UTF8String);
    CHECK(latin.words.firstObject.start == japanese.start && latin.words.lastObject.end == japanese.end, "the Japanese line's ends moved");
    for (NSUInteger i = 1; i < latin.words.count; i++) CHECK(latin.words[i].start >= latin.words[i - 1].end && latin.words[i].end > latin.words[i].start, "%s is out of order", latin.words[i].text.UTF8String);
    SGKaraokeLine *whole = line(@"снова поёт река");
    whole.timing = SGKaraokeTimingLine;
    CHECK(SGLyricsRomanisedLine(whole, NO).timing == SGKaraokeTimingLine, "a line timed whole is timed by the word");
}

static void store(NSDictionary *look) {
    if (look) [NSUserDefaults.standardUserDefaults setObject:look forKey:SGRKeyLyricsLook];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:SGRKeyLyricsLook];
}

static void checkLook(void) {
    store(nil);
    SGRLyricsLook look = SGRLyricsLookNow();
    CHECK(look.size == 34 && look.spacing == 25 && [SGRLyricsLookSummary() isEqualToString:@"Apple Music"], "never set: %.0f/%.0f", look.size, look.spacing);
    // As an older Vitrine stored the Apple Music preset, and a restored backup of it has it.
    NSMutableDictionary *before = [@{@"size": @30, @"spacing": @24, @"blur": @1, @"glow": @1, @"wave": @1} mutableCopy];
    store(before);
    look = SGRLyricsLookNow();
    CHECK(look.size == 34 && look.spacing == 25 && [SGRLyricsLookSummary() isEqualToString:@"Apple Music"], "the old preset: %.0f/%.0f", look.size, look.spacing);
    // Anything else an older one stored stays.
    before[@"blur"] = @0.5;
    store(before);
    look = SGRLyricsLookNow();
    CHECK(look.size == 30 && look.spacing == 24 && look.blur == 0.5 && [SGRLyricsLookSummary() isEqualToString:@"Custom"], "a look of one's own: %.0f/%.0f", look.size, look.spacing);
    store(@{@"size": @25, @"spacing": @16, @"blur": @1, @"glow": @1, @"wave": @1});
    CHECK(SGRLyricsLookNow().size == 25 && [SGRLyricsLookSummary() isEqualToString:@"Compact"], "Compact");
    store(@{@"size": @30, @"spacing": @24, @"blur": @0, @"glow": @0, @"wave": @0});
    CHECK(SGRLyricsLookNow().size == 30 && [SGRLyricsLookSummary() isEqualToString:@"Calm"], "Calm");
    // 30 and 24 set by the sliders now are kept, and every preset reads back as itself.
    SGRSetLyricsLook((SGRLyricsLook){30, 24, 1, 1, 1}, nil);
    CHECK(SGRLyricsLookNow().size == 30 && [SGRLyricsLookSummary() isEqualToString:@"Custom"], "30 and 24 by hand: %.0f", SGRLyricsLookNow().size);
    for (NSUInteger i = 0; i < SGRLyricsLookPresetNames().count; i++) {
        SGRSetLyricsLook(SGRLyricsLookPreset(i), nil);
        CHECK(SGRLyricsLookPresetIndex(SGRLyricsLookNow()) == (NSInteger)i, "preset %lu", (unsigned long)i);
    }
    store(nil);
}

static void checkPlace(void) {
    CHECK(SGKaraokeAnchorIn(498) == 90 && SGKaraokeAnchorIn(900) == 90, "the sung line of a tall column");
    CHECK(SGKaraokeAnchorIn(230) < 65 && SGKaraokeAnchorIn(230) > 64, "the sung line of a short one");
}

int main(void) {
    @autoreleasepool {
        checkNamed();
        checkRandom();
        checkAsides();
        checkTwoWays();
        checkLatinTimes();
        checkLook();
        checkPlace();
        printf("lyrics-rows: all checks passed\n");
    }
    return 0;
}
