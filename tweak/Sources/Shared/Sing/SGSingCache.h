// What the voice model found in the songs it separated before, kept on disk so a song played again does not run it
// again (Sing.h).
//
// What is kept is how the model turned the song's spectrum into each part, never sound: for every 23 ms, 592 bands of the
// spectrum and each channel, one byte for the size and the phase of the part against the song. SGSingMasks.m makes them
// and applies them to what Spotify plays. Beside them stands a print, the loudness of three ranges of the sound every
// 12 ms, by which the place in the song is found again and another recording is told apart.
//
// A song is a set of stretches (segments), each separated in one go. A stretch counts its frames from its own start and
// carries only roughly where in the song that is, since Spotify's position is not exact; two stretches are never joined.
//
// Combined has two files for a song: its voice model's, the same as that model has when chosen alone, and with the drums and the
// bass Combined's own, whose vocals are the same and count for the first too. The second model runs only while it is needed.
//
// A file in Caches/Vitrine/Sing is one song under one model: a header, then records of up to kSGSingMostRecordFrames frames,
// only ever added at the end. Each record has a checksum, so one cut short or damaged ends the file there. The name is a
// hash of the key, so it says nothing of the song. Past the size limit the songs played longest ago go; iOS may clear the folder too.
//
// Threading: SGSingCacheOpen and the functions around it on main; an SGSingSong's gapAfter:, savedSeconds and flush from any
// thread, everything else on the engine's worker alone; files on a queue of their own.
#import <Foundation/Foundation.h>

enum {
    kSGSingMaskHop = 1024,          // samples at 44.1 kHz from one frame to the next
    kSGSingMaskBands = 592,
    kSGSingPrintBytes = 6,          // a frame's print: two halves of three ranges
    kSGSingNoPrint = 0xff,          // where a stretch has no frame
    kSGSingMostRecordFrames = 128,
};

@interface SGSingSong : NSObject
@property (nonatomic, readonly) NSString *model;
// The parts kept: 1, the vocals, or 3, the vocals, the drums and the bass.
@property (nonatomic, readonly) int stems;
@property (nonatomic, readonly) double savedSeconds;
// Where the first second at or after `seconds` is that is not kept, by the song's own clock as Spotify tells it, so give
// or take a second. `seconds` itself when that one is not.
- (double)gapAfter:(double)seconds;
// What was added and is not on disk yet goes there.
- (void)flush;

@property (nonatomic, readonly) int segmentCount;
// Roughly the second of the song the stretch starts at, and how many frames it spans.
- (double)startOf:(int)segment;
- (int)framesOf:(int)segment;
// kSGSingPrintBytes for each of its frames, good until frames are added.
- (const uint8_t *)printsOf:(int)segment;
// A frame's bytes, `stems` times kSGSingMaskBands times two channels, good until the next call; NULL where there is none.
- (const uint8_t *)masksOf:(int)segment frame:(int)frame;
- (BOOL)has:(int)frame of:(int)segment;
// A new stretch, or -1 when the song has as many as it may.
- (int)addSegmentAt:(double)seconds;
// Whether the stretch takes frames: not one read from the file of `fuller`.
- (BOOL)takes:(int)segment;
- (void)addFrames:(int)count from:(int)first to:(int)segment prints:(const uint8_t *)prints masks:(const uint8_t *)masks;
@end

// What is kept of `track` under `model`, or an empty one to fill; `done` on the main thread. The same object while anyone
// holds it. `fuller`, nil for none, is a model with the same vocals that gives the drums and the bass too: for a song of the
// vocals alone, what is kept under it now counts as well. It is only read.
void SGSingCacheOpen(NSString *track, NSString *model, int stems, NSString *fuller, void (^done)(SGSingSong *song));
// The next opening of it reads its files again, with what `fuller` has by then. Nothing may be added to it any more.
void SGSingCacheReopen(SGSingSong *song);
// Every song's, those open now with them: what is added to one of these is not written any more.
void SGSingCacheDelete(void);
// "12 · 34 MB", or None. Main thread; counted again after a write or a delete.
NSString *SGSingCacheSummary(void);
// Waits for the writes asked for so far: a restart ends the process, and the harness reads the files.
void SGSingCacheWait(void);
// For the harness: another folder and size limit.
void SGSingCacheUse(NSURL *folder, long long limit);
