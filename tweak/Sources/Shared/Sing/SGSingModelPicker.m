#import "SGSingModelPicker.h"
#import "Core/SGCore.h"
#import "Sing.h"
#import <sys/utsname.h>

// Chips before the A14 (the iPhone XS, XR, 11 and SE 2: iPhone11,x and iPhone12,x) are untested and may not keep up.
static BOOL untestedChip(void) {
    struct utsname name;
    int major = 0;
    return uname(&name) == 0 && sscanf(name.machine, "iPhone%d,", &major) == 1 && major < 13;
}

@implementation SGSingModelPicker

- (instancetype)initWithChange:(void (^)(void))changed {
    return [super initWithStore:SGSingModels() titles:@[@"Best quality", @"Light", @"Instruments", @"Combined"] name:@"Voice model" changed:changed];
}

// With the old model, its update reads as the model's download, worded as an update.
- (BOOL)update { return SGSingModelUpdateAvailable(); }
- (NSString *)missing { return SGSingOSSupported() ? nil : SGSingMissing(); }

- (NSString *)summaryOf:(NSInteger)model {
    if (model == SGSingModelCombined) {
        return [NSString stringWithFormat:@"%@ · %@", SGL(@"Test: Kim's model"), SGL(@"Instruments")];
    }
    return SGL(model == SGSingModelFull ? @"The full model, for recent iPhones"
               : model == SGSingModelStems ? _instrumentsLine ?: @"Also separates the drums and the bass, each with its own slider"
               : model == SGSingModelLight ? @"A small model for older iPhones. The music dips under the voice"
               : model == SGSingModelAnvuew3s ? @"Test: 3 s window"
               : model == SGSingModelAnvuew3p75s ? @"Test: 3.75 s window"
               : model == SGSingModelAnvuew4s ? @"Test: 4 s window"
               : model == SGSingModelKim ? @"Test: Kim's model"
               : @"The full model, for recent iPhones");
}

// The vocals on the same 50 songs: 11.62 dB for the full model, 9.15 for Instruments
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
    BOOL instruments = missing.firstObject.integerValue == SGSingModelStems;
    return [NSString stringWithFormat:SGL(@"Still needs %@ · %@"),
            SGL(instruments ? @"Instruments" : @"Test: Kim's model"), self.store.downloadText];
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
    return [message stringByAppendingString:SGL([self stepsOf:self.store.chosen] < 3
        ? @"\n\nKaraoke is tested on the iPhone 15 Pro. On iPhones older than the iPhone 12 it may not keep up, even with a small model."
        : @"\n\nKaraoke is tested on the iPhone 15 Pro. On iPhones older than the iPhone 12 it may not keep up; the light model has a better chance.")];
}

- (NSString *)switchMessage { return SGL(@"The voice model coming in stops, and what has come in is kept for when you choose it again."); }
- (NSString *)removeName { return SGL(@"Remove voice model"); }
- (NSString *)removeTitle { return SGL(@"Remove the voice model?"); }
- (NSString *)removeMessage {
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
