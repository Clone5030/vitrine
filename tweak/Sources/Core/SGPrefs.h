// The mod's own settings, in Spotify's NSUserDefaults. Every key is declared by the feature that
// owns it, in that feature's header, and starts with "spotifyglass.": Reset all settings on the Mod
// page sweeps by that prefix and knows no key by name. The accessors here are what the hooks and the
// pages share.
#ifdef __OBJC__
#import <Foundation/Foundation.h>

// Set by the reset, after the sweep: an unset switch then reads off rather than the way the build
// came, so a reset is stock Spotify, for every switch there is and every one added later.
#define SGKeyStock @"spotifyglass.stock"

BOOL SGFlag(NSString *key, BOOL fallback);
BOOL SGEnabled(NSString *key);   // an unset switch is on
BOOL SGHidden(NSString *key);    // an unset switch is off
void SGSetEnabled(NSString *key, BOOL on);

// A setting picked from a list, stored as the index into it; the choice rows of
// Settings/SGModPage.h write these.
NSInteger SGInt(NSString *key, NSInteger fallback);
void SGSetInt(NSString *key, NSInteger value);

// What -stringForKey: answers (a string as it is, a number as its stringValue, else nil), kept like the switches.
// A writer of such a key calls SGPrefsChanged() after its write, as SGSetInt does.
NSString *SGString(NSString *key);
// What -arrayForKey: answers (an array as it is, else nil), kept like the switches; same rule for its writers.
NSArray *SGArray(NSString *key);

// The accessors keep what they read until the defaults change. This drops it.
void SGPrefsChanged(void);
// Runs `changed` after every defaults write, on the thread that wrote. What the accessors kept is dropped before (not
// for SGPrefsWriteUnmemoized), once for all who ask here; an NSUserDefaultsDidChangeNotification observer of one's own
// would have to drop it again, as those are not called in a set order. Compare there, and hand to main without waiting
// only what moved (AGENTS.md).
void SGObservePrefs(void (^changed)(void));
// Runs `write`, whose defaults writes go to keys the accessors never read (a counter, the last track), without
// dropping what they keep: the change notification such a write posts, on this thread before it returns, is
// passed over, as is any SGPrefsChanged() made inside. Nothing in `write` may change a key the accessors read.
void SGPrefsWriteUnmemoized(void (^write)(void));

// A yes or no that `ask` works out from several of the switches above ("is any of this page's on"), kept in `kept` until
// the defaults change: for a hook that runs on every cell or layout of the app. `kept` starts zeroed. Main thread only.
typedef struct {
    NSUInteger generation;
    BOOL yes;
} SGPrefsAnswer;
BOOL SGPrefsAnswered(SGPrefsAnswer *kept, BOOL (*ask)(void));

// A list of things that each have settings of their own (a song, an audio output), oldest first under `key`: an entry is
// a dictionary with the thing's name in it as "id". Keeping one again makes it the newest, past `limit` the oldest goes,
// and nil forgets it. The accessors above never read such a key.
NSDictionary *SGKeptFor(NSString *key, NSString *identifier);
void SGKeepFor(NSString *key, NSString *identifier, NSDictionary *entry, NSUInteger limit);

// Overrides of Spotify's remote-config flags, stored under SGFlagOverridePrefix + flag key;
// nil keeps Spotify's value. Shared/Flags reads them, the All flags page and flag rows write them.
extern NSString *const SGFlagOverridePrefix;
id SGFlagOverride(NSString *key);
void SGSetFlagOverride(NSString *key, id value);

// Moves a stored setting to another key, once: nothing happens unless `from` is set and `to` is not.
// A feature that leaves Redesigned/ for Shared/ loses the ".redesign." from its keys this way, so the
// switch someone already flipped is still the one they get.
void SGMigrateKey(NSString *from, NSString *to);

// The settings Spotify runs with until it restarts. Whoever writes one calls the first just before the write: `value`
// reads the setting as it is, and its first answer since launch is what Spotify runs with. The count is how many read
// otherwise now, so a setting put back no longer counts. A flag's override is kept by SGSetFlagOverride itself.
// Main thread only.
void SGRestartWillChange(NSString *setting, id (^value)(void));
NSUInteger SGRestartCount(void);
// Run on the main queue after each such write, set by the bar that shows the count (Settings/SGRestartBar.m).
extern void (^SGRestartMayHaveChanged)(void);

// Quits Spotify so the hooks read the switches afresh on the next launch; the writes reach cfprefsd first.
void SGRestartSpotify(void);
// The same, with `last` run once everything has saved: a reset, whose sweep a save after it would undo.
void SGRestartSpotifyAfter(void (^last)(void));
// Posted on main right before that exit, which sends no UIApplicationWillTerminateNotification, nor that Spotify leaves
// the front. Whoever saves only at one of those saves at this too, and has it on disk when its observer returns (queue:nil);
// what it writes to the defaults is seen to here.
extern NSNotificationName const SGWillRestartNotification;

// Whether a key of the mod's belongs to this install rather than to its user's choices: a token or session a
// service handed this install, a counter, a timestamp, a cache, or the record of what it has already shown.
// Such keys stay out of a settings export, are kept through an import, and are left out of the diagnostics.
BOOL SGPrefsKeyIsInstallState(NSString *key);
#endif

// Apple Music's current dark-mode blue (Assets.car UIAppearanceDark systemBlueColor; light mode is 0x0088FF, which
// would need updating if Vitrine or Spotify ever supports light appearance) and classic red, 0xRRGGBB, offered under
// either look's accent color.
#define SGAppleMusicBlue 0x0091FF
#define SGAppleMusicRed 0xFA2D48
// Spotify's own green, the token either look's accent replaces.
#define SGSpotifyGreen 0x1ED760
