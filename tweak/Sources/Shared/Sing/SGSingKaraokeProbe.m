// Step 1 of lead/backing: a one-time timing probe (v5: a debug build, loud on screen). It changes nothing about how Sing sounds.
//
// Once, 8 s after launch, on Wi-Fi (it waits for Wi-Fi), it downloads the karaoke model (anvuew's BS-RoFormer karaoke,
// Core ML port by sunnymeadsound, GPL-3.0, 95 MB), checks its size and SHA-256, unzips it, compiles it, feeds it noise
// in the shape the model says it takes, and times 8 predictions on the CPU alone and on the CPU + GPU, all on a background
// thread. It then offers one optional Neural Engine attempt (that load crashed Spotify in v3, possibly during the
// one-time compile), and by then the numbers are saved, so a crash loses nothing. The
// result comes up as an alert with a Copy button (and goes to the system log as "karaoke probe:" lines). Then the
// model is deleted again and the probe never runs again. Every line is saved as it is written, so a crash loses nothing: if Spotify dies during it, the next launch shows
// everything up to the crash and the step it died in, once, and the probe is over.
//
// Sing's windows come every 1.5 s and its own voice model takes part of that, so what matters is how far under about
// 800 ms the karaoke model's time is on this phone.
#import <CoreML/CoreML.h>
#import <CommonCrypto/CommonDigest.h>
#import <UIKit/UIKit.h>
#import <mach/mach.h>
#import <sys/utsname.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <arpa/inet.h>
#import <zlib.h>
#import "Core/SGLog.h"

static NSString *const kModelURL = @"https://huggingface.co/sunnymeadsound/stem-separation-models/resolve/main/karaoke-bs-roformer-anvuew/karaoke_bs_roformer_anvuew.mlpackage.zip";
static const long long kModelSize = 95453628;
static NSString *const kModelSHA = @"601c40c66b1c4d2ae9b657be605294a0e04904182f549c66415c3031f6b2ff75";
static NSString *const kDoneKey = @"vitrine.karaokeProbe.v5.done";
static NSString *const kStageKey = @"vitrine.karaokeProbe.v5.stage";

static NSString *const kResultKey = @"vitrine.karaokeProbe.v5.result";   // the finished report, kept until Copy is tapped
static NSString *const kLogKey = @"vitrine.karaokeProbe.v5.log";   // every line as it is written, so a crash loses nothing

static NSMutableString *sg_report;
static NSString *sg_status = @"";
static BOOL sg_alertUp, sg_overlayHidden;
static __weak UILabel *sg_overlay;

static NSMutableString *report(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sg_report = [NSMutableString string]; });
    return sg_report;
}

static void refreshOverlay(void);

// A line for the log and the report, and the overlay's status line.
static void note(NSString *line) {
    SGLog(@"karaoke probe: %@", line);
    @synchronized(report()) { [report() appendFormat:@"%@\n", line]; }
    sg_status = line;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *log = [defaults stringForKey:kLogKey] ?: @"";
    [defaults setObject:[log stringByAppendingFormat:@"%@\n", line] forKey:kLogKey];
    [defaults synchronize];
    refreshOverlay();
}

// Only the overlay's status line (progress), not the report.
static void status(NSString *line) {
    SGLog(@"karaoke probe: %@", line);
    sg_status = line;
    refreshOverlay();
}

// While a model load blocks the probe thread, a timer on the main thread shows it is still compiling and for how long.
static CFAbsoluteTime sg_loadBegan;
static dispatch_source_t sg_loadTimer;

static void startLoadTicker(NSString *label) {
    sg_loadBegan = CFAbsoluteTimeGetCurrent();
    sg_loadTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(sg_loadTimer, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), 5 * NSEC_PER_SEC, 0);
    dispatch_source_set_event_handler(sg_loadTimer, ^{
        status([NSString stringWithFormat:@"still loading on %@, %.0f s (a first compile can take a minute)", label,
                CFAbsoluteTimeGetCurrent() - sg_loadBegan]);
    });
    dispatch_resume(sg_loadTimer);
}

static void stopLoadTicker(void) {
    if (sg_loadTimer) {
        dispatch_source_cancel(sg_loadTimer);
        sg_loadTimer = nil;
    }
}

static NSString *memoryText(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return @"memory ?";
    return [NSString stringWithFormat:@"%.0f MB", info.phys_footprint / 1e6];
}

static const char *thermalName(void) {
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal: return "nominal";
        case NSProcessInfoThermalStateFair: return "fair";
        case NSProcessInfoThermalStateSerious: return "serious";
        default: return "critical";
    }
}

static void stage(NSString *name) {
    [NSUserDefaults.standardUserDefaults setObject:name forKey:kStageKey];
    [NSUserDefaults.standardUserDefaults synchronize];
    status([NSString stringWithFormat:@"step: %@", name]);
}

#pragma mark - alert

static UIWindow *activeWindow(void) {
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) window = candidate;
        }
    }
    return window;
}

static UIViewController *topController(void) {
    UIViewController *controller = activeWindow().rootViewController;
    while (controller.presentedViewController) controller = controller.presentedViewController;
    return controller;
}

// A green-on-black strip across the top of Spotify's window with the last report lines and the current step, so a test
// build shows what the probe is doing without a log. Touches pass through it.
static void refreshOverlay(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sg_overlayHidden) {
            [sg_overlay removeFromSuperview];
            return;
        }
        UIWindow *window = activeWindow();
        if (!window) return;
        UILabel *label = sg_overlay;
        if (!label) {
            label = [UILabel new];
            label.numberOfLines = 0;
            label.font = [UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightRegular];
            label.textColor = UIColor.greenColor;
            label.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.78];
            label.userInteractionEnabled = NO;
            sg_overlay = label;
        }
        if (label.superview != window) [window addSubview:label];
        else [window bringSubviewToFront:label];
        NSString *full;
        @synchronized(report()) { full = [report() copy]; }
        NSArray<NSString *> *lines = [full componentsSeparatedByString:@"\n"];
        NSUInteger from = lines.count > 8 ? lines.count - 8 : 0;
        NSString *tail = [[lines subarrayWithRange:NSMakeRange(from, lines.count - from)] componentsJoinedByString:@"\n"];
        label.text = [NSString stringWithFormat:@"KARAOKE PROBE v5\n%@\n> %@", tail, sg_status];
        CGFloat width = window.bounds.size.width;
        CGSize fit = [label sizeThatFits:CGSizeMake(width, 600)];
        label.frame = CGRectMake(0, window.safeAreaInsets.top, width, fit.height);
    });
}

// An alert with Copy (and a button that leaves it), shown once Spotify is in the foreground with a window to show it
// in; tries for ten minutes. `onCopy` runs when Copy is tapped.
static void showAlert(NSString *title, NSString *copyText, NSString *shown, NSString *dismiss, void (^onCopy)(void)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        __block int tries = 0;
        __block void (^attempt)(void) = ^{
            UIViewController *top = topController();
            if (top && !sg_alertUp && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
                sg_alertUp = YES;
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:shown preferredStyle:UIAlertControllerStyleAlert];
                if (copyText) {
                    [alert addAction:[UIAlertAction actionWithTitle:@"Copy" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                        sg_alertUp = NO;
                        UIPasteboard.generalPasteboard.string = copyText;
                        if (onCopy) onCopy();
                    }]];
                }
                [alert addAction:[UIAlertAction actionWithTitle:dismiss style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) { sg_alertUp = NO; }]];
                [top presentViewController:alert animated:YES completion:nil];
                attempt = nil;
                return;
            }
            if (++tries > 240) {
                attempt = nil;
                return;
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (attempt) attempt(); });
        };
        attempt();
    });
}

// Wi-Fi: en0 is up with an address that is not link-local. (No framework needed.)
static BOOL wifiUp(void) {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0) return NO;
    BOOL up = NO;
    for (struct ifaddrs *p = list; p; p = p->ifa_next) {
        if (!p->ifa_addr || p->ifa_addr->sa_family != AF_INET || strcmp(p->ifa_name, "en0") != 0 || !(p->ifa_flags & IFF_UP)) continue;
        uint32_t address = ntohl(((struct sockaddr_in *)p->ifa_addr)->sin_addr.s_addr);
        if ((address >> 16) != 0xA9FE) up = YES;
    }
    freeifaddrs(list);
    return up;
}

#pragma mark - download and unzip

static NSURL *workFolder(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[[support URLByAppendingPathComponent:@"Vitrine" isDirectory:YES] URLByAppendingPathComponent:@"Sing" isDirectory:YES]
            URLByAppendingPathComponent:@"karaoke-probe" isDirectory:YES];
}

// The zip at `zip`, Wi-Fi only; NO and `why` when it did not come.
static BOOL download(NSURL *to, NSString **why) {
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.allowsCellularAccess = NO;
    configuration.timeoutIntervalForRequest = 60;
    configuration.timeoutIntervalForResource = 20 * 60;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSURL *got = nil;
    __block NSString *failure = nil;
    NSURLSessionDownloadTask *task = [session downloadTaskWithURL:[NSURL URLWithString:kModelURL]
                                                completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (error) failure = error.localizedDescription;
        else if (status != 200) failure = [NSString stringWithFormat:@"HTTP %ld", (long)status];
        else {
            // The file is removed when this block returns, so it is moved here.
            NSError *moveError = nil;
            [NSFileManager.defaultManager removeItemAtURL:to error:nil];
            if ([NSFileManager.defaultManager moveItemAtURL:location toURL:to error:&moveError]) got = to;
            else failure = moveError.localizedDescription;
        }
        dispatch_semaphore_signal(done);
    }];
    [task resume];
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    for (;;) {
        if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0) break;
        double seconds = CFAbsoluteTimeGetCurrent() - began;
        status([NSString stringWithFormat:@"downloading %.1f of %.1f MB, %.0f s", task.countOfBytesReceived / 1e6,
                (task.countOfBytesExpectedToReceive > 0 ? task.countOfBytesExpectedToReceive : kModelSize) / 1e6, seconds]);
        if (seconds > 25 * 60) {
            [task cancel];
            failure = @"download timed out";
            break;
        }
    }
    [session invalidateAndCancel];
    if (!got && why) *why = failure ?: @"download failed";
    return got != nil;
}

static NSString *sha256Of(NSURL *url) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:url error:nil];
    if (!handle) return nil;
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    for (;;) {
        @autoreleasepool {
            NSData *chunk = [handle readDataUpToLength:1 << 20 error:nil];
            if (!chunk.length) break;
            CC_SHA256_Update(&context, chunk.bytes, (CC_LONG)chunk.length);
        }
    }
    [handle closeFile];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static uint16_t rd16(const uint8_t *p) { uint16_t v; memcpy(&v, p, 2); return v; }
static uint32_t rd32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }

// Unzips `zipURL` into `folder` (stored and deflated entries, no zip64, no encryption); NO and `why` when it cannot.
static BOOL unzip(NSURL *zipURL, NSURL *folder, NSString **why) {
    NSData *data = [NSData dataWithContentsOfURL:zipURL options:NSDataReadingMappedIfSafe error:nil];
    const uint8_t *base = data.bytes;
    size_t size = data.length;
    if (!base || size < 22) { *why = @"zip unreadable"; return NO; }
    // End of central directory: the last 0x06054b50 in the final 64 KB.
    long eocd = -1;
    for (long i = (long)size - 22; i >= 0 && i >= (long)size - 22 - 65535; i--) {
        if (rd32(base + i) == 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) { *why = @"zip has no directory"; return NO; }
    uint32_t count = rd16(base + eocd + 10), dirOffset = rd32(base + eocd + 16);
    if (count == 0xFFFF || dirOffset == 0xFFFFFFFFu || dirOffset >= size) { *why = @"zip64 not supported"; return NO; }
    NSFileManager *fm = NSFileManager.defaultManager;
    size_t at = dirOffset;
    for (uint32_t n = 0; n < count; n++) {
        if (at + 46 > size || rd32(base + at) != 0x02014b50) { *why = @"bad zip directory"; return NO; }
        uint16_t method = rd16(base + at + 10), nameLength = rd16(base + at + 28), extraLength = rd16(base + at + 30), commentLength = rd16(base + at + 32);
        uint32_t compressed = rd32(base + at + 20), uncompressed = rd32(base + at + 24), local = rd32(base + at + 42);
        if (at + 46 + nameLength > size) { *why = @"bad zip name"; return NO; }
        NSString *name = [[NSString alloc] initWithBytes:base + at + 46 length:nameLength encoding:NSUTF8StringEncoding];
        at += 46 + nameLength + extraLength + commentLength;
        if (!name.length || [name hasPrefix:@"__MACOSX"] || [name hasSuffix:@".DS_Store"]) continue;
        if ([name hasPrefix:@"/"] || [name containsString:@".."]) { *why = @"unsafe zip path"; return NO; }
        NSURL *target = [folder URLByAppendingPathComponent:name];
        if ([name hasSuffix:@"/"]) {
            [fm createDirectoryAtURL:target withIntermediateDirectories:YES attributes:nil error:nil];
            continue;
        }
        [fm createDirectoryAtURL:target.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        if ((size_t)local + 30 > size || rd32(base + local) != 0x04034b50) { *why = @"bad zip entry"; return NO; }
        size_t start = (size_t)local + 30 + rd16(base + local + 26) + rd16(base + local + 28);
        if (start + compressed > size) { *why = @"zip entry runs past the end"; return NO; }
        [fm removeItemAtURL:target error:nil];
        if (![fm createFileAtPath:target.path contents:nil attributes:nil]) { *why = @"cannot write a model file"; return NO; }
        NSFileHandle *out = [NSFileHandle fileHandleForWritingToURL:target error:nil];
        if (!out) { *why = @"cannot open a model file"; return NO; }
        if (method == 0) {
            [out writeData:[NSData dataWithBytesNoCopy:(void *)(base + start) length:compressed freeWhenDone:NO]];
        } else if (method == 8) {
            z_stream stream;
            memset(&stream, 0, sizeof stream);
            if (inflateInit2(&stream, -15) != Z_OK) { *why = @"inflate failed to start"; return NO; }
            stream.next_in = (Bytef *)(base + start);
            stream.avail_in = compressed;
            const uInt kChunk = 1 << 20;
            uint8_t *buffer = malloc(kChunk);
            int result = Z_OK;
            unsigned long long total = 0;
            while (result == Z_OK) {
                stream.next_out = buffer;
                stream.avail_out = kChunk;
                result = inflate(&stream, Z_NO_FLUSH);
                uInt produced = kChunk - stream.avail_out;
                if (produced) {
                    [out writeData:[NSData dataWithBytesNoCopy:buffer length:produced freeWhenDone:NO]];
                    total += produced;
                }
            }
            free(buffer);
            inflateEnd(&stream);
            if (result != Z_STREAM_END || total != uncompressed) { *why = [NSString stringWithFormat:@"inflate of %@ failed", name.lastPathComponent]; return NO; }
        } else {
            *why = [NSString stringWithFormat:@"zip method %u not supported", method];
            return NO;
        }
        [out closeFile];
    }
    return YES;
}

#pragma mark - timing

// Times 8 predictions on `compiled`; the average of runs 2 to 8 in ms, or -1.
static double probeUnits(NSURL *compiled, MLComputeUnits units, NSString *label) {
    MLModelConfiguration *configuration = [MLModelConfiguration new];
    configuration.computeUnits = units;
    NSError *error = nil;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    stage([NSString stringWithFormat:@"loading on %@", label]);
    startLoadTicker(label);
    MLModel *model = [MLModel modelWithContentsOfURL:compiled configuration:configuration error:&error];
    stopLoadTicker();
    if (!model) {
        note([NSString stringWithFormat:@"%@: load failed: %@", label, error.localizedDescription]);
        return -1;
    }
    note([NSString stringWithFormat:@"%@: loaded in %.1f s, memory %@", label, CFAbsoluteTimeGetCurrent() - began, memoryText()]);

    MLModelDescription *description = model.modelDescription;
    NSMutableDictionary *inputs = [NSMutableDictionary new];
    for (NSString *name in description.inputDescriptionsByName) {
        MLMultiArrayConstraint *constraint = description.inputDescriptionsByName[name].multiArrayConstraint;
        if (!constraint) {
            note([NSString stringWithFormat:@"input %@ is not a multi-array", name]);
            return -1;
        }
        note([NSString stringWithFormat:@"input %@ shape %@", name, [constraint.shape componentsJoinedByString:@"x"]]);
        MLMultiArray *array = [[MLMultiArray alloc] initWithShape:constraint.shape dataType:constraint.dataType error:&error];
        if (!array) {
            note([NSString stringWithFormat:@"cannot make input %@: %@", name, error.localizedDescription]);
            return -1;
        }
        // Small noise, so the model does real work and not a silence shortcut.
        for (NSInteger i = 0; i < array.count; i++) array[i] = @((arc4random_uniform(2001) / 1000.0f - 1.0f) * 0.1f);
        inputs[name] = array;
    }
    for (NSString *name in description.outputDescriptionsByName) {
        MLMultiArrayConstraint *constraint = description.outputDescriptionsByName[name].multiArrayConstraint;
        if (constraint) note([NSString stringWithFormat:@"output %@ shape %@", name, [constraint.shape componentsJoinedByString:@"x"]]);
    }
    MLDictionaryFeatureProvider *features = [[MLDictionaryFeatureProvider alloc] initWithDictionary:inputs error:&error];
    if (!features) {
        note([NSString stringWithFormat:@"cannot make features: %@", error.localizedDescription]);
        return -1;
    }
    double sum = 0;
    int counted = 0;
    NSMutableArray<NSString *> *times = [NSMutableArray array];
    for (int run = 1; run <= 8; run++) {
        stage([NSString stringWithFormat:@"predicting on %@, run %d", label, run]);
        @autoreleasepool {
            CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
            id<MLFeatureProvider> out = [model predictionFromFeatures:features error:&error];
            double ms = (CFAbsoluteTimeGetCurrent() - start) * 1000;
            if (!out) {
                note([NSString stringWithFormat:@"%@ run %d failed: %@", label, run, error.localizedDescription]);
                return -1;
            }
            [times addObject:[NSString stringWithFormat:@"%.0f", ms]];
            if (run > 1) { sum += ms; counted++; }
        }
    }
    double average = counted ? sum / counted : -1;
    note([NSString stringWithFormat:@"%@ ms per window, runs 1-8: %@ (run 1 is warm-up). Average of 2-8: %.0f ms. Thermal %s, memory %@",
          label, [times componentsJoinedByString:@" "], average, thermalName(), memoryText()]);
    return average;
}

static void finish(NSString *full);

// Asks on screen whether to try the Neural Engine load, retrying until Spotify is foregrounded (about 12 min, then
// treated as Skip). onChoice runs on the main thread.
static void askANE(void (^onChoice)(BOOL)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        __block int tries = 0;
        __block void (^attempt)(void) = ^{
            UIViewController *top = topController();
            if (top && !sg_alertUp && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
                sg_alertUp = YES;
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Karaoke probe: try Neural Engine?"
                    message:@"CPU and GPU numbers are saved. The Neural Engine load crashed Spotify in v3, maybe during its one-time compile. Try it once? If it crashes, reopen Spotify and the saved numbers plus the step it died in show again."
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"Try it" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    sg_alertUp = NO;
                    onChoice(YES);
                }]];
                [alert addAction:[UIAlertAction actionWithTitle:@"Skip" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
                    sg_alertUp = NO;
                    onChoice(NO);
                }]];
                [top presentViewController:alert animated:YES completion:nil];
                attempt = nil;
                return;
            }
            if (++tries > 240) {
                attempt = nil;
                onChoice(NO);
                return;
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (attempt) attempt(); });
        };
        attempt();
    });
}

// Everything after the download. Finishes (result alert and cleanup) after the Neural Engine choice.
static void process(NSURL *folder, NSURL *zip, CFAbsoluteTime began) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *why = nil;
    long long size = [[fm attributesOfItemAtPath:zip.path error:nil][NSFileSize] longLongValue];
    note([NSString stringWithFormat:@"downloaded %lld bytes in %.0f s", size, CFAbsoluteTimeGetCurrent() - began]);

    stage(@"checking the download");
    NSString *sha = sha256Of(zip);
    BOOL fileOK = size == kModelSize && [sha isEqualToString:kModelSHA];
    if (!fileOK) {
        note(@"the download did not match the expected size and SHA-256, stopping");
        return;
    }

    stage(@"unzipping");
    began = CFAbsoluteTimeGetCurrent();
    NSURL *unzipped = [folder URLByAppendingPathComponent:@"unzipped" isDirectory:YES];
    if (!unzip(zip, unzipped, &why)) {
        note([NSString stringWithFormat:@"unzip failed: %@", why]);
        return;
    }
    [fm removeItemAtURL:zip error:nil];
    note([NSString stringWithFormat:@"unzipped in %.0f s", CFAbsoluteTimeGetCurrent() - began]);

    NSURL *package = nil;
    for (NSURL *url in [fm enumeratorAtURL:unzipped includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsSubdirectoryDescendants errorHandler:nil]) {
        if ([url.pathExtension isEqualToString:@"mlpackage"]) { package = url; break; }
    }
    if (!package) {
        note(@"no .mlpackage in the zip");
        return;
    }

    stage(@"compiling");
    began = CFAbsoluteTimeGetCurrent();
    NSError *error = nil;
    NSURL *compiled = [MLModel compileModelAtURL:package error:&error];
    if (!compiled) {
        note([NSString stringWithFormat:@"compile failed: %@", error.localizedDescription]);
        return;
    }
    note([NSString stringWithFormat:@"compiled in %.1f s", CFAbsoluteTimeGetCurrent() - began]);

    double cpu, gpu;
    // One model alive at a time: each probe releases its model before the next config loads.
    @autoreleasepool { cpu = probeUnits(compiled, MLComputeUnitsCPUOnly, @"CPU"); }
    @autoreleasepool { gpu = probeUnits(compiled, MLComputeUnitsCPUAndGPU, @"CPU+GPU"); }
    NSString *verdict = (gpu > 0 && gpu < 800) ? @"Looks fast enough to try." : (gpu > 0 ? @"Probably too slow for live." : @"No GPU result.");
    note([NSString stringWithFormat:@"Summary: CPU %.0f ms, CPU+GPU %.0f ms per window (a window must finish well under 1500 ms, with Vitrine's voice model on top). %@", cpu, gpu, verdict]);

    // Save everything so far BEFORE the risky Neural Engine attempt (not marked done yet: the stage below still
    // reports a crash correctly if the app dies here).
    stage(@"waiting: try Neural Engine?");
    NSString *soFar;
    @synchronized(report()) { soFar = [report() copy]; }
    [NSUserDefaults.standardUserDefaults setObject:soFar forKey:kResultKey];
    [NSUserDefaults.standardUserDefaults synchronize];

    askANE(^(BOOL try) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            if (try) {
                note(@"trying the Neural Engine once, as requested on screen");
                double ane;
                @autoreleasepool { ane = probeUnits(compiled, MLComputeUnitsCPUAndNeuralEngine, @"CPU+ANE"); }
                note([NSString stringWithFormat:@"Summary addendum: CPU+ANE %.0f ms per window (negative means the load or a run failed cleanly).", ane]);
            } else {
                note(@"Neural Engine attempt skipped.");
            }
            NSFileManager *fm2 = NSFileManager.defaultManager;
            [fm2 removeItemAtURL:compiled error:nil];
            [fm2 removeItemAtURL:folder error:nil];
            NSString *full;
            @synchronized(report()) { full = [report() copy]; }
            finish(full);
        });
    });
}

// Saves the finished report so the alert comes back at every launch until Copy is tapped, and shows it.
static void showResult(NSString *full) {
    NSArray<NSString *> *lines = [full componentsSeparatedByString:@"\n"];
    NSUInteger from = lines.count > 12 ? lines.count - 12 : 0;
    NSString *shown = [[lines subarrayWithRange:NSMakeRange(from, lines.count - from)] componentsJoinedByString:@"\n"];
    showAlert(@"Karaoke probe RESULT", full, shown, @"Later", ^{
        [NSUserDefaults.standardUserDefaults removeObjectForKey:kResultKey];
        [NSUserDefaults.standardUserDefaults synchronize];
        sg_overlayHidden = YES;
        refreshOverlay();
    });
}

static void finish(NSString *full) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:full forKey:kResultKey];
    [defaults setBool:YES forKey:kDoneKey];
    [defaults removeObjectForKey:kStageKey];
    [defaults removeObjectForKey:kLogKey];
    [defaults synchronize];
    showResult(full);
}

static void runProbe(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *folder = workFolder();

    struct utsname system;
    uname(&system);
    note([NSString stringWithFormat:@"device %s, iOS %@, thermal %s", system.machine, UIDevice.currentDevice.systemVersion, thermalName()]);

    [fm removeItemAtURL:folder error:nil];
    [fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *zip = [folder URLByAppendingPathComponent:@"model.zip"];

    NSString *why = nil;
    BOOL got = NO;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    for (int attempt = 1; attempt <= 3 && !got; attempt++) {
        stage([NSString stringWithFormat:@"downloading, try %d of 3", attempt]);
        began = CFAbsoluteTimeGetCurrent();
        got = download(zip, &why);
        if (!got) {
            note([NSString stringWithFormat:@"download try %d failed: %@", attempt, why]);
            if (attempt < 3) [NSThread sleepForTimeInterval:10];
        }
    }
    if (got) {
        // process() finishes (result alert and cleanup) after the Neural Engine choice.
        process(folder, zip, began);
        return;
    }

    [fm removeItemAtURL:folder error:nil];
    NSString *full;
    @synchronized(report()) { full = [report() copy]; }
    finish(full);
}

static void start(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    BOOL done = [defaults boolForKey:kDoneKey];
    NSString *crashed = [defaults stringForKey:kStageKey];
    NSString *pending = [defaults stringForKey:kResultKey];
    BOOL wifi = wifiUp();
    NSString *state = [NSString stringWithFormat:@"probe v5 loaded\nWi-Fi up: %@\ndone flag: %@\nlast step before a crash: %@\nresult waiting for Copy: %@",
                       wifi ? @"yes" : @"no", done ? @"yes" : @"no", crashed.length ? crashed : @"none", pending.length ? @"yes" : @"no"];
    note(state);
    // Proof on screen that the probe is in this build and running, with its state.
    showAlert(@"Karaoke probe v5 loaded", nil, state, @"OK", nil);

    if (crashed.length) {
        // The last run died in the middle of a step. The saved log already holds every line up to the crash (note()
        // persists as it writes), plus this launch's state and the line below: that is the result.
        [NSFileManager.defaultManager removeItemAtURL:workFolder() error:nil];
        NSString *text = [NSString stringWithFormat:@"Spotify stopped during the karaoke probe, while: %@. That is the result.", crashed];
        note(text);
        finish([NSUserDefaults.standardUserDefaults stringForKey:kLogKey] ?: @"");
        return;
    }
    if (pending.length) {
        // A finished report the user has not copied yet: show it again.
        note(@"showing the earlier result again until Copy is tapped");
        showResult(pending);
        return;
    }
    if (done) {
        note(@"already finished and copied, nothing to do");
        return;
    }
    // Waits for Wi-Fi, looking every 15 s, so joining Wi-Fi while Spotify is open starts it.
    while (!wifiUp()) {
        status(@"waiting for Wi-Fi (data is not used), checking every 15 s");
        [NSThread sleepForTimeInterval:15];
    }
    runProbe();
}

__attribute__((constructor)) static void SGSingKaraokeProbeInstall(void) {
    SGLog(@"karaoke probe: constructor ran");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @try { start(); } @catch (NSException *e) { note([NSString stringWithFormat:@"exception %@", e.reason]); }
    });
}
