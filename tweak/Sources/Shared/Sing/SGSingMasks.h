// The voice model's work on a window of a song turned into the frames SGSingCache.h keeps, and those frames applied to the
// song played again, on the engine's worker.
//
// A frame is a spectrum of 4096 samples, one every 1024. For each band of it, a part's bytes hold the complex number that
// turns the song's spectrum into the part's: size and phase, in steps of 1/8. Applied to the same sound they give the part
// 29 dB away from what the model gave, and lose nothing that can be measured with the frames 2.5 ms out of place
// (harness/sing/README.md, 2026-12-23).
//
// Spotify's position is not exact enough for that, so the place is found by the sound: the loudness of three ranges of it
// every 12 ms is compared with the prints kept beside the frames, within 3 s of where Spotify says the song is, to the
// sample. Then every tenth of a second of the window has to sound like its print, or the frames there are not used: another
// recording, a crossfade or a song played at another tempo goes to the model.
//
// Threading: one at a time, the engine's worker.
#import <Foundation/Foundation.h>
#import "SGSingCache.h"
#import "SGSingSeparator.h"

// A song that may play in the window: at `seconds` of it at the window's first sample, below 0 before it begins. `serial`
// tells one playing of it from another. No `song` for sound that is not kept.
typedef struct {
    SGSingSong *song;
    double seconds;
    unsigned serial;
} SGSingPlace;
enum { kSGSingMostPlaces = 4 };

typedef struct SGSingMasks SGSingMasks;
SGSingMasks *SGSingMasksCreate(void);
void SGSingMasksDestroy(SGSingMasks *masks);
// What follows is not the sound before it carried on (a seek, a skip): no place found holds.
void SGSingMasksReset(SGSingMasks *masks);

// The parts of `length` samples at 44.1 kHz, at least a second, from what is kept of `places` (in the order they play).
// `at` is the window's first sample on a clock that runs on from one window to the next. Returns the samples from the window's
// start that are covered, 0 when it is not from its first moment on.
int SGSingMasksTake(SGSingMasks *masks, const float *left, const float *right, int length, int64_t at, const SGSingPlace *places, int count);
// What the window last taken holds: silence, sound too even or too short to know a place by, or enough to have known it.
enum { kSGSingHeardNothing, kSGSingHeardLittle, kSGSingHeardPlace };
int SGSingMasksHeard(const SGSingMasks *masks);
// A part of the window last taken, 0 to 2, kSGSingWindowFrames samples, silent past what is covered.
const float *SGSingMasksPart(SGSingMasks *masks, int part, int channel);

// To keep a window the model separated: Begin with the window and which of its samples to keep, Add for each part in order,
// and Keep once the window is known to be good. Without `open` it only carries on the stretches that play, and begins none.
void SGSingMasksBegin(SGSingMasks *masks, const float *left, const float *right, int64_t at, int from, int to, const SGSingPlace *places, int count, int parts, bool open);
void SGSingMasksAdd(SGSingMasks *masks, int part, const float *left, const float *right);
void SGSingMasksKeep(SGSingMasks *masks);
