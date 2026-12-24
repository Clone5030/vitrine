#import "SGSingModelPicker.h"
#import "Core/SGCore.h"
#import "Sing.h"
#import <Metal/Metal.h>

// "A17 Pro" or "M4", out of the GPU's name ("Apple A17 Pro GPU"), which new chips have with no list to keep here. Nil where
// it names none: the simulator.
static NSString *chip(void) {
    static NSString *chip;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *gpu = MTLCreateSystemDefaultDevice().name;
        NSRange found = gpu ? [gpu rangeOfString:@"[AM][0-9]+[A-Z]?( (Pro|Max|Ultra))?(?= GPU)" options:NSRegularExpressionSearch] : NSMakeRange(NSNotFound, 0);
        if (found.location != NSNotFound) chip = [gpu substringWithRange:found];
    });
    return chip;
}

// Chips before the A14 (the iPhone XS, XR, 11 and SE 2) are untested and may not keep up: Light is the one to try there.
static BOOL untestedChip(void) {
    return [chip() hasPrefix:@"A"] && [chip() substringFromIndex:1].integerValue < 14;
}

@implementation SGSingModelPicker

- (instancetype)initWithChange:(void (^)(void))changed {
    return [super initWithStore:SGSingModels() titles:@[@"Best quality", @"Light", @"Instruments", @"Combined"] name:@"Voice model" changed:changed];
}

// With the old model, its update reads as the model's download, worded as an update.
- (BOOL)update { return SGSingModelUpdateAvailable(); }
- (NSString *)missing { return SGSingOSSupported() ? nil : SGSingMissing(); }

- (NSString *)summaryOf:(NSInteger)model {
    if (chip() && (model == SGSingModelLight || model == SGSingModelFull)) {
        BOOL light = model == SGSingModelLight, old = untestedChip();
        if (light && !old) return SGL(@"A small model. The music dips under the voice");
        return [NSString stringWithFormat:light ? SGL(@"A small model, recommended for your %@ chip. The music dips under the voice")
                                         : old ? SGL(@"The full model. Your %@ chip may not keep up with it")
                                         : SGL(@"The full model, recommended for your %@ chip"), chip()];
    }
    return SGL(model == SGSingModelFull ? @"The full model"
               : model == SGSingModelCombined ? @"Best quality takes the voice out, then Instruments splits the rest. Uses the most battery"
               : model == SGSingModelStems ? _instrumentsLine ?: @"Also separates the drums and the bass, each with its own slider"
               : @"A small model. The music dips under the voice");
}

// The vocals on the same 50 songs: 11.62 dB for the full model, whose vocals Combined's are, 9.15 for Instruments
// (harness/sing/README.md); the light one scored under the full one on speech and was heard to be well under. A rank,
// not a measure, so three steps. No speed: none of them is timed on an iPhone but Light, which was no faster than the full one.
- (NSString *)meterTitle { return SGL(@"Voice removal"); }
- (NSInteger)stepsOf:(NSInteger)model { return model == SGSingModelFull || model == SGSingModelCombined ? 3 : model == SGSingModelStems ? 2 : 1; }
- (NSString *)wordOf:(NSInteger)model {
    return SGL([self stepsOf:model] == 3 ? @"Cleanest" : model == SGSingModelStems ? @"Clean" : @"Least clean");
}

// Combined with one of its two models on the iPhone: the one it waits for.
- (NSString *)partly {
    NSArray<NSNumber *> *missing = self.store.missing;
    if (self.store.chosen != SGSingModelCombined || missing.count != 1) return nil;
    BOOL full = missing.firstObject.integerValue == SGSingModelFull;
    return [NSString stringWithFormat:SGL(@"Still needs %@ · %@"), SGL(full ? @"Best quality" : @"Instruments"), self.store.downloadText];
}

- (NSString *)downloadTitle {
    BOOL update = self.update;
    return SGL(self.store.pausedBytes ? (update ? @"Carry on with the update?" : @"Carry on with the download?")
                                      : (update ? @"Download the update?" : @"Download the voice model?"));
}

- (NSString *)downloadMessageAfter:(NSString *)failure {
    NSString *message = [NSString stringWithFormat:SGL(@"%@%@%@ from Hugging Face. It waits for Wi-Fi unless you let it use cellular. It stays on this iPhone, and no audio leaves it."),
                         failure, self.update ? SGL(@"The new voice model runs on the Neural Engine, faster and cooler, and Karaoke keeps the one it has until it is in. ") : @"",
                         self.store.downloadText];
    if (!untestedChip()) return message;
    return [message stringByAppendingFormat:[self stepsOf:self.store.chosen] < 3
        ? SGL(@"\n\nKaraoke is tested on the iPhone 15 Pro. Your %@ chip may not keep up, even with a small model.")
        : SGL(@"\n\nKaraoke is tested on the iPhone 15 Pro. Your %@ chip may not keep up; the light model has a better chance."), chip()];
}

- (NSString *)switchMessage { return SGL(@"The voice model coming in stops, and what has come in is kept for when you choose it again."); }
- (NSString *)removeName { return SGL(@"Remove voice model"); }
- (NSString *)removeTitle { return SGL(@"Remove the voice model?"); }
- (NSString *)removeMessage {
    if (self.store.chosen == SGSingModelCombined) {
        return [NSString stringWithFormat:SGL(@"It removes both Best quality and Instruments and frees %@. Karaoke needs them again for Combined."), SGSingModelInUseSizeText()];
    }
    return [NSString stringWithFormat:SGL(@"It frees %@. Karaoke needs it again to turn the vocals down."), SGSingModelInUseSizeText()];
}
- (NSString *)othersName { return SGL(@"Remove the other models"); }
- (NSString *)othersTitle { return SGL(@"Remove the other models?"); }
- (NSString *)othersMessage {
    return [NSString stringWithFormat:SGL(@"Karaoke uses only the chosen model. Removing the others frees %@, and choosing one again downloads it again."),
            SGModelBytes(self.store.otherBytes)];
}

- (void)willRemove {
    SGSetSingOn(NO);
    SGSetStageOn(NO);
}

@end
