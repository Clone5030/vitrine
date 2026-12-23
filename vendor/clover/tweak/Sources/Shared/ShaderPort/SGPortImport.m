#import "SGPortRenderer.h"
#import "Settings/SGPageStyle.h"
#import "Core/SGCore.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CommonCrypto/CommonDigest.h>

@interface SGCloverImporter : NSObject <UIDocumentPickerDelegate>
@property (nonatomic) BOOL busy;
@end

// Only commit after the same parser and GPU pipeline used by the player accept it.
static SGPortShader *installFile(NSURL *url, NSString **problem) {
    NSString *ext = url.pathExtension.lowercaseString;
    NSNumber *size = nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:nil] || !size.unsignedLongLongValue ||
        size.unsignedLongLongValue > 8*1024*1024) {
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
        // Workshop downloads often share a filename (e.g. shader.json).
        if ([shader.identifier hasPrefix:@"workshop:"] || shader.lockStyle) {
            NSData *key = [shader.identifier dataUsingEncoding:NSUTF8StringEncoding];
            unsigned char hash[CC_SHA256_DIGEST_LENGTH];
            CC_SHA256(key.bytes,(CC_LONG)key.length,hash);
            NSMutableString *base = [NSMutableString stringWithFormat:@"%ld-",(long)shader.spot];
            for (int i=0;i<16;i++) [base appendFormat:@"%02x",hash[i]];
            name = [base stringByAppendingPathExtension:ext];
        }
        if (![manager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:&error] ||
            ![data writeToURL:[dir URLByAppendingPathComponent:name] options:NSDataWritingAtomic error:&error]) {
            *problem = error.localizedDescription; return nil;
        }
        return shader;
    } @finally {
        [manager removeItemAtURL:stage error:nil];
    }
}

@implementation SGCloverImporter
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url || self.busy) return;
    self.busy = YES;
    NSThread *worker = [[NSThread alloc] initWithBlock:^{ @autoreleasepool {
        NSString *problem = nil;
        SGPortShader *shader = installFile(url, &problem);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            if (shader) SGShaderPortReloadLibrary();
            NSString *spot = shader.spot == SGShaderPortSpotLyrics ? @"Lyrics" :
                shader.spot == SGShaderPortSpotLockScreen ? @"Lock Screen" : @"Player";
            NSString *message = shader ? [NSString stringWithFormat:@"%@ is in %@ shader.%@",shader.name,spot,
                SGShaderPortOn() ? @"" : @" Turn on Enable Clover to use it."] : problem;
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:shader ? @"Imported" : @"Import failed"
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
