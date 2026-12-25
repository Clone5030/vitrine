// The lines at the start and the end of a source's lyrics that nobody sings: "Title - Artist", who wrote and made the song, and a
// rights notice. KuGou and QQ Music send them as timed lines, KuGou's word by word.
#import "LyricsSources.h"

static NSRegularExpression *pattern(NSString *text) {
    return [NSRegularExpression regularExpressionWithPattern:text options:NSRegularExpressionCaseInsensitive error:nil];
}

static BOOL matches(NSRegularExpression *expression, NSString *text) {
    return [expression firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

// "作词：…", "编曲 Arranger：…", "Lyrics by: …": known roles alone before the colon, and a name after it. "Me: …" is sung.
static BOOL isRole(NSString *text) {
    static NSRegularExpression *role;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *han = @"作[词詞]|作曲|填[词詞]|[词詞]曲?|曲|[编編][曲写寫]|(?:音[乐樂]|歌曲|配唱|人[声聲])?(?:制|製)作(?:人|人[员員]|公司|[团團][队隊])?|[监監][制製]|[出发發]品(?:人|方|公司)?|[发發]行(?:人|方|公司)?|"
            "[录錄]音|混音|母[带帶]|后期|後期|和[声聲聲音]|伴唱|配唱|原唱|演唱|翻唱|歌手|吉他|木吉他|[电電]吉他|[贝貝]斯|[贝貝]司|低音|鼓|[键鍵][盘盤]|[钢鋼]琴|弦[乐樂]|[统統][筹籌]|企[划劃]|策[划劃]|推[广廣]|[营營][销銷]|封面|版[权權](?:公司)?|"
            "[总總][监監]|(?:制|製)作|작사|작곡|편곡|프로듀서|노래";
        // Says more about a role, and is none by itself.
        NSString *more = @"音[乐樂]|[总總]|工程|助理|杜比全景[声聲]|[师師]|室|棚|人|[处處]理|[协協]力";
        NSString *latin = @"(?:lyrics?|words|music|songs?|vocals?|backing|background|harmony|recording|recorded|mix(?:ing|ed)?|master(?:ing|ed)?|executive|co|additional|assistant|dolby|atmos|"
            "all|production|instruments?|guitars?|bass|drums?|keyboards?|piano|strings|programming|sound|music)\\b[\\s-]*";
        NSString *made = @"(?:lyric(?:s|ist)?|composer|composed|composition|written|writer|songwriters?|producer|produced|production|arranger|arranged|arrangement|"
            "engineer(?:ed|s)?|studio|publisher|published|assistan(?:t|ce)|label|op|sp|isrc|mix(?:ing|ed)?|master(?:ing|ed)?|record(?:ing|ed)|vocals?|guitars?|bass|drums?|keyboards?|piano|strings|music|words|vocal)";
        NSString *english = [NSString stringWithFormat:@"(?:%@)*%@(?:\\s+by)?(?:\\s*(?:/|&|,|and)\\s*(?:%@)*%@(?:\\s+by)?)*", latin, made, latin, made];
        role = pattern([NSString stringWithFormat:@"^\\s*(?:(?=[^:：]*?(?:%@))(?:(?:%@|%@)[\\s/、&,・]*)+(?:[(（]?%@[)）]?)?|%@)\\s*[:：]\\s*\\S", han, han, more, english, english]);
    });
    return matches(role, text);
}

// "和声：…", "演唱：…", "Vocals: …" can also say who sings the words after the colon.
static BOOL isVoice(NSString *text) {
    static NSRegularExpression *voice;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        voice = pattern(@"^\\s*(?:(?:和[声聲音]|伴唱|演唱|노래)\\s*)*(?:[(（]?(?:(?:backing|background|harmony|additional)\\s+)?vocals?[)）]?)?\\s*[:：]");
    });
    return matches(voice, text);
}

static BOOL isNotice(NSString *text) {
    static NSRegularExpression *notice;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        notice = pattern(@"未[经經].{0,14}(?:[许許]可|授[权權]|同意).*(?:不得|禁止|[请請]勿)|享有.{0,8}(?:翻[译譯]|歌[词詞]).{0,6}(?:著作[权權]|版[权權])|(?:翻[译譯]|歌[词詞]|作品).{0,4}著作[权權]|"
            "版[权權]所有|^以下歌[词詞]翻[译譯]由.*提供");
    });
    return matches(notice, text);
}

// How much of the song's name the line is: 2 for its title and its artist about a dash, 1 for one of the two or the title alone.
static int nameIn(NSString *text, NSString *title, NSString *artist) {
    if (!title.length) return 0;
    if (SGLyricsTitleFit(text, title) >= SGLyricsFitName) return 1;
    NSRange dash = [text rangeOfString:@"\\s+[-–—]\\s+|\\s*[–—]\\s*" options:NSRegularExpressionSearch];
    if (dash.location == NSNotFound) return 0;
    int most = 0;
    // The title can have a dash of its own.
    while (dash.location != NSNotFound) {
        NSString *before = [text substringToIndex:dash.location], *after = [text substringFromIndex:NSMaxRange(dash)];
        if (SGLyricsRecordFit(@[before], @[after], title, artist) >= SGLyricsFitRead || SGLyricsRecordFit(@[after], @[before], title, artist) >= SGLyricsFitRead) return 2;
        if (SGLyricsTitleFit(before, title) >= SGLyricsFitName || SGLyricsTitleFit(after, title) >= SGLyricsFitName) most = 1;
        for (NSString *side in @[before, after]) if (artist.length && SGLyricsRecordFit(@[title], @[side], title, artist) >= SGLyricsFitName) most = 1;
        dash = [text rangeOfString:@"\\s+[-–—]\\s+|\\s*[–—]\\s*" options:NSRegularExpressionSearch range:NSMakeRange(NSMaxRange(dash), text.length - NSMaxRange(dash))];
    }
    return most;
}

static BOOL isBlank(NSString *text) {
    return ![text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ♪\u3000"]].length;
}

NSRange SGLyricsSungRange(NSArray<NSString *> *texts, NSString *title, NSString *artist) {
    NSUInteger from = 0, to = texts.count;
    // Up to the last line that is a credit, with nothing sung before it. Half a name counts only right before another credit.
    BOOL half = NO;
    for (NSUInteger i = 0; i < texts.count; i++) {
        if (isBlank(texts[i])) continue;
        BOOL role = isRole(texts[i]), credit = (role && (from || !isVoice(texts[i]))) || isNotice(texts[i]);
        int name = role || credit || from || half ? 0 : nameIn(texts[i], title, artist);
        if (credit || name == 2) from = i + 1;
        else if (role) continue;   // counts once a credit that cannot be sung follows
        else if (name == 1) half = YES;
        else break;
    }
    for (NSUInteger i = to; i > from; i--) {
        if (isBlank(texts[i - 1])) continue;
        if (!isRole(texts[i - 1])) break;
        if (to < texts.count || !isVoice(texts[i - 1])) to = i - 1;
    }
    return NSMakeRange(from, to - from);
}

SGLyricsResult *SGLyricsWithoutCredits(SGLyricsResult *result, NSString *title, NSString *artist, NSRange *kept) {
    NSArray<SGKaraokeLine *> *given = result.givenLines ?: result.karaokeLines;
    NSMutableArray<NSString *> *said = [NSMutableArray array];
    for (SGKaraokeLine *line in given) [said addObject:SGKaraokeLineText(line) ?: @""];
    NSRange range = SGLyricsSungRange(said, title, artist);
    if (kept) *kept = range;
    if (range.length == given.count) return result;
    if (!range.length) return nil;
    // Filled words are in as many lines as the source gave.
    BOOL filled = result.karaokeLines == result.fullLines;
    if (result.fullLines) result.fullLines = [result.fullLines subarrayWithRange:range];
    if (result.givenLines) result.givenLines = [result.givenLines subarrayWithRange:range];
    result.karaokeLines = filled ? result.fullLines : [result.karaokeLines subarrayWithRange:range];
    // Another source's text for Spotify's page stays as it is.
    if (!result.starts || (result.pageProvider && ![result.pageProvider isEqualToString:result.provider])) return result;
    NSArray<NSNumber *> *starts;
    NSArray<NSString *> *texts;
    SGLyricsPageLines(result.karaokeLines, &starts, &texts);
    result.starts = starts;
    result.texts = texts;
    if (result.givenTexts) {
        SGLyricsPageLines(result.givenLines ?: result.karaokeLines, &starts, &texts);
        result.givenTexts = texts;
        SGLyricsPageLines(result.fullLines ?: result.karaokeLines, &starts, &texts);
        result.fullTexts = texts;
    }
    return result;
}
