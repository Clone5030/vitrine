// AutoMix (Mod Settings > AutoMix), under either look: Spotify's own Automix and Crossfade, which its player core
// does by itself, set from one page. Every write goes through Spotify's preferences object, so Settings >
// Playback reads the same values. The mod keeps only what Spotify has no setting for: the switch, the style to
// apply while it is off, and the settings it found when it was turned on.
//
// Turning the switch off puts Spotify's three settings back as they were when it was turned on. While it is on,
// both pages write the same object, so a change made in Spotify's Playback page counts as AutoMix's and goes too.
//
//     AutoMix.x           Spotify's product state, captured; the switch's writes, through Shared/SpotifyPrefs;
//                         the probe, one log line per track change while the switch is on
//     AutoMixSettings.m   its page
#import <UIKit/UIKit.h>

#define SGKeyAutoMix @"spotifyglass.automix"
// SGAutoMixStyle, applied as the switch goes on and kept while it is off.
#define SGKeyAutoMixStyle @"spotifyglass.automix.style"
// Followed by a dot and the account (SGAccount): Spotify's [automix, crossfade, crossfade time] from before the switch
// went on there; set only while it is on.
#define SGKeyAutoMixSaved @"spotifyglass.automix.saved"

typedef NS_ENUM(NSInteger, SGAutoMixStyle) { SGAutoMixBeatMatched, SGAutoMixCrossfade };

// Spotify's own playback settings, read and written through its preferences object.
typedef struct {
    BOOL automix;
    BOOL crossfade;
    NSInteger milliseconds;   // the crossfade's length; Spotify's slider moves in whole seconds
} SGTransitionSettings;

// NO until Spotify has read its user's settings, a few seconds into the launch (SGSpotifyPreferences).
BOOL SGTransitionSettingsRead(SGTransitionSettings *settings);
// What was last read of them, for a page that asks every second: nothing waits, and they are read again.
BOOL SGTransitionSettingsKept(SGTransitionSettings *settings);
BOOL SGTransitionSettingsWrite(SGTransitionSettings settings);

// The switch's work: saves Spotify's settings and applies the style, or puts them back.
void SGAutoMixApply(BOOL on);
// On SGSpotifyPreferencesQueue, once Spotify's settings are read: SGAutoMixApply for a switch flipped before they were.
void SGAutoMixReconcile(void);
// The style in effect: Spotify's Automix while the switch is on, the stored one while it is off.
SGAutoMixStyle SGAutoMixCurrentStyle(void);
void SGAutoMixSetStyle(SGAutoMixStyle style);
void SGAutoMixSetSeconds(NSInteger seconds);
// YES on a Premium account, or a Free one under Spoof Premium; YES too before the product state is known.
BOOL SGAutoMixAccountAllows(void);

// What Spotify's product state says of the account under a key, as its own pages read it; nil before it is known.
NSString *SGAccountAttribute(NSString *key);
// Spotify's product state, nil before the account is known. A write changes its own value at once, tells the observers and the
// player's core, and then sends the change to the account; `completion` gets 0 for an answer from 200 to 299.
@interface SPTCoreProductState : NSObject
- (NSString *)stringForKey:(NSString *)key;
- (void)writeStringToBackend:(NSString *)value forKey:(NSString *)key completion:(void (^)(NSInteger error))completion on:(dispatch_queue_t)queue;
- (void)addObserver:(id)observer on:(dispatch_queue_t)queue;   // held weakly
- (void)removeObserver:(id)observer;
@end
SPTCoreProductState *SGProductState(void);

UIViewController *SGAutoMixSettingsPage(void);
NSString *SGAutoMixSummary(void);   // On or Off, beside the root page's row
