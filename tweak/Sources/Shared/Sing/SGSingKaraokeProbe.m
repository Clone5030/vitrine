// Step 1 of lead/backing: a timing probe only. It touches nothing else in Sing.
//
// Twenty seconds after Spotify launches (and only if the file is there), it loads a hand-placed karaoke model, feeds
// it noise in the shape the model says it takes, and logs how long each prediction takes on the CPU alone and on the
// CPU + Neural Engine. Sing's own windows come every 1.5 s, and the voice model needs part of that, so what matters is
// how far under about 1000 ms the karaoke model's time is.
//
// Put the model at (Spotify's container) Library/Application Support/Vitrine/Sing/dev/karaoke.mlpackage
// (the unzipped .mlpackage folder, renamed), or karaoke.mlmodelc if you compiled it already. Nothing is downloaded.
#import <CoreML/CoreML.h>
#import <mach/mach.h>
#import "Core/SGLog.h"

static NSString *memoryText(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return @"memory unknown";
    return [NSString stringWithFormat:@"footprint %.0f MB", info.phys_footprint / 1e6];
}

static const char *thermalName(void) {
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal: return "nominal";
        case NSProcessInfoThermalStateFair: return "fair";
        case NSProcessInfoThermalStateSerious: return "serious";
        default: return "critical";
    }
}

static void probeUnits(NSURL *compiled, MLComputeUnits units, NSString *label) {
    MLModelConfiguration *configuration = [MLModelConfiguration new];
    configuration.computeUnits = units;
    NSError *error = nil;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    MLModel *model = [MLModel modelWithContentsOfURL:compiled configuration:configuration error:&error];
    if (!model) {
        SGLog(@"karaoke probe: %@ load failed: %@", label, error.localizedDescription);
        return;
    }
    SGLog(@"karaoke probe: %@ loaded in %.1f s, %@", label, CFAbsoluteTimeGetCurrent() - began, memoryText());

    MLModelDescription *description = model.modelDescription;
    NSMutableDictionary *inputs = [NSMutableDictionary new];
    for (NSString *name in description.inputDescriptionsByName) {
        MLFeatureDescription *feature = description.inputDescriptionsByName[name];
        MLMultiArrayConstraint *constraint = feature.multiArrayConstraint;
        if (!constraint) {
            SGLog(@"karaoke probe: input %@ is not a multi-array, giving up", name);
            return;
        }
        SGLog(@"karaoke probe: input %@ shape %@ type %ld", name, constraint.shape, (long)constraint.dataType);
        MLMultiArray *array = [[MLMultiArray alloc] initWithShape:constraint.shape dataType:constraint.dataType error:&error];
        if (!array) {
            SGLog(@"karaoke probe: cannot make input %@: %@", name, error.localizedDescription);
            return;
        }
        // Small noise, so the model does real work and not a silence shortcut.
        for (NSInteger i = 0; i < array.count; i++) {
            array[i] = @((arc4random_uniform(2001) / 1000.0f - 1.0f) * 0.1f);
        }
        inputs[name] = array;
    }
    for (NSString *name in description.outputDescriptionsByName) {
        SGLog(@"karaoke probe: output %@ shape %@", name, description.outputDescriptionsByName[name].multiArrayConstraint.shape);
    }
    MLDictionaryFeatureProvider *features = [[MLDictionaryFeatureProvider alloc] initWithDictionary:inputs error:&error];
    if (!features) {
        SGLog(@"karaoke probe: cannot make features: %@", error.localizedDescription);
        return;
    }
    for (int run = 1; run <= 8; run++) {
        @autoreleasepool {
            CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
            id<MLFeatureProvider> out = [model predictionFromFeatures:features error:&error];
            double ms = (CFAbsoluteTimeGetCurrent() - start) * 1000;
            if (!out) {
                SGLog(@"karaoke probe: %@ run %d failed: %@", label, run, error.localizedDescription);
                return;
            }
            SGLog(@"karaoke probe: %@ run %d took %.0f ms (run 1 includes warm-up), thermal %s, %@", label, run, ms, thermalName(), memoryText());
        }
    }
}

static void runProbe(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dev = [[[support URLByAppendingPathComponent:@"Vitrine" isDirectory:YES] URLByAppendingPathComponent:@"Sing" isDirectory:YES]
                  URLByAppendingPathComponent:@"dev" isDirectory:YES];
    NSURL *compiled = [dev URLByAppendingPathComponent:@"karaoke.mlmodelc" isDirectory:YES];
    NSURL *package = [dev URLByAppendingPathComponent:@"karaoke.mlpackage" isDirectory:YES];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:compiled.path]) {
        if (![fm fileExistsAtPath:package.path]) return;   // nothing placed: stay silent
        NSError *error = nil;
        CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
        NSURL *temp = [MLModel compileModelAtURL:package error:&error];
        if (!temp) {
            SGLog(@"karaoke probe: compile failed: %@", error.localizedDescription);
            return;
        }
        [fm removeItemAtURL:compiled error:nil];
        if (![fm moveItemAtURL:temp toURL:compiled error:&error]) {
            SGLog(@"karaoke probe: cannot keep the compiled model: %@", error.localizedDescription);
            return;
        }
        SGLog(@"karaoke probe: compiled in %.1f s", CFAbsoluteTimeGetCurrent() - began);
    }
    SGLog(@"karaoke probe: start, %@, thermal %s", memoryText(), thermalName());
    probeUnits(compiled, MLComputeUnitsCPUOnly, @"CPU");
    probeUnits(compiled, MLComputeUnitsCPUAndNeuralEngine, @"CPU+ANE");
    SGLog(@"karaoke probe: done");
}

__attribute__((constructor)) static void SGSingKaraokeProbeInstall(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @try { runProbe(); } @catch (NSException *e) { SGLog(@"karaoke probe: exception %@", e.reason); }
    });
}
