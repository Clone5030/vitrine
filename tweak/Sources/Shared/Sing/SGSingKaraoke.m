// SGSingKaraoke.h says what this is and where the model comes from.
#import <Accelerate/Accelerate.h>
#import <CommonCrypto/CommonCrypto.h>
#import <CoreML/CoreML.h>
#import <os/lock.h>
#import <zlib.h>
#import "Core/SGLog.h"
#import "SGSingKaraoke.h"
#import "SGSingSeparator.h"   // kSGSingRate, SGSingThermalName, SGSingMemoryText
#import "Sing.h"              // SGSingChangedNotification
#import "SGSingEngine.h"       // kSGSingEngineHop, SGSingEngineSetBackingBoost

enum {
    kPad = kSGKaraokeFFT / 2,                     // the centering's reflect padding on each side
    kPadded = kSGKaraokeChunkFrames + 2 * kPad,
    kHalf = kSGKaraokeFFT / 2,
};

static NSString *const kInput = @"mix", *const kOutput = @"backing";
// UVR's compensation for this model: the lead is the vocals less this much of the backing.
static const float kCompensate = 1.065f;

// A failed run: counted in the separator's stats, and its error kept (with the time) for the debug text.
static os_unfair_lock sg_failureLock = OS_UNFAIR_LOCK_INIT;
static NSString *sg_lastFailure;
static NSString *sg_reloadNote;   // the last reload of a large model after failed runs in a row, and how it went
static unsigned sg_reloads;
static NSURL *compiledModelURL(void);

// Whether the app is in the foreground. iOS refuses GPU work to an app in the background, so a large model's runs fail there
// whatever is done, and loading one again from there is not safe.
static volatile BOOL sg_foreground = YES;
BOOL SGSingKaraokeBackgrounded(void) {
    return NO;   // the Neural Engine, unlike the GPU, still runs for an app that is not on screen
}

// Large model runs by where the app was: [0] foreground, [1] background; ok and failed.
static unsigned sg_runsOK[2], sg_runsFailed[2];
static void noteRun(BOOL ok) {
    int where = sg_foreground ? 0 : 1;
    os_unfair_lock_lock(&sg_failureLock);
    if (ok) sg_runsOK[where]++;
    else sg_runsFailed[where]++;
    os_unfair_lock_unlock(&sg_failureLock);
}
static void watchForeground(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:@"UIApplicationDidEnterBackgroundNotification" object:nil queue:nil usingBlock:^(__unused NSNotification *note) { sg_foreground = NO; }];
        [center addObserverForName:@"UIApplicationDidBecomeActiveNotification" object:nil queue:nil usingBlock:^(__unused NSNotification *note) { sg_foreground = YES; }];
    });
}
static void noteFailure(os_unfair_lock *lock, SGSingKaraokeStats *stats, NSError *error, NSString *context) {
    os_unfair_lock_lock(lock);
    stats->failures++;
    os_unfair_lock_unlock(lock);
    NSString *text = [NSString stringWithFormat:@"%@ [%@ %ld] %@ thermal %s at %.0f", error.localizedDescription ?: @"unknown", error.domain ?: @"-",
                      (long)error.code, context ?: @"", SGSingThermalName(), CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970];
    os_unfair_lock_lock(&sg_failureLock);
    sg_lastFailure = text;
    os_unfair_lock_unlock(&sg_failureLock);
    SGLog(@"sing: a karaoke run failed: %@", text);
}

// Where bin `bin` of channel `channel` (0 left real, 1 left imaginary, 2 right real, 3 right imaginary) at STFT
// frame `frame` sits in the model's layout.
static inline size_t at(int channel, int bin, int frame) {
    return ((size_t)(channel * kSGKaraokeBins + bin) * kSGKaraokeSTFTFrames + frame);
}

@implementation SGSingKaraoke {
    MLModel *_model;
    os_unfair_lock _lock;
    SGSingKaraokeStats _stats;   // the worker's; read whole under the lock
    MLMultiArray *_input;
    vDSP_DFT_Setup _forward, _inverse;
    float _window[kSGKaraokeFFT];
    float _envelope[kSGKaraokeChunkFrames];   // 1 / the squared window's overlap-add, per output frame
    float _padded[kPadded];
    float _frame[kSGKaraokeFFT];
    float _real[kHalf], _imag[kHalf], _outReal[kHalf], _outImag[kHalf];
    float _sum[kPadded];
    float _norm[2][kSGKaraokeChunkFrames];    // the peak-normalized chunk
    float *_spectrum, *_backing;
}

- (instancetype)initWithModel:(MLModel *)model {
    if (!(self = [super init])) return nil;
    _model = model;
    _lock = OS_UNFAIR_LOCK_INIT;
    _forward = vDSP_DFT_zrop_CreateSetup(NULL, kSGKaraokeFFT, vDSP_DFT_FORWARD);
    _inverse = vDSP_DFT_zrop_CreateSetup(_forward, kSGKaraokeFFT, vDSP_DFT_INVERSE);
    _spectrum = calloc(kSGKaraokeSpectrumFloats, sizeof(float));
    _backing = calloc(kSGKaraokeSpectrumFloats, sizeof(float));
    if (!_forward || !_inverse || !_spectrum || !_backing) return nil;
    // torch.hann_window's default, periodic: the denominator is N, not N - 1.
    for (int n = 0; n < kSGKaraokeFFT; n++) _window[n] = 0.5f * (1 - cosf(2 * (float)M_PI * n / kSGKaraokeFFT));
    float squares[kSGKaraokeFFT];
    vDSP_vsq(_window, 1, squares, 1, kSGKaraokeFFT);
    memset(_sum, 0, sizeof _sum);
    for (int t = 0; t < kSGKaraokeSTFTFrames; t++) vDSP_vadd(_sum + t * kSGKaraokeHop, 1, squares, 1, _sum + t * kSGKaraokeHop, 1, kSGKaraokeFFT);
    for (int i = 0; i < kSGKaraokeChunkFrames; i++) _envelope[i] = 1 / _sum[i + kPad];
    if (model) {
        NSError *error;
        _input = [[MLMultiArray alloc] initWithDataPointer:_spectrum shape:@[@1, @4, @(kSGKaraokeBins), @(kSGKaraokeSTFTFrames)]
                                                  dataType:MLMultiArrayDataTypeFloat32
                                                   strides:@[@(4 * kSGKaraokeBins * kSGKaraokeSTFTFrames), @(kSGKaraokeBins * kSGKaraokeSTFTFrames), @(kSGKaraokeSTFTFrames), @1]
                                               deallocator:nil error:&error];
        if (!_input) return nil;
    }
    return self;
}

- (void)dealloc {
    if (_inverse) vDSP_DFT_DestroySetup(_inverse);
    if (_forward) vDSP_DFT_DestroySetup(_forward);
    free(_spectrum);
    free(_backing);
}

#pragma mark - the STFT

- (void)analyzeChannel:(const float *)samples channel:(int)channel into:(float *)spectrum {
    // Reflect padding, the edge sample itself not repeated (torch's "reflect").
    memcpy(_padded + kPad, samples, kSGKaraokeChunkFrames * sizeof(float));
    for (int i = 1; i <= kPad; i++) {
        _padded[kPad - i] = samples[i];
        _padded[kPad + kSGKaraokeChunkFrames - 1 + i] = samples[kSGKaraokeChunkFrames - 1 - i];
    }
    DSPSplitComplex split = {_real, _imag};
    for (int t = 0; t < kSGKaraokeSTFTFrames; t++) {
        vDSP_vmul(_padded + t * kSGKaraokeHop, 1, _window, 1, _frame, 1, kSGKaraokeFFT);
        vDSP_ctoz((const DSPComplex *)_frame, 2, &split, 1, kHalf);
        vDSP_DFT_Execute(_forward, _real, _imag, _outReal, _outImag);
        // vDSP's real transform comes out twice the DFT, with the Nyquist bin's real part where the DC
        // bin's imaginary part would be. The model reads only the first kSGKaraokeBins bins.
        float *re = spectrum + at(2 * channel, 0, t), *im = spectrum + at(2 * channel + 1, 0, t);
        re[0] = _outReal[0] * 0.5f;
        im[0] = 0;
        for (int k = 1; k < kSGKaraokeBins; k++) {
            re[k * kSGKaraokeSTFTFrames] = _outReal[k] * 0.5f;
            im[k * kSGKaraokeSTFTFrames] = _outImag[k] * 0.5f;
        }
    }
}

- (void)analyzeLeft:(const float *)left right:(const float *)right into:(float *)spectrum {
    [self analyzeChannel:left channel:0 into:spectrum];
    [self analyzeChannel:right channel:1 into:spectrum];
    // UVR zeroes the lowest three bins, to cut low-frequency noise.
    for (int c = 0; c < 4; c++)
        for (int f = 0; f < 3; f++)
            memset(spectrum + at(c, f, 0), 0, kSGKaraokeSTFTFrames * sizeof(float));
}

- (void)synthesizeChannel:(int)channel from:(const float *)spectrum into:(float *)samples {
    memset(_sum, 0, sizeof _sum);
    DSPSplitComplex split = {_outReal, _outImag};
    // The inverse of a true DFT comes out N times the signal, so 1/N with the window applied again.
    float scale = 1.0f / kSGKaraokeFFT;
    for (int t = 0; t < kSGKaraokeSTFTFrames; t++) {
        const float *re = spectrum + at(2 * channel, 0, t), *im = spectrum + at(2 * channel + 1, 0, t);
        _real[0] = re[0];
        _imag[0] = 0;   // the Nyquist bin, past the model's 2048
        for (int k = 1; k < kSGKaraokeBins; k++) {
            _real[k] = re[k * kSGKaraokeSTFTFrames];
            _imag[k] = im[k * kSGKaraokeSTFTFrames];
        }
        // Bins 2048 to 2560 are zero, as UVR pads them for the inverse.
        memset(_real + kSGKaraokeBins, 0, (kHalf - kSGKaraokeBins) * sizeof(float));
        memset(_imag + kSGKaraokeBins, 0, (kHalf - kSGKaraokeBins) * sizeof(float));
        vDSP_DFT_Execute(_inverse, _real, _imag, _outReal, _outImag);
        vDSP_ztoc(&split, 1, (DSPComplex *)_frame, 2, kHalf);
        vDSP_vmul(_frame, 1, _window, 1, _frame, 1, kSGKaraokeFFT);
        vDSP_vsma(_frame, 1, &scale, _sum + t * kSGKaraokeHop, 1, _sum + t * kSGKaraokeHop, 1, kSGKaraokeFFT);
    }
    vDSP_vmul(_sum + kPad, 1, _envelope, 1, samples, 1, kSGKaraokeChunkFrames);
}

#pragma mark - the model

// The model's output into `into`, by its strides, whatever they are and whether it is float32 or 16.
static BOOL readOutput(MLMultiArray *array, float *into) {
    NSArray<NSNumber *> *shape = array.shape, *strides = array.strides;
    if (shape.count != 4 || shape[1].intValue != 4 || shape[2].intValue != kSGKaraokeBins || shape[3].intValue != kSGKaraokeSTFTFrames) return NO;
    MLMultiArrayDataType type = array.dataType;
    if (type != MLMultiArrayDataTypeFloat32 && type != MLMultiArrayDataTypeFloat16) return NO;
    NSInteger s1 = strides[1].integerValue, s2 = strides[2].integerValue, s3 = strides[3].integerValue;
    __block BOOL ok = YES;
    [array getBytesWithHandler:^(const void *bytes, NSInteger size) {
        NSInteger elementSize = type == MLMultiArrayDataTypeFloat32 ? 4 : 2;
        NSInteger last = ((4 - 1) * s1 + (kSGKaraokeBins - 1) * s2 + (kSGKaraokeSTFTFrames - 1) * s3) * elementSize;
        if (last >= size) {
            ok = NO;
            return;
        }
        BOOL contiguous = s1 == kSGKaraokeBins * kSGKaraokeSTFTFrames && s2 == kSGKaraokeSTFTFrames && s3 == 1;
        if (contiguous && type == MLMultiArrayDataTypeFloat32) {
            memcpy(into, bytes, kSGKaraokeSpectrumFloats * sizeof(float));
            return;
        }
        for (NSInteger c = 0; c < 4; c++) {
            for (NSInteger bin = 0; bin < kSGKaraokeBins; bin++) {
                for (NSInteger frame = 0; frame < kSGKaraokeSTFTFrames; frame++) {
                    NSInteger index = c * s1 + bin * s2 + frame * s3;
                    float value = type == MLMultiArrayDataTypeFloat32 ? ((const float *)bytes)[index] : (float)((const _Float16 *)bytes)[index];
                    into[at((int)c, (int)bin, (int)frame)] = value;
                }
            }
        }
    }];
    return ok;
}

// The backing's spectrum of `features` from `model` into `into`, NO and `error` when it failed.
static BOOL predict(MLModel *model, MLDictionaryFeatureProvider *features, float *into, NSError **error) {
    id<MLFeatureProvider> result = [model predictionFromFeatures:features error:error];
    MLMultiArray *output = [result featureValueForName:kOutput].multiArrayValue;
    if (output && readOutput(output, into)) return YES;
    if (error && !*error) *error = [NSError errorWithDomain:@"SGSing" code:1 userInfo:@{NSLocalizedDescriptionKey: @"The lead/backing model answered in a shape Karaoke does not read"}];
    return NO;
}

+ (double)warmUp:(MLModel *)model error:(NSError **)error {
    float *silence = calloc(kSGKaraokeSpectrumFloats, sizeof(float)), *out = malloc(kSGKaraokeSpectrumFloats * sizeof(float));
    double took = -1;
    MLMultiArray *input = silence && out ? [[MLMultiArray alloc] initWithDataPointer:silence shape:@[@1, @4, @(kSGKaraokeBins), @(kSGKaraokeSTFTFrames)]
                                                                           dataType:MLMultiArrayDataTypeFloat32
                                                                            strides:@[@(4 * kSGKaraokeBins * kSGKaraokeSTFTFrames), @(kSGKaraokeBins * kSGKaraokeSTFTFrames), @(kSGKaraokeSTFTFrames), @1]
                                                                        deallocator:nil error:error] : nil;
    MLDictionaryFeatureProvider *features = input ? [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{kInput: input} error:error] : nil;
    if (features) {
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        @autoreleasepool {
            if (predict(model, features, out, error)) took = CFAbsoluteTimeGetCurrent() - began;
        }
        // Silence must come back as silence, not as the non-finite numbers a half-precision floor makes of it.
        for (int i = 0; took >= 0 && i < kSGKaraokeSpectrumFloats; i++) {
            if (!isfinite(out[i])) {
                took = -1;
                if (error) *error = [NSError errorWithDomain:@"SGSing" code:2 userInfo:@{NSLocalizedDescriptionKey: @"The lead/backing model turned silence into numbers that are not finite"}];
            }
        }
    }
    input = nil;   // before the memory it points into
    free(silence);
    free(out);
    return took;
}

- (int)chunkFrames { return kSGKaraokeChunkFrames; }
- (int)strideFrames { return 0; }

- (SGSingKaraokeStats)stats {
    os_unfair_lock_lock(&_lock);
    SGSingKaraokeStats stats = _stats;
    os_unfair_lock_unlock(&_lock);
    return stats;
}

- (BOOL)separateLeft:(const float *)left right:(const float *)right
            leadLeft:(float *)leadLeft leadRight:(float *)leadRight
         backingLeft:(float *)backingLeft backingRight:(float *)backingRight
               error:(NSError **)error {
    if (!_model) return NO;
    // UVR peak-normalizes the chunk going in and scales the answer back by the peak.
    float peakLeft = 0, peakRight = 0;
    vDSP_maxmgv(left, 1, &peakLeft, kSGKaraokeChunkFrames);
    vDSP_maxmgv(right, 1, &peakRight, kSGKaraokeChunkFrames);
    float peak = fmaxf(peakLeft, peakRight);
    float scale = peak > 1e-5f ? 1 / peak : 1;
    vDSP_vsmul(left, 1, &scale, _norm[0], 1, kSGKaraokeChunkFrames);
    vDSP_vsmul(right, 1, &scale, _norm[1], 1, kSGKaraokeChunkFrames);
    [self analyzeLeft:_norm[0] right:_norm[1] into:_spectrum];
    MLDictionaryFeatureProvider *features = [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{kInput: _input} error:error];
    if (!features) return NO;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    if (!predict(_model, features, _backing, error)) {
        noteFailure(&_lock, &_stats, error ? *error : nil, nil);
        return NO;
    }
    double took = CFAbsoluteTimeGetCurrent() - began;
    [self synthesizeChannel:0 from:_backing into:backingLeft];
    [self synthesizeChannel:1 from:_backing into:backingRight];
    if (peak > 1e-5f) {
        vDSP_vsmul(backingLeft, 1, &peak, backingLeft, 1, kSGKaraokeChunkFrames);
        vDSP_vsmul(backingRight, 1, &peak, backingRight, 1, kSGKaraokeChunkFrames);
    }
    // The lead is the vocals less the compensated backing (UVR).
    float minus = -kCompensate;
    vDSP_vsma(backingLeft, 1, &minus, left, 1, leadLeft, 1, kSGKaraokeChunkFrames);
    vDSP_vsma(backingRight, 1, &minus, right, 1, leadRight, 1, kSGKaraokeChunkFrames);
    float vocalsPower = 0, backingPower = 0;
    vDSP_measqv(left, 1, &vocalsPower, kSGKaraokeChunkFrames);
    vDSP_measqv(backingLeft, 1, &backingPower, kSGKaraokeChunkFrames);
    double vocalsRMS = sqrt(vocalsPower), backingRMS = sqrt(backingPower);
    os_unfair_lock_lock(&_lock);
    unsigned long long n = ++_stats.chunks;
    double ms = took * 1000;
    _stats.averageMS = n == 1 ? ms : _stats.averageMS * 0.8 + ms * 0.2;
    _stats.vocalsRMS = n == 1 ? vocalsRMS : _stats.vocalsRMS * 0.8 + vocalsRMS * 0.2;
    _stats.backingRMS = n == 1 ? backingRMS : _stats.backingRMS * 0.8 + backingRMS * 0.2;
    os_unfair_lock_unlock(&_lock);
    if (n <= 5) SGLog(@"sing: karaoke chunk %llu took %.0f ms, thermal state %s", n, ms, SGSingThermalName());
    if (n == 5) SGLog(@"sing: memory after %llu karaoke chunks: %@", n, SGSingMemoryText());
    return YES;
}

@end

#pragma mark - the large models (BS-RoFormer)

// anvuew's and frazer's karaoke BS-RoFormers, converted to fp16 Core ML (scripts/convert-anvuew-4s in the repo): the
// vocals' spectrogram in, the lead vocal's masked spectrogram out, float [1, 4, 1025, 256] both ("spec" and "vocals"),
// channels left real, left imaginary, right real, right imaginary. STFT: n_fft 2048, hop 512, a periodic Hann window,
// centered with reflect padding, so 130560 frames (2.96 s) make 256 frames of 1025 bins. No normalization. The lead is
// the model's answer and the backing the vocals less the lead. One run takes about 1.7 s on the GPU, so the engine runs
// it once per kRFStride frames, the chunks overlapping by a tenth.
enum {
    kRFFFT = 2048,
    kRFHop = 512,
    kRFHalf = kRFFFT / 2,
    kRFBins = kRFHalf + 1,
    kRFFrames = 256,
    kRFChunk = (kRFFrames - 1) * kRFHop,
    kRFStride = kRFChunk * 9 / 10,
    kRFPad = kRFFFT / 2,
    kRFPadded = kRFChunk + 2 * kRFPad,
    kRFSpectrumFloats = 4 * kRFBins * kRFFrames,
};

static NSString *const kRFInput = @"spec", *const kRFOutput = @"vocals";

static inline size_t atR(int channel, int bin, int frame) {
    return (size_t)(channel * kRFBins + bin) * kRFFrames + frame;
}

@interface SGSingRoformer : NSObject <SGSingLeadBacking>
- (instancetype)initWithModel:(MLModel *)model;
+ (double)warmUp:(MLModel *)model error:(NSError **)error;
@end

static BOOL rfRead(MLMultiArray *array, float *into) {
    NSArray<NSNumber *> *shape = array.shape, *strides = array.strides;
    if (shape.count != 4 || shape[1].intValue != 4 || shape[2].intValue != kRFBins || shape[3].intValue != kRFFrames) return NO;
    MLMultiArrayDataType type = array.dataType;
    if (type != MLMultiArrayDataTypeFloat32 && type != MLMultiArrayDataTypeFloat16) return NO;
    NSInteger s1 = strides[1].integerValue, s2 = strides[2].integerValue, s3 = strides[3].integerValue;
    __block BOOL ok = YES;
    [array getBytesWithHandler:^(const void *bytes, NSInteger size) {
        NSInteger elementSize = type == MLMultiArrayDataTypeFloat32 ? 4 : 2;
        NSInteger last = ((4 - 1) * s1 + (kRFBins - 1) * s2 + (kRFFrames - 1) * s3) * elementSize;
        if (last >= size) {
            ok = NO;
            return;
        }
        BOOL contiguous = s1 == kRFBins * kRFFrames && s2 == kRFFrames && s3 == 1;
        if (contiguous && type == MLMultiArrayDataTypeFloat32) {
            memcpy(into, bytes, kRFSpectrumFloats * sizeof(float));
            return;
        }
        for (NSInteger c = 0; c < 4; c++) {
            for (NSInteger bin = 0; bin < kRFBins; bin++) {
                for (NSInteger frame = 0; frame < kRFFrames; frame++) {
                    NSInteger index = c * s1 + bin * s2 + frame * s3;
                    float value = type == MLMultiArrayDataTypeFloat32 ? ((const float *)bytes)[index] : (float)((const _Float16 *)bytes)[index];
                    into[atR((int)c, (int)bin, (int)frame)] = value;
                }
            }
        }
    }];
    return ok;
}

static BOOL rfPredict(MLModel *model, MLDictionaryFeatureProvider *features, float *into, NSError **error) {
    id<MLFeatureProvider> result = [model predictionFromFeatures:features error:error];
    MLMultiArray *output = [result featureValueForName:kRFOutput].multiArrayValue;
    if (output && rfRead(output, into)) return YES;
    if (error && !*error) *error = [NSError errorWithDomain:@"SGSing" code:3 userInfo:@{NSLocalizedDescriptionKey: @"The lead/backing model answered in a shape Karaoke does not read"}];
    return NO;
}

@implementation SGSingRoformer {
    MLModel *_model;
    os_unfair_lock _lock;
    SGSingKaraokeStats _stats;
    MLMultiArray *_input;
    vDSP_DFT_Setup _forward, _inverse;
    float _window[kRFFFT];
    float _envelope[kRFChunk];
    float _padded[kRFPadded];
    float _frame[kRFFFT];
    float _real[kRFHalf], _imag[kRFHalf], _outReal[kRFHalf], _outImag[kRFHalf];
    float _sum[kRFPadded];
    float *_spectrum, *_output;
    MLModel *_pending;   // a reloaded model, taken up by the next run
    int _streak;
    BOOL _reloading, _needsReload;
    MLModelConfiguration *_configuration;
    CFAbsoluteTime _lastReload;
}

- (instancetype)initWithModel:(MLModel *)model {
    if (!(self = [super init])) return nil;
    watchForeground();
    _model = model;
    _lock = OS_UNFAIR_LOCK_INIT;
    _forward = vDSP_DFT_zrop_CreateSetup(NULL, kRFFFT, vDSP_DFT_FORWARD);
    _inverse = vDSP_DFT_zrop_CreateSetup(_forward, kRFFFT, vDSP_DFT_INVERSE);
    _spectrum = calloc(kRFSpectrumFloats, sizeof(float));
    _output = calloc(kRFSpectrumFloats, sizeof(float));
    if (!_forward || !_inverse || !_spectrum || !_output) return nil;
    for (int n = 0; n < kRFFFT; n++) _window[n] = 0.5f * (1 - cosf(2 * (float)M_PI * n / kRFFFT));
    float squares[kRFFFT];
    vDSP_vsq(_window, 1, squares, 1, kRFFFT);
    memset(_sum, 0, sizeof _sum);
    for (int t = 0; t < kRFFrames; t++) vDSP_vadd(_sum + t * kRFHop, 1, squares, 1, _sum + t * kRFHop, 1, kRFFFT);
    for (int i = 0; i < kRFChunk; i++) _envelope[i] = 1 / _sum[i + kRFPad];
    NSError *error;
    _input = [[MLMultiArray alloc] initWithDataPointer:_spectrum shape:@[@1, @4, @(kRFBins), @(kRFFrames)]
                                              dataType:MLMultiArrayDataTypeFloat32
                                               strides:@[@(4 * kRFBins * kRFFrames), @(kRFBins * kRFFrames), @(kRFFrames), @1]
                                           deallocator:nil error:&error];
    if (!_input) return nil;
    return self;
}

- (void)dealloc {
    if (_inverse) vDSP_DFT_DestroySetup(_inverse);
    if (_forward) vDSP_DFT_DestroySetup(_forward);
    free(_spectrum);
    free(_output);
}

- (int)chunkFrames { return kRFChunk; }
- (int)strideFrames { return kRFStride; }

- (void)analyzeChannel:(const float *)samples channel:(int)channel {
    memcpy(_padded + kRFPad, samples, kRFChunk * sizeof(float));
    for (int i = 1; i <= kRFPad; i++) {
        _padded[kRFPad - i] = samples[i];
        _padded[kRFPad + kRFChunk - 1 + i] = samples[kRFChunk - 1 - i];
    }
    DSPSplitComplex split = {_real, _imag};
    for (int t = 0; t < kRFFrames; t++) {
        vDSP_vmul(_padded + t * kRFHop, 1, _window, 1, _frame, 1, kRFFFT);
        vDSP_ctoz((const DSPComplex *)_frame, 2, &split, 1, kRFHalf);
        vDSP_DFT_Execute(_forward, _real, _imag, _outReal, _outImag);
        // As in the KARA 2 stage: vDSP's real transform is twice the DFT, with the Nyquist bin where the DC bin's
        // imaginary part would be.
        float *re = _spectrum + atR(2 * channel, 0, t), *im = _spectrum + atR(2 * channel + 1, 0, t);
        re[0] = _outReal[0] * 0.5f;
        im[0] = 0;
        for (int k = 1; k < kRFHalf; k++) {
            re[k * kRFFrames] = _outReal[k] * 0.5f;
            im[k * kRFFrames] = _outImag[k] * 0.5f;
        }
        re[kRFHalf * kRFFrames] = _outImag[0] * 0.5f;
        im[kRFHalf * kRFFrames] = 0;
    }
}

- (void)synthesizeChannel:(int)channel into:(float *)samples {
    memset(_sum, 0, sizeof _sum);
    DSPSplitComplex split = {_outReal, _outImag};
    float scale = 1.0f / kRFFFT;
    for (int t = 0; t < kRFFrames; t++) {
        const float *re = _output + atR(2 * channel, 0, t), *im = _output + atR(2 * channel + 1, 0, t);
        _real[0] = re[0];
        _imag[0] = re[kRFHalf * kRFFrames];
        for (int k = 1; k < kRFHalf; k++) {
            _real[k] = re[k * kRFFrames];
            _imag[k] = im[k * kRFFrames];
        }
        vDSP_DFT_Execute(_inverse, _real, _imag, _outReal, _outImag);
        vDSP_ztoc(&split, 1, (DSPComplex *)_frame, 2, kRFHalf);
        vDSP_vmul(_frame, 1, _window, 1, _frame, 1, kRFFFT);
        vDSP_vsma(_frame, 1, &scale, _sum + t * kRFHop, 1, _sum + t * kRFHop, 1, kRFFFT);
    }
    vDSP_vmul(_sum + kRFPad, 1, _envelope, 1, samples, 1, kRFChunk);
}

+ (double)warmUp:(MLModel *)model error:(NSError **)error {
    float *noise = calloc(kRFSpectrumFloats, sizeof(float)), *out = malloc(kRFSpectrumFloats * sizeof(float));
    double took = -1;
    // Low-level noise, not silence: a half-precision normalization of zeros can answer with numbers that are not finite.
    for (int i = 0; noise && i < kRFSpectrumFloats; i++) noise[i] = 0.05f * sinf((float)i * 0.37f);
    MLMultiArray *input = noise && out ? [[MLMultiArray alloc] initWithDataPointer:noise shape:@[@1, @4, @(kRFBins), @(kRFFrames)]
                                                                           dataType:MLMultiArrayDataTypeFloat32
                                                                            strides:@[@(4 * kRFBins * kRFFrames), @(kRFBins * kRFFrames), @(kRFFrames), @1]
                                                                        deallocator:nil error:error] : nil;
    MLDictionaryFeatureProvider *features = input ? [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{kRFInput: input} error:error] : nil;
    if (features) {
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        @autoreleasepool {
            if (rfPredict(model, features, out, error)) took = CFAbsoluteTimeGetCurrent() - began;
        }
    }
    input = nil;   // before the memory it points into
    free(noise);
    free(out);
    return took;
}

- (SGSingKaraokeStats)stats {
    os_unfair_lock_lock(&_lock);
    SGSingKaraokeStats stats = _stats;
    os_unfair_lock_unlock(&_lock);
    return stats;
}

// Three runs in a row that Core ML refused: the model is let go and loaded afresh on the side, at most once in 30 s. The
// failures were seen with clean input, so what is refused is the loaded model's GPU run. The old model goes first, as two
// copies of a large model at once would be too much memory; until the new one is in, runs are not separated.
- (void)failedRun {
    os_unfair_lock_lock(&_lock);
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (!sg_foreground) _streak = 0;   // in the background the GPU is refused anyway, and a reload from there is not safe
    BOOL reload = sg_foreground && ++_streak >= 3 && !_reloading && now - _lastReload > 30;
    MLModelConfiguration *configuration = nil;
    if (reload) {
        _reloading = YES;
        _lastReload = now;
        configuration = _model.configuration ?: [MLModelConfiguration new];
        _configuration = configuration;
        _model = nil;
    }
    os_unfair_lock_unlock(&_lock);
    if (reload) [self reloadWith:configuration];
}

- (void)reloadWith:(MLModelConfiguration *)configuration {
    __strong SGSingRoformer *me = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *reloadError = nil;
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        NSURL *url = compiledModelURL();
        MLModel *fresh = url ? [MLModel modelWithContentsOfURL:url configuration:configuration error:&reloadError] : nil;
        double warm = fresh ? [SGSingRoformer warmUp:fresh error:&reloadError] : -1;
        NSString *note = warm >= 0 ? [NSString stringWithFormat:@"loaded again in %.1f s", CFAbsoluteTimeGetCurrent() - began]
                                   : [NSString stringWithFormat:@"did not work: %@", reloadError.localizedDescription ?: @"no model file"];
        os_unfair_lock_lock(&me->_lock);
        me->_pending = warm >= 0 ? fresh : nil;
        me->_needsReload = warm < 0;   // tried again by a later run, 30 s on at the soonest
        me->_streak = 0;
        me->_reloading = NO;
        os_unfair_lock_unlock(&me->_lock);
        os_unfair_lock_lock(&sg_failureLock);
        sg_reloads++;
        sg_reloadNote = note;
        os_unfair_lock_unlock(&sg_failureLock);
        SGLog(@"sing: the large karaoke model, after failed runs in a row: %@", note);
    });
}

- (BOOL)separateLeft:(const float *)left right:(const float *)right
            leadLeft:(float *)leadLeft leadRight:(float *)leadRight
         backingLeft:(float *)backingLeft backingRight:(float *)backingRight
               error:(NSError **)error {
    os_unfair_lock_lock(&_lock);
    if (_pending) {
        _model = _pending;
        _pending = nil;
    }
    MLModelConfiguration *retryConfiguration = nil;
    if (!_model && _needsReload && !_reloading && sg_foreground && CFAbsoluteTimeGetCurrent() - _lastReload > 30) {
        _reloading = YES;
        _needsReload = NO;
        _lastReload = CFAbsoluteTimeGetCurrent();
        retryConfiguration = _configuration;
    }
    os_unfair_lock_unlock(&_lock);
    if (retryConfiguration) [self reloadWith:retryConfiguration];
    if (!_model) return NO;
    float peakLeft = 0, peakRight = 0;
    vDSP_maxmgv(left, 1, &peakLeft, kRFChunk);
    vDSP_maxmgv(right, 1, &peakRight, kRFChunk);
    if (fmaxf(peakLeft, peakRight) < 1e-4f) {   // silence stays silence, without a run
        memset(leadLeft, 0, kRFChunk * sizeof(float));
        memset(leadRight, 0, kRFChunk * sizeof(float));
        memset(backingLeft, 0, kRFChunk * sizeof(float));
        memset(backingRight, 0, kRFChunk * sizeof(float));
        return YES;
    }
    // Audio that is not finite would fail the run for the whole chunk: pass it on as silence instead.
    float energyLeft = 0, energyRight = 0;
    vDSP_svesq(left, 1, &energyLeft, kRFChunk);
    vDSP_svesq(right, 1, &energyRight, kRFChunk);
    if (!isfinite(energyLeft) || !isfinite(energyRight)) {
        SGLog(@"sing: a large karaoke chunk had audio that is not finite, passed on as silence");
        memset(leadLeft, 0, kRFChunk * sizeof(float));
        memset(leadRight, 0, kRFChunk * sizeof(float));
        memset(backingLeft, 0, kRFChunk * sizeof(float));
        memset(backingRight, 0, kRFChunk * sizeof(float));
        return YES;
    }
    [self analyzeChannel:left channel:0];
    [self analyzeChannel:right channel:1];
    MLDictionaryFeatureProvider *features = [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{kRFInput: _input} error:error];
    if (!features) return NO;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    if (!rfPredict(_model, features, _output, error)) {
        // What went in, to tell a bad input from a run the GPU refused: the peak and the energy.
        NSString *context = [NSString stringWithFormat:@"input peak %.4f energy %.2f/%.2f, app in the %@", fmaxf(peakLeft, peakRight), energyLeft, energyRight,
                             sg_foreground ? @"foreground" : @"background"];
        noteFailure(&_lock, &_stats, error ? *error : nil, context);
        noteRun(NO);
        [self failedRun];
        return NO;
    }
    double took = CFAbsoluteTimeGetCurrent() - began;
    noteRun(YES);
    [self synthesizeChannel:0 into:leadLeft];
    [self synthesizeChannel:1 into:leadRight];
    vDSP_vsub(leadLeft, 1, left, 1, backingLeft, 1, kRFChunk);
    vDSP_vsub(leadRight, 1, right, 1, backingRight, 1, kRFChunk);
    float vocalsPower = 0, backingPower = 0;
    vDSP_measqv(left, 1, &vocalsPower, kRFChunk);
    vDSP_measqv(backingLeft, 1, &backingPower, kRFChunk);
    double vocalsRMS = sqrt(vocalsPower), backingRMS = sqrt(backingPower);
    os_unfair_lock_lock(&_lock);
    unsigned long long n = ++_stats.chunks;
    _streak = 0;
    double ms = took * 1000;
    _stats.averageMS = n == 1 ? ms : _stats.averageMS * 0.8 + ms * 0.2;
    _stats.vocalsRMS = n == 1 ? vocalsRMS : _stats.vocalsRMS * 0.8 + vocalsRMS * 0.2;
    _stats.backingRMS = n == 1 ? backingRMS : _stats.backingRMS * 0.8 + backingRMS * 0.2;
    os_unfair_lock_unlock(&_lock);
    if (n <= 5) SGLog(@"sing: large karaoke chunk %llu took %.0f ms, thermal state %s", n, ms, SGSingThermalName());
    if (n == 5) SGLog(@"sing: memory after %llu large karaoke chunks: %@", n, SGSingMemoryText());
    return YES;
}

@end

#pragma mark - the Neural Engine models (karaoke BS/Mel-Band RoFormer, scripts/convert-*-ane in the repo)

// anvuew's and becruily's karaoke RoFormers rewritten for the Neural Engine (the layout the HyperACE voice model uses):
// the vocals' spectrum in, both stems' out, float [1, 2050, T, 2] in ("spectrum") and [1, 4100, T, 2] out ("stems_spectrum").
// Axis 1 is bin-major with the two channels interleaved (bin f of channel c at 2f + c), the last axis real then imaginary,
// n_fft 2048, hop 441, a periodic Hann window, centered with reflect padding, T read off the model's input (201 frames for
// two seconds). Stem 0 is the lead vocal (rows 0 to 2049); the backing is the vocals less the lead. The engine runs it
// once per stride (build 76: three eighths of a window, 0.75 s of a 2 s window; 1.5 s of the 4 s one), the chunks overlapping by five eighths.
enum {
    kANFFT = 2048,
    kANHop = 441,
    kANHalf = kANFFT / 2,
    kANBins = kANHalf + 1,
    kANPad = kANFFT / 2,
    kANMaxFrames = 801,   // a window of up to 8 s
};

static NSString *const kANInput = @"spectrum", *const kANOutput = @"stems_spectrum";

static inline size_t anAt(int bin, int channel, int frame, int frames) {
    return ((size_t)(2 * bin + channel) * frames + frame) * 2;
}

// The STFT frames the model takes: its `spectrum` input's third axis, 201 (two seconds) when it does not say.
static int anFramesOf(MLModel *model) {
    MLFeatureDescription *input = model.modelDescription.inputDescriptionsByName[kANInput];
    NSArray<NSNumber *> *shape = input.multiArrayConstraint.shape;
    int frames = shape.count == 4 ? shape[2].intValue : 201;
    return frames >= 3 && frames <= kANMaxFrames ? frames : 201;
}

// The model's answer into `into` ([4100][frames][2] floats), by its strides, float32 or 16.
static BOOL anRead(MLMultiArray *array, float *into, int frames) {
    NSArray<NSNumber *> *shape = array.shape, *strides = array.strides;
    if (shape.count != 4 || shape[1].intValue != 4 * kANBins || shape[2].intValue != frames || shape[3].intValue != 2) return NO;
    MLMultiArrayDataType type = array.dataType;
    if (type != MLMultiArrayDataTypeFloat32 && type != MLMultiArrayDataTypeFloat16) return NO;
    NSInteger rows = shape[1].integerValue;
    NSInteger s1 = strides[1].integerValue, s2 = strides[2].integerValue, s3 = strides[3].integerValue;
    __block BOOL ok = YES;
    [array getBytesWithHandler:^(const void *bytes, NSInteger size) {
        NSInteger elementSize = type == MLMultiArrayDataTypeFloat32 ? 4 : 2;
        NSInteger last = ((rows - 1) * s1 + (frames - 1) * s2 + s3) * elementSize;
        if (last >= size) {
            ok = NO;
            return;
        }
        BOOL contiguous = s3 == 1 && s2 == 2 && s1 == (NSInteger)frames * 2;
        if (contiguous && type == MLMultiArrayDataTypeFloat32) {
            memcpy(into, bytes, (size_t)rows * frames * 2 * sizeof(float));
            return;
        }
        for (NSInteger row = 0; row < rows; row++) {
            for (NSInteger frame = 0; frame < frames; frame++) {
                for (NSInteger part = 0; part < 2; part++) {
                    NSInteger index = row * s1 + frame * s2 + part * s3;
                    float value = type == MLMultiArrayDataTypeFloat32 ? ((const float *)bytes)[index] : (float)((const _Float16 *)bytes)[index];
                    into[(row * frames + frame) * 2 + part] = value;
                }
            }
        }
    }];
    return ok;
}

static BOOL anPredict(MLModel *model, MLDictionaryFeatureProvider *features, float *into, int frames, NSError **error) {
    id<MLFeatureProvider> result = [model predictionFromFeatures:features error:error];
    MLMultiArray *output = [result featureValueForName:kANOutput].multiArrayValue;
    if (output && anRead(output, into, frames)) return YES;
    if (error && !*error) *error = [NSError errorWithDomain:@"SGSing" code:4 userInfo:@{NSLocalizedDescriptionKey: @"The lead/backing model answered in a shape Karaoke does not read"}];
    return NO;
}

@interface SGSingAne : NSObject <SGSingLeadBacking>
- (instancetype)initWithModel:(MLModel *)model;
+ (double)warmUp:(MLModel *)model error:(NSError **)error;
@end

@implementation SGSingAne {
    MLModel *_model;
    os_unfair_lock _lock;
    SGSingKaraokeStats _stats;
    MLMultiArray *_input;
    vDSP_DFT_Setup _forward, _inverse;
    float _window[kANFFT];
    float _frame[kANFFT];
    float _real[kANHalf], _imag[kANHalf], _outReal[kANHalf], _outImag[kANHalf];
    int _frames, _chunk, _stride;
    float *_envelope, *_padded, *_sum, *_spectrum, *_output;
}

- (instancetype)initWithModel:(MLModel *)model {
    if (!(self = [super init])) return nil;
    _model = model;
    _lock = OS_UNFAIR_LOCK_INIT;
    _frames = anFramesOf(model);
    _chunk = (_frames - 1) * kANHop;
    // Build 76: three eighths of a window, rounded down to a whole hop (0.75 s of a 2 s window), so the chunks overlap by
    // five eighths (1.25 s): each sound is heard away from the edges of a window, where the model has least context.
    _stride = (_chunk * 3 / 8 / kANHop) * kANHop;
    _forward = vDSP_DFT_zrop_CreateSetup(NULL, kANFFT, vDSP_DFT_FORWARD);
    _inverse = vDSP_DFT_zrop_CreateSetup(_forward, kANFFT, vDSP_DFT_INVERSE);
    size_t padded = (size_t)_chunk + 2 * kANPad, floats = (size_t)2 * kANBins * _frames * 2;
    _envelope = calloc(_chunk, sizeof(float));
    _padded = calloc(padded, sizeof(float));
    _sum = calloc(padded, sizeof(float));
    _spectrum = calloc(floats, sizeof(float));
    _output = calloc(floats * 2, sizeof(float));
    if (!_forward || !_inverse || !_envelope || !_padded || !_sum || !_spectrum || !_output) return nil;
    watchForeground();
    // torch.hann_window's default, periodic: the denominator is N, not N - 1.
    for (int n = 0; n < kANFFT; n++) _window[n] = 0.5f * (1 - cosf(2 * (float)M_PI * n / kANFFT));
    float squares[kANFFT];
    vDSP_vsq(_window, 1, squares, 1, kANFFT);
    for (int t = 0; t < _frames; t++) vDSP_vadd(_sum + t * kANHop, 1, squares, 1, _sum + t * kANHop, 1, kANFFT);
    for (int i = 0; i < _chunk; i++) _envelope[i] = 1 / _sum[i + kANPad];
    NSError *error;
    _input = [[MLMultiArray alloc] initWithDataPointer:_spectrum shape:@[@1, @(2 * kANBins), @(_frames), @2]
                                              dataType:MLMultiArrayDataTypeFloat32
                                               strides:@[@(2 * kANBins * _frames * 2), @(_frames * 2), @2, @1]
                                           deallocator:nil error:&error];
    if (!_input) return nil;
    return self;
}

- (void)dealloc {
    if (_inverse) vDSP_DFT_DestroySetup(_inverse);
    if (_forward) vDSP_DFT_DestroySetup(_forward);
    free(_envelope);
    free(_padded);
    free(_sum);
    free(_spectrum);
    free(_output);
}

- (int)chunkFrames { return _chunk; }
- (int)strideFrames {
    // Three eighths of a window (build 76) at every thermal state the stage runs in: at thermal fair a longer stride halved the overlap and the
    // lead came through between chunks. From thermal serious the engine holds the stage off altogether.
    return _stride;
}

- (void)analyzeChannel:(const float *)samples channel:(int)channel {
    // Reflect padding, the edge sample itself not repeated (torch's "reflect").
    memcpy(_padded + kANPad, samples, (size_t)_chunk * sizeof(float));
    for (int i = 1; i <= kANPad; i++) {
        _padded[kANPad - i] = samples[i];
        _padded[kANPad + _chunk - 1 + i] = samples[_chunk - 1 - i];
    }
    DSPSplitComplex split = {_real, _imag};
    for (int t = 0; t < _frames; t++) {
        vDSP_vmul(_padded + t * kANHop, 1, _window, 1, _frame, 1, kANFFT);
        vDSP_ctoz((const DSPComplex *)_frame, 2, &split, 1, kANHalf);
        vDSP_DFT_Execute(_forward, _real, _imag, _outReal, _outImag);
        // vDSP's real transform comes out twice the DFT, with the Nyquist bin's real part where the DC bin's imaginary part would be.
        float *dc = _spectrum + anAt(0, channel, t, _frames), *nyquist = _spectrum + anAt(kANHalf, channel, t, _frames);
        dc[0] = _outReal[0] * 0.5f;
        dc[1] = 0;
        nyquist[0] = _outImag[0] * 0.5f;
        nyquist[1] = 0;
        for (int k = 1; k < kANHalf; k++) {
            float *bin = _spectrum + anAt(k, channel, t, _frames);
            bin[0] = _outReal[k] * 0.5f;
            bin[1] = _outImag[k] * 0.5f;
        }
    }
}

// Stem 0 (the lead) of the answer, one channel, through the inverse STFT: overlap-add of the windowed frames over the window's squared sum.
- (void)synthesizeChannel:(int)channel into:(float *)samples {
    memset(_sum, 0, ((size_t)_chunk + 2 * kANPad) * sizeof(float));
    DSPSplitComplex split = {_outReal, _outImag};
    float scale = 1.0f / kANFFT;
    for (int t = 0; t < _frames; t++) {
        _real[0] = _output[anAt(0, channel, t, _frames)];
        _imag[0] = _output[anAt(kANHalf, channel, t, _frames)];
        for (int k = 1; k < kANHalf; k++) {
            const float *bin = _output + anAt(k, channel, t, _frames);
            _real[k] = bin[0];
            _imag[k] = bin[1];
        }
        vDSP_DFT_Execute(_inverse, _real, _imag, _outReal, _outImag);
        vDSP_ztoc(&split, 1, (DSPComplex *)_frame, 2, kANHalf);
        vDSP_vmul(_frame, 1, _window, 1, _frame, 1, kANFFT);
        vDSP_vsma(_frame, 1, &scale, _sum + t * kANHop, 1, _sum + t * kANHop, 1, kANFFT);
    }
    vDSP_vmul(_sum + kANPad, 1, _envelope, 1, samples, 1, _chunk);
}

+ (double)warmUp:(MLModel *)model error:(NSError **)error {
    int frames = anFramesOf(model);
    size_t floats = (size_t)2 * kANBins * frames * 2;
    float *noise = calloc(floats, sizeof(float)), *out = malloc(floats * 2 * sizeof(float));
    double took = -1;
    // Low-level noise, not silence: a half-precision normalization of zeros can answer with numbers that are not finite.
    for (size_t i = 0; noise && i < floats; i++) noise[i] = 0.05f * sinf((float)i * 0.37f);
    MLMultiArray *input = noise && out ? [[MLMultiArray alloc] initWithDataPointer:noise shape:@[@1, @(2 * kANBins), @(frames), @2]
                                                                          dataType:MLMultiArrayDataTypeFloat32
                                                                           strides:@[@(2 * kANBins * frames * 2), @(frames * 2), @2, @1]
                                                                       deallocator:nil error:error] : nil;
    MLDictionaryFeatureProvider *features = input ? [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{kANInput: input} error:error] : nil;
    if (features) {
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        @autoreleasepool {
            if (anPredict(model, features, out, frames, error)) took = CFAbsoluteTimeGetCurrent() - began;
        }
    }
    input = nil;   // before the memory it points into
    free(noise);
    free(out);
    return took;
}

- (SGSingKaraokeStats)stats {
    os_unfair_lock_lock(&_lock);
    SGSingKaraokeStats stats = _stats;
    os_unfair_lock_unlock(&_lock);
    return stats;
}

- (BOOL)separateLeft:(const float *)left right:(const float *)right
            leadLeft:(float *)leadLeft leadRight:(float *)leadRight
         backingLeft:(float *)backingLeft backingRight:(float *)backingRight
               error:(NSError **)error {
    float peakLeft = 0, peakRight = 0;
    vDSP_maxmgv(left, 1, &peakLeft, (vDSP_Length)_chunk);
    vDSP_maxmgv(right, 1, &peakRight, (vDSP_Length)_chunk);
    size_t bytes = (size_t)_chunk * sizeof(float);
    if (fmaxf(peakLeft, peakRight) < 1e-4f) {   // silence stays silence, without a run
        memset(leadLeft, 0, bytes);
        memset(leadRight, 0, bytes);
        memset(backingLeft, 0, bytes);
        memset(backingRight, 0, bytes);
        return YES;
    }
    // Audio that is not finite would fail the run for the whole chunk: pass it on as silence instead.
    float energyLeft = 0, energyRight = 0;
    vDSP_svesq(left, 1, &energyLeft, (vDSP_Length)_chunk);
    vDSP_svesq(right, 1, &energyRight, (vDSP_Length)_chunk);
    if (!isfinite(energyLeft) || !isfinite(energyRight)) {
        SGLog(@"sing: a karaoke chunk had audio that is not finite, passed on as silence");
        memset(leadLeft, 0, bytes);
        memset(leadRight, 0, bytes);
        memset(backingLeft, 0, bytes);
        memset(backingRight, 0, bytes);
        return YES;
    }
    [self analyzeChannel:left channel:0];
    [self analyzeChannel:right channel:1];
    MLDictionaryFeatureProvider *features = [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{kANInput: _input} error:error];
    if (!features) return NO;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    if (!anPredict(_model, features, _output, _frames, error)) {
        NSString *context = [NSString stringWithFormat:@"input peak %.4f energy %.2f/%.2f, app in the %@", fmaxf(peakLeft, peakRight), energyLeft, energyRight,
                             sg_foreground ? @"foreground" : @"background"];
        noteFailure(&_lock, &_stats, error ? *error : nil, context);
        noteRun(NO);
        return NO;
    }
    double took = CFAbsoluteTimeGetCurrent() - began;
    noteRun(YES);
    [self synthesizeChannel:0 into:leadLeft];
    [self synthesizeChannel:1 into:leadRight];
    vDSP_vsub(leadLeft, 1, left, 1, backingLeft, 1, (vDSP_Length)_chunk);
    vDSP_vsub(leadRight, 1, right, 1, backingRight, 1, (vDSP_Length)_chunk);
    float vocalsPower = 0, backingPower = 0;
    vDSP_measqv(left, 1, &vocalsPower, (vDSP_Length)_chunk);
    vDSP_measqv(backingLeft, 1, &backingPower, (vDSP_Length)_chunk);
    double vocalsRMS = sqrt(vocalsPower), backingRMS = sqrt(backingPower);
    os_unfair_lock_lock(&_lock);
    unsigned long long n = ++_stats.chunks;
    double ms = took * 1000;
    _stats.averageMS = n == 1 ? ms : _stats.averageMS * 0.8 + ms * 0.2;
    _stats.vocalsRMS = n == 1 ? vocalsRMS : _stats.vocalsRMS * 0.8 + vocalsRMS * 0.2;
    _stats.backingRMS = n == 1 ? backingRMS : _stats.backingRMS * 0.8 + backingRMS * 0.2;
    os_unfair_lock_unlock(&_lock);
    if (n <= 5) SGLog(@"sing: Neural Engine karaoke chunk %llu took %.0f ms, thermal state %s", n, ms, SGSingThermalName());
    if (n == 5) SGLog(@"sing: memory after %llu Neural Engine karaoke chunks: %@", n, SGSingMemoryText());
    return YES;
}

@end

#pragma mark - the choices

static SGSingKaraokeKind chosenKind(void) {
    // This build ships one karaoke model, anvuew's, on the Neural Engine (the Anvuew slot): a pick left in the
    // settings by a probe build must not choose another.
    return SGSingKaraokeKindAnvuew;
}

static NSInteger chosenUnits(void) {
    NSInteger v = [NSUserDefaults.standardUserDefaults integerForKey:SGKeySingKaraokeUnits];
    return v < 0 || v > 2 ? 0 : v;
}

static NSString *kindName(SGSingKaraokeKind kind) {
    return kind == SGSingKaraokeKindAnvuew ? @"anvuew" : kind == SGSingKaraokeKindFrazer ? @"frazer" : @"KARA 2";
}

static NSString *kindFolder(SGSingKaraokeKind kind) {
    return kind == SGSingKaraokeKindAnvuew ? @"anvuew-ane-4s" : @"kara2";   // the 4 s window (T=401) of the anvuew model; the 2 s one is anvuew-ane
}

static NSString *kindURL(SGSingKaraokeKind kind) {
    NSString *release = kind == SGSingKaraokeKindAnvuew ? @"anvuew-ane-4s-model" : @"kara2-model";
    return [NSString stringWithFormat:@"https://github.com/Clone5030/vitrine/releases/download/%@/%@.mlpackage.zip", release, kindFolder(kind)];
}

static long long kindSize(SGSingKaraokeKind kind) {
    return kind == SGSingKaraokeKindAnvuew ? 97773265 : 24426722;
}

static NSString *kindSHA(SGSingKaraokeKind kind) {
    switch (kind) {
        case SGSingKaraokeKindAnvuew: return @"de33d33e6024b14dbacab49d6a6dae9e2e720c4ee746fd55f7a5634594de1da6";
        case SGSingKaraokeKindFrazer: break;
        case SGSingKaraokeKindKara2: break;
    }
    return @"af1e4dec756d3ce0aad68b5468ce44fc19fc354e8c3d4e2bb99bf4d6d3e21763";
}

static MLComputeUnits computeUnitsFor(SGSingKaraokeKind kind, NSInteger units) {
    if (kind == SGSingKaraokeKindKara2 || units == 2) return MLComputeUnitsAll;
    // The Neural Engine models are laid out for it: units pick is ignored.
    if (@available(iOS 16.0, *)) return MLComputeUnitsCPUAndNeuralEngine;
    return MLComputeUnitsAll;
}

// The backing's boost toward the right end of the balance: Automatic is 2x with KARA 2 (its backing is thin) and none
// with a large model, whose backing is the vocals less the lead and is not.
static void applyBackingBoost(void) {
    NSInteger mode = [NSUserDefaults.standardUserDefaults integerForKey:SGKeySingBackingBoost];
    float boost = mode == 1 ? 2.0f : mode == 2 ? 1.0f : (chosenKind() == SGSingKaraokeKindKara2 ? 2.0f : 1.0f);
    SGSingEngineSetBackingBoost(boost);
}

#pragma mark - the model on the phone

// The model's zip: the karaoke-probe release on the user's own repo. The size and SHA-256 below are of the zip as
// converted for this stage (its notes say how); a download that does not match both is refused.
// (per model: kindURL, kindSize and kindSHA above)

static os_unfair_lock sg_karaokeLock = OS_UNFAIR_LOCK_INIT;
static SGSingKaraokeModelState sg_karaokeState = SGSingKaraokeModelMissing;
static double sg_karaokeProgress;
static NSString *sg_karaokeError;
static id<SGSingLeadBacking> sg_karaokeShared;
static NSInteger sg_karaokeLoadedKey = -1;   // the kind and units of the loaded model
static void (^sg_karaokeChanged)(void);
static BOOL sg_karaokeWorking;   // a download or load is on the queue
static NSString *sg_karaokeStep;          // what a load is doing now, and since when
static CFAbsoluteTime sg_karaokeStepAt;
static NSString *sg_karaokeTimings = @"";   // the steps of the last load and how long each took

static NSInteger karaokeKey(void) {
    return chosenKind() * 10 + (chosenKind() == SGSingKaraokeKindKara2 ? 0 : chosenUnits());
}

static NSURL *karaokeFolder(SGSingKaraokeKind kind) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[[support URLByAppendingPathComponent:@"Vitrine" isDirectory:YES] URLByAppendingPathComponent:@"Sing" isDirectory:YES]
            URLByAppendingPathComponent:kindFolder(kind) isDirectory:YES];
}

// The compiled model of the chosen large model, which is the loaded one.
static NSURL *compiledModelURL(void) {
    SGSingKaraokeKind kind = chosenKind();
    return [karaokeFolder(kind) URLByAppendingPathComponent:[kindFolder(kind) stringByAppendingString:@".mlmodelc"] isDirectory:YES];
}

static void karaokeTell(void) {
    void (^changed)(void);
    os_unfair_lock_lock(&sg_karaokeLock);
    changed = sg_karaokeChanged;
    os_unfair_lock_unlock(&sg_karaokeLock);
    if (!changed) return;
    if (NSThread.isMainThread) changed();
    else dispatch_async(dispatch_get_main_queue(), changed);
}

// Starts the load step `step` (nil: none) and files the one before it, with its time, in the load's timings.
static void karaokeStep(NSString *step) {
    os_unfair_lock_lock(&sg_karaokeLock);
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (sg_karaokeStep) {
        NSString *done = [NSString stringWithFormat:@"%@ %.0f s", sg_karaokeStep, now - sg_karaokeStepAt];
        sg_karaokeTimings = sg_karaokeTimings.length ? [sg_karaokeTimings stringByAppendingFormat:@", %@", done] : done;
    }
    sg_karaokeStep = step;
    sg_karaokeStepAt = now;
    os_unfair_lock_unlock(&sg_karaokeLock);
    karaokeTell();
}

static void karaokeSetState(SGSingKaraokeModelState state, NSString *error) {
    os_unfair_lock_lock(&sg_karaokeLock);
    sg_karaokeState = state;
    sg_karaokeError = error;
    os_unfair_lock_unlock(&sg_karaokeLock);
    karaokeTell();
    // What Sing is doing may have changed with it.
    if (NSThread.isMainThread) [NSNotificationCenter.defaultCenter postNotificationName:SGSingChangedNotification object:nil];
    else dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:SGSingChangedNotification object:nil]; });
}

SGSingKaraokeModelState SGSingKaraokeModelCurrentState(void) {
    os_unfair_lock_lock(&sg_karaokeLock);
    SGSingKaraokeModelState state = sg_karaokeState;
    os_unfair_lock_unlock(&sg_karaokeLock);
    return state;
}

double SGSingKaraokeModelProgress(void) {
    os_unfair_lock_lock(&sg_karaokeLock);
    double progress = sg_karaokeProgress;
    os_unfair_lock_unlock(&sg_karaokeLock);
    return progress;
}

NSString *SGSingKaraokeModelError(void) {
    os_unfair_lock_lock(&sg_karaokeLock);
    NSString *error = sg_karaokeError;
    os_unfair_lock_unlock(&sg_karaokeLock);
    return error;
}

id<SGSingLeadBacking> SGSingKaraokeShared(void) {
    os_unfair_lock_lock(&sg_karaokeLock);
    id<SGSingLeadBacking> shared = sg_karaokeShared;
    os_unfair_lock_unlock(&sg_karaokeLock);
    return shared;
}

void SGSingKaraokeSetChanged(void (^changed)(void)) {
    os_unfair_lock_lock(&sg_karaokeLock);
    sg_karaokeChanged = [changed copy];
    os_unfair_lock_unlock(&sg_karaokeLock);
}

NSString *SGSingKaraokeStatusText(void) {
    switch (SGSingKaraokeModelCurrentState()) {
        case SGSingKaraokeModelMissing: return @"Not downloaded";
        case SGSingKaraokeModelDownloading: return [NSString stringWithFormat:@"Downloading %.0f%%", SGSingKaraokeModelProgress() * 100];
        case SGSingKaraokeModelLoading: {
            os_unfair_lock_lock(&sg_karaokeLock);
            NSString *step = sg_karaokeStep;
            double seconds = CFAbsoluteTimeGetCurrent() - sg_karaokeStepAt;
            os_unfair_lock_unlock(&sg_karaokeLock);
            return step ? [NSString stringWithFormat:@"Loading: %@, %.0f s", step, seconds] : @"Loading";
        }
        case SGSingKaraokeModelReady: return @"Ready";
        case SGSingKaraokeModelFailed: return SGSingKaraokeModelError() ?: @"Failed";
    }
    return @"";
}

NSString *SGSingKaraokeDebugText(void) {
    id<SGSingLeadBacking> shared = SGSingKaraokeShared();
    if (!shared) {
        os_unfair_lock_lock(&sg_karaokeLock);
        NSString *timings = sg_karaokeTimings;
        os_unfair_lock_unlock(&sg_karaokeLock);
        return timings.length ? [NSString stringWithFormat:@"%@ not loaded · last load: %@", kindName(chosenKind()), timings] : nil;
    }
    SGSingKaraokeKind kind = chosenKind();
    NSString *where = kind == SGSingKaraokeKindKara2 ? @"the Neural Engine, GPU and CPU" : @"the Neural Engine and CPU";
    SGSingKaraokeStats stats = [shared stats];
    if (!stats.chunks && !stats.failures) return [NSString stringWithFormat:@"%@ on %@ · ready, no chunks yet", kindName(kind), where];
    double ratio = stats.vocalsRMS > 1e-6 ? stats.backingRMS / stats.vocalsRMS * 100 : 0;
    // The model's share of real time: its average run over the sound one run moves the engine on by.
    int advance = [shared strideFrames] ?: kSGSingEngineHop;
    double duty = stats.averageMS / ((double)advance / kSGSingRate * 1000) * 100;
    os_unfair_lock_lock(&sg_failureLock);
    NSString *last = sg_lastFailure;
    NSString *reloaded = sg_reloads ? [NSString stringWithFormat:@" · reloaded %u time(s), last: %@", sg_reloads, sg_reloadNote] : @"";
    if (kind != SGSingKaraokeKindKara2) {
        reloaded = [reloaded stringByAppendingFormat:@" · runs in the foreground %u ok, %u failed; in the background %u ok, %u failed",
                    sg_runsOK[0], sg_runsFailed[0], sg_runsOK[1], sg_runsFailed[1]];
    }
    os_unfair_lock_unlock(&sg_failureLock);
    NSString *pace = duty > 100 ? @" · TOO SLOW: each run takes longer than the sound it covers, so it falls behind. Try another Large model runs on choice or the other model" : duty > 85 ? @" · little headroom: a warm phone may make it fall behind" : @"";
    return [NSString stringWithFormat:@"%@ on %@ · %llu chunks · %.0f ms each (%.0f%% of real time)%@ · %llu failed · backing is %.0f%% of the vocals (RMS %.4f of %.4f)%@",
            kindName(kind), where, stats.chunks, stats.averageMS, duty, pace, stats.failures, ratio, stats.backingRMS, stats.vocalsRMS,
            [(last ? [@" · last failure: " stringByAppendingString:last] : @"") stringByAppendingString:reloaded]];
}

static uint64_t folderBytes(NSURL *folder) {
    uint64_t total = 0;
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSURL *url in [fm enumeratorAtURL:folder includingPropertiesForKeys:@[NSURLFileSizeKey] options:0 errorHandler:nil]) {
        NSNumber *size;
        if ([url getResourceValue:&size forKey:NSURLFileSizeKey error:nil]) total += size.unsignedLongLongValue;
    }
    return total;
}

long long SGSingKaraokeModelBytes(void) {
    return (long long)folderBytes(karaokeFolder(chosenKind()));
}

void SGSingKaraokeDeleteModel(void) {
    os_unfair_lock_lock(&sg_karaokeLock);
    sg_karaokeShared = nil;
    BOOL working = sg_karaokeWorking;
    os_unfair_lock_unlock(&sg_karaokeLock);
    if (working) return;   // the work in flight ends in a state of its own
    [NSFileManager.defaultManager removeItemAtURL:karaokeFolder(chosenKind()) error:nil];
    karaokeSetState(SGSingKaraokeModelMissing, nil);
    SGLog(@"sing: the lead/backing model is removed from the iPhone");
}

static NSString *sha256Of(NSURL *url) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:url error:nil];
    if (!handle) return nil;
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    for (;;) {
        @autoreleasepool {
            NSData *chunk = [handle readDataUpToLength:1 << 20 error:nil];
            if (!chunk.length) break;
            CC_SHA256_Update(&context, chunk.bytes, (CC_LONG)chunk.length);
        }
    }
    [handle closeFile];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static uint16_t rd16(const uint8_t *p) { uint16_t v; memcpy(&v, p, 2); return v; }
static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }

// Unzips `zipURL` into `folder` (stored and deflated entries, no zip64, no encryption); NO and `why` when it cannot.
static BOOL unzip(NSURL *zipURL, NSURL *folder, NSString **why) {
    NSData *data = [NSData dataWithContentsOfURL:zipURL options:NSDataReadingMappedIfSafe error:nil];
    const uint8_t *base = data.bytes;
    size_t size = data.length;
    if (!base || size < 22) { *why = @"zip unreadable"; return NO; }
    // End of central directory: the last 0x06054b50 in the final 64 KB.
    long eocd = -1;
    for (long i = (long)size - 22; i >= 0 && i >= (long)size - 22 - 65535; i--) {
        if (rd32(base + i) == 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) { *why = @"zip has no directory"; return NO; }
    uint32_t count = rd16(base + eocd + 10), dirOffset = rd32(base + eocd + 16);
    if (count == 0xFFFF || dirOffset == 0xFFFFFFFFu || dirOffset >= size) { *why = @"zip64 not supported"; return NO; }
    NSFileManager *fm = NSFileManager.defaultManager;
    size_t at = dirOffset;
    for (uint32_t n = 0; n < count; n++) {
        if (at + 46 > size || rd32(base + at) != 0x02014b50) { *why = @"bad zip directory"; return NO; }
        uint16_t method = rd16(base + at + 10), nameLength = rd16(base + at + 28), extraLength = rd16(base + at + 30), commentLength = rd16(base + at + 32);
        uint32_t compressed = rd32(base + at + 20), uncompressed = rd32(base + at + 24), local = rd32(base + at + 42);
        if (at + 46 + nameLength > size) { *why = @"bad zip name"; return NO; }
        NSString *name = [[NSString alloc] initWithBytes:base + at + 46 length:nameLength encoding:NSUTF8StringEncoding];
        at += 46 + nameLength + extraLength + commentLength;
        if (!name.length || [name hasPrefix:@"__MACOSX"] || [name hasSuffix:@".DS_Store"]) continue;
        if ([name hasPrefix:@"/"] || [name containsString:@".."]) { *why = @"unsafe zip path"; return NO; }
        NSURL *target = [folder URLByAppendingPathComponent:name];
        if ([name hasSuffix:@"/"]) {
            [fm createDirectoryAtURL:target withIntermediateDirectories:YES attributes:nil error:nil];
            continue;
        }
        [fm createDirectoryAtURL:target.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        if ((size_t)local + 30 > size || rd32(base + local) != 0x04034b50) { *why = @"bad zip entry"; return NO; }
        size_t start = (size_t)local + 30 + rd16(base + local + 26) + rd16(base + local + 28);
        if (start + compressed > size) { *why = @"zip entry runs past the end"; return NO; }
        [fm removeItemAtURL:target error:nil];
        if (![fm createFileAtPath:target.path contents:nil attributes:nil]) { *why = @"cannot write a model file"; return NO; }
        NSFileHandle *out = [NSFileHandle fileHandleForWritingToURL:target error:nil];
        if (!out) { *why = @"cannot open a model file"; return NO; }
        if (method == 0) {
            [out writeData:[NSData dataWithBytesNoCopy:(void *)(base + start) length:compressed freeWhenDone:NO]];
        } else if (method == 8) {
            z_stream stream;
            memset(&stream, 0, sizeof stream);
            if (inflateInit2(&stream, -15) != Z_OK) { *why = @"inflate failed to start"; return NO; }
            stream.next_in = (Bytef *)(base + start);
            stream.avail_in = compressed;
            const uInt kChunk = 1 << 20;
            uint8_t *buffer = malloc(kChunk);
            int result = Z_OK;
            unsigned long long total = 0;
            while (result == Z_OK) {
                stream.next_out = buffer;
                stream.avail_out = kChunk;
                result = inflate(&stream, Z_NO_FLUSH);
                uInt produced = kChunk - stream.avail_out;
                if (produced) {
                    [out writeData:[NSData dataWithBytesNoCopy:buffer length:produced freeWhenDone:NO]];
                    total += produced;
                }
            }
            free(buffer);
            inflateEnd(&stream);
            if (result != Z_STREAM_END || total != uncompressed) { *why = [NSString stringWithFormat:@"inflate of %@ failed", name.lastPathComponent]; return NO; }
        } else {
            *why = [NSString stringWithFormat:@"zip method %u not supported", method];
            return NO;
        }
        [out closeFile];
    }
    return YES;
}

// Downloads the zip (Wi-Fi only, as the voice model's download is by default), checks its size and SHA-256, unzips
// it, compiles the mlpackage, loads the model and warms it. Runs on the queue `ensure` dispatches to; every state
// change is announced on the main thread.
static void karaokeWork(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    SGSingKaraokeKind kind = chosenKind();
    NSInteger units = chosenUnits(), key = karaokeKey();
    NSString *wantURL = kindURL(kind), *wantSHA = kindSHA(kind);
    os_unfair_lock_lock(&sg_karaokeLock);
    sg_karaokeTimings = @"";
    sg_karaokeStep = nil;
    os_unfair_lock_unlock(&sg_karaokeLock);
    long long wantSize = kindSize(kind);
    NSURL *folder = karaokeFolder(kind);
    NSURL *zip = [folder URLByAppendingPathComponent:@"model.zip"];
    NSURL *package = [folder URLByAppendingPathComponent:[kindFolder(kind) stringByAppendingString:@".mlpackage"] isDirectory:YES];
    NSURL *compiled = [folder URLByAppendingPathComponent:[kindFolder(kind) stringByAppendingString:@".mlmodelc"] isDirectory:YES];
    NSURL *marker = [folder URLByAppendingPathComponent:@"sha256.txt"];
    NSString *why = nil;

    BOOL haveModel = [fm fileExistsAtPath:package.path] && [fm fileExistsAtPath:compiled.path]
                     && [[NSString stringWithContentsOfURL:marker encoding:NSUTF8StringEncoding error:nil] isEqualToString:wantSHA];
    if (!haveModel) {
        // The download. A zip already there is checked first, so an interrupted load does not download again.
        BOOL haveZip = [fm fileExistsAtPath:zip.path]
                       && [[fm attributesOfItemAtPath:zip.path error:nil][NSFileSize] longLongValue] == wantSize
                       && [sha256Of(zip) isEqualToString:wantSHA];
        if (!haveZip) {
            karaokeSetState(SGSingKaraokeModelDownloading, nil);
            SGLog(@"sing: downloading the lead/backing model (%.1f MB, Wi-Fi only)", wantSize / 1e6);
            NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
            configuration.allowsCellularAccess = NO;
            configuration.timeoutIntervalForRequest = 60;
            configuration.timeoutIntervalForResource = 20 * 60;
            NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            __block NSURL *got = nil;
            __block NSString *failure = nil;
            [fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
            NSURLSessionDownloadTask *task = [session downloadTaskWithURL:[NSURL URLWithString:wantURL]
                                                        completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
                NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
                if (error) failure = error.localizedDescription;
                else if (status != 200) failure = [NSString stringWithFormat:@"HTTP %ld", (long)status];
                else {
                    NSError *moveError = nil;
                    [fm removeItemAtURL:zip error:nil];
                    if ([fm moveItemAtURL:location toURL:zip error:&moveError]) got = zip;
                    else failure = moveError.localizedDescription;
                }
                dispatch_semaphore_signal(done);
            }];
            [task resume];
            CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
            for (;;) {
                if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0) break;
                double seconds = CFAbsoluteTimeGetCurrent() - began;
                os_unfair_lock_lock(&sg_karaokeLock);
                sg_karaokeProgress = task.countOfBytesExpectedToReceive > 0 ? (double)task.countOfBytesReceived / task.countOfBytesExpectedToReceive
                                                                            : (double)task.countOfBytesReceived / wantSize;
                os_unfair_lock_unlock(&sg_karaokeLock);
                karaokeTell();
                if (seconds > 25 * 60) {
                    [task cancel];
                    failure = @"the download timed out";
                    break;
                }
            }
            [session invalidateAndCancel];
            if (!got) {
                karaokeSetState(SGSingKaraokeModelFailed, [NSString stringWithFormat:@"The download needs Wi-Fi (%@). Try again on Wi-Fi.",
                                                           failure ?: @"no connection"]);
                goto out;
            }
            long long size = [[fm attributesOfItemAtPath:zip.path error:nil][NSFileSize] longLongValue];
            NSString *sha = sha256Of(zip);
            if (size != wantSize || ![sha isEqualToString:wantSHA]) {
                [fm removeItemAtURL:zip error:nil];
                karaokeSetState(SGSingKaraokeModelFailed, @"The download did not match its checksum, so it was deleted. Try again.");
                SGLog(@"sing: the lead/backing model's download failed its check (size %lld, sha %@)", size, sha);
                goto out;
            }
            SGLog(@"sing: the lead/backing model is downloaded and checked");
        }
        karaokeSetState(SGSingKaraokeModelLoading, nil);
        karaokeStep(@"unzipping");
        NSURL *unzipped = [folder URLByAppendingPathComponent:@"unzipped" isDirectory:YES];
        [fm removeItemAtURL:unzipped error:nil];
        if (!unzip(zip, unzipped, &why)) {
            karaokeSetState(SGSingKaraokeModelFailed, [NSString stringWithFormat:@"The download would not unzip (%@). Try again.", why]);
            goto out;
        }
        NSURL *found = nil;
        for (NSURL *url in [fm enumeratorAtURL:unzipped includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsSubdirectoryDescendants errorHandler:nil]) {
            if ([url.pathExtension isEqualToString:@"mlpackage"]) { found = url; break; }
        }
        // The zip is the package's own contents (Manifest.json and Data at its root), not a folder holding one.
        if (!found && [fm fileExistsAtPath:[unzipped URLByAppendingPathComponent:@"Manifest.json"].path]) found = unzipped;
        if (!found) {
            karaokeSetState(SGSingKaraokeModelFailed, @"The download held no model. Try again.");
            goto out;
        }
        [fm removeItemAtURL:package error:nil];
        if (![fm moveItemAtURL:found toURL:package error:nil]) {
            karaokeSetState(SGSingKaraokeModelFailed, @"The model would not move into place. Try again.");
            goto out;
        }
        [fm removeItemAtURL:unzipped error:nil];
        [fm removeItemAtURL:zip error:nil];
        karaokeStep(@"compiling");
        NSError *compileError = nil;
        CFAbsoluteTime beganCompile = CFAbsoluteTimeGetCurrent();
        NSURL *built = [MLModel compileModelAtURL:package error:&compileError];
        if (!built) {
            karaokeSetState(SGSingKaraokeModelFailed, [NSString stringWithFormat:@"The model would not compile: %@", compileError.localizedDescription]);
            goto out;
        }
        [fm removeItemAtURL:compiled error:nil];
        if (![fm moveItemAtURL:built toURL:compiled error:nil]) {
            karaokeSetState(SGSingKaraokeModelFailed, @"The compiled model would not move into place. Try again.");
            goto out;
        }
        [wantSHA writeToURL:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
        SGLog(@"sing: the lead/backing model compiled in %.0f s", CFAbsoluteTimeGetCurrent() - beganCompile);
    } else {
        karaokeSetState(SGSingKaraokeModelLoading, nil);
    }

    {
    MLModelConfiguration *configuration = [MLModelConfiguration new];
    configuration.computeUnits = computeUnitsFor(kind, units);
    __block NSError *error = nil;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    __block double warm = -1;
    __block MLModel *model = nil;
    __block BOOL loaded = NO;
    NSString *where = kind == SGSingKaraokeKindKara2 ? @"all units" : @"the Neural Engine";
    karaokeStep([NSString stringWithFormat:@"loading on %@", where]);
    // The load and the first run on another thread, so one that never ends fails after five minutes with a message
    // instead of leaving the page on Loading.
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        model = [MLModel modelWithContentsOfURL:compiled configuration:configuration error:&error];
        loaded = model != nil;
        if (model) {
            karaokeStep(@"warming up");
            warm = kind == SGSingKaraokeKindKara2 ? [SGSingKaraoke warmUp:model error:&error] : [SGSingAne warmUp:model error:&error];
        }
        dispatch_semaphore_signal(finished);
    });
    if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_SEC)) != 0) {
        karaokeSetState(SGSingKaraokeModelFailed, [NSString stringWithFormat:@"The model took over 5 minutes to %@ on %@. Try another choice under Large model runs on.",
                                                   loaded ? @"run its first chunk" : @"load", where]);
        goto out;
    }
    if (!model) {
        karaokeSetState(SGSingKaraokeModelFailed, [NSString stringWithFormat:@"The model would not load: %@", error.localizedDescription]);
        goto out;
    }
    if (warm < 0) {
        karaokeSetState(SGSingKaraokeModelFailed, [NSString stringWithFormat:@"The model failed its first run: %@", error.localizedDescription]);
        goto out;
    }
    SGLog(@"sing: the lead/backing model loaded and warmed in %.1f s, memory %@", CFAbsoluteTimeGetCurrent() - began, SGSingMemoryText());
    SGLog(@"sing: the lead/backing model (%@) is warm (%.0f ms for the first chunk)", kindName(kind), warm * 1000);
    id<SGSingLeadBacking> made = kind == SGSingKaraokeKindKara2 ? [[SGSingKaraoke alloc] initWithModel:model] : [[SGSingAne alloc] initWithModel:model];
    if (!made) {
        karaokeSetState(SGSingKaraokeModelFailed, @"The separator would not start (out of memory?)");
        goto out;
    }
    if (key != karaokeKey()) goto out;   // the choice changed meanwhile: the one chosen now loads next
    os_unfair_lock_lock(&sg_karaokeLock);
    sg_karaokeShared = made;
    sg_karaokeLoadedKey = key;
    os_unfair_lock_unlock(&sg_karaokeLock);
    karaokeSetState(SGSingKaraokeModelReady, nil);
    }
out:
    karaokeStep(nil);
    os_unfair_lock_lock(&sg_karaokeLock);
    sg_karaokeWorking = NO;
    os_unfair_lock_unlock(&sg_karaokeLock);
    if (key != karaokeKey()) SGSingKaraokeEnsure();
}

void SGSingKaraokeEnsure(void) {
    applyBackingBoost();
    os_unfair_lock_lock(&sg_karaokeLock);
    BOOL stale = sg_karaokeState == SGSingKaraokeModelReady && sg_karaokeLoadedKey != karaokeKey();
    if (stale) {   // a model other than the chosen one is loaded
        sg_karaokeShared = nil;
        sg_karaokeState = SGSingKaraokeModelMissing;
    }
    if (sg_karaokeState == SGSingKaraokeModelReady || sg_karaokeWorking) {
        os_unfair_lock_unlock(&sg_karaokeLock);
        return;
    }
    sg_karaokeWorking = YES;
    // A failure tries again from the top.
    if (sg_karaokeState == SGSingKaraokeModelFailed) sg_karaokeState = SGSingKaraokeModelMissing;
    os_unfair_lock_unlock(&sg_karaokeLock);
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("spotifyglass.sing.karaoke", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{ karaokeWork(); });
}

void SGSingKaraokeBoostChanged(void) {
    applyBackingBoost();
}

void SGSingKaraokeSelectionChanged(void) {
    applyBackingBoost();
    os_unfair_lock_lock(&sg_karaokeLock);
    sg_karaokeShared = nil;
    if (!sg_karaokeWorking) {   // a load in flight ends by itself, and starts the chosen one if it is not that
        sg_karaokeState = SGSingKaraokeModelMissing;
        sg_karaokeError = nil;
        sg_karaokeProgress = 0;
    }
    os_unfair_lock_unlock(&sg_karaokeLock);
    karaokeTell();
    if (fabsf(SGSingBalance() - 0.5f) > 0.001f) SGSingKaraokeEnsure();
}
