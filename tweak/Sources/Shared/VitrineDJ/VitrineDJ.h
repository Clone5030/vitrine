// Vitrine DJ: a DJ of the mod's own, for accounts Spotify's server gives none. It plays short sets of songs, each from
// one of the listener's own mixes, a radio or a chart (SGDJSets.h), in the player screen Spotify made for its DJ, and
// takes Spotify's DJ's place wherever that is started: Home, Search, the player's DJ button and a row in Your Library.
// A voice says which song starts a set (SGDJVoice.h).
#import <UIKit/UIKit.h>
@class SGModSection, UIMenuElement;

#define SGKeyVitrineDJ @"spotifyglass.vitrineDJ"
// {recent: the songs played lately, oldest first; said, sets and nights: as SGDJMemory.h has them; accounts: what the DJ
// learned, by account, as SGDJLearning.h has it}
#define SGKeyVitrineDJMemory @"spotifyglass.vitrineDJ.memory"
// The listener's own songs while a session plays, as SGDJKeeper.h stores them.
#define SGKeyVitrineDJQueues @"spotifyglass.vitrineDJ.queues"
// Who picks the songs for a request in words: an AI provider's id (SGAIListProviders in LyricsTranslation.h), on the
// listener's own key. Unset: Spotify's search. Read at each request.
#define SGKeyVitrineDJRequests @"spotifyglass.vitrineDJ.requests"

// The voice, off until switched on.
#define SGKeyVitrineDJVoice @"spotifyglass.vitrineDJ.voice"
// Of which sets it says something: an SGDJTalks (SGDJShow.h), 0 for every set.
#define SGKeyVitrineDJTalks @"spotifyglass.vitrineDJ.talks"

// Who words the introductions: SGDJWordsApple for Apple Intelligence on the iPhone, or an AI provider's id as above. Unset: the
// ready-made lines, which also stand in whenever the AI is late or its words cannot be used.
#define SGKeyVitrineDJWords @"spotifyglass.vitrineDJ.words"
#define SGDJWordsApple @"apple"
// The listener's name, for some of the greetings; unset for none. It is never sent anywhere, and settings files leave it out.
#define SGKeyVitrineDJName @"spotifyglass.vitrineDJ.name"

// Whether some sets are of Christmas or Halloween music in the season: an SGDJHoliday (SGDJSeason.h), 0 for automatic.
#define SGKeyVitrineDJHoliday @"spotifyglass.vitrineDJ.holiday"

// Whether a song of the DJ's own choice with a long intro starts near the singing (SGDJSinging.h), off until switched on.
#define SGKeyVitrineDJSinging @"spotifyglass.vitrineDJ.singing"

// Whether the DJ goes on when an album or playlist is over, in place of Spotify's autoplay, off until switched on.
#define SGKeyVitrineDJAfter @"spotifyglass.vitrineDJ.after"

// Song match (SGDJMatches.h), off until switched on, and which file it uses: 0 for 500,000 songs, 1 for 1 million.
#define SGKeyVitrineDJMatch @"spotifyglass.vitrineDJ.match"
#define SGKeyVitrineDJMatchFile @"spotifyglass.vitrineDJ.match.file"

// Whether it is switched on and this Spotify has all it needs.
BOOL SGVitrineDJOn(void);

// Plays a set, in place of whatever plays: songs for `request` (what the user asked the DJ for), or the DJ's own pick.
// Main queue.
void SGVitrineDJStart(NSString *request);
SGModSection *SGVitrineDJSettingsSection(void);
// A shortcut's start, for LiveActivity.x: `ask` is an id of its own and, after a space, the request, if any. Asked again with the same `ask`
// until `reply` holds "said", once a set plays or the songs asked for are in the queue, or "failed" with why nothing does. Main queue.
void SGVitrineDJShortcut(NSString *ask, NSMutableDictionary *reply);
// Who words the introductions, nil for the ready-made lines.
NSString *SGDJWriter(void);

// For the player (DJLabels.x). Main queue.
NSString *SGVitrineDJReason(void);            // why the set that plays was picked, nil when that is not known
NSArray<UIMenuElement *> *SGVitrineDJMenu(void);
BOOL SGVitrineDJPlays(void);                  // whether the DJ plays
BOOL SGVitrineDJCanRefuse(void);              // whether the song that plays is one the DJ chose
void SGVitrineDJRefuse(void);                 // goes on to the next song, and the DJ does not pick this one again
void SGVitrineDJReasonChanged(void);          // DJLabels.x shows it anew

// The lines that the DJ said of its last sets, and what it says besides an introduction (SGDJVoice.m). Main queue.
NSArray<NSString *> *SGDJSaid(void);
void SGDJSay(NSArray<NSString *> *lines);
