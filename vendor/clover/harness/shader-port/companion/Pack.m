// A whole pack in one ZIP, laid out as upstream's bundle.py puts it in an IPA, inside a folder of any name or none:
//
//     Player/*.json  Lyrics/*.json  LockScreen/*.json   Workshop packages
//     Player/<package id>/<file>                        the images a package's manifest names
//     Fonts/<family>/*.ttf, *.otf, *.txt                fonts and their licenses
#import "Pack.h"
#import "Draft.h"
#import "Core/SGCore.h"

static const NSUInteger kPackageLimit = 8 << 20, kResourceLimit = 16 << 20, kPackLimit = 512 << 20,
    kSourceLimit = 64 << 20; // the app keeps the source of every imported shader in memory

@interface CloverPack ()
@property (nonatomic) unsigned long long written, source; // image bytes unpacked; source of every imported shader
@end

@implementation CloverPack
@end

typedef NSData *(^Read)(void);

static BOOL hidden(NSString *name) {
    for (NSString *part in name.pathComponents) if ([part hasPrefix:@"."]) return YES;
    return NO;
}

static BOOL isPackage(NSString *name) {
    return [name.pathExtension.lowercaseString isEqual:@"json"] && ![name.lastPathComponent isEqual:@"manifest.json"] &&
        ![name.pathComponents containsObject:@"Fonts"] && !hidden(name);
}

BOOL CloverIsPack(NSData *zip) {
    __block BOOL packages = NO, draft = NO;
    CloverZipEntries(zip, ^(NSString *name, NSUInteger size, Read read) {
        if (isPackage(name)) packages = YES;
        if ([name.lastPathComponent isEqual:@"shader.wgsl"]) draft = YES;
    });
    return packages && !draft;
}

static NSString *plainName(id value) {
    return [value isKindOfClass:NSString.class] && [value length] && ![value containsString:@"/"] &&
        ![value hasPrefix:@"."] ? value : nil;
}

static unsigned long long fileSize(NSURL *file) {
    return [NSFileManager.defaultManager attributesOfItemAtPath:file.path error:nil].fileSize;
}

static BOOL save(NSData *data, NSURL *file, NSError **error) {
    return [NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent
                                  withIntermediateDirectories:YES attributes:nil error:error]
        && [data writeToURL:file options:NSDataWritingAtomic error:error];
}

static BOOL move(NSURL *from, NSURL *to, NSError **error) {
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error])
        return NO;
    [files removeItemAtURL:to error:nil];
    return [files moveItemAtURL:from toURL:to error:error];
}

// Puts one package and its images in the import folder. A string says why the shader cannot be used; error is set when a
// file could not be written. Every shader gets a file name of its own, and its images a folder of that name: the ids and
// names in a pack are its author's, and two shaders can share them.
static NSString *install(NSString *name, NSData *data, NSDictionary<NSString *, Read> *resources, NSURL *stage, NSURL *root,
                         CloverPack *pack, NSMutableSet<NSString *> *installed, NSError **error) {
    [NSFileManager.defaultManager removeItemAtURL:stage error:nil];
    NSString *stem = name.lastPathComponent.stringByDeletingPathExtension;
    NSString *folder = name.stringByDeletingLastPathComponent;
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSDictionary *body = [json isKindOfClass:NSDictionary.class] && [json[@"shader"] isKindOfClass:NSDictionary.class] ? json[@"shader"] : json;
    NSDictionary *manifest = [body isKindOfClass:NSDictionary.class] && [body[@"manifest"] isKindOfClass:NSDictionary.class] ? body[@"manifest"] : nil;
    NSString *package = plainName(manifest ? body[@"id"] : nil) ?: stem;
    NSURL *images = [stage URLByAppendingPathComponent:stem isDirectory:YES], *file = [stage URLByAppendingPathComponent:name.lastPathComponent];
    BOOL hasImages = NO;
    for (NSDictionary *image in [manifest[@"images"] isKindOfClass:NSArray.class] ? manifest[@"images"] : @[]) {
        NSString *picture = plainName([image isKindOfClass:NSDictionary.class] ? image[@"file"] : nil);
        if (!picture) continue; // SGShaderPortRead says what is wrong with it
        for (NSString *place in @[package, stem, @""]) {
            Read read = resources[[[folder stringByAppendingPathComponent:place] stringByAppendingPathComponent:picture].precomposedStringWithCanonicalMapping];
            NSData *bytes = read ? read() : nil;
            if (!bytes) continue;
            if ((pack.written += bytes.length) > kPackLimit) return nil; // many shaders can name one image
            if (!save(bytes, [images URLByAppendingPathComponent:picture], error)) return nil;
            hasImages = YES;
            break;
        }
    }
    if (!save(data, file, error)) return nil;
    SGPortShader *shader = SGShaderPortRead(file, SGShaderPortSpotPlayer);
    if (!shader || shader.problem) return shader.problem; // nil: some other JSON file
    // The folder says where a package that names no kind belongs, so that one stays in a folder of that name.
    NSString *destination = @"CloverPackages";
    if (!shader.lockStyle && !shader.linePass && !shader.manifest[@"kind"]) {
        if ([folder.lastPathComponent isEqual:@"Lyrics"]) shader.spot = SGShaderPortSpotLyrics;
        else if ([folder.lastPathComponent isEqual:@"LockScreen"]) shader.spot = SGShaderPortSpotLockScreen;
        else if ([folder.lastPathComponent isEqual:@"TabBar"]) shader.spot = SGShaderPortSpotTabBar;
        if (shader.spot != SGShaderPortSpotPlayer) destination = folder.lastPathComponent;
    }
    if (shader.spot == SGShaderPortSpotTabBar) return @"Clover does not draw tab bar shaders.";
    NSString *target = SGShaderPortFileName(shader, name.lastPathComponent);
    if (![shader.identifier hasPrefix:@"workshop:"] && !shader.lockStyle)
        target = [NSString stringWithFormat:@"%@-%@.json", stem, [SGPortCardDigest([name dataUsingEncoding:NSUTF8StringEncoding]) substringToIndex:8]];
    NSURL *home = [root URLByAppendingPathComponent:destination isDirectory:YES];
    pack.source += data.length - fileSize([home URLByAppendingPathComponent:target]);
    if (pack.source > kSourceLimit) return nil;
    if (hasImages && !move(images, [home URLByAppendingPathComponent:target.stringByDeletingPathExtension isDirectory:YES], error)) return nil;
    if (!move(file, [home URLByAppendingPathComponent:target], error)) return nil;
    if ([installed containsObject:target]) return nil; // the same shader again
    [installed addObject:target];
    if (shader.spot == SGShaderPortSpotLyrics) pack.lyrics++;
    else if (shader.spot == SGShaderPortSpotLockScreen) pack.lockScreen++;
    else pack.player++;
    return nil;
}

static NSString *const kNoRoom = @"no space left on the disk";

// room: how much the pack may unpack to. stop: why the import ended early, without the name of a file, for the log.
static CloverPack *importPack(NSData *zip, unsigned long long room, NSString **problem, NSString **stop) {
    NSMutableDictionary<NSString *, Read> *packages = [NSMutableDictionary dictionary], *resources = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *tooLarge = [NSMutableArray array];
    __block unsigned long long total = 0, source = 0;
    BOOL whole = CloverZipEntries(zip, ^(NSString *name, NSUInteger size, Read read) {
        if (!size || hidden(name)) return;
        BOOL package = isPackage(name);
        if (size > (package ? kPackageLimit : kResourceLimit)) {
            if (package) [tooLarge addObject:name];
            return;
        }
        total += size;
        if (package) source += size;
        (package ? packages : resources)[name] = [read copy];
    });
    *stop = !whole ? @"The ZIP is damaged. Download it again." :
        total > kPackLimit ? @"The pack is larger than 512 MB unpacked." :
        source > kSourceLimit ? @"The pack has more than 64 MB of shaders." : total > room ? kNoRoom : nil;
    if (*stop) { *problem = *stop; return nil; }

    NSURL *root = [NSURL fileURLWithPath:SGShaderPortImportDir() isDirectory:YES];
    NSURL *stage = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    CloverPack *pack = [CloverPack new];
    for (NSURL *file in [NSFileManager.defaultManager enumeratorAtURL:root includingPropertiesForKeys:nil options:0 errorHandler:nil])
        if ([file.pathExtension.lowercaseString isEqual:@"json"]) pack.source += fileSize(file);
    NSMutableSet<NSString *> *installed = [NSMutableSet set];
    NSString *stopped = nil, *full = nil;
    void (^fail)(NSString *, NSString *) = ^(NSString *name, NSString *why) {
        pack.failed++;
        if (!pack.problem) pack.problem = [NSString stringWithFormat:@"%@: %@", name.lastPathComponent.stringByDeletingPathExtension, why];
    };
    for (NSString *name in tooLarge) fail(name, @"larger than 8 MB.");
    for (NSString *name in [packages.allKeys sortedArrayUsingSelector:@selector(compare:)]) @autoreleasepool {
        NSData *data = packages[name]();
        NSError *writing = nil;
        NSString *why = data ? install(name, data, resources, stage, root, pack, installed, &writing) : @"damaged in the ZIP.";
        if (pack.written > kPackLimit) { stopped = @"The import stopped: the images are larger than 512 MB."; break; }
        if (pack.source > kSourceLimit) {
            stopped = @"The import stopped: all imported shaders together are larger than 64 MB. Delete some in the Files app.";
            break;
        }
        if (writing.code == NSFileWriteOutOfSpaceError) { stopped = kNoRoom; full = writing.localizedDescription; break; }
        if (why || writing) fail(name, why ?: writing.localizedDescription);
    }
    if (!stopped) for (NSString *name in resources) @autoreleasepool {
        NSArray<NSString *> *parts = name.pathComponents;
        NSUInteger fonts = [parts indexOfObject:@"Fonts"];
        if (fonts == NSNotFound || ![@[@"ttf", @"otf", @"txt"] containsObject:name.pathExtension.lowercaseString]) continue;
        NSData *data = resources[name]();
        NSError *writing = nil;
        if (data) save(data, [root URLByAppendingPathComponent:
            [NSString pathWithComponents:[parts subarrayWithRange:NSMakeRange(fonts, parts.count - fonts)]]], &writing);
        if (writing.code == NSFileWriteOutOfSpaceError) { stopped = kNoRoom; full = writing.localizedDescription; break; }
        if (writing && !pack.problem)
            pack.problem = [NSString stringWithFormat:@"%@: %@", name.lastPathComponent, writing.localizedDescription];
    }
    [NSFileManager.defaultManager removeItemAtURL:stage error:nil];
    if (stopped) pack.problem = full ?: stopped;
    *stop = stopped;
    if (pack.player + pack.lyrics + pack.lockScreen) return pack;
    *problem = pack.problem ?: @"The ZIP has no shaders in it.";
    return nil;
}

CloverPack *CloverInstallPack(NSData *zip, NSString **problem) {
    NSString *stop = nil;
    @synchronized (CloverPack.class) { return importPack(zip, ULLONG_MAX, problem, &stop); }
}

// Not under "spotifyglass.": it says what this install has done, so it is not for a settings file, and a reset would
// bring deleted shaders back.
static NSString *const kBundledPack = @"clover.bundledPack";

void CloverInstallBundledPack(void) {
    NSURL *folder = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"CloverPack" isDirectory:YES];
    NSURL *file = [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil
        options:NSDirectoryEnumerationSkipsHiddenFiles error:nil].firstObject;
    if (!file) return;
    NSString *digest = file.lastPathComponent.stringByDeletingPathExtension;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    @synchronized (CloverPack.class) {
        if ([[defaults stringForKey:kBundledPack] isEqual:digest]) return;
        // Asked first: a pack that fills the disk and is tried again at each start would fill it each time.
        NSNumber *room = nil;
        [[NSURL fileURLWithPath:SGShaderPortImportDir() isDirectory:YES] getResourceValue:&room
            forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil];
        NSString *problem = nil, *stop = nil;
        CloverPack *pack = importPack([NSData dataWithContentsOfURL:file options:NSDataReadingMappedAlways error:nil],
                                      room.unsignedLongLongValue, &problem, &stop);
        SGLog(@"shader port: the app's own pack brought %lu shaders, %lu left out. %@",
              (unsigned long)(pack.player + pack.lyrics + pack.lockScreen), (unsigned long)pack.failed, stop ?: @"");
        // After the import, so one that Spotify was closed in starts again, and so does one without room.
        if (stop != kNoRoom) [defaults setObject:digest forKey:kBundledPack];
    }
}
