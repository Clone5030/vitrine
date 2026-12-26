// Vibrations (Mod Settings > Vibrations), under either look: the Taptic Engine answering
// what a finger does to playback (Controls), and playing along with the music (Music Haptics).
//
//     SGFeedback.m         which tap each kind of control gets, played while Controls is on
//     ControlHaptics.x     the player's and the now playing bar's controls, the scrubber, the cover swipes, the gestures
//     TabHaptics.m         the tab bar's tabs, under either look
//     MusicHaptics.x       Spotify's audio output listened to, and Core Haptics played along with it
//     SGMusicAnalyzer.m    the listening: taps and a rumble out of the samples
//     SystemMusicHaptics.x iOS's own Music Haptics given the song's Apple Music id or ISRC (In the Background)
//     SpotifyISRC.m        a track's ISRC asked of Spotify, one request for all who want it
//     SGHapticTrack.m      the pure steps behind it: Spotify's extended metadata asked and read, Apple's songs matched
//     HapticsSettings.m    the Vibrations page: its cards, each one's strength, what Music Haptics follows, its two
//                          switches, and the move to them from the one choice of before
//     SGVibrationsPreview.m the rings at the top of the page, which ripple and play the first feature on when tapped
//
// Everything on them applies at once, without a restart. Everything hooked is Spotify's own (its controls
// by accessibility identifier, its scrubber, its cover and title lists, its audio unit), so all of it works
// on Spotify's own screens and on the redesign's alike. The redesigned lyrics page's tap to seek plays its
// feedback from Redesigned/Lyrics/SGRKaraokeView.m.
// Threading: main thread only.
#import <UIKit/UIKit.h>

#define SGKeyControlHaptics @"spotifyglass.haptics.controls"
// A tap as a finger opens another tab, while Controls is on. On until switched off, as Controls is.
#define SGKeyTabHaptics @"spotifyglass.haptics.controls.tabs"
// Music Haptics, the mod's own, worked out from the sound while Spotify is in front. Off until switched on.
#define SGKeyMusicHaptics @"spotifyglass.haptics.music"
// In the Background: the song named to iOS's own Music Haptics, which plays on the lock screen and in other apps
// too. Off until switched on.
#define SGKeyMusicHapticsBackground @"spotifyglass.haptics.music.background"
// The one choice of before the two switches, None 0, Generated 1 or Native iOS 2; SGMigrateMusicHaptics moves it.
#define SGKeyMusicHapticsMode @"spotifyglass.haptics.music.mode"
// How hard the taps are, a percentage within the range below; 100 is the feel each shipped with.
#define SGKeyControlStrength @"spotifyglass.haptics.controls.strength"
#define SGKeyMusicStrength @"spotifyglass.haptics.music.strength"
// What Music Haptics plays along with, an SGMusicFollows.
#define SGKeyMusicFollows @"spotifyglass.haptics.music.follows"
// What the keys were called while this was the redesign's alone; the %ctors move them over.
#define SGKeyControlHapticsWas @"spotifyglass.redesign.haptics.controls"
#define SGKeyMusicHapticsWas @"spotifyglass.redesign.haptics.music"
#define SGKeyControlStrengthWas @"spotifyglass.redesign.haptics.controls.strength"
#define SGKeyMusicStrengthWas @"spotifyglass.redesign.haptics.music.strength"
#define SGKeyMusicFollowsWas @"spotifyglass.redesign.haptics.music.follows"

// Controls go softer only: most of their taps are UIKit's at full intensity already. Music Haptics goes
// either way: at 200% the rumble reaches 0.7 of the Taptic Engine's most, and most taps their most.
enum {
    SGControlStrengthMin = 10, SGControlStrengthMax = 100,
    SGMusicStrengthMin = 20, SGMusicStrengthMax = 200,
    SGStrengthStep = 10,
};

typedef NS_ENUM(NSInteger, SGMusicFollows) {
    SGMusicFollowsEverything,   // a tap on each kick and snare, and the rumble under the bass
    SGMusicFollowsBeat,         // a tap on each kick and snare, no rumble
    SGMusicFollowsBass,         // a tap on each kick, and the rumble
};

typedef NS_ENUM(NSInteger, SGFeedback) {
    SGFeedbackPlay,      // playback starts
    SGFeedbackPause,     // playback stops
    SGFeedbackSkip,      // previous, next, a jump in the song (a double tap, a lyric line)
    SGFeedbackToggle,    // shuffle, repeat
    SGFeedbackAdd,       // the add button: liked songs, a playlist
    SGFeedbackGrab,      // a finger takes the scrubber
    SGFeedbackDetent,    // the scrubber passing a tenth of the song, the volume a tenth, a cover swipe passing halfway
    SGFeedbackEdge,      // the scrubber reaching the start or the end
    SGFeedbackRelease,   // the scrubber let go
    SGFeedbackTab,       // another tab opened
    SGFeedbackMark,      // the scrubber passing a mark on its bar (a chorus)
    SGFeedbackFull,      // the volume reaching its most
};

// Plays `feedback` while Controls is on.
void SGPlayFeedback(SGFeedback feedback);
// A finger's tap on a tab of `stockBar`, Spotify's own bar: made before Spotify is given the tap, and done with after,
// which plays SGFeedbackTab when another tab opened or the open page's list went to its top (TabHaptics.m). nil while
// Tabs is off.
@interface SGTabTap : NSObject
@end
SGTabTap *SGTabTapBegan(UIView *stockBar);
void SGTabTapDone(SGTabTap *tap);
// The same tap for a tab of the mod's own, which opens a link and changes no tab of Spotify's.
void SGPlayTabFeedback(void);
// Wakes the Taptic Engine for feedback about to follow quickly (a finger on the scrubber).
void SGPrepareFeedback(SGFeedback feedback);

// The two Music Haptics switches. Both may be on: while iOS plays its haptic track for the song (In the
// Background), the mod's own stays quiet; while Spotify is in front and iOS has none, the mod's own plays.
// In the Background reads off below iOS 18, which has no Music Haptics. Main thread.
BOOL SGMusicHapticsOn(void);
BOOL SGMusicHapticsInBackground(void);
// Whether iOS lists this install for Music Haptics: MusicHapticsSupported, which only Vitrine's IPA build writes
// into Info.plist. Without it In the Background has nothing to hand the song to.
BOOL SGMusicHapticsListedByInstall(void);
// The LiveContainer host bundle, if running under LiveContainer.
NSBundle *SGHostBundle(void);
BOOL SGIsLiveContainer(void);
// The choice of before moved to the switches, once: Generated turns Music Haptics on, Native iOS In the
// Background, None neither. Each reader of the switches calls it first, since none can know it runs first.
void SGMigrateMusicHaptics(void);
// Posted on the main thread when either switch flips; both engines take it up at once.
extern NSNotificationName const SGMusicHapticsSwitchesChangedNotification;
// From SystemMusicHaptics.x: YES while iOS reports the named song playing, and for a short while as it asks
// and names one, so the mod's own stays quiet and the two never play at once. Main thread.
void SGMusicHapticsSetSystemCovers(BOOL covers);
// As it was last set. A change posts SGSystemMusicHapticsChangedNotification.
BOOL SGMusicHapticsSystemCovers(void);
// From its strength and its choice of what to follow: reads them again, for the next tap.
void SGMusicHapticsSettingsChanged(void);
// The taps of a bar under the finger, at its place from 0 to 1: the grab, then one at each tenth and at either end
// (ControlHaptics.x). Each bar keeps its own SGScrub, as two can be held at once. `song`: the bar is the song's, which the
// marks below are on; the volume's is not, and its full end has a tap of its own. Main thread.
typedef struct {
    int tenth;
    float at;
    BOOL atEdge, song;
    NSUInteger ticks;
} SGScrub;
void SGScrubBegan(SGScrub *scrub, float position, BOOL song);
void SGScrubMoved(SGScrub *scrub, float position);
// The places marked on the bar of the song playing, 0 to 1, nil for none: a tap as the scrubber passes one.
void SGScrubSetMarks(NSArray<NSNumber *> *marks);
// Whether the move to `to` has passed a mark since `at`, for a bar that plays its own taps: `at` is where the last such
// question left the finger, and follows it but for a finger resting on a mark.
BOOL SGScrubPassedMark(float *at, float to);

// The relay went quiet or came back (SGHapticRelayQuiet): whether Spotify's output is listened to is decided again.
void SGMusicHapticsRelayQuietChanged(void);
// One kick of the mod's own at its strength, with the rumble under it unless it follows the beat alone, played
// at once: the Vibrations preview's tap. Nothing while the mod's own is not listening.
void SGMusicHapticsPreview(void);
// Each tap the mod's own plays from now on is handed to `watcher` on the main thread as it is felt, with its
// intensity before the strength, 0 to 1; nil stops it. Main thread.
void SGMusicHapticsWatchTaps(void (^watcher)(float intensity));
// What iOS's own Music Haptics is doing, for the settings to read out: SystemMusicHaptics.x sets it. Main thread.
NSString *SGMusicHapticsStatus(void);
void SGSetMusicHapticsStatus(NSString *status);
// Whether Music Haptics is on in Settings > Accessibility, as SystemMusicHaptics.x last read it, YES until it has.
// A change posts SGSystemMusicHapticsChangedNotification, for the page to show or hide its note. Main thread.
BOOL SGSystemMusicHapticsOn(void);
void SGSetSystemMusicHapticsOn(BOOL on);
extern NSNotificationName const SGSystemMusicHapticsChangedNotification;

// A Spotify track URI's ISRC from Spotify's own metadata (SpotifyISRC.m), nil for none, on the main queue.
// Kept for the last 100 tracks; `tries` asks again 4 s apart when Spotify does not answer. Everyone who asks
// while a request for the track is out shares its answer.
void SGSpotifyISRC(NSString *uri, NSUInteger tries, void (^done)(NSString *isrc));
// The ISRC when it is one of those kept, with nothing asked; nil when it is not, or has none.
NSString *SGKnownISRC(NSString *uri);

// A strength key's percentage as a factor, 1 for 100%, kept within its range.
double SGHapticsStrength(NSString *key);
SGMusicFollows SGMusicHapticsFollows(void);

// The Vibrations page, linked from Mod Settings' main page: the preview, then a card for Controls and one for Music
// Haptics, each opening out into its settings while it is on.
UIViewController *SGVibrationsSettingsPage(void);
// On while any of its features is, for the main page's row.
NSString *SGVibrationsSummary(void);
