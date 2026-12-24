// AutoEq's headphone corrections, read straight from its public repository: github.com/jaakkopasanen/AutoEq,
// MIT License, Copyright (c) 2018-2022 Jaakko Pasanen. Nothing of it ships in the mod; results/INDEX.md and
// the chosen headphone's GraphicEQ file are downloaded when asked for.
//
// INDEX.md, as of October 2026, is a heading and a note, then one line per result:
//     - [1MORE Quad Driver](./crinacle/711%20in-ear/1MORE%20Quad%20Driver) by crinacle on 711
// and the folder holds "<folder's last part> GraphicEQ.txt", one "GraphicEQ: 20 -0.2; 21 -0.2; ..." line.
// The file is named after the folder, not the name in brackets: the name can carry a target the folder
// does not.
#import "Core/SGLanguage.h"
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
        NSString *why = text ? nil : error ? error.localizedDescription : [NSString stringWithFormat:SGL(@"GitHub answered %ld"), (long)status];
        // The path names the user's headphones, so it stays out of the log.
        if (why) SGLog(@"autoeq: %@ failed (%@)", [url.pathExtension isEqualToString:@"md"] ? @"the list" : @"a headphone's file", why);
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
                done(headphones.count ? headphones : nil, why ?: (headphones.count ? nil : SGL(@"The saved list could not be read")));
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
            fromCache(error ?: SGL(@"AutoEq's list has no headphones in it"));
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

// What is remembered for the output, or nil.
static NSDictionary *entryOf(NSString *uid) {
    id entry = uid ? outputs()[uid] : nil;
    return [entry isKindOfClass:NSDictionary.class] ? entry : nil;
}

// A string of a stored dictionary, "" when it holds none.
static NSString *stringIn(NSDictionary *stored, NSString *key) {
    id value = stored[key];
    return [value isKindOfClass:NSString.class] ? value : @"";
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

static NSDictionary *graphicEq(void) {
    return @{@"nodes": SGDSPString(SGKeyDSPGraphicEqNodes) ?: @"", @"headphone": SGDSPString(SGKeyDSPGraphicEqHeadphone) ?: @"",
             @"on": @(SGDSPSwitch(SGKeyDSPGraphicEq))};
}

static void setGraphicEq(NSDictionary *wanted) {
    NSString *nodes = stringIn(wanted, @"nodes"), *headphone = stringIn(wanted, @"headphone");
    id on = wanted[@"on"];
    BOOL wantsOn = [on isKindOfClass:NSNumber.class] && [on boolValue];
    if (![SGDSPString(SGKeyDSPGraphicEqNodes) isEqualToString:nodes]) SGDSPSetString(SGKeyDSPGraphicEqNodes, nodes);
    if (![SGDSPString(SGKeyDSPGraphicEqHeadphone) isEqualToString:headphone]) SGDSPSetString(SGKeyDSPGraphicEqHeadphone, headphone);
    if (SGDSPSwitch(SGKeyDSPGraphicEq) != wantsOn) SGDSPSetSwitch(SGKeyDSPGraphicEq, wantsOn);
}

// Keeps the user's own Graphic EQ while the text there now stands in for it. nil keeps nothing.
static void keepOwn(NSDictionary *own) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    if (!own) {
        [store removeObjectForKey:SGKeyDSPOutputOwn];
        return;
    }
    NSMutableDictionary *kept = [own mutableCopy];
    kept[@"left"] = SGDSPString(SGKeyDSPGraphicEqNodes) ?: @"";
    [store setObject:kept forKey:SGKeyDSPOutputOwn];
}

// The user's own Graphic EQ that a correction replaced. nil when there is none, and once the text is another:
// the user changed it since, so what is there now is theirs.
static NSDictionary *keptOwn(void) {
    id kept = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyDSPOutputOwn];
    if (![kept isKindOfClass:NSDictionary.class] || ![SGDSPString(SGKeyDSPGraphicEqNodes) isEqualToString:stringIn(kept, @"left")]) return nil;
    NSMutableDictionary *own = [kept mutableCopy];
    [own removeObjectForKey:@"left"];
    return own;
}

// The Graphic EQ as the user has it without the correction that plays.
static NSDictionary *replacedGraphicEq(void) {
    NSDictionary *now = graphicEq(), *kept = keptOwn();
    if (kept) return kept;
    // A correction with nothing kept for it (an older version's pick): there is nothing to go back to, so it goes off.
    BOOL replaced = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyDSPOutputOwn] != nil;
    return !replaced && correctionInUse() ? @{@"nodes": now[@"nodes"], @"headphone": @"", @"on": @NO} : now;
}

// The same on a move between outputs, where a correction picked for no output in particular is the user's own.
// What that one replaced goes along as `under`.
static NSDictionary *ownGraphicEq(void) {
    if (followed().length) return replacedGraphicEq();
    NSMutableDictionary *now = [graphicEq() mutableCopy];
    now[@"under"] = keptOwn();
    return now;
}

// The output playing now remembers what the Graphic EQ plays, when it is remembered.
static void rememberPick(void) {
    if (!entryOf(sg_outputUID)) return;
    BOOL on = correctionInUse();
    setOutput(sg_outputUID, @{@"name": sg_outputName ?: sg_outputUID, @"path": on ? SGDSPString(SGKeyDSPGraphicEqHeadphone) : @"",
                              @"nodes": on ? SGDSPString(SGKeyDSPGraphicEqNodes) : @""});
    setFollowed(sg_outputUID);
    changed();
}

BOOL SGAutoEqApplyText(NSString *path, NSString *text) {
    NSString *line = SGDSPGraphicEqLine(text);
    if (!line || !path.length) return NO;
    NSDictionary *own = entryOf(sg_outputUID) ? ownGraphicEq() : replacedGraphicEq();
    SGDSPSetString(SGKeyDSPGraphicEqNodes, line);
    SGDSPSetString(SGKeyDSPGraphicEqHeadphone, path);
    SGDSPSetSwitch(SGKeyDSPGraphicEq, YES);
    keepOwn(own);
    // The correction is meant to be heard: the master switch, off until asked for, comes on with it.
    if (!SGDSPSwitch(SGKeyDSP)) SGDSPSetSwitch(SGKeyDSP, YES);
    rememberPick();
    return YES;
}

// Counts the picks, None too: a headphone's file that arrives after a newer pick is dropped.
static NSUInteger sg_picks;

// None on this output: the user's own Graphic EQ is back, and when that is a correction too it goes off, and is kept
// for the outputs that remember nothing.
static void applyNone(NSDictionary *own, BOOL fromPreset) {
    // The curve of a preset loaded just now plays here, not the one from before it.
    if (!fromPreset) setGraphicEq(own);
    BOOL correction = correctionInUse();
    takeOff();
    keepOwn(correction ? own : nil);
}

void SGAutoEqTakeOff(void) {
    sg_picks++;
    if (entryOf(sg_outputUID)) {
        applyNone(ownGraphicEq(), NO);
        rememberPick();
        return;
    }
    NSDictionary *kept = keptOwn();
    if (kept) setGraphicEq(kept);
    takeOff();   // what was kept can be a correction too, from a preset
    keepOwn(nil);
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
// `own` is the user's Graphic EQ, kept meanwhile; `fromPreset` when one of the user's presets just brought another.
static BOOL applyRemembered(NSString *uid, NSDictionary *own, BOOL fromPreset) {
    NSDictionary *entry = entryOf(uid);
    if (!entry) return NO;
    NSString *path = stringIn(entry, @"path"), *nodes = stringIn(entry, @"nodes");
    if (path.length && nodes.length) {
        setGraphicEq(@{@"nodes": nodes, @"headphone": path, @"on": @YES});
        keepOwn(own);
        SGLog(@"autoeq: a remembered output connected, its correction on%@", SGDSPSwitch(SGKeyDSP) ? @"" : @" (Audio effects are off)");
    } else {
        applyNone(own, fromPreset);
        SGLog(@"autoeq: a remembered output connected, None remembered for it");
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
    NSDictionary *own = ownGraphicEq();
    BOOL fromPreset = loadPreset(name);
    applyRemembered(sg_outputUID, own, fromPreset);
    changed();
}

void SGAutoEqOutputChanged(NSString *uid, NSString *name) {
    if (!uid.length || [uid isEqualToString:sg_outputUID]) return;
    sg_outputUID = [uid copy];
    sg_outputName = name.length ? [name copy] : sg_outputUID;
    // This output's balance goes to the engine, which ignores it while the effects are off.
    publishBalance();
    NSDictionary *entry = entryOf(uid);
    if (entry && ![entry[@"name"] isEqual:sg_outputName]) {
        NSMutableDictionary *renamed = [entry mutableCopy];
        renamed[@"name"] = sg_outputName;
        setOutput(uid, renamed);
    }
    if (outputPresets()[uid] && !outputPreset(uid)) setOutputPreset(uid, nil);
    // A launch on the output Spotify was last on is no move: what the user changed since stays.
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    if (![uid isEqualToString:[store stringForKey:SGKeyDSPOutputLast]]) {
        [store setObject:uid forKey:SGKeyDSPOutputLast];
        NSDictionary *own = ownGraphicEq();
        // The preset first: a correction remembered for this output then wins for the Graphic EQ. One of the
        // user's presets holds a Graphic EQ of its own; a built-in one leaves the Graphic EQ as it is.
        NSString *preset = outputPreset(uid);
        BOOL fromPreset = preset && loadPreset(preset);
        if (preset) SGLog(@"autoeq: an output connected, its preset loaded");
        if (!applyRemembered(uid, own, fromPreset) && followed().length) {
            // The correction came on for another output and this one has none: the user's own Graphic EQ is back,
            // unless one of their presets just brought another.
            if (!fromPreset) setGraphicEq(own);
            SGLog(@"autoeq: an output connected with nothing remembered, the last one's correction off");
            setFollowed(@"");
            id under = own[@"under"];
            keepOwn(!fromPreset && [under isKindOfClass:NSDictionary.class] ? under : nil);
        }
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
    // Kept for a correction that is gone by now: the one remembered here replaced nothing.
    if (!keptOwn()) keepOwn(nil);
    rememberPick();
}

BOOL SGAutoEqOutputRemembered(NSString *uid) {
    return entryOf(uid) != nil;
}

// What plays stays: forgetting an output does not take its correction off now. What that correction replaced is kept
// for a None picked later.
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
        NSString *name = stringIn(entry, @"name");
        [list addObject:@{@"uid": uid, @"name": name.length ? name : uid, @"path": stringIn(entry, @"path")}];
    }];
    [list sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)]]];
    return list;
}

// A pick made while `uid` played, whose file is here now. When audio went to another output meanwhile, it leaves what
// it would have left had the file come before the move.
static BOOL applyPick(NSString *path, NSString *text, NSString *uid) {
    BOOL moved = uid && ![uid isEqualToString:sg_outputUID];
    NSDictionary *picked = entryOf(uid);
    // One of the user's presets, loaded as this output came, has a Graphic EQ of its own that plays here.
    BOOL fromPreset = moved && [SGDSPUserPresetNames() containsObject:outputPreset(sg_outputUID) ?: @""];
    if (!moved || (!picked && !fromPreset && !entryOf(sg_outputUID))) return SGAutoEqApplyText(path, text);
    NSString *line = SGDSPGraphicEqLine(text);
    if (!line || !path.length) return NO;
    if (picked) setOutput(uid, @{@"name": stringIn(picked, @"name"), @"path": path, @"nodes": line});
    else applyRemembered(sg_outputUID, @{@"nodes": line, @"headphone": path, @"on": @YES}, fromPreset);
    if (!SGDSPSwitch(SGKeyDSP)) SGDSPSetSwitch(SGKeyDSP, YES);
    changed();
    return YES;
}

void SGAutoEqApply(SGAutoEqHeadphone *headphone, void (^done)(NSString *)) {
    NSURL *url = SGAutoEqGraphicEqURL(headphone.path);
    if (!url) {
        done(SGL(@"Its address could not be made"));
        return;
    }
    NSUInteger pick = ++sg_picks;
    NSString *uid = sg_outputUID;
    fetchText(url, ^(NSString *text, NSString *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (pick != sg_picks) done(nil);
            else if (error) done(error);
            else done(applyPick(headphone.path, text, uid) ? nil : SGL(@"The file is not a GraphicEQ line"));
        });
    });
}
