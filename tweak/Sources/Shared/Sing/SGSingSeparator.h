// Sing's separator: two seconds of a song in, its vocals out, through the voice model (Mel-Band RoFormer
// with KimberleyJensen's vocal checkpoint, MIT; Sing.h says where it comes from). The model is the spectral
// core only, so the STFT around it is done here, as the checkpoint's reference implementation does it
// (its configs/config_vocals_mel_band_roformer.yaml, and model.mil read for the layout):
//
//   44.1 kHz stereo, n_fft 2048, hop 441, a periodic Hann window of 2048, unnormalized, centered with
//   reflect padding (torch.stft's defaults), so two seconds (88200 frames) make 201 frames of 1025 bins.
//   The model's `spectrum` and `vocals_spectrum` are float32 [1, 2050, 201, 2]: axis 1 is bin-major with
//   the two channels interleaved (bin f of channel c at 2f + c, which its band split's gather indices
//   pair up), the last axis real then imaginary (its complex mask multiply reads them so).
//
// The vocals come back from the model's complex mask times the spectrum, through the inverse STFT
// (torch.istft: overlap-add of the windowed frames divided by the window's squared sum).
//
// The Instruments model (SCNet, MIT) stands in the same place with an STFT of its own: n_fft 4096, hop 1024, no window,
// scaled by 1/64, the two seconds followed by 888 frames of silence to make 88 frames of 2049 bins, and each window brought
// to a standard deviation of 1. Its `spectrum` is [1, 4098, 88, 2] in the layout above, and its `stems_spectrum`
// [1, 3 * 4098, 88, 2], the vocals', the drums' and the bass's one after the other. Which of the two a model is, is read
// from the name of its output.
//
// With two models (Combined) each window goes through both: the voice model takes the vocals out, and Instruments is given
// the window less those, sample for sample, and finds the drums and the bass in it. They line up because both are given
// the same kSGSingWindowFrames samples at 44.1 kHz and give back as many, whatever their STFTs: nothing is shifted,
// resampled or kept from one window to the next between them. What Instruments still hears as vocals is left in the rest
// of the song, so the four parts add up to it, and no vocals the first model found are in the other three.
//
// Two copies of the model, or of each, can stand behind one separator: the CPU's, which it is made with, and a faster one (the
// Neural Engine's) handed over once it is loaded and warm, which then takes every window, in the background too. A
// window the faster copy fails is done again on the CPU's, and the faster copy is not used again until another is
// handed over (Sing.x drops it for the launch). The first windows on each copy are logged with their time.
//
// Threading: one separator is used by one thread at a time (its buffers are its own); the faster copy can be set from
// any thread.
#import <Foundation/Foundation.h>

@class MLModel;

enum {
    kSGSingRate = 44100,
    kSGSingWindowFrames = 88200,   // two seconds, what the model takes
    kSGSingFFT = 2048,
    kSGSingHop = 441,
    kSGSingBins = kSGSingFFT / 2 + 1,
    kSGSingSTFTFrames = kSGSingWindowFrames / kSGSingHop + 1,
    kSGSingSpectrumFloats = kSGSingBins * 2 * kSGSingSTFTFrames * 2,
    kSGSingMostStems = 3,          // the vocals, the drums and the bass; the rest of the song is what is left
};

// The thermal state in a word, for the log.
const char *SGSingThermalName(void);
// The process's memory for the log (TASK_VM_INFO): its footprint (phys_footprint, what iOS holds against its limit) and
// what is resident, the model's weights mapped from their file with it.
NSString *SGSingMemoryText(void);

typedef struct {
    unsigned long long windows[2], fallbacks;   // [0] the CPU's copy, [1] the faster one
    double averageMS[2];
    bool fast;                                  // the last window went to the faster copy
    bool fastFailed;                            // the faster copy now in failed a window, and is not used again
} SGSingSeparatorStats;

@interface SGSingSeparator : NSObject
// Nil `model` makes one that only does the STFT, for the harness.
- (instancetype)initWithModel:(MLModel *)model;
// One model, or a voice model and then Instruments.
- (instancetype)initWithModels:(NSArray<MLModel *> *)models;
// Combined out of two separators, which both stay usable alone, by the same thread: `voice` goes on without `instruments`
// while nobody needs the drums and the bass (SGSingLoader.h).
- (instancetype)initWithVoice:(SGSingSeparator *)voice instruments:(SGSingSeparator *)instruments;
// The faster copy of each of its models, already warm, and the name the log gives it; nil takes them away.
- (void)setFastModels:(NSArray<MLModel *> *)models named:(NSString *)name;
// Of two models together: a window's time is both's, and the faster copies are in use, or failed, as a pair.
- (SGSingSeparatorStats)stats;
// Which model it is, for what is kept of its work (SGSingCache.h); nil keeps nothing.
@property (nonatomic, copy) NSString *identity;
// The stems the model gives: 1, the vocals, or kSGSingMostStems.
- (int)stems;
// One prediction of silence on `model`, which Core ML spends allocating and specializing, so the first real window
// does not; its time in seconds, or a negative number and `error` when the model failed or answered in a shape the
// separator does not read.
+ (double)warmUp:(MLModel *)model error:(NSError **)error;
// The window's spectrum in the model's layout, `spectrum` holding kSGSingSpectrumFloats for a voice model.
- (void)analyzeLeft:(const float *)left right:(const float *)right into:(float *)spectrum;
// The inverse: kSGSingWindowFrames frames per channel out of a spectrum in the model's layout.
- (void)synthesize:(const float *)spectrum left:(float *)left right:(float *)right;
// The vocals of kSGSingWindowFrames frames of stereo; NO and `error` when the model failed.
- (BOOL)separateLeft:(const float *)left right:(const float *)right vocalsLeft:(float *)vocalsLeft
         vocalsRight:(float *)vocalsRight error:(NSError **)error;
// Another stem of the window last separated: 1 the drums, 2 the bass.
- (void)readStem:(int)stem left:(float *)left right:(float *)right;
@end
