// Checks what is new in the lyrics sources and their words without the phone or the network: lines in
// Thai and the scripts like it split at the dictionary's words (KaraokeTiming.m), KuGou's KRC unpacked
// and read (KuGou.m, through NetEase.m's parser), and the QQ Music and KuGou asks matching a track
// against made-up search replies. The requests are answered here, by host. Any file named on the
// command line is a real KuGou download or QQ lyrics reply, saved as JSON, and only its line count is
// printed. Exits non-zero on the first wrong answer.
#import <UIKit/UIKit.h>
#import <zlib.h>
#import "Shared/LyricsSources/LyricsSources.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

// What the mod logged, as the phone driver's build keeps it.
static NSMutableString *sg_logged;
void SGLogRemember(NSString *line) { [sg_logged appendFormat:@"%@\n", line]; }

// What the sources reach outside themselves for: the requests, answered by sg_answer.
@implementation SGLyricsResult
@end
@implementation SGLyricsQuery
@end
void SGLyricsPageLines(NSArray<SGKaraokeLine *> *lines, NSArray<NSNumber *> **starts, NSArray<NSString *> **texts) {
    NSMutableArray *at = [NSMutableArray array], *said = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) {
        [at addObject:@(line.start)];
        [said addObject:SGKaraokeLineText(line)];
    }
    *starts = at;
    *texts = said;
}
void SGLyricsNoteReply(NSURLResponse *response, NSError *error) {}
void SGLyricsNoteRefusal(NSString *source) {}
NSURL *SGLyricsURL(NSString *base, NSDictionary<NSString *, NSString *> *query) {
    NSURLComponents *url = [NSURLComponents componentsWithString:base];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    [query enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        [items addObject:[NSURLQueryItem queryItemWithName:name value:value]];
    }];
    url.queryItems = items;
    return url.URL;
}
// Musixmatch.m asks these of a local file, which no check here plays.
SGLyricsQuery *SGLyricsQueryFor(NSString *trackID) { return nil; }
BOOL SGLocalFileIs(NSString *uri) { return NO; }
NSDictionary<NSString *, id> *SGLocalFileInfo(NSString *uri) { return nil; }
static id (^sg_answer)(NSURL *url, id body);
void SGLyricsGetJSON(NSURL *url, NSDictionary *headers, void (^done)(id root)) { done(sg_answer(url, nil)); }
void SGLyricsPostJSON(NSURL *url, NSDictionary *headers, id body, void (^done)(id root)) { done(sg_answer(url, body)); }
void SGLyricsPostFormThen(NSURL *url, NSDictionary *fields, id (^parse)(NSData *body), void (^done)(id parsed)) { done(parse(sg_answer(url, fields))); }

// AMLL.m's request, answered by sg_reply with a status, after sg_delay as a slow server would.
static id (^sg_reply)(NSURL *url, NSInteger *status);
static NSTimeInterval sg_delay;
void SGLyricsGetJSONReply(NSURL *url, NSDictionary *headers, void (^done)(id root, NSHTTPURLResponse *response)) {
    NSInteger status = 200;
    id root = sg_reply(url, &status);
    NSHTTPURLResponse *reply = status ? [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:nil headerFields:nil] : nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sg_delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ done(root, reply); });
}
static NSString *sg_language;
NSString *SGLyricsTranslationLanguage(void) { return sg_language; }
// lyrics-translation has the saved ones.
void SGLyricsCacheReadTranslations(NSString *trackID, NSString *language, void (^done)(NSDictionary<NSString *, NSString *> *byLine, BOOL expired)) { done(nil, NO); }
void SGLyricsCacheSaveTranslations(NSString *trackID, NSString *language, NSDictionary<NSString *, NSString *> *byLine) {}

static SGLyricsResult *amllAnswer(NSString *trackID, NSInteger seconds) {
    SGLyricsQuery *query = [SGLyricsQuery new];
    query.trackID = trackID;
    query.seconds = seconds;
    __block SGLyricsResult *got = nil;
    __block BOOL answered = NO;
    SGAMLLAsk(query, ^(SGLyricsResult *result) { got = result; answered = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!answered && deadline.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    CHECK(answered);
    return got;
}

static void checkAMLL(void) {
    // Made up, in the shape AMLL's files have: a second voice, a backing line, a translation and a romanization.
    NSString *ttml = @"<tt xmlns=\"http://www.w3.org/ns/ttml\" xmlns:ttm=\"http://www.w3.org/ns/ttml#metadata\" xmlns:amll=\"http://www.example.com/ns/amll\">"
        "<head><metadata><ttm:agent type=\"person\" xml:id=\"v1\"/><amll:meta key=\"musicName\" value=\"Made Up\"/></metadata></head><body><div>"
        "<p begin=\"00:01.000\" end=\"00:03.000\" ttm:agent=\"v1\"><span begin=\"00:01.000\" end=\"00:02.000\">made</span> <span begin=\"00:02.000\" end=\"00:03.000\">up</span>"
        "<span ttm:role=\"x-translation\" xml:lang=\"zh-CN\">编的</span><span ttm:role=\"x-roman\">meido appu</span>"
        "<span ttm:role=\"x-bg\"><span begin=\"00:02.500\" end=\"00:03.000\">(oh)</span></span></p>"
        "<p begin=\"00:04.000\" end=\"00:06.000\" ttm:agent=\"v2\"><span begin=\"00:04.000\" end=\"00:06.000\">words</span></p></div></body></tt>";
    __block NSInteger requests = 0, answerStatus = 200;
    __block id answer = @{@"status": @200, @"data": @{@"lyrics": ttml, @"format": @"ttml"}};
    sg_reply = ^id(NSURL *url, NSInteger *status) {
        requests++;
        CHECK([url.absoluteString hasPrefix:@"https://api.amll.dev/v1/lyrics/get?spotifyId="]);
        *status = answerStatus;
        return answer;
    };

    SGLyricsResult *got = amllAnswer(@"aaaaaaaaaaaaaaaaaaaaa1", 200);
    CHECK(got.synced && got.wordTimed && got.karaokeLines.count == 2 && got.starts.count == 2);
    CHECK(got.karaokeLines[0].words.count == 2 && [got.karaokeLines[0].translation isEqualToString:@"编的"]);
    CHECK(got.karaokeLines[0].pronunciation && got.karaokeLines[0].backing);
    CHECK(got.karaokeLines[0].align != got.karaokeLines[1].align);
    // Too long for the track: refused, and not asked again. Without a known length it is taken.
    CHECK(!amllAnswer(@"aaaaaaaaaaaaaaaaaaaaa2", 1) && !amllAnswer(@"aaaaaaaaaaaaaaaaaaaaa2", 1) && requests == 2);
    CHECK(amllAnswer(@"aaaaaaaaaaaaaaaaaaaaa3", 0));
    // A local file is not asked for.
    requests = 0;
    CHECK(!amllAnswer(@"spotify:local:a:b:c:1", 200) && requests == 0);

    // A miss and a broken file are remembered until forgotten.
    answerStatus = 404;
    answer = @{@"status": @404};
    CHECK(!amllAnswer(@"bbbbbbbbbbbbbbbbbbbbb1", 200) && !amllAnswer(@"bbbbbbbbbbbbbbbbbbbbb1", 200) && requests == 1);
    SGAMLLForget(@"bbbbbbbbbbbbbbbbbbbbb1");
    CHECK(!amllAnswer(@"bbbbbbbbbbbbbbbbbbbbb1", 200) && requests == 2);
    requests = 0;
    answerStatus = 200;
    answer = @{@"status": @200, @"data": @{@"lyrics": @"<tt><body><p begin="}};
    CHECK(!amllAnswer(@"bbbbbbbbbbbbbbbbbbbbb2", 200) && !amllAnswer(@"bbbbbbbbbbbbbbbbbbbbb2", 200) && requests == 1);

    // A slow server is waited for; a request that never got an answer, or a busy server, is asked again.
    answer = nil;
    sg_delay = 0.3;
    for (NSNumber *status in @[@0, @429, @503]) {
        requests = 0;
        answerStatus = status.integerValue;
        CHECK(!amllAnswer(@"ccccccccccccccccccccc1", 200) && !amllAnswer(@"ccccccccccccccccccccc1", 200) && requests == 2);
    }
    answerStatus = 200;
    answer = @{@"data": @{@"lyrics": ttml}};
    CHECK(amllAnswer(@"ccccccccccccccccccccc1", 200));
    sg_delay = 0;
}

// A PetitLyrics timing sheet (lyricsType 2) holding `count` line starts in centiseconds, each XORed with `key`, the
// key's id written as `id`, swapped (flag set) or not.
static NSData *petitSheet(const uint16_t *cs, uint32_t count, uint16_t id, uint16_t key, BOOL swapped) {
    NSMutableData *sheet = [NSMutableData dataWithLength:0xCC + 2 * count];
    uint8_t *bytes = sheet.mutableBytes;
    memcpy(bytes, "MHDROBJT", 8);
    memcpy(bytes + 0x2C, "MLRCOBJT", 8);
    bytes[0x19] = swapped;
    bytes[0x1A] = id & 0xFF; bytes[0x1B] = id >> 8;
    memcpy(bytes + 0x38, &count, 4);
    for (uint32_t i = 0; i < count; i++) {
        uint16_t value = cs[i] ^ key;
        bytes[0xCC + 2 * i] = value & 0xFF; bytes[0xCC + 2 * i + 1] = value >> 8;
    }
    return sheet;
}

// A PetitLyrics reply holding these songs, each with these fields.
static NSData *petitReply(NSArray<NSDictionary<NSString *, NSString *> *> *songs) {
    NSMutableString *xml = [@"<?xml version='1.0' encoding='UTF-8' ?><response><status>00000000</status><songs>" mutableCopy];
    for (NSDictionary *song in songs) {
        [xml appendString:@"<song>"];
        [song enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) { [xml appendFormat:@"<%@>%@</%@>", name, value, name]; }];
        [xml appendString:@"</song>"];
    }
    [xml appendString:@"</songs></response>"];
    return [xml dataUsingEncoding:NSUTF8StringEncoding];
}

static SGLyricsResult *petitAnswer(SGLyricsQuery *query) {
    __block SGLyricsResult *got = nil;
    __block BOOL answered = NO;
    SGPetitLyricsAsk(query, ^(SGLyricsResult *result) { got = result; answered = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!answered && deadline.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    CHECK(answered);
    return got;
}

// LRCLIB reads a Lyricsfile off the main queue and answers back on it, so this runs the main queue
// until the answer comes. answeredAtOnce says whether it came before the ask returned.
static SGLyricsResult *lrclibAnswerOf(SGLyricsAsk ask, SGLyricsQuery *query, BOOL *answeredAtOnce) {
    __block SGLyricsResult *got = nil;
    __block BOOL answered = NO;
    ask(query, ^(SGLyricsResult *result) {
        CHECK(NSThread.isMainThread);
        got = result;
        answered = YES;
    });
    if (answeredAtOnce) *answeredAtOnce = answered;
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!answered && deadline.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    CHECK(answered);
    return got;
}

static SGLyricsResult *lrclibAnswer(SGLyricsQuery *query, BOOL *answeredAtOnce) {
    return lrclibAnswerOf(SGLrcLibAsk, query, answeredAtOnce);
}

static NSString *param(NSURL *url, NSString *name) {
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
        if ([item.name isEqualToString:name]) return item.value;
    }
    return nil;
}

static NSArray<SGKaraokeWord *> *piecesOf(NSString *text) {
    return SGKaraokeStaticLines(@[text]).firstObject.words;
}

// The words of an unspaced token come back flush, so the line reads as it was written.
static void checkSplit(NSString *text, BOOL split) {
    NSArray<SGKaraokeWord *> *words = piecesOf(text);
    printf("%lu pieces: %s\n", (unsigned long)words.count, [[words valueForKey:@"text"] componentsJoinedByString:@"|"].UTF8String);
    CHECK([SGKaraokeLineText(SGKaraokeStaticLines(@[text]).firstObject) isEqualToString:text]);
    CHECK(!split || words.count > 1);
}

// KRC as KuGou packs it: "krc1", then the zlib of the text XORed with the key, all in base64.
static NSString *packed(NSString *krc, NSString *magic) {
    NSData *text = [krc dataUsingEncoding:NSUTF8StringEncoding];
    uLongf length = compressBound(text.length);
    NSMutableData *zipped = [NSMutableData dataWithLength:length];
    compress(zipped.mutableBytes, &length, text.bytes, text.length);
    zipped.length = length;
    static const uint8_t key[16] = {64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105};
    uint8_t *bytes = zipped.mutableBytes;
    for (NSUInteger i = 0; i < zipped.length; i++) bytes[i] ^= key[i % 16];
    NSMutableData *all = [[magic dataUsingEncoding:NSASCIIStringEncoding] mutableCopy];
    [all appendData:zipped];
    return [all base64EncodedStringWithOptions:0];
}

static NSString *const kKRC = @"﻿[id:$00000000]\r\n[ar:Someone]\r\n"
    "[1000,2000]<0,500,0>Hel<500,300,0>lo <800,700,0>world\r\n"
    "[4000,1500]<0,400,0>你<400,400,0>好<800,0,0>啊\r\n"
    "[7000,100]<0,300,0>late\r\n";

// Every line's words read back as its text, the spaces aside, and start in order inside it.
static void checkWordLines(NSArray<SGKaraokeLine *> *lines) {
    for (SGKaraokeLine *line in lines) {
        CHECK(line.timing != SGKaraokeTimingWords || line.words.count);
        for (NSUInteger i = 0; i < line.words.count; i++) {
            CHECK(line.words[i].start >= line.start && line.words[i].end > line.words[i].start && line.words[i].end <= line.end);
            CHECK(!i || line.words[i].start >= line.words[i - 1].start);
        }
    }
}

static void checkLive(NSString *path) {
    NSDictionary *root = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] options:0 error:nil];
    if (root[@"lyricsfile"]) {
        // An LRCLIB record: one that times words reads as word timed lines with the text it had.
        NSArray<SGKaraokeLine *> *lines = SGLyricsfileLines(root[@"lyricsfile"]);
        NSUInteger words = 0, timed = 0;
        NSInteger startSum = 0;
        for (SGKaraokeLine *line in lines) {
            words += line.words.count;
            timed += line.timing == SGKaraokeTimingWords;
            startSum += line.start;
        }
        printf("%s: Lyricsfile, %lu lines (%lu word timed), %lu words, starts sum %ld\n", path.lastPathComponent.UTF8String,
               (unsigned long)lines.count, (unsigned long)timed, (unsigned long)words, (long)startSum);
        CHECK(!!lines == [root[@"hasWordSync"] boolValue]);
        checkWordLines(lines);
        return;
    }
    if (root[@"content"]) {
        NSArray<SGKaraokeLine *> *lines = SGKuGouLines(root[@"content"]);
        printf("%s: KRC, %lu word timed lines; first \"%s\" at %ld\n", path.lastPathComponent.UTF8String, (unsigned long)lines.count,
               SGKaraokeLineText(lines.firstObject).UTF8String, (long)lines.firstObject.start);
        CHECK(lines.count);
        return;
    }
    id lyric = root[@"music.musichallSong.PlayLyricInfo.GetPlayLyricInfo"][@"data"][@"lyric"];
    NSString *lrc = [[NSString alloc] initWithData:[[NSData alloc] initWithBase64EncodedString:lyric options:0] encoding:NSUTF8StringEncoding];
    SGLyricsResult *result = SGLyricsLRCResult(lrc);
    printf("%s: QQ LRC, %lu timed lines\n", path.lastPathComponent.UTF8String, (unsigned long)result.karaokeLines.count);
    CHECK(result.synced && result.karaokeLines.count);
}

// The sheet of a fixture, its parts named or not.
static NSArray<SGKaraokeLine *> *sheet(NSString *name) {
    NSArray<SGKaraokeLine *> *lines = SGTTMLLines([NSString stringWithContentsOfFile:[@FIXTURES stringByAppendingString:name] encoding:NSUTF8StringEncoding error:nil]);
    CHECK(lines.count);
    return lines;
}

static void checkChoruses(void) {
    // Two that follow each other with a breath between, or overlap, are one.
    NSDictionary<NSString *, NSArray<NSArray<NSNumber *> *> *> *expected = @{
        @"both.ttml": @[@[@42178, @77300], @[@109017, @127242], @[@142378, @177416]],
        @"duet.ttml": @[@[@34430, @53094], @[@80116, @98766], @[@118971, @139510]],
        @"romanised.ttml": @[@[@85291, @107133], @[@167479, @187695], @[@217838, @239706]],
        @"translated.ttml": @[@[@83544, @119437], @[@202457, @224510]],
    };
    for (NSString *name in expected) {
        NSArray<SGKaraokeLine *> *lines = sheet(name);
        NSArray<NSValue *> *choruses = SGLyricsChoruses(lines);
        CHECK(choruses.count == expected[name].count);
        // lrc.red's copies, which are what BiniLyrics sends, name the parts under their own prefix.
        NSString *xml = [NSString stringWithContentsOfFile:[@FIXTURES stringByAppendingString:name] encoding:NSUTF8StringEncoding error:nil];
        xml = [[xml stringByReplacingOccurrencesOfString:@"itunes:songPart" withString:@"lrc:songPart"]
            stringByReplacingOccurrencesOfString:@"<tt " withString:@"<tt xmlns:lrc=\"http://lrc.red/lyric-ttml-internal\" "];
        CHECK([SGLyricsChoruses(SGTTMLLines(xml)) isEqualToArray:choruses]);
        for (NSUInteger i = 0; i < choruses.count; i++) {
            NSRange range = choruses[i].rangeValue;
            CHECK(labs((long)range.location - expected[name][i][0].longValue) <= 1);
            CHECK(labs((long)NSMaxRange(range) - expected[name][i][1].longValue) <= 1);
        }
        // Kept with the lyrics and read back; a line's copy keeps it too.
        NSArray<NSDictionary *> *plist = SGKaraokeLinesPlist(lines);
        CHECK([SGLyricsChoruses(SGKaraokeLinesFromPlist(plist)) isEqualToArray:choruses]);
        CHECK([SGLyricsChoruses([[NSArray alloc] initWithArray:lines copyItems:YES]) isEqualToArray:choruses]);
        // Lyrics kept before the parts were read: no parts, and nothing else lost.
        NSMutableArray<NSDictionary *> *before = [NSMutableArray array];
        for (NSDictionary *line in plist) {
            NSMutableDictionary *old = [line mutableCopy];
            [old removeObjectForKey:@"c"];
            [before addObject:old];
        }
        NSArray<SGKaraokeLine *> *old = SGKaraokeLinesFromPlist(before);
        CHECK(old.count == lines.count && !SGLyricsChoruses(old));
        // The next one; none once the last is a second away.
        NSInteger first = (NSInteger)choruses[0].rangeValue.location, last = (NSInteger)choruses.lastObject.rangeValue.location;
        CHECK(SGLyricsNextChorus(choruses, 0) == first && SGLyricsNextChorus(choruses, first - 1001) == first);
        CHECK(SGLyricsNextChorus(choruses, first - 1000) == (NSInteger)choruses[1].rangeValue.location);
        CHECK(SGLyricsNextChorus(choruses, last) == NSNotFound);
    }
    CHECK(!SGLyricsChoruses(sheet(@"linetimed.ttml")));
    CHECK(!SGLyricsChoruses(nil) && !SGLyricsChoruses(SGKaraokeStaticLines(@[@"a"])) && SGLyricsNextChorus(nil, 0) == NSNotFound);
}

// One <p> from 1 to 5 s, its words made up.
static SGKaraokeLine *lineOf(NSString *inside) {
    return SGTTMLLines([NSString stringWithFormat:@"<tt><body><div><p begin=\"1.0\" end=\"5.0\">%@</p></div></body></tt>", inside]).firstObject;
}
#define SPAN(from, to, text) "<span begin=\"" from "\" end=\"" to "\">" text "</span>"

static void checkUntimed(void) {
    // Text beside the spans stays in the line, with its spaces as they are written.
    CHECK([SGKaraokeLineText(lineOf(@SPAN("1.0", "2.0", "Red") ", big " SPAN("2.0", "3.0", "boat") "!")) isEqualToString:@"Red, big boat!"]);
    // Words of their own, over the time the spans leave: one word would be cut anywhere to fit a row.
    SGKaraokeLine *spread = lineOf(@SPAN("1.0", "2.0", "red") " one two " SPAN("4.0", "4.5", "boat") " three");
    CHECK(spread.words.count == 5 && spread.words[1].start == 2000 && spread.words[1].end == 3000 && spread.words[2].end == 4000);
    CHECK(spread.words[4].start == 4500 && spread.words[4].end == 5000);
    // A space written inside a span parts it from what is beside it.
    CHECK([SGKaraokeLineText(lineOf(@SPAN("1.0", "2.0", "red ") "big" SPAN("2.0", "3.0", " boat"))) isEqualToString:@"red big boat"]);
    SGKaraokeLine *line = lineOf(@"(" SPAN("1.0", "2.0", "red") " &amp; " SPAN("2.0", "3.0", "blue") ")");
    CHECK([SGKaraokeLineText(line) isEqualToString:@"(red & blue)"] && line.words.count == 3);
    CHECK([SGKaraokeLineText(lineOf(@"the " SPAN("1.0", "2.0", "bo") SPAN("2.0", "3.0", "at"))) isEqualToString:@"the boat"]);
    // Laid out over lines, nothing is added.
    line = lineOf(@"\n  " SPAN("1.0", "2.0", "red") "\n  " SPAN("2.0", "3.0", "boat") "\n");
    CHECK(line.words.count == 2 && [SGKaraokeLineText(line) isEqualToString:@"red boat"]);
    // A span with neither time nor a known role is still left out, as ruby is.
    CHECK([SGKaraokeLineText(lineOf(@SPAN("1.0", "2.0", "red") "<span>x</span>")) isEqualToString:@"red"]);
    // The backing's, beside its spans and with none.
    line = lineOf(@SPAN("1.0", "2.0", "red") "<span ttm:role=\"x-bg\">(" SPAN("2.0", "3.0", "ooh") ")</span>");
    CHECK([SGKaraokeLineText(line) isEqualToString:@"red"] && [SGKaraokeLineText(line.backing) isEqualToString:@"(ooh)"]);
    line = lineOf(@SPAN("1.0", "2.0", "red") "<span ttm:role=\"x-bg\">(ooh)</span>");
    CHECK([SGKaraokeLineText(line) isEqualToString:@"red"] && [SGKaraokeLineText(line.backing) isEqualToString:@"(ooh)"]);
    line = lineOf(@SPAN("1.0", "2.0", "red") "<span ttm:role=\"x-bg\" begin=\"3.0\" end=\"4.0\">(ooh)</span>");
    CHECK(line.backing.start == 3000);
}

static void checkBackingOnly(void) {
    // Backing vocals alone are the line, once, with what is said of them.
    SGKaraokeLine *line = lineOf(@"<span ttm:role=\"x-bg\">" SPAN("2.0", "3.0", "(ooh)") "<span ttm:role=\"x-translation\" xml:lang=\"de\">uh</span></span>");
    CHECK([SGKaraokeLineText(line) isEqualToString:@"(ooh)"] && !line.backing && line.words[0].start == 2000 && [line.translation isEqualToString:@"uh"]);
    // Brackets around the backing are no line.
    line = lineOf(@"(<span ttm:role=\"x-bg\">" SPAN("2.0", "3.0", "ooh") "</span>)");
    CHECK([SGKaraokeLineText(line) isEqualToString:@"ooh"] && !line.backing);
    // A pronunciation of the backing alone stays under the backing, and is the line's where the line is its backing.
    NSString *(^said)(NSString *) = ^(NSString *before) {
        return [NSString stringWithFormat:@"<tt><head><transliterations><transliteration xml:lang=\"ja-Latn\"><text for=\"L1\"><span ttm:role=\"x-bg\">" SPAN("2.0", "3.0", "zenbu")
            "</span></text></transliteration></transliterations></head><body><p begin=\"1.0\" end=\"5.0\" itunes:key=\"L1\">%@<span ttm:role=\"x-bg\">" SPAN("2.0", "3.0", "全部") "</span></p></body></tt>", before];
    };
    line = SGTTMLLines(said(@SPAN("1.0", "2.0", "red"))).firstObject;
    CHECK(!line.pronunciation && [SGKaraokeLineText(line.backing.pronunciation) isEqualToString:@"zenbu"]);
    line = SGTTMLLines(said(@"")).firstObject;
    CHECK(!line.backing && [SGKaraokeLineText(line.pronunciation) isEqualToString:@"zenbu"]);
    // Under words without times, each is there once.
    line = lineOf(@"red boat <span ttm:role=\"x-bg\">" SPAN("2.0", "3.0", "(ooh)") "</span>");
    CHECK([SGKaraokeLineText(line) isEqualToString:@"red boat"] && [SGKaraokeLineText(line.backing) isEqualToString:@"(ooh)"]);
}

static NSString *translationIn(NSString *wanted, NSArray<NSString *> *languages) {
    NSMutableString *head = [NSMutableString string];
    for (NSString *language in languages) [head appendFormat:@"<translation xml:lang=\"%@\"><text for=\"L1\">%@</text></translation>", language, language];
    NSString *xml = [NSString stringWithFormat:@"<tt><head><translations>%@</translations></head><body><p begin=\"1.0\" end=\"2.0\" itunes:key=\"L1\">red boat</p></body></tt>", head];
    sg_language = wanted;
    NSString *translation = SGTTMLLines(xml).firstObject.translation;
    sg_language = nil;
    return translation;
}

static void checkScripts(void) {
    CHECK([translationIn(@"zh-Hant", @[@"zh-CN", @"zh-TW"]) isEqualToString:@"zh-TW"]);
    CHECK([translationIn(@"zh-Hans", @[@"zh-HK", @"zh-SG"]) isEqualToString:@"zh-SG"]);
    CHECK([translationIn(@"zh-Hant-TW", @[@"zh-Hans", @"zh-Hant"]) isEqualToString:@"zh-Hant"]);
    CHECK([translationIn(@"zh-Hant", @[@"zh-Hans"]) isEqualToString:@"zh-Hans"] && !translationIn(@"zh-Hant", @[@"en"]));
    CHECK([translationIn(@"en", @[@"de", @"en-US"]) isEqualToString:@"en-US"]);
}

// A local file's lyrics are asked for by its names, and the log, which Share diagnostics hands on, has none of them. A
// song of Spotify's is named there as before.
static void checkLoggedNames(void) {
    SGLyricsAsk asks[] = {SGLrcLibAsk, SGKuGouAsk, SGQQMusicAsk, SGNetEaseAsk, SGPetitLyricsAsk};
    for (int found = 0; found < 2; found++) for (int local = 0; local < 2; local++) {
        for (size_t i = 0; i < sizeof asks / sizeof *asks; i++) {
            SGLyricsQuery *query = [SGLyricsQuery new];
            query.trackID = local ? @"spotify:local:Secretband:Privatealbum:Hiddensong:200" : @"4uLU6hMCjMI75M1A2tKUQC";
            query.title = @"Hiddensong";
            query.artist = @"Secretband";
            query.album = @"Privatealbum";
            query.seconds = 200;
            sg_answer = ^id(NSURL *url, id body) {
                if (!found || ![url.host containsString:@"lrclib"]) return nil;
                return @{@"id": @1, @"trackName": @"Hiddensong", @"artistName": @"Secretband", @"duration": @200, @"syncedLyrics": @"[00:01.00] one\n[00:02.00] two"};
            };
            sg_logged = [NSMutableString string];
            __block BOOL answered = NO;
            asks[i](query, ^(SGLyricsResult *result) { answered = YES; });
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
            while (!answered && deadline.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
            CHECK(answered && sg_logged.length);
            BOOL named = [sg_logged containsString:@"Hiddensong"] || [sg_logged containsString:@"Secretband"] || [sg_logged containsString:@"Privatealbum"];
            CHECK(named == !local);
        }
    }
    sg_logged = nil;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        checkUntimed();
        checkBackingOnly();
        checkScripts();
        checkChoruses();
        // Thai, Lao, Khmer and Burmese, long lines with no space, and Thai among Latin and brackets.
        checkSplit(@"ฉันรักเธอมากกว่าสิ่งใดในโลกนี้และจะอยู่เคียงข้างเธอตลอดไป", YES);
        checkSplit(@"วันนี้อากาศดีมากเราไปเดินเล่นที่สวนสาธารณะด้วยกันไหมนะที่รัก", YES);
        checkSplit(@"Baby(ที่รัก)ฉันคิดถึงเธอทุกวันทุกคืนไม่เคยลืมเลย,ok?", YES);
        checkSplit(@"ฉันรักเธอ, เธอรักฉัน... (ด้วยหัวใจ)", YES);
        CHECK([piecesOf(@"(ด้วยหัวใจ)").firstObject.text isEqualToString:@"(ด้วย"]);   // what comes before the first word stays with it
        checkSplit(@"ຂ້ອຍຮັກເຈົ້າຫຼາຍທີ່ສຸດໃນໂລກນີ້ແລະຈະຢູ່ນຳເຈົ້າຕະຫຼອດໄປ", NO);
        checkSplit(@"ខ្ញុំស្រលាញ់អ្នកខ្លាំងណាស់ហើយនឹងនៅជាមួយអ្នកជារៀងរហូត", NO);
        checkSplit(@"ကျွန်တော်မင်းကိုအရမ်းချစ်တယ်ထာဝရမင်းနဲ့အတူရှိနေမယ်", NO);
        CHECK(piecesOf(@"๏๚").count == 1);   // Thai punctuation alone: no word, one piece
        CHECK(piecesOf(@"hello world").count == 2 && !piecesOf(@"hello world")[1].joined);
        CHECK(piecesOf(@"日本語の歌").count == 5 && piecesOf(@"日本語の歌")[4].joined);
        NSArray<SGKaraokeWord *> *thai = piecesOf(@"ฉันรักเธอมากกว่าสิ่งใดในโลกนี้");
        CHECK(!thai[0].joined && thai[1].joined);

        // The keys the two catalogs are matched by.
        CHECK([SGLyricsMatchKey(@"晴天（Live版）") isEqualToString:SGLyricsMatchKey(@"晴天 (Live版)")]);
        CHECK([SGLyricsMatchKey(@"Hello,　World!") isEqualToString:@"helloworld"]);
        CHECK([SGLyricsMatchKey(@"《稻香》") isEqualToString:@"稻香"]);
        CHECK([SGLyricsLeadArtist(@"周杰伦 feat. 费玉清") isEqualToString:@"周杰伦"]);
        CHECK(SGLyricsSameArtist(@"周杰伦、费玉清", @"周杰伦 Feat. Someone") && !SGLyricsSameArtist(@"林俊杰", @"周杰伦"));
        CHECK(!SGLyricsSameArtist(@"", @"周杰伦") && !SGLyricsSameArtist(nil, @"x"));
        // Issue #264: Spotify's "JJ Lin" is the catalog's 林俊杰, and its traditional title the simplified one.
        CHECK(SGLyricsSameArtist(@"林俊杰", @"JJ Lin") && SGLyricsOtherScript(@"林俊杰", @"JJ Lin"));
        CHECK(!SGLyricsSameArtist(@"Adele", @"JJ Lin") && !SGLyricsOtherScript(@"G.E.M.邓紫棋", @"G.E.M."));
        CHECK(!SGLyricsOtherScript(@"林俊杰", @"周杰伦") && !SGLyricsOtherScript(@"Beyoncé", @"Adele"));
        CHECK(!SGLyricsSameArtist(@"Other", @"周杰伦"));
        CHECK(!SGLyricsOtherScript(@"林俊杰", @"831") && !SGLyricsOtherScript(@"831", @"Adele") && !SGLyricsOtherScript(@"林俊杰", @"Beyoncé"));
        CHECK([SGLyricsMatchKey(@"修煉愛情") isEqualToString:SGLyricsMatchKey(@"修炼爱情")]);

        // KRC: pieces timed from their line's start, a spaced word's pieces run together, a syllable each
        // in Chinese, a piece of no length shown for 1 ms, a line ending at its last word when that is later.
        NSArray<SGKaraokeLine *> *lines = SGKuGouLines(packed(kKRC, @"krc1"));
        CHECK(lines.count == 3);
        CHECK([SGKaraokeLineText(lines[0]) isEqualToString:@"Hello world"] && lines[0].words.count == 2);
        CHECK(lines[0].words[0].start == 1000 && lines[0].words[0].end == 1800 && lines[0].words[1].start == 1800);
        CHECK(lines[0].start == 1000 && lines[0].end == 3000 && lines[0].timing == SGKaraokeTimingWords);
        CHECK(lines[1].words.count == 3 && [SGKaraokeLineText(lines[1]) isEqualToString:@"你好啊"]);
        CHECK(lines[1].words[1].joined && lines[1].words[2].start == 4800 && lines[1].words[2].end == 4801);
        CHECK(lines[2].end == 7300);
        // NetEase's yrc, timed from the track's start: "wan" runs on into "ted ", and a piece after one
        // with no space after it runs on into it even when it opens with a space of its own.
        lines = SGLyricsPieceLines(@"[1000,3000](1000,200,0)wan(1200,300,0)ted (1500,0,0)to(1600,100,0) go\n"
            "[5000,1000](5000,100,0)你(5100,100,0)好", NO);
        CHECK(lines.count == 2 && [SGKaraokeLineText(lines[0]) isEqualToString:@"wanted togo"]);
        CHECK(lines[0].words[0].start == 1000 && lines[0].words[0].end == 1500 && !lines[0].words[0].joined);
        CHECK(lines[0].words[1].start == 1500 && lines[0].words[1].end == 1700 && !lines[0].words[1].joined);
        CHECK(lines[0].start == 1000 && lines[0].end == 4000);
        CHECK(lines[1].words.count == 2 && lines[1].words[1].joined && lines[1].words[1].start == 5100 && lines[1].end == 6000);
        CHECK(!SGLyricsPieceLines(@"[1000,3000]", NO) && !SGLyricsPieceLines(@"", NO));
        // A piece run on into a word that is sung longer leaves the word's end where it was.
        lines = SGLyricsPieceLines(@"[1000,500](1000,800,0)ab(1200,100,0)cd ", NO);
        CHECK(lines.count == 1 && lines[0].words.count == 1 && lines[0].words[0].end == 1800 && lines[0].end == 1800);

        // Musixmatch's richsync: an entry's offset is from its line's start, and only an entry of spaces
        // ends a word, so "Mil" "ion" is one word and "ab" " cd" another. A word is sung until the next
        // word starts, the last until a space after it or the line's end; a syllable of an unspaced
        // script is a word of its own, joined to the one before.
        SGLyricsResult *rich = SGMusixmatchRichsyncResult(@[
            @{@"ts": @10, @"te": @14, @"x": @"Milion +, go", @"l": @[@{@"c": @"Mil", @"o": @0}, @{@"c": @"ion", @"o": @0.3}, @{@"c": @" ", @"o": @0.6},
                @{@"c": @"+", @"o": @0.8}, @{@"c": @",", @"o": @0.9}, @{@"c": @" ", @"o": @1.0}, @{@"c": @"go", @"o": @1.5}]},
            @{@"ts": @20, @"te": @22, @"l": @[@{@"c": @"a", @"o": @0}, @{@"c": @" ", @"o": @0.5}]},
            @{@"ts": @30, @"te": @31, @"l": @[@{@"c": @"日", @"o": @0}, @{@"c": @"本", @"o": @0}]},
            @{@"ts": @40, @"te": @42, @"l": @[@{@"c": @"ab", @"o": @0}, @{@"c": @" cd", @"o": @0.5}, @{@"c": @5, @"o": @0.7}]},
            @{@"ts": @50, @"te": @51, @"l": @[@{@"c": @" ", @"o": @0}]},
        ]);
        NSArray<SGKaraokeLine *> *rl = rich.karaokeLines;
        CHECK(rich.wordTimed && rl.count == 4);
        CHECK([SGKaraokeLineText(rl[0]) isEqualToString:@"Milion +, go"] && rl[0].start == 10000 && rl[0].end == 14000);
        CHECK(rl[0].words[0].start == 10000 && rl[0].words[0].end == 10800 && rl[0].words[1].start == 10800 && rl[0].words[1].end == 11500);
        CHECK(rl[0].words[2].start == 11500 && rl[0].words[2].end == 14000 && !rl[0].words[1].joined && !rl[0].words[2].joined);
        CHECK(rl[1].words.count == 1 && rl[1].words[0].end == 20500 && rl[1].end == 22000);
        CHECK(rl[2].words.count == 2 && rl[2].words[0].end == 30000 && rl[2].words[1].joined && rl[2].words[1].end == 31000);
        CHECK([SGKaraokeLineText(rl[3]) isEqualToString:@"abcd"] && rl[3].words[0].start == 40000 && rl[3].words[0].end == 42000);
        CHECK(([rich.texts isEqualToArray:@[@"Milion +, go", @"♪", @"a", @"♪", @"日本", @"♪", @"abcd", @""]]));
        CHECK(!SGMusixmatchRichsyncResult(@[]) && !SGMusixmatchRichsyncResult(@"x"));
        // An entry run on into a word after the line's end is sung to its own end, not cut off before it.
        rl = SGMusixmatchRichsyncResult(@[@{@"ts": @60, @"te": @61, @"l": @[@{@"c": @"ab", @"o": @0}, @{@"c": @"cd", @"o": @2}]}]).karaokeLines;
        CHECK(rl.count == 1 && rl[0].words.count == 1 && rl[0].words[0].end == 62000 && rl[0].end == 62000);
        CHECK(!SGKuGouLines(packed(kKRC, @"krc2")) && !SGKuGouLines(@"bm90IGtyYw==") && !SGKuGouLines(nil));
        CHECK(!SGKuGouLines(packed(@"[ar:only tags]", @"krc1")));

        // KuGou: the user uploads, another title, another singer, a length 21 s off and a candidate with
        // no key are passed over; the rest are tried closest in length first, three at most.
        NSArray *candidates = @[
            @{@"id": @"a", @"accesskey": @"k", @"product_from": @"ugc", @"song": @"晴天", @"singer": @"周杰伦", @"duration": @269000},
            @{@"id": @"b", @"accesskey": @"k", @"song": @"晴天 (Live)", @"singer": @"周杰伦", @"duration": @269000},
            @{@"id": @"c", @"accesskey": @"k", @"song": @"晴天", @"singer": @"Other", @"duration": @269000},
            @{@"id": @"d", @"accesskey": @"k", @"song": @"晴天", @"singer": @"周杰伦", @"duration": @290000},
            @{@"id": @"e", @"accesskey": @"k", @"song": @"晴天", @"singer": @"周杰伦", @"duration": @265000},
            @{@"id": @7, @"accesskey": @"k", @"song": @"晴天", @"singer": @"周杰伦", @"duration": @269500},
            @{@"id": @"g", @"accesskey": @"k", @"song": @"晴天", @"singer": @"周杰伦", @"duration": @262000},
            @{@"id": @"h", @"song": @"晴天", @"singer": @"周杰伦", @"duration": @270000},
            @{@"id": @"i", @"accesskey": @"k", @"song": @" 晴天！", @"singer": @"周杰伦、费玉清", @"duration": @"268000"},
        ];
        NSMutableArray<NSString *> *tried = [NSMutableArray array];
        __block NSString *keyword, *duration, *good = @"e";
        sg_answer = ^id(NSURL *url, id body) {
            if ([url.host isEqualToString:@"krcs.kugou.com"]) {
                keyword = param(url, @"keyword");
                duration = param(url, @"duration");
                return @{@"status": @200, @"candidates": candidates};
            }
            NSString *song = param(url, @"id");
            [tried addObject:song];
            if ([song isEqualToString:good]) return @{@"status": @200, @"content": packed(kKRC, @"krc1")};
            return [song isEqualToString:@"7"] ? @{@"status": @200, @"content": @"garbage"} : @{@"status": @404};
        };
        SGLyricsQuery *query = [SGLyricsQuery new];
        query.title = @"晴天";
        query.artist = @"周杰伦 feat. Someone";
        query.seconds = 269;
        __block SGLyricsResult *got = nil;
        SGKuGouAsk(query, ^(SGLyricsResult *result) { got = result; });
        CHECK([keyword isEqualToString:@"周杰伦 - 晴天"] && [duration isEqualToString:@"269000"]);
        CHECK([tried isEqualToArray:(@[@"7", @"i", @"e"])]);
        CHECK(got.synced && got.wordTimed && got.karaokeLines.count == 3 && got.texts.count == 3);
        [tried removeAllObjects];
        good = @"g";   // fourth in line: never asked
        got = [SGLyricsResult new];
        SGKuGouAsk(query, ^(SGLyricsResult *result) { got = result; });
        CHECK([tried isEqualToArray:(@[@"7", @"i", @"e"])] && !got);
        query.artist = @"";
        got = [SGLyricsResult new];
        [tried removeAllObjects];
        SGKuGouAsk(query, ^(SGLyricsResult *result) { got = result; });
        CHECK(!got && !tried.count);
        // A traditional title finds nothing, so the search is asked again with the simplified one.
        NSMutableArray<NSString *> *keywords = [NSMutableArray array];
        sg_answer = ^id(NSURL *url, id body) {
            if (![url.host isEqualToString:@"krcs.kugou.com"]) return @{@"status": @200, @"content": packed(kKRC, @"krc1")};
            [keywords addObject:param(url, @"keyword")];
            return @{@"status": @200, @"candidates": keywords.count == 1 ? @[] : @[
                @{@"id": @"s", @"accesskey": @"k", @"song": @"搁浅", @"singer": @"JayChou", @"duration": @240169}]};
        };
        query.title = @"擱淺";
        query.artist = @"Jay Chou";
        query.seconds = 238;
        SGKuGouAsk(query, ^(SGLyricsResult *result) { got = result; });
        CHECK([keywords isEqualToArray:(@[@"Jay Chou - 擱淺", @"Jay Chou - 搁浅"])] && got.karaokeLines.count == 3);
        query.title = @"晴天";
        query.seconds = 269;

        // QQ Music: the suggestions with the title and a singer are tried in order, one is taken when its details
        // give the track's length, and its LRC is read.
        NSString *lrc = @"[ti:x]\n[ar:y]\n[00:01.00]第一行\n[00:03.50]第二行\n";
        NSMutableArray *askedSongs = [NSMutableArray array], *terms = [NSMutableArray array];
        __block NSDictionary *asked = nil;
        __block NSArray *suggestions = @[
            @{@"name": @"晴天", @"singer": @"Someone Else", @"id": @"1"},
            @{@"name": @"晴天", @"singer": @"周杰伦", @"id": @"2"},
            @{@"name": @"雨天", @"singer": @"周杰伦", @"id": @"3"},
            @{@"name": @"晴天", @"singer": @"x/周杰伦", @"id": @"97773"},
        ];
        NSDictionary *lengths = @{@2: @300, @97773: @270, @5: @287};
        sg_answer = ^id(NSURL *url, NSDictionary *body) {
            if ([url.host isEqualToString:@"c.y.qq.com"]) {
                [terms addObject:param(url, @"key")];
                return @{@"data": @{@"song": @{@"itemlist": terms.count == 1 ? suggestions : @[@{@"name": @"修炼爱情", @"singer": @"林俊杰", @"id": @"5"}]}}};
            }
            asked = body[@"music.musichallSong.PlayLyricInfo.GetPlayLyricInfo"][@"param"];
            [askedSongs addObject:asked[@"songID"]];
            NSString *encoded = [[lrc dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
            return @{@"music.musichallSong.PlayLyricInfo.GetPlayLyricInfo": @{@"data": @{@"lyric": encoded}},
                     @"detail": @{@"data": @{@"track_info": @{@"interval": lengths[asked[@"songID"]] ?: @0, @"singer": @[@{@"name": @"林俊杰"}]}}}};
        };
        query.artist = @"周杰伦";
        got = nil;
        SGQQMusicAsk(query, ^(SGLyricsResult *result) { got = result; });
        CHECK([askedSongs isEqualToArray:(@[@2, @97773])] && [asked[@"qrc"] isEqual:@0] && [asked[@"crypt"] isEqual:@0]);
        CHECK(got.synced && !got.wordTimed && got.karaokeLines.count == 2 && got.karaokeLines[1].start == 3500);
        query.seconds = 200;   // no recording that long: both are asked and passed over
        got = [SGLyricsResult new];
        [terms removeAllObjects];
        SGQQMusicAsk(query, ^(SGLyricsResult *result) { got = result; });
        CHECK(!got);
        // Issue #264: Spotify's "修煉愛情" by "JJ Lin" is suggested by its title alone, and taken on its length.
        query.title = @"修煉愛情";
        query.artist = @"JJ Lin";
        query.seconds = 287;
        suggestions = @[];
        [terms removeAllObjects];
        [askedSongs removeAllObjects];
        got = nil;
        SGQQMusicAsk(query, ^(SGLyricsResult *result) { got = result; });
        CHECK([terms isEqualToArray:(@[@"修煉愛情 JJ Lin", @"修煉愛情"])] && [askedSongs isEqualToArray:(@[@5])] && got.karaokeLines.count == 2);
        query.seconds = 0;   // no length to hold against a cover: a name that cannot be compared is not enough
        [terms removeAllObjects];
        got = [SGLyricsResult new];
        SGQQMusicAsk(query, ^(SGLyricsResult *result) { got = result; });
        CHECK(!got);

        // Lyricsfile: the spec's own example, two words timed to the end of each.
        NSArray<SGKaraokeLine *> *lf = SGLyricsfileLines(@"version: '1.0'\n\nmetadata:\n  title: 'Example Song'\n  artist: 'Example Artist'\n"
            "  language: 'en'\n  instrumental: false\n\nlines:\n  - text: 'Hello world'\n    start_ms: 1200\n    end_ms: 2800\n    words:\n"
            "      - text: 'Hello '\n        start_ms: 1200\n        end_ms: 1900\n      - text: 'world'\n        start_ms: 1900\n        end_ms: 2800\n\n"
            "plain: |\n  Hello world\n");
        CHECK(lf.count == 1 && lf[0].words.count == 2 && [SGKaraokeLineText(lf[0]) isEqualToString:@"Hello world"]);
        CHECK(lf[0].start == 1200 && lf[0].end == 2800 && lf[0].timing == SGKaraokeTimingWords);
        CHECK(lf[0].words[0].end == 1900 && lf[0].words[1].start == 1900 && !lf[0].words[1].joined);

        // As LRCLIB writes it: keys in any order, words with no end of their own ending where the next
        // starts and the last one with its line; a segment with no space after it runs into the next
        // one, Japanese syllables stay apart and flush, and a line timed only as a whole is estimated.
        // The rows a sequence's items start on are at its key's indent, quoted the way YAML quotes.
        NSString *lrclib = @"version: \"1.0\"\nmetadata:\n  title: ကမ္ဘာ\n  artist: Someone # a comment\nlines:\n"
            "- text: \"Hold on \"\n  words:\n  - text: \"Hold \"\n    start_ms: 48712\n  - text: \"on \"\n    start_ms: 49109\n  start_ms: 48712\n  end_ms: 52187\n"
            "- text: wanted now\n  start_ms: 53000\n  words:\n    - text: wan\n      start_ms: 53000\n    - text: \"ted \"\n      start_ms: 53200\n      end_ms: 53500\n"
            "    - {text: now}\n";
        CHECK(!SGLyricsfileLines(lrclib));   // a flow mapping is refused, and the whole file with it
        lrclib = [lrclib stringByReplacingOccurrencesOfString:@"    - {text: now}\n" withString:@"    - text: now\n      start_ms: 54000\n"];
        lrclib = [lrclib stringByAppendingString:@"- text: '''Cause I''m-'\n  start_ms: 60000\n  end_ms: 62000\n- text: ''\n  start_ms: 62000\n"
            "- text: \"\\u65e5\\u672c語\"\n  start_ms: 63000\n  end_ms: 64000\n  words:\n  - text: 日本\n    start_ms: 63000\n  - text: 語\n    start_ms: 63500\n"
            "plain: |-\n  Hold on\n\n  wanted now\n"];
        lf = SGLyricsfileLines(lrclib);
        CHECK(lf.count == 4);
        checkWordLines(lf);
        CHECK([SGKaraokeLineText(lf[0]) isEqualToString:@"Hold on"] && lf[0].words[0].end == 49109 && lf[0].words[1].end == 52187);
        CHECK(lf[1].words.count == 2 && [lf[1].words[0].text isEqualToString:@"wanted"] && lf[1].words[0].end == 53500);
        CHECK([lf[1].words[1].text isEqualToString:@"now"] && !lf[1].words[1].joined && lf[1].end == 55000);   // no end anywhere: a second past its last word
        CHECK([SGKaraokeLineText(lf[2]) isEqualToString:@"'Cause I'm-"] && lf[2].timing == SGKaraokeTimingLine && lf[2].start == 60000);
        CHECK(lf[3].words.count == 2 && lf[3].words[1].joined && [SGKaraokeLineText(lf[3]) isEqualToString:@"日本語"]);

        // LRCLIB's Lyricsfile for a record timed by the line alone: nothing the LRC does not have.
        CHECK(!SGLyricsfileLines(@"version: '1.0'\nmetadata:\n  title: a\n  artist: b\nlines:\n- text: Biatch!\n  start_ms: 90\n  end_ms: 960\n"));
        // Refused whole: another version, a key twice, a tab for indent, a negative time, an end before its
        // start, a quote never closed, words not a list, an alias, a stray row, not YAML at all.
        NSString *wordFile = @"version: '1.0'\nlines:\n- text: a\n  start_ms: 10\n  words:\n  - text: a\n    start_ms: 10\n";
        CHECK(SGLyricsfileLines(wordFile).count == 1);
        for (NSArray<NSString *> *swap in @[@[@"'1.0'", @"'2.0'"], @[@"  start_ms: 10\n  words", @"  start_ms: 10\n  start_ms: 11\n  words"],
                                            @[@"  start_ms: 10\n  words", @"\tstart_ms: 10\n  words"], @[@"    start_ms: 10", @"    start_ms: -10"],
                                            @[@"    start_ms: 10", @"    start_ms: 10\n    end_ms: 5"], @[@"- text: a", @"- text: \"a"],
                                            @[@"  - text: a\n    start_ms: 10\n", @"  a\n"], @[@"- text: a", @"- text: *a"],
                                            @[@"lines:", @"  stray\nlines:"], @[@"    start_ms: 10", @"    start_ms: 9223372036854775807"],
                                            @[@"- text: a", @"- text: \"\\u1\U0001F600\""]]) {
            CHECK(!SGLyricsfileLines([wordFile stringByReplacingOccurrencesOfString:swap[0] withString:swap[1]]));
        }
        // An end written as YAML's null, on a line or a word, is no end: the line stops a second past its last word.
        for (NSString *null in @[@"null", @"~", @""]) {
            lf = SGLyricsfileLines([wordFile stringByReplacingOccurrencesOfString:@"    start_ms: 10\n"
                                        withString:[NSString stringWithFormat:@"    start_ms: 10\n    end_ms: %@\n  end_ms: %@\n", null, null]]);
            CHECK(lf.count == 1 && lf[0].words.count == 1 && lf[0].end == 1010);
        }
        // YAML's other escapes, a block whose header gives its indent, and lines listed out of time order.
        lf = SGLyricsfileLines([wordFile stringByAppendingString:@"- text: \"b\\Lc\\N\"\n  start_ms: 5\n  words:\n  - text: \"b\\Lc\"\n    start_ms: 5\nplain: |2\n     a\n    b\n"]);
        CHECK(lf.count == 2 && lf[0].start == 5 && [lf[0].words[0].text isEqualToString:@"b\u2028c"]);
        // A segment that runs into a word sung before it leaves the word's end where it was.
        lf = SGLyricsfileLines(@"version: '1.0'\nlines:\n- text: wanted\n  start_ms: 10\n  words:\n  - text: wan\n    start_ms: 50\n"
            "  - text: ted\n    start_ms: 20\n    end_ms: 30\n");
        CHECK(lf.count == 1 && lf[0].words.count == 1);
        checkWordLines(lf);
        // Nested far past the spec's four levels, or over 256 KB: refused, not followed. The same file
        // with its extra key nested ten deep still reads.
        NSString *(^nested)(NSUInteger) = ^NSString *(NSUInteger levels) {
            NSMutableString *doc = [NSMutableString stringWithString:wordFile];
            for (NSUInteger level = 0; level < levels; level++) {
                [doc appendFormat:@"%@k:\n", [@"" stringByPaddingToLength:level withString:@" " startingAtIndex:0]];
            }
            [doc appendFormat:@"%@x: 1\n", [@"" stringByPaddingToLength:levels withString:@" " startingAtIndex:0]];
            return doc;
        };
        CHECK(SGLyricsfileLines(nested(10)).count == 1);
        CHECK(!SGLyricsfileLines(nested(20)) && !SGLyricsfileLines(nested(1000)));
        CHECK(!SGLyricsfileLines([wordFile stringByAppendingFormat:@"plain: |\n  %@\n", [@"" stringByPaddingToLength:(1 << 18) withString:@"a" startingAtIndex:0]]));
        CHECK(!SGLyricsfileLines(@"[not, yaml") && !SGLyricsfileLines(@"") && !SGLyricsfileLines(nil) && !SGLyricsfileLines((NSString *)@3));

        // LRCLIB: a record with words timed answers with them; one whose Lyricsfile cannot be read, or
        // that says it has no word sync, answers with its LRC; the search picks the record with words over a closer one without.
        NSString *twoLines = @"[00:01.00]a\n[00:02.00]b\n";
        __block NSDictionary *record = @{@"id": @1, @"duration": @200, @"hasWordSync": @YES, @"syncedLyrics": twoLines, @"lyricsfile": wordFile};
        __block NSArray *found = nil;
        sg_answer = ^id(NSURL *url, id body) { return [url.path hasSuffix:@"/get"] ? record : found; };
        query.title = @"a";
        query.artist = @"b";
        query.seconds = 200;
        // A Lyricsfile is read off the main queue, so its answer comes later; one without words at once.
        BOOL atOnce = YES;
        got = lrclibAnswer(query, &atOnce);
        CHECK(got.wordTimed && got.synced && got.karaokeLines.count == 1 && got.texts.count && !atOnce);
        record = @{@"id": @1, @"duration": @200, @"hasWordSync": @YES, @"syncedLyrics": twoLines, @"lyricsfile": @"version: '9'"};
        got = lrclibAnswer(query, nil);
        CHECK(!got.wordTimed && got.synced && got.karaokeLines.count == 2);
        record = @{@"id": @1, @"duration": @200, @"hasWordSync": @NO, @"syncedLyrics": twoLines, @"lyricsfile": wordFile};
        got = lrclibAnswer(query, &atOnce);
        CHECK(!got.wordTimed && got.synced && got.karaokeLines.count == 2 && atOnce);
        // An instrumental is answered as one, its Lyricsfile not read.
        record = @{@"id": @1, @"duration": @200, @"instrumental": @YES, @"hasWordSync": @YES, @"lyricsfile": wordFile};
        got = lrclibAnswer(query, &atOnce);
        CHECK(got.instrumental && atOnce);
        record = nil;
        found = @[@{@"id": @2, @"trackName": @"a", @"artistName": @"b", @"duration": @200, @"syncedLyrics": twoLines},
                  @{@"id": @3, @"trackName": @"a", @"artistName": @"b", @"duration": @202, @"hasWordSync": @YES, @"syncedLyrics": twoLines, @"lyricsfile": wordFile}];
        got = lrclibAnswer(query, nil);
        CHECK(got.wordTimed && got.karaokeLines.count == 1);
        // Only a record that is the track can win, however it is timed: not another song of the artist's, nor
        // the song by someone whose name only begins with the artist's. A record that names the artist first of
        // several is theirs, and another version of the song ("a - Live") is still the song.
        NSDictionary *otherSong = @{@"id": @6, @"trackName": @"c", @"artistName": @"b", @"duration": @200, @"hasWordSync": @YES, @"syncedLyrics": twoLines, @"lyricsfile": wordFile};
        NSDictionary *otherArtist = @{@"id": @7, @"trackName": @"a", @"artistName": @"b key", @"duration": @200, @"hasWordSync": @YES, @"syncedLyrics": twoLines, @"lyricsfile": wordFile};
        found = @[otherSong, otherArtist, found[0]];
        got = lrclibAnswer(query, nil);
        CHECK(got.synced && !got.wordTimed && got.karaokeLines.count == 2);
        found = @[otherSong, otherArtist];
        CHECK(!lrclibAnswer(query, nil));
        found = @[@{@"id": @8, @"trackName": @"a - Live", @"artistName": @"b, x", @"duration": @200, @"hasWordSync": @YES, @"syncedLyrics": twoLines, @"lyricsfile": wordFile}];
        got = lrclibAnswer(query, nil);
        CHECK(got.wordTimed && got.karaokeLines.count == 1);
        // The artists joined by a word or by punctuation, in either order, as LRCLIB's records write them.
        for (NSString *joined in @[@"b and x", @"B And X", @"x; b", @"B/X/B/X", @"b x x", @"x • b", @"b vs. x"]) {
            found = @[@{@"id": @12, @"trackName": @"a", @"artistName": joined, @"duration": @200, @"syncedLyrics": twoLines}];
            got = lrclibAnswer(query, nil);
            CHECK(got.synced && got.karaokeLines.count == 2);
        }
        // A record's words count once its Lyricsfile reads: one whose file cannot be read is weighed on its LRC,
        // so the words of a record further off win, and with no file that reads the closer LRC does.
        NSDictionary *unreadable = @{@"id": @9, @"trackName": @"a", @"artistName": @"b", @"duration": @202, @"hasWordSync": @YES, @"syncedLyrics": twoLines, @"lyricsfile": @"version: '9'"};
        found = @[unreadable, @{@"id": @10, @"trackName": @"a", @"artistName": @"b", @"duration": @204, @"hasWordSync": @YES, @"syncedLyrics": twoLines, @"lyricsfile": wordFile}];
        got = lrclibAnswer(query, nil);
        CHECK(got.wordTimed && got.karaokeLines.count == 1);
        found = @[unreadable, @{@"id": @11, @"trackName": @"a", @"artistName": @"b", @"duration": @200, @"syncedLyrics": @"[00:01.00]a\n[00:02.00]b\n[00:03.00]c\n"}];
        got = lrclibAnswer(query, nil);
        CHECK(!got.wordTimed && got.synced && got.karaokeLines.count == 3);
        // With no length to go on, a record whose LRC is null against one whose LRC is empty: the plain text wins.
        query.seconds = 0;
        found = @[@{@"id": @4, @"trackName": @"a", @"artistName": @"b", @"syncedLyrics": NSNull.null, @"plainLyrics": @"x"},
                  @{@"id": @5, @"trackName": @"a", @"artistName": @"b", @"syncedLyrics": @"", @"plainLyrics": @"y\nz"}];
        got = lrclibAnswer(query, nil);
        CHECK(got && !got.synced);
        // Null instrumental and null duration: a word-synced record with null instrumental still reads its
        // Lyricsfile, a known duration within slack beats a null duration, and when both have null duration
        // the fuller sheet wins.
        query.seconds = 200;
        found = @[@{@"id": @13, @"trackName": @"a", @"artistName": @"b", @"duration": NSNull.null, @"instrumental": NSNull.null, @"syncedLyrics": twoLines},
                  @{@"id": @14, @"trackName": @"a", @"artistName": @"b", @"duration": @203, @"instrumental": NSNull.null, @"syncedLyrics": @"[00:01.00]a\n"}];
        got = lrclibAnswer(query, nil);
        CHECK(got.synced && got.karaokeLines.count == 1);
        found = @[@{@"id": @13, @"trackName": @"a", @"artistName": @"b", @"duration": NSNull.null, @"instrumental": NSNull.null, @"syncedLyrics": @"[00:01.00]a\n"},
                  @{@"id": @14, @"trackName": @"a", @"artistName": @"b", @"duration": NSNull.null, @"instrumental": NSNull.null, @"syncedLyrics": twoLines}];
        got = lrclibAnswer(query, nil);
        CHECK(got.synced && got.karaokeLines.count == 2);

        // Another copy of the song, for the words this one has dashed out: whatever its album, of the song and its length,
        // and with no word dashed out itself.
        NSDictionary *(^copy)(NSInteger, NSString *) = ^NSDictionary *(NSInteger length, NSString *plain) {
            return @{@"trackName": @"a", @"artistName": @"b", @"duration": @(length), @"plainLyrics": plain,
                     @"syncedLyrics": [@"[00:01.00]" stringByAppendingString:[plain stringByReplacingOccurrencesOfString:@"\n" withString:@"\n[00:02.00]"]]};
        };
        query.album = @"c";
        __block NSUInteger searches = 0;
        sg_answer = ^id(NSURL *url, id body) {
            CHECK([url.path hasSuffix:@"/search"] && !param(url, @"album_name") && [param(url, @"track_name") isEqualToString:@"a"]);
            searches++;
            return found;
        };
        found = @[copy(200, @"we –ed the lamp\nby the – door"), copy(260, @"we lit the lamp\nby the old door"), copy(202, @"we painted the lamp\nby the green door")];
        got = lrclibAnswerOf(SGLrcLibCopiesAsk, query, nil);
        CHECK(got.karaokeLines.count == 2 && [SGKaraokeLineText(got.karaokeLines[0]) isEqualToString:@"we painted the lamp"] && searches == 1);
        found = @[found[0], found[1]];
        CHECK(!lrclibAnswerOf(SGLrcLibCopiesAsk, query, nil));
        query.album = nil;

        // PetitLyrics' timing sheet. The first three values of a real sheet (id 0xCC80, swapped, so key 0xF200) read as
        // the starts LRCLIB has for the same lines, give or take half a second; an unswapped id is the key itself; a
        // start past 65535 centiseconds wraps; and a sheet of another shape, or cut short, is refused.
        const uint16_t real[] = {62070, 61566, 63130};
        NSMutableData *realSheet = [NSMutableData dataWithLength:0xCC + 6];
        uint8_t *rb = realSheet.mutableBytes;
        memcpy(rb, "MHDROBJT", 8); memcpy(rb + 0x2C, "MLRCOBJT", 8);
        rb[0x19] = 1; rb[0x1A] = 0x80; rb[0x1B] = 0xCC; rb[0x38] = 3;
        for (int i = 0; i < 3; i++) { rb[0xCC + 2 * i] = real[i] & 0xFF; rb[0xCC + 2 * i + 1] = real[i] >> 8; }
        CHECK([SGPetitLyricsLineStarts(realSheet) isEqual:(@[@1180, @6380, @11780])]);
        const uint16_t wrapping[] = {100, 65000, 200};
        CHECK([SGPetitLyricsLineStarts(petitSheet(wrapping, 3, 0x1234, 0x1234, NO)) isEqual:(@[@1000, @650000, @(((NSUInteger)200 + 65536) * 10)])]);
        NSMutableData *other = [petitSheet(wrapping, 3, 0x1234, 0x1234, NO) mutableCopy];
        ((uint8_t *)other.mutableBytes)[0x2C] = 'X';
        CHECK(!SGPetitLyricsLineStarts(other));
        CHECK(!SGPetitLyricsLineStarts([petitSheet(wrapping, 3, 0x1234, 0x1234, NO) subdataWithRange:NSMakeRange(0, 0xCC + 4)]));
        CHECK(!SGPetitLyricsLineStarts([@"one\ntwo" dataUsingEncoding:NSUTF8StringEncoding]));

        // PetitLyrics' word timed XML: a Latin word comes a letter at a time and a space is a word of its own, a
        // Japanese line a character at a time, joined; an empty time keeps the one before it; anything but <wsy>
        // (the type 2 sheet, another root, a DOCTYPE) is refused.
        NSString *wsy = @"<?xml version='1.0' encoding='utf-8'?><wsy><linenum>2</linenum>"
            "<line><linestring>may be</linestring><wordnum>6</wordnum>"
            "<word><starttime>1000</starttime><endtime>1100</endtime><wordstring>m</wordstring></word>"
            "<word><starttime>1100</starttime><endtime>1200</endtime><wordstring>a</wordstring></word>"
            "<word><starttime>1200</starttime><endtime>1300</endtime><wordstring>y</wordstring></word>"
            "<word><starttime>1300</starttime><endtime>1400</endtime><wordstring> </wordstring></word>"
            "<word><starttime>1400</starttime><endtime>1500</endtime><wordstring>b</wordstring></word>"
            "<word><starttime></starttime><endtime>1700</endtime><wordstring>e</wordstring></word></line>"
            "<line><linestring>夢なら</linestring><wordnum>3</wordnum>"
            "<word><starttime>3000</starttime><endtime>3200</endtime><wordstring>夢</wordstring></word>"
            "<word><starttime>3200</starttime><endtime>3400</endtime><wordstring>な</wordstring></word>"
            "<word><starttime>3400</starttime><endtime>3600</endtime><wordstring>ら</wordstring></word></line></wsy>";
        NSArray<SGKaraokeLine *> *wordLines = SGPetitLyricsWordLines([wsy dataUsingEncoding:NSUTF8StringEncoding]);
        CHECK(wordLines.count == 2);
        CHECK(wordLines[0].words.count == 2 && [wordLines[0].words[0].text isEqualToString:@"may"] && [wordLines[0].words[1].text isEqualToString:@"be"]);
        CHECK(wordLines[0].start == 1000 && wordLines[0].words[1].start == 1400 && wordLines[0].end == 1700);
        CHECK(wordLines[1].words.count == 3 && wordLines[1].words[1].joined && wordLines[1].words[2].start == 3400);
        CHECK(!SGPetitLyricsWordLines([@"<response><line><word><wordstring>x</wordstring></word></line></response>" dataUsingEncoding:NSUTF8StringEncoding]));
        CHECK(!SGPetitLyricsWordLines([@"<!DOCTYPE wsy [<!ENTITY a 'x'>]><wsy><line><word><wordstring>&a;</wordstring></word></line></wsy>" dataUsingEncoding:NSUTF8StringEncoding]));
        CHECK(!SGPetitLyricsWordLines(realSheet));

        // The PetitLyrics ask: the one song its search finds is taken when its title, artist and length are the
        // track's, or its artist is in another script and the title and length agree; its lines are paired with the
        // sheet's starts, and kept untimed when the counts differ.
        __block NSArray *petitSongs = nil;
        __block NSString *petitFetched = nil;
        __block NSArray *petitTitleSongs = nil;
        __block BOOL petitSearchFails = NO;
        __block int petitSearches = 0;
        __block NSData *petitWords = nil;
        __block NSMutableArray *petitTypes = [NSMutableArray array];
        __block NSString *petitText = nil;
        __block NSData *petitTimes = nil;
        __block NSDictionary *petitAsked = nil;
        sg_answer = ^id(NSURL *url, id fields) {
            CHECK([url.host isEqualToString:@"p1.petitlyrics.com"]);
            if (fields[@"key_title"]) {
                petitAsked = fields;
                petitSearches++;
                if (petitSearchFails) return nil;
                return petitReply(fields[@"key_artist"] || !petitTitleSongs ? petitSongs : petitTitleSongs);
            }
            petitFetched = fields[@"key_lyricsId"];
            NSString *type = fields[@"lyricsType"];
            [petitTypes addObject:type];
            if (petitWords && [type isEqualToString:@"3"]) return petitReply(@[@{@"lyricsId": fields[@"key_lyricsId"], @"lyricsData": [petitWords base64EncodedStringWithOptions:0]}]);
            NSData *sheet = [type isEqualToString:@"1"] ? [petitText dataUsingEncoding:NSUTF8StringEncoding] : petitTimes;
            return petitReply(@[@{@"lyricsId": fields[@"key_lyricsId"], @"lyricsData": [sheet base64EncodedStringWithOptions:0]}]);
        };
        const uint16_t threeLines[] = {100, 600, 1100};
        petitTimes = petitSheet(threeLines, 3, 7, 7, NO);
        petitText = @"one\ntwo\nthree\n\n";
        SGLyricsQuery *petit = [SGLyricsQuery new];
        petit.title = @"Lemon";
        petit.artist = @"Kenshi Yonezu";
        petit.seconds = 255;
        petitSongs = @[@{@"lyricsId": @"42", @"title": @"Lemon", @"artist": @"Kenshi Yonezu", @"duration": @"255499", @"availableLyricsType": @"3"}];
        got = petitAnswer(petit);
        CHECK([petitAsked[@"key_artist"] isEqualToString:@"Kenshi Yonezu"]);
        CHECK([petitAsked[@"maxCount"] isEqualToString:@"20"] && [petitAsked[@"key_duration"] isEqualToString:@"255000"]);
        CHECK(got.synced && !got.wordTimed && got.karaokeLines.count == 3 && got.karaokeLines[1].start == 6000);
        petitSongs = @[@{@"lyricsId": @"42", @"title": @"Lemon", @"artist": @"米津玄師", @"duration": @"255499", @"availableLyricsType": @"3"}];
        CHECK(petitAnswer(petit).synced);
        petitSongs = @[@{@"lyricsId": @"42", @"title": @"Lemon", @"artist": @"米津玄師", @"duration": @"200000", @"availableLyricsType": @"3"}];
        CHECK(!petitAnswer(petit));
        petitSongs = @[@{@"lyricsId": @"42", @"title": @"Orange", @"artist": @"Kenshi Yonezu", @"duration": @"255499", @"availableLyricsType": @"3"}];
        CHECK(!petitAnswer(petit));
        petitSongs = @[@{@"lyricsId": @"42", @"title": @"Lemon", @"artist": @"Kenshi Yonezu", @"duration": @"255499", @"availableLyricsType": @"3"}];
        petitText = @"one\ntwo";
        got = petitAnswer(petit);
        CHECK(got && !got.synced && got.karaokeLines.count == 2);
        // When the search with the artist finds nothing that fits, the title alone is searched: a copy whose artist
        // is in another script is taken, one by another artist in the same script is not, and a search that failed
        // is not asked again.
        petitSongs = @[];
        petitTitleSongs = @[@{@"lyricsId": @"5", @"title": @"Lemon", @"artist": @"米津玄師", @"duration": @"255499", @"availableLyricsType": @"3"}];
        petitText = @"one\ntwo\nthree";
        petitSearches = 0;
        CHECK(petitAnswer(petit).synced && petitSearches == 2 && !petitAsked[@"key_artist"] && [petitFetched isEqualToString:@"5"]);
        petitTitleSongs = @[@{@"lyricsId": @"6", @"title": @"Lemon", @"artist": @"Someone Else", @"duration": @"255499", @"availableLyricsType": @"3"}];
        CHECK(!petitAnswer(petit));
        petitSearchFails = YES;
        petitSearches = 0;
        CHECK(!petitAnswer(petit) && petitSearches == 1);
        petitSearchFails = NO;
        petitTitleSongs = nil;

        // Word timing, when the server sends it, is taken as it is, without the text apart.
        petitSongs = @[@{@"lyricsId": @"8", @"title": @"Lemon", @"artist": @"Kenshi Yonezu", @"duration": @"255499", @"availableLyricsType": @"3"}];
        petitWords = [wsy dataUsingEncoding:NSUTF8StringEncoding];
        [petitTypes removeAllObjects];
        got = petitAnswer(petit);
        CHECK(got.wordTimed && got.karaokeLines.count == 2 && [petitTypes isEqual:@[@"3"]]);
        petitWords = nil;
        [petitTypes removeAllObjects];
        CHECK(petitAnswer(petit).synced && [petitTypes isEqual:(@[@"3", @"1"])]);

        // A reply with more songs than are read keeps the first ones rather than counting as a failed request.
        NSMutableArray *manySongs = [NSMutableArray arrayWithObject:@{@"lyricsId": @"7", @"title": @"Lemon", @"artist": @"Kenshi Yonezu", @"duration": @"255499", @"availableLyricsType": @"3"}];
        for (int i = 0; i < 25; i++) [manySongs addObject:@{@"lyricsId": @(100 + i).stringValue, @"title": @"Orange", @"artist": @"Someone", @"duration": @"1000"}];
        petitSongs = manySongs;
        petitSearches = 0;
        CHECK(petitAnswer(petit).synced && petitSearches == 1 && [petitFetched isEqualToString:@"7"]);

        // Of several copies, another song is passed over, the official copy wins, and else the nearest length.
        petitSongs = @[@{@"lyricsId": @"1", @"title": @"Orange", @"artist": @"Kenshi Yonezu", @"duration": @"255000", @"availableLyricsType": @"3"},
                       @{@"lyricsId": @"2", @"title": @"Lemon", @"artist": @"Kenshi Yonezu", @"duration": @"257000", @"availableLyricsType": @"3"},
                       @{@"lyricsId": @"3", @"title": @"Lemon", @"artist": @"Kenshi Yonezu", @"duration": @"255100", @"availableLyricsType": @"3"}];
        petitText = @"one\ntwo\nthree";
        CHECK(petitAnswer(petit).synced && [petitFetched isEqualToString:@"3"]);
        petitSongs = [petitSongs arrayByAddingObject:@{@"lyricsId": @"4", @"title": @"Lemon", @"artist": @"Kenshi Yonezu", @"duration": @"259000", @"isOfficial": @"1", @"availableLyricsType": @"3"}];
        CHECK(petitAnswer(petit).synced && [petitFetched isEqualToString:@"4"]);
        petitSongs = @[@{@"lyricsId": @"42", @"title": @"Lemon", @"artist": @"Kenshi Yonezu", @"duration": @"255499", @"availableLyricsType": @"1"}];
        got = petitAnswer(petit);
        CHECK(got && !got.synced);

        checkLoggedNames();
        checkAMLL();

        for (int i = 1; i < argc; i++) checkLive(@(argv[i]));
        printf("lyrics-sources: all checks passed\n");
    }
    return 0;
}
