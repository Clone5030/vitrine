// Host check for Core/SGPrefs.m's memo: a write applies to the next read, through the accessors or straight
// to NSUserDefaults, from this thread or another, and an unset key reads as its fallback. And for what a settings file
// made by hand can hold: a value of the wrong type is refused at import, and counts as unset where it is stored.
#import <Foundation/Foundation.h>
#import "Core/SGPrefs.h"
#import "App/About/ImportShape.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

static NSUInteger asked;
static BOOL anyOn(void) {
    asked++;
    return SGHidden(@"spotifyglass.test.flag") || SGHidden(@"spotifyglass.test.other");
}

int main(void) {
    @autoreleasepool {
        NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
        NSString *flag = @"spotifyglass.test.flag", *choice = @"spotifyglass.test.int";
        for (NSString *key in @[flag, choice, SGKeyStock]) [store removeObjectForKey:key];

        CHECK(SGEnabled(flag) && !SGHidden(flag));
        CHECK(SGInt(choice, 7) == 7);
        SGSetEnabled(flag, NO);
        CHECK(!SGEnabled(flag));
        SGSetInt(choice, 3);
        CHECK(SGInt(choice, 7) == 3);

        [store setBool:YES forKey:flag];
        CHECK(SGHidden(flag));
        [store removeObjectForKey:flag];
        CHECK(SGEnabled(flag));
        [store setBool:YES forKey:SGKeyStock];
        CHECK(!SGEnabled(flag) && !SGFlag(flag, YES));
        [store removeObjectForKey:SGKeyStock];
        CHECK(SGEnabled(flag));

        dispatch_sync(dispatch_get_global_queue(0, 0), ^{ [store setInteger:9 forKey:choice]; });
        CHECK(SGInt(choice, 7) == 9);
        [store removeObjectForKey:choice];
        CHECK(SGInt(choice, 7) == 7);

        // A write posts one change notification, before it returns, on the thread that wrote. dispatch_sync would run
        // its block on this thread, so the other thread is a real one, waited for.
        NSString *counter = @"spotifyglass.test.counter";
        __block NSUInteger posts = 0;
        __block NSThread *postedOn = nil, *writer = nil;
        dispatch_semaphore_t written = dispatch_semaphore_create(0);
        void (^elsewhere)(void (^)(void)) = ^(void (^write)(void)) {
            dispatch_async(dispatch_get_global_queue(0, 0), ^{
                writer = NSThread.currentThread;
                write();
                dispatch_semaphore_signal(written);
            });
            dispatch_semaphore_wait(written, DISPATCH_TIME_FOREVER);
        };
        [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) { posts++; postedOn = NSThread.currentThread; }];
        [store setInteger:1 forKey:choice];
        CHECK(posts == 1 && postedOn == NSThread.currentThread);
        [store setObject:@{@"a": @1} forKey:counter];
        CHECK(posts == 2 && postedOn == NSThread.currentThread);
        elsewhere(^{ [store setInteger:2 forKey:choice]; });
        CHECK(posts == 3 && writer != NSThread.currentThread && postedOn == writer);
        CHECK(SGInt(choice, 7) == 2);

        // The memo itself: a write to the store that posts nothing stays unseen until the next change.
        CFPreferencesSetAppValue((__bridge CFStringRef)choice, (__bridge CFPropertyListRef)@4, kCFPreferencesCurrentApplication);
        CHECK(posts == 3 && [store integerForKey:choice] == 4 && SGInt(choice, 7) == 2);
        // A tagged write of a key the accessors never read leaves the memo in place.
        SGPrefsWriteUnmemoized(^{ [store setObject:@{@"a": @2} forKey:counter]; });
        CHECK(posts == 4 && SGInt(choice, 7) == 2);
        // The tag is this thread's: a write on another thread inside it still drops the memo.
        SGPrefsWriteUnmemoized(^{ elsewhere(^{ [store setObject:@{@"a": @3} forKey:counter]; }); });
        CHECK(posts == 5 && postedOn == writer && SGInt(choice, 7) == 4);
        // And an untagged write after the tagged one drops it too.
        CFPreferencesSetAppValue((__bridge CFStringRef)choice, (__bridge CFPropertyListRef)@5, kCFPreferencesCurrentApplication);
        CHECK(SGInt(choice, 7) == 4);
        [store setObject:@{@"a": @4} forKey:counter];
        CHECK(posts == 6 && SGInt(choice, 7) == 5);

        // An answer over several switches is worked out once, and again after any change: through the accessors, straight
        // to the store or from another thread. A tagged write leaves it.
        NSString *other = @"spotifyglass.test.other";
        [store removeObjectForKey:flag];
        SGPrefsAnswer any = {0};
        CHECK(!SGPrefsAnswered(&any, anyOn) && !SGPrefsAnswered(&any, anyOn) && asked == 1);
        SGSetEnabled(other, YES);
        CHECK(SGPrefsAnswered(&any, anyOn) && SGPrefsAnswered(&any, anyOn) && asked == 2);
        [store setBool:NO forKey:other];
        CHECK(!SGPrefsAnswered(&any, anyOn) && asked == 3);
        elsewhere(^{ [store setBool:YES forKey:flag]; });
        CHECK(SGPrefsAnswered(&any, anyOn) && asked == 4);
        SGPrefsWriteUnmemoized(^{ [store setObject:@{@"a": @5} forKey:counter]; });
        CHECK(SGPrefsAnswered(&any, anyOn) && asked == 4);
        [store removeObjectForKey:flag];
        [store removeObjectForKey:other];
        CHECK(!SGPrefsAnswered(&any, anyOn));

        // SGString answers as -stringForKey: does, through the memo.
        NSString *text = @"spotifyglass.test.text";
        CHECK(SGString(text) == nil);
        [store setObject:@"Recents" forKey:text];
        CHECK([SGString(text) isEqualToString:@"Recents"] && SGString(text) == SGString(text));
        [store setInteger:12 forKey:text];
        CHECK([SGString(text) isEqualToString:@"12"]);
        [store setObject:@[@"a"] forKey:text];
        CHECK(SGString(text) == nil);

        // SGArray answers as -arrayForKey: does, through the memo, and a writer's SGPrefsChanged() shows the write.
        CHECK([SGArray(text) isEqualToArray:@[@"a"]] && SGArray(text) == SGArray(text));
        [store setObject:@"Recents" forKey:text];
        CHECK(SGArray(text) == nil);
        CFPreferencesSetAppValue((__bridge CFStringRef)text, (__bridge CFPropertyListRef)@[@"b"], kCFPreferencesCurrentApplication);
        CHECK(SGArray(text) == nil);
        SGPrefsChanged();
        CHECK([SGArray(text) isEqualToArray:@[@"b"]]);

        // SGObservePrefs: told of every write with the new value readable, on the writing thread, and what is kept is
        // dropped once however many ask; one that writes nothing the accessors read keeps it.
        __block int told = 0, first = 0;
        __block NSThread *where = nil;
        __block NSString *seen = nil;
        SGObservePrefs(^{ first++; });
        SGObservePrefs(^{ told++; where = NSThread.currentThread; seen = SGString(text); });
        [store setObject:@"Large" forKey:text];
        CHECK(told == 1 && first == 1 && where == NSThread.currentThread && [seen isEqualToString:@"Large"]);
        asked = 0;
        static SGPrefsAnswer kept;
        SGPrefsAnswered(&kept, anyOn);
        SGPrefsWriteUnmemoized(^{ [store setInteger:1 forKey:@"spotifyglass.test.counter"]; });
        SGPrefsAnswered(&kept, anyOn);
        CHECK(told == 2 && asked == 1);
        __block NSThread *setter = nil;
        dispatch_semaphore_t wrote = dispatch_semaphore_create(0);
        [NSThread detachNewThreadWithBlock:^{
            setter = NSThread.currentThread;
            [store setObject:@"Small" forKey:text];
            dispatch_semaphore_signal(wrote);
        }];
        dispatch_semaphore_wait(wrote, DISPATCH_TIME_FOREVER);
        CHECK(told == 3 && where == setter && [seen isEqualToString:@"Small"]);
        [store removeObjectForKey:@"spotifyglass.test.counter"];

        // The restart count: settings that read otherwise than they did before their first write, one put back no longer.
        CHECK(SGRestartCount() == 0);
        [store removeObjectForKey:text];
        id (^now)(void) = ^id { return SGString(text); };
        void (^pick)(NSString *) = ^(NSString *name) {
            SGRestartWillChange(text, now);
            [store setObject:name forKey:text];
        };
        SGRestartWillChange(text, now);
        CHECK(SGRestartCount() == 0);   // nothing written yet
        pick(@"Serif");
        CHECK(SGRestartCount() == 1);
        pick(@"Mono");                  // a second change of one setting is still one
        CHECK(SGRestartCount() == 1);
        // A flag's override, whichever page writes it, and unset is a value of its own.
        SGSetFlagOverride(@"test.flag", @YES);
        CHECK(SGRestartCount() == 2);
        SGSetFlagOverride(@"test.flag", @NO);
        CHECK(SGRestartCount() == 2);
        SGSetFlagOverride(@"test.flag", nil);
        CHECK(SGRestartCount() == 1);
        SGRestartWillChange(text, now);
        [store removeObjectForKey:text];
        CHECK(SGRestartCount() == 0);

        // A list or a dictionary where a switch or a choice belongs is unset, and a write replaces it.
        for (id wrong in @[@[@1], @{@"a": @1}]) {
            for (NSString *key in @[flag, choice, SGKeyStock]) [store setObject:wrong forKey:key];
            CHECK(SGEnabled(flag) && !SGHidden(flag) && SGInt(choice, 7) == 7);
            SGSetEnabled(flag, YES);
            SGSetInt(choice, 3);
            CHECK(SGHidden(flag) && SGInt(choice, 7) == 3);
            [store setObject:wrong forKey:[SGFlagOverridePrefix stringByAppendingString:@"test.flag"]];
            CHECK(!SGFlagOverride(@"test.flag"));
        }
        for (NSString *key in @[SGKeyStock, [SGFlagOverridePrefix stringByAppendingString:@"test.flag"]]) [store removeObjectForKey:key];

        CHECK(SGImportFits(flag, @YES, nil) && SGImportFits(flag, @"on", nil));
        CHECK(!SGImportFits(flag, @[@1], nil) && !SGImportFits(flag, @{}, nil));
        CHECK(!SGImportFits(flag, @"on", @YES) && SGImportFits(flag, @NO, @YES));
        // A wrong value stored before does not keep a right one out.
        CHECK(SGImportFits(flag, @NO, @[@1]));
        CHECK(SGImportFits(@"spotifyglass.flag.a.b", @"name", @YES) && !SGImportFits(@"spotifyglass.flag.a.b", @[], nil));
        NSString *tabs = @"spotifyglass.navbar.layout", *outputs = @"spotifyglass.audioOutputs", *rows = @"spotifyglass.redesign.player.menuRows.track";
        CHECK(SGImportFits(tabs, (@[@{@"id": @"a", @"title": @"A", @"hidden": @YES}]), nil) && SGImportFits(tabs, @[], nil));
        CHECK(!SGImportFits(tabs, @[@"a"], nil) && !SGImportFits(tabs, @[@{@"title": @1}], nil) && !SGImportFits(tabs, @1, nil));
        CHECK(SGImportFits(outputs, (@{@"uid": @{@"name": @"N", @"path": @"", @"nodes": @""}}), nil));
        CHECK(!SGImportFits(outputs, @{@"uid": @"N"}, nil) && !SGImportFits(outputs, @{@"uid": @{@"path": @[]}}, nil));
        CHECK(SGImportFits(rows, (@[@[@{@"title": @"A", @"enabled": @YES}]]), nil) && !SGImportFits(rows, @[@"A"], nil));
        CHECK(SGImportFits([rows stringByAppendingString:@".quick"], @[@"share"], nil));
        CHECK(SGImportFits(@"spotifyglass.redesign.player.menuRows.pages", @[@"track"], nil));

        // What this phone's saved lyrics were made under stays here; whether to save any is a choice, and travels.
        CHECK(SGPrefsKeyIsInstallState(@"spotifyglass.pixieOfflineLyricsSources") && SGPrefsKeyIsInstallState(@"spotifyglass.pixieOfflineLyricsRefresh"));
        CHECK(!SGPrefsKeyIsInstallState(@"spotifyglass.pixieOfflineLyrics"));

        // A name joined to a folder stays in it.
        NSString *edits = @"spotifyglass.localFiles.edits", *links = @"spotifyglass.localFiles.lrcLinks", *fonts = @"spotifyglass.font.files";
        for (NSString *name in @[@"a.jpg", @"..a", @".a", @"a..b"])
            CHECK(SGImportFits(edits, @{@"u": @{@"cover": name}}, nil) && SGImportFits(links, @{@"u": name}, nil) && SGImportFits(fonts, @[name], nil));
        for (id name in @[@"../../x", @"..", @".", @"/", @"/a", @"a/", @"a/b", @"", @"..\0a", @1])
            CHECK(!SGImportFits(edits, @{@"u": @{@"cover": name}}, nil) && !SGImportFits(links, @{@"u": name}, nil) && !SGImportFits(fonts, @[name], nil));

        for (NSString *key in @[flag, choice, counter, text]) [store removeObjectForKey:key];
        puts("prefs: ok");
    }
    return 0;
}
