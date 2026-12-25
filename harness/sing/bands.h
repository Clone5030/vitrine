// Stand-ins for the voice models, for main.m and songs.m.
#import <CoreML/CoreML.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import "Shared/Sing/SGSingSeparator.h"

// A model that hands back the parts of its input's spectrum in the bands it is given, one per stem, on either model's
// layout: a voice model with one band, Instruments with three.
@interface SGBandModel : MLModel
@property (nonatomic, copy) NSArray<NSArray<NSNumber *> *> *bands;   // from and to, in Hz
@property (nonatomic) double seconds;
@property (nonatomic) double first;   // what the first takes besides
@property (nonatomic) bool fails, poison;
@end

@interface SGBandDescription : MLModelDescription
@property (nonatomic, copy) NSString *output;
@end

@implementation SGBandDescription
- (NSDictionary<NSString *, MLFeatureDescription *> *)outputDescriptionsByName { return (id)@{_output: @YES}; }
@end

@implementation SGBandModel
- (NSString *)output { return _bands.count > 1 ? @"stems_spectrum" : @"vocals_spectrum"; }
- (MLModelDescription *)modelDescription {
    SGBandDescription *description = [SGBandDescription new];
    description.output = self.output;
    return description;
}
- (id<MLFeatureProvider>)predictionFromFeatures:(id<MLFeatureProvider>)features error:(NSError **)error {
    usleep((useconds_t)((_seconds + _first) * 1e6));
    _first = 0;
    if (_fails) return nil;
    MLMultiArray *input = [features featureValueForName:@"spectrum"].multiArrayValue;
    int rows = input.shape[1].intValue, frames = input.shape[2].intValue, stems = (int)_bands.count;
    double perBin = (double)kSGSingRate / (rows - 2);
    MLMultiArray *answer = [[MLMultiArray alloc] initWithShape:@[@1, @(rows * stems), @(frames), @2] dataType:MLMultiArrayDataTypeFloat32 error:error];
    [input getBytesWithHandler:^(const void *from, NSInteger size) {
        [answer getMutableBytesWithHandler:^(void *to, NSInteger room, NSArray<NSNumber *> *strides) {
            size_t row = (size_t)frames * 2;
            memset(to, 0, (size_t)room);
            for (int s = 0; s < stems; s++) {
                for (int r = 0; r < rows; r++) {
                    double hz = r / 2 * perBin;
                    if (hz >= self.bands[s][0].doubleValue && hz < self.bands[s][1].doubleValue) memcpy((float *)to + (s * rows + r) * row, (const float *)from + r * row, row * sizeof(float));
                }
            }
            if (self.poison) *(float *)to = NAN;
        }];
    }];
    return [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{self.output: answer} error:error];
}
@end

static SGBandModel *bandModel(NSArray<NSArray<NSNumber *> *> *bands, double seconds) {
    SGBandModel *model = [SGBandModel alloc];
    model.bands = bands;
    model.seconds = seconds;
    return model;
}

// The song of the check: the four parts' tones, and 880 Hz, voice that the first model misses and Instruments hears.
static const double kMissedHz = 880;
static SGBandModel *voiceBands(double seconds) { return bandModel(@[@[@300, @600]], seconds); }
static SGBandModel *stemBands(double seconds) { return bandModel(@[@[@300, @1200], @[@1200, @3000], @[@0, @300]], seconds); }

// Core ML hands these out for any file of theirs, Instruments' by its name, each load taking `seconds`. Until restoreModels.
static IMP sg_modelLoader;
static atomic_int sg_voiceLoads, sg_stemsLoads;
static bool sg_stemsFail;
static void standInModels(double seconds) {
    Method method = class_getClassMethod(MLModel.class, @selector(modelWithContentsOfURL:configuration:error:));
    sg_modelLoader = method_setImplementation(method, imp_implementationWithBlock(^id(id self, NSURL *url, MLModelConfiguration *configuration, NSError **error) {
        bool stems = [url.lastPathComponent containsString:@"stems"];
        atomic_fetch_add(stems ? &sg_stemsLoads : &sg_voiceLoads, 1);
        usleep((useconds_t)(seconds * 1e6));
        if (stems && sg_stemsFail) {
            *error = [NSError errorWithDomain:@"harness" code:1 userInfo:@{NSLocalizedDescriptionKey: @"refused"}];
            return nil;
        }
        return stems ? stemBands(0.02) : voiceBands(0.02);
    }));
}
