#import <Accelerate/Accelerate.h>
#import <CoreML/CoreML.h>
#import <mach/mach.h>
#import <os/lock.h>
#import "Core/SGLog.h"
#import "SGSingSeparator.h"

static NSString *const kInput = @"spectrum";
enum {
    kMostFFT = 4096,
    kTogether = 8,                        // frames whose bins go to or from the model's layout in one pass: a bin's frames lie side by side there
    kMostPadded = 87 * 1024 + kMostFFT,   // the samples the Instruments model's frames cover, with half an FFT on each side
};

// The STFT around a model, as its network was trained on, and what it answers.
typedef struct {
    int fft, hop;
    int frames;        // of the STFT; they cover (frames - 1) * hop samples, the window and silence after it
    bool hann;         // a periodic Hann window, or none
    float scale;       // on the spectrum, undone on the way out
    bool levelled;     // each window is brought to a standard deviation of 1 (both channels' middle), undone on the way out
    int stems;         // the vocals alone, or the vocals, the drums and the bass
    NSString *__unsafe_unretained output;
} Format;
static const Format kVoice = {kSGSingFFT, kSGSingHop, kSGSingSTFTFrames, true, 1, false, 1, @"vocals_spectrum"};
static const Format kInstruments = {kMostFFT, 1024, 88, false, 1.0f / 64, true, kSGSingMostStems, @"stems_spectrum"};

static const Format *formatOf(MLModel *model) {
    return model.modelDescription.outputDescriptionsByName[kInstruments.output] ? &kInstruments : &kVoice;
}

static int rowsOf(const Format *format) {
    return 2 * (format->fft / 2 + 1);   // a bin's two channels
}

static size_t floatsOf(const Format *format) {
    return (size_t)rowsOf(format) * format->frames * 2;
}

// `spectrum`, floatsOf(format) floats, as the model's input.
static MLMultiArray *inputOver(float *spectrum, const Format *format, NSError **error) {
    return [[MLMultiArray alloc] initWithDataPointer:spectrum shape:@[@1, @(rowsOf(format)), @(format->frames), @2]
                                            dataType:MLMultiArrayDataTypeFloat32
                                             strides:@[@(floatsOf(format)), @(format->frames * 2), @2, @1]
                                         deallocator:nil error:error];
}
// This many windows on each copy are logged with their time.
static const unsigned long long kLoggedWindows = 5;
// With two models, their times are logged this often, in seconds, over at most this many windows.
static const double kTimesEvery = 60;
enum { kMostTimes = 128 };

const char *SGSingThermalName(void) {
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal: return "nominal";
        case NSProcessInfoThermalStateFair: return "fair";
        case NSProcessInfoThermalStateSerious: return "serious";
        case NSProcessInfoThermalStateCritical: return "critical";
    }
    return "?";
}

NSString *SGSingMemoryText(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return @"footprint unknown";
    return [NSString stringWithFormat:@"footprint %.2f GB, resident %.2f GB", info.phys_footprint / 1e9, info.resident_size / 1e9];
}

// Where bin `bin` of channel `channel` at STFT frame `frame` starts in the model's layout (its real part;
// the imaginary part follows it).
static inline size_t at(const Format *format, int bin, int channel, int frame) {
    return ((size_t)(2 * bin + channel) * format->frames + frame) * 2;
}

@implementation SGSingSeparator {
    MLModel *_model;
    os_unfair_lock _lock;        // the faster copy and its name
    MLModel *_fast;
    NSString *_fastName;
    SGSingSeparatorStats _stats; // the worker's; read whole under the lock
    MLMultiArray *_input;
    const Format *_format;
    int _half;                      // half the FFT, also the padding on each side
    float _level;                   // the last window's standard deviation, 1 for a model that takes the sound as it is
    vDSP_DFT_Setup _forward, _inverse;
    float _window[kMostFFT], _frame[kMostFFT];
    float _envelope[kSGSingWindowFrames];   // 1 / the squared window's overlap-add, per output frame
    float _padded[kMostPadded], _sum[kMostPadded];
    float _real[kMostFFT / 2], _imag[kMostFFT / 2];
    float _reals[kTogether][kMostFFT / 2], _imags[kTogether][kMostFFT / 2];   // a pass's bins
    float *_spectrum, *_answer;     // the window's spectrum, and the stems' one after the other
    // Two models: the voice's and the one that takes what it leaves, and what that is. Whose copies the log names.
    SGSingSeparator *_voice, *_next;
    float *_left[2];
    NSString *_owner;
    // The worker's: each window's time in Core ML since the last line of them, and with two models in all.
    double _times[kMostTimes], _both[kMostTimes];
    int _timed, _timedFast;
    CFAbsoluteTime _timesSince;
}

- (instancetype)initWithModel:(MLModel *)model {
    if (!(self = [super init])) return nil;
    _model = model;
    _lock = OS_UNFAIR_LOCK_INIT;
    _format = formatOf(model);
    int fft = _format->fft;
    _half = fft / 2;
    _level = 1;
    _forward = vDSP_DFT_zrop_CreateSetup(NULL, fft, vDSP_DFT_FORWARD);
    _inverse = vDSP_DFT_zrop_CreateSetup(_forward, fft, vDSP_DFT_INVERSE);
    _spectrum = calloc(floatsOf(_format), sizeof(float));
    _answer = calloc(floatsOf(_format) * _format->stems, sizeof(float));
    if (!_forward || !_inverse || !_spectrum || !_answer) return nil;
    // torch.hann_window's default, periodic: the denominator is N, not N - 1.
    for (int n = 0; n < fft; n++) _window[n] = _format->hann ? 0.5f * (1 - cosf(2 * (float)M_PI * n / fft)) : 1;
    vDSP_vsq(_window, 1, _frame, 1, fft);
    for (int t = 0; t < _format->frames; t++) vDSP_vadd(_sum + t * _format->hop, 1, _frame, 1, _sum + t * _format->hop, 1, fft);
    for (int i = 0; i < kSGSingWindowFrames; i++) _envelope[i] = 1 / _sum[i + _half];
    if (model && !(_input = inputOver(_spectrum, _format, nil))) return nil;
    return self;
}

- (instancetype)initWithModels:(NSArray<MLModel *> *)models {
    if (models.count == 1) return [self initWithModel:models[0]];
    return [self initWithVoice:[[SGSingSeparator alloc] initWithModel:models[0]] instruments:[[SGSingSeparator alloc] initWithModel:models[1]]];
}

- (instancetype)initWithVoice:(SGSingSeparator *)voice instruments:(SGSingSeparator *)instruments {
    if (!(self = [super init])) return nil;
    _lock = OS_UNFAIR_LOCK_INIT;
    _voice = voice;
    _next = instruments;
    for (int c = 0; c < 2; c++) _left[c] = malloc(kSGSingWindowFrames * sizeof(float));
    if (!_voice || !_next || !_left[0] || !_left[1]) return nil;
    _voice->_owner = @"voice model's ";
    _next->_owner = @"Instruments model's ";
    return self;
}

- (int)stems {
    return _next ? _next.stems : _format->stems;
}

- (void)dealloc {
    if (_inverse) vDSP_DFT_DestroySetup(_inverse);
    if (_forward) vDSP_DFT_DestroySetup(_forward);
    free(_spectrum);
    free(_answer);
    for (int c = 0; c < 2; c++) free(_left[c]);
}

#pragma mark - the STFT

- (void)analyzeChannel:(const float *)samples channel:(int)channel into:(float *)spectrum {
    // Reflect padding, the edge sample itself not repeated (torch's "reflect").
    int covered = (_format->frames - 1) * _format->hop;
    float *start = _padded + _half, *last = start + covered - 1;
    memcpy(start, samples, kSGSingWindowFrames * sizeof(float));
    memset(start + kSGSingWindowFrames, 0, (covered - kSGSingWindowFrames) * sizeof(float));
    for (int i = 1; i <= _half; i++) {
        start[-i] = start[i];
        last[i] = last[-i];
    }
    DSPSplitComplex split = {_real, _imag};
    float scale = 0.5f * _format->scale / _level;
    for (int first = 0; first < _format->frames; first += kTogether) {
        int count = MIN(kTogether, _format->frames - first);
        for (int j = 0; j < count; j++) {
            vDSP_vmul(_padded + (first + j) * _format->hop, 1, _window, 1, _frame, 1, _format->fft);
            vDSP_ctoz((const DSPComplex *)_frame, 2, &split, 1, _half);
            vDSP_DFT_Execute(_forward, _real, _imag, _reals[j], _imags[j]);
        }
        // vDSP's real transform comes out twice the DFT, with the Nyquist bin's real part where the DC
        // bin's imaginary part would be.
        float *dc = spectrum + at(_format, 0, channel, first), *nyquist = spectrum + at(_format, _half, channel, first);
        for (int j = 0; j < count; j++) {
            dc[2 * j] = _reals[j][0] * scale;
            nyquist[2 * j] = _imags[j][0] * scale;
            dc[2 * j + 1] = nyquist[2 * j + 1] = 0;
        }
        for (int k = 1; k < _half; k++) {
            float *bin = spectrum + at(_format, k, channel, first);
            for (int j = 0; j < count; j++) {
                bin[2 * j] = _reals[j][k] * scale;
                bin[2 * j + 1] = _imags[j][k] * scale;
            }
        }
    }
}

- (void)analyzeLeft:(const float *)left right:(const float *)right into:(float *)spectrum {
    if (_format->levelled) {
        float half = 0.5f, mean, loud[2];
        vDSP_vasm(left, 1, right, 1, &half, _sum, 1, kSGSingWindowFrames);
        vDSP_normalize(_sum, 1, NULL, 1, &mean, &_level, kSGSingWindowFrames);
        // Channels that cancel out leave no middle to go by: a twentieth of the louder one's, or the model's half precision overflows.
        vDSP_rmsqv(left, 1, &loud[0], kSGSingWindowFrames);
        vDSP_rmsqv(right, 1, &loud[1], kSGSingWindowFrames);
        _level = fmaxf(_level, 0.05f * fmaxf(loud[0], loud[1])) + 1e-8f;   // 1e-8: silence
    }
    [self analyzeChannel:left channel:0 into:spectrum];
    [self analyzeChannel:right channel:1 into:spectrum];
}

- (void)synthesizeChannel:(int)channel from:(const float *)spectrum into:(float *)samples {
    memset(_sum, 0, sizeof _sum);
    DSPSplitComplex split = {_real, _imag};
    // The inverse of a true DFT comes out N times the signal, so 1/N with the window applied again.
    int fft = _format->fft;
    float scale = _level / (_format->scale * fft);
    for (int first = 0; first < _format->frames; first += kTogether) {
        int count = MIN(kTogether, _format->frames - first);
        const float *dc = spectrum + at(_format, 0, channel, first), *nyquist = spectrum + at(_format, _half, channel, first);
        for (int j = 0; j < count; j++) _reals[j][0] = dc[2 * j], _imags[j][0] = nyquist[2 * j];
        for (int k = 1; k < _half; k++) {
            const float *bin = spectrum + at(_format, k, channel, first);
            for (int j = 0; j < count; j++) _reals[j][k] = bin[2 * j], _imags[j][k] = bin[2 * j + 1];
        }
        for (int j = 0; j < count; j++) {
            float *into = _sum + (first + j) * _format->hop;
            vDSP_DFT_Execute(_inverse, _reals[j], _imags[j], _real, _imag);
            vDSP_ztoc(&split, 1, (DSPComplex *)_frame, 2, _half);
            vDSP_vmul(_frame, 1, _window, 1, _frame, 1, fft);
            vDSP_vsma(_frame, 1, &scale, into, 1, into, 1, fft);
        }
    }
    vDSP_vmul(_sum + _half, 1, _envelope, 1, samples, 1, kSGSingWindowFrames);
}

- (void)synthesize:(const float *)spectrum left:(float *)left right:(float *)right {
    [self synthesizeChannel:0 from:spectrum into:left];
    [self synthesizeChannel:1 from:spectrum into:right];
}

#pragma mark - the model

// The model's output into `into`, by its strides, whatever they are and whether it is float32 or 16.
static BOOL readOutput(MLMultiArray *array, const Format *format, float *into) {
    NSArray<NSNumber *> *shape = array.shape, *strides = array.strides;
    int rows = rowsOf(format) * format->stems, frames = format->frames;
    size_t floats = floatsOf(format) * format->stems;
    if (shape.count != 4 || shape[1].intValue != rows || shape[2].intValue != frames || shape[3].intValue != 2) return NO;
    MLMultiArrayDataType type = array.dataType;
    if (type != MLMultiArrayDataTypeFloat32 && type != MLMultiArrayDataTypeFloat16) return NO;
    NSInteger s1 = strides[1].integerValue, s2 = strides[2].integerValue, s3 = strides[3].integerValue;
    __block BOOL ok = YES;
    [array getBytesWithHandler:^(const void *bytes, NSInteger size) {
        NSInteger elementSize = type == MLMultiArrayDataTypeFloat32 ? 4 : 2;
        NSInteger last = ((rows - 1) * s1 + (frames - 1) * s2 + s3) * elementSize;
        if (last >= size) {
            ok = NO;
            return;
        }
        BOOL contiguous = s3 == 1 && s2 == 2 && s1 == frames * 2;
        if (contiguous && type == MLMultiArrayDataTypeFloat32) {
            memcpy(into, bytes, floats * sizeof(float));
            return;
        }
        if (contiguous && type == MLMultiArrayDataTypeFloat16) {
            vImage_Buffer src = {(void *)bytes, 1, floats, floats * sizeof(uint16_t)};
            vImage_Buffer dst = {into, 1, floats, floats * sizeof(float)};
            if (vImageConvert_Planar16FtoPlanarF(&src, &dst, kvImageNoFlags) == kvImageNoError) return;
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

- (void)setFastModels:(NSArray<MLModel *> *)models named:(NSString *)name {
    if (_next) {
        [_voice setFastModels:models ? @[models[0]] : nil named:name];
        [_next setFastModels:models ? @[models[1]] : nil named:name];
        return;
    }
    os_unfair_lock_lock(&_lock);
    _fast = models[0];
    _fastName = name;
    _stats.fastFailed = false;
    _stats.windows[1] = 0;
    _stats.averageMS[1] = 0;
    os_unfair_lock_unlock(&_lock);
}

- (SGSingSeparatorStats)stats {
    os_unfair_lock_lock(&_lock);
    SGSingSeparatorStats stats = _stats;
    os_unfair_lock_unlock(&_lock);
    if (_next) {
        stats = [_voice stats];
        SGSingSeparatorStats next = [_next stats];
        for (int copy = 0; copy < 2; copy++) stats.averageMS[copy] += next.averageMS[copy];
        stats.fallbacks += next.fallbacks;
        stats.fast &= next.fast;
        stats.fastFailed |= next.fastFailed;
    }
    return stats;
}

// The stems' spectra of `features` from `model` into `into`, NO and `error` when it failed.
static BOOL predict(MLModel *model, const Format *format, MLDictionaryFeatureProvider *features, float *into, NSError **error) {
    id<MLFeatureProvider> result = [model predictionFromFeatures:features error:error];
    MLMultiArray *output = [result featureValueForName:format->output].multiArrayValue;
    if (output && readOutput(output, format, into)) return YES;
    if (error && !*error) *error = [NSError errorWithDomain:@"SGSing" code:1 userInfo:@{NSLocalizedDescriptionKey: @"The model answered in a shape Karaoke does not read"}];
    return NO;
}

+ (double)warmUp:(MLModel *)model error:(NSError **)error {
    const Format *format = formatOf(model);
    size_t floats = floatsOf(format), answered = floats * format->stems;
    float *silence = calloc(floats, sizeof(float)), *out = malloc(answered * sizeof(float));
    double took = -1;
    MLMultiArray *input = silence && out ? inputOver(silence, format, error) : nil;
    MLDictionaryFeatureProvider *features = input ? [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{kInput: input} error:error] : nil;
    if (features) {
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        NSError *failed = nil;   // held past the pool, which frees what `error` alone points to
        @autoreleasepool {
            if (predict(model, format, features, out, &failed)) took = CFAbsoluteTimeGetCurrent() - began;
        }
        if (failed && error) *error = failed;
        // Silence must come back as silence, not as the non-finite numbers a half-precision floor makes of it.
        for (size_t i = 0; took >= 0 && i < answered; i++) {
            if (!isfinite(out[i])) {
                took = -1;
                if (error) *error = [NSError errorWithDomain:@"SGSing" code:2 userInfo:@{NSLocalizedDescriptionKey: @"The model turned silence into numbers that are not finite"}];
            }
        }
    }
    input = nil;   // before the memory it points into
    free(silence);
    free(out);
    return took;
}

// The window's time into the copy's running average, the first windows logged.
- (void)count:(int)copy took:(double)took named:(NSString *)name {
    os_unfair_lock_lock(&_lock);
    unsigned long long n = ++_stats.windows[copy];
    double ms = took * 1000;
    _stats.averageMS[copy] = n == 1 ? ms : _stats.averageMS[copy] * 0.8 + ms * 0.2;
    _stats.fast = copy == 1;
    os_unfair_lock_unlock(&_lock);
    if (_timed < kMostTimes) _times[_timed++] = ms, _timedFast += copy;
    if (_owner) name = [_owner stringByAppendingString:name];
    if (n <= kLoggedWindows) SGLog(@"sing: window %llu on the %@ copy took %.0f ms (1750 ms keeps up), thermal state %s", n, name, ms, SGSingThermalName());
    if (n == kLoggedWindows) SGLog(@"sing: memory after %llu windows on the %@ copy: %@", n, name, SGSingMemoryText());
}

// "median 240 ms, slowest 310 ms" of `count` times, which it sorts.
static NSString *timesText(double *times, int count) {
    if (!count) return @"none";
    vDSP_vsortD(times, count, 1);
    return [NSString stringWithFormat:@"median %.0f ms, slowest %.0f ms", (times[(count - 1) / 2] + times[count / 2]) / 2, times[count - 1]];
}

// With two models, the last minute's times of each and of both, for a phone's log.
- (void)logTimesSince:(CFAbsoluteTime)began {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    int count = _next->_timed;
    if (count) _both[count - 1] = (now - began) * 1000;
    if (now - _timesSince >= 2 * kTimesEvery) {
        // The first two together, or the first since the voice model ran alone, whose times are not of these windows.
        _voice->_timed = _voice->_timedFast = _next->_timed = _next->_timedFast = 0;
        _timesSince = now;
    }
    if (now - _timesSince < kTimesEvery) return;
    SGLog(@"sing: Combined over %.0f s, %d windows (1750 ms keeps up): the voice model %@ (%d of them on the Neural Engine), Instruments %@ (%d), both with the work around them %@; "
          @"%@, thermal state %s", now - _timesSince, count, timesText(_voice->_times, _voice->_timed), _voice->_timedFast, timesText(_next->_times, count), _next->_timedFast,
          timesText(_both, count), SGSingMemoryText(), SGSingThermalName());
    _voice->_timed = _voice->_timedFast = _next->_timed = _next->_timedFast = 0;
    _timesSince = now;
}

- (BOOL)separateLeft:(const float *)left right:(const float *)right vocalsLeft:(float *)vocalsLeft
         vocalsRight:(float *)vocalsRight error:(NSError **)error {
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    if (!_next) {
        if (![self runLeft:left right:right error:error]) return NO;
        [self synthesize:_answer left:vocalsLeft right:vocalsRight];
        return YES;
    }
    if (![_voice separateLeft:left right:right vocalsLeft:vocalsLeft vocalsRight:vocalsRight error:error]) return NO;
    const float *const song[2] = {left, right};
    float *const vocals[2] = {vocalsLeft, vocalsRight};
    for (int c = 0; c < 2; c++) {
        // One value that is not finite would spoil the next model's whole window.
        for (int i = 0; i < kSGSingWindowFrames; i++) if (!isfinite(vocals[c][i])) vocals[c][i] = 0;
        vDSP_vsub(vocals[c], 1, song[c], 1, _left[c], 1, kSGSingWindowFrames);
    }
    if (![_next runLeft:_left[0] right:_left[1] error:error]) return NO;
    [self logTimesSince:began];
    return YES;
}

// The model's answer for a window, on the faster copy or else the CPU's.
- (BOOL)runLeft:(const float *)left right:(const float *)right error:(NSError **)error {
    if (!_model) return NO;
    [self analyzeLeft:left right:right into:_spectrum];
    MLDictionaryFeatureProvider *features = [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{kInput: _input} error:error];
    if (!features) return NO;
    os_unfair_lock_lock(&_lock);
    MLModel *fast = _stats.fastFailed ? nil : _fast;
    NSString *fastName = _fastName;
    os_unfair_lock_unlock(&_lock);
    if (fast) {
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        NSError *fastError;
        if (predict(fast, _format, features, _answer, &fastError)) {
            [self count:1 took:CFAbsoluteTimeGetCurrent() - began named:fastName];
            return YES;
        }
        os_unfair_lock_lock(&_lock);
        if (_fast == fast) _stats.fastFailed = true;
        _stats.fallbacks++;
        os_unfair_lock_unlock(&_lock);
        SGLog(@"sing: the %@ copy failed a window (%@), so it is done on the CPU's, and the %@ copy is not used again",
              fastName, SGErrorCode(fastError), fastName);
    }
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    if (!predict(_model, _format, features, _answer, error)) return NO;
    [self count:0 took:CFAbsoluteTimeGetCurrent() - began named:@"CPU"];
    return YES;
}

- (void)readStem:(int)stem left:(float *)left right:(float *)right {
    if (_next) {
        [_next readStem:stem left:left right:right];
        return;
    }
    [self synthesize:_answer + floatsOf(_format) * stem left:left right:right];
}

@end
