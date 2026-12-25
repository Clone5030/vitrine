#import "Pack.h"
#import "Draft.h"
#import "Shared/ShaderPort/SGShaderPort.h"
#import "Core/SGCore.h"
#import <objc/runtime.h>

BOOL SGFlag(NSString *key, BOOL fallback) { return fallback; }
static NSString *picked;
NSString *SGString(NSString *key) { return picked; }
void SGPrefsChanged(void) {}
static NSMutableString *logged;
void SGTestLog(NSString *line) { @synchronized (NSURL.class) { [logged appendFormat:@"%@\n", line]; } }

// The free space the import is told, when it is set.
static NSNumber *room;
static BOOL (*realValue)(NSURL *, SEL, id *, NSURLResourceKey, NSError **);
static BOOL testValue(NSURL *url, SEL cmd, id *value, NSURLResourceKey key, NSError **error) {
    if (!room || ![key isEqual:NSURLVolumeAvailableCapacityForImportantUsageKey]) return realValue(url, cmd, value, key, error);
    *value = room;
    return YES;
}
char *clover_msl(const char *wgsl, char **error) { return NULL; }
void clover_free(char *p) {}

static int failed;
static void check(BOOL ok, NSString *what) {
    printf("%s  %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    failed += !ok;
}

static NSData *zip(NSString *name) { return [NSData dataWithContentsOfFile:[@"build/packs/" stringByAppendingPathComponent:name]]; }

static void waitFor(BOOL (^done)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:60];
    while (!done() && end.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
}
static void reload(void) {
    __block BOOL read = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        SGShaderPortReloadLibraryFromWorker();
        dispatch_async(dispatch_get_main_queue(), ^{ read = YES; });
    });
    waitFor(^{ return read; });
}

static NSUInteger imported(void) {
    NSUInteger n = 0;
    for (SGPortShader *s in SGShaderPortLibrary()) n += ![s.identifier hasPrefix:@"builtin:"];
    return n;
}
static SGPortShader *find(NSString *identifier) {
    for (SGPortShader *s in SGShaderPortLibrary()) if ([s.identifier isEqual:identifier]) return s;
    return nil;
}
static void empty(void) {
    for (NSString *item in [NSFileManager.defaultManager contentsOfDirectoryAtPath:SGShaderPortImportDir() error:nil])
        [NSFileManager.defaultManager removeItemAtPath:[SGShaderPortImportDir() stringByAppendingPathComponent:item] error:nil];
    reload();
}
static CloverPack *import(NSString *name, NSString **problem) {
    *problem = nil;
    CloverPack *pack = CloverInstallPack(zip(name), problem);
    reload();
    return pack;
}

int main(int argc, char **argv) { @autoreleasepool {
    NSString *home = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:home withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("CFFIXED_USER_HOME", home.UTF8String, 1);
    if (![SGShaderPortImportDir() hasPrefix:home]) { puts("the test would write into the real Documents"); return 2; }
    NSString *problem = nil;

    if (argc > 1) {
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1]) options:NSDataReadingMappedAlways error:nil];
        NSDate *start = NSDate.date;
        CloverPack *pack = nil;
        if (CloverIsPack(data)) pack = CloverInstallPack(data, &problem);
        else problem = CloverZipEntries(data, ^(NSString *name, NSUInteger size, NSData *(^read)(void)) {}) ?
            @"This ZIP is no shader pack: it has no Workshop packages (.json), or it is one WGSL draft." : @"The ZIP is damaged. Download it again.";
        double wrote = -start.timeIntervalSinceNow;
        start = NSDate.date;
        reload();
        NSUInteger bad = 0;
        for (SGPortShader *s in SGShaderPortLibrary()) bad += s.problem != nil;
        printf("player %lu, lyrics %lu, lock screen %lu, not imported %lu, in the library %lu, with a problem %lu; %.2f s, read again %.2f s\n%s\n",
               pack.player, pack.lyrics, pack.lockScreen, pack.failed, imported(), bad, wrote, -start.timeIntervalSinceNow,
               (pack.problem ?: problem ?: @"no problem").UTF8String);
        [NSFileManager.defaultManager removeItemAtPath:home error:nil];
        return !pack;
    }

    CloverInstallPack(zip(@"whole.zip"), &problem);
    NSURL *slider = [NSURL fileURLWithPath:[SGShaderPortImportDir() stringByAppendingPathComponent:@"Player/slider.json"]];
    [NSFileManager.defaultManager createDirectoryAtURL:slider.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [@"{\"msl\":\"vertex x fragment y\",\"params\":[{\"id\":\"size\",\"type\":\"float\",\"min\":0,\"max\":1,\"default\":0.5}]}"
        writeToURL:slider atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"spotifyglass.shaderport.param.0.slider.size": @.25}];
    __block NSUInteger changes = 0;
    id token = [NSNotificationCenter.defaultCenter addObserverForName:SGShaderPortDidChangeNotification object:nil queue:nil
        usingBlock:^(NSNotification *note) { changes += NSThread.isMainThread && !note.object; }];
    picked = @"slider";
    SGShaderPortPreloadLibrary();
    check(!SGShaderPortPick(SGShaderPortSpotPlayer) && !SGShaderPortLibrary().count, @"at launch the pick waits and main reads no files");
    waitFor(^{ return (BOOL)(changes > 0); });
    check(changes == 1 && SGShaderPortPick(SGShaderPortSpotPlayer) && imported() == 6, @"the pick is there when the files were read, once");
    check(SGShaderPortPick(SGShaderPortSpotPlayer).params.firstObject.value == .25f, @"with the saved value of its slider");
    [NSNotificationCenter.defaultCenter removeObserver:token];
    picked = nil;

    for (NSString *name in @[@"whole.zip", @"stored.zip"]) {
        empty();
        CloverPack *pack = import(name, &problem);
        check(CloverIsPack(zip(name)), [name stringByAppendingString:@" is a pack"]);
        check(pack.player == 2 && pack.lyrics == 2 && pack.lockScreen == 1 && !pack.failed && !pack.problem, @"every shader comes in");
        check(imported() == 5, @"and is in the library");
    }
    check(find(@"workshop:id-c").spot == SGShaderPortSpotLyrics && find(@"workshop:id-d").spot == SGShaderPortSpotLyrics,
          @"the kind or the folder says where it draws");
    check([[NSData dataWithContentsOfURL:find(@"workshop:id-b").imageFiles[@0]] isEqual:[@"picture" dataUsingEncoding:NSUTF8StringEncoding]],
          @"a shader finds its image");
    NSURL *fonts = SGShaderPortFontFolders().firstObject;
    check([[fonts URLByAppendingPathComponent:@"made-up/MadeUp-Regular.ttf"] checkResourceIsReachableAndReturnError:nil] &&
          [[fonts URLByAppendingPathComponent:@"made-up/OFL.txt"] checkResourceIsReachableAndReturnError:nil], @"fonts come with their license");
    import(@"whole.zip", &problem);
    check(imported() == 5, @"the same pack twice brings nothing twice");

    CloverPack *pack = import(@"flat.zip", &problem);
    check(pack.player == 3 && imported() == 7, @"files without folders, two of one name");
    check([find(@"workshop:id-a").name isEqual:@"Aurora 2"], @"a newer copy replaces the older one");

    empty();
    pack = import(@"partly.zip", &problem);
    check(pack.player == 1 && pack.failed == 4 && pack.problem.length && imported() == 1, @"broken shaders are left out and counted");
    pack = import(@"big.zip", &problem);
    check(pack.player == 1 && pack.failed == 1 && [pack.problem containsString:@"8 MB"], @"a shader over 8 MB is left out");
    empty();
    pack = import(@"damaged.zip", &problem);
    check(pack.failed == 1 && imported() == 4, @"a damaged file is left out");
    empty();
    check(!import(@"nothing.zip", &problem) && problem.length && !imported(), @"a ZIP with no shader says so");
    check(!import(@"cut.zip", &problem) && problem.length && !CloverIsPack(zip(@"cut.zip")), @"half a ZIP says so");
    check(!CloverIsPack(zip(@"draft.zip")) && !CloverIsPack(zip(@"draft-extra.zip")), @"a draft is no pack");

    pack = import(@"escape.zip", &problem);
    NSMutableSet *top = [NSMutableSet setWithArray:[NSFileManager.defaultManager contentsOfDirectoryAtPath:home error:nil]];
    check(pack.player == 1 && imported() == 1 && [top isEqual:[NSSet setWithObject:@"Documents"]] &&
          [[NSFileManager.defaultManager contentsOfDirectoryAtPath:[home stringByAppendingPathComponent:@"Documents"] error:nil] isEqual:@[@"ChromaShaders"]],
          @"nothing is written outside the import folder");

    check(!find(@"workshop:../id").problem && find(@"workshop:../id").imageFiles.count, @"a shader with a path for an id finds its image");

    empty();
    import(@"whole.zip", &problem);
    pack = import(@"slash.zip", &problem);
    check(pack.player == 1 && imported() == 6 && find(@"workshop:/").imageFiles.count, @"an id of / replaces nothing else");
    empty();
    pack = import(@"same-id.zip", &problem);
    NSUInteger pictures = 0;
    for (SGPortShader *s in SGShaderPortLibrary()) pictures += !s.problem && s.imageFiles.count;
    check(pack.player == 1 && pack.lyrics == 1 && pictures == 2, @"a player and a lyrics shader of one id keep their images");
    empty();
    NSURL *own = [NSURL fileURLWithPath:[SGShaderPortImportDir() stringByAppendingPathComponent:@"Lyrics/x.json"]];
    [NSFileManager.defaultManager createDirectoryAtURL:own.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [@"{\"msl\":\"vertex x fragment y\",\"name\":\"Mine\"}" writeToURL:own atomically:YES encoding:NSUTF8StringEncoding error:nil];
    pack = import(@"no-id.zip", &problem);
    check(pack.player == 1 && pack.lyrics == 2 && imported() == 4 && [find(@"x").name isEqual:@"Mine"],
          @"shaders without an id replace neither each other nor the user's own file");
    empty();
    pack = import(@"odd-id.zip", &problem);
    check(pack.player == 2 && !pack.failed && imported() == 2, @"an id that is a file name does not end the import");
    empty();
    pack = import(@"twice.zip", &problem);
    check(pack.player == 1 && imported() == 1, @"one shader twice in a pack counts once");
    empty();
    pack = import(@"accents.zip", &problem);
    check(find(@"workshop:id-a").imageFiles.count == 1, @"an image with an accent in its name is found");
    check(pack.player == 2 && !pack.failed && find(@"workshop:id-b"), @"a name in the older encoding comes in");
    empty();
    NSUInteger imports = SGShaderPortImports();
    pack = import(@"fonts.zip", &problem);
    check(pack.player == 1 && !pack.failed, @"other JSON files are no failed shaders");
    NSUInteger ttf = 0;
    for (NSURL *file in [NSFileManager.defaultManager enumeratorAtURL:SGShaderPortFontFolders().firstObject includingPropertiesForKeys:nil options:0 errorHandler:nil])
        ttf += [file.pathExtension isEqual:@"ttf"];
    check(ttf == 8 && pack.problem.length, @"a font that cannot be written does not stop the others");
    check(SGShaderPortImports() > imports, @"an import has the fonts looked for again");
    empty();
    import(@"whole.zip", &problem);
    NSURL *newer = [NSURL fileURLWithPath:[home stringByAppendingPathComponent:@"tmp/newer.json"]];
    [NSFileManager.defaultManager createDirectoryAtURL:newer.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [@"{\"shader\":{\"id\":\"id-b\",\"msl\":\"vertex x fragment y\",\"manifest\":{\"images\":[{\"file\":\"wall.webp\",\"slot\":0}]}}}"
        writeToURL:newer atomically:YES encoding:NSUTF8StringEncoding error:nil];
    SGPortShader *again = SGShaderPortRead(newer, SGShaderPortSpotPlayer);
    check(!again.problem && again.imageFiles.count == 1, @"a newer file of one shader finds the images its pack brought");
    [NSFileManager.defaultManager removeItemAtURL:newer.URLByDeletingLastPathComponent error:nil];
    empty();
    pack = import(@"bomb.zip", &problem);
    check([pack.problem containsString:@"512 MB"] && pack.player < 40, @"one image under many shaders cannot fill the disk");
    empty();
    check(!import(@"heavy.zip", &problem) && [problem containsString:@"64 MB"] && !imported(), @"more shader source than the app can hold is refused");

    pack = import(@"half-a.zip", &problem);
    pack = import(@"half-a.zip", &problem);
    check(pack.player == 5 && !pack.problem, @"a large pack can be imported again");
    pack = import(@"half-b.zip", &problem);
    check(pack.player == 4 && [pack.problem containsString:@"64 MB"] && imported() == 9, @"two packs count together");

    empty();
    pack = import(@"many.zip", &problem);
    check(pack.player == 300 && imported() == 300, @"300 shaders");

    // The pack an IPA was built with. A command line program's resources are the files beside it.
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSURL *bundled = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"CloverPack" isDirectory:YES];
    void (^bundle)(NSString *, NSString *) = ^(NSString *name, NSString *digest) {
        [NSFileManager.defaultManager removeItemAtURL:bundled error:nil];
        if (!name) return;
        [NSFileManager.defaultManager createDirectoryAtURL:bundled withIntermediateDirectories:YES attributes:nil error:nil];
        [zip(name) writeToURL:[bundled URLByAppendingPathComponent:[digest stringByAppendingPathExtension:@"zip"]] atomically:YES];
    };
    empty();
    check(!imported() && ![defaults stringForKey:@"clover.bundledPack"], @"an IPA without a pack brings and stores nothing");
    bundle(@"whole.zip", @"one");
    reload();
    check(imported() == 5, @"the IPA's own pack is in the library at the first reading");
    import(@"whole.zip", &problem);
    check(imported() == 5, @"and not twice when it is imported by hand too");
    NSURL *aurora = [[NSURL fileURLWithPath:SGShaderPortImportDir()] URLByAppendingPathComponent:
        [@"CloverPackages" stringByAppendingPathComponent:SGShaderPortFileName(find(@"workshop:id-a"), @"a.json")]];
    [NSFileManager.defaultManager removeItemAtURL:aurora error:nil];
    reload();
    check(imported() == 4 && !find(@"workshop:id-a"), @"a deleted shader of it stays deleted");
    empty();
    check(!imported(), @"and so does the whole pack");
    bundle(@"flat.zip", @"two");
    reload();
    check(imported() == 3 && [find(@"workshop:id-a").name isEqual:@"Aurora 2"], @"an update with another pack brings that one");
    empty();
    import(@"whole.zip", &problem);
    bundle(@"flat.zip", @"three");
    reload();
    check(imported() == 7 && [find(@"workshop:id-a").name isEqual:@"Aurora 2"], @"beside what was there, and replaces a shader both have");
    empty();
    bundle(@"cut.zip", @"four");
    reload();
    check(!imported() && [[defaults stringForKey:@"clover.bundledPack"] isEqual:@"four"], @"a damaged one is tried once");
    logged = [NSMutableString string];
    Method method = class_getInstanceMethod(NSURL.class, @selector(getResourceValue:forKey:error:));
    realValue = (void *)method_setImplementation(method, (IMP)testValue);
    room = @100;
    bundle(@"whole.zip", @"five");
    reload();
    check(!imported() && ![[NSFileManager.defaultManager contentsOfDirectoryAtPath:SGShaderPortImportDir() error:nil] count] &&
          [[defaults stringForKey:@"clover.bundledPack"] isEqual:@"four"] && [logged containsString:@"no space left"],
          @"without room for it nothing is written, the log says so and it is not marked as done");
    room = nil;
    reload();
    check(imported() == 5 && [[defaults stringForKey:@"clover.bundledPack"] isEqual:@"five"], @"with room again it comes in");
    empty();
    import(@"half-a.zip", &problem);
    [logged setString:@""];
    bundle(@"half-b.zip", @"six");
    reload();
    check(imported() == 9 && [logged containsString:@"larger than 64 MB"] && [[defaults stringForKey:@"clover.bundledPack"] isEqual:@"six"],
          @"one that stops at the limit says why in the log and is not tried at each start");
    bundle(nil, nil);
    [defaults removeObjectForKey:@"clover.bundledPack"];

    NSUInteger read = 0;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:@"build/packs" error:nil]) @autoreleasepool {
        if (![name hasPrefix:@"fuzz-"]) continue;
        CloverIsPack(zip(name));
        CloverDraftPackage(zip(name), &problem);
        CloverInstallPack(zip(name), &problem);
        read++;
    }
    check(read > 500, [NSString stringWithFormat:@"%lu ZIPs with one wrong byte in the directory", read]);
    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
    printf("%d failed\n", failed);
    return failed != 0;
} }
