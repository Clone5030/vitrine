// Sing's voice model in memory (Sing.h): loaded, warmed, kept a minute after the mic goes off, and dropped.
//
// A copy on the CPU alone comes first, as it loads in seconds: once one prediction of silence has warmed it, the
// separator is Ready and Sing works. Then, while Spotify is in the foreground and the Neural Engine is asked for, a
// copy of the same model on the CPU and Neural Engine loads beside it, warms the same way and is handed to the
// separator, which runs the windows on it from then on, in the background too. Its first load compiles the model for
// the Neural Engine (32-46 s on an iPhone 15 Pro, after every install, as an install moves the app's container; then
// 0.4 s), so it has a deadline of its own; it loads only when the process has the memory left for it, looked
// at again at each return to Spotify.
//
// Combined runs two models for each window (SGSingSeparator.h), the second only while somebody needs the drums and the bass
// (Sing.x). The voice model is loaded as if it were alone and works alone. Once it is Ready, Instruments loads beside it the
// same way, a CPU copy and then, with the voice model's in, a Neural Engine copy, and SGSingLoaderSeparator is both from its
// CPU copy on. Not needed any more, it runs no more at once and is kept the same minute, then dropped, the voice model staying.
// Instruments that does not load leaves the voice model working (SGSingLoaderPartsError).
//
// Core ML cannot cancel a load, and on an iPhone 15 Pro one has never come back. So each load has a deadline from when
// it begins, and is abandoned when the deadline passes or the model is dropped: abandoned, it is left to finish or hang
// where it is, and whatever it brings back later is let go. One load of each copy runs at a time: the next waits until
// the one before is back or past its deadline and Spotify is in front, and one abandoned while it waits never begins.
// A CPU copy past its deadline makes Sing Failed until the mic is switched off and on; a Neural Engine copy past its
// deadline leaves Sing on the CPU's.
//
// Threading: main thread, but for SGSingLoaderSeparator's separator, which the engine's worker runs.
#import <CoreML/CoreML.h>

@class SGSingSeparator;

typedef NS_ENUM(NSInteger, SGSingLoaderState) {
    SGSingLoaderIdle,      // nothing loaded or loading
    SGSingLoaderLoading,   // the CPU copy loading or warming, or waiting for the compile ahead of the mic to give its memory back
    SGSingLoaderReady,     // the CPU copy warm: SGSingLoaderSeparator separates
    SGSingLoaderFailed,    // the CPU copy did not load (SGSingLoaderError says why); stays so until a retry
};

// What became of the Neural Engine copy (the "fast" one).
typedef NS_ENUM(NSInteger, SGSingFastState) {
    SGSingFastNone,        // none asked for, or not yet started
    SGSingFastLoading,
    SGSingFastReady,
    SGSingFastSkipped,     // too little memory for it
    SGSingFastFailed,      // Core ML refused it, or its warm-up failed
    SGSingFastTimedOut,    // past its deadline
};

// Run on the main thread whenever the state, the separator or the Neural Engine copy changes.
void SGSingLoaderSetChanged(void (^changed)(void));
// Loads the model at `urls`, one or Combined's two in the order they run, or joins the load already running, with a
// Neural Engine copy beside the CPU's when `neural`; without it, any Neural Engine copy is dropped. Another first model than the
// last drops the copies of that (and a Failed) first; the second comes and goes beside it. Does nothing while Failed. Call it only while Spotify is in the foreground.
void SGSingLoaderWant(NSArray<NSURL *> *urls, BOOL neural);
// Nobody needs the drums and the bass any more: as SGSingLoaderWant with the voice model alone, but it starts no load, so it may be
// called behind Spotify too. Instruments runs no more at once.
void SGSingLoaderReleaseParts(void);
// Compiles the Neural Engine copy of `urls` ahead of the mic, with nothing else loaded or loading and the memory for it,
// then lets it go: Core ML keeps the compiled form. A Neural Engine copy wanted meanwhile takes this load over. `done`
// runs on the main thread with whether it loaded, unless the copy wanted took it over. NO when it did not start.
BOOL SGSingLoaderPrepareNeural(NSArray<NSURL *> *urls, void (^done)(BOOL loaded));
// Seconds the compile ahead of the mic has run, -1 when none runs (or the mic's copy took it over).
NSTimeInterval SGSingLoaderPreparingSeconds(void);
// Lets go of the copy loading ahead of the mic as soon as Core ML gives it back, not warmed; it is prepared again another time.
void SGSingLoaderStopPreparing(void);
// The model last wanted, nil before the first want.
NSArray<NSURL *> *SGSingLoaderURLs(void);
// The mic is off: the copies are kept for SGSingLoaderKeepSeconds, then dropped unless wanted again by then.
// Failed is cleared, so the next want is a fresh load whatever an abandoned one is still doing.
void SGSingLoaderRelease(void);
// Both copies dropped at once and any load abandoned, `why` logged when there was something to drop.
void SGSingLoaderPurge(NSString *why);
// The Neural Engine copy alone dropped, the CPU's kept.
void SGSingLoaderDropFast(NSString *why);
// Spotify became active or stopped being active: a load starts only while it is, the Neural Engine copy's when it
// becomes so.
void SGSingLoaderSetForeground(BOOL foreground);

SGSingLoaderState SGSingLoaderCurrentState(void);
// Whether the process has the memory left for a CPU copy (always, where the OS does not say).
BOOL SGSingLoaderHasRoom(void);
// Nil until Ready.
SGSingSeparator *SGSingLoaderSeparator(void);
NSString *SGSingLoaderError(void);
// Seconds since Instruments, wanted beside the voice model, began loading; -1 while it does not.
NSTimeInterval SGSingLoaderPartsSeconds(void);
// Why Instruments is not in, though wanted; until it is no longer wanted, or for want of memory until the next return to Spotify.
NSString *SGSingLoaderPartsError(void);
SGSingFastState SGSingLoaderPartsFastState(void);
// Seconds since the CPU copy began loading, or waiting to, while Loading.
NSTimeInterval SGSingLoaderSeconds(void);
SGSingFastState SGSingLoaderFastState(void);
// Seconds since the Neural Engine copy began loading, while it loads.
NSTimeInterval SGSingLoaderFastSeconds(void);
// Loads started since launch, and loads not come back yet (abandoned ones with them), for the harness.
unsigned SGSingLoaderAttempts(void);
unsigned SGSingLoaderOutstanding(void);

// The deadlines (the Neural Engine copy's covers its first compile) and the minute kept, in seconds; changed only by the
// harness.
extern double SGSingLoaderCPUDeadline, SGSingLoaderNeuralDeadline, SGSingLoaderKeepSeconds;
#if !TARGET_OS_IPHONE
// The memory the process has left as the harness has it, 0 for unknown.
extern unsigned long long SGSingLoaderMemoryLeft;
#endif
