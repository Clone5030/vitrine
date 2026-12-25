// The library loads bundled shaders and local imports.
// Plain Foundation; no Metal here, so the settings page can list files the engine never compiled.
#import "SGShaderPort.h"
#import <CommonCrypto/CommonDigest.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#ifdef SG_SHADER_COMPANION
#import "Pack.h"
#endif

@implementation SGPortShaderParam
@end
@implementation SGPortShader
@end
@implementation SGShaderPortFeed
@end

static NSArray<SGPortShader *> *sg_library; // main thread only, nil until the files were read
static atomic_ulong sg_imports;
NSUInteger SGShaderPortImports(void) { return atomic_load(&sg_imports); }
NSNotificationName const SGShaderPortDidChangeNotification = @"SGShaderPortDidChange";
NSNotificationName const SGShaderPortPaletteReadyNotification = @"SGShaderPortPaletteReady";
NSNotificationName const SGShaderPortArtworkReadyNotification = @"SGShaderPortArtworkReady";

BOOL SGShaderPortOn(void) {
    return SGFlag(SGKeyShaderPort, NO);
}

SGPortShader *SGShaderPortLockPick(void) {
    if (@available(iOS 26.0, *))
        return SGShaderPortOn() ? SGShaderPortPick(SGShaderPortSpotLockScreen) : nil;
    return nil;
}

NSString *SGPortCardDigest(NSData *data) {
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *result = [NSMutableString stringWithCapacity:2 * sizeof(digest)];
    for (NSUInteger i = 0; i < sizeof(digest); i++) [result appendFormat:@"%02x", digest[i]];
    return result;
}

BOOL SGPortUsesWebLayout(SGPortShader *pick) {
    return pick.webLayoutPreference.length && SGFlag(pick.webLayoutPreference, NO);
}

void SGShaderPortChanged(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGShaderPortDidChangeNotification object:nil];
}

NSString *SGShaderPortImportDir(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        dir = [documents.firstObject stringByAppendingPathComponent:@"ChromaShaders"];
    });
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&error])
        SGLog(@"shader port: cannot create import folder: %@ %ld", error.domain, (long)error.code);
    return dir;
}

static SGShaderPortSpot spotOfFolder(NSString *folder) {
    if ([folder isEqualToString:@"Player"]) return SGShaderPortSpotPlayer;
    if ([folder isEqualToString:@"TabBar"]) return SGShaderPortSpotTabBar;
    if ([folder isEqualToString:@"Lyrics"]) return SGShaderPortSpotLyrics;
    if ([folder isEqualToString:@"LockScreen"]) return SGShaderPortSpotLockScreen;
    return SGShaderPortSpotPlayer;
}

// A number out of the sidecar's dict, tolerating NSNumbers and strings alike.
static float sidecarFloat(NSDictionary *dict, NSString *key, float fallback) {
    id value = dict[key];
    return [value respondsToSelector:@selector(doubleValue)] ? (float)[value doubleValue] : fallback;
}

// The sidecar's params, read tolerantly: anything that is not a dict with an id is skipped.
static NSArray<SGPortShaderParam *> *paramsFromArray(NSArray *array) {
    NSMutableArray<SGPortShaderParam *> *params = [NSMutableArray array];
    NSUInteger next = 0;
    for (NSDictionary *dict in array) {
        if (![dict isKindOfClass:[NSDictionary class]]) continue;
        NSString *identifier = [dict[@"id"] ?: dict[@"identifier"] description];
        if (identifier.length == 0) continue;
        SGPortShaderParam *param = [[SGPortShaderParam alloc] init];
        param.identifier = identifier;
        param.label = [dict[@"label"] description] ?: identifier;
        param.slot = [dict[@"slot"] respondsToSelector:@selector(integerValue)] ? [dict[@"slot"] integerValue] : next;
        param.color = [dict[@"type"] isEqual:@"color"];
        param.toggle = [dict[@"type"] isEqual:@"toggle"];
        if (param.slot > (param.color ? 29 : 31)) continue;
        next = param.slot + (param.color ? 3 : 1);
        param.minimum = sidecarFloat(dict, @"min", sidecarFloat(dict, @"minimum", 0));
        param.maximum = sidecarFloat(dict, @"max", sidecarFloat(dict, @"maximum", 1));
        param.step = sidecarFloat(dict, @"step", 0.01);
        param.value = sidecarFloat(dict, @"default", sidecarFloat(dict, @"defaultValue", (param.minimum + param.maximum) / 2));
        if (param.color) {
            unsigned rgb = 0;
            NSString *hex = [[dict[@"default"] description] stringByReplacingOccurrencesOfString:@"#" withString:@""];
            if (hex.length == 6) [[NSScanner scannerWithString:hex] scanHexInt:&rgb];
            param.value = rgb;
            param.maximum = 0xffffff;
        }
        NSArray *options = dict[@"options"];
        if ([options isKindOfClass:[NSArray class]]) {
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            for (id option in options) [names addObject:[option description]];
            param.options = names;
            if (names.count) param.maximum = names.count-1;
            if ([dict[@"default"] isKindOfClass:NSString.class] && [names containsObject:dict[@"default"]])
                param.value = [names indexOfObject:dict[@"default"]];
            if (!dict[@"default"] && !dict[@"defaultValue"]) param.value = param.minimum;
        }
        param.initial = param.value;
        [params addObject:param];
    }
    return params;
}

SGPortShader *SGShaderPortRead(NSURL *url, SGShaderPortSpot folderSpot) {
    NSError *error = nil;
    BOOL package = [url.pathExtension.lowercaseString isEqual:@"json"];
    NSString *source = package ? nil : [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error];
    NSString *stem = url.lastPathComponent.stringByDeletingPathExtension;
    if (!package && source.length == 0) {
        SGPortShader *broken = [[SGPortShader alloc] init];
        broken.identifier = stem;
        broken.name = stem;
        broken.spot = folderSpot;
        broken.problem = error.localizedDescription ?: @"The file could not be read.";
        return broken;
    }

    SGPortShader *shader = [[SGPortShader alloc] init];
    shader.identifier = stem;
    shader.name = stem;
    shader.spot = folderSpot;
    shader.source = source;

    // The sidecar, next to the file: <stem>.json. It is JSON, so it has to go through
    // NSJSONSerialization — dictionaryWithContentsOfURL: is a property-list reader and returns nil.
    NSURL *sidecar = [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:[stem stringByAppendingString:@".json"]];
    NSDictionary *meta = nil;
    NSData *metaData = [NSData dataWithContentsOfURL:package ? url : sidecar];
    if (metaData) {
        id parsed = [NSJSONSerialization JSONObjectWithData:metaData options:0 error:NULL];
        if ([parsed isKindOfClass:[NSDictionary class]]) meta = parsed;
        else shader.problem = @"Invalid JSON sidecar.";
    }
    NSDictionary *body = [meta[@"shader"] isKindOfClass:NSDictionary.class] ? meta[@"shader"] : meta;
    if (package) {
        NSDictionary *style = meta[@"style"];
        if ([style isKindOfClass:NSDictionary.class]) {
            shader.spot = SGShaderPortSpotLockScreen;
            if (![style[@"engine"] isEqual:@1] || ![style[@"id"] isKindOfClass:NSString.class] || ![style[@"id"] length] ||
                ![style[@"css"] isKindOfClass:NSString.class] || ![style[@"css"] length] ||
                [style[@"css"] containsString:@"<"] || [style[@"css"] length] > 131072 ||
                ([style[@"template"] isKindOfClass:NSString.class] && [style[@"template"] length] > 32768)) {
                shader.problem = @"Invalid or unsupported Lock Screen style.";
                return shader;
            }
            shader.identifier = [@"style:" stringByAppendingString:style[@"id"]];
            shader.name = [style[@"name"] description] ?: stem;
            shader.lockStyle = style;
            // A new file may reuse a style ID. Key WebKit opt-ins by content.
            shader.webLayoutPreference = [@"spotifyglass.shaderport.lockscreen.web."
                stringByAppendingString:SGPortCardDigest(metaData)];
            return shader;
        }
        if (![body[@"msl"] isKindOfClass:NSString.class]) {
            if (!meta || meta[@"shader"] || body[@"msl"] || body[@"manifest"]) {
                shader.problem = @"Invalid package or missing generated Metal source.";
                return shader;
            }
            return nil; // ordinary .metal sidecar
        }
        source = shader.source = body[@"msl"];
        shader.workshop = YES;
        if ([body[@"id"] isKindOfClass:NSString.class] && [body[@"id"] length])
            shader.identifier = [@"workshop:" stringByAppendingString:body[@"id"]];
        meta = [body[@"manifest"] isKindOfClass:NSDictionary.class] ? body[@"manifest"] : body;
        if ([body[@"name"] isKindOfClass:NSString.class]) shader.name = body[@"name"];
    }
    shader.manifest = meta;
    shader.scale = fminf(1, fmaxf(.2, sidecarFloat(meta, @"scale", 1)));
    shader.fps = fminf(120, fmaxf(1, sidecarFloat(meta, @"fps", 60)));
    shader.backgroundScale = fminf(1, fmaxf(.125, sidecarFloat(meta, @"backgroundScale", 1)));
    shader.linePass = [source containsString:@"chromaLineVertex"] && [source containsString:@"chromaLineFragment"];
    NSDictionary *passes = [body[@"passes"] isKindOfClass:NSDictionary.class] ? body[@"passes"] : nil;
    shader.backgroundPass = shader.linePass && sidecarFloat(passes, @"background", [source containsString:@"chromaBackgroundVertex"]) != 0;
    if (meta) {
        NSString *name = [meta[@"name"] description];
        if (name.length) shader.name = name;
        NSString *kind = [[meta[@"kind"] description] lowercaseString];
        if ([kind isEqualToString:@"player"]) shader.spot = SGShaderPortSpotPlayer;
        else if ([kind isEqual:@"bar"] || [kind isEqualToString:@"tabbar"] || [kind isEqualToString:@"tab_bar"]) shader.spot = SGShaderPortSpotTabBar;
        else if ([kind isEqualToString:@"lyrics"] || [kind isEqualToString:@"lyric"]) shader.spot = SGShaderPortSpotLyrics;
        else if ([kind isEqualToString:@"lockscreen"] || [kind isEqualToString:@"lock_screen"]) shader.spot = SGShaderPortSpotLockScreen;
        else if (kind.length) shader.problem = @"Unknown shader kind.";
        id params = meta[@"params"];
        if ([params isKindOfClass:[NSArray class]]) shader.params = paramsFromArray(params);
    }
    if (shader.linePass) shader.spot = SGShaderPortSpotLyrics;
    if (sidecarFloat(meta, @"contract", 1) != 1) shader.problem = @"Unsupported shader contract.";
    if ([meta[@"images"] isKindOfClass:NSArray.class]) {
        NSMutableDictionary *files = [NSMutableDictionary dictionary];
        NSMutableArray *missing = [NSMutableArray array];
        NSURL *folder = url.URLByDeletingLastPathComponent;
        for (NSDictionary *image in meta[@"images"]) {
            if (![image isKindOfClass:NSDictionary.class]) continue;
            NSString *file = image[@"file"];
            NSNumber *slot = image[@"slot"];
            if (![file isKindOfClass:NSString.class] || !file.length || ![file.lastPathComponent isEqual:file] ||
                [file hasPrefix:@"."] || ![slot isKindOfClass:NSNumber.class] || slot.unsignedIntegerValue >= 4) {
                shader.problem = @"Invalid image slot or filename.";
                break;
            }
            NSString *packageID = [body[@"id"] description];
            if (![packageID.lastPathComponent isEqual:packageID] || [packageID hasPrefix:@"."]) packageID = stem;
            NSMutableArray *roots = [NSMutableArray arrayWithObject:folder];
            // The images that came with this shader in a pack, for a newer file of it imported by itself.
            if ([shader.identifier hasPrefix:@"workshop:"])
                [roots addObject:[[NSURL fileURLWithPath:SGShaderPortImportDir() isDirectory:YES] URLByAppendingPathComponent:
                    [@"CloverPackages" stringByAppendingPathComponent:SGShaderPortFileName(shader, @"x.json").stringByDeletingPathExtension]]];
#if TARGET_OS_IOS
            [roots addObject:[NSURL fileURLWithPath:[SGShaderPortImportDir() stringByAppendingPathComponent:@"Player"]]];
#endif
            for (NSURL *base in roots) {
                for (NSString *dir in @[packageID,stem,@""]) {
                    NSURL *candidate = [[base URLByAppendingPathComponent:dir] URLByAppendingPathComponent:file];
                    if ([candidate checkResourceIsReachableAndReturnError:nil]) { files[slot] = candidate; break; }
                }
                if (files[slot]) break;
            }
            if (!files[slot]) [missing addObject:file];
        }
        shader.imageFiles = files;
        if (missing.count) shader.problem = [@"Missing images: " stringByAppendingString:[missing componentsJoinedByString:@", "]];
    }
    for (SGPortShaderParam *p in shader.params) {
        p.preference = [NSString stringWithFormat:@"spotifyglass.shaderport.param.%ld.%@.%@", (long)shader.spot, shader.identifier, p.identifier];
    }

    // A shader with no entry point is kept but marked, so the picker can say why it will not run.
    if (![source containsString:@"fragment"]) shader.problem = @"No fragment function in the file.";
    else if (![source containsString:@"vertex"]) shader.problem = @"No vertex function in the file (the shader must bring its own).";
    return shader;
}

// A visible, six-second loop in each picker, even on a fresh install with no Documents yet.
// The same source tests the clock and reflected aspect on a phone, bar or 3:4 movie.
static SGPortShader *prism(SGShaderPortSpot spot) {
    SGPortShader *shader = [SGPortShader new];
    shader.name = @"Prism (built-in)";
    shader.builtInPrism = YES;
    shader.fps = 30;
    shader.scale = .75;
    shader.identifier = @"builtin:prism";
    shader.spot = spot;
    shader.source =
        @"#include <metal_stdlib>\n"
         "using namespace metal;\n"
         "struct Uniforms { float time, aspect, bass; };\n"
         "struct Out { float4 position [[position]]; float2 uv; };\n"
         "vertex Out port_vertex(uint i [[vertex_id]]) {\n"
         "    float2 p = float2((i << 1) & 2, i & 2);\n"
         "    return { float4(p * 2 - 1, 0, 1), p };\n"
         "}\n"
         "fragment float4 port_fragment(Out in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {\n"
         "    float t = u.time * 1.04719755;\n"
         "    float x = in.uv.x * clamp(u.aspect, 0.8, 2.0);\n"
         "    float wave = 0.5 + 0.25 * sin(4*x + t) + 0.12 * cos(7*x - t);\n"
         "    float glow = exp(-5.0 * abs(in.uv.y - wave));\n"
         "    float3 ink = mix(float3(0.06,0.82,1), float3(0.92,0.12,0.85), 0.5 + 0.5*cos(3*x-t));\n"
         "    return float4(ink * (0.12 + glow * (0.42 + u.bass * 0.12)), 0.72);\n"
         "}\n";
    return shader;
}

static SGPortShader *lyricsCard(void) {
    SGPortShader *card = [SGPortShader new];
    card.name = @"Synced lyrics (built-in)";
    card.identifier = @"builtin:lyrics";
    card.spot = SGShaderPortSpotLockScreen;
    card.lockStyle = @{};
    return card;
}

NSString *SGShaderPortLogName(SGPortShader *shader) {
    return [shader.identifier hasPrefix:@"builtin:"] ? shader.identifier : @"an imported shader";
}

NSString *SGShaderPortLogProblem(NSString *problem) {
    return [problem hasPrefix:@"Cannot decode "] ? @"one of its images cannot be decoded" : problem;
}

static NSArray<NSURL *> *contents(NSURL *folder) {
    NSError *error = nil;
    NSArray *items = [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil
        options:NSDirectoryEnumerationSkipsHiddenFiles error:&error];
    if (!items) SGLog(@"shader port: cannot scan a shader folder: %@ %ld", error.domain, (long)error.code);
    return items;
}

static void collect(NSURL *folder, BOOL root, NSMutableDictionary *byID) {
    if (!folder || ![NSFileManager.defaultManager fileExistsAtPath:folder.path]) return;
    for (NSURL *item in [contents(folder) sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [a.lastPathComponent compare:b.lastPathComponent];
    }]) @autoreleasepool {
        if (item.hasDirectoryPath) {
            if (root && ![item.lastPathComponent isEqual:@"Fonts"]) collect(item, NO, byID);
            continue;
        }
        NSString *ext = item.pathExtension.lowercaseString;
        if (![ext isEqual:@"metal"] && ![ext isEqual:@"json"]) continue;
        if ([ext isEqual:@"json"] && [NSFileManager.defaultManager fileExistsAtPath:
            [item.URLByDeletingPathExtension URLByAppendingPathExtension:@"metal"].path]) continue;
        SGPortShader *shader = SGShaderPortRead(item, root ? SGShaderPortSpotPlayer : spotOfFolder(folder.lastPathComponent));
        if (shader) byID[[NSString stringWithFormat:@"%ld:%@", (long)shader.spot, shader.identifier]] = shader;
    }
}

static NSArray<SGPortShader *> *scan(void) {
    NSMutableDictionary *byID = [NSMutableDictionary dictionary];
    NSString *dir = SGShaderPortImportDir();
    collect([NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"ChromaShaders"], YES, byID);
    collect([NSURL fileURLWithPath:dir], YES, byID); // local updates win, even with a renamed file
    NSMutableArray<SGPortShader *> *library = [byID.allValues mutableCopy];
    [library sortUsingComparator:^NSComparisonResult(SGPortShader *a, SGPortShader *b) {
        return [a.name localizedStandardCompare:b.name];
    }];
    SGLog(@"shader port: %lu imported in %@", (unsigned long)library.count, dir);
    return [@[prism(SGShaderPortSpotPlayer), prism(SGShaderPortSpotTabBar),
                    prism(SGShaderPortSpotLyrics), prism(SGShaderPortSpotLockScreen), lyricsCard()] arrayByAddingObjectsFromArray:library];
}

// A slider can move while the files are read, so the saved values are taken when the library changes.
static void takeSavedValues(NSArray<SGPortShader *> *library) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    for (SGPortShader *shader in library) for (SGPortShaderParam *p in shader.params) {
        NSNumber *saved = [defaults objectForKey:p.preference];
        if ([saved isKindOfClass:NSNumber.class]) p.value = fminf(p.maximum, fmaxf(p.minimum, saved.floatValue));
    }
}

void SGShaderPortReloadLibraryFromWorker(void) {
    // One reading at a time, so an older one cannot replace a newer one.
    static dispatch_queue_t reading;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ reading = dispatch_queue_create("shaders.library", DISPATCH_QUEUE_SERIAL); });
    dispatch_sync(reading, ^{ @autoreleasepool {
#ifdef SG_SHADER_COMPANION
        CloverInstallBundledPack();
#endif
        NSArray<SGPortShader *> *library = scan();
        dispatch_sync(dispatch_get_main_queue(), ^{
            takeSavedValues(library);
            sg_library = library;
            atomic_fetch_add(&sg_imports, 1);
            SGShaderPortChanged();
        });
    }});
}

void SGShaderPortPreloadLibrary(void) {
    static BOOL started;
    if (started || sg_library) return;
    started = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ SGShaderPortReloadLibraryFromWorker(); });
}

NSString *SGShaderPortFileName(SGPortShader *shader, NSString *original) {
    // Workshop downloads often share a filename (e.g. shader.json).
    if (![shader.identifier hasPrefix:@"workshop:"] && !shader.lockStyle) return original;
    NSString *digest = SGPortCardDigest([shader.identifier dataUsingEncoding:NSUTF8StringEncoding]);
    return [NSString stringWithFormat:@"%ld-%@.%@", (long)shader.spot, [digest substringToIndex:32], original.pathExtension.lowercaseString];
}

NSArray<NSURL *> *SGShaderPortFontFolders(void) {
    return @[[[NSURL fileURLWithPath:SGShaderPortImportDir() isDirectory:YES] URLByAppendingPathComponent:@"Fonts" isDirectory:YES],
             [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"ChromaShaders/Fonts" isDirectory:YES]];
}

NSArray<SGPortShader *> *SGShaderPortLibrary(void) {
    SGShaderPortPreloadLibrary();
    return sg_library ?: @[];
}

NSArray<SGPortShader *> *SGShaderPortShadersForSpot(SGShaderPortSpot spot) {
    return [SGShaderPortLibrary() filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"spot == %ld AND problem == NIL", (long)spot]];
}

// The picks are read straight from the defaults each time: the settings page writes them live.
static NSString *pickKey(SGShaderPortSpot spot) {
    switch (spot) {
        case SGShaderPortSpotPlayer: return SGKeyShaderPortPlayer;
        case SGShaderPortSpotTabBar: return SGKeyShaderPortTabBar;
        case SGShaderPortSpotLyrics: return SGKeyShaderPortLyrics;
        case SGShaderPortSpotLockScreen: return SGKeyShaderPortLockScreen;
    }
}

NSString *SGShaderPortPickIdentifier(SGShaderPortSpot spot) {
    NSString *picked = SGString(pickKey(spot));
    return picked.length ? picked : @"off";
}

SGPortShader *SGShaderPortPick(SGShaderPortSpot spot) {
    NSString *picked = SGShaderPortPickIdentifier(spot);
    if ([picked isEqualToString:@"off"]) return nil;
    for (SGPortShader *shader in SGShaderPortLibrary())
        if (shader.spot == spot && !shader.problem && [shader.identifier isEqualToString:picked]) return shader;
    return nil;
}

NSString *SGShaderPortPickName(SGShaderPortSpot spot) {
    NSString *picked = SGShaderPortPickIdentifier(spot);
    if ([picked isEqualToString:@"off"]) return @"Off";
    for (SGPortShader *shader in SGShaderPortLibrary())
        if (shader.spot == spot && [shader.identifier isEqualToString:picked]) return shader.name;
    if (!sg_library) return @"";
    return [picked stringByAppendingString:@" (missing)"];
}

void SGShaderPortSetPick(SGShaderPortSpot spot, NSString *identifier) {
    if (![SGShaderPortPickIdentifier(spot) isEqual:(identifier.length ? identifier : @"off")]) {
        NSString *key = pickKey(spot);
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        if (identifier.length) [defaults setObject:identifier forKey:key];
        else [defaults removeObjectForKey:key];
        SGPrefsChanged();
    }
    // Retapping a selection can also repair a host that missed a previous layout.
    [NSNotificationCenter.defaultCenter postNotificationName:SGShaderPortDidChangeNotification object:@(spot)];
}
