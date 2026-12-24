#import "SGPortRenderer.h"
#import "Settings/SGPageStyle.h"
#import "Core/SGCore.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#ifdef SG_SHADER_COMPANION
#import "Pack.h"
#endif

@interface SGCloverImporter : NSObject <UIDocumentPickerDelegate>
@property (nonatomic) BOOL busy;
@end

static const unsigned long long kFileLimit = 8 << 20;

// Only commit after the same parser and GPU pipeline used by the player accept it.
static SGPortShader *installFile(NSURL *url, NSString **problem) {
    NSString *ext = url.pathExtension.lowercaseString;
    NSNumber *size = nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:nil] || !size.unsignedLongLongValue ||
        size.unsignedLongLongValue > kFileLimit) {
        *problem = @"Choose a readable, non-empty file up to 8 MB."; return nil;
    }
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&error];
    if (!data) { *problem = error.localizedDescription; return nil; }
    NSString *stem = url.lastPathComponent.stringByDeletingPathExtension;
#ifdef SG_SHADER_COMPANION
    if ([ext isEqual:@"zip"]) {
        data = CloverDraftPackage(data, problem);
        if (!data) return nil;
        stem = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"shader"][@"id"];
        ext = @"json";
    }
#endif
    if (!([ext isEqual:@"json"] || [ext isEqual:@"metal"]) || !stem.length || [stem hasPrefix:@"."]) {
        *problem = @"Unsupported file. For WGSL, select the entire draft ZIP rather than one file from inside it."; return nil;
    }
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *stage = [manager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSString *name = [stem stringByAppendingPathExtension:ext];
    NSURL *file = [stage URLByAppendingPathComponent:name];
    if (![manager createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:&error]) {
        *problem = error.localizedDescription; return nil;
    }
    @try {
        if (![data writeToURL:file options:NSDataWritingAtomic error:&error]) { *problem = error.localizedDescription; return nil; }
        SGPortShader *shader = SGShaderPortRead(file, SGShaderPortSpotPlayer);
        if (!shader || shader.problem) {
            *problem = shader.problem ?: @"A manifest alone cannot run. Select a WGSL draft ZIP or a Workshop JSON containing generated Metal.";
            return nil;
        }
        if (shader.spot == SGShaderPortSpotTabBar) { *problem = @"Clover does not draw tab bar shaders."; return nil; }
        if (!shader.lockStyle) {
            SGPortRenderer *renderer = [[SGPortRenderer alloc] initWithShader:shader];
            if (!renderer || renderer.problem) { *problem = renderer.problem ?: @"Metal is unavailable."; return nil; }
        }
        // Keep imported sources separate so a JSON package can never become a
        // sidecar for a same-named .metal file or overwrite a manual import.
        NSURL *dir = [[NSURL fileURLWithPath:SGShaderPortImportDir() isDirectory:YES]
            URLByAppendingPathComponent:[ext isEqual:@"json"] ? @"CloverPackages" : @"CloverMetal" isDirectory:YES];
        name = SGShaderPortFileName(shader, name);
        if (![manager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:&error] ||
            ![data writeToURL:[dir URLByAppendingPathComponent:name] options:NSDataWritingAtomic error:&error]) {
            *problem = error.localizedDescription; return nil;
        }
        return shader;
    } @finally {
        [manager removeItemAtURL:stage error:nil];
    }
}

#ifdef SG_SHADER_COMPANION
// What a pack brought, for the alert. nil: the file is no pack and is read as one shader.
static NSString *installPack(NSURL *url, NSString **problem) {
    if (![url.pathExtension.lowercaseString isEqual:@"zip"]) return nil;
    NSData *zip = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedAlways error:nil];
    if (!CloverIsPack(zip)) return nil;
    CloverPack *pack = CloverInstallPack(zip, problem);
    if (!pack) return nil;
    SGShaderPortReloadLibraryFromWorker();
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (pack.player) [lines addObject:[NSString stringWithFormat:@"Player: %lu", (unsigned long)pack.player]];
    if (pack.lyrics) [lines addObject:[NSString stringWithFormat:@"Lyrics: %lu", (unsigned long)pack.lyrics]];
    if (pack.lockScreen) [lines addObject:[NSString stringWithFormat:@"Lock Screen: %lu", (unsigned long)pack.lockScreen]];
    if (pack.failed) [lines addObject:[NSString stringWithFormat:@"Not imported: %lu", (unsigned long)pack.failed]];
    if (pack.problem) [lines addObject:pack.problem];
    if (!SGShaderPortOn()) [lines addObject:@"Turn on Enable Clover to use them."];
    return [lines componentsJoinedByString:@"\n"];
}
#endif

@implementation SGCloverImporter
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url || self.busy) return;
    self.busy = YES;
    NSThread *worker = [[NSThread alloc] initWithBlock:^{ @autoreleasepool {
        NSString *problem = nil, *pack = nil;
        SGPortShader *shader = nil;
#ifdef SG_SHADER_COMPANION
        pack = installPack(url, &problem);
#endif
        if (!pack && !problem) shader = installFile(url, &problem);
        // The picker hands over a copy (asCopy), which iOS leaves in the app's temporary folder.
        [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        if (shader) SGShaderPortReloadLibraryFromWorker();
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            NSString *spot = shader.spot == SGShaderPortSpotLyrics ? @"Lyrics" :
                shader.spot == SGShaderPortSpotLockScreen ? @"Lock Screen" : @"Player";
            NSString *message = pack ?: shader ? [NSString stringWithFormat:@"%@ is in %@ shader.%@",shader.name,spot,
                SGShaderPortOn() ? @"" : @" Turn on Enable Clover to use it."] : problem;
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:pack ? @"Shader pack imported" : shader ? @"Imported" : @"Import failed"
                message:message preferredStyle:UIAlertControllerStyleAlert];
            if (shader && SGShaderPortOn()) {
                [alert addAction:[UIAlertAction actionWithTitle:@"Use now" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                    for (SGPortShader *entry in SGShaderPortShadersForSpot(shader.spot)) {
                        if ([entry.identifier isEqual:shader.identifier]) {
                            SGShaderPortPrepare(shader.spot,entry);
                            break;
                        }
                    }
                    SGShaderPortSetPick(shader.spot,shader.identifier);
                }]];
            }
            [alert addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
            void (^present)(void) = ^{ [SGTopController() presentViewController:alert animated:YES completion:nil]; };
            if (picker.presentingViewController) {
                if (picker.isBeingDismissed && [picker.transitionCoordinator
                    animateAlongsideTransition:nil completion:^(id context) { present(); }]) return;
                [picker dismissViewControllerAnimated:YES completion:present];
                return;
            }
            present();
        });
    }}];
    // Leave room for nested expressions in Naga's recursive WGSL parser.
    worker.stackSize = 4*1024*1024;
    worker.qualityOfService = NSQualityOfServiceUserInitiated;
    [worker start];
}
@end

void SGShaderPortImport(void) {
    static SGCloverImporter *delegate;
    if (!delegate) delegate = [SGCloverImporter new];
    if (delegate.busy) return;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = delegate;
    picker.allowsMultipleSelection = NO;
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}
