// A song's lines translated into any language on the user's own API key, at a tap in the lyrics' corner menu: by an
// AI translator (Gemini, an OpenAI-compatible server, or Anthropic) or a machine translator (DeepL, Google Cloud
// Translation), which takes the lines without a model or prompt. Each key lives in the Keychain, not in the
// settings, so a settings export never carries it. Only the lyrics' text and the language go out, to the chosen
// provider.
#import <UIKit/UIKit.h>

@class SGKaraokeLine, SGModRow, SGModSection;

// Posted on the main thread when the saved translations are deleted, an album or playlist was translated or Translate
// any song changes, and with a track's id as its object when a lyrics page saved that song's translation: the lyrics
// page syncs its song again and redraws.
extern NSNotificationName const SGLyricsTranslationsDidChangeNotification;

// On: the translate menu is offered for every song, not only those found in another language.
#define SGKeyLyricsTranslateEverySong @"spotifyglass.lyrics.translateEverySong"
SGModRow *SGTranslateEverySongRow(void);

// Off: the translate menu leaves out Apple's Translate, or Apple Intelligence. Both on until switched off.
#define SGKeyLyricsTranslateOnDevice @"spotifyglass.lyrics.translateOnDevice"
#define SGKeyLyricsAppleIntelligence @"spotifyglass.lyrics.appleIntelligence"
NSArray<SGModRow *> *SGOnDeviceTranslatorRows(void);

// The translator: a provider's id (gemini, openai, anthropic, deepl, google; unset: gemini), the prompt every AI
// provider gets (unset: Vitrine's), and per AI provider spotifyglass.lyrics.<id>.model. An OpenAI-compatible server
// (unset: OpenAI's) is kept in the Keychain beside its key, not here. All read at each translation.
#define SGKeyAITranslator @"spotifyglass.lyrics.ai"
#define SGKeyAIPrompt @"spotifyglass.lyrics.prompt"
// Gemini's thinking level (unset: low) and the request timeout in seconds for every provider (unset: 120).
#define SGKeyAIThinking @"spotifyglass.lyrics.gemini.thinking"
#define SGKeyAITimeout @"spotifyglass.lyrics.ai.timeout"
#define SGKeyLyricsBatchPrompt @"spotifyglass.lyrics.batch.prompt"
#define SGKeyLyricsBatchSize @"spotifyglass.lyrics.batch.size"
#define SGKeyLyricsBatchSkipSaved @"spotifyglass.lyrics.batch.skip_saved"

NSString *SGLyricsBatchPromptTemplate(void);
NSUInteger SGLyricsBatchSize(void);
// The most songs to send in one request: the setting's, or fewer when the provider's reply would be cut. NSUIntegerMax for all.
NSUInteger SGLyricsBatchRequestSize(void);
BOOL SGLyricsBatchSkipSaved(void);

// Who made a translation: an AI provider's id with its model, or one of the two on the iPhone. A translation
// saved before sources were kept has neither, and reads as unknown.
#define SGTranslatedOnDevice @"translate"
#define SGTranslatedByAppleIntelligence @"intelligence"
// The SF Symbol of a translation. Before iOS 17.4 there is no "translate", and UIKit draws nothing for a name it lacks.
static inline NSString *SGTranslateSymbol(void) {
    if (@available(iOS 17.4, *)) return @"translate";
    return @"character.bubble";
}
@interface SGTranslationSource : NSObject
@property (nonatomic, copy, readonly) NSString *by, *model;
@property (nonatomic, readonly) NSDate *made;   // nil: not known
+ (instancetype)by:(NSString *)by model:(NSString *)model made:(NSDate *)made;
@property (nonatomic, readonly) NSString *name;   // "Gemini (gemini-3.6-flash)", "Translate on iPhone", "Unknown"
@property (nonatomic, readonly) BOOL deletable;   // made by an AI provider, or by no one known
@end

// The chosen provider has its key, a model unless it is a machine translator and, for an OpenAI-compatible one, a
// usable server URL.
BOOL SGAITranslatorReady(void);
// Removes every provider's key and the OpenAI-compatible server from the Keychain (Mod > Clear Keychain).
void SGAIForgetKeys(void);
// The menu item's words: "Gemini", "Anthropic", or an OpenAI-compatible server's model; and who gets the lyrics.
NSString *SGAITranslatorName(void);
NSString *SGAITranslatorRecipient(void);
// The provider and model a translation asked now is made by.
SGTranslationSource *SGAITranslatorSource(void);

// One translation per line, in order, or nil and a message to show. Main queue. The same song in the
// same language, provider, model and prompt is asked once a launch.
void SGLyricsTranslateWithAI(NSString *trackID, NSArray<SGKaraokeLine *> *lines, NSString *languageTag,
                             void (^done)(NSArray<NSString *> *translations, NSString *error));
// Multiple songs translated in one prompt, keyed by track URI (or ID). Streams live phase ("Thinking…",
// "Writing") and per-song completions as each song's array closes in the SSE stream. A machine translator takes
// the songs one after another instead, each to onSong as it is done. Main queue. Results and an error come together when
// some songs are missing from the answer. `everyBatch`: the failure is not about these songs (the network, the status, an
// empty answer), so the next batch would fail too.
void SGLyricsTranslateBatchWithAI(NSDictionary<NSString *, NSArray<NSString *> *> *songs, NSString *languageTag,
                                  void (^onPhase)(NSString *phase),
                                  void (^onSong)(NSString *trackKey, NSArray<NSString *> *lines),
                                  void (^done)(NSDictionary<NSString *, NSArray<NSString *> *> *results, NSString *error, BOOL everyBatch));
// The songs of a batch's answer by the key the model gave them, or by their place in a list without usable keys.
NSDictionary *SGAIBatchSongsIn(NSString *text);
// A model's lines, with "" for one that is no text (null for a line it left alone).
NSArray<NSString *> *SGAITextsIn(NSArray *lines);
// Forgets the song's answers kept for the launch, so it is asked again; a nil track forgets every song's.
void SGLyricsForgetAITranslation(NSString *trackID, NSString *languageTag);

// A title describing why a translation failed, for an alert or a notice.
NSString *SGLyricsErrorTitle(NSString *error);

// "“Title” by Artist" for a track the player or the local files know, for a translator's instructions; else nil.
NSString *SGLyricsSongName(NSString *trackID);

// The language a translation is asked in: the Lyrics page's, else the phone's own.
NSString *SGLyricsTranslationTarget(void);

// The request a provider is sent, plain being the one without the optional fields some models turn down.
// nil for an unknown provider or a server URL that is not usable.
NSURLRequest *SGAITranslationRequest(NSString *provider, NSString *model, NSString *prompt, NSString *key, BOOL plain);
// An OpenAI-compatible server URL as typed: nil when it is not http(s) with a host or could carry a secret.
NSString *SGAIServerIn(NSString *text);
// A provider's reply read: one translation per line when it has exactly `count`, else nil and in `problem`
// why not (the key, the limit, a filter, a refusal, a length stop, a line count that does not match).
NSArray<NSString *> *SGAITranslationsIn(NSString *provider, id root, NSInteger status, NSError *error, NSUInteger count, NSString **problem);

// The Lyrics page's rows: the provider, and for an AI provider the prompts.
NSArray<SGModRow *> *SGAITranslatorRows(void);
// The API keys page's: each provider's key (and server) with its model, the machine translators' only with `translators`,
// and how long any of them may take.
NSArray<SGModSection *> *SGAIKeySections(BOOL translators);
SGModRow *SGAITimeoutRow(void);

// The AI providers for anything else that asks one (Vitrine DJ), by id: all but the machine translators. The problem is a
// sentence for the user while the provider has no key, model or usable server, nil when it can be asked.
NSArray<NSString *> *SGAIListProviders(void);
NSString *SGAIProviderName(NSString *tag);
NSString *SGAIProviderProblem(NSString *tag);
// `prompt` answered as a list of at most `count` strings, `things` naming what they are ("songs"), or nil and a sentence
// for the user. Neither the prompt nor the answer is logged. `done` runs on the main queue.
void SGAIAskForList(NSString *tag, NSString *prompt, NSUInteger count, NSString *things, void (^done)(NSArray<NSString *> *list, NSString *error));

// On the iPhone itself (OnDeviceTranslation.swift): Apple's Translate, with both languages downloaded in the
// Translate app, and Apple Intelligence's model. Each gives one translation per line ("" for a line with no
// words), or nil and a message to show, on the main queue.
@interface SGOnDeviceTranslation : NSObject
@property (class, readonly) BOOL translationAvailable;
+ (BOOL)appleIntelligenceAvailable:(NSString *)languageTag;
+ (void)openTranslateSettings;
+ (void)translate:(NSArray<NSString *> *)lines to:(NSString *)languageTag from:(UIView *)view done:(void (^)(NSArray<NSString *> *lines, NSString *error))done;
// Apple Intelligence works through the song a batch at a time: `progress` gets the lines so far, "" for the rest.
+ (void)translateWithAppleIntelligence:(NSArray<NSString *> *)lines to:(NSString *)languageTag song:(NSString *)song
                              progress:(void (^)(NSArray<NSString *> *lines))progress
                                  done:(void (^)(NSArray<NSString *> *lines, NSString *error))done;
@end

// SavedTranslations.m: a song's translations kept on disk by track and language, matched to lines by their text,
// with who made them and when. The saved ones are the truth for translations made here: syncing fills the lines
// with no translation from them, and takes a made translation off a line that has none saved (after Delete).
// Syncing gives the saved file's source, nil when none of its lines shows; saving gives the new one. Main thread.
SGTranslationSource *SGLyricsSyncSavedTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines);
// The same in SGLyricsTranslationTarget's language, for a reader that runs on every tick (the lock screen, the Live
// Activity): the file is read once for each array of lines, and again only after a saved file was written or
// deleted or the language changed, never while a save is on its way to disk. Main thread; elsewhere it does nothing.
void SGLyricsSyncSavedTranslationOnce(NSString *track, NSArray<SGKaraokeLine *> *lines);
// `saved`, which may be nil, is told on main whether the file was written; it is not called when nil came back, with no
// translation in the lines.
SGTranslationSource *SGLyricsSaveTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines, SGTranslationSource *source,
                                             void (^saved)(BOOL written));
// Once every save asked so far is on disk and its `saved` was called. On main.
void SGLyricsWhenTranslationsSaved(void (^done)(void));
// Deletes the oldest files of a folder until the rest take at most `most` bytes; gives the bytes left.
long long SGLyricsKeepNewestFiles(NSURL *directory, long long most);
BOOL SGLyricsHasSavedTranslation(NSString *track, NSString *language);
BOOL SGKaraokeInAnotherLanguage(NSArray<SGKaraokeLine *> *lines, NSString *language);
// Deletes the song's saved translation and the launch's answers for it, then posts SGLyricsTranslationsDidChangeNotification.
void SGLyricsDeleteSavedTranslation(NSString *track, NSString *language);
// A saved file read: its lines (text to translation) and its source, or nil. A file from before sources were
// kept is the lines alone.
NSDictionary<NSString *, NSString *> *SGSavedTranslationLines(id json, SGTranslationSource **source);
// The Lyrics page's row: how many songs are kept, and a tap to delete them.
SGModRow *SGSavedTranslationsRow(void);
