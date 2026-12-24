// Remote videos kept as local files in Caches/Vitrine/Motion, named by a hash of their address, and the
// videos the mod makes, named by a hash of their key. A video asked for again while it downloads joins the
// download in flight. The folder keeps the kFiles used last.
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import "Core/SGCore.h"
#import "AnimatedArtwork.h"

static const NSUInteger kFiles = 40;

static NSURL *folder(void) {
    static NSURL *url;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
        url = [caches URLByAppendingPathComponent:@"Vitrine/Motion" isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:nil];
    });
    return url;
}

static NSURL *localFor(NSString *key) {
    NSData *address = [key dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(address.bytes, (CC_LONG)address.length, digest);
    NSMutableString *name = [NSMutableString string];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) [name appendFormat:@"%02x", digest[i]];
    return [folder() URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"mp4"]];
}

// A file in use counts as new, so trim() never takes it for the oldest; nothing for one that is not there.
static void used(NSURL *file) {
    [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: NSDate.date} ofItemAtPath:file.path error:nil];
}

static void trim(void) {
    static dispatch_queue_t trimQueue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        trimQueue = dispatch_queue_create("spotifyglass.motion.trim", attr);
    });
    NSURL *dir = folder();
    dispatch_async(trimQueue, ^{
        NSArray<NSURLResourceKey> *keys = @[NSURLContentModificationDateKey];
        NSArray<NSURL *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:dir includingPropertiesForKeys:keys
                                                                                 options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
        // The catalog keeps its album answers in this folder too (SGMotionCatalog.m), and they are not videos to trim.
        NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
        for (NSURL *file in files) {
            if ([file.pathExtension isEqualToString:@"plist"]) continue;
            NSDate *date = nil;
            [file getResourceValue:&date forKey:NSURLContentModificationDateKey error:nil];
            [entries addObject:@{@"url": file, @"date": date ?: NSDate.distantPast}];
        }
        if (entries.count <= kFiles) return;
        [entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"date"] compare:b[@"date"]];
        }];
        for (NSUInteger i = 0; i + kFiles < entries.count; i++) {
            [NSFileManager.defaultManager removeItemAtURL:entries[i][@"url"] error:nil];
        }
    });
}

CGFloat SGMotionPixels(void) {
    return round(UIScreen.mainScreen.nativeBounds.size.width * 0.75);
}

NSURL *SGMotionMadeFile(NSString *key) {
    NSURL *file = localFor([@"made\n" stringByAppendingString:key]);
    used(file);
    trim();
    return file;
}

static NSMutableDictionary<NSURL *, NSMutableArray *> *sg_waiting;
static NSMutableSet<NSURL *> *sg_wanted;   // those of them asked for by a song that plays

// A download that failed on the way (the lock screen and the player can share one, and iOS can cancel it with
// the lock screen's request) or met a busy server is tried `retries` more times before its waiters hear nil;
// an answer that says the file is not there is final. ahead: not over cellular or a personal hotspot, where iOS fails it at
// once. That is not tried again, unless its song has come to play meanwhile.
static void download(NSURL *remote, NSURL *local, NSUInteger retries, BOOL ahead) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:remote];
    request.allowsConstrainedNetworkAccess = SGFlag(SGKeyMotionLowData, NO);
    request.allowsExpensiveNetworkAccess = !ahead;
    [[NSURLSession.sharedSession downloadTaskWithRequest:request completionHandler:^(NSURL *temporary, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        // The temporary file is gone once this handler returns, so it moves before the hop to main.
        BOOL kept = temporary && status == 200 && [NSFileManager.defaultManager moveItemAtURL:temporary toURL:local error:nil];
        NSNumber *reason = error.userInfo[NSURLErrorNetworkUnavailableReasonKey];
        BOOL refused = ahead && reason && reason.integerValue == NSURLErrorNetworkUnavailableReasonExpensive;
        BOOL again = !kept && !refused && retries > 0 && (error || status == 0 || status == 408 || status == 429 || status >= 500);
        if (kept) {
            trim();
            NSNumber *bytes = nil;
            [local getResourceValue:&bytes forKey:NSURLFileSizeKey error:nil];
            SGLog(@"motion: %@ kept, %.1f MB", local.lastPathComponent, bytes.doubleValue / 1e6);
        }
        else SGLog(@"motion: %@ not downloaded (%ld, %@)%@", remote.lastPathComponent, (long)status, error.localizedDescription,
                   again ? @", tried again" : @"");
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL wanted = [sg_wanted containsObject:remote];
            if (again || (refused && wanted)) {
                download(remote, local, refused ? retries : retries - 1, !wanted);
                return;
            }
            [sg_wanted removeObject:remote];
            NSArray *waiting = sg_waiting[remote];
            [sg_waiting removeObjectForKey:remote];
            for (void (^waiter)(NSURL *) in waiting) waiter(kept ? local : nil);
        });
    }] resume];
}

void SGMotionFile(NSURL *remote, BOOL ahead, void (^done)(NSURL *file)) {
    if (!remote) {
        done(nil);
        return;
    }
    NSURL *local = localFor(remote.absoluteString);
    if ([NSFileManager.defaultManager fileExistsAtPath:local.path]) {
        used(local);
        done(local);
        return;
    }
    if (!sg_waiting) {
        sg_waiting = [NSMutableDictionary dictionary];
        sg_wanted = [NSMutableSet set];
    }
    if (!ahead) [sg_wanted addObject:remote];
    if (sg_waiting[remote]) {
        [sg_waiting[remote] addObject:[done copy]];
        return;
    }
    sg_waiting[remote] = [NSMutableArray arrayWithObject:[done copy]];
    download(remote, local, 1, ahead);
}

void SGMotionPoster(NSURL *file, void (^done)(UIImage *poster)) {
    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset assetWithURL:file]];
    generator.appliesPreferredTrackTransform = YES;
    [generator generateCGImageAsynchronouslyForTime:kCMTimeZero completionHandler:^(CGImageRef image, CMTime actual, NSError *error) {
        UIImage *poster = image ? [UIImage imageWithCGImage:image] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ done(poster); });
    }];
}
