// The lyrics engine: timed lines and the player's clock, for the redesign's Apple Music style lyrics
// (Redesigned/Lyrics/SGRKaraokeView.h) and the lock screen (Shared/LockScreenLyrics). Spotify only
// times whole lines, and so do many sources; every line says how finely it was really timed
// (SGKaraokeTiming), so a line timed by the line lights up whole unless the user asks for the words
// inside it to be estimated (KaraokeTiming.m) and swept. The lines are read from the color-lyrics
// response as it arrives, or handed over by Shared/LyricsSources, and the position from the player's
// state (KaraokeSource.x).
#import <UIKit/UIKit.h>

@class SGModRow, SGModSection, SPTPlayerState;
// LyricsSettings.m: the Lyrics page's parts (App/Pages.m puts the page together): where lyrics come
// from, naming the source (read by the redesign's lyrics view only), the lock screen, which
// language a line's translation is taken in, of those the lyrics come with, and the one Musixmatch's
// community translations are asked in (the redesign's lyrics being where translations show), whether lines timed only by the line are swept word by word, whether lines in other alphabets show again in Latin letters, and how much later than the song every line shows.
SGModSection *SGLyricsSourcesSection(BOOL namingSource);
SGModRow *SGLockScreenLyricsRow(void);
SGModRow *SGLockScreenArtistInTitleRow(void);
SGModRow *SGLockScreenTranslationRow(void);
SGModRow *SGLyricsTranslationLanguageRow(void);
SGModRow *SGLyricsWordTimingRow(void);
SGModRow *SGLyricsRomanisedRow(void);
SGModRow *SGLyricsRomanisedReplaceRow(void);
SGModRow *SGLyricsFuriganaRow(void);
SGModRow *SGLyricsRhymesRow(void);
NSArray<SGModRow *> *SGLyricsDelayRows(void);

// Shows a line written in another alphabet (Japanese, Korean, Chinese, Cyrillic, Greek, Thai, Arabic,
// Hebrew, Devanagari...) again under itself in Latin letters, before its translation. Off by default.
// Only the redesign's lyrics view draws it, and it applies at once: the switch posts the notification.
#define SGKeyLyricsRomanised @"spotifyglass.lyricsRomanised"
// Shows the line in Latin letters in place of the original script, instead of under it.
#define SGKeyLyricsRomanisedReplace @"spotifyglass.lyricsRomanisedReplace"
// Posted on main when what the redesign's lyrics view draws of a line changes, a switch or the order of its texts: it
// redraws its lines, and so does the Picture in Picture window.
extern NSNotificationName const SGLyricsDisplayDidChangeNotification;
@class SGKaraokeLine;
// Romanise.m: the text in Latin letters, offline; nil where it has no letter of another script, or
// reads the same. `japanese` reads kanji the Japanese way, for a song SGLyricsLooksJapanese says is
// (a line of kanji alone would read as Chinese). Safe off the main thread, and kept per text.
NSString *SGLyricsRomanised(NSString *text, BOOL japanese);
// The line in Latin letters: the source's pronunciation where it has one, or SGLyricsRomanised over the line's words.
// nil where it has no letter of another script.
SGKaraokeLine *SGLyricsRomanisedLine(SGKaraokeLine *line, BOOL japanese);
// Whether any of the lines has kana in it.
BOOL SGLyricsLooksJapanese(NSArray<SGKaraokeLine *> *lines);

// Small hiragana over the kanji of a Japanese song's lines, for how they read. Off by default. Only the redesign's lyrics
// view draws it, and it applies at once: the switch posts the notification above.
#define SGKeyLyricsFurigana @"spotifyglass.lyricsFurigana"
// How one run of kanji reads.
@interface SGLyricsReading : NSObject
@property (nonatomic) NSRange range;            // the kanji, in the line's SGKaraokeLineText
@property (nonatomic, copy) NSString *text;     // in hiragana
@end
// Furigana.m: the readings of each line and backing row that has kanji, in order; nil for a song that is not Japanese,
// told by its share of kana. From the source's pronunciation where the line has one that fits it, else the system's
// tokenizer. Offline, safe off the main thread, where it belongs, and kept on each line.
NSMapTable<SGKaraokeLine *, NSArray<SGLyricsReading *> *> *SGLyricsFurigana(NSArray<SGKaraokeLine *> *lines);

// Rhyming words of English lyrics share a color, on a chip of it. Off by default. Only the redesign's lyrics view
// draws it, and it applies at once: the switch posts the notification above.
#define SGKeyLyricsRhymes @"spotifyglass.lyricsRhymes"
@class SGKaraokeWord;
// Rhymes.m: the words that rhyme, each with its rhyme's color, 0 to SGLyricsRhymeColors - 1; nil where none do or the
// lyrics are not English. Offline, and safe off the main thread.
enum { SGLyricsRhymeColors = 6 };
NSMapTable<SGKaraokeWord *, NSNumber *> *SGLyricsRhymes(NSArray<SGKaraokeLine *> *lines);

// Sweeps a line timed only by the line word by word, on the estimate of when each word is sung, as if
// the source had timed them. Off, such a line lights up whole as it starts. Off by default: the
// estimate is a guess dressed up as timing.
#define SGKeyLyricsSimulateWords @"spotifyglass.lyricsSimulateWords"

// How finely a line was timed by where it came from. The words of a line timed by the line are still
// there, each with an estimated time, for a page that wants to sweep them anyway; a line with no time
// at all has start and end 0. Ordered finest first, so a line built from timed words is the default.
typedef NS_ENUM(NSUInteger, SGKaraokeTiming) {
    SGKaraokeTimingWords = 0,   // every word or syllable timed by the source
    SGKaraokeTimingLine,        // the line's start (and maybe its end); the words estimated
    SGKaraokeTimingNone,        // plain text, nothing timed
};

// Which edge a line is laid against. Apple Music puts a duet's second voice against the far one, so
// the two sides of the song read apart; a track sung by one voice stays leading throughout.
typedef NS_ENUM(NSUInteger, SGKaraokeAlign) {
    SGKaraokeAlignLeading = 0,
    SGKaraokeAlignTrailing,
};

@class SGKaraokePiece;

// Times in milliseconds from the start of the track.
@interface SGKaraokeWord : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic) NSInteger start, end;
// Set when nothing separates the word from the one before it, as between Japanese, Chinese or Korean
// syllables: the line lays it flush instead of leaving a space for a word break that is not there.
@property (nonatomic) BOOL joined;
// The source's timed pieces run together into the word (SGKaraokePieceLine), nil for a word that came whole. Not saved.
@property (nonatomic, copy) NSArray<SGKaraokePiece *> *pieces;
@end

// A copy shares the words, the backing and the pronunciation, which nothing changes once a line is
// built; a translation set on the copy leaves the original as it was.
@interface SGKaraokeLine : NSObject <NSCopying>
@property (nonatomic, copy) NSArray<SGKaraokeWord *> *words;
@property (nonatomic) NSInteger start, end;
// The voice singing the line, named as the source names it ("v1", "v2"), nil when it names none.
// SGKaraokeAlignVoices turns these into alignments, and Karaoke tells a duet's singers by them (SingParts.m).
@property (nonatomic, copy) NSString *voice;
@property (nonatomic) SGKaraokeAlign align;
// How finely the source timed it; the words of a line built here from timed words are timed.
@property (nonatomic) SGKaraokeTiming timing;
// The (oh, aye) sung under the line, smaller and dimmer, nil for nearly every line. Its words are
// timed like any other and it is lit by the same sweep, a beat behind the line it hangs off.
@property (nonatomic, strong) SGKaraokeLine *backing;
// How the line sounds, written in the Latin alphabet (Apple Music's pronunciation): its words sung
// at the times of the line's own, each starting with the word it spells, and the backing's under the
// backing. nil where the source has none, or where it reads the same as the line.
@property (nonatomic, strong) SGKaraokeLine *pronunciation;
// The line in another language, the backing's words with it; nil where the source has none.
// Atomic: a translator writes it on main while the lines are measured on another thread.
@property (copy) NSString *translation;
// The translation came from a translator of the lyrics' menu (LyricsTranslation), not from the lyrics' source.
@property (nonatomic) BOOL translationMade;
// The line as its source gave it, where a starred word was filled in (LyricsWords.m) or a lost space put back; nil for every other. A
// translation saved for either text is the line's.
@property (nonatomic, copy) NSString *givenText;
// The chorus the line is part of, counted from 1 as the source names the song's parts; 0 for any other line, and for
// every line of a source that names none.
@property (nonatomic) NSInteger chorus;
@end

// LyricsChorus.m: where the choruses named by the lines are, in time order, each an NSRange of milliseconds. Two that
// follow each other with nothing sung between are one. nil where no timed line is part of a chorus: nothing is guessed.
NSArray<NSValue *> *SGLyricsChoruses(NSArray<SGKaraokeLine *> *lines);
// The start of the first chorus more than a second after `ms`; NSNotFound when none is.
NSInteger SGLyricsNextChorus(NSArray<NSValue *> *choruses, NSInteger ms);

BOOL SGKaraokeHasTranslations(NSArray<SGKaraokeLine *> *lines);
// "en" of "en-GB". Cantonese (yue) is written as Chinese is, zh.
NSString *SGLanguageBase(NSString *tag);
// Takes the lines' translations away when they read as a language the iPhone is not set to. For those that name none: what
// was saved before, and Spicy Lyrics'. One the listener had made stays, as does what is too short to tell.
void SGKaraokeDropForeignTranslations(NSArray<SGKaraokeLine *> *lines);
// `lines` with the words of `to` in each line that has the words of the line at its place in `from`, whatever else a
// copy of it has been given since (a translation), its backing the same way; nil when no line has any.
NSArray<SGKaraokeLine *> *SGKaraokeLinesTakingWords(NSArray<SGKaraokeLine *> *lines, NSArray<SGKaraokeLine *> *from, NSArray<SGKaraokeLine *> *to);
// Whether the two are the same lines at the same times with some of the text changed.
BOOL SGKaraokeOnlyWordsDiffer(NSArray<SGKaraokeLine *> *a, NSArray<SGKaraokeLine *> *b);
// The line as one string, a space between the words that are not joined.
NSString *SGKaraokeLineText(SGKaraokeLine *line);
// The letters and digits of a text alone, lowercased: a pronunciation or a translation equal to its
// line's this way reads the same as the line and is left out.
NSString *SGLyricsBareText(NSString *text);
// The lines as plist values (arrays, dictionaries, strings and numbers) for a file another process reads, as the
// lock screen's large cover does (Vitrine Addon), and back: every field of each line and word, the backing and the
// pronunciation within. A value that does not read gives nil.
NSArray *SGKaraokeLinesPlist(NSArray<SGKaraokeLine *> *lines);
NSArray<SGKaraokeLine *> *SGKaraokeLinesFromPlist(id plist);
// The redesign's lyrics look as plist values, for the lock screen's large cover to draw its lines like the lyrics
// page: "size", "spacing", "blur", "glow" and "wave" (Redesigned/Lyrics/LyricsLook.h), "order" (SGKaraokeText
// values, largest first) and whether the lyrics menu shows "pronunciation" and "translation". Declared here for
// Shared to ask and defined by Redesigned/Lyrics/LyricsLook.m, under either look.
NSDictionary *SGLyricsLookPlist(void);
// When the singing of a line is over: its own end, or its backing's when that runs on past it.
NSInteger SGKaraokeSungEnd(SGKaraokeLine *line);
// The one line a place with room for one names as the one being sung at `ms`. Two voices can sing
// over each other, and a line another voice comes in over keeps its place until it is sung out, so
// this is the earliest line still being sung; between lines, the last one begun; -1 before the first.
// The lock screen and the Live Activity show this one.
NSInteger SGKaraokeLeadLine(NSArray<SGKaraokeLine *> *lines, NSInteger ms);
// Past a line's sung end by this much, with the next line still at least this far off then, the lock screen and the
// Live Activity let the line go until the next one starts.
static const NSInteger SGKaraokeBreakMs = 4000;
// Whether line `index`, the lead line at `ms`, is let go.
BOOL SGKaraokeInBreak(NSArray<SGKaraokeLine *> *lines, NSInteger index, NSInteger ms);
// The ms after `position` at which the lock screen's line can next change, -1 for never: where SGKaraokeLeadLine
// or SGKaraokeInBreak turns over (each line's start, its sung end, and a ms past SGKaraokeBreakMs after that), and
// the word starts of line `wordsOf`, -1 for none. Some are only a wake that finds the same line.
NSInteger SGKaraokeMsToChange(NSArray<SGKaraokeLine *> *lines, NSInteger position, NSInteger wordsOf);
// Whether the text is written in a script that does not space its words, so the pieces of a line
// are words in their own right rather than halves of one.
BOOL SGKaraokeUnspacedScript(NSString *text);
// The text is in a script that leaves no space between words, so a row may break beside it even where nothing
// separates the pieces. Korean spaces its words, and so is not one here.
BOOL SGKaraokeWrapsBetweenPieces(NSString *text);
// Gives every line the alignment its voice earns: the voice heard first leads, the next one to be
// named trails, and any after that lead again. A track naming one voice or none is left alone.
void SGKaraokeAlignVoices(NSArray<SGKaraokeLine *> *lines);

// A color-lyrics body, protobuf or JSON, as lines: timed by the line where Spotify synced it, plain
// (SGKaraokeTimingNone) where it did not; nil for a body with no lines.
NSArray<SGKaraokeLine *> *SGKaraokeLinesFromBody(NSData *body);
// One timed piece of a line as a source sends it, before the pieces are run together into words: its
// text without the spaces around it, when it is sung, and whether a space stood before or after it. A
// piece with no text is a space.
@interface SGKaraokePiece : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic) NSInteger start, end;
@property (nonatomic) BOOL spaceBefore, spaceAfter;
@end
// A line timed by the word from its pieces. A piece with no space between it and the one before runs
// on into that one's word ("wan", "ted" is "wanted"), sung until the later of the two ends; a piece of
// an unspaced script is a word of its own, joined to the one before. The line ends at `end`, or at its
// last word when that is later. nil when no piece has text.
SGKaraokeLine *SGKaraokePieceLine(NSArray<SGKaraokePiece *> *pieces, NSInteger start, NSInteger end);
// The lines with the spaces that their source left out between two words, where one of `texts` has the same letters and a space there;
// nil when none is missing. A word is parted where one of its pieces ends, and keeps their times. `whole`: the pieces are not known, as
// in saved lyrics, so a word that came whole is parted too and its time shared by the letters. Scripts written without spaces stay.
NSArray<SGKaraokeLine *> *SGKaraokeSpacedLines(NSArray<SGKaraokeLine *> *lines, NSArray<NSString *> *texts, BOOL whole);
// Lines timed only by their starts, the words inside them estimated; a ♪ or empty text is a break.
NSArray<SGKaraokeLine *> *SGKaraokeEstimatedLines(NSArray<NSNumber *> *starts, NSArray<NSString *> *texts);
// Lines with no time at all, for lyrics that come as plain text; a ♪ or empty text is dropped.
NSArray<SGKaraokeLine *> *SGKaraokeStaticLines(NSArray<NSString *> *texts);
// The lines without their times, for another recording of the song than the one they were timed for.
NSArray<SGKaraokeLine *> *SGKaraokeLinesUntimed(NSArray<SGKaraokeLine *> *lines);
// Whether a music video this long, in milliseconds, can go by the times of a recording that long. One with an intro or
// another cut cannot, and Spotify's own lyrics for a video come without times.
static inline BOOL SGKaraokeVideoKeepsTimes(NSInteger video, NSInteger recording) {
    return video > 0 && recording > 0 && labs(video - recording) <= 2000;
}
// The finest timing any of the lines has; SGKaraokeTimingNone for none at all.
SGKaraokeTiming SGKaraokeLinesTiming(NSArray<SGKaraokeLine *> *lines);
// The lines in the order they start, lines starting together kept as they came; the array itself when
// it is in order already, which it nearly always is.
NSArray<SGKaraokeLine *> *SGKaraokeInTimeOrder(NSArray<SGKaraokeLine *> *lines);

// nil until the lyrics came. The music video playing has its song's when none came for the video.
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *trackID);
// The track those lines were found for: the video's song when they are its song's, else the track itself.
NSString *SGKaraokeLinesTrack(NSString *trackID);
void SGKaraokeKeepLines(NSString *trackID, NSArray<SGKaraokeLine *> *lines);
// The words of `to` put in the track's kept lines for those of `from` (SGKaraokeLinesTakingWords), once whatever was
// handed to SGKaraokeKeepLines before this is kept. Nothing when the lines kept are other ones.
void SGKaraokeTakeWords(NSString *trackID, NSArray<SGKaraokeLine *> *from, NSArray<SGKaraokeLine *> *to);
// Shared/Pixie/OfflineLyrics.x: the lines Pixie saved for a downloaded track, for when the sources answered nothing
// (offline). YES when it looks, and then `done` comes on the main queue, with nil lines for none; NO at once, and
// `done` never comes, in a build without Pixie's offline lyrics.
BOOL SGPixieSavedLines(NSString *trackID, void (^done)(NSArray<SGKaraokeLine *> *lines, NSString *provider));
// Whether this build has Pixie's offline lyrics (Pixie in the IPA, its lyrics patch applied). Any thread.
BOOL SGPixieOfflineLyricsOn(void);
// Posted on the main queue, object the track's id as SGKaraokePlayingTrack names it, when lines are kept
// for it, and when a look for its lyrics (SGKaraokeLooking) ends with none, so a reader waiting on one
// learns the look is over.
extern NSNotificationName const SGKaraokeLinesKeptNotification;
// Whether the track's lyrics are being asked for at this moment, of the sources or of spclient after
// them: the ask in flight, not the pause before a lost one is asked again. A local file's walk can take
// tens of seconds. A walk LyricsSources runs for Spotify's own request is not seen here. Main queue.
BOOL SGKaraokeLooking(NSString *trackID);
// The headers spclient needs to answer a request as the signed-in app, read off Spotify's own requests:
// `use` runs at once when one has been seen, else with the first. Never logged or stored. Main queue.
void SGSpclientHeaders(void (^use)(NSDictionary<NSString *, NSString *> *headers));
// Asks spclient for a track's lyrics once, with the headers of Spotify's own requests, for when no
// page of Spotify's has asked for them, e.g. with the app in the background. May be called from inside
// SGKaraokeLinesKeptNotification: a track nothing was found for is not looked up again for a few seconds.
void SGKaraokeRequestLyrics(NSString *trackID);
// Whether lyrics are caught and kept in this launch: something read them when Spotify started.
BOOL SGKaraokeRuns(void);
// Called just before a write to a setting of the lock screen's artwork or of Karaoke that can be the only thing reading
// the lyrics: with none caught in this launch, one that needs them waits for a restart (SGRestartWillChange). Main thread.
void SGKaraokeReaderWillChange(void);
// Asks Spotify's JSON lyrics for the track once, and keeps its lines only if they are more finely
// timed than the ones kept: the lyrics view was left with plain text, and Spotify may have it timed.
void SGKaraokeAskSpotifyForTiming(NSString *trackID);
// Forgets the track's lines and, for the track playing, asks for them again as on a first play: the sources'
// order walked, then Spotify's own weighed against the answer. While a look for it is out (SGKaraokeLooking),
// that is done once the look ends, its answer dropped from the sources' kept ones first. Main queue.
void SGKaraokeAskAgain(NSString *trackID);
// The same for every track with lines kept but the ones in `but`, and for those found to have none unless the sources still
// keep that answer. Main queue.
void SGKaraokeAskAllAgain(NSSet<NSString *> *but);
BOOL SGEeveeSpotifyInjected(void);
// EeveeSpotify is injected and answers Spotify's lyrics, by its own settings (lyricsSource, and
// patchType in its Reincarnated fork). Both answering the same request froze Spotify after launch, so
// then the mod's sources and its own requests for Spotify's lyrics stand aside (LyricsSources'
// SGLyricsEnabled, SGKaraokeRequestLyrics). Its settings are read once, as it reads them at launch.
BOOL SGEeveeLyricsOn(void);
// The Lyrics page's "Use these sources anyway", for an EeveeSpotify whose settings read wrong.
#define SGKeyLyricsBesideEevee @"spotifyglass.lyrics.besideEevee"
// SGEeveeLyricsOn, unless the user asked for the mod's sources beside it.
BOOL SGLyricsStandAsideForEevee(void);
// The base62 id, a local file's lyrics key (Shared/LocalFiles), nil before the player reported.
NSString *SGKaraokePlayingTrack(void);
// The same of a state reported. As a song begins, observers are told before the player itself names it.
NSString *SGKaraokeTrackIn(SPTPlayerState *state);
NSInteger SGKaraokePositionMs(void);     // negative when unknown
// The Lyrics page's General delay: every line shows this many ms later than the song, for headphones that play
// behind it. Whatever times lines against the position compares them with the position less this, and a
// tap on a line seeks to its start plus this. Read at every call, so a change applies at once. It is that Delay
// plus the playing song's own offset (below), so every reader of it times that song the same.
#define SGKeyLyricsDelay @"spotifyglass.lyricsDelay"
NSInteger SGKaraokeDelayMs(void);
// An audio output's own delay, which stands in for the General delay whenever it plays (LyricsDelay.m): a list of the last 20
// outputs given one, by the audio session port's UID (SGKeepFor). Negative for an output without one, and setting that
// forgets it. Set on the main thread, read on any.
#define SGKeyLyricsOutputDelays @"spotifyglass.lyricsOutputDelays"
NSInteger SGLyricsOutputDelayMs(void);
void SGLyricsSetOutputDelayMs(NSInteger ms);
// The delay of the output playing, its own or the general one, without the song's offset.
NSInteger SGLyricsDelayMs(void);
// Posted on the main thread when another output or a change of a setting moves SGKaraokeDelayMs, for what sleeps until the
// next line. A new song's offset comes with the song.
#define SGLyricsDelayDidChangeNotification @"SGLyricsDelayDidChange"
void SGLyricsDelayMoved(void);
// One song's offset, in ms and with the same sign as the Delay (positive shows its lines later), set from the
// redesigned player's ⋯. Kept as track id -> ms for the last 300 songs given one; 0 forgets the song's.
#define SGKeyLyricsTrackOffsets @"spotifyglass.lyricsTrackOffsets"
#define SGKeyLyricsTrackOffsetOrder @"spotifyglass.lyricsTrackOffsetOrder"   // the ids, oldest first
static const NSInteger SGLyricsTrackOffsetLimitMs = 2000;
NSInteger SGLyricsTrackOffsetMs(NSString *trackID);
void SGLyricsSetTrackOffsetMs(NSString *trackID, NSInteger ms);
void SGKaraokeSeek(NSInteger ms);
id SGKaraokePlayer(void);                // SPTEsperantoPlayer, nil before the app asked it for its state
// A track the player has reported, by its base62 id; nil for one it has not played this session.
@class SPTPlayerTrack;
SPTPlayerTrack *SGKaraokeTrackFor(NSString *trackID);
// Keeps a track seen elsewhere, by its base62 id, so a source can name it before the player has reported it.
void SGKaraokeRememberTrack(SPTPlayerTrack *track, NSString *trackID);
