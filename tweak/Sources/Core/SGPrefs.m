#import "SGPrefs.h"
#import <os/lock.h>
#import <stdatomic.h>
#import "SGUIMode.h"

// Hooks read switches on every layout and frame, and a defaults read takes CFPreferences' lock: each key's
// stored value (NSNull for none) is kept after its first read and all are dropped whenever the defaults
// change, so a write still applies to the next read.
static os_unfair_lock memoLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, id> *memo;
static _Atomic NSUInteger memoGeneration = 1;   // written under the lock; 0 is an SGPrefsAnswer never asked
// Set on the thread inside SGPrefsWriteUnmemoized, whose write changes nothing the memo holds.
static _Thread_local BOOL writingUnmemoized;

void SGPrefsChanged(void) {
    if (writingUnmemoized) return;
    os_unfair_lock_lock(&memoLock);
    [memo removeAllObjects];
    memoGeneration++;
    os_unfair_lock_unlock(&memoLock);
}

static NSArray<void (^)(void)> *observers;   // guarded by the lock

static void watchDefaults(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        memo = [NSMutableDictionary dictionary];
        // Posted on the writing thread, which a main-queue observer would leave waiting on main.
        [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) {
            SGPrefsChanged();
            os_unfair_lock_lock(&memoLock);
            NSArray<void (^)(void)> *told = observers;
            os_unfair_lock_unlock(&memoLock);
            for (void (^changed)(void) in told) changed();
        }];
    });
}

void SGObservePrefs(void (^changed)(void)) {
    watchDefaults();
    os_unfair_lock_lock(&memoLock);
    observers = [observers ?: @[] arrayByAddingObject:[changed copy]];
    os_unfair_lock_unlock(&memoLock);
}

static id stored(NSString *key) {
    watchDefaults();
    os_unfair_lock_lock(&memoLock);
    id value = memo[key];
    NSUInteger generation = memoGeneration;
    os_unfair_lock_unlock(&memoLock);
    if (value) return value == NSNull.null ? nil : value;
    value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    os_unfair_lock_lock(&memoLock);
    // A write during the read dropped the memo, and the value read may predate it.
    if (generation == memoGeneration) memo[key] = value ?: NSNull.null;
    os_unfair_lock_unlock(&memoLock);
    return value;
}

// The stored switch or choice. A list or a dictionary there, from a settings file made by hand, counts as unset.
static id storedScalar(NSString *key) {
    id value = stored(key);
    return [value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class] ? value : nil;
}

void SGPrefsWriteUnmemoized(void (^write)(void)) {
    BOOL was = writingUnmemoized;
    writingUnmemoized = YES;
    write();
    writingUnmemoized = was;
}

BOOL SGPrefsAnswered(SGPrefsAnswer *kept, BOOL (*ask)(void)) {
    // Read before asking, so a write from another thread meanwhile has the next call ask again.
    NSUInteger generation = memoGeneration;
    if (kept->generation != generation) {
        kept->yes = ask();
        kept->generation = generation;
    }
    return kept->yes;
}

BOOL SGFlag(NSString *key, BOOL fallback) {
    id value = storedScalar(key);
    if (value) return [value boolValue];
    return fallback && ![storedScalar(SGKeyStock) boolValue];
}

BOOL SGEnabled(NSString *key) {
    return SGFlag(key, YES);
}

BOOL SGHidden(NSString *key) {
    return SGFlag(key, NO);
}

void SGSetEnabled(NSString *key, BOOL on) {
    id current = storedScalar(key);
    if (current && [current boolValue] == on) return;
    [NSUserDefaults.standardUserDefaults setBool:on forKey:key];
    SGPrefsChanged();
}

NSInteger SGInt(NSString *key, NSInteger fallback) {
    id value = storedScalar(key);
    return value ? [value integerValue] : fallback;
}

NSString *SGString(NSString *key) {
    id value = stored(key);
    if ([value isKindOfClass:NSString.class]) return value;
    return [value isKindOfClass:NSNumber.class] ? [value stringValue] : nil;
}

NSArray *SGArray(NSString *key) {
    id value = stored(key);
    return [value isKindOfClass:NSArray.class] ? value : nil;
}

void SGSetInt(NSString *key, NSInteger value) {
    id current = storedScalar(key);
    if (current && [current integerValue] == value) return;
    [NSUserDefaults.standardUserDefaults setInteger:value forKey:key];
    SGPrefsChanged();
}

static NSUInteger keptIndex(NSArray *list, NSString *identifier) {
    return [list indexOfObjectPassingTest:^BOOL(id entry, NSUInteger i, BOOL *stop) {
        return [entry isKindOfClass:NSDictionary.class] && [entry[@"id"] isEqual:identifier];
    }];
}

NSDictionary *SGKeptFor(NSString *key, NSString *identifier) {
    NSArray *list = [NSUserDefaults.standardUserDefaults arrayForKey:key];
    NSUInteger index = keptIndex(list, identifier);
    return list && index != NSNotFound ? list[index] : nil;
}

void SGKeepFor(NSString *key, NSString *identifier, NSDictionary *entry, NSUInteger limit) {
    NSMutableArray *list = [NSMutableArray arrayWithArray:[NSUserDefaults.standardUserDefaults arrayForKey:key]];
    NSUInteger index = keptIndex(list, identifier);
    if (index != NSNotFound) [list removeObjectAtIndex:index];
    if (entry) {
        NSMutableDictionary *named = [entry mutableCopy];
        named[@"id"] = identifier;
        [list addObject:named];
        if (list.count > limit) [list removeObjectsInRange:NSMakeRange(0, list.count - limit)];
    }
    SGPrefsWriteUnmemoized(^{ [NSUserDefaults.standardUserDefaults setObject:list forKey:key]; });
}

NSString *const SGFlagOverridePrefix = @"spotifyglass.flag.";

id SGFlagOverride(NSString *key) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:[SGFlagOverridePrefix stringByAppendingString:key]];
    return [value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class] ? value : nil;
}

void (^SGRestartMayHaveChanged)(void);
static NSMutableDictionary<NSString *, BOOL (^)(void)> *sg_differs;   // from the value at launch

void SGRestartWillChange(NSString *setting, id (^value)(void)) {
    // After the write this call comes before.
    dispatch_async(dispatch_get_main_queue(), ^{ if (SGRestartMayHaveChanged) SGRestartMayHaveChanged(); });
    if (sg_differs[setting]) return;
    if (!sg_differs) sg_differs = [NSMutableDictionary dictionary];
    id launch = value() ?: NSNull.null;
    sg_differs[setting] = ^BOOL { return ![launch isEqual:value() ?: NSNull.null]; };
}

NSUInteger SGRestartCount(void) {
    NSUInteger count = 0;
    for (NSString *setting in sg_differs) count += sg_differs[setting]();
    return count;
}

void SGSetFlagOverride(NSString *key, id value) {
    NSString *flag = key;
    key = [SGFlagOverridePrefix stringByAppendingString:key];
    SGRestartWillChange(key, ^id { return SGFlagOverride(flag); });
    if (value) [NSUserDefaults.standardUserDefaults setObject:value forKey:key];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
}

void SGMigrateKey(NSString *from, NSString *to) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    id value = [store objectForKey:from];
    if (!value || [store objectForKey:to]) return;
    [store setObject:value forKey:to];
    [store removeObjectForKey:from];
}

NSNotificationName const SGWillRestartNotification = @"SGWillRestartNotification";

void SGRestartSpotify(void) { SGRestartSpotifyAfter(nil); }

void SGRestartSpotifyAfter(void (^last)(void)) {
    // A restart inside the first seconds is not the hang SGUIMode.m looks for.
    [NSUserDefaults.standardUserDefaults removeObjectForKey:SGKeyRedesignStarting];
    [NSUserDefaults.standardUserDefaults synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:SGWillRestartNotification object:nil];
        if (last) last();
        [NSUserDefaults.standardUserDefaults synchronize];
        exit(0);
    });
}

BOOL SGPrefsKeyIsInstallState(NSString *key) {
    // Prefixes, so a family of keys (the update check's, the tour's) is covered by one line.
    static NSArray<NSString *> *prefixes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The phone's own, whoever is signed in.
        NSArray<NSString *> *phones = @[
            // Counters and what they add up.
            @"spotifyglass.adblock.counts", @"spotifyglass.privacy.counts",
            @"spotifyglass.sponsorblock.skipCount", @"spotifyglass.sponsorblock.timeSaved",
            @"spotifyglass.trimSilence.saved",
            // Repeat turned off by a sleep timer still waiting.
            @"spotifyglass.sleepTimer.repeatHeld",
            // Tokens and sessions services handed this install; another install adopting them would share them.
            @"spotifyglass.musixmatch.token", @"spotifyglass.motion.token", @"spotifyglass.driver.token",
            // The listener's own name: a settings file is made to be handed on.
            @"spotifyglass.vitrineDJ.name",
            // Which server SponsorBlock's private user id was last set for (the id is in the Keychain), and segments
            // marked and not sent yet.
            @"spotifyglass.sponsorblock.userID", @"spotifyglass.sponsorblock.drafts",
            // Whether the Home feeds Spotify saved here have their previews.
            @"spotifyglass.home.savedWithoutPreviews",
            // What the update check last fetched and told, the signing warning, the tour and the other notes this
            // install has shown. The update check's two choices (its notice and betas) are settings and travel.
            @"spotifyglass.update.checked", @"spotifyglass.update.releases", @"spotifyglass.update.told", @"spotifyglass.signing.", @"spotifyglass.onboarding.", @"spotifyglass.whatsnew.seen",
            @"spotifyglass.settingsNewSeen", @"spotifyglass.environment.told", @"spotifyglass.environment.chromaCleanupOffered",
            @"spotifyglass.addon.updateOffered",
            // The mark of a launch with the redesign below iOS 26, and that one hung (SGUIMode.h).
            @"spotifyglass.redesign.untested.",
            // Spotify's own values kept to be put back, and state that follows what this install saw.
            @"spotifyglass.navbar.stock", @"spotifyglass.redesign.navbar.stock", @"spotifyglass.tabNames",
            @"spotifyglass.automix.saved", @"spotifyglass.lossless.savedQuality",
            @"spotifyglass.liveActivity.startedAt", @"spotifyglass.audioOutputLast", @"spotifyglass.settingsSearch.visited",
            // What the lyrics saved for Pixie's downloads on this phone were made under, and the songs still to ask for.
            @"spotifyglass.pixieOfflineLyricsSources", @"spotifyglass.pixieOfflineLyricsRefresh",
            // The icons learned from Spotify's own menus, as archived images, which no export can hold.
            @"spotifyglass.redesign.player.menuRows.glyphs",
            // Sing's models on this iPhone: where the Neural Engine copy last loaded from, and a paused download.
            @"spotifyglass.sing.neuralReadyOn", @"spotifyglass.sing.downloadPaused", @"spotifyglass.sing.light.downloadPaused",
            @"spotifyglass.sing.stems.downloadPaused",
            // The same of the DJ's match files.
            @"spotifyglass.vitrineDJ.match.500k.downloadPaused", @"spotifyglass.vitrineDJ.match.1m.downloadPaused",
        ];
        // What one account played, has or was asked about. Another can sign in on the same phone, so the code that keeps one of
        // these keeps SGAccount() (Shared/Player/SGAccount.h) with it (scripts/check-mistakes.py).
        NSArray<NSString *> *accounts = @[
            @"spotifyglass.lastTrack", @"spotifyglass.albumPlaces", @"spotifyglass.episodePause", @"spotifyglass.djqueue.session",
            @"spotifyglass.vitrineDJ.memory", @"spotifyglass.vitrineDJ.queues", @"spotifyglass.redesign.home.shelvesSeen",
            // When Spotify was last asked for the plays from other devices.
            @"spotifyglass.stats.others.asked",
            // The order of Your Library's pins, kept to this device as its page says.
            @"spotifyglass.pinOrder",
        ];
        prefixes = [phones arrayByAddingObjectsFromArray:accounts];
    });
    for (NSString *prefix in prefixes) {
        if ([key hasPrefix:prefix]) return YES;
    }
    return NO;
}
