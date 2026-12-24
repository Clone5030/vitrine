// Spotify's preferences object, the one Settings > Playback reads and writes, captured as Spotify makes it at launch
// (SpotifyPrefs.x). Lossless lowers the streaming quality through it, AutoMix sets Automix and Crossfade, and
// AdBlock/Crossfade.x hooks it.
#import <Foundation/Foundation.h>

@interface _TtC31Preferences_CorePreferencesImpl28SPTPreferencesImplementation : NSObject
- (NSInteger)audioPlayBitrate;
- (NSInteger)audioPlayBitrateNonMetered;
- (void)setAudioPlayBitrate:(NSInteger)level;
- (void)setAudioPlayBitrateNonMetered:(NSInteger)level;
- (BOOL)audioAutomix;
- (void)setAudioAutomix:(BOOL)on;
- (BOOL)audioCrossfade;
- (void)setAudioCrossfade:(BOOL)on;
- (NSInteger)audioCrossfadeTime;   // milliseconds
- (void)setAudioCrossfadeTime:(NSInteger)milliseconds;
- (NSInteger)playbackSpeed;        // percent, 100 at normal speed
@end
@compatibility_alias SPTPreferences _TtC31Preferences_CorePreferencesImpl28SPTPreferencesImplementation;

// Nil until Spotify has made the object and read its user's settings into it, about 3 s into a launch:
// before that every user setting reads 0, which is not the user's.
// Each getter runs on Spotify's CoreThread, and the caller waits for it. That thread can be held up as the sound starts: main then
// waited for 9 s, until CoreAudio gave up on the start and aborted Spotify (once, in the simulator, 2026-12-24). So nothing that comes with a song or a timer reads one on main: it uses this queue.
SPTPreferences *SGSpotifyPreferences(void);
dispatch_queue_t SGSpotifyPreferencesQueue(void);   // serial

// Automix and Crossfade as they were last read: once the settings are in, after each change, and when asked to. Main thread, and nothing waits.
typedef struct { BOOL known, automix, crossfade; NSInteger milliseconds; } SGSpotifyBlends;
SGSpotifyBlends SGSpotifyKeptBlends(void);
void SGSpotifyReadBlends(void);   // any thread
