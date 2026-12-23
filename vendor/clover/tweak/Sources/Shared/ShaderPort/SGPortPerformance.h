#import <Metal/Metal.h>

static NSString *const SGPerformanceKey = @"CloverPerformanceMode";
static NSString *const SGPerformanceChanged = @"CloverPerformanceChanged";

typedef NS_ENUM(NSInteger, SGPerformanceMode) {
    SGAutomatic, SGBatterySaver, SGBalanced, SGQuality
};

static inline SGPerformanceMode SGSelectedMode(void) {
    NSInteger mode = [NSUserDefaults.standardUserDefaults integerForKey:SGPerformanceKey];
    return mode >= SGAutomatic && mode <= SGQuality ? (SGPerformanceMode)mode : SGAutomatic;
}

static inline SGPerformanceMode SGDeviceMode(id<MTLDevice> device) {
    if (@available(iOS 17.0, *)) {
        if ([device supportsFamily:MTLGPUFamilyApple9]) return SGQuality;
    }
    return [device supportsFamily:MTLGPUFamilyApple6] ? SGBalanced : SGBatterySaver;
}

typedef struct {
    NSInteger fps, motionHz;
    CGFloat scale;
} SGPerformanceLimits;

static inline SGPerformanceLimits SGLimits(SGPerformanceMode mode, NSProcessInfoThermalState heat) {
    if (heat >= NSProcessInfoThermalStateSerious) return (SGPerformanceLimits){15, 15, .4};
    if (mode == SGBatterySaver) return (SGPerformanceLimits){20, 15, .4};
    if (mode == SGQuality && heat == NSProcessInfoThermalStateNominal)
        return (SGPerformanceLimits){60, 60, 1};
    return (SGPerformanceLimits){30, 30, .55};
}
