#import "Core/SGLRU.h"
#import <CommonCrypto/CommonDigest.h>
#import <NaturalLanguage/NaturalLanguage.h>
#import "Core/SGCore.h"
#import "Core/SGKeychain.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Headers/SPTPlayer.h"
#import "LyricsTranslation.h"
#import "SGTranslationCodes.h"

// The prompt's frame, which every style keeps: the placeholders, one translation a line, an empty line kept
// empty. Only the sentence between says how to translate. Macros, so each style is one literal.
#define kPromptHead @"Translate the lines of this song into {language}: exactly {count} translations, one per input line and in the same order. "
#define kPromptTail @" A line already in {language} stays as it is."
// The prompt editor's Style menu, Natural being the default.
static NSString *const kPromptStyles[] = {@"Natural", @"Literal", @"Singable", @"Casual"};
static NSString *const kPromptStyleTexts[] = {
    kPromptHead @"Translate the meaning naturally, keep each line short like a lyric, and keep an empty line empty." kPromptTail,
    kPromptHead @"Translate each line as closely to its own words and images as still reads correctly, rather than "
                @"smoothing it, and keep an empty line empty." kPromptTail,
    kPromptHead @"Translate so each line could be sung to the same melody: keep its rhythm and about its number of "
                @"syllables, rhyme where the original rhymes if the meaning allows, and keep an empty line empty." kPromptTail,
    kPromptHead @"Translate the meaning in everyday spoken words, the way a friend would say it, keep each line short "
                @"like a lyric, and keep an empty line empty." kPromptTail,
};
_Static_assert(sizeof(kPromptStyles) == sizeof(kPromptStyleTexts), "a name for each style");
// Natural, written once, so the Style menu's check and Reset cannot drift apart.
#define kDefaultPrompt kPromptStyleTexts[0]
static NSString *const kDefaultBatchPrompt =
    @"Translate the lyrics of these {count} songs into {language}. Translate the meaning naturally as sung, "
    @"keep each line short like a lyric, and keep empty lines empty. Lines already in {language} stay as they are. "
    @"Return a JSON object with the exact same track IDs as keys, mapping each to an array of translated lines in the exact same order.";
static NSString *const kOpenAIDefaultURL = @"https://api.openai.com/v1";
// The OpenAI-compatible server is kept beside its key, never in the settings: a settings file from someone
// else could otherwise point a key stored here at their own server.
static NSString *const kKeyAccount = @"api-key", *const kServerAccount = @"server";
// A macro, not a constant: the provider table below needs a literal.
#define kLinesFormat @"Answer with a JSON object whose \"lines\" array holds the {count} {things} as strings."


#pragma mark - the providers

// One entry per provider: adding one is a row here, its request and its reply's reader.
typedef struct {
    // Literals only, which live as long as the app.
    __unsafe_unretained NSString *tag, *name, *company, *service, *keyNote, *format;
    // Presets, nil-ended, the first being the default; none: the user names the model.
    __unsafe_unretained NSString *models[4], *modelNames[4];
    BOOL modelInURL;   // the id goes into the URL's path, so only the characters of an id are let through
    // Words of a 400 that send the plain request instead: the optional fields a model may not know.
    __unsafe_unretained NSString *plainWhen[4];
    NSMutableURLRequest *(*request)(NSString *model, NSString *prompt, NSString *key, BOOL plain);
    // The answer's text, or nil and in `stopped` why the model stopped short.
    NSString *(*answer)(NSDictionary *reply, NSString *speaker, NSString **stopped);
    // A machine translator instead (none of the fields above but the names and the key's): it takes the lines
    // themselves, at most `perRequest` a request, into the language its code names, with no model or prompt.
    NSUInteger perRequest;
    size_t (*targetCode)(const char *tag, char *out, size_t size);
    NSMutableURLRequest *(*machineRequest)(NSArray<NSString *> *texts, NSString *target, NSString *key);
    // The translations in the order the texts went, or nil when the reply does not hold them.
    NSArray *(*translated)(NSDictionary *reply);
} SGAIProvider;

static NSString *filtered(NSString *speaker) { return [NSString stringWithFormat:@"%@'s filters blocked this song's lyrics.", speaker]; }
static NSString *tooLong(NSString *speaker) { return [NSString stringWithFormat:@"The song is too long for one answer from %@.", speaker]; }
static NSString *declined(NSString *speaker) { return [NSString stringWithFormat:@"%@ declined to translate the song.", speaker]; }

static NSString *formatFor(NSString *format, NSString *things) { return [format stringByReplacingOccurrencesOfString:@"{things}" withString:things]; }

static id dig(id root, NSArray *path) {
    for (id step in path) {
        if ([step isKindOfClass:NSNumber.class]) root = [root isKindOfClass:NSArray.class] && [root count] > [step unsignedIntegerValue] ? root[[step unsignedIntegerValue]] : nil;
        else root = [root isKindOfClass:NSDictionary.class] ? root[step] : nil;
    }
    return root;
}

static NSString *string(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static const NSInteger kDefaultAITimeout = 120;

static NSTimeInterval aiTimeout(void) {
    NSInteger seconds = [NSUserDefaults.standardUserDefaults integerForKey:SGKeyAITimeout];
    return seconds > 0 ? seconds : kDefaultAITimeout;
}

static NSMutableURLRequest *post(NSString *url, NSDictionary *body) {
    NSURL *endpoint = url ? [NSURL URLWithString:url] : nil;
    if (!endpoint) return nil;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:endpoint];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = aiTimeout();
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    return request;
}

// What OpenAI's strict schema and Anthropic's ask for: an object at the top, the lines under "lines".
static NSDictionary *linesSchema(void) {
    return @{@"type": @"object", @"properties": @{@"lines": @{@"type": @"array", @"items": @{@"type": @"string"}}},
             @"required": @[@"lines"], @"additionalProperties": @NO};
}

static NSString *geminiThinkingLevel(void) {
    // Only the menu's levels: a stored "minimal" from an early build of this row would make Gemini 3/4 answer 400 every ask.
    NSString *level = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyAIThinking];
    return [@[@"medium", @"high"] containsObject:level] ? level : @"low";
}

// Gemini: generateContent, the key in x-goog-api-key, a bare array forced by responseSchema.
static NSMutableURLRequest *geminiRequest(NSString *model, NSString *prompt, NSString *key, BOOL plain) {
    // Lyrics are often explicit, and translating them is what the user asked for, so every filter that can
    // be lowered is. Recitation cannot be switched off, and is named when it stops an answer.
    NSMutableArray *safety = [NSMutableArray array];
    for (NSString *category in @[@"HARM_CATEGORY_HARASSMENT", @"HARM_CATEGORY_HATE_SPEECH",
                                 @"HARM_CATEGORY_SEXUALLY_EXPLICIT", @"HARM_CATEGORY_DANGEROUS_CONTENT"]) {
        [safety addObject:@{@"category": category, @"threshold": @"BLOCK_NONE"}];
    }
    NSMutableDictionary *config = [@{@"responseMimeType": @"application/json",
                                     @"responseSchema": @{@"type": @"ARRAY", @"items": @{@"type": @"STRING"}}} mutableCopy];
    // Gemini 3 thinks at length by default, which a whole song's translation does not need and which made it
    // slow enough to time out. Plain: a model named in Other… that does not know the field.
    if (!plain) config[@"thinkingConfig"] = @{@"thinkingLevel": geminiThinkingLevel()};
    NSMutableURLRequest *request = post([NSString stringWithFormat:@"https://generativelanguage.googleapis.com/v1beta/models/%@:generateContent", model],
                                        @{@"contents": @[@{@"parts": @[@{@"text": prompt}]}], @"safetySettings": safety, @"generationConfig": config});
    [request setValue:key forHTTPHeaderField:@"x-goog-api-key"];
    return request;
}

// Why Gemini stopped short, as finishReason or promptFeedback.blockReason name it.
static NSString *geminiStop(NSString *reason, NSString *speaker) {
    if ([reason isEqualToString:@"RECITATION"]) return [NSString stringWithFormat:@"%@ stopped because its answer repeated published lyrics.", speaker];
    if ([@[@"SAFETY", @"PROHIBITED_CONTENT", @"BLOCKLIST", @"SPII"] containsObject:reason]) return filtered(speaker);
    if ([reason isEqualToString:@"MAX_TOKENS"]) return tooLong(speaker);
    return [NSString stringWithFormat:@"%@ stopped before translating the song (%@).", speaker, reason];
}

static NSString *geminiAnswer(NSDictionary *reply, NSString *speaker, NSString **stopped) {
    NSString *blocked = string(dig(reply, @[@"promptFeedback", @"blockReason"]));
    NSString *finished = string(dig(reply, @[@"candidates", @0, @"finishReason"]));
    if (blocked) *stopped = geminiStop(blocked, speaker);
    else if (finished && ![finished isEqualToString:@"STOP"]) *stopped = geminiStop(finished, speaker);
    if (*stopped) return nil;
    NSArray *parts = dig(reply, @[@"candidates", @0, @"content", @"parts"]);
    if (![parts isKindOfClass:NSArray.class]) return nil;
    for (id part in parts) {
        if ([part isKindOfClass:NSDictionary.class]) {
            id thought = part[@"thought"];
            if ([thought respondsToSelector:@selector(boolValue)] && [thought boolValue]) continue;
            NSString *t = string(part[@"text"]);
            if (t.length) return t;
        }
    }
    for (NSInteger i = (NSInteger)parts.count - 1; i >= 0; i--) {
        id part = parts[i];
        if (![part isKindOfClass:NSDictionary.class]) continue;
        NSString *t = string(part[@"text"]);
        if (t.length) return t;
    }
    return nil;
}

// A server URL as typed or stored: http or https with a host, no user, password or query (which could carry a
// secret into the log and the messages), and without /chat/completions if it was pasted whole.
NSString *SGAIServerIn(NSString *text) {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSURLComponents *url = trimmed.length ? [NSURLComponents componentsWithString:trimmed] : nil;
    NSString *scheme = url.scheme.lowercaseString;
    if (!url.host.length || !([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"])
        || url.user || url.password || url.query || url.fragment) return nil;
    NSString *path = url.path;
    if ([path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    if ([path hasSuffix:@"/chat/completions"]) path = [path substringToIndex:path.length - 17];
    url.path = path;
    return url.string;
}

static const SGAIProvider *providerFor(NSString *tag);
static NSString *storedSecret(const SGAIProvider *p, NSString *account);

// Unset: OpenAI's own. Set to something unusable: none, so a key meant for another server never goes to OpenAI.
static NSString *openAIServer(void) {
    NSString *stored = storedSecret(providerFor(@"openai"), kServerAccount);
    return stored.length ? SGAIServerIn(stored) : kOpenAIDefaultURL;
}

// OpenAI-compatible: chat completions with a bearer key, the lines forced into {"lines": [...]} by a strict
// schema. Plain: no schema and no reasoning effort, for servers and models that take neither.
static NSMutableURLRequest *openAIRequest(NSString *model, NSString *prompt, NSString *key, BOOL plain) {
    NSString *server = openAIServer();
    NSMutableDictionary *body = [@{@"model": model, @"messages": @[@{@"role": @"user", @"content": prompt}]} mutableCopy];
    if (!plain) {
        body[@"response_format"] = @{@"type": @"json_schema",
                                     @"json_schema": @{@"name": @"translation", @"strict": @YES, @"schema": linesSchema()}};
        body[@"reasoning_effort"] = @"low";
    }
    NSMutableURLRequest *request = post(server ? [server stringByAppendingString:@"/chat/completions"] : nil, body);
    [request setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    return request;
}

static NSString *openAIAnswer(NSDictionary *reply, NSString *speaker, NSString **stopped) {
    NSString *finished = string(dig(reply, @[@"choices", @0, @"finish_reason"]));
    if (string(dig(reply, @[@"choices", @0, @"message", @"refusal"])).length) *stopped = declined(speaker);
    else if ([finished isEqualToString:@"length"]) *stopped = tooLong(speaker);
    else if ([finished isEqualToString:@"content_filter"]) *stopped = filtered(speaker);
    return *stopped ? nil : string(dig(reply, @[@"choices", @0, @"message", @"content"]));
}

// Anthropic: the Messages API, the lines forced by output_config.format, thinking kept short by a low effort.
// max_tokens is required; output is billed as made, so a high cap costs nothing. Plain: without output_config,
// for a model that knows neither field.
static NSMutableURLRequest *anthropicRequest(NSString *model, NSString *prompt, NSString *key, BOOL plain) {
    NSMutableDictionary *body = [@{@"model": model, @"max_tokens": @16000,
                                   @"messages": @[@{@"role": @"user", @"content": prompt}]} mutableCopy];
    if (!plain) body[@"output_config"] = @{@"effort": @"low", @"format": @{@"type": @"json_schema", @"schema": linesSchema()}};
    NSMutableURLRequest *request = post(@"https://api.anthropic.com/v1/messages", body);
    [request setValue:key forHTTPHeaderField:@"x-api-key"];
    [request setValue:@"2026-10-21" forHTTPHeaderField:@"anthropic-version"];
    return request;
}

static NSString *anthropicAnswer(NSDictionary *reply, NSString *speaker, NSString **stopped) {
    NSString *finished = string(reply[@"stop_reason"]);
    if ([finished isEqualToString:@"refusal"]) *stopped = declined(speaker);
    else if ([finished isEqualToString:@"max_tokens"]) *stopped = tooLong(speaker);
    if (*stopped) return nil;
    NSMutableString *text = [NSMutableString string];
    id blocks = reply[@"content"];
    for (id block in [blocks isKindOfClass:NSArray.class] ? blocks : @[]) {
        if ([string(dig(block, @[@"type"])) isEqualToString:@"text"]) [text appendString:string(dig(block, @[@"text"])) ?: @""];
    }
    return text.length ? text : nil;
}

// DeepL: /v2/translate, the key in Authorization. A Free plan's key ends in ":fx" and works only on api-free.
// preserve_formatting, or DeepL capitalizes a lyric line and ends it with a full stop as if it were a sentence.
static NSMutableURLRequest *deeplRequest(NSArray<NSString *> *texts, NSString *target, NSString *key) {
    NSString *host = [key hasSuffix:@":fx"] ? @"api-free.deepl.com" : @"api.deepl.com";
    NSMutableURLRequest *request = post([NSString stringWithFormat:@"https://%@/v2/translate", host],
                                        @{@"text": texts, @"target_lang": target, @"preserve_formatting": @YES});
    [request setValue:[@"DeepL-Auth-Key " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    return request;
}

// The `field` string of each item of the array at `path`, or nil when the array or any item's string is missing.
static NSArray *textsAt(NSDictionary *reply, NSArray *path, NSString *field) {
    NSArray *items = dig(reply, path);
    if (![items isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *texts = [NSMutableArray arrayWithCapacity:items.count];
    for (id item in items) {
        NSString *text = string(dig(item, @[field]));
        if (!text) return nil;
        [texts addObject:text];
    }
    return texts;
}

static NSArray *deeplTranslated(NSDictionary *reply) { return textsAt(reply, @[@"translations"], @"text"); }

// Google Cloud Translation, Basic (v2): the key in x-goog-api-key rather than the URL, so it never reaches a log
// that records URLs. format text, or the answer comes back with HTML entities.
static NSMutableURLRequest *googleRequest(NSArray<NSString *> *texts, NSString *target, NSString *key) {
    NSMutableURLRequest *request = post(@"https://translation.googleapis.com/language/translate/v2",
                                        @{@"q": texts, @"target": target, @"format": @"text"});
    [request setValue:key forHTTPHeaderField:@"x-goog-api-key"];
    return request;
}

static NSArray *googleTranslated(NSDictionary *reply) { return textsAt(reply, @[@"data", @"translations"], @"translatedText"); }

static const SGAIProvider kProviders[] = {
    {@"gemini", @"Gemini", @"Google", @"Vitrine.Gemini",
     @"Google gets a song's lyrics when you translate it with Gemini, and your request when Vitrine DJ asks Gemini. Use your own key from Google AI Studio. It stays on this iPhone.",
     @"Answer with a JSON array of the {count} {things} as strings.",
     // Default to Gemini Helium (GA 2026-12-18, free tier, succeeds 4 Hydrogen), then 4 Hydrogen, 3.6 Flash (fastest
     // reliable GA Flash) and 3.5 Flash Lite (fastest overall).
     {@"gemini-helium", @"gemini-4-hydrogen", @"gemini-3.6-flash", @"gemini-3.5-flash-lite"}, {@"Helium (Recommended)", @"4 Hydrogen", @"3.6 Flash", @"3.5 Flash Lite"},
     YES, {@"thinking"}, geminiRequest, .answer = geminiAnswer},
    {@"openai", @"OpenAI-compatible", nil, @"Vitrine.OpenAI",
     @"The server below gets a song's lyrics when you translate it there, and your request when Vitrine DJ asks it. It is "
     @"OpenAI's own unless you name another, such as OpenRouter, or an Ollama on your network (http works for local "
     @"addresses). The key stays on this iPhone; for a server without "
     @"keys, copy any word and paste that.",
     kLinesFormat,
     {nil}, {nil}, NO, {@"response_format", @"json_schema", @"reasoning"}, openAIRequest, .answer = openAIAnswer},
    {@"anthropic", @"Anthropic", @"Anthropic", @"Vitrine.Anthropic",
     @"Anthropic gets a song's lyrics when you translate it with Claude, and your request when Vitrine DJ asks Claude. Use your own key from the Claude Console. It stays on this iPhone.",
     kLinesFormat,
     // The cheapest first: the reason a model is picked at all is what translating costs. Not the 5.5 models,
     // whose safety classifiers stop at lyrics with a refusal; Other… still names any model. Haiku 4.5 has no
     // effort, so its first request comes back once and is sent plain.
     {@"claude-haiku-4-5", @"claude-sonnet-4-6"}, {@"Haiku 4.5", @"Sonnet 4.6"},
     NO, {@"output_config", @"effort", @"json_schema"}, anthropicRequest, .answer = anthropicAnswer},
    // The machine translators: each line goes on its own, so they are quick and cheap but blind to the song's sense.
    {@"deepl", @"DeepL", @"DeepL", @"Vitrine.DeepL",
     @"Translate with DeepL sends the song's lyrics to DeepL, on your own API key from your DeepL account (Free or Pro). The key stays on this iPhone.",
     nil, {nil}, {nil}, NO, {nil}, NULL, NULL,
     50, SGDeepLTargetCode, deeplRequest, deeplTranslated},
    {@"google", @"Google Translate", @"Google", @"Vitrine.GoogleTranslate",
     @"Translate with Google Translate sends the song's lyrics to Google, on your own Cloud Translation API key from the Google Cloud console. The key stays on this iPhone.",
     nil, {nil}, {nil}, NO, {nil}, NULL, NULL,
     128, SGGoogleTargetCode, googleRequest, googleTranslated},
};
static const NSUInteger kProviderCount = sizeof(kProviders) / sizeof(kProviders[0]);

static const SGAIProvider *providerFor(NSString *tag) {
    for (NSUInteger i = 0; i < kProviderCount; i++) if ([kProviders[i].tag isEqualToString:tag]) return &kProviders[i];
    return NULL;
}

// The chosen one; unset or unknown (a restored backup): Gemini, the first.
static const SGAIProvider *chosen(void) {
    return providerFor([NSUserDefaults.standardUserDefaults stringForKey:SGKeyAITranslator]) ?: &kProviders[0];
}

static BOOL isOpenAI(const SGAIProvider *p) { return [p->tag isEqualToString:@"openai"]; }
static BOOL isMachine(const SGAIProvider *p) { return p->machineRequest != NULL; }
// Whether the provider has the model it needs: a machine translator needs none.
static BOOL hasModel(const SGAIProvider *p, NSString *modelID) { return isMachine(p) || modelID; }

static NSString *serverHost(void) {
    return [NSURL URLWithString:openAIServer() ?: @""].host;
}

// Who the messages name: the provider, or for an OpenAI-compatible one its server's host.
static NSString *speaker(const SGAIProvider *p) {
    return isOpenAI(p) ? serverHost() ?: @"The server" : p->name;
}

// How a request ended, for the log, which can be shared. Never the message on screen: that can hold the server's own
// words, with a part of the key, an account or an address in them.
static NSString *outcome(NSInteger status, NSError *error) {
    return error ? [NSString stringWithFormat:@"status %ld, %@ %ld", (long)status, error.domain, (long)error.code]
                 : [NSString stringWithFormat:@"status %ld", (long)status];
}

#pragma mark - the keys

static NSString *storedSecret(const SGAIProvider *p, NSString *account) {
    return SGKeychainRead(p->service, account);
}

// errSecSuccess once `value` is kept, or gone when it is nil.
static OSStatus storeSecret(const SGAIProvider *p, NSString *account, NSString *value) {
    OSStatus status = SGKeychainStore(p->service, account, value);
    if (value.length && status != errSecSuccess) SGLog(@"ai: the %@ %@ could not be kept (%d)", p->tag, account, (int)status);
    return status;
}


#pragma mark - the model and the prompt

static NSString *storedString(NSString *key) {
    NSString *value = [NSUserDefaults.standardUserDefaults stringForKey:key];
    return value.length ? value : nil;
}

static NSString *modelKey(const SGAIProvider *p) {
    return [NSString stringWithFormat:@"spotifyglass.lyrics.%@.model", p->tag];
}

// A model id as the provider writes them, or nil: Gemini's goes into the request's URL, and a restored backup
// can bring any text under its key. Ids in the body may have / and : (OpenRouter's, Ollama's).
static NSString *modelIDIn(NSString *text, const SGAIProvider *p) {
    static NSCharacterSet *strict, *loose;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *idChars = @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_";
        strict = [NSCharacterSet characterSetWithCharactersInString:idChars].invertedSet;
        loose = [NSCharacterSet characterSetWithCharactersInString:[idChars stringByAppendingString:@"/:@"]].invertedSet;
    });
    NSString *modelID = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (p->modelInURL && [modelID hasPrefix:@"models/"]) modelID = [modelID substringFromIndex:7];
    return modelID.length && modelID.length <= 200 && [modelID rangeOfCharacterFromSet:p->modelInURL ? strict : loose].location == NSNotFound ? modelID : nil;
}

static NSString *model(const SGAIProvider *p) {
    if (isMachine(p)) return nil;
    NSString *stored = modelIDIn(storedString(modelKey(p)), p);
    if ([p->tag isEqualToString:@"gemini"] &&
        ([stored isEqualToString:@"gemini-2.5-flash-lite"] ||
         [stored isEqualToString:@"gemini-2.5-flash"] ||
         [stored isEqualToString:@"gemini-3.8-flash"])) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:modelKey(p)];
        return p->models[0];
    }
    return stored ?: p->models[0];
}

static NSString *promptTemplate(void) {
    return storedString(SGKeyAIPrompt) ?: kDefaultPrompt;
}

NSString *SGLyricsBatchPromptTemplate(void) {
    return storedString(SGKeyLyricsBatchPrompt) ?: kDefaultBatchPrompt;
}

NSUInteger SGLyricsBatchSize(void) {
    NSNumber *val = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyLyricsBatchSize];
    if (![val isKindOfClass:NSNumber.class]) return 20;
    NSInteger n = val.integerValue;
    if (n == 0) return 0;
    if (n == 10 || n == 20 || n == 30 || n == 40 || n == 50) return (NSUInteger)n;
    return 20;
}

NSUInteger SGLyricsBatchRequestSize(void) {
    NSUInteger size = SGLyricsBatchSize() ?: NSUIntegerMax;
    // Anthropic's reply ends at the max_tokens asked for (batchRequest), about 20 songs in.
    return [chosen()->tag isEqualToString:@"anthropic"] ? MIN(size, 20) : size;
}

BOOL SGLyricsBatchSkipSaved(void) {
    return SGFlag(SGKeyLyricsBatchSkipSaved, YES);
}

static BOOL hasWords(SGKaraokeLine *line) {
    NSString *text = SGKaraokeLineText(line);
    return text.length > 0 && ![text isEqualToString:@"♪"];
}

static NSUInteger otherScriptLetters(NSString *text, BOOL latinTarget) {
    __block NSUInteger count = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *character, NSRange range, NSRange enclosing, BOOL *stop) {
        UTF32Char c = 0;
        if (![character getBytes:&c maxLength:sizeof(c) usedLength:NULL encoding:NSUTF32LittleEndianStringEncoding options:0
                           range:NSMakeRange(0, character.length) remainingRange:NULL]) return;
        if (![NSCharacterSet.letterCharacterSet longCharacterIsMember:c]) return;
        BOOL latin = c < 0x250 || (c >= 0x1E00 && c < 0x1F00);
        if (latin != latinTarget) count++;
    }];
    return count;
}

static NSUInteger romanizedKoreanWords(NSString *text) {
    NSUInteger count = 0;
    for (NSString *word in [text componentsSeparatedByCharactersInSet:NSCharacterSet.letterCharacterSet.invertedSet]) {
        if ([word containsString:@"eo"] || [word containsString:@"eu"]) count++;
    }
    return count;
}

BOOL SGKaraokeInAnotherLanguage(NSArray<SGKaraokeLine *> *lines, NSString *language) {
    if (!lines.count || !language.length) return NO;
    NSString *(^code)(NSString *) = ^NSString *(NSString *tag) {
        return [tag componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-_"]].firstObject.lowercaseString;
    };
    NSString *target = code(language);
    NSString *targetScript = [NSOrthography defaultOrthographyForLanguage:language].dominantScript;
    NSUInteger distinct = 0, sure = 0, foreign = 0, otherScript = 0;
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NLLanguageRecognizer *recognizer = [NLLanguageRecognizer new];
    for (SGKaraokeLine *line in lines) {
        NSString *text = hasWords(line) ? SGKaraokeLineText(line).lowercaseString : nil;
        if (!text.length || [seen containsObject:text]) continue;
        [seen addObject:text];
        distinct++;
        BOOL lettersOther = otherScriptLetters(text, [targetScript isEqualToString:@"Latn"]) >= 2;
        if (lettersOther) otherScript++;
        [recognizer reset];
        [recognizer processString:text];
        NSDictionary<NLLanguage, NSNumber *> *guess = [recognizer languageHypothesesWithMaximum:1];
        NLLanguage found = guess.allKeys.firstObject;
        BOOL confident = found && guess[found].doubleValue >= 0.8, inTarget = confident && [code(found) isEqualToString:target];
        if (!lettersOther && !inTarget && romanizedKoreanWords(text) >= 2) otherScript++;
        if (!confident) continue;
        sure++;
        if (inTarget) continue;
        foreign++;
        if (!lettersOther && ![[NSOrthography defaultOrthographyForLanguage:found].dominantScript isEqualToString:targetScript]) otherScript++;
    }
    return !sure || foreign * 5 >= MAX(distinct, 5) || otherScript >= 2;
}

// The first 8 hex digits of the template's SHA-256, for the log: which prompt went, never what the lyrics were.
static NSString *fingerprint(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return [NSString stringWithFormat:@"%02x%02x%02x%02x", digest[0], digest[1], digest[2], digest[3]];
}

static BOOL ready(const SGAIProvider *p) {
    return storedSecret(p, kKeyAccount) && hasModel(p, model(p)) && (!isOpenAI(p) || openAIServer());
}

static NSString *notReady(const SGAIProvider *p) {
    if (isOpenAI(p) && !openAIServer()) return @"The server URL is invalid. Check it in Vitrine settings > API keys.";
    return [NSString stringWithFormat:@"Add a %@ API key%@ in Vitrine settings > API keys first.", p->name, hasModel(p, model(p)) ? @"" : @" and choose a model"];
}

BOOL SGAITranslatorReady(void) { return ready(chosen()); }

NSString *SGAITranslatorName(void) {
    const SGAIProvider *p = chosen();
    return isOpenAI(p) && model(p) ? model(p) : p->name;
}

NSString *SGAITranslatorRecipient(void) {
    const SGAIProvider *p = chosen();
    return p->company ?: speaker(p);
}

SGTranslationSource *SGAITranslatorSource(void) {
    const SGAIProvider *p = chosen();
    return [SGTranslationSource by:p->tag model:model(p) made:nil];
}

@implementation SGTranslationSource

+ (instancetype)by:(NSString *)by model:(NSString *)model made:(NSDate *)made {
    SGTranslationSource *source = [self new];
    source->_by = [by copy];
    source->_model = [model copy];
    source->_made = made;
    return source;
}

- (NSString *)name {
    const SGAIProvider *p = providerFor(_by);
    if (p) return _model.length ? [NSString stringWithFormat:@"%@ (%@)", p->name, _model] : p->name;
    if ([_by isEqualToString:SGTranslatedOnDevice]) return SGL(@"Translate on iPhone");
    if ([_by isEqualToString:SGTranslatedByAppleIntelligence]) return @"Apple Intelligence";
    return SGL(@"Unknown");
}

// Asking the iPhone again costs nothing, and its translation is the same.
- (BOOL)deletable {
    return ![_by isEqualToString:SGTranslatedOnDevice] && ![_by isEqualToString:SGTranslatedByAppleIntelligence];
}
@end

#pragma mark - asking

NSString *SGLyricsSongName(NSString *trackID) {
    NSDictionary *local = trackID ? SGLocalFileInfo(trackID) : nil;
    SPTPlayerTrack *track = trackID && !local ? SGKaraokeTrackFor(trackID) : nil;
    NSString *title = local ? local[@"title"] : track.trackTitle, *artist = local ? local[@"artist"] : track.artistName;
    if (![title isKindOfClass:NSString.class] || !title.length) return nil;
    return [artist isKindOfClass:NSString.class] && artist.length ? [NSString stringWithFormat:@"“%@” by %@", title, artist]
                                                                     : [NSString stringWithFormat:@"“%@”", title];
}

NSString *SGLyricsTranslationTarget(void) {
    return SGLyricsTranslationLanguage() ?: NSLocale.preferredLanguages.firstObject ?: @"en";
}

NSURLRequest *SGAITranslationRequest(NSString *provider, NSString *modelID, NSString *prompt, NSString *key, BOOL plain) {
    const SGAIProvider *p = providerFor(provider);
    return p && p->request && modelID && key ? p->request(modelID, prompt, key, plain) : nil;
}

// The lines out of an answer: a bare array or {"lines": [...]}, whichever the request forced or the prompt asked
// for, and inside a Markdown fence or a sentence when a model without a schema added one.
static id linesIn(NSString *text) {
    if (!text) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (!parsed) {
        NSRange open = [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"[{"]];
        NSRange close = [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"]}"] options:NSBackwardsSearch];
        if (open.location != NSNotFound && close.location != NSNotFound && close.location > open.location) {
            NSString *inner = [text substringWithRange:NSMakeRange(open.location, close.location - open.location + 1)];
            parsed = [NSJSONSerialization JSONObjectWithData:[inner dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        }
    }
    if ([parsed isKindOfClass:NSDictionary.class]) parsed = parsed[@"lines"];
    return [parsed isKindOfClass:NSArray.class] ? parsed : nil;
}

// Why the provider gave no answer at all, nil when it answered.
static NSString *requestProblem(NSString *who, NSDictionary *reply, NSInteger status, NSError *error) {
    // {"error": {"message": ...}} from all three; a bare string from some compatible servers.
    NSString *says = string(dig(reply, @[@"error", @"message"])) ?: string(reply[@"error"]);
    if (error) {
        return error.code == NSURLErrorTimedOut
            ? [NSString stringWithFormat:@"%@ timed out. Try a longer wait or a faster model in Vitrine settings > API keys.", who]
            : [NSString stringWithFormat:@"%@ could not be reached.", who];
    }
    // A 403 can be about the account, the model or the country, and says so.
    if (status == 401 || (status == 403 && (!says.length || [says localizedCaseInsensitiveContainsString:@"key"]))
        || (status == 400 && [says localizedCaseInsensitiveContainsString:@"API key"])) {
        return [NSString stringWithFormat:@"%@ turned the key down. Check it in Vitrine settings > API keys.", who];
    }
    if (status == 404) {
        return says.length ? [NSString stringWithFormat:@"%@ did not take the request: %@. This model may be retired; choose another model in Vitrine settings > API keys.", who, says]
                               : [NSString stringWithFormat:@"The selected model was not found on %@. Choose an active model in Vitrine settings > API keys.", who];
    }
    if (status == 400 || status == 403) {
        return says.length ? [NSString stringWithFormat:@"%@ did not take the request: %@", who, says]
                               : [NSString stringWithFormat:@"%@ did not take the request (%ld).", who, (long)status];
    }
    if (status == 429) {
        return [NSString stringWithFormat:@"%@'s limit for this key is reached for now. Wait a moment, or switch to a lighter model in Vitrine settings > API keys.", who];
    }
    if (status == 503) {
        return [NSString stringWithFormat:@"%@ is busy experiencing high demand for this model right now. Try again in a moment, or choose another model in Vitrine settings > API keys.", who];
    }
    if (status >= 500) {
        return [NSString stringWithFormat:@"%@ is busy right now. Try again in a minute, or choose another model in Vitrine settings > API keys.", who];
    }
    if (status != 200) {
        return [NSString stringWithFormat:@"%@ did not answer (%ld).", who, (long)status];
    }
    return nil;
}

NSArray<NSString *> *SGAITextsIn(NSArray *lines) {
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:lines.count];
    for (id line in lines) [texts addObject:[line isKindOfClass:NSString.class] ? line : @""];
    return texts;
}

NSArray<NSString *> *SGAITranslationsIn(NSString *provider, id root, NSInteger status, NSError *error, NSUInteger count, NSString **problem) {
    const SGAIProvider *p = providerFor(provider) ?: &kProviders[0];
    NSString *who = speaker(p);
    NSDictionary *reply = [root isKindOfClass:NSDictionary.class] ? root : nil;
    NSString *stopped = nil;
    NSArray *lines = status == 200 && p->answer ? linesIn(p->answer(reply, who, &stopped)) : nil;
    if (lines.count == count) {
        return SGAITextsIn(lines);
    }
    *problem = requestProblem(who, reply, status, error);
    if (*problem) return nil;
    if (stopped) {
        *problem = stopped;
    } else if (lines) {
        *problem = [NSString stringWithFormat:@"%@ answered %lu lines for the song's %lu. Try again.", who,
                    (unsigned long)lines.count, (unsigned long)count];
    } else {
        *problem = [NSString stringWithFormat:@"%@'s answer could not be read. Try again.", who];
    }
    return nil;
}

NSString *SGLyricsErrorTitle(NSString *error) {
    if (!error.length) return @"Translation Failed";
    if ([error hasPrefix:@"Download "]) return @"Language Not Downloaded";
    if ([error localizedCaseInsensitiveContainsString:@"rate limit"] || [error localizedCaseInsensitiveContainsString:@"limit for this key"] ||
        [error localizedCaseInsensitiveContainsString:@"quota"] || [error containsString:@"429"]) {
        return @"Rate Limit Exceeded";
    }
    // Nearly every reason ends with where its page is, "Vitrine settings > API keys", which says nothing of the key.
    NSString *reason = [error stringByReplacingOccurrencesOfString:@"settings > API keys" withString:@""];
    if ([error localizedCaseInsensitiveContainsString:@"turned the key down"] || [error localizedCaseInsensitiveContainsString:@"rejected API key"] ||
        [reason localizedCaseInsensitiveContainsString:@"API key"] || [error localizedCaseInsensitiveContainsString:@"invalid x-api-key"] ||
        [error containsString:@"401"] || [error containsString:@"403"]) {
        return @"Invalid API Key";
    }
    if ([error localizedCaseInsensitiveContainsString:@"not found"] || [error localizedCaseInsensitiveContainsString:@"retired"] || [error containsString:@"404"]) {
        return @"Model Unavailable";
    }
    if ([error localizedCaseInsensitiveContainsString:@"busy"] || [error localizedCaseInsensitiveContainsString:@"demand"] ||
        [error containsString:@"503"] || [error containsString:@"500"]) {
        return @"Service Busy";
    }
    if ([error localizedCaseInsensitiveContainsString:@"timed out"] || [error localizedCaseInsensitiveContainsString:@"timeout"] || [error containsString:@"408"]) {
        return @"Request Timed Out";
    }
    if ([error localizedCaseInsensitiveContainsString:@"could not be reached"] || [error localizedCaseInsensitiveContainsString:@"Could not reach"] ||
        [error localizedCaseInsensitiveContainsString:@"connection"]) {
        return @"Connection Error";
    }
    return @"Translation Failed";
}

// The providers' advice for a busy model or a full minute's quota (408, 429, 5xx): ask again after about 1, 2
// and 4 s, spread a little so phones do not all come back at once. A key turned down or a request that timed
// out is not asked again. plain is the same request without the optional fields, sent once if a 400 names one.
// qos is the retry's queue: user initiated for a song the user waits for, utility for songs translated in the background.
static void sendAt(const SGAIProvider *p, NSURLRequest *request, NSURLRequest *plain, NSUInteger attempt, qos_class_t qos,
                   void (^finished)(NSData *data, NSInteger status, NSError *error)) {
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        NSString *reply = status == 400 && data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        for (NSUInteger i = 0; plain && reply && i < 4 && p->plainWhen[i]; i++) {
            if (![reply localizedCaseInsensitiveContainsString:p->plainWhen[i]]) continue;
            SGLog(@"ai: %@ turned down %@, asking without the optional fields", p->tag, p->plainWhen[i]);
            sendAt(p, plain, nil, attempt, qos, finished);
            return;
        }
        if (attempt < 3 && !error && (status == 408 || status == 429 || status >= 500)) {
            double delay = (double)(1 << attempt) * (0.75 + arc4random_uniform(500) / 1000.0);
            SGLog(@"ai: %ld, asking again in %.1f s", (long)status, delay);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_global_queue(qos, 0), ^{
                sendAt(p, request, plain, attempt + 1, qos, finished);
            });
            return;
        }
        finished(data, status, error);
    }] resume];
}

// Per launch, by "track|language|" and then the provider, server, model, Gemini's thinking and prompt: a translation asked again
// after any of them changed is a new one.
// One entry a song, so a song's are forgotten together; past kKeptTranslations the least recently used song goes.
// SavedTranslations.m keeps every translation on disk, so memory holds only the recent few.
static SGLRU<NSString *, NSDictionary<NSString *, NSArray<NSString *> *> *> *sg_done;
static const NSUInteger kKeptTranslations = 40;

void SGLyricsForgetAITranslation(NSString *trackID, NSString *languageTag) {
    if (!trackID) {
        [sg_done removeAllObjects];
        return;
    }
    [sg_done removeObjectForKey:[NSString stringWithFormat:@"%@|%@|", trackID, languageTag]];
}

#pragma mark - the machine translators

// The language's code for this translator, or nil when it has none.
static NSString *machineTarget(const SGAIProvider *p, NSString *languageTag) {
    char code[16];
    const char *tag = languageTag.UTF8String;
    return tag && p->targetCode(tag, code, sizeof(code)) ? [NSString stringWithUTF8String:code] : nil;
}

// Why a machine translator's request failed. A model's advice does not apply: there is none to choose.
static NSString *machineProblem(const SGAIProvider *p, NSDictionary *reply, NSInteger status, NSError *error) {
    NSString *who = p->name;
    // Google's {"error": {"message": ...}}, DeepL's {"message": ...}.
    NSString *says = string(dig(reply, @[@"error", @"message"])) ?: string(reply[@"message"]);
    BOOL limit = [says localizedCaseInsensitiveContainsString:@"quota"] || [says localizedCaseInsensitiveContainsString:@"limit"];
    if (error) {
        return error.code == NSURLErrorTimedOut ? [NSString stringWithFormat:@"%@ timed out. Try a longer wait in Vitrine settings > API keys.", who]
                                                : [NSString stringWithFormat:@"%@ could not be reached.", who];
    }
    // DeepL's 456: the plan's characters for the period are spent.
    if (status == 456) return [NSString stringWithFormat:@"%@'s quota for this key is used up for this billing period.", who];
    // Google answers a spent daily quota with 403, not 429.
    if (status == 429 || (status == 403 && limit)) {
        return [NSString stringWithFormat:@"%@'s limit for this key is reached for now. Wait a moment and try again.", who];
    }
    if (status == 401 || status == 403 || (status == 400 && [says localizedCaseInsensitiveContainsString:@"API key"])) {
        // Google's names the cause, such as the Cloud Translation API not being enabled for the key's project.
        return says.length ? [NSString stringWithFormat:@"%@ turned the key down: %@", who, says]
                           : [NSString stringWithFormat:@"%@ turned the key down. Check it in Vitrine settings > API keys.", who];
    }
    if (status == 400) {
        return says.length ? [NSString stringWithFormat:@"%@ did not take the request: %@", who, says]
                           : [NSString stringWithFormat:@"%@ did not take the request (%ld).", who, (long)status];
    }
    if (status >= 500) return [NSString stringWithFormat:@"%@ is busy right now. Try again in a minute.", who];
    if (status != 200) return [NSString stringWithFormat:@"%@ did not translate the song (%ld).", who, (long)status];
    return [NSString stringWithFormat:@"%@'s answer could not be read. Try again.", who];
}

// The texts still to ask, from answers.count on, at most perRequest a request and one request after another.
// Any request that fails, or answers another number of lines, ends it with the problem. `everySong`: the request itself
// failed, so another song's would too; an answer that does not fit is this song's alone.
static void machineAsk(const SGAIProvider *p, NSString *key, NSArray<NSString *> *asked, NSString *target, qos_class_t qos,
                       NSMutableArray<NSString *> *answers, void (^finished)(NSString *problem, BOOL everySong)) {
    NSUInteger from = answers.count;
    if (from >= asked.count) {
        finished(nil, NO);
        return;
    }
    NSArray<NSString *> *chunk = [asked subarrayWithRange:NSMakeRange(from, MIN(p->perRequest, asked.count - from))];
    NSURLRequest *request = p->machineRequest(chunk, target, key);
    if (!request.HTTPBody) {
        finished([NSString stringWithFormat:@"%@ did not translate the song (0).", p->name], NO);
        return;
    }
    SGLog(@"ai: asking %@ at %@ for %lu lines into %@", p->tag, request.URL.host, (unsigned long)chunk.count, target);
    sendAt(p, request, nil, 0, qos, ^(NSData *data, NSInteger status, NSError *error) {
        id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *reply = [root isKindOfClass:NSDictionary.class] ? root : nil;
        NSArray *got = status == 200 && !error && reply ? p->translated(reply) : nil;
        if (got.count != chunk.count) SGLog(@"ai: %@ answered %lu lines for %lu, %@", p->tag, (unsigned long)got.count, (unsigned long)chunk.count, outcome(status, error));
        if (!got) {
            finished(machineProblem(p, reply, status, error), error || status != 200);
            return;
        }
        if (got.count != chunk.count) {
            finished([NSString stringWithFormat:@"%@ answered %lu lines for the song's %lu. Try again.", p->name,
                      (unsigned long)got.count, (unsigned long)chunk.count], NO);
            return;
        }
        [answers addObjectsFromArray:got];
        machineAsk(p, key, asked, target, qos, answers, finished);
    });
}

// A language tag's name in English, or the tag when it has none. By the whole tag, so the script stays: zh-Hant
// is "Chinese, Traditional" where its language alone is "Chinese".
static NSString *englishName(NSString *tag) {
    return [[NSLocale localeWithLocaleIdentifier:@"en"] localizedStringForLocaleIdentifier:tag] ?: tag;
}

// One song's lines by a machine translator: those with words go, the rest come back "", and the answers are put
// back by index. Whole or not at all, so a song is never kept half translated. done runs on the main queue.
static void machineSong(const SGAIProvider *p, NSString *key, NSArray<NSString *> *texts, NSString *languageTag, qos_class_t qos,
                        void (^done)(NSArray<NSString *> *translations, NSString *error, BOOL everySong)) {
    NSString *target = machineTarget(p, languageTag);
    if (!target) {
        NSString *language = languageTag.length ? englishName(languageTag) : nil;
        NSString *problem = [NSString stringWithFormat:@"%@ cannot translate into %@.", p->name, language ?: @"this language"];
        dispatch_async(dispatch_get_main_queue(), ^{ done(nil, problem, YES); });
        return;
    }
    NSMutableArray<NSNumber *> *where = [NSMutableArray array];
    NSMutableArray<NSString *> *asked = [NSMutableArray array];
    for (NSUInteger i = 0; i < texts.count; i++) {
        NSString *text = [texts[i] isKindOfClass:NSString.class] ? texts[i] : @"";
        NSString *words = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!words.length || [words isEqualToString:@"♪"]) continue;
        [where addObject:@(i)];
        [asked addObject:text];
    }
    NSMutableArray<NSString *> *answers = [NSMutableArray arrayWithCapacity:asked.count];
    machineAsk(p, key, asked, target, qos, answers, ^(NSString *problem, BOOL everySong) {
        NSMutableArray<NSString *> *translations = nil;
        // machineAsk ends without a problem only once every text has its answer.
        if (!problem) {
            translations = [NSMutableArray arrayWithCapacity:texts.count];
            for (NSUInteger i = 0; i < texts.count; i++) [translations addObject:@""];
            for (NSUInteger i = 0; i < where.count; i++) translations[where[i].unsignedIntegerValue] = answers[i];
        }
        SGLog(@"ai: %@ %lu lines into %@: %@", p->tag, (unsigned long)texts.count, target, translations ? @"translated" : @"not translated");
        dispatch_async(dispatch_get_main_queue(), ^{ done(translations, problem, everySong); });
    });
}

// Songs by a machine translator, one after another from `index`, each handed to onSong as it is done. A song
// whose answer does not fit is passed over; a failed request ends the run, with the songs done so far. `passedOver` is why
// the last one was. Main queue.
static void machineSongs(const SGAIProvider *p, NSString *key, NSArray<NSString *> *order,
                         NSDictionary<NSString *, NSArray<NSString *> *> *songs, NSUInteger index, NSString *languageTag,
                         NSMutableDictionary<NSString *, NSArray<NSString *> *> *results, NSString *passedOver,
                         void (^onSong)(NSString *trackKey, NSArray<NSString *> *lines),
                         void (^done)(NSDictionary<NSString *, NSArray<NSString *> *> *results, NSString *error, BOOL everyBatch)) {
    if (index >= order.count) {
        SGLog(@"ai batch: %@ translated %lu songs into %@", p->tag, (unsigned long)results.count, languageTag);
        done(results.count ? results : nil, passedOver, NO);
        return;
    }
    NSString *trackKey = order[index];
    NSArray<NSString *> *texts = [songs[trackKey] isKindOfClass:NSArray.class] ? songs[trackKey] : @[];
    machineSong(p, key, texts, languageTag, QOS_CLASS_UTILITY, ^(NSArray<NSString *> *translations, NSString *error, BOOL everySong) {
        if (!translations && everySong) {
            SGLog(@"ai batch: %@ stopped after %lu of %lu songs", p->tag, (unsigned long)results.count, (unsigned long)order.count);
            done(results.count ? results : nil, error, YES);
            return;
        }
        if (translations) {
            results[trackKey] = translations;
            if (onSong) onSong(trackKey, translations);
        }
        machineSongs(p, key, order, songs, index + 1, languageTag, results, translations ? passedOver : error, onSong, done);
    });
}

void SGLyricsTranslateWithAI(NSString *trackID, NSArray<SGKaraokeLine *> *lines, NSString *languageTag,
                             void (^done)(NSArray<NSString *> *translations, NSString *error)) {
    const SGAIProvider *p = chosen();
    NSString *key = storedSecret(p, kKeyAccount), *modelID = model(p), *template = promptTemplate();
    if (!ready(p)) {
        done(nil, notReady(p));
        return;
    }
    if (!sg_done) {
        sg_done = [[SGLRU alloc] initWithLimit:kKeptTranslations];
    }
    NSString *song = [NSString stringWithFormat:@"%@|%@|", trackID, languageTag];
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:lines.count];
    for (SGKaraokeLine *line in lines) [texts addObject:SGKaraokeLineText(line) ?: @""];
    // In both memos: the answers go on by place, and another source's lyrics for the song may have as many lines.
    NSString *words = fingerprint([texts componentsJoinedByString:@"\n"]);
    if (isMachine(p)) {
        // A machine translator's answer depends on nothing but the lines and the language.
        NSString *memo = [NSString stringWithFormat:@"%@|%@", p->tag, words];
        NSArray<NSString *> *known = trackID ? [sg_done objectForKey:song][memo] : nil;
        if (known && known.count == lines.count) {
            done(known, nil);
            return;
        }
        machineSong(p, key, texts, languageTag, QOS_CLASS_USER_INITIATED, ^(NSArray<NSString *> *translations, NSString *error, BOOL everySong) {
            if (translations && trackID) {
                NSMutableDictionary *kept = [[sg_done objectForKey:song] mutableCopy] ?: [NSMutableDictionary dictionary];
                kept[memo] = translations;
                [sg_done setObject:kept forKey:song];
            }
            done(translations, error);
        });
        return;
    }
    NSString *memo = [NSString stringWithFormat:@"%@|%@|%@|%@|%@|%@", words, p->tag,
                      isOpenAI(p) ? openAIServer() : @"", modelID,
                      [p->tag isEqualToString:@"gemini"] ? geminiThinkingLevel() : @"", template];
    NSArray<NSString *> *known = trackID ? [sg_done objectForKey:song][memo] : nil;
    if (known && known.count == lines.count) {
        done(known, nil);
        return;
    }
    NSString *language = englishName(languageTag);
    NSData *input = [NSJSONSerialization dataWithJSONObject:texts options:0 error:nil];
    // Filled in by replacing, never as a format: the template is the user's own text. The provider's own
    // sentence on the answer's shape follows it, so an edited prompt cannot ask for the wrong one.
    NSString *instructions = [NSString stringWithFormat:@"%@ %@", template, formatFor(p->format, @"translations")];
    instructions = [[instructions stringByReplacingOccurrencesOfString:@"{language}" withString:language]
                    stringByReplacingOccurrencesOfString:@"{count}" withString:@(texts.count).stringValue];
    NSString *prompt = [NSString stringWithFormat:@"%@\n\n%@", instructions, [[NSString alloc] initWithData:input encoding:NSUTF8StringEncoding]];
    NSURLRequest *request = p->request(modelID, prompt, key, NO), *plain = p->request(modelID, prompt, key, YES);
    SGLog(@"ai: asking %@ %@ at %@, prompt %@%@", p->tag, modelID, isOpenAI(p) ? @"the user's server" : request.URL.host, fingerprint(template),
          storedString(SGKeyAIPrompt) ? @" (edited)" : @"");
    sendAt(p, request, plain, 0, QOS_CLASS_USER_INITIATED, ^(NSData *data, NSInteger status, NSError *error) {
        id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *problem = nil;
        NSArray *translations = SGAITranslationsIn(p->tag, root, status, error, texts.count, &problem);
        SGLog(@"ai: %@ %@ lines into %@: %@", p->tag, @(texts.count), languageTag, translations ? @"translated" : outcome(status, error));
        dispatch_async(dispatch_get_main_queue(), ^{
            if (translations && trackID) {
                NSMutableDictionary *kept = [[sg_done objectForKey:song] mutableCopy] ?: [NSMutableDictionary dictionary];
                kept[memo] = translations;
                [sg_done setObject:kept forKey:song];
            }
            done(translations, problem);
        });
    });
}

NSArray<NSString *> *SGAIListProviders(void) {
    NSMutableArray<NSString *> *tags = [NSMutableArray array];
    for (NSUInteger i = 0; i < kProviderCount; i++) if (!isMachine(&kProviders[i])) [tags addObject:kProviders[i].tag];
    return tags;
}

NSString *SGAIProviderName(NSString *tag) {
    const SGAIProvider *p = providerFor(tag);
    return p ? p->name : nil;
}

NSString *SGAIProviderProblem(NSString *tag) {
    const SGAIProvider *p = providerFor(tag);
    return p && !ready(p) ? notReady(p) : nil;
}

void SGAIAskForList(NSString *tag, NSString *prompt, NSUInteger count, NSString *things, void (^done)(NSArray<NSString *> *list, NSString *error)) {
    const SGAIProvider *p = providerFor(tag);
    if (!ready(p)) {
        done(nil, notReady(p));
        return;
    }
    NSString *key = storedSecret(p, kKeyAccount), *modelID = model(p);
    NSString *format = [formatFor(p->format, things) stringByReplacingOccurrencesOfString:@"{count}" withString:@(count).stringValue];
    NSString *asked = [NSString stringWithFormat:@"%@ %@", prompt, format];
    SGLog(@"ai: asking %@ %@ for %lu %@", p->tag, modelID, (unsigned long)count, things);
    sendAt(p, p->request(modelID, asked, key, NO), p->request(modelID, asked, key, YES), 0, QOS_CLASS_USER_INITIATED, ^(NSData *data, NSInteger status, NSError *error) {
        id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *reply = [root isKindOfClass:NSDictionary.class] ? root : nil;
        NSString *problem = requestProblem(speaker(p), reply, status, error), *stopped = nil;
        NSMutableArray<NSString *> *list = [NSMutableArray array];
        for (id item in problem ? nil : linesIn(p->answer(reply, speaker(p), &stopped))) if (string(item).length && list.count < count) [list addObject:item];
        if (!problem && !list.count) problem = [NSString stringWithFormat:@"%@ named no %@. Try other words.", speaker(p), things];
        // Not `problem`: it can hold the server's own words, which can repeat what was asked.
        SGLog(@"ai: %@ named %lu %@, status %ld", p->tag, (unsigned long)list.count, things, (long)status);
        dispatch_async(dispatch_get_main_queue(), ^{ done(problem ? nil : list, problem); });
    });
}

NSDictionary *SGAIBatchSongsIn(NSString *text) {
    if (!text.length) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (!parsed) {
        for (NSString *bracket in @[@"{", @"["]) {
            NSString *closeBracket = [bracket isEqualToString:@"{"] ? @"}" : @"]";
            NSRange open = [text rangeOfString:bracket], close = [text rangeOfString:closeBracket options:NSBackwardsSearch];
            if (open.location != NSNotFound && close.location != NSNotFound && close.location > open.location) {
                NSString *inner = [text substringWithRange:NSMakeRange(open.location, close.location - open.location + 1)];
                parsed = [NSJSONSerialization JSONObjectWithData:[inner dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                if (parsed) break;
            }
        }
    }
    if ([parsed isKindOfClass:NSDictionary.class]) {
        for (NSString *key in @[@"songs", @"tracks", @"translations", @"results", @"data"]) {
            if ([parsed[key] isKindOfClass:NSDictionary.class]) return parsed[key];
        }
        return parsed;
    }
    if ([parsed isKindOfClass:NSArray.class]) {
        NSMutableDictionary *mapped = [NSMutableDictionary dictionary];
        for (NSUInteger i = 0; i < [parsed count]; i++) {
            id item = parsed[i];
            if ([item isKindOfClass:NSDictionary.class]) {
                NSString *tID = string(item[@"track"]) ?: string(item[@"id"]) ?: string(item[@"track_id"]) ?: string(item[@"uri"]) ?: @(i).stringValue;
                id lines = item[@"lines"] ?: item[@"translations"] ?: item[@"translation"];
                if (lines) mapped[tID] = lines;
                else mapped[@(i).stringValue] = item;
            } else if ([item isKindOfClass:NSArray.class]) {
                mapped[@(i).stringValue] = item;
            }
        }
        return mapped;
    }
    return nil;
}

static NSURLRequest *batchRequest(const SGAIProvider *p, NSString *modelID, NSString *prompt, NSString *key, BOOL plain, BOOL stream) {
    if ([p->tag isEqualToString:@"gemini"]) {
        NSMutableArray *safety = [NSMutableArray array];
        for (NSString *category in @[@"HARM_CATEGORY_HARASSMENT", @"HARM_CATEGORY_HATE_SPEECH",
                                     @"HARM_CATEGORY_SEXUALLY_EXPLICIT", @"HARM_CATEGORY_DANGEROUS_CONTENT"]) {
            [safety addObject:@{@"category": category, @"threshold": @"BLOCK_NONE"}];
        }
        NSMutableDictionary *config = [@{@"responseMimeType": @"application/json"} mutableCopy];
        if (!plain) config[@"thinkingConfig"] = @{@"thinkingLevel": geminiThinkingLevel()};
        NSString *action = stream ? @"streamGenerateContent?alt=sse" : @"generateContent";
        NSMutableURLRequest *req = post([NSString stringWithFormat:@"https://generativelanguage.googleapis.com/v1beta/models/%@:%@", modelID, action],
                                        @{@"contents": @[@{@"parts": @[@{@"text": prompt}]}], @"safetySettings": safety, @"generationConfig": config});
        [req setValue:key forHTTPHeaderField:@"x-goog-api-key"];
        return req;
    }
    if ([p->tag isEqualToString:@"openai"]) {
        NSString *server = openAIServer();
        NSMutableDictionary *body = [@{@"model": modelID, @"messages": @[@{@"role": @"user", @"content": prompt}]} mutableCopy];
        if (stream) body[@"stream"] = @YES;
        if (!plain) {
            body[@"response_format"] = @{@"type": @"json_object"};
            body[@"reasoning_effort"] = @"low";
        }
        NSMutableURLRequest *req = post(server ? [server stringByAppendingString:@"/chat/completions"] : nil, body);
        [req setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
        return req;
    }
    if ([p->tag isEqualToString:@"anthropic"]) {
        NSMutableDictionary *body = [@{@"model": modelID, @"max_tokens": @16000,
                                       @"messages": @[@{@"role": @"user", @"content": prompt}]} mutableCopy];
        if (stream) body[@"stream"] = @YES;
        if (!plain) body[@"output_config"] = @{@"effort": @"low"};
        NSMutableURLRequest *req = post(@"https://api.anthropic.com/v1/messages", body);
        [req setValue:key forHTTPHeaderField:@"x-api-key"];
        [req setValue:@"2026-10-21" forHTTPHeaderField:@"anthropic-version"];
        return req;
    }
    return p->request(modelID, prompt, key, plain);
}

// Scans the accumulated JSON stream for any song keys whose `[...]` array has fully closed,
// and emits each completed song once via `onSong`.
static void scanCompletedSongsInStream(NSString *accumulated,
                                       NSDictionary<NSString *, NSArray<NSString *> *> *songs,
                                       NSMutableSet<NSString *> *emitted,
                                       NSMutableDictionary<NSString *, NSArray<NSString *> *> *streamedResults,
                                       void (^onSong)(NSString *trackKey, NSArray<NSString *> *lines)) {
    if (!accumulated.length) return;
    NSUInteger len = accumulated.length;
    for (NSString *trackKey in songs) {
        if ([emitted containsObject:trackKey]) continue;
        NSString *bareID = [trackKey hasPrefix:@"spotify:track:"] ? [trackKey substringFromIndex:@"spotify:track:".length] : trackKey;
        NSString *uriID = [@"spotify:track:" stringByAppendingString:bareID];
        
        NSRange keyRange = [accumulated rangeOfString:[NSString stringWithFormat:@"\"%@\"", trackKey]];
        if (keyRange.location == NSNotFound) {
            keyRange = [accumulated rangeOfString:[NSString stringWithFormat:@"\"%@\"", bareID]];
        }
        if (keyRange.location == NSNotFound) {
            keyRange = [accumulated rangeOfString:[NSString stringWithFormat:@"\"%@\"", uriID]];
        }
        if (keyRange.location == NSNotFound) continue;
        
        NSUInteger pos = NSMaxRange(keyRange);
        // Find opening '[' after ':' (skipping optional wrapper object like {"lines": [)
        NSUInteger arrayStart = NSNotFound;
        BOOL passedColon = NO;
        while (pos < len) {
            unichar c = [accumulated characterAtIndex:pos];
            if (c == ':') {
                passedColon = YES;
            } else if (passedColon) {
                if (c == '[') { arrayStart = pos; break; }
                if (c == ',' || c == ']') break;
            }
            pos++;
        }
        if (arrayStart == NSNotFound) continue;
        
        NSInteger depth = 0;
        BOOL inString = NO;
        BOOL escaped = NO;
        NSUInteger arrayEnd = NSNotFound;
        for (NSUInteger i = arrayStart; i < len; i++) {
            unichar c = [accumulated characterAtIndex:i];
            if (escaped) {
                escaped = NO;
                continue;
            }
            if (c == '\\' && inString) {
                escaped = YES;
                continue;
            }
            if (c == '"') {
                inString = !inString;
                continue;
            }
            if (!inString) {
                if (c == '[') depth++;
                else if (c == ']') {
                    depth--;
                    if (depth == 0) {
                        arrayEnd = i;
                        break;
                    }
                }
            }
        }
        if (arrayEnd != NSNotFound) {
            NSString *slice = [accumulated substringWithRange:NSMakeRange(arrayStart, arrayEnd - arrayStart + 1)];
            id parsed = [NSJSONSerialization JSONObjectWithData:[slice dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([parsed isKindOfClass:NSArray.class]) {
                NSArray<NSString *> *clean = SGAITextsIn(parsed);
                [emitted addObject:trackKey];
                NSArray<NSString *> *expected = songs[trackKey];
                if (expected && clean.count == expected.count) {
                    streamedResults[trackKey] = clean;
                    streamedResults[bareID] = clean;
                    if (onSong) {
                        NSArray<NSString *> *copyLines = [clean copy];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            onSong(trackKey, copyLines);
                        });
                    }
                }
            }
        }
    }
}

@interface SGAIBatchStreamDelegate : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, assign) const SGAIProvider *provider;
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<NSString *> *> *songs;
@property (nonatomic, copy) void (^onPhase)(NSString *phase);
@property (nonatomic, copy) void (^onSong)(NSString *trackKey, NSArray<NSString *> *lines);
@property (nonatomic, copy) void (^completion)(NSData *rawData, NSString *accumulatedText, NSDictionary<NSString *, NSArray<NSString *> *> *streamedResults, NSString *stopReason, NSInteger status, NSError *error);
@end

@implementation SGAIBatchStreamDelegate {
    NSMutableData *_rawBuffer;
    NSMutableData *_utf8Buffer;
    NSMutableString *_accumulatedText;
    NSMutableSet<NSString *> *_emittedSongs;
    NSMutableDictionary<NSString *, NSArray<NSString *> *> *_streamedResults;
    NSString *_stopReason;
    NSInteger _statusCode;
    BOOL _reportedThinking;
    BOOL _reportedWriting;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _rawBuffer = [NSMutableData data];
    _utf8Buffer = [NSMutableData data];
    _accumulatedText = [NSMutableString string];
    _emittedSongs = [NSMutableSet set];
    _streamedResults = [NSMutableDictionary dictionary];
    return self;
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    if ([response isKindOfClass:NSHTTPURLResponse.class]) {
        _statusCode = ((NSHTTPURLResponse *)response).statusCode;
    }
    completionHandler(NSURLSessionResponseAllow);
}

- (void)processSSEEventLine:(NSString *)line {
    NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![trimmed hasPrefix:@"data:"]) return;
    NSString *payload = [[trimmed substringFromIndex:5] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!payload.length || [payload isEqualToString:@"[DONE]"]) return;
    
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:[payload dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![json isKindOfClass:NSDictionary.class]) return;
    
    BOOL sawThought = NO;
    NSMutableString *deltaText = [NSMutableString string];
    NSString *tag = self.provider->tag;
    
    if ([tag isEqualToString:@"gemini"]) {
        NSString *blocked = string(dig(json, @[@"promptFeedback", @"blockReason"]));
        if (blocked.length) _stopReason = blocked;
        NSArray *candidates = json[@"candidates"];
        NSDictionary *first = [candidates isKindOfClass:NSArray.class] ? candidates.firstObject : nil;
        NSString *finish = [first isKindOfClass:NSDictionary.class] ? string(first[@"finishReason"]) : nil;
        if (finish.length && ![finish isEqualToString:@"STOP"]) _stopReason = finish;
        NSArray *parts = dig(first, @[@"content", @"parts"]);
        if ([parts isKindOfClass:NSArray.class]) {
            for (NSDictionary *part in parts) {
                if (![part isKindOfClass:NSDictionary.class]) continue;
                if ([part[@"thought"] respondsToSelector:@selector(boolValue)] && [part[@"thought"] boolValue]) {
                    sawThought = YES;
                } else if ([part[@"text"] isKindOfClass:NSString.class]) {
                    [deltaText appendString:part[@"text"]];
                }
            }
        }
    } else if ([tag isEqualToString:@"openai"]) {
        NSArray *choices = json[@"choices"];
        NSDictionary *first = [choices isKindOfClass:NSArray.class] ? choices.firstObject : nil;
        NSString *finish = [first isKindOfClass:NSDictionary.class] ? string(first[@"finish_reason"]) : nil;
        if (finish.length && ![finish isEqualToString:@"stop"]) _stopReason = finish;
        NSDictionary *delta = [first isKindOfClass:NSDictionary.class] ? first[@"delta"] : nil;
        if ([delta isKindOfClass:NSDictionary.class]) {
            if ([delta[@"reasoning_content"] isKindOfClass:NSString.class] || [delta[@"reasoning"] isKindOfClass:NSString.class]) {
                sawThought = YES;
            }
            if ([delta[@"content"] isKindOfClass:NSString.class]) {
                [deltaText appendString:delta[@"content"]];
            }
        }
    } else if ([tag isEqualToString:@"anthropic"]) {
        NSDictionary *delta = json[@"delta"];
        NSString *stop = ([delta isKindOfClass:NSDictionary.class] ? string(delta[@"stop_reason"]) : nil) ?: string(json[@"stop_reason"]);
        if (stop.length && ![stop isEqualToString:@"end_turn"]) _stopReason = stop;
        if ([delta isKindOfClass:NSDictionary.class]) {
            NSString *type = delta[@"type"];
            if ([type isEqualToString:@"thinking_delta"] || [delta[@"thinking"] isKindOfClass:NSString.class]) {
                sawThought = YES;
            } else if ([delta[@"text"] isKindOfClass:NSString.class]) {
                [deltaText appendString:delta[@"text"]];
            }
        }
    }
    
    if (sawThought && !_reportedThinking && !_reportedWriting) {
        _reportedThinking = YES;
        if (self.onPhase) {
            void (^phaseBlock)(NSString *) = self.onPhase;
            dispatch_async(dispatch_get_main_queue(), ^{
                phaseBlock(@"Thinking…");
            });
        }
    }
    if (deltaText.length > 0) {
        if (!_reportedWriting) {
            _reportedWriting = YES;
            if (self.onPhase) {
                void (^phaseBlock)(NSString *) = self.onPhase;
                dispatch_async(dispatch_get_main_queue(), ^{
                    phaseBlock(@"Writing");
                });
            }
        }
        [_accumulatedText appendString:deltaText];
        scanCompletedSongsInStream(_accumulatedText, self.songs, _emittedSongs, _streamedResults, self.onSong);
    }
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
    [_rawBuffer appendData:data];
    if (_statusCode != 200) return;
    [_utf8Buffer appendData:data];
    
    const uint8_t *bytes = _utf8Buffer.bytes;
    NSUInteger length = _utf8Buffer.length;
    NSUInteger lineStart = 0;
    for (NSUInteger i = 0; i < length; i++) {
        if (bytes[i] == '\n') {
            NSData *lineData = [_utf8Buffer subdataWithRange:NSMakeRange(lineStart, i - lineStart)];
            NSString *lineStr = [[NSString alloc] initWithData:lineData encoding:NSUTF8StringEncoding];
            if (lineStr) [self processSSEEventLine:lineStr];
            lineStart = i + 1;
        }
    }
    if (lineStart > 0) {
        [_utf8Buffer replaceBytesInRange:NSMakeRange(0, lineStart) withBytes:NULL length:0];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (_statusCode == 200 && _utf8Buffer.length > 0) {
        NSString *tail = [[NSString alloc] initWithData:_utf8Buffer encoding:NSUTF8StringEncoding];
        if (tail.length) [self processSSEEventLine:tail];
        [_utf8Buffer setLength:0];
    }
    if (self.completion) {
        self.completion(_rawBuffer, _accumulatedText, _streamedResults, _stopReason, _statusCode, error);
    }
}

@end

static void sendBatchStream(const SGAIProvider *p,
                            NSURLRequest *request,
                            NSURLRequest *plain,
                            NSDictionary<NSString *, NSArray<NSString *> *> *songs,
                            NSUInteger attempt,
                            void (^onPhase)(NSString *phase),
                            void (^onSong)(NSString *trackKey, NSArray<NSString *> *lines),
                            void (^done)(NSData *rawData, NSString *accumulatedText, NSDictionary<NSString *, NSArray<NSString *> *> *streamedResults, NSString *stopReason, NSInteger status, NSError *error)) {
    SGAIBatchStreamDelegate *del = [SGAIBatchStreamDelegate new];
    del.provider = p;
    del.songs = songs;
    del.onPhase = onPhase;
    del.onSong = onSong;
    del.completion = ^(NSData *rawData, NSString *accumulatedText, NSDictionary<NSString *, NSArray<NSString *> *> *streamedResults, NSString *stopReason, NSInteger status, NSError *error) {
        NSString *reply = status == 400 && rawData ? [[NSString alloc] initWithData:rawData encoding:NSUTF8StringEncoding] : nil;
        for (NSUInteger i = 0; plain && reply && i < 4 && p->plainWhen[i]; i++) {
            if (![reply localizedCaseInsensitiveContainsString:p->plainWhen[i]]) continue;
            SGLog(@"ai batch: %@ turned down %@, asking without the optional fields", p->tag, p->plainWhen[i]);
            sendBatchStream(p, plain, nil, songs, attempt, onPhase, onSong, done);
            return;
        }
        BOOL transient = (error && error.code != NSURLErrorTimedOut && error.code != NSURLErrorCancelled) ||
                         status == 408 || status == 429 || status >= 500;
        if (transient && attempt < 2 && streamedResults.count == 0) {
            int64_t delay = (1LL << attempt) * NSEC_PER_SEC + (int64_t)arc4random_uniform(250) * NSEC_PER_MSEC;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                sendBatchStream(p, request, plain, songs, attempt + 1, onPhase, onSong, done);
            });
            return;
        }
        done(rawData, accumulatedText, streamedResults, stopReason, status, error);
    };
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.timeoutIntervalForRequest = aiTimeout();
    config.timeoutIntervalForResource = MAX(aiTimeout() * (songs.count ?: 1), 600.0);
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config delegate:del delegateQueue:nil];
    [[session dataTaskWithRequest:request] resume];
    [session finishTasksAndInvalidate];
}

void SGLyricsTranslateBatchWithAI(NSDictionary<NSString *, NSArray<NSString *> *> *songs,
                                  NSString *languageTag,
                                  void (^onPhase)(NSString *phase),
                                  void (^onSong)(NSString *trackKey, NSArray<NSString *> *lines),
                                  void (^done)(NSDictionary<NSString *, NSArray<NSString *> *> *results, NSString *error, BOOL everyBatch)) {
    const SGAIProvider *p = chosen();
    NSString *key = storedSecret(p, kKeyAccount), *modelID = model(p), *template = SGLyricsBatchPromptTemplate();
    if (!key || !hasModel(p, modelID)) {
        done(nil, [NSString stringWithFormat:@"Set up %@ in Vitrine settings", p->name], YES);
        return;
    }
    if (!songs.count) {
        done(@{}, nil, NO);
        return;
    }
    // A machine translator takes no prompt, and a song's lines only: the songs go one after another.
    if (isMachine(p)) {
        if (onPhase) onPhase(@"Writing");
        NSArray<NSString *> *order = [songs.allKeys sortedArrayUsingSelector:@selector(compare:)];
        machineSongs(p, key, order, songs, 0, languageTag, [NSMutableDictionary dictionary], nil, onSong, done);
        return;
    }
    NSString *language = englishName(languageTag);
    NSData *inputData = [NSJSONSerialization dataWithJSONObject:songs options:NSJSONWritingPrettyPrinted error:nil];
    NSString *inputJSON = inputData ? [[NSString alloc] initWithData:inputData encoding:NSUTF8StringEncoding] : @"{}";
    
    NSString *instructions = template;
    instructions = [[instructions stringByReplacingOccurrencesOfString:@"{language}" withString:language]
                    stringByReplacingOccurrencesOfString:@"{count}" withString:@(songs.count).stringValue];
    NSString *prompt = [NSString stringWithFormat:@"%@\n\n%@", instructions, inputJSON];
    
    NSURLRequest *request = batchRequest(p, modelID, prompt, key, NO, YES);
    NSURLRequest *plain = batchRequest(p, modelID, prompt, key, YES, YES);
    if (!request) {
        done(nil, @"Invalid server URL", YES);
        return;
    }
    SGLog(@"ai batch: asking %@ %@ (%lu songs, streaming) into %@, prompt %@", p->tag, modelID, (unsigned long)songs.count, languageTag, fingerprint(template));
    sendBatchStream(p, request, plain, songs, 0, onPhase, onSong, ^(NSData *data, NSString *accumulatedText, NSDictionary<NSString *, NSArray<NSString *> *> *streamedResults, NSString *streamStopped, NSInteger status, NSError *error) {
        NSString *who = speaker(p);
        NSString *stopped = streamStopped;
        NSDictionary *rawDict = nil;
        if (status == 200) {
            if (accumulatedText.length > 0) {
                rawDict = SGAIBatchSongsIn(accumulatedText);
            }
            if (!rawDict && data.length > 0) {
                id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if (root) rawDict = SGAIBatchSongsIn(p->answer(root, who, &stopped));
            }
        }
        
        NSMutableDictionary<NSString *, NSArray<NSString *> *> *results = [NSMutableDictionary dictionaryWithDictionary:streamedResults ?: @{}];
        if (rawDict) {
            NSUInteger songIndex = 0;
            for (NSString *trackKey in songs) {
                NSString *bareID = [trackKey hasPrefix:@"spotify:track:"] ? [trackKey substringFromIndex:@"spotify:track:".length] : trackKey;
                NSString *uriID = [@"spotify:track:" stringByAppendingString:bareID];
                id rawLines = rawDict[trackKey] ?: rawDict[bareID] ?: rawDict[uriID];
                if (!rawLines) {
                    for (NSString *k in rawDict) {
                        if ([k caseInsensitiveCompare:trackKey] == NSOrderedSame ||
                            [k caseInsensitiveCompare:bareID] == NSOrderedSame ||
                            [k caseInsensitiveCompare:uriID] == NSOrderedSame) {
                            rawLines = rawDict[k];
                            break;
                        }
                    }
                }
                if (!rawLines) {
                    rawLines = rawDict[@(songIndex).stringValue];
                }
                if ([rawLines isKindOfClass:NSDictionary.class]) {
                    if ([rawLines[@"lines"] isKindOfClass:NSArray.class]) rawLines = rawLines[@"lines"];
                    else if ([rawLines[@"translations"] isKindOfClass:NSArray.class]) rawLines = rawLines[@"translations"];
                }
                if ([rawLines isKindOfClass:NSArray.class]) {
                    NSArray<NSString *> *clean = SGAITextsIn(rawLines);
                    NSArray<NSString *> *expected = songs[trackKey];
                    if (expected && clean.count == expected.count) {
                        results[trackKey] = clean;
                        results[bareID] = clean;
                    }
                }
                songIndex++;
            }
        }
        
        NSUInteger answered = 0;
        for (NSString *trackKey in songs) {
            NSString *bareID = [trackKey hasPrefix:@"spotify:track:"] ? [trackKey substringFromIndex:@"spotify:track:".length] : trackKey;
            if (results[trackKey] || results[bareID]) answered++;
        }
        // Not a stop: a filter or a length limit is about the songs in this batch.
        BOOL everyBatch = !answered && (error || status != 200 || (!accumulatedText.length && !rawDict && !stopped));
        NSString *problem = nil;
        if (answered >= songs.count) {
        } else if (error || status != 200) {
            id root = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            problem = requestProblem(who, [root isKindOfClass:NSDictionary.class] ? root : nil, status, error);
        } else if (stopped) {
            problem = [NSString stringWithFormat:@"%@ stopped early", who];
        } else if (!answered) {
            problem = @"Could not read reply";
        } else {
            problem = [NSString stringWithFormat:@"%@ translated %lu of %lu songs", who, (unsigned long)answered, (unsigned long)songs.count];
        }
        
        SGLog(@"ai batch: %@ answered %lu of %lu songs into %@: %@", p->tag, (unsigned long)answered, (unsigned long)songs.count, languageTag, outcome(status, error));
        dispatch_async(dispatch_get_main_queue(), ^{
            done(results.count ? results : nil, problem, everyBatch);
        });
    });
}

#pragma mark - the rows

NSNotificationName const SGLyricsTranslationsDidChangeNotification = @"spotifyglass.lyricsTranslationsDidChange";

SGModRow *SGTranslateEverySongRow(void) {
    SGModRow *row = SGOptionRow(@"Translate any song", @"The lyrics' translate menu for songs that already read as your language",
                                SGKeyLyricsTranslateEverySong);
    row.changed = ^(BOOL on) {
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:nil];
    };
    return row;
}

// The provider, its key, server or model changed: an open lyrics menu names who gets the lyrics, so it is built again.
static void translatorChanged(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsTranslationsDidChangeNotification object:nil];
}

NSArray<SGModRow *> *SGOnDeviceTranslatorRows(void) {
    SGModRow *onDevice = SGSwitchRow(@"Translate on iPhone", @"Apple's Translate in the lyrics' translate menu", SGKeyLyricsTranslateOnDevice);
    SGModRow *intelligence = SGSwitchRow(@"Apple Intelligence", @"Apple Intelligence in the lyrics' translate menu", SGKeyLyricsAppleIntelligence);
    onDevice.changed = intelligence.changed = ^(BOOL on) { translatorChanged(); };
    return @[onDevice, intelligence];
}

void SGAIForgetKeys(void) {
    // One delete per provider's own service, every account in it (key and server), never another app's items.
    for (NSUInteger i = 0; i < kProviderCount; i++) SGKeychainForget(kProviders[i].service);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.lyrics.gemini.polled_ids"];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.lyrics.gemini.polled_names"];
    translatorChanged();
}

static void configure(UITextField *field, NSString *placeholder) {
    field.placeholder = placeholder;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
}

// A navigation stack of the mod's as a sheet on glass, at half height or, with `tall`, the whole of it.
static void presentSheet(UINavigationController *nav, BOOL tall) {
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    SGPresentDark(nav);
    SGGlassSheet(nav);
    UISheetPresentationController *sheet = nav.sheetPresentationController;
    sheet.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
    if (tall) sheet.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierLarge;
    sheet.prefersGrabberVisible = YES;
    [SGTopController() presentViewController:nav animated:YES completion:nil];
}

static void fetchGeminiModels(void);

// The key comes from the clipboard and is never shown: a text field showed it on screen, where a screenshot
// catches it, and a secure field made iOS offer to save it in Passwords, which syncs it through iCloud. An
// OpenAI-compatible provider's server is typed above. Says what leaves the phone, not only where the key stays:
// each song translated goes to the provider whole.
@interface SGKeyPage : SGModPage <UITextFieldDelegate>
- (instancetype)initWithProvider:(const SGAIProvider *)provider;
@end

@implementation SGKeyPage {
    const SGAIProvider *_provider;
    UITableViewCell *_serverCell;
    UITextField *_server;           // nil but for an OpenAI-compatible provider
    NSString *_problem, *_advice;   // why the last tap did nothing, _advice in the app language already
    BOOL _usable;
}

- (instancetype)initWithProvider:(const SGAIProvider *)provider {
    NSString *title = [NSString stringWithFormat:SGL(@"%@ API key"), provider->name];
    if (!(self = [super initWithTitle:title intro:provider->keyNote sections:@[] footer:nil])) return nil;
    _provider = provider;
    if (isOpenAI(provider)) [self makeServerCell];
    _usable = [self serverUsable];
    [self replaceSettingsSections:[self sections]];
    return self;
}

- (void)makeServerCell {
    _serverCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    _serverCell.backgroundColor = SGCardBackground();
    _serverCell.selectionStyle = UITableViewCellSelectionStyleNone;
    UITextField *field = [UITextField new];
    configure(field, kOpenAIDefaultURL);
    field.text = storedSecret(_provider, kServerAccount);
    field.font = SGTitleFont();
    field.adjustsFontForContentSizeCategory = YES;
    field.keyboardType = UIKeyboardTypeURL;
    field.textContentType = UITextContentTypeURL;
    field.returnKeyType = UIReturnKeyDone;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.accessibilityLabel = SGL(@"Server URL");
    field.delegate = self;
    [field addTarget:self action:@selector(serverEdited) forControlEvents:UIControlEventEditingChanged];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *content = _serverCell.contentView;
    [content addSubview:field];
    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [field.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [field.topAnchor constraintEqualToAnchor:content.topAnchor],
        [field.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [field.heightAnchor constraintGreaterThanOrEqualToConstant:44],
    ]];
    _server = field;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [field resignFirstResponder];
    return YES;
}

- (BOOL)serverUsable {
    return !_server.text.length || SGAIServerIn(_server.text);
}

- (void)serverEdited {
    BOOL usable = [self serverUsable];
    if (usable == _usable) return;
    _usable = usable;
    [self rebuild];
}

// The server's field stays as it is drawn, with its keyboard.
- (void)rebuild {
    [self replaceSettingsSections:[self sections] keeping:_server ? 1 : 0];
}

- (NSArray<SGModSection *> *)sections {
    __weak SGKeyPage *weakSelf = self;
    BOOL stored = storedSecret(_provider, kKeyAccount) != nil;
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];
    if (_server) {
        UITableViewCell *cell = _serverCell;
        SGModRow *row = [SGModRow new];
        row.title = @"Server URL";
        row.cell = ^UITableViewCell *(UITableView *table) { return cell; };
        [sections addObject:SGSection(@"Server URL", @[row])];
    }
    if (_problem) {
        SGModRow *row = SGWarningRow(_problem, _advice, nil);
        row.subtitleTranslated = YES;
        [sections addObject:SGSection(nil, @[row])];
    }
    NSMutableArray<SGModRow *> *actions = [NSMutableArray arrayWithObject:SGActionRow(@"Paste Key", nil, ^{ [weakSelf paste]; })];
    if (_server && stored) [actions addObject:SGActionRow(@"Save Server", nil, ^{ [weakSelf keepServer]; })];
    for (SGModRow *row in actions) row.lacks = ^BOOL {
        SGKeyPage *page = weakSelf;
        return page && !page->_usable;
    };
    NSString *how = stored ? @"A key is saved. To replace it, copy the new key, then tap Paste Key." : @"Copy the key, then tap Paste Key.";
    [sections addObject:SGNotedSection(nil, actions, how)];
    if (stored) [sections addObject:SGSection(nil, @[SGEraseRow(@"Remove", nil, ^{ [weakSelf askToRemove]; })])];
    return sections;
}

- (void)show:(NSString *)problem advice:(NSString *)advice {
    _problem = problem;
    _advice = advice;
    [self rebuild];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, [NSString stringWithFormat:@"%@. %@", SGL(problem), advice]);
}

- (OSStatus)saveServer {
    if (!_server) return errSecSuccess;
    NSString *url = SGAIServerIn(_server.text);
    return storeSecret(_provider, kServerAccount, [url isEqualToString:kOpenAIDefaultURL] ? nil : url);
}

- (void)paste {
    // A key copied with the quotes around it, as from a code sample, is turned down as it stands.
    NSMutableCharacterSet *around = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
    [around addCharactersInString:@"\"'“”‘’"];
    UIPasteboard *board = UIPasteboard.generalPasteboard;
    NSString *key = [board.string stringByTrimmingCharactersInSet:around];
    if (!key.length || [key rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) {
        // Refused at iOS's paste prompt, the text reads as nil while the clipboard still says it has some.
        if (!key && board.hasStrings) [self show:@"The key was not pasted" advice:SGL(@"iOS did not let Spotify read the clipboard. Tap Paste Key again, then Allow Paste.")];
        else [self show:@"No key on the clipboard" advice:SGL(@"Copy the API key, then tap Paste Key again.")];
        return;
    }
    OSStatus status = [self saveServer];
    if (status == errSecSuccess) status = storeSecret(_provider, kKeyAccount, key);
    if (status != errSecSuccess) {
        [self show:@"The key was not saved" advice:[NSString stringWithFormat:SGL(@"iOS could not keep it (error %d). It is still on the clipboard."), (int)status]];
        return;
    }
    if ([_provider->tag isEqualToString:@"gemini"]) fetchGeminiModels();

    // Left on the clipboard, Universal Clipboard would hand the key on to the user's other devices.
    board.items = @[];
    translatorChanged();
    [self close];
}

- (void)keepServer {
    [self saveServer];
    translatorChanged();
    [self close];
}

- (void)askToRemove {
    __weak SGKeyPage *weakSelf = self;
    SGAskToErase(SGL(@"Remove the Saved Key?"), SGL(@"Vitrine deletes it from this iPhone, along with a server URL you set for it."), SGL(@"Remove"), ^{ [weakSelf remove]; });
}

- (void)remove {
    storeSecret(_provider, kKeyAccount, nil);
    storeSecret(_provider, kServerAccount, nil);
    if ([_provider->tag isEqualToString:@"gemini"]) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.lyrics.gemini.polled_ids"];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"spotifyglass.lyrics.gemini.polled_names"];
    }
    translatorChanged();
    [self close];
}

@end

// Over whatever is on screen, so it opens from outside Mod Settings too.
static void askForKey(const SGAIProvider *p) {
    SGKeyPage *page = [[SGKeyPage alloc] initWithProvider:p];
    presentSheet([[UINavigationController alloc] initWithRootViewController:page], isOpenAI(p));
}

static NSInteger geminiModelWeightRank(NSString *modelID) {
    static NSArray<NSString *> *ordered;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Helium first as the newest GA model (not benchmarked on lyrics yet). Then, from live lyric benchmarks:
        // 4 Hydrogen leads idiom/poetic nuance (30/30 lines, free-tier compatible); 3 Flash Preview closely follows
        // on idioms; 3.6 Flash is the fastest reliable GA Flash (30/30 in ~2.2s); then 3.5 Flash, Lite, and stalling models.
        ordered = @[
            @"gemini-helium",
            @"gemini-4-hydrogen",
            @"gemini-3-flash-preview",
            @"gemini-3.6-flash",
            @"gemini-3.5-flash",
            @"gemini-3.5-flash-lite",
            @"gemini-3.1-flash-lite",
            @"gemini-3.1-flash-lite-preview",
            @"gemini-flash-lite-latest",
            @"gemini-3.7-flash",
            @"gemini-flash-latest"
        ];
    });
    NSString *lower = modelID.lowercaseString;
    NSUInteger idx = [ordered indexOfObject:lower];
    if (idx != NSNotFound) return (NSInteger)idx;
    BOOL isLite = [lower containsString:@"lite"];
    BOOL isPreview = [lower containsString:@"preview"];
    if (!isLite && !isPreview) return 100;
    if (isLite && !isPreview) return 200;
    if (!isLite && isPreview) return 300;
    return 400;
}

static void processFetchedGeminiModels(NSArray *models, const SGAIProvider *p) {
    NSMutableArray<NSDictionary *> *pairs = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSDictionary *m in models) {
        if (![m isKindOfClass:NSDictionary.class]) continue;
        NSArray *methods = m[@"supportedGenerationMethods"];
        if (![methods isKindOfClass:NSArray.class] || ![methods containsObject:@"generateContent"]) continue;
        NSString *name = m[@"name"];
        if (![name isKindOfClass:NSString.class]) continue;
        if ([name hasPrefix:@"models/"]) name = [name substringFromIndex:7];
        if ([seen containsObject:name]) continue;
        [seen addObject:name];
        NSString *lower = name.lowercaseString;
        if (![lower containsString:@"flash"] && ![lower containsString:@"hydrogen"] && ![lower containsString:@"helium"]) continue;
        if ([lower containsString:@"tts"] || [lower containsString:@"image"] || [lower containsString:@"banana"] ||
            [lower containsString:@"audio"] || [lower containsString:@"omni"] || [lower containsString:@"transcribe"] ||
            [lower containsString:@"realtime"]) continue;
        // Hide defunct (404) models permanently unavailable to users:
        if ([lower containsString:@"2.5"]) continue;
        // model() puts a stored 3.8 Flash back to the default, so a pick of it would not hold: it is not offered.
        if ([name isEqualToString:@"gemini-3.8-flash"]) continue;
        id rawDisp = m[@"displayName"];
        NSString *disp = [rawDisp isKindOfClass:NSString.class] && ((NSString *)rawDisp).length ? rawDisp : name;
        [pairs addObject:@{@"id": name, @"name": disp}];
    }
    [pairs sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger rankA = geminiModelWeightRank(a[@"id"]);
        NSInteger rankB = geminiModelWeightRank(b[@"id"]);
        if (rankA != rankB) return rankA < rankB ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"id"] compare:b[@"id"]];
    }];
    NSMutableArray<NSString *> *discoveredIDs = [NSMutableArray arrayWithCapacity:pairs.count];
    NSMutableArray<NSString *> *discoveredNames = [NSMutableArray arrayWithCapacity:pairs.count];
    for (NSDictionary *pair in pairs) {
        [discoveredIDs addObject:pair[@"id"]];
        [discoveredNames addObject:pair[@"name"]];
    }
    if (!discoveredIDs.count) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!storedSecret(p, kKeyAccount).length) return;
        NSArray *oldIDs = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"spotifyglass.lyrics.gemini.polled_ids"];
        NSArray *oldNames = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"spotifyglass.lyrics.gemini.polled_names"];
        if ([discoveredIDs isEqualToArray:oldIDs] && [discoveredNames isEqualToArray:oldNames]) {
            return;
        }
        [NSUserDefaults.standardUserDefaults setObject:discoveredIDs forKey:@"spotifyglass.lyrics.gemini.polled_ids"];
        [NSUserDefaults.standardUserDefaults setObject:discoveredNames forKey:@"spotifyglass.lyrics.gemini.polled_names"];
        UIViewController *top = SGTopController();
        if ([top isKindOfClass:UITableViewController.class]) {
            [((UITableViewController *)top).tableView reloadData];
        }
        translatorChanged();
    });
}

static void fetchGeminiModelsPage(NSString *key, NSString *pageToken, NSUInteger page, NSMutableArray *allModels, void (^finish)(BOOL)) {
    NSURLComponents *components = [NSURLComponents componentsWithString:@"https://generativelanguage.googleapis.com/v1beta/models"];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray arrayWithObject:[NSURLQueryItem queryItemWithName:@"pageSize" value:@"50"]];
    if (pageToken.length) {
        [items addObject:[NSURLQueryItem queryItemWithName:@"pageToken" value:pageToken]];
    }
    components.queryItems = items;
    NSURL *url = components.URL;
    if (!url) {
        finish(NO);
        return;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:key forHTTPHeaderField:@"x-goog-api-key"];
    req.timeoutInterval = 8.0;

    [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!data || error) {
            finish(NO);
            return;
        }
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (status != 200) {
            finish(NO);
            return;
        }
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![json isKindOfClass:NSDictionary.class]) {
            finish(NO);
            return;
        }
        NSArray *models = json[@"models"];
        if ([models isKindOfClass:NSArray.class]) {
            [allModels addObjectsFromArray:models];
        }
        NSString *nextToken = json[@"nextPageToken"];
        if ([nextToken isKindOfClass:NSString.class] && nextToken.length > 0 && page < 10) {
            fetchGeminiModelsPage(key, nextToken, page + 1, allModels, finish);
            return;
        }
        finish(YES);
    }] resume];
}

static void fetchGeminiModels(void) {
    const SGAIProvider *p = providerFor(@"gemini");
    if (!p) return;
    NSString *key = storedSecret(p, kKeyAccount);
    if (!key.length) return;
    static NSUInteger fetchGen = 0;
    NSUInteger gen = ++fetchGen;

    NSMutableArray *allModels = [NSMutableArray array];
    void (^finish)(BOOL) = ^(BOOL success) {
        if (!success) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gen != fetchGen) return;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                processFetchedGeminiModels(allModels, p);
            });
        });
    };
    fetchGeminiModelsPage(key, nil, 1, allModels, finish);
}

static void askForModel(const SGAIProvider *p) {
    NSString *example = p->models[1] ?: p->models[0] ?: SGL(@"gpt-6-astra, or a model your server lists");
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:SGL(@"%@ Model"), p->name]
        message:[NSString stringWithFormat:SGL(@"A model id, such as %@."), example] preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *weakAlert = alert;
    UIAlertAction *save = [UIAlertAction actionWithTitle:SGL(@"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *modelID = modelIDIn(weakAlert.textFields.firstObject.text, p);
        if (modelID) [NSUserDefaults.standardUserDefaults setObject:modelID forKey:modelKey(p)];
        translatorChanged();
    }];
    save.enabled = NO;
    __weak UIAlertAction *weakSave = save;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        configure(field, p->models[0] ?: SGL(@"Model id"));
        field.text = storedString(modelKey(p));
        __weak UITextField *weakField = field;
        [field addAction:[UIAction actionWithHandler:^(UIAction *action) { weakSave.enabled = modelIDIn(weakField.text, p) != nil; }]
        forControlEvents:UIControlEventEditingChanged];
    }];
    [alert addAction:save];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

// The models to pick from and their names: Google's as last fetched, else the ones above. The default is marked here and
// not in what is stored, and heads the list when Google's was fetched before that model came out.
static void modelsOf(const SGAIProvider *p, NSArray<NSString *> **ids, NSArray<NSString *> **names) {
    static NSString *const kMark = @" (Recommended)";
    NSMutableArray<NSString *> *allIDs = [NSMutableArray array], *allNames = [NSMutableArray array];
    if ([p->tag isEqualToString:@"gemini"]) {
        NSArray<NSString *> *fetchedIDs = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"spotifyglass.lyrics.gemini.polled_ids"];
        NSArray<NSString *> *fetchedNames = [NSUserDefaults.standardUserDefaults stringArrayForKey:@"spotifyglass.lyrics.gemini.polled_names"];
        if (fetchedIDs.count == fetchedNames.count) for (NSUInteger i = 0; i < fetchedIDs.count; i++) {
            NSString *name = [fetchedNames[i] stringByReplacingOccurrencesOfString:kMark withString:@""];   // stored with it before
            [allIDs addObject:fetchedIDs[i]];
            [allNames addObject:[fetchedIDs[i] isEqualToString:p->models[0]] ? [name stringByAppendingString:kMark] : name];
        }
        if (allIDs.count && ![allIDs containsObject:p->models[0]]) {
            [allIDs insertObject:p->models[0] atIndex:0];
            [allNames insertObject:[NSString stringWithFormat:@"%@ %@", p->name, p->modelNames[0]] atIndex:0];
        }
    }
    if (!allIDs.count) for (NSUInteger i = 0; i < 4 && p->models[i]; i++) {
        [allIDs addObject:p->models[i]];
        [allNames addObject:p->modelNames[i]];
    }
    // The names are Google's and stay; the mark is Vitrine's.
    for (NSUInteger i = 0; i < allNames.count; i++) allNames[i] = [allNames[i] stringByReplacingOccurrencesOfString:kMark withString:SGL(kMark)];
    *ids = allIDs;
    *names = allNames;
}

static NSArray<NSString *> *modelMenu(const SGAIProvider *p) {
    NSArray<NSString *> *ids, *names;
    modelsOf(p, &ids, &names);
    return [names arrayByAddingObject:@"Other…"];
}

// The prompt in a sheet: the checkmark stores it, Reset to default in the ⋯ menu puts Vitrine's back in the field. Stored equal to the
// default, or empty, it is removed, so a later change to the default reaches it.
@interface SGPromptEditor : UIViewController
- (instancetype)initWithBatch:(BOOL)batch;
@end

@implementation SGPromptEditor {
    UITextView *_text;
    BOOL _batch;
}

- (instancetype)initWithBatch:(BOOL)batch {
    if (!(self = [super init])) return nil;
    _batch = batch;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = SGL(_batch ? @"Batch prompt" : @"Translation prompt");
    self.view.backgroundColor = SGOnGlassSheet(self) ? UIColor.clearColor : UIColor.systemGroupedBackgroundColor;
    _text = [UITextView new];
    _text.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _text.adjustsFontForContentSizeCategory = YES;
    _text.backgroundColor = UIColor.clearColor;
    _text.textContainerInset = UIEdgeInsetsMake(16, 16, 16, 16);
    _text.alwaysBounceVertical = YES;
    _text.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _text.text = _batch ? SGLyricsBatchPromptTemplate() : promptTemplate();
    _text.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_text];
    UILabel *note = [UILabel new];
    note.text = SGL(_batch ? @"For multi-song batch translations. {language} and {count} are filled in for each batch; "
                         @"the songs' lines follow as a JSON object mapping track IDs to arrays of lines."
                       : @"For every AI translator. {language} and {count} are filled in for each song; the translator is then "
                         @"told the shape of its answer, and the song's lines follow as a JSON array.");
    note.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    note.adjustsFontForContentSizeCategory = YES;
    note.textColor = [UIColor colorWithWhite:1 alpha:0.85];   // the sheet is dark, and secondary gray fades into its glass
    note.numberOfLines = 0;
    note.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:note];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [note.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [note.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [note.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
        [_text.topAnchor constraintEqualToAnchor:note.bottomAnchor constant:4],
        [_text.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [_text.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [_text.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
    ]];
    UIBarButtonItem *close = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    self.navigationItem.leftBarButtonItem = close;
    // Plain: Spotify's white tint fills a Done item's glass and hides its glyph.
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"checkmark"] style:UIBarButtonItemStylePlain target:self action:@selector(save)];
    done.accessibilityLabel = SGL(@"Save");
    // One menu beside it: two words more in the bar would leave the title no room.
    self.navigationItem.rightBarButtonItems = @[done, [self moreItem]];
}

// Reset to default and, for the song prompt, its styles, each filling the field with its text for the user to save or
// edit further. Built as the menu opens, so the style the field reads as now is the one checked.
- (UIBarButtonItem *)moreItem {
    __weak SGPromptEditor *weakSelf = self;
    UIAction *reset = [UIAction actionWithTitle:SGL(@"Reset to Default") image:[UIImage systemImageNamed:@"arrow.counterclockwise"] identifier:nil
                                        handler:^(UIAction *action) { [weakSelf reset]; }];
    UIDeferredMenuElement *styles = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        SGPromptEditor *editor = weakSelf;
        if (!editor) {
            completion(@[]);
            return;
        }
        NSString *current = [editor->_text.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
        for (NSUInteger i = 0; i < sizeof(kPromptStyles) / sizeof(kPromptStyles[0]); i++) {
            NSString *text = kPromptStyleTexts[i];
            UIAction *item = [UIAction actionWithTitle:SGL(kPromptStyles[i]) image:nil identifier:nil handler:^(UIAction *action) {
                SGPromptEditor *strong = weakSelf;
                if (strong) strong->_text.text = text;
            }];
            item.state = [current isEqualToString:text] ? UIMenuElementStateOn : UIMenuElementStateOff;
            [items addObject:item];
        }
        completion(items);
    }];
    UIMenu *style = [UIMenu menuWithTitle:SGL(@"Style") image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[styles]];
    UIBarButtonItem *more = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis"] menu:[UIMenu menuWithChildren:_batch ? @[reset] : @[style, reset]]];
    more.accessibilityLabel = SGL(@"More");
    return more;
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)reset {
    _text.text = _batch ? kDefaultBatchPrompt : kDefaultPrompt;
}

- (void)save {
    NSString *prompt = [_text.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *def = _batch ? kDefaultBatchPrompt : kDefaultPrompt;
    NSString *key = _batch ? SGKeyLyricsBatchPrompt : SGKeyAIPrompt;
    if (!prompt.length || [prompt isEqualToString:def]) [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
    else [NSUserDefaults.standardUserDefaults setObject:prompt forKey:key];
    SGLog(@"ai: %@ prompt %@", _batch ? @"batch" : @"", storedString(key) ? [@"edited, " stringByAppendingString:fingerprint(prompt)] : @"default");
    [self close];
}
@end

static SGModRow *modelRow(const SGAIProvider *p) {
    SGModRow *models = SGMenuRow(@"Model", modelMenu(p), ^NSString *{
        NSString *current = model(p);
        NSArray<NSString *> *ids, *names;
        modelsOf(p, &ids, &names);
        NSUInteger at = current ? [ids indexOfObject:current] : NSNotFound;
        if (at != NSNotFound) return names[at];
        return current ?: @"Not set";
    }, nil);
    __weak SGModRow *weakModels = models;
    models.chosen = ^(NSInteger index) {
        NSArray<NSString *> *menu = weakModels.menu;
        if (index >= (NSInteger)menu.count - 1) {   // Other…, always last
            askForModel(p);
            return;
        }
        // By the name picked, not its place: the menu can be older than the list fetched from Google, or newer.
        NSString *name = menu[(NSUInteger)index], *picked = nil;
        NSArray<NSString *> *ids, *names;
        modelsOf(p, &ids, &names);
        // Its place first, for two models of one name.
        NSUInteger at = (NSUInteger)index < names.count && [names[(NSUInteger)index] isEqualToString:name] ? (NSUInteger)index : [names indexOfObject:name];
        if (at < ids.count) picked = ids[at];
        for (NSUInteger i = 0; !picked && i < 4 && p->models[i]; i++) {
            if ([p->modelNames[i] isEqualToString:name]) picked = p->models[i];
        }
        if (!picked) return;
        if ([picked isEqualToString:p->models[0]]) [NSUserDefaults.standardUserDefaults removeObjectForKey:modelKey(p)];
        else [NSUserDefaults.standardUserDefaults setObject:picked forKey:modelKey(p)];
        translatorChanged();
    };
    if ([p->tag isEqualToString:@"gemini"]) {
        // Models come and go at Google: asked again once a launch, not only when the key is pasted. The answer shows the next
        // time the page opens.
        static dispatch_once_t once;
        dispatch_once(&once, ^{ fetchGeminiModels(); });
    }
    return models;
}

static SGModRow *keyRow(const SGAIProvider *p) {
    return SGWithStyle(SGStatActionRow(p->name, isOpenAI(p) ? @"Any server that speaks OpenAI's API" : nil, ^NSString *{
        if (!storedSecret(p, kKeyAccount)) return @"Add key";
        return isOpenAI(p) && !serverHost() ? @"Server not usable" : @"Key saved";
    }, ^{ askForKey(p); }), SGActionStyleEdit);
}

static SGModRow *thinkingRow(void) {
    // Low first: 3.8 Flash refuses minimal.
    NSArray<NSString *> *thinkingLevels = @[@"Low", @"Medium", @"High"];
    return SGMenuRow(@"Thinking", thinkingLevels, ^NSString *{
        return geminiThinkingLevel().capitalizedString;
    }, ^(NSInteger index) {
        if (index == 0) [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyAIThinking];
        else [NSUserDefaults.standardUserDefaults setObject:thinkingLevels[index].lowercaseString forKey:SGKeyAIThinking];
        translatorChanged();
    });
}

SGModRow *SGAITimeoutRow(void) {
    NSArray<NSNumber *> *timeoutSeconds = @[@30, @60, @90, @(kDefaultAITimeout), @180, @240, @300];
    NSMutableArray<NSString *> *timeouts = [NSMutableArray array];
    for (NSNumber *seconds in timeoutSeconds) [timeouts addObject:[NSString stringWithFormat:SGL(@"%ld s"), (long)seconds.integerValue]];
    return SGFormerly(SGMenuRow(@"Wait for an answer", timeouts, ^NSString *{
        return [NSString stringWithFormat:SGL(@"%ld s"), (long)aiTimeout()];
    }, ^(NSInteger index) {
        NSInteger seconds = timeoutSeconds[index].integerValue;
        if (seconds == kDefaultAITimeout) [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyAITimeout];
        else [NSUserDefaults.standardUserDefaults setInteger:seconds forKey:SGKeyAITimeout];
    }), @"Timeout");
}

NSArray<SGModSection *> *SGAIKeySections(BOOL translators) {
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];
    NSMutableArray<SGModRow *> *machines = [NSMutableArray array];
    for (NSUInteger i = 0; i < kProviderCount; i++) {
        const SGAIProvider *p = &kProviders[i];
        if (isMachine(p)) [machines addObject:keyRow(p)];
        else {
            SGModSection *section = SGSection(sections.count ? nil : @"AI", [p->tag isEqualToString:@"gemini"] ? @[keyRow(p), modelRow(p), thinkingRow()] : @[keyRow(p), modelRow(p)]);
            section.searchTitle = p->name;   // or a search reads "Model" once for each provider
            [sections addObject:section];
        }
    }
    if (translators) [sections addObject:SGSection(@"Translation", machines)];
    return sections;
}

static BOOL anyKey(void) {
    for (NSUInteger i = 0; i < kProviderCount; i++) if (storedSecret(&kProviders[i], kKeyAccount)) return YES;
    return NO;
}

NSArray<SGModRow *> *SGAITranslatorRows(void) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSUInteger i = 0; i < kProviderCount; i++) [names addObject:kProviders[i].name];
    // A machine translator has no prompt, so its rows go while one is chosen.
    BOOL (^aiChosen)(void) = ^{ return (BOOL)!isMachine(chosen()); };
    SGModRow *provider = SGMenuRow(@"Translator", names, ^NSString *{ return chosen()->name; }, ^(NSInteger index) {
        if (index == 0) [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyAITranslator];
        else [NSUserDefaults.standardUserDefaults setObject:kProviders[index].tag forKey:SGKeyAITranslator];
        SGLog(@"ai: translator %@", chosen()->tag);
        translatorChanged();
    });
    SGModRow *prompt = SGStatActionRow(@"Translation prompt", @"What the AI translator is told to do with a song's lines",
                                       ^NSString *{ return storedString(SGKeyAIPrompt) ? @"Edited" : @"Default"; }, ^{
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[SGPromptEditor new]];
        presentSheet(nav, NO);
    });
    prompt.visible = aiChosen;
    prompt.actionStyle = SGActionStyleEdit;
    NSArray<NSNumber *> *batchSizes = @[@10, @20, @30, @40, @50, @0];
    NSArray<NSString *> *batchSizeOptions = @[@"10 songs", @"20 songs", @"30 songs", @"40 songs", @"50 songs", @"All at once"];
    SGModRow *batchSizeRow = SGMenuRow(@"Songs per batch", batchSizeOptions, ^NSString *{
        NSUInteger idx = [batchSizes indexOfObject:@(SGLyricsBatchSize())];
        return batchSizeOptions[idx != NSNotFound ? idx : 1];
    }, ^(NSInteger index) {
        NSUInteger size = batchSizes[index].unsignedIntegerValue;
        if (size == 20) [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyLyricsBatchSize];
        else [NSUserDefaults.standardUserDefaults setInteger:size forKey:SGKeyLyricsBatchSize];
    });
    // A machine translator takes the songs one at a time, with no prompt.
    batchSizeRow.visible = aiChosen;
    SGModRow *batchPromptRow = SGStatActionRow(@"Batch prompt", @"Prompt used when translating multiple songs at once",
                                               ^NSString *{ return storedString(SGKeyLyricsBatchPrompt) ? @"Edited" : @"Default"; }, ^{
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[SGPromptEditor alloc] initWithBatch:YES]];
        presentSheet(nav, NO);
    });
    batchPromptRow.visible = aiChosen;
    batchPromptRow.actionStyle = SGActionStyleEdit;
    SGModRow *skipSavedRow = SGSwitchRow(@"Skip saved translations", @"Skip songs that already have a saved translation", SGKeyLyricsBatchSkipSaved);
    NSArray<SGModRow *> *keyed = @[provider, prompt, batchSizeRow, batchPromptRow];
    // Any key will do: with one, a translator that has it can be picked.
    for (SGModRow *row in keyed) row.lacks = ^BOOL { return !anyKey(); };
    // The iPhone's own translators need no key, and they skip saved songs too.
    return [keyed arrayByAddingObject:skipSavedRow];
}
