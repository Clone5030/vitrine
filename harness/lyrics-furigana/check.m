// Checks furigana: which kana go over which kanji (Furigana.m), and where they are drawn on a line (KaraokeLines.m), on
// the Mac. Every line here is made up. Exits non-zero on the first wrong answer.
#import <UIKit/UIKit.h>
#import "Shared/Lyrics/KaraokeLines.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

static NSArray<SGKaraokeLine *> *song(NSArray<NSString *> *texts) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    for (NSUInteger i = 0; i < texts.count; i++) [starts addObject:@(1000 + 3000 * i)];
    return SGKaraokeEstimatedLines(starts, texts);
}

// The line with each kanji run's reading after it: 食[た]べる.
static NSString *marked(SGKaraokeLine *line, NSArray<SGLyricsReading *> *readings) {
    NSMutableString *text = [SGKaraokeLineText(line) mutableCopy];
    for (SGLyricsReading *reading in readings.reverseObjectEnumerator)
        [text insertString:[NSString stringWithFormat:@"[%@]", reading.text] atIndex:NSMaxRange(reading.range)];
    return text;
}

// The first line's readings in a song that is Japanese by its other lines.
static NSString *readWith(NSString *text, NSString *pronunciation) {
    NSArray<SGKaraokeLine *> *lines = song(@[text, @"これはただのひらがなのぎょうです", @"もうひとつのひらがなのぎょうです"]);
    if (pronunciation) lines[0].pronunciation = song(@[pronunciation]).firstObject;
    return marked(lines[0], [SGLyricsFurigana(lines) objectForKey:lines[0]]);
}

static void expectRead(int at, NSString *text, NSString *pronunciation, NSString *want) {
    NSString *got = readWith(text, pronunciation);
    if ([got isEqualToString:want]) return;
    fprintf(stderr, "FAILED line %d: %s, not %s\n", at, got.UTF8String, want.UTF8String);
    exit(1);
}
#define READS(text, want) expectRead(__LINE__, text, nil, want)
#define SOUNDS(text, pronunciation, want) expectRead(__LINE__, text, pronunciation, want)

static void checkReadings(void) {
    // Okurigana, before and after, and kana in the middle of a word, stay bare.
    READS(@"りんごを食べる", @"りんごを食[た]べる");
    READS(@"大きな空", @"大[おお]きな空[そら]");
    READS(@"取り扱い説明書", @"取[と]り扱[あつか]い説明[せつめい]書[しょ]");
    READS(@"写真を撮った", @"写真[しゃしん]を撮[と]った");
    READS(@"思い出す道", @"思[おも]い出[だ]す道[みち]");
    READS(@"人々の声", @"人々[ひとびと]の声[こえ]");
    READS(@"空っぽのコップ", @"空[から]っぽのコップ");
    // Compounds, voicing kept.
    READS(@"東京都の鼻血", @"東京[とうきょう]都[と]の鼻血[はなぢ]");
    // Numerals: the counter is read, the digits are not, and a number read as one with its counter is left alone.
    READS(@"3人で20歳", @"3人[にん]で20歳[さい]");
    READS(@"1人で歩く", @"1人で歩[ある]く");
    READS(@"二人で", @"二人[ふたり]で");
    // Kana alone, and Latin text beside kanji.
    READS(@"ただのひらがな", @"ただのひらがな");
    READS(@"Hello again", @"Hello again");
    READS(@"Loveを君に blue 空", @"Loveを君[きみ]に blue 空[そら]");
    // What the tokenizer gets wrong in most songs.
    READS(@"私とお母さん", @"私[わたし]とお母[かあ]さん");
    READS(@"母と何を", @"母[はは]と何[なに]を");
    // A line of kanji alone is read by its song, and one of Chinese in the song is not read.
    READS(@"東京", @"東京[とうきょう]");
    READS(@"我们一起唱歌吧", @"我们一起唱歌吧");
}

static void checkPronunciations(void) {
    // The source's reading over the tokenizer's, however the particles are spelt.
    SOUNDS(@"明日は雨", @"ashita wa ame", @"明日[あした]は雨[あめ]");
    SOUNDS(@"宇宙を見た", @"sora o mita", @"宇宙[そら]を見[み]た");
    SOUNDS(@"今宵 Loveを君に", @"koyoi Love wo kimi ni", @"今宵[こよい] Loveを君[きみ]に");
    // Long vowels written short keep their kana.
    SOUNDS(@"東京の学校", @"tōkyō no gakkō", @"東京[とうきょう]の学校[がっこう]");
    SOUNDS(@"東京の学校", @"tokyo no gakko", @"東京[とうきょう]の学校[がっこう]");
    // Two guesses never stand side by side, even with a kana between them that can sound as nothing, and one that reads
    // longer than a kanji can has taken in something the line does not write.
    SOUNDS(@"触れる、無い言葉うるさい", @"fureru kokoro nai kotoba urusai", @"触[ふ]れる、無[こころな]い言葉[ことば]うるさい");
    SOUNDS(@"触れる、無い言葉うるさい", @"fureru kokoro kokoro nai kotoba urusai", @"触[ふ]れる、無[な]い言葉[ことば]うるさい");
    // One that is not this line's is not used.
    SOUNDS(@"りんごを食べる", @"something else entirely", @"りんごを食[た]べる");
}

// A line no one sings, thousands of characters long, on a background thread's small stack: read by the tokenizer alone.
static void checkEndless(void) {
    NSMutableString *text = [NSMutableString string], *said = [NSMutableString string];
    for (NSUInteger i = 0; i < 2000; i++) {
        [text appendString:@"空を"];
        [said appendString:@"sora o "];
    }
    __block NSString *endless, *brief;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        endless = readWith(text, said);
        brief = readWith(@"空を", said);
    });
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    CHECK([endless hasPrefix:@"空[そら]を空[そら]を"] && [brief isEqualToString:@"空[そら]を"]);
}

// Kanji written with the radicals that look like them read, and show, as the ordinary ones.
static void checkRadicals(void) {
    READS(@"\u2F06\u2F08で\u2F92つける\u2F47", @"二人[ふたり]で見[み]つける日[ひ]");
    READS(@"\u2F3Cと\u2F3F", @"心[こころ]と手[て]");
    SOUNDS(@"一\u2F94", @"hitokoto", @"一言[ひとこと]");
    SOUNDS(@"触れる\u2F3C無い言葉うるさい", @"fureru kokoro nai kotoba urusai", @"触[ふ]れる心無[こころな]い言葉[ことば]うるさい");
    READS(@"触れる\u2F3C無い言葉うるさい", @"触[ふ]れる心無[こころな]い言葉[ことば]うるさい");
    SOUNDS(@"\u2F92つける\u2F47", @"mitsukeru hi", @"見[み]つける日[ひ]");
    // A radical with no ordinary kanji of its own stays, and so does a twin that is one outside the BMP.
    CHECK([SGKaraokeLineText(song(@[@"\u2E97\uFA6C\uFA19"]).firstObject) isEqualToString:@"\u2E97\uFA6C\u795E"]);
    // Each is a syllable of its own to the sweep and the row breaks, as kanji are.
    CHECK(song(@[@"\u2F3Cと\u2F3F"]).firstObject.words.count == 3 && song(@[@"\u2E97と"]).firstObject.words.count == 2);
}

static void checkSongs(void) {
    // A Chinese song with a の in it, and one line of Japanese, gets none.
    CHECK(!SGLyricsFurigana(song(@[@"我想看美麗的風景和大海", @"你の眼睛像星星一樣明亮", @"我們一起走過這條長長的路", @"春天來了花都開了"])));
    CHECK(!SGLyricsFurigana(song(@[@"Just an English line", @"and another"])));
    CHECK(!SGLyricsFurigana(song(@[@"ただのひらがな"])));
    // A backing row is read too, by its own line.
    NSArray<SGKaraokeLine *> *lines = song(@[@"ひらがなのぎょう"]);
    lines[0].backing = song(@[@"青い空"]).firstObject;
    CHECK([marked(lines[0].backing, [SGLyricsFurigana(lines) objectForKey:lines[0].backing]) isEqualToString:@"青[あお]い空[そら]"]);
}

#pragma mark - on the line

static SGKaraokeStyle *styleFor(NSArray<SGKaraokeLine *> *lines, CGFloat size, BOOL furigana, BOOL pronunciation) {
    SGKaraokeStyle *style = [[SGKaraokeStyle alloc] initWithSize:size order:@[@0, @1, @2] pronunciation:pronunciation translation:NO romanised:NO];
    if (furigana) style.readings = SGLyricsFurigana(lines);
    return style;
}

static SGKaraokeLineView *viewOf(SGKaraokeLine *line, CGFloat width, SGKaraokeStyle *style) {
    return [[SGKaraokeLineView alloc] initWithLine:line width:width style:style under:nil blurred:NO sweepsEstimates:YES];
}

// The readings' labels of a line, in the line's space, by the words' lit copies.
static NSArray<UILabel *> *readingLabels(SGKaraokeLineView *view) {
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    for (UIView *word in view.lyricWords)
        for (UIView *part in ((UIView *)[word valueForKey:@"lit"]).subviews)
            if (part.frame.origin.y < 0) [labels addObject:(UILabel *)part];
    return labels;
}

static NSString *textOf(NSArray<UILabel *> *labels) {
    return [[labels valueForKeyPath:@"attributedText.string"] componentsJoinedByString:@""];
}

static void checkLayout(void) {
    NSArray<SGKaraokeLine *> *lines = song(@[@"ただのひらがなです", @"青い空と大きな海", @"静寂の心心臓の音がずっと遠くの街まで聞こえる夜のこと"]);
    for (NSNumber *size in @[@22, @30, @40]) {
        SGKaraokeStyle *with = styleFor(lines, size.doubleValue, YES, NO), *without = styleFor(lines, size.doubleValue, NO, NO);
        NSArray<NSNumber *> *tops = SGKaraokeLineTops(lines, 330, with, 0, NULL), *bare = SGKaraokeLineTops(lines, 330, without, 0, NULL);
        CHECK([tops[1] isEqual:bare[1]]);   // no kanji, no taller
        CHECK(tops[2].doubleValue - tops[1].doubleValue > bare[2].doubleValue - bare[1].doubleValue);
        for (NSUInteger i = 0; i < lines.count; i++) {
            SGKaraokeLineView *view = viewOf(lines[i], 330, with), *plain = viewOf(lines[i], 330, without);
            CHECK(view.bounds.size.height == tops[i + 1].doubleValue - tops[i].doubleValue);
            // The words keep their places along the rows; VoiceOver has the line alone.
            for (NSUInteger w = 0; w < view.lyricWords.count; w++) CHECK(view.lyricWords[w].center.x == plain.lyricWords[w].center.x);
            CHECK([view.accessibilityLabel isEqualToString:SGKaraokeLineText(lines[i])] && !view.accessibilityValue.length);
            // No reading leaves the line, runs into another, or onto the row above.
            CGRect last = CGRectNull;
            for (UILabel *label in readingLabels(view)) {
                CGRect frame = [view convertRect:label.bounds fromView:label];
                CHECK(CGRectGetMinX(frame) >= -0.5 && CGRectGetMaxX(frame) <= 332 && CGRectGetMinY(frame) >= 0);
                CHECK(CGRectIsNull(last) || CGRectGetMinY(last) != CGRectGetMinY(frame) || CGRectGetMinX(frame) >= CGRectGetMaxX(last) - 2);
                last = frame;
            }
            NSMutableString *all = [NSMutableString string];
            for (SGLyricsReading *reading in [with.readings objectForKey:lines[i]]) [all appendString:reading.text];
            CHECK([textOf(readingLabels(view)) isEqualToString:all]);   // wrapped or not, all of it is there
        }
    }

    // Timed a character at a time, a reading over two is handed out between them and lights with each.
    SGKaraokeLine *timed = [SGKaraokeLine new];
    NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
    for (NSString *text in @[@"東", @"京", @"の", @"空"]) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = text;
        word.start = 1000 + 1500 * (NSInteger)words.count;
        word.end = word.start + 1500;   // held, so it glows
        word.joined = words.count > 0;
        [words addObject:word];
    }
    timed.words = words;
    timed.start = 1000;
    timed.end = 7000;
    SGKaraokeStyle *style = styleFor(@[timed], 30, YES, NO);
    SGKaraokeLineView *view = viewOf(timed, 330, style);
    CHECK([textOf(readingLabels(view)) isEqualToString:@"とうきょうそら"]);
    CHECK([view.lyricWords[2] valueForKey:@"lit"] && ![((UIView *)[view.lyricWords[2] valueForKey:@"lit"]) subviews].count);
    // On two rows, each has its share.
    SGKaraokeLineView *narrow = viewOf(timed, 45, style);
    CHECK([textOf(readingLabels(narrow)) isEqualToString:@"とうきょうそら"] && narrow.lyricWords[1].center.y > narrow.lyricWords[0].center.y);

    // A reading shorter than its kanji, with a small kana kept to the one before it, on one row and on a row each.
    SGKaraokeLine *sparse = [SGKaraokeLine new];
    NSMutableArray<SGKaraokeWord *> *six = [NSMutableArray array];
    for (NSUInteger i = 0; i < 6; i++) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = @"山";
        word.start = 1000 + 300 * (NSInteger)i;
        word.end = word.start + 300;
        word.joined = i > 0;
        [six addObject:word];
    }
    sparse.words = six;
    sparse.start = 1000;
    sparse.end = 2800;
    SGLyricsReading *whole = [SGLyricsReading new];
    whole.range = NSMakeRange(0, 6);
    whole.text = @"きしゅ";
    SGKaraokeStyle *given = styleFor(@[sparse], 30, NO, NO);
    given.readings = [NSMapTable strongToStrongObjectsMapTable];
    [given.readings setObject:@[whole] forKey:sparse];
    for (NSNumber *width in @[@330, @130, @45]) CHECK([textOf(readingLabels(viewOf(sparse, width.doubleValue, given))) isEqualToString:@"きしゅ"]);

    // A reading wider than its kanji is dark until the word is reached, and all lit once the line is sung.
    NSArray<SGKaraokeLine *> *wide = song(@[@"海を志", @"ひらがな"]);
    view = viewOf(wide[0], 330, styleFor(wide, 30, YES, NO));
    view.active = YES;
    UIView *lit = [view.lyricWords.lastObject valueForKey:@"lit"];
    UIView *label = lit.subviews.lastObject;
    CHECK(label.frame.origin.x < 0 && CGRectGetMaxX(label.frame) > lit.bounds.size.width);
    [view showTime:wide[0].start];
    CHECK(CGRectGetMaxX(lit.layer.mask.frame) <= CGRectGetMinX(label.frame) + 0.5);
    [view showTime:wide[0].end];
    CALayer *mask = lit.layer.mask;   // none once the sweep has cleared the word
    CHECK(!lit.hidden && (!mask || CGRectGetMaxX(mask.frame) - 22 >= CGRectGetMaxX(label.frame) - 0.5));   // past the feathered edge

    // Beside a pronunciation, set as a pair, the rows make room for both.
    timed.pronunciation = song(@[@"tokyo no sora"]).firstObject;
    CGFloat paired = viewOf(timed, 330, styleFor(@[timed], 30, YES, YES)).bounds.size.height;
    CHECK(paired > viewOf(timed, 330, styleFor(@[timed], 30, NO, YES)).bounds.size.height);
}

static SGKaraokeLine *lineOf(NSArray<NSString *> *texts) {
    SGKaraokeLine *line = [SGKaraokeLine new];
    NSMutableArray<SGKaraokeWord *> *words = [NSMutableArray array];
    for (NSString *text in texts) {
        SGKaraokeWord *word = [SGKaraokeWord new];
        word.text = text;
        word.start = 1000 + 1000 * (NSInteger)words.count;
        word.end = word.start + 1000;
        [words addObject:word];
    }
    line.words = words;
    line.start = 1000;
    line.end = words.lastObject.end;
    return line;
}

// A word wider than the row is cut into rows between its letters, and a line without one is set of its own words.
static void checkWideWord(void) {
    NSString *family = @"\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466", *families = @"";
    for (int i = 0; i < 9; i++) families = [families stringByAppendingString:family];
    for (NSArray<NSString *> *texts in @[@[@"oh", @"lalalalalalalalalalalalalalalala", @"yeah"], @[@"青青青青青青青青青青青青青青青青", @"空"],
                                         @[@"لالالالالالالالالالالالالالالالالالالالالالالا", @"يا"], @[families]]) {
        SGKaraokeLine *line = lineOf(texts);
        SGKaraokeStyle *style = styleFor(@[line], 40, NO, NO);
        style.rhymes = [NSMapTable strongToStrongObjectsMapTable];
        [style.rhymes setObject:@1 forKey:line.words[MIN(1, texts.count - 1)]];
        SGLyricsReading *reading = [SGLyricsReading new];
        reading.range = NSMakeRange(0, texts[0].length);
        reading.text = @"あおあおあおあおあおあおあおあお";
        if ([texts[0] hasPrefix:@"青"]) {
            style.readings = [NSMapTable strongToStrongObjectsMapTable];
            [style.readings setObject:@[reading] forKey:line];
        }
        SGKaraokeLineView *view = viewOf(line, 200, style);
        CHECK(view.bounds.size.height == SGKaraokeLineTops(@[line], 200, style, 0, NULL)[1].doubleValue);
        CHECK([view.accessibilityLabel isEqualToString:SGKaraokeLineText(line)]);
        NSMutableString *all = [NSMutableString string];
        UIView *before = nil;
        NSInteger sung = 1000;
        for (UIView *word in view.lyricWords) {
            SGKaraokeWord *part = [word valueForKey:@"word"];
            CHECK(CGRectGetMinX(word.frame) >= 0 && CGRectGetMaxX(word.frame) <= 200 && CGRectGetMaxY(word.frame) <= view.bounds.size.height);
            // The times run on without a gap, and the next part is further along the line as it reads or on the next row.
            CHECK(part.start == sung && part.end > part.start);
            sung = part.end;
            BOOL onward = before && (view.right ? word.center.x < before.center.x : word.center.x > before.center.x);
            CHECK(!before || onward || word.center.y > before.center.y);
            if (all.length && !part.joined) [all appendString:@" "];
            [all appendString:part.text];
            before = word;
        }
        CHECK(sung == line.end && [all isEqualToString:SGKaraokeLineText(line)] && view.lyricWords.count > texts.count);
        if (style.readings) CHECK([textOf(readingLabels(view)) isEqualToString:reading.text]);
        // No family of four is cut apart, and each part of the word that rhymes has its color.
        for (UIView *word in view.lyricWords) {
            SGKaraokeWord *part = [word valueForKey:@"word"];
            CHECK(![part.text containsString:@"\u200D"] || !(part.text.length % family.length));
            BOOL ofRhyme = part.start >= line.words[MIN(1, texts.count - 1)].start && part.end <= line.words[MIN(1, texts.count - 1)].end;
            UIView *dim = word.subviews.firstObject;
            if ([dim isKindOfClass:UILabel.class]) CHECK(ofRhyme != [((UILabel *)dim).textColor isEqual:[UIColor.whiteColor colorWithAlphaComponent:0.35]]);
        }
        // On a row that holds it, the same words as before.
        view = viewOf(line, 4000, style);
        CHECK([[view.lyricWords valueForKey:@"word"] isEqualToArray:line.words]);
    }
    // The pronunciation under a cut word keeps to its rows, and is cut itself.
    SGKaraokeLine *line = lineOf(@[@"lalalalalalalalalalalalalalalala"]);
    line.pronunciation = lineOf(@[@"dododododododododododododododododododododododo"]);
    SGKaraokeLineView *view = viewOf(line, 200, styleFor(@[line], 40, NO, YES));
    for (UIView *word in view.subviews) CHECK(CGRectGetMinX(word.frame) >= 0 && CGRectGetMaxX(word.frame) <= 200 && CGRectGetMaxY(word.frame) <= view.bounds.size.height);
}

static void draw(NSString *folder) {
    NSArray<SGKaraokeLine *> *lines = song(@[@"青い空と大きな海 blue sky", @"静寂の心心臓の音がずっと遠くの街まで聞こえる夜のこと", @"ただのひらがなです", @"私は取り扱い説明書を志す", @"東京都の人々"]);
    lines[0].pronunciation = song(@[@"aoi sora to ookina umi blue sky"]).firstObject;
    CGFloat width = 330;
    UIView *page = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width + 48, 560)];
    page.backgroundColor = [UIColor colorWithRed:0.2 green:0.1 blue:0.3 alpha:1];
    SGKaraokeStyle *style = styleFor(lines, 30, YES, YES);
    CGFloat y = 24;
    for (SGKaraokeLine *line in lines) {
        SGKaraokeLineView *view = viewOf(line, width, style);
        CGSize size = view.bounds.size;
        view.center = CGPointMake(24 + view.layer.anchorPoint.x * size.width, y + size.height / 2);
        [page addSubview:view];
        view.active = YES;
        [view showTime:line.start + 1400];
        y += size.height + 20;
    }
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
    format.scale = 2;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:page.bounds.size format:format];
    NSData *png = [renderer PNGDataWithActions:^(UIGraphicsImageRendererContext *context) { [page.layer renderInContext:context.CGContext]; }];
    CHECK(png.length && [png writeToFile:[folder stringByAppendingPathComponent:@"furigana.png"] atomically:NO]);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        checkReadings();
        checkPronunciations();
        checkSongs();
        checkRadicals();
        checkEndless();
        checkLayout();
        checkWideWord();
        if (argc > 1) draw(@(argv[1]));
        printf("OK: readings, pronunciations, songs, layout\n");
    }
    return 0;
}
