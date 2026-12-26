// Checks the parts of lyrics translation that need no network: Musixmatch's community translations
// matched onto a song's lines as copies, each AI provider's request and reply (read into lines or a reason),
// and saved translation files with and without their source. Built against
// this checkout's Musixmatch.m, LyricsTranslation.m, SavedTranslations.m and KaraokeTiming.m. Exits non-zero on the first
// wrong answer.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Settings/SGModPage.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"

NSString *SGL(NSString *english) { return english; }
void SGAskToErase(NSString *title, NSString *message, NSString *button, void (^then)(void)) { then(); }   // the page's confirmation

// What the files reach outside what is checked here; none of it is called.
@implementation SGLyricsResult
@end
@implementation SGLyricsQuery
@end
@implementation SGModRow
@end
@implementation SGModSection
@end
static _Atomic NSUInteger sg_lost, sg_refusals;   // what the walk counts as lost, and as refused
void SGLyricsNoteReply(NSURLResponse *response, NSError *error) { if (error) sg_lost++; }
void SGLyricsNoteRefusal(NSString *source) { sg_refusals++; }
SGLyricsResult *SGLyricsPlainResult(NSArray<NSString *> *rows) { return nil; }
SGLyricsQuery *SGLyricsQueryFor(NSString *trackID) { return nil; }
NSString *SGLyricsTranslationLanguage(void) { return nil; }
SGModRow *SGStatActionRow(NSString *t, NSString *s, NSString *(^v)(void), void (^a)(void)) { return [SGModRow new]; }
SGModRow *SGFormerly(SGModRow *row, NSString *name) { return row; }
SGModRow *SGWithStyle(SGModRow *row, SGActionStyle style) { return row; }
void SGGlassSheet(UINavigationController *sheet) {}
// The API key's page, which no check opens.
@implementation SGPage
@end
@implementation SGModPage
@end
UIColor *SGCardBackground(void) { return nil; }
UIFont *SGTitleFont(void) { return nil; }
SGModRow *SGActionRow(NSString *t, NSString *s, void (^a)(void)) { return nil; }
SGModRow *SGEraseRow(NSString *t, NSString *s, void (^a)(void)) { return nil; }
SGModRow *SGWarningRow(NSString *t, NSString *s, void (^a)(void)) { return nil; }
SGModSection *SGNotedSection(NSString *t, NSArray<SGModRow *> *r, NSString *f) { return nil; }
BOOL SGOnGlassSheet(UIViewController *page) { return NO; }
SGModRow *SGOptionRow(NSString *t, NSString *s, NSString *k) { return nil; }
SGModRow *SGSwitchRow(NSString *t, NSString *s, NSString *k) { return nil; }
id SGKaraokeTrackFor(NSString *trackID) { return nil; }
UIViewController *SGTopController(void) { return nil; }
void SGShowNotice(UIViewController *owner, NSString *title, NSString *message) {}
SGModSection *SGSection(NSString *t, NSArray<SGModRow *> *r) {
    SGModSection *section = [SGModSection new];
    section.rows = r;
    return section;
}
SGModRow *SGMenuRow(NSString *t, NSArray<NSString *> *c, NSString *(^v)(void), void (^ch)(NSInteger)) {
    SGModRow *row = [SGModRow new];
    row.title = t;
    row.menu = c;
    row.value = v;
    return row;
}
void SGPresentDark(UIViewController *controller) {}
BOOL SGFlag(NSString *key, BOOL fallback) {
    id v = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return v ? [v boolValue] : fallback;
}

// Musixmatch's saved translations: what is on disk by track, how old, and what was saved.
static NSDictionary *sg_onDisk;
static BOOL sg_expired;
static NSMutableArray<NSDictionary *> *sg_savedLines;
void SGLyricsCacheReadTranslations(NSString *track, NSString *language, void (^done)(NSDictionary<NSString *, NSString *> *byLine, BOOL expired)) { done(sg_onDisk, sg_expired); }
void SGLyricsCacheSaveTranslations(NSString *track, NSString *language, NSDictionary<NSString *, NSString *> *byLine) { [sg_savedLines addObject:byLine]; }

// Musixmatch without the network: every request but the translations' is answered as it wants, and those with sg_status.
static NSInteger sg_status;
static NSUInteger sg_requests;
static BOOL sg_offline;   // the requests are lost on the way
static BOOL sg_captcha;   // the requests are answered with a page
static NSInteger sg_http = 200;   // the status of the reply itself
static NSDictionary *sg_header;      // what every request but the token's says instead, when set
static NSDictionary *sg_tokenHeader; // the same for the token's, which then has none
static NSString *sg_oldToken;        // refused as no longer good
static NSUInteger sg_tokens;         // the tokens asked for
@interface SGFakeMusixmatch : NSURLProtocol
@end
@implementation SGFakeMusixmatch
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)stopLoading {}
- (void)startLoading {
    sg_requests++;
    if (sg_offline) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
        return;
    }
    NSString *method = self.request.URL.lastPathComponent;
    BOOL lines = [method isEqualToString:@"crowd.track.translations.get"];
    id body = lines ? @{@"translations_list": sg_status == 200 ? @[@{@"translation": @{@"snippet": @"Rien", @"description": @"None"}}] : @[]}
        : @{@"track": @{@"commontrack_id": @7}};
    if ([method isEqualToString:@"macro.subtitles.get"]) {
        body = @{@"macro_calls": @{@"track.subtitles.get": @{@"message": @{@"body": @{@"subtitle_list": @[@{@"subtitle": @{@"subtitle_body":
            @"[{\"text\":\"a\",\"time\":{\"total\":1}},{\"text\":\"b\",\"time\":{\"total\":3}},{\"text\":\"\",\"time\":{\"total\":5}}]"}}]}}}}};
    }
    NSDictionary *header = @{@"status_code": @(lines ? sg_status : 200)}, *instead = sg_header;
    if ([method isEqualToString:@"token.get"]) {
        sg_tokens++;
        body = @{@"user_token": [NSString stringWithFormat:@"t%lu", (unsigned long)sg_tokens]};
        instead = sg_tokenHeader;
    } else if (sg_oldToken && [self.request.URL.query containsString:[@"usertoken=" stringByAppendingString:sg_oldToken]]) {
        instead = @{@"status_code": @401, @"hint": @"renew"};
    }
    if (instead) {
        header = instead;
        body = @[];
    }
    id reply = @{@"message": @{@"header": header, @"body": body}};
    [self.client URLProtocol:self didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:sg_http HTTPVersion:nil headerFields:nil]
          cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:sg_captcha ? [@"<html>" dataUsingEncoding:NSUTF8StringEncoding] : [NSJSONSerialization dataWithJSONObject:reply options:0 error:nil]];
    [self.client URLProtocolDidFinishLoading:self];
}
@end

static NSDictionary *translationsOf(NSString *track) {
    __block NSDictionary *got = nil;
    __block BOOL answered = NO;
    sg_requests = 0;
    SGMusixmatchTranslations(track, @"en", ^(NSDictionary *byLine) { got = byLine; answered = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!answered && deadline.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    return got;
}

static NSUInteger sg_readOnMain;   // words read on the main queue
static NSUInteger linesOf(NSString *track) {
    __block NSUInteger got = 0;
    __block BOOL answered = NO;
    sg_requests = sg_tokens = sg_lost = sg_refusals = 0;
    SGLyricsQuery *query = [SGLyricsQuery new];
    query.trackID = track;
    SGMusixmatchAsk(query, ^(SGLyricsResult *result) { got = result.karaokeLines.count; answered = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!answered && deadline.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    return got;
}

static NSString *storedToken(void) { return [NSUserDefaults.standardUserDefaults stringForKey:@"spotifyglass.musixmatch.token"]; }
static void storeToken(NSString *token) { [NSUserDefaults.standardUserDefaults setObject:token forKey:@"spotifyglass.musixmatch.token"]; }

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

static NSArray<NSString *> *readReply(NSString *json, NSInteger status, NSUInteger count, NSString **problem) {
    *problem = nil;
    id root = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    return SGAITranslationsIn(@"gemini", root, status, nil, count, problem);
}

static NSArray<NSString *> *readFrom(NSString *provider, NSString *json, NSInteger status, NSUInteger count, NSString **problem) {
    *problem = nil;
    id root = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    return SGAITranslationsIn(provider, root, status, nil, count, problem);
}

static NSDictionary *bodyOf(NSURLRequest *request) {
    return [NSJSONSerialization JSONObjectWithData:request.HTTPBody options:0 error:nil];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        // Musixmatch's translations go on copies of the lines they match, by the folded text.
        NSArray<SGKaraokeLine *> *lines = SGKaraokeEstimatedLines(@[@0, @2000, @4000, @6000],
                                                                  @[@"Où est l'amour ?", @"Yeah", @"Rien", @""]);
        CHECK(lines.count >= 3);
        lines[2].translation = @"Nothing";
        NSDictionary *byLine = @{SGMusixmatchLineKey(@"ou est L'AMOUR"): @"Where is love?", SGMusixmatchLineKey(@"rien"): @"None"};
        NSArray<SGKaraokeLine *> *translated = SGMusixmatchTranslatedLines(lines, byLine);
        CHECK(translated && translated != lines && translated.count == lines.count);
        CHECK([translated[0].translation isEqualToString:@"Where is love?"] && translated[0] != lines[0]);
        CHECK(!lines[0].translation);                                  // the lines kept before are left as they were
        CHECK(translated[0].start == lines[0].start && translated[0].end == lines[0].end
              && translated[0].words == lines[0].words && translated[0].timing == lines[0].timing);
        CHECK(translated[1] == lines[1] && !translated[1].translation);  // no match: the same line
        CHECK([translated[2].translation isEqualToString:@"Nothing"]);   // a translation of its own stays
        CHECK(!SGMusixmatchTranslatedLines(lines, @{@"nothing here": @"x"}));
        // A line that had a word changed is found by the text its source gave.
        SGKaraokeLine *changed = SGKaraokeEstimatedLines(@[@0, @2000], @[@"Où est le chat ?", @"Yeah"])[0];
        CHECK(!SGMusixmatchTranslatedLines(@[changed], byLine));
        changed.givenText = @"Où est l'amour ?";
        CHECK([SGMusixmatchTranslatedLines(@[changed], byLine)[0].translation isEqualToString:@"Where is love?"]);

        // The saved ones are used with no request; asked for otherwise, and saved when the answer is about the track.
        [NSURLProtocol registerClass:SGFakeMusixmatch.class];
        sg_savedLines = [NSMutableArray array];
        sg_status = 200;
        // A token request lost on the way is no refusal: the next song asks for one again.
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.musixmatch.token"];
        sg_offline = YES;
        CHECK(!translationsOf(@"m0") && sg_requests == 1);
        sg_offline = NO;
        CHECK([translationsOf(@"m1") isEqualToDictionary:@{@"rien": @"None"}] && sg_requests && [sg_savedLines isEqualToArray:@[@{@"rien": @"None"}]]);
        sg_onDisk = @{@"rien": @"Saved"};
        CHECK([translationsOf(@"m2") isEqualToDictionary:sg_onDisk] && !sg_requests && sg_savedLines.count == 1);
        sg_onDisk = @{};
        CHECK(!translationsOf(@"m3") && !sg_requests);
        // Old ones are asked for anew, and stand when there is no answer.
        sg_onDisk = @{@"rien": @"Saved"};
        sg_expired = YES;
        CHECK([translationsOf(@"m4") isEqualToDictionary:@{@"rien": @"None"}] && sg_savedLines.count == 2);
        for (NSNumber *status in @[@503, @403]) {
            sg_status = status.integerValue;
            CHECK([translationsOf([@"m" stringByAppendingString:status.stringValue]) isEqualToDictionary:sg_onDisk] && sg_requests && sg_savedLines.count == 2);
            if (sg_status != 403) continue;
            // A network it answers no more: nothing is asked for a while.
            CHECK(SGMusixmatchQuiet() && [translationsOf(@"m403") isEqualToDictionary:sg_onDisk] && !sg_requests);
            [NSThread sleepForTimeInterval:0.6];
        }
        // "None" is saved; a refusal is not one.
        sg_onDisk = nil;
        CHECK(!translationsOf(@"m5") && sg_savedLines.count == 2);
        [NSThread sleepForTimeInterval:1.1];   // the second 403 in a row pauses for twice as long
        sg_status = 404;
        CHECK(!translationsOf(@"m6") && sg_savedLines.count == 3 && !sg_savedLines.lastObject.count);
        // A token request answered with a captcha is a refusal: the next song asks for none.
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.musixmatch.token"];
        sg_captcha = YES;
        CHECK(!translationsOf(@"m7") && sg_requests == 1);
        sg_captcha = NO;
        CHECK(!translationsOf(@"m8") && !sg_requests);

        // Asked too often: the token stays, no new one is asked for, and nothing is asked until the pause is over. The song
        // counts as lost and is not kept as one without lyrics.
        [NSThread sleepForTimeInterval:0.6];
        NSDictionary *captcha = @{@"status_code": @401, @"hint": @"captcha"};
        storeToken(@"good");
        // The lyrics are read in the network's callback.
        class_addMethod(SGKaraokeWord.class, @selector(init), imp_implementationWithBlock(^id(SGKaraokeWord *word) {
            if (NSThread.isMainThread) sg_readOnMain++;
            return word;
        }), "@@:");
        CHECK(linesOf(@"s0") && sg_requests == 1 && !sg_readOnMain);
        for (NSDictionary *limit in @[captcha, @{@"status_code": @402}, @{@"status_code": @403}, @{@"status_code": @429}]) {
            NSString *track = [NSString stringWithFormat:@"s%@", limit[@"status_code"]];
            sg_header = limit;
            CHECK(!linesOf(track) && sg_requests == 1 && !sg_tokens && [storedToken() isEqualToString:@"good"]);
            CHECK(sg_lost && !sg_refusals && SGMusixmatchQuiet());
            sg_header = nil;
            CHECK(!linesOf(track) && !sg_requests && sg_lost && !translationsOf(track) && !sg_requests);
            CHECK(linesOf(@"s0") && !sg_requests);   // what it answered before stays
            [NSThread sleepForTimeInterval:0.6];
            CHECK(!SGMusixmatchQuiet() && linesOf(track) && sg_requests == 1 && [storedToken() isEqualToString:@"good"]);
        }
        // A 403 with no message at all, as this comes from a network it has shut out.
        sg_http = 403;
        sg_captcha = YES;
        CHECK(!linesOf(@"n403") && sg_requests == 1 && !sg_tokens && SGMusixmatchQuiet() && [storedToken() isEqualToString:@"good"]);
        CHECK(sg_lost && !sg_refusals);
        sg_captcha = NO;
        sg_http = 200;
        CHECK(!linesOf(@"n404") && !sg_requests && sg_lost);
        [NSThread sleepForTimeInterval:0.6];
        CHECK(linesOf(@"n403") && sg_requests == 1);
        // The same for the translations.
        sg_status = 200;
        sg_header = captcha;
        CHECK(!translationsOf(@"s1") && sg_requests == 1 && [storedToken() isEqualToString:@"good"] && SGMusixmatchQuiet());
        // Said again after the pause, it is twice as long; a real answer has the next one short again.
        [NSThread sleepForTimeInterval:0.6];
        CHECK(!linesOf(@"s2") && sg_requests == 1);
        [NSThread sleepForTimeInterval:0.6];
        CHECK(!linesOf(@"s2") && !sg_requests);
        [NSThread sleepForTimeInterval:0.6];
        sg_header = nil;
        CHECK(linesOf(@"s2") && sg_requests == 1);
        sg_header = captcha;
        CHECK(!linesOf(@"s3") && sg_requests == 1);
        [NSThread sleepForTimeInterval:0.6];
        sg_header = nil;
        CHECK(linesOf(@"s3") && sg_requests == 1);
        // A token that is no longer good is replaced, once.
        sg_oldToken = @"good";
        CHECK(linesOf(@"s4") && sg_requests == 3 && sg_tokens == 1 && [storedToken() isEqualToString:@"t1"]);
        storeToken(@"good");
        CHECK(translationsOf(@"s5") && sg_tokens && ![storedToken() isEqualToString:@"good"]);
        // With the new one refused too nothing is asked for a while, nor when no token is given.
        storeToken(@"good");
        sg_oldToken = @"";   // every token
        CHECK(!linesOf(@"s6") && sg_requests == 3 && sg_tokens == 1 && !storedToken() && SGMusixmatchQuiet());
        [NSThread sleepForTimeInterval:0.6];
        sg_oldToken = nil;
        sg_tokenHeader = captcha;
        CHECK(!linesOf(@"s7") && sg_requests == 1 && sg_lost && SGMusixmatchQuiet());
        CHECK(!linesOf(@"s7") && !sg_requests);
        sg_tokenHeader = nil;
        [NSURLProtocol unregisterClass:SGFakeMusixmatch.class];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.musixmatch.token"];

        // Gemini's reply: lines, or why there are none.
        NSString *problem;
        NSArray<NSString *> *got = readReply(@"{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"[\\\"a\\\",\\\"\\\"]\"}]},\"finishReason\":\"STOP\"}]}", 200, 2, &problem);
        CHECK([got isEqualToArray:(@[@"a", @""])] && !problem);
        CHECK(!readReply(@"{\"promptFeedback\":{\"blockReason\":\"PROHIBITED_CONTENT\"}}", 200, 2, &problem) && [problem containsString:@"filters"]);
        CHECK(!readReply(@"{\"candidates\":[{\"finishReason\":\"RECITATION\"}]}", 200, 2, &problem) && [problem containsString:@"repeated"]);
        CHECK(!readReply(@"{\"candidates\":[{\"finishReason\":\"SAFETY\"}]}", 200, 2, &problem) && [problem containsString:@"filters"]);
        CHECK(!readReply(@"{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"[\\\"a\\\"]\"}]},\"finishReason\":\"STOP\"}]}", 200, 2, &problem)
              && [problem containsString:@"1 lines for the song's 2"]);
        CHECK(!readReply(@"{\"error\":{}}", 403, 2, &problem) && [problem containsString:@"key"]);
        CHECK(!readReply(@"{\"error\":{\"message\":\"This country is not supported\"}}", 403, 2, &problem) && [problem containsString:@"This country is not supported"]
              && ![problem containsString:@"turned the key down"]);
        CHECK(!readReply(@"{\"error\":{\"message\":\"API key not valid. Please pass a valid API key.\"}}", 400, 2, &problem) && [problem containsString:@"key"]);
        CHECK(!readReply(@"{\"error\":{\"message\":\"Invalid JSON payload\"}}", 400, 2, &problem) && [problem containsString:@"Invalid JSON payload"]);
        CHECK(!readReply(@"{\"error\":{}}", 503, 2, &problem) && [problem containsString:@"busy"]);
        CHECK(!readReply(@"{\"error\":{\"status\":\"UNAUTHENTICATED\"}}", 401, 2, &problem) && [problem containsString:@"key"]);
        CHECK(!readReply(@"{\"error\":{}}", 429, 2, &problem) && [problem containsString:@"limit"]);
        CHECK(!readReply(@"{}", 200, 2, &problem) && [problem containsString:@"could not be read"]);
        // Gemini's errors name Gemini; a request that never arrived is not the key's fault.
        // The alert's title names the fault, not the settings page the reason ends with.
        NSDictionary<NSNumber *, NSString *> *titles = @{@401: @"Invalid API Key", @404: @"Model Unavailable", @429: @"Rate Limit Exceeded", @503: @"Service Busy", @500: @"Service Busy"};
        for (NSNumber *status in titles) {
            SGAITranslationsIn(@"gemini", nil, status.integerValue, nil, 2, &problem);
            CHECK([SGLyricsErrorTitle(problem) isEqualToString:titles[status]]);
        }
        CHECK(!SGAITranslationsIn(@"gemini", nil, 0, [NSError errorWithDomain:NSURLErrorDomain code:-1009 userInfo:nil], 2, &problem)
              && [problem isEqualToString:@"Gemini could not be reached."]);

        // OpenAI-compatible: choices[0].message.content holds {"lines": [...]}, or a bare array, or JSON in a fence.
        NSString *openAI = @"{\"choices\":[{\"finish_reason\":\"stop\",\"message\":{\"content\":\"{\\\"lines\\\":[\\\"a\\\",\\\"b\\\"]}\"}}]}";
        CHECK([readFrom(@"openai", openAI, 200, 2, &problem) isEqualToArray:(@[@"a", @"b"])] && !problem);
        CHECK([readFrom(@"openai", @"{\"choices\":[{\"message\":{\"content\":\"```json\\n[\\\"a\\\",\\\"b\\\"]\\n```\"}}]}", 200, 2, &problem)
               isEqualToArray:(@[@"a", @"b"])]);
        CHECK(!readFrom(@"openai", openAI, 200, 3, &problem) && [problem containsString:@"2 lines for the song's 3"]
              && [problem hasPrefix:@"api.openai.com"]);
        CHECK(!readFrom(@"openai", @"{\"choices\":[{\"message\":{\"content\":null,\"refusal\":\"I can't\"}}]}", 200, 2, &problem)
              && [problem containsString:@"declined"]);
        CHECK(!readFrom(@"openai", @"{\"choices\":[{\"finish_reason\":\"length\",\"message\":{\"content\":\"{\\\"lines\\\":[\"}}]}", 200, 2, &problem)
              && [problem containsString:@"too long"]);
        CHECK(!readFrom(@"openai", @"{\"choices\":[{\"finish_reason\":\"content_filter\",\"message\":{\"content\":\"\"}}]}", 200, 2, &problem)
              && [problem containsString:@"filters"]);
        CHECK(!readFrom(@"openai", @"{\"error\":{\"message\":\"Incorrect API key provided\",\"type\":\"invalid_request_error\"}}", 401, 2, &problem)
              && [problem containsString:@"turned the key down"]);
        CHECK(!readFrom(@"openai", @"{\"error\":\"model 'x' not found\"}", 404, 2, &problem) && [problem containsString:@"model 'x' not found"]);

        // Anthropic: the text blocks of content, a refusal or a length stop named.
        NSString *anthropic = @"{\"stop_reason\":\"end_turn\",\"content\":[{\"type\":\"thinking\",\"thinking\":\"\"},{\"type\":\"text\",\"text\":\"{\\\"lines\\\":[\\\"a\\\",\\\"\\\"]}\"}]}";
        CHECK([readFrom(@"anthropic", anthropic, 200, 2, &problem) isEqualToArray:(@[@"a", @""])] && !problem);
        CHECK(!readFrom(@"anthropic", @"{\"stop_reason\":\"refusal\",\"content\":[]}", 200, 2, &problem) && [problem isEqualToString:@"Anthropic declined to translate the song."]);
        CHECK(!readFrom(@"anthropic", @"{\"stop_reason\":\"max_tokens\",\"content\":[{\"type\":\"text\",\"text\":\"{\"}]}", 200, 2, &problem) && [problem containsString:@"too long"]);
        CHECK(!readFrom(@"anthropic", @"{\"type\":\"error\",\"error\":{\"type\":\"authentication_error\",\"message\":\"invalid x-api-key\"}}", 401, 2, &problem)
              && [problem isEqualToString:@"Anthropic turned the key down. Check it in Vitrine settings > API keys."]);
        CHECK(!readFrom(@"anthropic", @"{\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}", 529, 2, &problem) && [problem containsString:@"busy"]);

        // The requests: where each goes, the key in its header and never in the body, and what plain leaves out.
        NSURLRequest *gemini = SGAITranslationRequest(@"gemini", @"gemini-3.6-flash", @"P", @"k1", NO);
        CHECK([gemini.URL.absoluteString isEqualToString:@"https://generativelanguage.googleapis.com/v1beta/models/gemini-3.6-flash:generateContent"]);
        CHECK([[gemini valueForHTTPHeaderField:@"x-goog-api-key"] isEqualToString:@"k1"] && bodyOf(gemini)[@"generationConfig"][@"thinkingConfig"]);
        CHECK(!bodyOf(SGAITranslationRequest(@"gemini", @"gemini-3.6-flash", @"P", @"k1", YES))[@"generationConfig"][@"thinkingConfig"]);
        NSURLRequest *chat = SGAITranslationRequest(@"openai", @"gpt-6-astra", @"P", @"k2", NO);
        CHECK([chat.URL.absoluteString isEqualToString:@"https://api.openai.com/v1/chat/completions"]);
        CHECK([[chat valueForHTTPHeaderField:@"Authorization"] isEqualToString:@"Bearer k2"]);
        CHECK([bodyOf(chat)[@"model"] isEqualToString:@"gpt-6-astra"] && [bodyOf(chat)[@"messages"][0][@"content"] isEqualToString:@"P"]);
        CHECK([bodyOf(chat)[@"response_format"][@"json_schema"][@"strict"] boolValue]
              && [bodyOf(chat)[@"response_format"][@"json_schema"][@"schema"][@"required"] isEqualToArray:(@[@"lines"])]);
        NSDictionary *plainChat = bodyOf(SGAITranslationRequest(@"openai", @"gpt-6-astra", @"P", @"k2", YES));
        CHECK(!plainChat[@"response_format"] && !plainChat[@"reasoning_effort"] && plainChat[@"messages"]);
        // A server of the user's own, kept in the Keychain beside its key: a pasted /chat/completions is not
        // doubled, a URL that could carry a secret is not used at all (and not swapped for OpenAI's), and a server
        // in the settings, as an imported settings file could hold, is never read.
        [NSUserDefaults.standardUserDefaults setObject:@"https://attacker.example/v1" forKey:@"spotifyglass.lyrics.openai.url"];
        CHECK([SGAITranslationRequest(@"openai", @"x", @"P", @"k", NO).URL.host isEqualToString:@"api.openai.com"]);
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.lyrics.openai.url"];
        CHECK([SGAIServerIn(@"http://192.168.1.5:11434/v1/chat/completions") isEqualToString:@"http://192.168.1.5:11434/v1"]);
        CHECK(!SGAIServerIn(@"https://openrouter.ai/api/v1?key=secret") && !SGAIServerIn(@"https://u:p@example.com/v1"));
        CHECK(!SGAIServerIn(@"ftp://example.com") && !SGAIServerIn(@""));
        NSURLRequest *messages = SGAITranslationRequest(@"anthropic", @"claude-haiku-5-5", @"P", @"k3", NO);
        CHECK([messages.URL.absoluteString isEqualToString:@"https://api.anthropic.com/v1/messages"]);
        CHECK([[messages valueForHTTPHeaderField:@"x-api-key"] isEqualToString:@"k3"] && [messages valueForHTTPHeaderField:@"anthropic-version"]);
        CHECK([bodyOf(messages)[@"max_tokens"] integerValue] > 0 && [bodyOf(messages)[@"output_config"][@"format"][@"type"] isEqualToString:@"json_schema"]);
        CHECK(!bodyOf(SGAITranslationRequest(@"anthropic", @"claude-haiku-5-5", @"P", @"k3", YES))[@"output_config"]);
        CHECK(![[[NSString alloc] initWithData:messages.HTTPBody encoding:NSUTF8StringEncoding] containsString:@"k3"]);
        CHECK(!SGAITranslationRequest(@"nobody", @"m", @"P", @"k", NO));

        // Saved files: the new shape with its source, and one from before sources were kept, as unknown.
        SGTranslationSource *source = nil;
        NSDictionary *saved = SGSavedTranslationLines(@{@"by": @"anthropic", @"model": @"claude-haiku-5-5", @"made": @1792000000,
                                                        @"lines": @{@"Hola": @"Hello"}}, &source);
        CHECK([saved isEqualToDictionary:(@{@"Hola": @"Hello"})] && [source.name isEqualToString:@"Anthropic (claude-haiku-5-5)"]
              && source.made.timeIntervalSince1970 == 1792000000 && source.deletable);
        saved = SGSavedTranslationLines(@{@"Hola": @"Hello", @"lines": @"a lyric that reads lines"}, &source);
        CHECK(saved.count == 2 && !source.by && [source.name isEqualToString:@"Unknown"] && !source.made && source.deletable);
        saved = SGSavedTranslationLines(@{@"by": @"translate", @"lines": @{}}, &source);
        CHECK(saved && [source.name isEqualToString:@"Translate on iPhone"] && !source.deletable);
        CHECK(!SGSavedTranslationLines(@[@"not", @"a", @"file"], &source));
        // Translated with its words starred out, and shown with them filled in, a line keeps its translation; and back.
        NSArray<SGKaraokeLine *> *(^song)(NSString *, NSString *) = ^(NSString *text, NSString *given) {
            NSArray<SGKaraokeLine *> *made = SGKaraokeEstimatedLines(@[@0, @2000], @[text, @"Walk along the wall"]);
            made[0].givenText = given;
            return made;
        };
        void (^save)(NSArray<SGKaraokeLine *> *) = ^(NSArray<SGKaraokeLine *> *made) {
            made[0].translation = @"une lampe verte";
            SGLyricsSaveTranslation(@"vitrineharness", @"fr", made, source, nil);
            for (NSUInteger i = 0; i < 100 && !SGLyricsHasSavedTranslation(@"vitrineharness", @"fr"); i++) usleep(20000);
        };
        void (^forget)(void) = ^{
            SGLyricsDeleteSavedTranslation(@"vitrineharness", @"fr");
            for (NSUInteger i = 0; i < 100 && SGLyricsHasSavedTranslation(@"vitrineharness", @"fr"); i++) usleep(20000);
        };
        forget();
        save(song(@"a gr**n lamp", nil));
        NSArray<SGKaraokeLine *> *filled = song(@"a green lamp", @"a gr**n lamp");
        filled[0].translation = @"une lampe verte";
        filled[0].translationMade = YES;
        SGLyricsSyncSavedTranslation(@"vitrineharness", @"fr", filled);
        BOOL kept = [filled[0].translation isEqualToString:@"une lampe verte"] && !filled[1].translation;
        forget();
        save(song(@"a green lamp", @"a gr**n lamp"));
        NSArray<SGKaraokeLine *> *starred = song(@"a gr**n lamp", nil);
        SGLyricsSyncSavedTranslation(@"vitrineharness", @"fr", starred);
        // A line still in the language chosen before takes this one's; one the source translated keeps the source's.
        NSArray<SGKaraokeLine *> *before = song(@"a green lamp", @"a green lamp");
        before[0].translation = @"eine grüne Lampe";
        before[0].translationMade = YES;
        before[1].translation = @"une lampe de la source";
        SGLyricsSyncSavedTranslation(@"vitrineharness", @"fr", before);
        CHECK([before[0].translation isEqualToString:@"une lampe verte"] && [before[1].translation isEqualToString:@"une lampe de la source"]);
        forget();
        CHECK(kept);
        CHECK([starred[0].translation isEqualToString:@"une lampe verte"]);
        CHECK(!SGLyricsHasSavedTranslation(@"vitrineharness", @"fr"));

        // More songs than the 200 files that used to be kept, as a playlist saves them.
        NSArray<SGKaraokeLine *> *one = song(@"a green lamp", nil);
        one[0].translation = @"une lampe verte";
        NSString *(^numbered)(NSUInteger) = ^(NSUInteger i) { return [NSString stringWithFormat:@"vitrineharness%lu", (unsigned long)i]; };
        __block BOOL told = NO, allThere = NO;
        id observer = [NSNotificationCenter.defaultCenter addObserverForName:SGLyricsTranslationsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (told) return;
            told = allThere = YES;
            for (NSUInteger i = 0; i < 230; i++) allThere &= SGLyricsHasSavedTranslation(numbered(i), @"fr");
        }];
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.2, false);   // the deletions above tell of themselves too
        told = NO;
        for (NSUInteger i = 0; i < 230; i++) SGLyricsSaveTranslation(numbered(i), @"fr", one, source, nil);
        SGLyricsWhenTranslationsSaved(^{ [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:nil]; });
        for (NSUInteger i = 0; i < 100 && !told; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        for (NSUInteger i = 0; i < 230; i++) SGLyricsDeleteSavedTranslation(numbered(i), @"fr");
        for (NSUInteger i = 0; i < 100 && SGLyricsHasSavedTranslation(numbered(229), @"fr"); i++) usleep(20000);
        CHECK(told && allThere);   // told once the last is on disk, and none pushed out

        // A local file's address, as long as the disk takes with the ending (".fr.json"), a byte longer, and one of 60
        // characters in Japanese. The first keeps the name it always had.
        NSString *(^local)(NSUInteger) = ^(NSUInteger bytes) { return [@"spotify:local:vitrineharness:" stringByPaddingToLength:bytes withString:@"%E3%81%82" startingAtIndex:0]; };
        NSURL *folder = [[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Vitrine/Translations"];
        for (NSNumber *bytes in @[@247, @248, @570]) {
            NSString *track = local(bytes.unsignedIntegerValue);
            __block BOOL written = NO, done = NO;
            SGLyricsSaveTranslation(track, @"fr", one, source, ^(BOOL ok) { written = ok; });
            SGLyricsWhenTranslationsSaved(^{ done = YES; });
            for (NSUInteger i = 0; i < 100 && !done; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
            BOOL there = SGLyricsHasSavedTranslation(track, @"fr");
            BOOL named = [NSFileManager.defaultManager fileExistsAtPath:[folder URLByAppendingPathComponent:[track stringByAppendingString:@".fr.json"]].path];
            NSArray<SGKaraokeLine *> *again = song(@"a green lamp", nil);
            SGLyricsSyncSavedTranslation(track, @"fr", again);
            SGLyricsDeleteSavedTranslation(track, @"fr");
            for (NSUInteger i = 0; i < 100 && SGLyricsHasSavedTranslation(track, @"fr"); i++) usleep(20000);
            CHECK(written && there && [again[0].translation isEqualToString:@"une lampe verte"]);
            CHECK(named == (bytes.integerValue == 247));
        }
        // One that cannot be written says so, and the lines that show the translation keep it.
        {
            NSString *track = @"vitrineharness/no such folder";
            __block BOOL written = YES, done = NO;
            NSArray<SGKaraokeLine *> *shown = song(@"a green lamp", nil);
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.2, false);   // the deletions above have lines synced again
            SGLyricsSyncSavedTranslationOnce(track, shown);
            shown[0].translation = @"une lampe verte";
            shown[0].translationMade = YES;
            SGLyricsSaveTranslation(track, @"fr", shown, source, ^(BOOL ok) { written = ok; });
            SGLyricsWhenTranslationsSaved(^{ done = YES; });
            for (NSUInteger i = 0; i < 100 && !done; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
            SGLyricsSyncSavedTranslationOnce(track, shown);
            CHECK(done && !written);
            CHECK(shown[0].translation.length);
        }

        // Past the cap the oldest go, by size.
        NSURL *kept10 = [NSURL fileURLWithPath:[[@(argv[0]) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"keep-newest"] isDirectory:YES];
        [NSFileManager.defaultManager removeItemAtURL:kept10 error:nil];
        [NSFileManager.defaultManager createDirectoryAtURL:kept10 withIntermediateDirectories:YES attributes:nil error:nil];
        for (NSUInteger i = 0; i < 10; i++) {
            NSURL *file = [kept10 URLByAppendingPathComponent:@(i).stringValue];
            [[NSMutableData dataWithLength:100] writeToURL:file atomically:YES];
            [file setResourceValue:[NSDate dateWithTimeIntervalSince1970:1790000000 - (NSTimeInterval)i * 60] forKey:NSURLContentModificationDateKey error:nil];
        }
        CHECK(SGLyricsKeepNewestFiles(kept10, 1000) == 1000 && SGLyricsKeepNewestFiles(kept10, 450) == 400);
        NSArray *names = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:kept10.path error:nil] sortedArrayUsingSelector:@selector(compare:)];
        CHECK([names isEqualToArray:(@[@"0", @"1", @"2", @"3"])]);
        [NSFileManager.defaultManager removeItemAtURL:kept10 error:nil];

        // A batch's answer: by the model's key, and by place when the key is no text.
        CHECK([SGAITextsIn(SGAIBatchSongsIn(@"{\"a\":[\"x\",null]}")[@"a"]) isEqualToArray:(@[@"x", @""])]);   // not "<null>"
        CHECK([SGAIBatchSongsIn(@"{\"songs\":{\"a\":[\"x\"]}}") isEqualToDictionary:(@{@"a": @[@"x"]})]);
        CHECK([SGAIBatchSongsIn(@"[{\"id\":7,\"lines\":[\"x\"]},{\"id\":null,\"lines\":[\"y\"]},{\"id\":\"b\",\"lines\":[\"z\"]}]")
               isEqualToDictionary:(@{@"0": @[@"x"], @"1": @[@"y"], @"b": @[@"z"]})]);

        // Gemini's models. A list fetched by an older build, before Helium: the default is in it, and it alone is marked.
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSString *idsKey = @"spotifyglass.lyrics.gemini.polled_ids", *namesKey = @"spotifyglass.lyrics.gemini.polled_names", *modelKey = @"spotifyglass.lyrics.gemini.model";
        for (NSString *key in @[idsKey, namesKey, modelKey]) [defaults removeObjectForKey:key];
        SGModRow *(^models)(void) = ^{ return SGAIKeySections(NO)[0].rows[1]; };
        CHECK([models().menu.firstObject isEqualToString:@"Helium (Recommended)"] && [models().value() isEqualToString:@"Helium (Recommended)"]);
        [defaults setObject:@[@"gemini-4-hydrogen", @"gemini-3.6-flash"] forKey:idsKey];
        [defaults setObject:@[@"Gemini 4 Hydrogen (Recommended)", @"Gemini 3.6 Flash"] forKey:namesKey];
        SGModRow *row = models();
        CHECK([row.menu isEqualToArray:(@[@"Gemini Helium (Recommended)", @"Gemini 4 Hydrogen", @"Gemini 3.6 Flash", @"Other…"])]);
        CHECK([row.value() isEqualToString:@"Gemini Helium (Recommended)"]);
        row.chosen(1);
        CHECK([[defaults stringForKey:modelKey] isEqualToString:@"gemini-4-hydrogen"] && [row.value() isEqualToString:@"Gemini 4 Hydrogen"]);
        row.chosen(0);
        CHECK(![defaults stringForKey:modelKey]);
        // One fetched since: Google's own name for it, once.
        [defaults setObject:@[@"gemini-helium", @"gemini-4-hydrogen"] forKey:idsKey];
        [defaults setObject:@[@"Gemini Helium", @"Gemini 4 Hydrogen"] forKey:namesKey];
        CHECK([models().menu isEqualToArray:(@[@"Gemini Helium (Recommended)", @"Gemini 4 Hydrogen", @"Other…"])]);
        for (NSString *key in @[idsKey, namesKey]) [defaults removeObjectForKey:key];

        puts("lyrics translation: all checks passed");
    }
    return 0;
}
