// Sing's karaoke separator: the vocals' lead and backing split apart, a second stage after the voice model
// (SGSingSeparator.m). The model is UVR-MDX-NET KARA 2 (MIT, 13.19M params), the karaoke community's standard
// lightweight lead/backing model, converted to fp16 Core ML from the official UVR ONNX (its sha256 in the release
// notes at https://github.com/Clone5030/vitrine/releases/tag/kara2-model, where the model is hosted). It takes the
// vocal stem the voice model separated and gives the backing vocals' spectrogram directly (its last layer is a
// convolution, not a mask), as UVR's own pipeline does (python-audio-separator's mdx_separator.py):
//
//   44.1 kHz stereo, peak-normalized per chunk, n_fft 5120, hop 1024, a periodic Hann window of 5120,
//   unnormalized, centered with reflect padding (torch.stft's defaults), so 261120 frames (about 5.92 s) make
//   256 frames of 2561 bins. The model's `mix` and `backing` are float32 [1, 4, 2048, 256]: channel-major, the
//   channels left real, left imaginary, right real, right imaginary, over the first 2048 bins; the lowest
//   three bins are zeroed going in (UVR's low-frequency noise cut), and the inverse pads bins 2048 to 2560
//   with zeros. The lead is the vocals less 1.065 times the backing (UVR's compensation for this model), and
//   both scale back by the chunk's peak.
//
// The model downloads once (Wi-Fi only, like the probe) from the release above, checked against its size and
// SHA-256, unzipped, compiled and loaded on the Neural Engine, GPU and CPU as Core ML sees fit, and kept in
// memory for the engine's worker.
//
// Threading: one separator is used by one thread at a time (its buffers are its own). The SGSingKaraoke* model
// functions are main thread; the download, unzip, compile and load run on a queue of their own.
#import <Foundation/Foundation.h>

@class MLModel;

enum {
    kSGKaraokeChunkFrames = 261120,   // about 5.92 s of vocals at a time, what the model takes
    kSGKaraokeFFT = 5120,
    kSGKaraokeHop = 1024,
    kSGKaraokeBins = 2048,            // of 2561: the model reads and answers the first 2048
    kSGKaraokeSTFTFrames = 256,
    kSGKaraokeSpectrumFloats = 4 * kSGKaraokeBins * kSGKaraokeSTFTFrames,
};

typedef NS_ENUM(NSInteger, SGSingKaraokeKind) {
    SGSingKaraokeKindKara2,    // the small default
    SGSingKaraokeKindAnvuew,   // anvuew's karaoke BS-RoFormer, large
    SGSingKaraokeKindFrazer,   // frazer and becruily's karaoke BS-RoFormer, large
};
// The choices on the Karaoke page, as indexes: the model (SGSingKaraokeKind), where a large model runs (0 GPU, 1 Neural
// Engine, 2 both) and the backing boost (0 Automatic: 2x with KARA 2 and none with a large model, 1 always 2x, 2 off).
#define SGKeySingKaraokeModel @"spotifyglass.sing.karaokeModel"
#define SGKeySingKaraokeUnits @"spotifyglass.sing.karaokeUnits"
#define SGKeySingBackingBoost @"spotifyglass.sing.backingBoost"

typedef struct {
    unsigned long long chunks, failures;
    double averageMS;
    double vocalsRMS, backingRMS;   // the last chunks' vocals in and backing out (left channel), running averages
} SGSingKaraokeStats;

// What the engine's worker runs: a chunk of vocals in, the lead and the backing out. A model whose strideFrames is above
// zero runs once per that many frames, with the chunks overlapping (KARA 2, at 0, runs at every window).
@protocol SGSingLeadBacking <NSObject>
- (int)chunkFrames;
- (int)strideFrames;
- (BOOL)separateLeft:(const float *)left right:(const float *)right
            leadLeft:(float *)leadLeft leadRight:(float *)leadRight
         backingLeft:(float *)backingLeft backingRight:(float *)backingRight
               error:(NSError **)error;
- (SGSingKaraokeStats)stats;
@end

@interface SGSingKaraoke : NSObject <SGSingLeadBacking>
- (instancetype)initWithModel:(MLModel *)model;
// One prediction of silence on `model`, which Core ML spends allocating and specializing; its time in seconds, or
// a negative number and `error` when the model failed or answered in a shape the separator does not read.
+ (double)warmUp:(MLModel *)model error:(NSError **)error;
// The lead and backing of kSGKaraokeChunkFrames frames of stereo vocals; NO and `error` when the model failed.
- (BOOL)separateLeft:(const float *)left right:(const float *)right
            leadLeft:(float *)leadLeft leadRight:(float *)leadRight
         backingLeft:(float *)backingLeft backingRight:(float *)backingRight
               error:(NSError **)error;
- (SGSingKaraokeStats)stats;
@end

#pragma mark - the model on the phone

typedef NS_ENUM(NSInteger, SGSingKaraokeModelState) {
    SGSingKaraokeModelMissing,      // not downloaded
    SGSingKaraokeModelDownloading,
    SGSingKaraokeModelLoading,      // downloaded, compiling and loading
    SGSingKaraokeModelReady,        // loaded and warm: SGSingKaraokeShared separates
    SGSingKaraokeModelFailed,       // SGSingKaraokeModelError says what happened
};

// Downloads the model when it is missing and loads it when it is not loaded: call when the balance leaves the
// middle with Karaoke on. Cheap to call often; the work happens once.
void SGSingKaraokeEnsure(void);
// The loaded separator, nil until SGSingKaraokeModelReady.
id<SGSingLeadBacking> SGSingKaraokeShared(void);
// The model or where it runs was changed on the Karaoke page: the loaded one goes and the chosen one loads. And the
// boost's choice changed.
void SGSingKaraokeSelectionChanged(void);
void SGSingKaraokeBoostChanged(void);

// Whether the app is in the background, where iOS refuses a large model its GPU: the engine leaves the lead/backing stage off then.
BOOL SGSingKaraokeBackgrounded(void);
// Run on the main thread whenever the state or the shared separator changes.
void SGSingKaraokeSetChanged(void (^changed)(void));

SGSingKaraokeModelState SGSingKaraokeModelCurrentState(void);
// 0 to 1 while downloading.
double SGSingKaraokeModelProgress(void);
NSString *SGSingKaraokeModelError(void);
// A few words for the Karaoke page: Not downloaded, Downloading 40%, Loading, Ready, or the failure.
NSString *SGSingKaraokeStatusText(void);
// Chunks, their time and failures for the page's debug row, nil before the first chunk.
NSString *SGSingKaraokeDebugText(void);
// The model's bytes on the iPhone (download, unzipped and compiled), and their removal.
long long SGSingKaraokeModelBytes(void);
void SGSingKaraokeDeleteModel(void);

