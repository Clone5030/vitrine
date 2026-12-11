// AutoEq's headphone corrections, read straight from its public repository: github.com/jaakkopasanen/AutoEq,
// MIT License, Copyright (c) 2018-2022 Jaakko Pasanen. Nothing of it ships in the mod; results/INDEX.md and
// the chosen headphone's GraphicEQ file are downloaded when asked for.
//
// INDEX.md, as of October 2026, is a heading and a note, then one line per result:
//     - [1MORE Quad Driver](./crinacle/711%20in-ear/1MORE%20Quad%20Driver) by crinacle on 711
// and the folder holds "<folder's last part> GraphicEQ.txt", one "GraphicEQ: 20 -0.2; 21 -0.2; ..." line.
// The file is named after the folder, not the name in brackets: the name can carry a target the folder
// does not.
#import "Core/SGLog.h"
#import <stdatomic.h>
#import "AudioEffects.h"
#import "AudioEffectsApply.h"
#import "AudioEffectsPresets.h"

static NSString *const kResults = @"https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/";
static const NSTimeInterval kIndexLife = 30 * 24 * 3600;

@implementation SGAutoEqHeadphone
@end

NSArray<SGAutoEqHeadphone *> *SGAutoEqParseIndex(NSString *markdown) {
    NSMutableArray<SGAutoEqHeadphone *> *headphones = [NSMutableArray array];
    [markdown enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        if (![line hasPrefix:@"- ["]) return;
        // The last "](./" and the last ") by ": names hold brackets and folders parentheses.
        NSRange link = [line rangeOfString:@"](./" options:NSBackwardsSearch];
        NSRange by = [line rangeOfString:@") by " options:NSBackwardsSearch];
        if (link.location == NSNotFound || by.location == NSNotFound || by.location <= NSMaxRange(link)) return;
        SGAutoEqHeadphone *headphone = [SGAutoEqHeadphone new];
        headphone.name = [line substringWithRange:NSMakeRange(3, link.location - 3)];
        headphone.path = [line substringWithRange:NSMakeRange(NSMaxRange(link), by.location - NSMaxRange(link))];
        headphone.source = [line substringFromIndex:NSMaxRange(by)];
        if (headphone.name.length && headphone.path.length) [headphones addObject:headphone];
    }];
    return headphones;
}

// Decoded and encoded again: INDEX.md leaves some characters raw ("$", "&", parentheses) that a URL may not.
NSURL *SGAutoEqGraphicEqURL(NSString *path) {
    NSString *folder = path.stringByRemovingPercentEncoding ?: path;
    NSString *file = [NSString stringWithFormat:@"%@/%@ GraphicEQ.txt", folder, folder.lastPathComponent];
    NSString *encoded = [file stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    return encoded ? [NSURL URLWithString:[kResults stringByAppendingString:encoded]] : nil;
}

NSString *SGAutoEqNameOf(NSString *path) {
    NSString *folder = path.stringByRemovingPercentEncoding ?: path;
    return folder.lastPathComponent;
}

NSArray<SGAutoEqHeadphone *> *SGAutoEqSearch(NSArray<SGAutoEqHeadphone *> *all, NSString *query) {
    NSStringCompareOptions loose = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    NSArray<NSString *> *words = [query componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    words = [words filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    if (!words.count) return all;
    NSMutableArray<SGAutoEqHeadphone *> *found = [NSMutableArray array];
    for (SGAutoEqHeadphone *headphone in all) {
        NSString *text = [NSString stringWithFormat:@"%@ %@", headphone.name, headphone.source];
        BOOL match = YES;
        for (NSString *word in words) match = match && [text rangeOfString:word options:loose].location != NSNotFound;
        if (match) [found addObject:headphone];
    }
    return found;
}

#pragma mark - downloads

static NSURL *cachedIndex(void) {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *folder = [caches URLByAppendingPathComponent:@"Vitrine/AutoEq" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return [folder URLByAppendingPathComponent:@"INDEX.md"];
}

// The body of a 200 answer as text, or nil and why not. `done` on URLSession's queue, not the main one.
static void fetchText(NSURL *url, void (^done)(NSString *text, NSString *error)) {
    NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        NSString *text = status == 200 && data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        NSString *why = text ? nil : error ? error.localizedDescription : [NSString stringWithFormat:@"GitHub answered %ld", (long)status];
        if (why) SGLog(@"autoeq: %@ failed (%@)", url.path, why);
        done(text, why);
    }] resume];
}

void SGAutoEqLoadIndex(BOOL refresh, void (^done)(NSArray<SGAutoEqHeadphone *> *, NSString *)) {
    NSURL *cache = cachedIndex();
    NSDate *saved = [NSFileManager.defaultManager attributesOfItemAtPath:cache.path error:nil].fileModificationDate;
    void (^fromCache)(NSString *) = ^(NSString *why) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *text = [NSString stringWithContentsOfURL:cache encoding:NSUTF8StringEncoding error:nil];
            NSArray<SGAutoEqHeadphone *> *headphones = text ? SGAutoEqParseIndex(text) : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                // A failed refresh still says so over the saved list.
                done(headphones.count ? headphones : nil, why ?: (headphones.count ? nil : @"The saved list could not be read"));
            });
        });
    };
    if (saved && !refresh && -saved.timeIntervalSinceNow < kIndexLife) {
        fromCache(nil);
        return;
    }
    // Its 8850 lines are read and saved off the main thread, which has only the answer.
    fetchText([NSURL URLWithString:[kResults stringByAppendingString:@"INDEX.md"]], ^(NSString *text, NSString *error) {
        // A page that answers but holds no headphones is not kept over a good copy.
        NSArray<SGAutoEqHeadphone *> *headphones = text ? SGAutoEqParseIndex(text) : nil;
        if (!headphones.count) {
            fromCache(error ?: @"AutoEq's list has no headphones in it");
            return;
        }
        [text writeToURL:cache atomically:YES encoding:NSUTF8StringEncoding error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{ done(headphones, nil); });
    });
}

#pragma mark - a correction per output

static NSString *sg_outputUID, *sg_outputName;

static NSDictionary<NSString *, NSDictionary *> *outputs(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyDSPOutputs];
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

static void setOutput(NSString *uid, NSDictionary *entry) {
    NSMutableDictionary *all = [outputs() mutableCopy];
    all[uid] = entry;
    [NSUserDefaults.standardUserDefaults setObject:all forKey:SGKeyDSPOutputs];
}

static NSString *followed(void) {
    return [NSUserDefaults.standardUserDefaults stringForKey:SGKeyDSPOutputFollowed] ?: @"";
}

static void setFollowed(NSString *uid) {
    [NSUserDefaults.standardUserDefaults setObject:uid ?: @"" forKey:SGKeyDSPOutputFollowed];
}

static void changed(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGAutoEqOutputsChangedNotification object:nil];
}

// A headphone's correction is what the Graphic EQ plays, rather than nothing or the user's own curve.
static BOOL correctionInUse(void) {
    return SGDSPSwitch(SGKeyDSPGraphicEq) && SGDSPString(SGKeyDSPGraphicEqHeadphone).length;
}

static void takeOff(void) {
    if (!correctionInUse()) return;
    SGDSPSetString(SGKeyDSPGraphicEqHeadphone, @"");
    SGDSPSetSwitch(SGKeyDSPGraphicEq, NO);
}

// The output playing now remembers what the Graphic EQ plays, when it is remembered.
static void rememberPick(void) {
    if (!sg_outputUID.length || !outputs()[sg_outputUID]) return;
    BOOL on = correctionInUse();
    setOutput(sg_outputUID, @{@"name": sg_outputName ?: sg_outputUID, @"path": on ? SGDSPString(SGKeyDSPGraphicEqHeadphone) : @"",
                              @"nodes": on ? SGDSPString(SGKeyDSPGraphicEqNodes) : @""});
    setFollowed(sg_outputUID);
    changed();
}

BOOL SGAutoEqApplyText(NSString *path, NSString *text) {
    NSString *line = SGDSPGraphicEqLine(text);
    if (!line || !path.length) return NO;
    SGDSPSetString(SGKeyDSPGraphicEqNodes, line);
    SGDSPSetString(SGKeyDSPGraphicEqHeadphone, path);
    SGDSPSetSwitch(SGKeyDSPGraphicEq, YES);
    // The correction is meant to be heard: the master switch, off until asked for, comes on with it.
    if (!SGDSPSwitch(SGKeyDSP)) SGDSPSetSwitch(SGKeyDSP, YES);
    rememberPick();
    return YES;
}

void SGAutoEqTakeOff(void) {
    takeOff();
    rememberPick();
}

// What the engine's queue reads: sg_outputUID is the main thread's, so the balance is copied out of it here.
static _Atomic NSInteger sg_balance;

static void publishBalance(void) {
    id all = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyDSPBalance];
    id value = [all isKindOfClass:NSDictionary.class] && sg_outputUID ? all[sg_outputUID] : nil;
    atomic_store(&sg_balance, [value isKindOfClass:NSNumber.class] ? MAX(-100, MIN(100, [value integerValue])) : 0);
    SGDSPApply(SGKeyDSPBalance);
}

// What is remembered for the output goes on: its correction, or none. NO when nothing is remembered for it.
static BOOL applyRemembered(NSString *uid) {
    NSDictionary *entry = outputs()[uid];
    if (!entry) return NO;
    if (![entry[@"name"] isEqual:sg_outputName]) {
        NSMutableDictionary *renamed = [entry mutableCopy];
        renamed[@"name"] = sg_outputName;
        setOutput(uid, renamed);
    }
    NSString *path = entry[@"path"], *nodes = entry[@"nodes"];
    if (path.length && nodes.length) {
        SGDSPSetString(SGKeyDSPGraphicEqNodes, nodes);
        SGDSPSetString(SGKeyDSPGraphicEqHeadphone, path);
        SGDSPSetSwitch(SGKeyDSPGraphicEq, YES);
        SGLog(@"autoeq: %@ connected, its correction %@ on%@", sg_outputName, SGAutoEqNameOf(path), SGDSPSwitch(SGKeyDSP) ? @"" : @" (Audio effects are off)");
    } else {
        takeOff();
        SGLog(@"autoeq: %@ connected, None remembered for it", sg_outputName);
    }
    setFollowed(uid);
    return YES;
}

// Loads one of the user's presets, or the built-in one of that name. The loaders turn the master switch on; an
// output's preset never does, so it goes back to what it was. What it replaces is saved first as Before
// presets, as the Presets page saves it, so a load can be undone from there.
// YES when it was the user's, which holds a Graphic EQ of its own.
static BOOL loadPreset(NSString *name) {
    SGDSPSaveUserPreset(SGDSPBeforePresets);
    BOOL on = SGDSPSwitch(SGKeyDSP);
    BOOL own = SGDSPLoadUserPreset(name);
    NSUInteger index = own ? NSNotFound : [SGDSPBuiltInPresetNames() indexOfObject:name];
    if (index != NSNotFound) SGDSPLoadBuiltInPreset((NSInteger)index);
    if (!on) SGDSPSetSwitch(SGKeyDSP, NO);
    return own;
}

static NSDictionary *outputPresets(void) {
    id all = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyDSPOutputPresets];
    return [all isKindOfClass:NSDictionary.class] ? all : @{};
}

// The preset kept for the output, or nil, also when its name is no longer a preset.
static NSString *outputPreset(NSString *uid) {
    NSString *name = uid ? outputPresets()[uid] : nil;
    if ([name isEqual:SGDSPBeforePresets]) return nil;   // rewritten by the Presets page, never offered
    return [SGDSPUserPresetNames() containsObject:name] || [SGDSPBuiltInPresetNames() containsObject:name] ? name : nil;
}

static void setOutputPreset(NSString *uid, NSString *name) {
    NSMutableDictionary *all = [outputPresets() mutableCopy];
    all[uid] = name;   // nil removes it
    [NSUserDefaults.standardUserDefaults setObject:all forKey:SGKeyDSPOutputPresets];
}

NSString *SGAutoEqOutputPreset(void) {
    return outputPreset(sg_outputUID);
}

void SGAutoEqSetOutputPreset(NSString *name) {
    // The output's own preset again: nothing to keep, and a load would undo the edits made since.
    if (!sg_outputUID.length || [name isEqual:outputPreset(sg_outputUID)]) return;
    setOutputPreset(sg_outputUID, name);
    if (!name) return;
    // As a move to this output would leave it: the preset, then what is remembered for the output.
    loadPreset(name);
    applyRemembered(sg_outputUID);
    changed();
}

void SGAutoEqOutputChanged(NSString *uid, NSString *name) {
    if (!uid.length || [uid isEqualToString:sg_outputUID]) return;
    sg_outputUID = [uid copy];
    sg_outputName = name.length ? [name copy] : sg_outputUID;
    // This output's balance goes to the engine, which ignores it while the effects are off.
    publishBalance();
    // The preset first: a correction remembered for this output then wins for the Graphic EQ. Not at a launch
    // on the output Spotify was last on: that is no move, and a load would undo what was changed since.
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    BOOL moved = ![uid isEqualToString:[store stringForKey:SGKeyDSPOutputLast]];
    if (moved) [store setObject:uid forKey:SGKeyDSPOutputLast];
    NSString *preset = moved ? outputPreset(uid) : nil;
    // An entry whose preset was deleted or renamed goes.
    if (!preset && outputPresets()[uid] && !outputPreset(uid)) setOutputPreset(uid, nil);
    // One of the user's presets holds a Graphic EQ of its own; a built-in one leaves the Graphic EQ as it is.
    BOOL own = NO;
    if (preset) {
        own = loadPreset(preset);
        SGLog(@"autoeq: %@ connected, its preset %@ loaded", sg_outputName, preset);
    }
    if (!applyRemembered(uid) && followed().length) {
        // The correction came on for another output; this one has none. One of the user's presets just loaded
        // replaced it, and its own Graphic EQ is not to be taken off.
        if (!own) {
            if (correctionInUse()) SGLog(@"autoeq: %@ connected, with no correction remembered: %@ off", sg_outputName, SGAutoEqNameOf(SGDSPString(SGKeyDSPGraphicEqHeadphone)));
            takeOff();
        }
        setFollowed(@"");
    }
    changed();
}

NSInteger SGAutoEqBalance(void) {
    return atomic_load(&sg_balance);
}

void SGAutoEqSetBalance(NSInteger percent) {
    if (!sg_outputUID.length) return;
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyDSPBalance];
    NSMutableDictionary *all = [stored isKindOfClass:NSDictionary.class] ? [stored mutableCopy] : [NSMutableDictionary dictionary];
    if (percent == 0) [all removeObjectForKey:sg_outputUID];
    else all[sg_outputUID] = @(MAX(-100, MIN(100, percent)));
    [NSUserDefaults.standardUserDefaults setObject:all forKey:SGKeyDSPBalance];
    publishBalance();
}

NSString *SGAutoEqOutputUID(void) {
    return sg_outputUID;
}

NSString *SGAutoEqOutputName(void) {
    return sg_outputName;
}

void SGAutoEqRememberOutput(BOOL remember) {
    if (!sg_outputUID.length) return;
    if (!remember) {
        SGAutoEqForgetOutput(sg_outputUID);
        return;
    }
    setOutput(sg_outputUID, @{@"name": sg_outputName, @"path": @"", @"nodes": @""});
    rememberPick();
}

BOOL SGAutoEqOutputRemembered(NSString *uid) {
    return uid.length && outputs()[uid] != nil;
}

// What plays stays: forgetting an output does not take its correction off now.
void SGAutoEqForgetOutput(NSString *uid) {
    if (!uid.length) return;
    NSMutableDictionary *all = [outputs() mutableCopy];
    [all removeObjectForKey:uid];
    [NSUserDefaults.standardUserDefaults setObject:all forKey:SGKeyDSPOutputs];
    if ([followed() isEqualToString:uid]) setFollowed(@"");
    changed();
}

NSArray<NSDictionary<NSString *, NSString *> *> *SGAutoEqRememberedOutputs(void) {
    NSMutableArray *list = [NSMutableArray array];
    [outputs() enumerateKeysAndObjectsUsingBlock:^(NSString *uid, NSDictionary *entry, BOOL *stop) {
        if (![entry isKindOfClass:NSDictionary.class]) return;
        [list addObject:@{@"uid": uid, @"name": entry[@"name"] ?: uid, @"path": entry[@"path"] ?: @""}];
    }];
    [list sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)]]];
    return list;
}

void SGAutoEqApply(SGAutoEqHeadphone *headphone, void (^done)(NSString *)) {
    NSURL *url = SGAutoEqGraphicEqURL(headphone.path);
    if (!url) {
        done(@"Its address could not be made");
        return;
    }
    fetchText(url, ^(NSString *text, NSString *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) done(error);
            else done(SGAutoEqApplyText(headphone.path, text) ? nil : @"The file is not a GraphicEQ line");
        });
    });
}
