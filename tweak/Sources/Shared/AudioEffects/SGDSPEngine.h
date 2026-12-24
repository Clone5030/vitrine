// The audio effects' engine, for Core Audio's render thread: one per process, fed the finished output a slice
// at a time. It re-blocks into kSGDSPEngineBlock frames, so the sound is exactly one block late whatever the
// slices; with every effect off, the gain at 0 dB and the balance centred a block passes untouched.
//
// Threading: SGDSPEngineProcess never allocates, blocks, logs or messages; it only tries the lock the setters
// hold for their swaps, and a block that finds it taken passes dry, as late. SGDSPEngineRestart and the
// diagnostics are for any thread; the rest is the config side, one thread at a time.
#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>

enum { kSGDSPEngineBlock = 1024 };

typedef struct SGDSPEngine SGDSPEngine;

// The effects, in the order a block goes through them: tone, then dynamics and color, the script, the stereo image,
// the rooms, and the ambient sound last, which no other effect is to change.
typedef enum {
    SlotBass, SlotEqualizer, SlotGraphicEq, SlotDDC, SlotCompander, SlotTube, SlotLiveprog, SlotWide, SlotCrossfeed,
    SlotConvolver, SlotReverb, SlotAmbient, SlotCount,
} Slot;

// Stereo at `sampleRate`, every effect off, output gain 0 dB. NULL when out of memory.
SGDSPEngine *SGDSPEngineCreate(double sampleRate);
// Only once nothing renders through it.
void SGDSPEngineFree(SGDSPEngine *engine);

// Any thread.
double SGDSPEngineSampleRate(const SGDSPEngine *engine);
// A new rate, every effect off until the caller sets them again.
void SGDSPEngineSetSampleRate(SGDSPEngine *engine, double sampleRate);
// Every effect off and freed at once, a block being processed finished first. Off until the caller sets them again.
void SGDSPEngineDropEffects(SGDSPEngine *engine);
// Frees what the effects replaced once their crossfades are over; the setters do it too.
void SGDSPEngineCollect(SGDSPEngine *engine);

#pragma mark - effects, the config side

void SGDSPEngineSetOutput(SGDSPEngine *engine, double postGainDB, double limiterThresholdDB, double limiterReleaseMS);
// -1 (all left) ... 0 ... 1 (all right). It only turns the far side down, after the effects and before the
// limiter, moving to a new value over a block. Centred it costs nothing.
void SGDSPEngineSetBalance(SGDSPEngine *engine, double balance);
// gains: each band's -1 ... 1 at `frequencies` (SGDSPEffects.h, the compander).
void SGDSPEngineSetCompander(SGDSPEngine *engine, bool on, double timeConstant, const double frequencies[7], const double gains[7]);
void SGDSPEngineSetBassBoost(SGDSPEngine *engine, bool on, double maxGainDB);
void SGDSPEngineSetEqualizer(SGDSPEngine *engine, bool on, const double frequencies[15], const double gains[15]);
// preset: an index of SGDSPReverbPresetCount.
void SGDSPEngineSetReverb(SGDSPEngine *engine, bool on, int preset, float amount);
void SGDSPEngineSetStereoWide(SGDSPEngine *engine, bool on, double levelPercent);
// preset: an index of SGDSPCrossfeedPresetCount, lightest first.
void SGDSPEngineSetCrossfeed(SGDSPEngine *engine, bool on, int preset);
void SGDSPEngineSetTube(SGDSPEngine *engine, bool on, double driveDB);
// sound: an index of SGDSPAmbientSoundCount; another one crossfades. It plays over silence too.
void SGDSPEngineSetAmbient(SGDSPEngine *engine, bool on, int sound, double levelPercent);

// These answer false and say why in `error` when the effect could not take; it is then off.
// AutoEq's GraphicEQ format, "GraphicEQ: 20 -1.2; 21 -1.1; ...".
bool SGDSPEngineSetGraphicEq(SGDSPEngine *engine, bool on, const char *nodes, char *error, size_t errorSize);
// An impulse response file (.wav, .irs, .flac) read at the engine's rate. mode: SGDSPImpulseMode.
bool SGDSPEngineSetConvolver(SGDSPEngine *engine, bool on, const char *path, int mode, char *error, size_t errorSize);
// A ViPER DDC file's text.
bool SGDSPEngineSetDDC(SGDSPEngine *engine, bool on, const char *text, char *error, size_t errorSize);
// A Liveprog script's text; an error names the file's line.
bool SGDSPEngineSetLiveprog(SGDSPEngine *engine, bool on, const char *script, char *error, size_t errorSize);
// Whether the script took too long for the sound it was given and was stopped; the effect is off once this said so.
bool SGDSPEngineDropStoppedLiveprog(SGDSPEngine *engine);
// The Slot of an effect that gave something not finite or absurdly large, once for each, or -1. Its block was silenced
// and it has not run since; it is off once this said so, until it is set again. The others play on.
int SGDSPEngineDropBroken(SGDSPEngine *engine);

#pragma mark - the render thread

// Replaces `frames` samples of each lane with the processed sound one block before them.
void SGDSPEngineProcess(SGDSPEngine *engine, float *left, float *right, uint32_t frames);
// The volume the samples come in at, 1 until set: the ambient sound, which is not in them, is turned down with them.
void SGDSPEngineSetSourceGain(SGDSPEngine *engine, float gain);
// The last `frames` samples SGDSPEngineProcess gave back, mono and without the ambient sound. Answers false, and
// writes nothing, when there was none in them. The render thread, up to 4096 frames.
bool SGDSPEngineMusic(const SGDSPEngine *engine, float *mono, uint32_t frames);
// The next SGDSPEngineProcess starts over from a block of silence, for a stream that stopped and starts
// again (the sound held from before it would otherwise play first). Any thread.
void SGDSPEngineRestart(SGDSPEngine *engine);

#pragma mark - diagnostics, any thread

typedef struct {
    uint64_t blocks;        // processed
    uint64_t dry;           // passed through because a setting was being changed
    uint64_t faults;        // came in not finite, or out so or absurdly large, and were silenced
    double averageMS;       // processing time of a block, a running average
    double peakMS;          // the longest since the peak was last taken
    double load;            // averageMS over the block's duration
} SGDSPEngineStats;

// takePeak starts the peak over; one reader takes it, the others leave it.
SGDSPEngineStats SGDSPEngineReadStats(SGDSPEngine *engine, bool takePeak);

#pragma mark - curves, any thread

// `count` points log-spaced from 20 Hz to 20 kHz into `frequencies`, and the curve at them: the
// equalizer's response at 48 kHz, the compander's gains drawn smooth.
void SGDSPEngineEqualizerCurve(const double bandFrequencies[15], const double gains[15], int count, double *frequencies, double *decibels);
void SGDSPEngineCompanderCurve(const double bandFrequencies[7], const double gains[7], int count, double *frequencies, double *values);
