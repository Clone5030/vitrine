// A download that outlives the app: SGModelStore.m in a background session, as SGModelBackground.x sets it up, run as one
// launch after another by check.sh against server.py on this Mac. Each launch does what its first argument says and prints
// PASS or FAIL lines; one that is `left` ends by _exit in the middle of the download, as when iOS closes Spotify.
#import "store.h"

@interface NSObject (Harness)
- (id)sessionOverCellular:(BOOL)cellular;
- (NSURLSession *)session;
@end

static int failures;
#define CHECK(ok, ...) do { BOOL _ok = (ok); if (!_ok) failures++; printf("%s %s\n", _ok ? "PASS" : "FAIL", [NSString stringWithFormat:__VA_ARGS__].UTF8String); } while (0)

static void runUntil(BOOL (^done)(void), NSTimeInterval limit) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:limit];
    while (!done() && end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        NSString *mode = @(argv[1]);
        sg_repo = @(argv[2]);
        double number = argc > 3 ? atof(argv[3]) : 0;
        SGModelInBackground = YES;
        SGModelRegister(@"Background", store);
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;

        if ([mode isEqualToString:@"empty"]) {
            // Every check starts with nothing here and no request left with the system.
            __block int left = 2;
            for (NSString *network in @[@"any", @"wifi"]) {
                NSString *identifier = [NSString stringWithFormat:@"%@.vitrine.Background.%@", NSBundle.mainBundle.bundleIdentifier, network];
                NSURLSession *session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration backgroundSessionConfigurationWithIdentifier:identifier]];
                [session getAllTasksWithCompletionHandler:^(NSArray<NSURLSessionTask *> *tasks) {
                    for (NSURLSessionTask *task in tasks) [task cancel];
                    dispatch_async(dispatch_get_main_queue(), ^{ left--; });
                }];
            }
            runUntil(^BOOL { return !left; }, 20);
            [NSFileManager.defaultManager removeItemAtURL:store().folder error:nil];
            for (NSString *key in @[@"harness.model", @"harness.one.paused", @"harness.two.paused"]) [defaults removeObjectForKey:key];
            return left;
        }
        if ([mode isEqualToString:@"leave"]) {
            // `number` of the download in, the app is gone. Both models unless the fourth argument says which.
            store().chosen = argc > 4 ? atoi(argv[4]) : 2;
            [store() downloadOverCellular];
            runUntil(^BOOL { return store().progress >= number || !store().downloading; }, 60);
            CHECK(store().downloading, @"left at %.0f%% (%@)", store().progress * 100, store().error ?: @"no error");
            [defaults synchronize];
            _exit(failures);
        }
        if ([mode isEqualToString:@"open"]) {
            // Opened by the listener while the request still runs.
            __block double first = -1;
            [NSNotificationCenter.defaultCenter addObserverForName:@"harness" object:nil queue:nil usingBlock:^(NSNotification *note) {
                if (first < 0 && store().progress > 0.01) first = store().progress;
            }];
            SGModelCarryOn();
            CHECK(store().downloading && store().overCellular, @"the launch picks the download up, still allowed on cellular");
            runUntil(^BOOL { return first >= 0 || !store().downloading; }, 20);
            CHECK(first >= number, @"its first progress is %.0f%%, not less than the %.0f%% it was left at", first * 100, number * 100);
            runUntil(^BOOL { return !store().downloading; }, 90);
            CHECK(store().url && !store().error, @"and it comes in, checked (%@, model %ld chosen)", store().error ?: @"no error", (long)store().chosen);
            CHECK(!exists(@"downloading.plist"), @"with nothing left to pick up");
            CHECK(!store().overCellular, @"and the leave to use cellular, given in another launch, over with it");
        } else if ([mode isEqualToString:@"events"]) {
            // Started by iOS once both models are in.
            NSString *identifier = [NSString stringWithFormat:@"%@.vitrine.Background.any", NSBundle.mainBundle.bundleIdentifier];
            CHECK(!SGModelBackgroundEvents(@"com.spotify.something", ^{}), @"another session's events are not taken");
            __block int told = 0;
            __block BOOL bothIn = NO;
            CHECK(SGModelBackgroundEvents(identifier, ^{
                told++;
                bothIn = exists(@"one/weights/big") && exists(@"two/big") && !store().downloading;
            }), @"the store's own are");
            // iOS says so once every end is told; macOS does not, so it is said here.
            runUntil(^BOOL { return number && !store().downloading; }, number ? 30 : 1);
            NSURLSession *session = [[store() sessionOverCellular:YES] session];
            [(id<NSURLSessionDelegate>)session.delegate URLSessionDidFinishEventsForBackgroundURLSession:session];
            runUntil(^BOOL { return told > 0; }, 5);
            CHECK(told == 1, @"iOS is told once that they are handled (%d)", told);
            if (number) CHECK(bothIn && store().urls.count == 2, @"with both models in place (%@)", store().error ?: @"no error");
            else CHECK(!store().downloading, @"with no download to pick up");
        } else if ([mode isEqualToString:@"stop"]) {
            SGModelCarryOn();
            runUntil(^BOOL { return store().progress >= number; }, 60);
            [store() cancel];
            runUntil(^BOOL { return exists(@"download-one-1.resume"); }, 10);
            CHECK(exists(@"download-one-1.resume") && store().pausedBytes > 0, @"a pause after the relaunch keeps what came in (%lld bytes)", store().pausedBytes);
            CHECK(!exists(@"downloading.plist"), @"and nothing is left to pick up");
        } else if ([mode isEqualToString:@"paused"]) {
            SGModelCarryOn();
            CHECK(!store().downloading && store().pausedBytes > 0, @"a paused download stays paused at the next launch");
            [store() downloadOverCellular];
            runUntil(^BOOL { return !store().downloading; }, 90);
            CHECK(store().url && !store().error, @"and carries on when asked (%@)", store().error ?: @"no error");
        } else if ([mode isEqualToString:@"between"]) {
            // Closed with the first model in place, and the second one's request gone.
            NSFileManager *files = NSFileManager.defaultManager;
            NSURL *one = [store().folder URLByAppendingPathComponent:@"one"];
            [files createDirectoryAtURL:[one URLByAppendingPathComponent:@"weights"] withIntermediateDirectories:YES attributes:nil error:nil];
            for (NSArray *file in @[@[@"small", @2000], @[@"weights/big", @24000000]]) {
                NSString *path = [one URLByAppendingPathComponent:file[0]].path;
                [files createFileAtPath:path contents:nil attributes:nil];
                truncate(path.fileSystemRepresentation, [file[1] longLongValue]);
            }
            [@{@"models": @[@"one", @"two"], @"cellular": @YES} writeToURL:[store().folder URLByAppendingPathComponent:@"downloading.plist"] error:nil];
            store().chosen = 2;
            SGModelCarryOn();
            runUntil(^BOOL { return !store().downloading; }, 30);
            CHECK(store().urls.count == 2 && !store().error, @"closed between two models, the launch goes on to the second (%@)", store().error ?: @"no error");
        } else if ([mode isEqualToString:@"other"]) {
            [defaults setInteger:1 forKey:@"harness.model"];
            SGModelCarryOn();
            runUntil(^BOOL { return NO; }, 3);
            CHECK(!store().downloading && !exists(@"downloading.plist"), @"a download whose model is no longer chosen is dropped");
        }
        printf("%s\n", failures ? "FAILED" : "ok");
        [defaults synchronize];
        return failures ? 1 : 0;
    }
}
