#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGPageStyle.h"
#import "SGRPhotoPick.h"

static const NSTimeInterval kLongestClip = 60;

// A picture of more pixels is refused before it is decoded: ImageIO decodes some formats (PNG) whole before scaling.
static const CGFloat kMostPixels = 100e6;

// The newest pick of each destination, by its path. Taken under the lock, which also covers the file swap and a removal.
static NSMutableDictionary<NSString *, NSNumber *> *newest;

// Under the lock.
static NSUInteger bump(NSURL *destination) {
    if (!newest) newest = [NSMutableDictionary new];
    NSUInteger pick = newest[destination.path].unsignedIntegerValue + 1;
    newest[destination.path] = @(pick);
    return pick;
}

// A video is written as .mp4; .mov and .m4v are the copies an earlier build kept as they were picked.
static NSArray<NSString *> *clipTypes(void) { return @[@"mov", @"mp4", @"m4v"]; }

static NSURL *clipNamed(NSURL *still, NSString *type) {
    return [still.URLByDeletingPathExtension URLByAppendingPathExtension:type];
}

NSURL *SGRClipBeside(NSURL *still) {
    for (NSString *type in clipTypes()) {
        NSURL *clip = clipNamed(still, type);
        if ([NSFileManager.defaultManager fileExistsAtPath:clip.path]) return clip;
    }
    return nil;
}

static void removeClips(NSURL *still) {
    for (NSString *type in clipTypes()) [NSFileManager.defaultManager removeItemAtURL:clipNamed(still, type) error:nil];
}

// The longest side, in pixels, a picture of `properties` needs to aspect-fill `fill` pixels, at most `cap`: a picture
// wider than `fill` needs its short side at fill's height.
static CGFloat fillSide(NSDictionary *properties, CGSize fill, CGFloat cap) {
    CGFloat width = [properties[(id)kCGImagePropertyPixelWidth] doubleValue], height = [properties[(id)kCGImagePropertyPixelHeight] doubleValue];
    if (width <= 0 || height <= 0) return cap;
    // Orientations 5 to 8 turn the picture a quarter.
    if ([properties[(id)kCGImagePropertyOrientation] intValue] >= 5) {
        CGFloat turned = width;
        width = height;
        height = turned;
    }
    CGFloat scale = MAX(fill.width / width, fill.height / height);
    return MIN(MAX(width, height) * scale, cap);
}

// Off the main thread: the picture is read from its file already scaled down (a 48 MP photo decoded whole is about
// 190 MB), turned upright, and written as a JPEG to *written, a file of its own beside
// `destination`. Nil when it could not be read, encoded or written, or has too many pixels (*alert says so).
static UIImage *scale(NSURL *picked, NSURL *destination, CGSize fill, CGFloat cap, NSURL **written, NSArray<NSString *> **alert) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)picked, NULL);
    if (!source) {
        SGLog(@"redesign: photo not read");
        return nil;
    }
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    CGFloat pixels = [properties[(id)kCGImagePropertyPixelWidth] doubleValue] * [properties[(id)kCGImagePropertyPixelHeight] doubleValue];
    if (pixels > kMostPixels) {
        CFRelease(source);
        SGLog(@"redesign: photo of %.0f MP not decoded, more than %.0f MP", pixels / 1e6, kMostPixels / 1e6);
        *alert = @[@"Photo Too Large", @"Pick a photo of 100 megapixels or less."];
        return nil;
    }
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(fillSide(properties, fill, cap)),
    };
    CGImageRef scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!scaled) {
        SGLog(@"redesign: photo not decoded");
        return nil;
    }
    UIImage *image = [UIImage imageWithCGImage:scaled];
    CGImageRelease(scaled);
    NSData *data = UIImageJPEGRepresentation(image, 0.85);
    if (!data) {
        SGLog(@"redesign: photo not encoded");
        return nil;
    }
    NSURL *folder = destination.URLByDeletingLastPathComponent;
    NSURL *url = [folder URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"part"]];
    NSError *failure = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&failure]
        || ![data writeToURL:url options:0 error:&failure]) {
        SGLog(@"redesign: photo not stored: %@", SGErrorCode(failure));
        return nil;
    }
    *written = url;
    return image;
}

// Off the main thread, and outside the lock: AVFoundation can take seconds. The video, of a minute at most, exported as
// an MP4 of at most 1920x1080 to *clip, and its first frame, scaled like a photo, as a JPEG to *written: files of their
// own beside `still`. Nil when it could not be read, exported or written, or is too long (*alert says so).
static UIImage *exportClip(NSURL *picked, NSURL *still, CGFloat longSide, NSURL **clip, NSURL **written, NSArray<NSString *> **alert) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:picked options:nil];
    dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
    [asset loadValuesAsynchronouslyForKeys:@[@"duration"] completionHandler:^{ dispatch_semaphore_signal(loaded); }];
    dispatch_semaphore_wait(loaded, DISPATCH_TIME_FOREVER);
    if (CMTimeGetSeconds(asset.duration) > kLongestClip) {
        *alert = @[@"Video Too Long", @"Pick a video of one minute or less."];
        return nil;
    }
    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    generator.appliesPreferredTrackTransform = YES;
    generator.maximumSize = CGSizeMake(longSide, longSide);
    __block CGImageRef frame = NULL;
    __block NSError *frameFailure = nil;
    dispatch_semaphore_t generated = dispatch_semaphore_create(0);
    [generator generateCGImageAsynchronouslyForTime:kCMTimeZero completionHandler:^(CGImageRef image, CMTime actual, NSError *error) {
        frame = CGImageRetain(image);
        frameFailure = error;
        dispatch_semaphore_signal(generated);
    }];
    dispatch_semaphore_wait(generated, DISPATCH_TIME_FOREVER);
    if (!frame) {
        SGLog(@"redesign: video frame not read: %@", SGErrorCode(frameFailure));
        return nil;
    }
    UIImage *image = [UIImage imageWithCGImage:frame];
    CGImageRelease(frame);
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *folder = still.URLByDeletingLastPathComponent;
    NSString *name = NSUUID.UUID.UUIDString;
    NSURL *movie = [folder URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"mp4"]];
    NSURL *picture = [folder URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"part"]];
    NSError *failure = nil;
    if (![files createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&failure]) {
        SGLog(@"redesign: video not stored: %@", SGErrorCode(failure));
        return nil;
    }
    // A 4K ProRes minute is several GB, and the header shows it small; the export also takes any container. The audio
    // stays: the preset keeps it, and the header plays the clip muted.
    AVAssetExportSession *session = [AVAssetExportSession exportSessionWithAsset:asset presetName:AVAssetExportPreset1920x1080];
    session.outputURL = movie;
    session.outputFileType = AVFileTypeMPEG4;
    dispatch_semaphore_t exported = dispatch_semaphore_create(0);
    [session exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(exported); }];
    if (session) dispatch_semaphore_wait(exported, DISPATCH_TIME_FOREVER);
    if (session.status != AVAssetExportSessionStatusCompleted) {
        SGLog(@"redesign: video not exported: %@", session ? [NSString stringWithFormat:@"%@ %ld", session.error.domain, (long)session.error.code] : @"no export session for it");
        [files removeItemAtURL:movie error:nil];
        *alert = @[@"Video Not Kept", @"This video could not be converted. Pick another one."];
        return nil;
    }
    if (![UIImageJPEGRepresentation(image, 0.85) writeToURL:picture options:0 error:&failure]) {
        SGLog(@"redesign: video frame not stored: %@", SGErrorCode(failure));
        [files removeItemAtURL:movie error:nil];
        return nil;
    }
    *clip = movie;
    *written = picture;
    return image;
}

static void showAlert(NSString *title, NSString *message) {
    // The picker may still be going away, and nothing can be presented until it has.
    id<UIViewControllerTransitionCoordinator> leaving = SGTopController().isBeingDismissed ? SGTopController().transitionCoordinator : nil;
    if (leaving) {
        [leaving animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) { showAlert(title, message); }];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(title) message:SGL(message) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    SGPresentDark(alert);
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

@interface SGRPhotoPicker : NSObject <PHPickerViewControllerDelegate>
@property (nonatomic, copy) NSURL *destination;
@property (nonatomic) CGSize fill;
@property (nonatomic) CGFloat longSide;
@property (nonatomic) BOOL video;
@property (nonatomic, weak) UIView *asker;
@property (nonatomic) BOOL asked;   // by a view, which may be gone since
@property (nonatomic, copy) void (^done)(UIImage *image, NSURL *clip);
@end

@implementation SGRPhotoPicker

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider) return;
    NSURL *destination = self.destination;
    CGSize fill = self.fill;
    CGFloat longSide = self.longSide;
    BOOL video = self.video, asked = self.asked;
    __weak UIView *asker = self.asker;
    void (^done)(UIImage *, NSURL *) = self.done;
    NSUInteger pick;
    @synchronized(SGRPhotoPicker.class) { pick = bump(destination); }
    // The file is there only inside the handler, which runs off the main thread, so the export finishes in it.
    [provider loadFileRepresentationForTypeIdentifier:(video ? UTTypeMovie : UTTypeImage).identifier completionHandler:^(NSURL *file, NSError *error) {
        if (!file) {
            SGLog(@"redesign: photo not read: %@ %ld", error.domain, (long)error.code);
            return;
        }
        // Scaled, encoded, exported and written before the lock, which covers only the count and the file swap, so a
        // second pick or a removal never waits on a decode, an encoder or an export.
        NSURL *written = nil, *clip = nil;
        NSArray<NSString *> *alert = nil;
        UIImage *image = video ? exportClip(file, destination, longSide, &clip, &written, &alert)
                               : scale(file, destination, fill, longSide, &written, &alert);
        if (!image) {
            if (alert) dispatch_async(dispatch_get_main_queue(), ^{
                // Another pick or a removal came meanwhile: this one's failure is no news.
                @synchronized(SGRPhotoPicker.class) { if (pick != newest[destination.path].unsignedIntegerValue) return; }
                if (!asked || asker.window) showAlert(alert[0], alert[1]);
            });
            return;
        }
        NSURL *final = clip ? clipNamed(destination, @"mp4") : nil;
        BOOL stale;
        int failure = 0;
        @synchronized(SGRPhotoPicker.class) {
            stale = pick != newest[destination.path].unsignedIntegerValue;
            if (!stale) {
                // A video replaces the one before it, and a picture, once it is in, a video of the same name.
                if (clip) {
                    removeClips(destination);
                    if (rename(clip.fileSystemRepresentation, final.fileSystemRepresentation) != 0) failure = errno;
                }
                if (!failure && rename(written.fileSystemRepresentation, destination.fileSystemRepresentation) != 0) {
                    failure = errno;
                    if (clip) unlink(final.fileSystemRepresentation);
                }
                if (!failure && !clip) removeClips(destination);
            }
        }
        if (stale || failure) {
            if (failure) SGLog(@"redesign: photo not stored: %s", strerror(failure));
            [NSFileManager.defaultManager removeItemAtURL:written error:nil];
            if (clip) [NSFileManager.defaultManager removeItemAtURL:clip error:nil];
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized(SGRPhotoPicker.class) { if (pick != newest[destination.path].unsignedIntegerValue) return; }
            done(image, final);
        });
    }];
}

@end

static void present(NSURL *destination, CGSize fill, CGFloat longSide, BOOL video, UIView *asker,
                    void (^done)(UIImage *image, NSURL *clip)) {
    // The previous controller (e.g. a menu) may still be going away, and nothing can be presented until it has.
    id<UIViewControllerTransitionCoordinator> leaving = SGTopController().isBeingDismissed ? SGTopController().transitionCoordinator : nil;
    if (leaving) {
        [leaving animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            present(destination, fill, longSide, video, asker, done);
        }];
        return;
    }
    static SGRPhotoPicker *delegate;
    if (!delegate) delegate = [SGRPhotoPicker new];
    PHPickerConfiguration *configuration = [PHPickerConfiguration new];
    configuration.filter = video ? PHPickerFilter.videosFilter : PHPickerFilter.imagesFilter;
    configuration.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
    delegate.destination = destination;
    delegate.fill = fill;
    delegate.longSide = longSide;
    delegate.video = video;
    delegate.asker = asker;
    delegate.asked = asker != nil;
    delegate.done = done;
    picker.delegate = delegate;
    SGPresentDark(picker);
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}

void SGRPickPhotoToFill(NSURL *destination, CGSize fill, CGFloat longSide, void (^done)(UIImage *image)) {
    present(destination, fill, longSide, NO, nil, ^(UIImage *image, NSURL *clip) { done(image); });
}

// A square of `longSide` is filled by the picture at `longSide`, whatever its shape.
void SGRPickPhoto(NSURL *destination, CGFloat longSide, UIView *asker, void (^done)(UIImage *image)) {
    present(destination, CGSizeMake(longSide, longSide), longSide, NO, asker, ^(UIImage *image, NSURL *clip) { done(image); });
}

void SGRPickVideo(NSURL *destination, CGFloat longSide, UIView *asker, void (^done)(UIImage *still, NSURL *clip)) {
    present(destination, CGSizeMake(longSide, longSide), longSide, YES, asker, done);
}

// A removal drops a pick of the same destination that has not been swapped in yet, so it cannot bring the picture back.
void SGRRemovePhoto(NSURL *destination) {
    NSError *failure = nil;
    BOOL removed;
    @synchronized(SGRPhotoPicker.class) {
        bump(destination);
        removed = [NSFileManager.defaultManager removeItemAtURL:destination error:&failure];
        removeClips(destination);
    }
    if (!removed) SGLog(@"redesign: photo not removed: %@", SGErrorCode(failure));
}

NSString *SGRPlainID(NSString *identifier) {
    static NSCharacterSet *other;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ other = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"].invertedSet; });
    return identifier.length && [identifier rangeOfCharacterFromSet:other].location == NSNotFound ? identifier : nil;
}
