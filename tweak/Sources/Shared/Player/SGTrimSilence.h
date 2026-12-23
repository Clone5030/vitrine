// Shortens long pauses in speech, between Spotify's mixer and the rest of the chain (SpeedPitch.x). It listens to what
// it pulls: once a pause has lasted kHead it pulls faster than it plays, and when the next word turns up in what it
// holds, or it holds a second, it goes there in one short crossfade. A pause never gets shorter than kHead + kTail.
//
// What counts as a pause follows the show: near its own noise floor and well under its speech. A bed of music under a
// pause is left alone (its level moves or it has tones).
//
// Threading: SGTrimSilencePull runs on one render thread, and allocates nothing, takes no lock and sends no message.
// Everything else is any thread.
#import <AudioToolbox/AudioToolbox.h>
#import <stdbool.h>

typedef struct SGTrimSilence SGTrimSilence;
// As SGPlayerPull (SpeedPitch.h): with `sounding` it stops at the first part Spotify has no sound for yet.
typedef OSStatus (*SGTrimSource)(void *context, UInt32 frames, AudioBufferList *data, UInt32 *sounding);

// NULL for a rate or a channel count it does not take (8 to 96 kHz, 1 or 2 channels, a float buffer each).
SGTrimSilence *SGTrimSilenceCreate(double rate, UInt32 channels);
void SGTrimSilenceFree(SGTrimSilence *trim);
double SGTrimSilenceRate(const SGTrimSilence *trim);
UInt32 SGTrimSilenceChannels(const SGTrimSilence *trim);

// Off, what is held plays out before anything new is pulled.
void SGTrimSilenceSetOn(SGTrimSilence *trim, bool on);
// Whether sound has to go through it: on, or still holding some. Off and empty, the chain does not call it.
bool SGTrimSilenceNeeded(const SGTrimSilence *trim);
// How many times as fast as it plays it may pull in a pause, 1 (nothing is shortened) to 2.
void SGTrimSilenceSetPullRatio(SGTrimSilence *trim, double ratio);
// Drops what is held and what it learned of the show, from the next render: a seek or another episode.
void SGTrimSilenceReset(SGTrimSilence *trim);

OSStatus SGTrimSilencePull(SGTrimSilence *trim, UInt32 frames, AudioBufferList *data, UInt32 *sounding,
                           SGTrimSource source, void *context);

// Seconds of sound pulled that have not played yet, and seconds cut since it was made.
double SGTrimSilenceHeld(const SGTrimSilence *trim);
double SGTrimSilenceCut(const SGTrimSilence *trim);
// For the log: cuts made, and times Spotify had less sound ready than asked for.
unsigned SGTrimSilenceCuts(const SGTrimSilence *trim);
unsigned SGTrimSilenceShortPulls(const SGTrimSilence *trim);
