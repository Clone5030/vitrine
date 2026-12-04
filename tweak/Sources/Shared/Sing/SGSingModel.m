// What Sing asks about a voice model (Sing.h). This build has none: the voice model that Karaoke once downloaded
// (the full, light and HyperACE models, and the old separator.mlmodelc) is gone, and so are its download, its removal
// and its rows. Karaoke needs only the lead/backing model (SGSingKaraoke.m), so every answer here says there is
// nothing to wait for. What is left is the few answers Sing.x and the loader still ask.
#import "Core/SGCore.h"
#import "Sing.h"

NSString *const SGSingChangedNotification = @"SGSingChangedNotification";

SGSingModelState SGSingModelCurrentState(void) { return SGSingModelReady; }
NSURL *SGSingModelURL(void) { return nil; }
double SGSingModelProgress(void) { return 0; }
BOOL SGSingModelWaitingForNetwork(void) { return NO; }
BOOL SGSingModelOverCellular(void) { return NO; }
BOOL SGSingModelChecking(void) { return NO; }
NSString *SGSingModelError(void) { return nil; }
NSString *SGSingModelSizeText(void) { return @""; }
BOOL SGSingModelUpdateAvailable(void) { return NO; }

NSArray<NSString *> *SGSingComputeUnitNames(void) {
    return @[@"Automatic", @"CPU only"];
}

BOOL SGSingOSSupported(void) {
    if (@available(iOS 18.0, *)) return YES;
    return NO;
}
