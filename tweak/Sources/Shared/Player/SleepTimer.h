// The sleep timer, the mod's own, under either look: it pauses Spotify at a time, at the end of the track
// playing, or at the end of the album or playlist playing, and over the last seconds before that (the Fade
// out choice, 30 s unless picked) it fades the sound out through the mod's own gain (SGPlayerSetGain), not
// the system volume. A second after the pause the gain is back to normal, so the next play is at full
// volume. The Live Activity's Timer tab, the Sleep Timer shortcut and its Control Center control set it
// (Shared/LiveActivity), and the card reads it back.
//
// It lasts until it is up or canceled, or Spotify quits; nothing is stored but the fade's length
// and, for an episode it ended, the place it was set (EpisodeStep.h). While one
// is set a timer checks it on the main thread, playing or paused: four times a second once the fade is near. It is
// a strict GCD timer, since the main run loop's own are throttled while the screen is off.
//
// Threading: main thread only.
#import <Foundation/Foundation.h>

@class SPTPlayerState;

typedef NS_ENUM(NSInteger, SGSleepTimerMode) {
    SGSleepTimerOff = 0,
    SGSleepTimerAtTime,      // at SGSleepTimerEnd()
    SGSleepTimerEndOfTrack,  // just before the end of the track playing when it was set
    SGSleepTimerEndOfAlbum,  // just before the end of the last track of the album or playlist playing
    SGSleepTimerEndOfChapter,// just before the end of the podcast chapter playing when it was set
};

// The fade's length, an index into SGSleepTimerFadeNames() (Player page, Sleep timer section). Read
// on every check, so a change applies to a timer already running. For a time it fades over the last seconds
// before the end; at the end of the track or the album over the last seconds of the (last) track, by the
// player's position and the track's length, and over the whole track when the track is shorter.
#define SGKeySleepTimerFade @"spotifyglass.sleepTimer.fade"
NSArray<NSString *> *SGSleepTimerFadeNames(void);
// The index picked, the default for none or one out of range.
NSInteger SGSleepTimerFadeChoice(void);
// The fade picked, in seconds; 0 for Off, which pauses at full volume.
NSTimeInterval SGSleepTimerFade(void);

SGSleepTimerMode SGSleepTimerCurrentMode(void);
// The end of an SGSleepTimerAtTime timer, nil for the others.
NSDate *SGSleepTimerEnd(void);

// Sets a timer up `seconds` from now (SGSleepTimerAtTime, `seconds` then counting) or at the end of the
// track or the album (`seconds` ignored), in place of any set before. SGSleepTimerOff cancels.
void SGSetSleepTimer(SGSleepTimerMode mode, NSTimeInterval seconds);
// Gives an in-flight async clear of Spotify's native timer a short grace period so it cannot cancel ours.
void SGSleepTimerNoteNativeCleared(void);
// The mod is about to skip a segment by itself: End of chapter pauses if that passes the chapter's end, where it
// follows the listener's own seek into the next one.
void SGSleepTimerNoteSkip(void);
// The mod is about to step back to `seconds` by itself: End of chapter keeps its chapter if that is before its start.
void SGSleepTimerNoteStepBack(double seconds);
// Moves an SGSleepTimerAtTime timer's end `seconds` on; starts one from now when none is set or another kind is.
void SGSleepTimerAdd(NSTimeInterval seconds);

// A strict timer that calls `check` on the main thread each time SGSleepTimerCheckIn says, once; canceled with
// dispatch_source_cancel.
dispatch_source_t SGSleepTimerMake(dispatch_block_t check);
void SGSleepTimerCheckIn(dispatch_source_t timer, NSTimeInterval seconds);
// How long the next check can wait: a quarter second once the fade is within a second, 5 s at most before that, and
// for a time still far off until just before the longest fade. `left` is the time to the pause, negative while it is
// not in sight. Seconds `ofTrack` pass faster at speed, and the speed can rise with no state report (a hold on the
// cover), so those are waited for as at the fastest speed. A state report brings a check back (the timers' observers).
NSTimeInterval SGSleepTimerWait(NSTimeInterval left, NSTimeInterval fade, BOOL ofTrack);

// What the timer goes by, here for harness/sleep-timer to check on the Mac.
//
// The gain `left` seconds before the pause, fading over `fade` seconds: 1 until the fade, then down by the
// same number of decibels each second, 60 dB over the fade, which the ear hears as an even fade. 1 all the
// way when `fade` is 0.
float SGSleepTimerGain(NSTimeInterval left, NSTimeInterval fade);
// Whether the playing track is the last of its album or playlist: no track of the context follows it in
// the state's tracks to come (tracks queued by hand and autoplay's don't count), or it repeats by itself. With
// the album on repeat there is always one to come: the timer turns repeat off while it waits for the end.
BOOL SGSleepTimerOnLastOfContext(SPTPlayerState *state);
// Seconds of the playing track left, by the player's position and the track's length; -1 when either is
// not known. Spotify's own timer's End of track fades by it too (SpotifySleepTimer.m).
NSTimeInterval SGSleepTimerTrackLeft(SPTPlayerState *state);
