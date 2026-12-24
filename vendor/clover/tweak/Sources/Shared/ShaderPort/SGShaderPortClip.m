// iOS asks for artwork while the app is backgrounded. Prepare an opaque local movie while active;
// no MediaPlayer request handler ever starts Metal. Serialize jobs and publish only complete files.
#import "SGPortRenderer.h"
#import "Core/SGCore.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import <AVFoundation/AVFoundation.h>

enum { kWidth = 480, kHeight = 640, kFPS = 15, kSeconds = 6 };
static NSOperationQueue *sg_queue;
static NSBlockOperation *sg_current;

void SGShaderPortCancelLockClip(void) {
    [sg_current cancel];
    sg_current = nil;
}

static BOOL writeMovie(NSURL *url, NSOperation *job, SGPortRenderer *renderer, SGPortFrame frame) {
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:kWidth height:kHeight mipmapped:NO];
    descriptor.storageMode = MTLStorageModeShared;
    descriptor.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> texture = [renderer.device newTextureWithDescriptor:descriptor];
    if (!texture) return NO;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:nil];
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @(kWidth), AVVideoHeightKey: @(kHeight),
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @2000000, AVVideoMaxKeyFrameIntervalKey: @(kFPS)}
    }];
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:@{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferWidthKey: @(kWidth), (id)kCVPixelBufferHeightKey: @(kHeight)
        }];
    if (![writer canAddInput:input]) return NO;
    [writer addInput:input];
    if (![writer startWriting]) return NO;
    [writer startSessionAtSourceTime:kCMTimeZero];
    double deadline = CACurrentMediaTime() + 30;
    BOOL ok = YES;
    for (int i = 0; i < kFPS * kSeconds && ok; i++) @autoreleasepool {
        while (!input.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting &&
               !job.cancelled && CACurrentMediaTime() < deadline) [NSThread sleepForTimeInterval:.002];
        if (job.cancelled || SGCloverPaused() || CACurrentMediaTime() >= deadline || writer.status != AVAssetWriterStatusWriting) {
            ok = NO;
            break;
        }
        frame.index = i;
        frame.delta = 1.f / kFPS;
        frame.time = (float)i / kFPS;
        frame.motion = frame.sinceTrackChange = frame.time;
        id<MTLCommandBuffer> command = [renderer draw:frame into:texture opaque:YES];
        if (!command || job.cancelled) { ok = NO; break; }
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted) {
            SGLog(@"shader port: movie GPU error: %@", command.error);
            ok = NO;
            break;
        }
        CVPixelBufferRef pixels = NULL;
        if (!adaptor.pixelBufferPool || CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &pixels) != kCVReturnSuccess) {
            ok = NO;
            break;
        }
        ok = CVPixelBufferLockBaseAddress(pixels, 0) == kCVReturnSuccess;
        if (ok) {
            [texture getBytes:CVPixelBufferGetBaseAddress(pixels) bytesPerRow:CVPixelBufferGetBytesPerRow(pixels)
                   fromRegion:MTLRegionMake2D(0, 0, kWidth, kHeight) mipmapLevel:0];
            CVPixelBufferUnlockBaseAddress(pixels, 0);
            ok = [adaptor appendPixelBuffer:pixels withPresentationTime:CMTimeMake(i, kFPS)];
        }
        CVPixelBufferRelease(pixels);
    }
    if (!ok || job.cancelled) { [writer cancelWriting]; return NO; }
    [input markAsFinished];
    [writer endSessionAtSourceTime:CMTimeMake(kSeconds, 1)];
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(finished); }];
    if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC))) {
        [writer cancelWriting];
        return NO;
    }
    return writer.status == AVAssetWriterStatusCompleted;
}

void SGShaderPortLockClip(SGPortShader *shader, NSString *uri, void (^done)(NSURL *file)) {
    SGShaderPortCancelLockClip();
    if (!sg_queue) {
        sg_queue = [NSOperationQueue new];
        sg_queue.maxConcurrentOperationCount = 1;
        sg_queue.qualityOfService = NSQualityOfServiceUtility;
    }
    SGShaderPortFeed *live = SGShaderPortCurrentFeed();
    SGShaderPortFeed *feed = [SGShaderPortFeed new];
    feed.trackURI = uri;
    feed.labels = live.labels;
    feed.accent = live.accent;
    if ([live.trackURI isEqual:uri]) {
        feed.artwork = live.artwork;
        feed.artworkID = live.artworkID;
        feed.color0 = live.color0;
        feed.color1 = live.color1;
        feed.color2 = live.color2;
    }
    SGPortFrame frame = SGPortSnapshot(CGSizeMake(kWidth, kHeight), 1, NO);
    // A repeatable loop, not a second playback clock. Cache by track, shader and visual inputs.
    frame.position = 0;
    frame.playing = YES;
    frame.rate = 1;
    BOOL active = UIApplication.sharedApplication.applicationState == UIApplicationStateActive &&
                  !SGCloverPaused();
    shader.clipStatus = active ? @"Preparing clip…" : @"Checking cache…";
    NSBlockOperation *job = [NSBlockOperation new];
    sg_current = job;
    __weak NSBlockOperation *weak = job;
    [job addExecutionBlock:^{
        NSBlockOperation *work = weak;
        if (!work || work.cancelled) return;
        // Prism's movie uses time, aspect and a fixed zero bass input. Its
        // pixels are identical on every track. Imports can sample any field.
        NSMutableString *key = [NSMutableString stringWithFormat:@"shader-v3:%dx%d:%d:%d\n%@\n",
                                kWidth, kHeight, kFPS, kSeconds, shader.identifier];
        if (!shader.builtInPrism) {
            [key appendFormat:@"%@\n%g:%d\n%@:%@:%@:%@:%@\n", uri, frame.duration, frame.reduceMotion,
                feed.accent, feed.color0, feed.color1, feed.color2, feed.artworkID];
            for (SGPortShaderParam *param in shader.params) [key appendFormat:@"%lu:%a\n", (unsigned long)param.slot, param.value];
        }
        [key appendString:shader.source];
        NSURL *file = SGMotionMadeFile(key);
        NSFileManager *manager = NSFileManager.defaultManager;
        BOOL ready = file && [manager fileExistsAtPath:file.path];
        NSString *problem = nil;
        if (file && !ready && active && !work.cancelled && !SGCloverPaused()) {
            SGPortRenderer *renderer = [[SGPortRenderer alloc] initWithShader:shader];
            problem = renderer.problem;
            if (!problem && !work.cancelled) {
                if (!shader.builtInPrism) [renderer takeFeed:feed];
                NSURL *temporary = [file URLByAppendingPathExtension:NSUUID.UUID.UUIDString];
                if (writeMovie(temporary, work, renderer, frame) && !work.cancelled)
                    ready = [manager moveItemAtURL:temporary toURL:file error:nil];
                if (!ready) [manager removeItemAtURL:temporary error:nil];
            }
        }
        if (work.cancelled) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (work != sg_current || work.cancelled) return;
            sg_current = nil;
            if (problem) shader.problem = problem;
            shader.clipStatus = ready ? @"Clip ready" : active ? @"Clip failed" : @"Waiting for foreground";
            SGLog(@"shader port: lock %@: %@", SGShaderPortLogName(shader),
                  ready ? @"clip ready" : SGShaderPortLogProblem(problem) ?: (active ? @"movie failed" : @"waiting for foreground"));
            done(ready ? file : nil);
        });
    }];
    [sg_queue addOperation:job];
}
