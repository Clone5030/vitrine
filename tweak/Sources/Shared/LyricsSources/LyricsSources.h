// Where lyrics come from. Every source answers the same question — what are this track's lines, and
// how finely are they timed — and the chain asks them in the order the Lyrics page puts them in,
// keeping the best answer rather than the first: a source with only plain text does not shut out a
// later one that times every word.
//
// SGTTML.m reads the TTML that Apple Music's own lyrics are written in, which is what BiniLyrics,
// Unison and AMLL serve. It is the only shape carrying a second voice and the (oh, aye) sung under a line; every other source times lines, or the words inside them, and nothing more.
#import <UIKit/UIKit.h>
#import "Core/SGLog.h"
#import "Shared/Lyrics/Lyrics.h"

// The sources in the order they are asked, as their keys. Unset means the order below, so a source
// added in a later version joins the end of everyone's list instead of shuffling it.
#define SGKeyLyricsProviders @"spotifyglass.lyricsProviders"
// Offers the lyrics card on tracks Spotify itself has no lyrics for.
#define SGKeyLyricsAllTracks @"spotifyglass.lyricsAllTracks"
// The walk goes on past a line-timed answer to the first source with words timed; read by every walk.
#define SGKeyLyricsPreferWordTiming @"spotifyglass.lyricsPreferWordTiming"
// Musixmatch's words on NetEase's word timing, at the place of whichever of the two is first in the order. Off by default.
#define SGKeyLyricsJoinPair @"spotifyglass.lyricsMusixmatchOnNetEase"
// Words the source stars out are taken from another source that has them (LyricsWords.m). On unless switched off.
#define SGKeyLyricsFillWords @"spotifyglass.lyricsFillWords"
// Names the source the shown lines came from, on the full screen page.
#define SGKeyLyricsCredit @"spotifyglass.lyricsCredit"
// The language a line's translation is asked for in, as an index into SGLyricsTranslationLanguages;
// unset or 0 takes whatever translation the source has.
#define SGKeyLyricsTranslationLanguage @"spotifyglass.lyricsTranslationLanguage"

// A page a credit names someone on: "Uploader: name" and the address it opens.
@interface SGLyricsLink : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSURL *url;
@end

// What a source answers with, and what the chain merges several of into one.
@class SGLyricsWordSets;
@interface SGLyricsResult : NSObject
// What the credit names: the source's name, unless it gave a fuller credit of its own.
@property (nonatomic, copy) NSString *provider;
// Who made the lines, linked from the credit; and whether the source's terms ask for the credit to
// show wherever its lines do, Show source or not.
@property (nonatomic, copy) NSArray<SGLyricsLink *> *creditLinks;
@property (nonatomic) BOOL creditRequired;
// The source of the text Spotify's own page shows, when it is not the one the lines came from.
@property (nonatomic, copy) NSString *pageProvider;
@property (nonatomic) BOOL synced;                // the lines have starts of their own
@property (nonatomic) BOOL wordTimed;             // the words inside them are timed, not estimated
// Every line as Spotify's lyrics page takes it: ♪ over a break and an empty last line where the
// singing ends. Starts are in milliseconds, all 0 when not synced. nil when a source times words
// but has no text for Spotify's own page.
@property (nonatomic, copy) NSArray<NSNumber *> *starts;
@property (nonatomic, copy) NSArray<NSString *> *texts;
@property (nonatomic, copy) NSArray<SGKaraokeLine *> *karaokeLines;
// What the source learned about the track on the way, for the sources asked after it: one that
// matched the track by Spotify's id knows the title and artist the ones searching by name need.
// In saved lyrics, the names they were asked for under; none in those saved before these were kept.
@property (nonatomic, copy) NSString *title, *artist, *album;
@property (nonatomic) NSInteger seconds;
@property (nonatomic) BOOL instrumental;
// The source picked for the track from the player's ⋯ answered with this (SGLyricsKeepChosen), so it stands
// over Spotify's own lines however either is timed. The walk's own answer never is, a pick standing or not.
@property (nonatomic) BOOL picked;
// The user's own file for the track (Shared/LocalFiles/LocalLyrics.m), linked to it or naming it by its Spotify id: the
// walk ends with it and keeps it as picked, so it stands over every source and over Spotify's own lines.
@property (nonatomic) BOOL linked;
// Lines or text of the user's own file, linked or not: no word in them is changed.
@property (nonatomic) BOOL own;
// LyricsWords.m, once a starred word was filled in: the lines and page text as the source gave them and with the
// words filled in. karaokeLines and texts are the ones the switch asks for.
@property (nonatomic, copy) NSArray<SGKaraokeLine *> *givenLines, *fullLines;
@property (nonatomic, copy) NSArray<NSString *> *givenTexts, *fullTexts;
// Until then no source is asked about the starred words again; nil when none was yet.
@property (nonatomic, strong) NSDate *starsAskAgain;
// The words as they are compared (SGLyricsPrepareWords), Spotify's that they were last held against, and what came of it.
@property (nonatomic, strong) SGLyricsWordSets *wordSets, *comparedWith;
// When saved lyrics are due to be asked for again, however they are timed; nil for the usual time (LyricsCache.m).
@property (nonatomic, strong) NSDate *askAgain;
@property (nonatomic) BOOL anotherSong;
// For a track that is not explicit, once laid against Spotify's words `cleanedBy`: the lines, page text and word sets with Spotify's
// words for the strong ones, nil when there is nothing to swap; or `explicitVersion`, when that cannot be done and these do not count.
// The result's own words stay as the source gave them, for a pick (SGLyricsTakeClean puts the others in the track's kept answer).
@property (nonatomic, strong) SGLyricsResult *clean;
@property (nonatomic) BOOL explicitVersion;
@property (nonatomic, strong) SGLyricsWordSets *cleanedBy;
// Another source agrees with these where Spotify's own differ, so Spotify's are the wrong ones. Saved with the lines.
@property (nonatomic) BOOL agreed;
// NetEase's lines saved before their lost spaces were put back (SGKaraokeSpacedLines), until Spotify's words had their say; and
// Spotify's words that last had it.
@property (nonatomic) BOOL unspaced;
@property (nonatomic, strong) SGLyricsWordSets *spacedBy;
@end

// What is known about the track when a source is asked. Only trackID is always there; the rest is
// filled in by the player, and by whichever source answered before.
@interface SGLyricsQuery : NSObject
@property (nonatomic, copy) NSString *trackID;   // Spotify's base62 id
@property (nonatomic, copy) NSString *title, *artist, *album;
@property (nonatomic) NSInteger seconds;
@property (nonatomic) BOOL video;   // a music video
@property (nonatomic) BOOL clean;   // the player has the track's metadata, and it does not mark the track explicit
@property (nonatomic, copy) NSString *mark;   // what it says of that, for the log; nil without metadata
// Takes a timed answer a source has while it asks on for a finer one. Main queue. Read as the source is asked: it is the next
// source's after that, and nil outside a walk.
@property (nonatomic, copy) void (^soFar)(SGLyricsResult *result);
@end

// The song a query is for as the log may name it.
static inline NSString *SGLyricsLogName(SGLyricsQuery *query) {
    return SGLogName(query.trackID, [NSString stringWithFormat:@"%@ by %@", query.title, query.artist]);
}

// The lines as Spotify's own page takes them, ♪ over a break and an empty line at the end.
void SGLyricsPageLines(NSArray<SGKaraokeLine *> *lines, NSArray<NSNumber *> **starts, NSArray<NSString *> **texts);

// Calls back on the main queue, nil when the source has nothing for the track.
typedef void (^SGLyricsAsk)(SGLyricsQuery *query, void (^done)(SGLyricsResult *result));

@interface SGLyricsProvider : NSObject
@property (nonatomic, copy) NSString *key;      // stored in the order, never shown
@property (nonatomic, copy) NSString *name;     // "BiniLyrics", what the credit reads
@property (nonatomic, copy) NSString *detail;   // one line under the name on the Lyrics page
// Searches by title and artist, so it has nothing to ask with until someone has named the track.
// Musixmatch matches by Spotify's id and can go without.
@property (nonatomic) BOOL needsName;
// Has only untimed lines, which never replace lines already found, so it is asked only while there are none
// and Spotify has none of its own.
@property (nonatomic) BOOL untimed;
// Where its requests go, so a lost one is counted as its own (SGLyricsNoteReply).
@property (nonatomic, copy) NSArray<NSString *> *domains;
@property (nonatomic, copy) SGLyricsAsk ask;
// Asks for another copy of the song it holds, one without censored words; nil for a source with one copy a song.
@property (nonatomic, copy) SGLyricsAsk askCopies;
@end

// Every source there is, in the order a fresh install asks them.
NSArray<SGLyricsProvider *> *SGLyricsAllProviders(void);
SGLyricsProvider *SGLyricsProviderFor(NSString *key);
// The keys in the user's order, the ones switched off left out. An empty list means the mod leaves
// Spotify's own lyrics alone.
NSArray<NSString *> *SGLyricsOrder(void);
void SGLyricsSetOrder(NSArray<NSString *> *keys);   // main thread
BOOL SGLyricsEnabled(void);   // any source at all is on

// Asks the sources in order and merges what they give, on the main queue. nil when none had lyrics, or when none of
// those that answered within the walk's 20 s did. A source that answers later can still change what is kept for the track.
void SGLyricsFetch(NSString *trackID, void (^done)(SGLyricsResult *result));
// The same for Spotify's own page, which reads its text once: for a track that has just begun, once its names have stood
// for half a second and it is being asked for under them (SGLyricsPlaying).
void SGLyricsFetchForPage(NSString *trackID, void (^done)(SGLyricsResult *result));
// Whether the sources are being asked for the track right now, so that SGLyricsFetch joins that walk. Main thread.
BOOL SGLyricsFetching(NSString *trackID);
// NO once every source has said it has nothing for the track; safe from any thread.
BOOL SGLyricsMayHave(NSString *trackID);
uint64_t SGLyricsMissingEpoch(void);
// Starts the walk for a track before anyone has asked, so the answer is in when Spotify's request
// comes; a walk already run or running is left alone. Safe from any thread.
void SGLyricsPrefetch(NSString *trackID);
// The same for the track up next, which may never play: Musixmatch, which counts requests, is not asked for it. The walk stands
// still where Musixmatch has its turn, until the track plays or someone else asks for its lyrics. Main thread.
void SGLyricsPrefetchNext(NSString *trackID);
// The same for the track playing, each time the player reports it under a new name or length. Spotify can list a track
// under another version's until it plays; lyrics asked for under those are asked for again. Safe from any thread.
void SGLyricsPlaying(NSString *trackID, SPTPlayerTrack *track);
// Posted on the main queue as a track is asked for again under its own names (object the track's id).
extern NSNotificationName const SGLyricsRenamedNotification;
// What Spotify's own metadata says of a track: 1 has lyrics, 0 has none, -1 not seen yet. The
// player-track hook notes it, and the walk when it names a track; the request hook reads it to send a
// track Spotify has none for to the donor, and the walk to pass Genius over. Safe from any thread.
NSInteger SGLyricsSpotifyHas(NSString *trackID);
void SGLyricsNoteSpotifyHas(NSString *trackID, BOOL has);
// How many times a table the player-track hook fills was emptied (the notes above, Karaoke's seen tracks): the hook
// notes a track it has noted before only when this has moved. Safe from any thread.
unsigned SGLyricsNotesEpoch(void);
void SGLyricsNotesEmptied(void);
// The remote-config values the lyrics feature forces while a source is on, nil for any other flag:
// the player gives its cards this long to load before it shows the list without the slow ones, and
// a source of the mod's can take longer than Spotify's default to answer.
id SGLyricsForcedFlag(NSString *key);
// Set on the requests the mod sends to spclient itself, so the request hook leaves them alone.
extern NSString *const SGLyricsOwnRequestKey;
// The name of the source the lines shown for the track came from, nil until they arrive.
NSString *SGLyricsCreditFor(NSString *trackID);
void SGLyricsSetCredit(NSString *trackID, NSString *name);
// What the walk learned of a credit, by its text: whether it must show, and the links it carries.
// SGLyricsCreditLinks takes the credit or any text holding it, as Spotify's "Lyrics provided by ..."
// does. Main queue.
BOOL SGLyricsCreditRequired(NSString *credit);
NSArray<SGLyricsLink *> *SGLyricsCreditLinks(NSString *text);
// Opens one link at once; two or more as an action sheet held to `from`.
void SGLyricsOpenCreditLinks(NSArray<SGLyricsLink *> *links, UIView *from);
// Turns an install's old Musixmatch switches into an order. Called once, before anything reads one.
void SGLyricsMigrateLegacyKeys(void);

// The requests the sources share; each calls back on the main queue, with nil when it failed.
NSURL *SGLyricsURL(NSString *base, NSDictionary<NSString *, NSString *> *query);
void SGLyricsGetJSON(NSURL *url, NSDictionary<NSString *, NSString *> *headers, void (^done)(id root));
// The same with the reply's status and headers, and the body read whatever the status: an error's
// body says why. response is nil when the request never got an answer.
void SGLyricsGetJSONReply(NSURL *url, NSDictionary<NSString *, NSString *> *headers, void (^done)(id root, NSHTTPURLResponse *response));
void SGLyricsGetText(NSURL *url, void (^done)(NSString *text));
// The same two with a `parse` that reads the reply on the session's queue, so a TTML or an embed page is
// read off the main queue; `done` gets what it returns, on the main queue. `parse` must touch no state of
// the main queue's.
void SGLyricsGetJSONThen(NSURL *url, NSDictionary<NSString *, NSString *> *headers, id (^parse)(id root), void (^done)(id parsed));
void SGLyricsGetTextThen(NSURL *url, id (^parse)(NSString *text), void (^done)(id parsed));
// For the one source that is asked a question rather than sent to an address. body is anything
// NSJSONSerialization writes; nothing is sent at all when it is not.
void SGLyricsPostJSON(NSURL *url, NSDictionary<NSString *, NSString *> *headers, id body, void (^done)(id root));
// A form POST, its reply read by `parse` on the session's queue (nil when the request failed) and handed to `done`
// on the main queue, for PetitLyrics, which takes form fields and answers with XML.
void SGLyricsPostFormThen(NSURL *url, NSDictionary<NSString *, NSString *> *fields, id (^parse)(NSData *body), void (^done)(id parsed));
// Every source's reply goes through this, so a walk that lost a request to the network or a busy
// server is not kept as "no lyrics". The two above call it themselves.
void SGLyricsNoteReply(NSURLResponse *response, NSError *error);
// What it counts as lost: the network failed, or the server answered 429 or 5xx.
BOOL SGLyricsReplyFailed(NSURLResponse *response, NSError *error);
// The source with this key gave no real answer though its server did: a refused token, an error in the body. A song that
// ends without lyrics is then not saved as having none. The two above note a refused status and a body that is no JSON. Any thread.
void SGLyricsNoteRefusal(NSString *source);

// LyricsCredits.m. The rows of a song that are sung: without the credits it opens with ("Title - Artist", "作词：…", a rights notice)
// and the roles it ends with. Only an unbroken run at either end goes, and a line with a colon that names no known role is sung.
NSRange SGLyricsSungRange(NSArray<NSString *> *texts, NSString *title, NSString *artist);
// The answer without them, nil when nothing else is left. The first line keeps its time. `kept`, when not NULL, is the lines left.
SGLyricsResult *SGLyricsWithoutCredits(SGLyricsResult *result, NSString *title, NSString *artist, NSRange *kept);

// SGTTML.m. Apple Music's TTML as timed lines, the voices already turned into alignments and each
// line's translation and pronunciation added where the head has them; nil when the document holds no
// line the page could show.
NSArray<SGKaraokeLine *> *SGTTMLLines(NSString *xml);
// The same with the head's AMLL metadata (<amll:meta key="musicName" value="…"/>) in `meta`, each key's values
// in the document's order; nil when it has none. `translated` says whether the document has any translation, in
// any language, so whether its lines depend on SGLyricsTranslationLanguage. For a file the listener chose: with "Any" on the
// Lyrics page and no translation in one of the iPhone's languages, its first one is taken, where SGTTMLLines takes none. Any thread.
NSArray<SGKaraokeLine *> *SGTTMLLinesWithMeta(NSString *xml, NSDictionary<NSString *, NSArray<NSString *> *> **meta, BOOL *translated);
// Whether it is a Spotify track's 22 character base62 id. Any thread.
BOOL SGLyricsIsSpotifyID(NSString *trackID);
// A line's pronunciation: timed `words` where the source has them, else `plain` estimated across the
// line's own time; nil when it has neither or reads the same as `of`.
SGKaraokeLine *SGLyricsPronunciation(NSArray<SGKaraokeWord *> *words, NSString *plain, SGKaraokeLine *of);

// The languages a translation can be asked for in, as language tags ("en", "es"), the first one ""
// for whatever the source has; SGKeyLyricsTranslationLanguage indexes it, so it only ever grows at
// the end. Their names, in English, for the Lyrics page.
NSArray<NSString *> *SGLyricsTranslationLanguages(void);
NSArray<NSString *> *SGLyricsTranslationLanguageNames(void);
// The tag of the language asked for, nil for whatever the source has.
NSString *SGLyricsTranslationLanguage(void);


extern SGLyricsAsk SGBiniLyricsAsk;
extern SGLyricsAsk SGAMLLAsk;
// AMLL.m. Forgets that the track was not there.
void SGAMLLForget(NSString *trackID);
extern SGLyricsAsk SGMusixmatchAsk;
// Whether Musixmatch is left alone for a while, as it said that it is asked too often. Main queue.
BOOL SGMusixmatchQuiet(void);
// Musixmatch's community translations of a track into `language`, by SGMusixmatchLineKey of each original
// line, or nil when there are none. Main queue, and at once when the answer is in. Read from the saved
// ones first, and asked once per track and language a launch, again only after an answer cut short.
void SGMusixmatchTranslations(NSString *trackID, NSString *language, void (^done)(NSDictionary<NSString *, NSString *> *byLine));
NSString *SGMusixmatchLineKey(NSString *text);
// Copies of the lines with the translations matched in, in a new array; nil when none matched.
NSArray<SGKaraokeLine *> *SGMusixmatchTranslatedLines(NSArray<SGKaraokeLine *> *lines, NSDictionary<NSString *, NSString *> *byLine);
// A richsync body, the JSON array its richsync_body holds, as word timed lines; nil when it has none.
SGLyricsResult *SGMusixmatchRichsyncResult(id body);
extern SGLyricsAsk SGUnisonAsk;
extern SGLyricsAsk SGNetEaseAsk;
extern SGLyricsAsk SGLrcLibAsk;
extern SGLyricsAsk SGLrcLibCopiesAsk;
extern SGLyricsAsk SGSpicyLyricsAsk;
extern SGLyricsAsk SGQQMusicAsk;
extern SGLyricsAsk SGKuGouAsk;
extern SGLyricsAsk SGGeniusAsk;
extern SGLyricsAsk SGPetitLyricsAsk;
// PetitLyrics.m. The starts, in ms, of the lines of a sheet PetitLyrics sends as lyricsType 2 (the MHDROBJT
// binary), whose text comes apart as lyricsType 1; nil when it is not that shape.
NSArray<NSNumber *> *SGPetitLyricsLineStarts(NSData *sheet);
// The lines of the word timed XML PetitLyrics would send as lyricsType 3 (<wsy>), timed by the word; nil when the
// data is not that XML or has no line.
NSArray<SGKaraokeLine *> *SGPetitLyricsWordLines(NSData *xml);
// Genius.m. The rows of the lyrics in Genius's embed script, "" between stanzas and the [Chorus]
// headings left out; nil when the script is not the shape it reads or holds no line.
NSArray<NSString *> *SGGeniusEmbedRows(NSString *js);

// LrcLib.m. Timed LRC as a synced result, nil when no line in it is timed.
SGLyricsResult *SGLyricsLRCResult(NSString *lrc);
// Lyricsfile.m. LRCLIB's Lyricsfile YAML as word timed lines; nil when it times no word, or is not
// a Lyricsfile 1.0 this reads.
NSArray<SGKaraokeLine *> *SGLyricsfileLines(NSString *yaml);
// Untimed rows as a result: every start 0, a ♪ for each empty row.
SGLyricsResult *SGLyricsPlainResult(NSArray<NSString *> *rows);
// LyricsWordMatch.m: words a source stars or dashes out (f**k, ****, –ed), taken from the same place in another source's lyrics.
// How many such words the texts have. The lines, and Spotify's page text with its starts, with the words `from` has
// for them: copies in a new array, everything but the starred letters as it was; nil when it has none. Any thread.
NSUInteger SGLyricsMaskedWords(NSArray<NSString *> *texts);
// Raise this by one whenever LyricsWordMatch.m learns to find or fill a form it did not (2: dashes). Nothing else is needed:
// a saved song that was asked about under a lower number, or under none, is asked about once more when it next plays.
static const NSInteger SGLyricsMatcherForms = 2;
NSArray<SGKaraokeLine *> *SGLyricsFilledLines(NSArray<SGKaraokeLine *> *lines, NSArray<SGKaraokeLine *> *from);
NSArray<NSString *> *SGLyricsFilledTexts(NSArray<NSString *> *texts, NSArray<NSNumber *> *starts, NSArray<SGKaraokeLine *> *from);
// LyricsWords.m. Looks for the starred words of `result`, the track's kept answer, in the other sources, and puts
// them in it and in the lines shown as they come. `answers` is what the sources asked already said, by key, NSNull
// for nothing. Nothing when the switch is off, the lines are the user's own, or it was asked before. Main queue.
void SGLyricsFillWords(NSString *trackID, SGLyricsResult *result, SGLyricsQuery *query, NSDictionary<NSString *, id> *answers);
// SGLyricsFetch for lyrics that are saved or sent on rather than shown: `done` once the words are in as well.
void SGLyricsFetchFilled(NSString *trackID, void (^done)(SGLyricsResult *result));
// `done` once the words being looked for in `result`, the track's kept answer, are in, or `most` seconds have passed;
// at once when its page's text has no starred word or none is being looked for. Main queue.
void SGLyricsWaitForWords(NSString *trackID, SGLyricsResult *result, NSTimeInterval most, void (^done)(void));
// The filled or the given words, as the switch is now, in the result and in the lines shown for the track; the same
// for every kept answer, with the playing song's words looked for when it was switched on. Main queue.
void SGLyricsUseWords(NSString *trackID, SGLyricsResult *result);
void SGLyricsFillWordsChanged(void);

// NetEase.m. Word timed lines from NetEase's yrc, or with krc from KuGou's KRC text; nil for none.
NSArray<SGKaraokeLine *> *SGLyricsPieceLines(NSString *body, BOOL krc);
// NetEase's two texts of one reply: the yrc's lines, which can lack the space between two words, with those the lrc has.
NSArray<SGKaraokeLine *> *SGNetEaseLines(NSString *yrc, NSString *lrc);
// QQMusic.m, for it and KuGou. A title as the two are matched by: lowercased, without spaces,
// punctuation or symbols, ideographic and full width ones included. The artist without whoever is
// featured ("A feat. B" is A). Whether a credited name and the track's artist name the same one: the
// key of either holds the other's, the featured artists left out.
NSString *SGLyricsMatchKey(NSString *text);
NSString *SGLyricsLeadArtist(NSString *artist);
BOOL SGLyricsSameArtist(NSString *credited, NSString *artist);
// Whether the track's artist is in a to z and the credited name in another script ("JJ Lin", 林俊杰), so they
// cannot be compared. SGLyricsSameArtist takes such a pair as the same; the caller has the title and length decide.
BOOL SGLyricsOtherScript(NSString *credited, NSString *artist);
// What the two catalogs are asked as: a browser.
#define SGLyricsBrowserAgent @"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
// KuGou.m. A download's base64 content as lines, nil when it is not KRC or holds no timed line.
NSArray<SGKaraokeLine *> *SGKuGouLines(NSString *content);

// SongMatch.m, for the searches that answer with whole songs (Genius, LRCLIB). Text as the two are
// matched by: letters and digits only, lowercase, accents gone and apostrophes closed up, so "Don’t"
// and "dont" read alike across sources. A title with a version in brackets or after " - " set aside
// ("Song (feat. X) - Remastered 2011" is "Song"), and the version words of the track's title, its
// guests left out ("Old Town Road (feat. Billy Ray Cyrus) - Remix" is {remix}). How closely a song
// a catalog names by title and artists is the track: 0 when it is not (another title, or none of its
// artists is the track's lead), 1 for another version of it, 2 for the plain song, 3 for the same version.
NSString *SGLyricsFoldedText(NSString *text);
NSString *SGLyricsBareTitle(NSString *title);
NSSet<NSString *> *SGLyricsTitleVersion(NSString *title);
NSInteger SGLyricsSongRank(NSString *title, NSString *artist, NSString *songTitle, NSArray<NSString *> *songArtists);
// A song's words as two songs are compared by (LyricsWordMatch.m). Made once for each answer, off the main queue: it takes a
// few milliseconds, the comparing next to nothing. nil for no texts.
@interface SGLyricsWordSets : NSObject
+ (instancetype)setsOf:(NSArray<NSString *> *)texts;
@property (nonatomic, readonly) NSArray<NSString *> *texts;
@property (nonatomic, readonly) BOOL strong;   // has a strong word (isStrong), or a censored one
@property (nonatomic, copy) NSArray<NSNumber *> *starts;   // the texts', in ms, where the lines are timed; set for Spotify's
@end
// How many strong words are written out in the texts. Any thread.
NSUInteger SGLyricsStrongWords(NSArray<NSString *> *texts);
// The lines, or a page's texts, with Spotify's words where they have a strong one and Spotify another between the same words. `of` are
// their sets. Timing, number of lines and every other word stay. nil when nothing is swapped. `unfit`: they are the explicit version and
// it cannot be done (swapsFor). For Spotify's words without a strong one. Any queue.
NSArray<SGKaraokeLine *> *SGLyricsCleanLines(NSArray<SGKaraokeLine *> *lines, SGLyricsWordSets *of, SGLyricsWordSets *spotify, BOOL *unfit);
NSArray<NSString *> *SGLyricsCleanTexts(NSArray<NSString *> *texts, SGLyricsWordSets *of, SGLyricsWordSets *spotify, BOOL *unfit);
// Whether two are other songs: both long enough, in one script and one language, and next to nothing of the shorter is in the
// longer. NO whenever that cannot be told: a translation, words romanised another way, a short or wordless song.
BOOL SGLyricsAreOtherSongs(SGLyricsWordSets *a, SGLyricsWordSets *b);
// Whether they are surely one song.
BOOL SGLyricsAreOneSong(SGLyricsWordSets *a, SGLyricsWordSets *b);
// The lines of `timed` with the words `words` has in their places (LyricsWordMatch.m). A run of up to three words that differ,
// as many in both, between two that are the same, takes the other's; no line, time or number of words changes, and a run with
// a starred word stays. nil when `timed` has no word timing or the two have too little in common. Any queue.
// A strong word of `timed` stays when the other has a tame one for it, which is a clean version's or misheard, but for a `clean` track.
NSArray<SGKaraokeLine *> *SGLyricsJoinedLines(NSArray<SGKaraokeLine *> *timed, NSArray<SGKaraokeLine *> *words, BOOL clean);
// Whether SGKeyLyricsJoinPair is on and so are both sources. Lyrics saved without it do not count with it, and the other way.
BOOL SGLyricsJoinsPair(void);
// Whether a source's answer for the track is another song's by Spotify's own words for it, or the explicit version's with no way to
// swap its words (explicitVersion). Main queue.
BOOL SGLyricsIsAnotherSong(NSString *trackID, SGLyricsResult *result);
// Reads the answer's words for the comparing and lays them against Spotify's for the track (`clean`), off the main queue, then runs
// `then` on it; at once when there is nothing to do.
void SGLyricsPrepareWords(NSString *trackID, SGLyricsResult *result, void (^then)(void));
// The lines' texts, one a line, without backing vocals.
NSArray<NSString *> *SGLyricsTextsOf(NSArray<SGKaraokeLine *> *lines);
// Spotify's own words for a track that is not explicit, when they are known and none is strong or censored: untimed texts, else nil.
SGLyricsResult *SGLyricsSpotifyCleanWords(NSString *trackID);
// LyricsWords.m. The clean words of `result`, the track's kept answer, in place of its own: in the result, the lines shown and the
// saved file. Words filled in before go when one is strong. YES when anything changed. Main queue.
BOOL SGLyricsTakeClean(NSString *trackID, SGLyricsResult *result);
// Spotify's own lines for the track, as they come in. Lyrics kept for it that turn out to be another song's are let go, and the
// sources asked again. nil lines look at what is kept again, with the words known already. `then` runs once that is looked at.
// Main queue.
void SGLyricsNoteSpotifyLines(NSString *trackID, NSArray<SGKaraokeLine *> *lines, void (^then)(void));
// How a catalog's record fits the track, by every way a title is written: guests, versions ("- Remastered 2011", "(Live)"),
// accents, punctuation and censored letters aside, a second name in brackets, after a slash or in another script counted, and
// romanised words as any system writes them; "Pt. 2" is not "Pt. 1". An English title and a romanised one cannot be told to be
// one song: only a name the catalog lists can say it.
typedef NS_ENUM(NSInteger, SGLyricsFit) {
    SGLyricsFitNone,     // another song or artist
    SGLyricsFitUnread,   // in another script, and not read as the track's; also when the record names nothing
    SGLyricsFitRead,     // in another script, read as the track's
    SGLyricsFitName,     // the track's name, the version aside
    SGLyricsFitSame,
};
SGLyricsFit SGLyricsTitleFit(NSString *found, NSString *title);
// With the artist: a name in another script counts when the title is known to be the track's. `titles` are all the names the
// catalog has for the song. An empty list says nothing.
SGLyricsFit SGLyricsRecordFit(NSArray<NSString *> *titles, NSArray<NSString *> *artists, NSString *title, NSString *artist);
// The records that fit by `least` or better, the best first, then the nearest in length (`off`), then as the search has them.
NSArray<NSDictionary *> *SGLyricsBestFirst(NSArray<NSDictionary *> *records, SGLyricsFit least, SGLyricsFit (^fit)(NSDictionary *record), NSInteger (^off)(NSDictionary *record));
// Genius's search, which the lyrics source (Genius.m) and the line meanings (LyricsMeanings/Meanings.m)
// both ask: its address, what it is asked for a track, and the song in its reply that is the track, as
// SGLyricsSongRank tells: of several, the same version wins, then the plain song. nil when none is, or
// the track is an instrumental or karaoke version, since Genius files the words under the song.
#define SGGeniusSearchURL @"https://genius.com/api/search/song"
NSDictionary<NSString *, NSString *> *SGGeniusSearchQuery(NSString *title, NSString *artist);
NSNumber *SGGeniusSongIn(NSDictionary *response, NSString *title, NSString *artist);

// SpicyLyrics.m. Its key in the order; whether the user's own API key is in the Keychain; what keeps
// it from answering, for its row on the sources page ("Needs a key", why the key was refused), nil
// while nothing does; the Lyrics page's row that sets or removes the key; and an API response as
// lines, nil when it has none.
extern NSString *const SGSpicyLyricsKey;
BOOL SGSpicyLyricsKeySet(void);
// Removes the key from the Keychain (Mod > Clear Keychain).
void SGSpicyLyricsForgetKey(void);
NSString *SGSpicyLyricsStatus(void);
// Whether the API refused the key when it was last asked with it.
BOOL SGSpicyLyricsRefused(void);
@class SGModRow;
SGModRow *SGSpicyLyricsKeyRow(void);
SGLyricsResult *SGSpicyLyricsResult(id root);

UIViewController *SGLyricsSourcesPage(void);   // the ordered list on the Lyrics page

// LyricsPick.m. The source picked for a track from the redesigned player's ⋯, which may be lower in the order
// than the one that answered (issue #67). The pick is a track's id against a source's key, kept on
// disk (LyricsCache.m) and known here once the track's walk has read it; the walk uses the saved lyrics or asks
// the picked source first, the rest of the order after it. Main queue.
NSString *SGLyricsChosenSource(NSString *trackID);
// Every source in the order is asked for the track at once, the answers kept for the last few tracks, and
// `done` gets the ones with lines, by key, when all have answered or `wait` has passed.
void SGLyricsOffers(NSString *trackID, NSTimeInterval wait, void (^done)(NSDictionary<NSString *, SGLyricsResult *> *offers));
// The same asks started, with no answer awaited.
void SGLyricsAskOffers(NSString *trackID);
// What they have answered, asking nothing: the sources with lines so far, and in `asking` the keys still out.
NSDictionary<NSString *, SGLyricsResult *> *SGLyricsOffersSoFar(NSString *trackID, NSArray<NSString *> **asking);
// The sources that could not say when they were last asked for the track, by key, with a short reason to show. They
// have neither lines nor "no lyrics", and SGLyricsAskOffers asks them again.
NSDictionary<NSString *, NSString *> *SGLyricsOffersUnanswered(NSString *trackID);
// Posted on the main queue (object the track's id) each time one of those sources answers.
extern NSNotificationName const SGLyricsOffersDidChangeNotification;
// Makes the offer of `key` the track's lyrics now, everywhere they show, and posts
// SGLyricsSourceChosenNotification (object the track's id) once its lines are kept.
void SGLyricsChooseSource(NSString *trackID, NSString *key);
// Drops the track's pick and puts back what the order had chosen, shown before the first pick, the same way.
void SGLyricsChooseAutomatic(NSString *trackID);
// A walk under way at the track's first pick has ended with `lyrics`: that is what Automatic puts back.
void SGLyricsNoteOrderChoice(NSString *trackID, SGLyricsResult *lyrics);
// A walk found the track's pick `key` answering no lines, or switched off: the pick goes, so the menu shows
// Automatic over the order's answer the walk goes on to. Nothing when the track's pick is another by now. Its file stays.
void SGLyricsDropChoice(NSString *trackID, NSString *key);
// A walk read the pick from disk.
void SGLyricsTakeChoice(NSString *trackID, NSString *key);
// The pick goes for good, on disk too, with nothing asked or shown; and every pick, and the lyrics kept in memory with
// them, asked for again as they come up (SGLyricsAskEverythingAgain), as saved lyrics are deleted.
void SGLyricsForgetChoice(NSString *trackID);
void SGLyricsForgetChoices(void);
extern NSNotificationName const SGLyricsSourceChosenNotification;
// LyricsSources.m, for LyricsPick.m: the query a walk would start with, and a picked answer kept as the walk's.
SGLyricsQuery *SGLyricsQueryFor(NSString *trackID);
// Names a track the player has not named, for a walk asked for a track that is not playing (Pixie's offline lyrics).
// Main queue, before SGLyricsFetch.
void SGLyricsNoteTrackNames(NSString *trackID, NSString *title, NSString *artist);
// How many requests of the source with this key have failed since launch, with those no source is known for; any thread.
NSUInteger SGLyricsFailures(NSString *source);
// The same for its refusals (SGLyricsNoteRefusal).
NSUInteger SGLyricsRefusals(NSString *source);
void SGLyricsKeepChosen(NSString *trackID, SGLyricsResult *result);
// Shows a pick's lines everywhere under `credit`, and posts SGLyricsSourceChosenNotification once they are kept.
void SGLyricsShow(NSString *trackID, NSString *credit, NSArray<SGKaraokeLine *> *lines);
// The walk's kept answer for the track: a result, NSNull for none, nil when not kept; and that put back.
id SGLyricsKeptAnswer(NSString *trackID);
void SGLyricsEachKept(void (^each)(NSString *trackID, SGLyricsResult *result));
void SGLyricsRestoreKept(NSString *trackID, id kept);
// Drops every kept answer with lyrics but those of `picked`, and starts the walks under way over. Main queue.
void SGLyricsDropKept(NSSet<NSString *> *picked);
// The sources asked anew for a track they are being asked for right now; nothing for another.
void SGLyricsStartOver(NSString *trackID);
// Forgets everything kept for the track, its pick, its saved lyrics and the sources' own answers, and asks for
// its lyrics as on a first play, for the "Fetch Lyrics Again" of the player's ⋯. Main queue.
void SGLyricsFetchAgain(NSString *trackID);
// Prefer word-by-word timing, the join of two sources or the translation language has changed: the lyrics kept in memory go, but for the ones
// the user picked, and the song playing is asked for again. Main queue.
void SGLyricsWordTimingChanged(void);
void SGLyricsTranslationLanguageChanged(void);
// The same as the sources' order changes, with the songs no source had lyrics for too.
void SGLyricsAskEverythingAgain(void);
void SGMusixmatchForget(NSString *trackID);
void SGSpicyLyricsForget(NSString *trackID);   // nil forgets every track's

// Forgets which songs have no lyrics, as their files are deleted. Main queue.
void SGLyricsDropNone(void);

// LyricsCache.m. The walk's answers on disk, a file a track, read under the `order` they were saved under
// (another order's file is no answer). `done` is called on the main queue, with nil for none and `expired`
// when the lyrics are due to be asked for again. A nil track deletes every file. Only Spotify's own ids
// are kept: a local file's read gives nil and its save does nothing. A result without lines says that no source had
// the song when it was asked for, under the names it carries.
void SGLyricsCacheRead(NSString *trackID, NSString *order, void (^done)(SGLyricsResult *result, BOOL expired));
void SGLyricsCacheSave(NSString *trackID, NSString *order, SGLyricsResult *result);
// Puts off when saved lyrics that stand for a day only are asked for again.
void SGLyricsCacheAskLater(NSString *trackID, NSString *order, NSDate *date);
// That no source has the song `asked` names. `leftToSpotify`: not every source was asked, as Spotify has its lyrics, so it is
// an answer only while Spotify does.
void SGLyricsCacheSaveNone(NSString *trackID, NSString *order, SGLyricsResult *asked, BOOL leftToSpotify);
// The filled words of an answer saved before, and when to ask about its stars again, put in its file; when the lyrics
// were fetched stays. Nothing when the file holds other lyrics by now.
void SGLyricsCacheSaveWords(NSString *trackID, SGLyricsResult *result);
// The order's file that holds `lines` gets the lines and page text `result` has now, with no words filled in. A pick's file is left.
void SGLyricsCacheSaveClean(NSString *trackID, NSArray<SGKaraokeLine *> *lines, SGLyricsResult *result);
// The saved file and the pick's, where they hold these very lines, get `result`'s, which have the spaces those had lost.
void SGLyricsCacheSaveSpaces(NSString *trackID, NSArray<SGKaraokeLine *> *lines, SGLyricsResult *result);
// The files that hold `lines` keep those of `range` alone, with the page text `result` has now; when they were fetched stays.
void SGLyricsCacheCutLines(NSString *trackID, NSArray<SGKaraokeLine *> *lines, NSRange range, SGLyricsResult *result);
void SGLyricsCacheDelete(NSString *trackID);
// Drops "no lyrics" alone, for a track asked again.
void SGLyricsCacheDropNone(NSString *trackID);
// The source picked for a track and the lyrics it gave, nil for those of the user's own file. `missing`: it was asked in the
// last week and had none. `asked` holds the names it was asked under.
void SGLyricsCacheReadPick(NSString *trackID, void (^done)(NSString *source, SGLyricsResult *result, BOOL expired, BOOL missing));
void SGLyricsCacheSavePick(NSString *trackID, NSString *source, SGLyricsResult *result, SGLyricsResult *asked);
// The picked source answered that it has no lyrics for the track. The second time, a week or more later, the pick goes.
void SGLyricsCachePickMissed(NSString *trackID, NSString *source);
void SGLyricsCacheDropPick(NSString *trackID);
// Musixmatch's translations of a track's lines into `language`: nil when not saved, empty when it had none, `expired` when
// they are due to be asked for again. A track's are deleted with its lyrics.
void SGLyricsCacheReadTranslations(NSString *trackID, NSString *language, void (^done)(NSDictionary<NSString *, NSString *> *byLine, BOOL expired));
void SGLyricsCacheSaveTranslations(NSString *trackID, NSString *language, NSDictionary<NSString *, NSString *> *byLine);
// The Lyrics page's row: how many songs are saved and their size, and a tap that deletes them.
SGModRow *SGSavedLyricsRow(void);
