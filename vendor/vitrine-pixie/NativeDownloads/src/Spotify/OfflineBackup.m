#import "OfflineBackup.h"
#import "TrackDownload.h"
#import "SpotifyTransport.h"
#import "TrackJournal.h"
#import "WireProto.h"
#import <objc/runtime.h>

// Offline access, Spotify's switch for Offline Backup: 1 on, 0 off, -1 not reported yet.
static NSInteger lastAccess = -1;

// Pixie 1.5's Offline Backup page: the switch's state, its changes, the backup's track count and the switch itself.
NSString *const SAPOfflineBackupService = @"spotify.offline_playable_cache_esperanto.proto.OfflinePlayableCache";
NSString *const SAPOfflineAccessDidChangeNotification = @"SAPOfflineAccessDidChangeNotification";
static NSInteger lastCount = -1;
// The last state seen, saved as state + 1 so that a missing value reads as unknown (as Pixie 1.5 does): until
// Spotify's stream answers, a few seconds into a launch, the last launch's state is shown, not "did not answer".
static NSString *const savedAccessKey = @"PixieOfflineAccess";
NSInteger SAPOfflineAccessLastState(void) { return lastAccess; }
NSInteger SAPOfflineBackupLastCount(void) { return lastCount; }
static void noteAccess(NSInteger state) {
    if (state < 0 || state == lastAccess) return;
    lastAccess = state;
    [NSUserDefaults.standardUserDefaults setInteger:state + 1 forKey:savedAccessKey];
    // The status stream answers on a transport thread; the page observes on the main queue, so the post goes
    // there rather than make this thread wait for the main queue.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:SAPOfflineAccessDidChangeNotification object:nil];
    });
}
static NSData *joined(NSArray<NSData *> *parts) {
    NSMutableData *data = [NSMutableData data];
    for (NSData *part in parts) [data appendData:part];
    return data;
}
// GetTracksRequest { query { sort_by = ADD_TIME_DESC, range { length } }, policy { track, add_time, artist } }.
NSData *SAPOfflineBackupTracksRequest(NSUInteger length) {
    NSData *query = joined(@[SAPProtoInteger(2, 14), SAPProtoBytes(3, SAPProtoInteger(2, length))]);
    NSData *track = joined(@[SAPProtoInteger(2, 1), SAPProtoInteger(3, 1), SAPProtoInteger(4, 1)]);
    NSData *policy = joined(@[SAPProtoBytes(1, track), SAPProtoInteger(3, 1), SAPProtoBytes(14, SAPProtoInteger(2, 1))]);
    return joined(@[SAPProtoBytes(1, query), SAPProtoBytes(2, policy)]);
}
// GetTracksResponse { status { code = 1 }, data { item = 1 (repeated), unfiltered_length = 2 } }; 200 or no code is success.
NSInteger SAPOfflineBackupTrackCount(NSData *reply) {
    NSArray *fields = reply ? SAPProtoFields(reply) : nil;
    if (!fields) return -1;
    int32_t code = (int32_t)SAPProtoNumber(SAPProtoFields(SAPProtoData(fields, 1)), 1, 0);
    if (code != 0 && (code < 200 || code >= 300)) return -1;
    NSArray *data = SAPProtoFields(SAPProtoData(fields, 2));
    NSInteger items = 0; BOOL total = NO;
    for (NSDictionary *field in data) {
        unsigned number = [field[@"number"] unsignedIntValue];
        if (number == 1) items++; else if (number == 2) total = YES;
    }
    return total ? (NSInteger)SAPProtoNumber(data, 2, 0) : items;
}
void SAPOfflineBackupRefreshCount(void (^completion)(NSInteger)) {
    SAPCallReadOnlyService(SAPOfflineBackupService, @"GetTracks", SAPOfflineBackupTracksRequest(1), ^(NSData *reply, NSString *error) {
        NSInteger count = error ? -1 : SAPOfflineBackupTrackCount(reply);
        if (count >= 0) lastCount = count;
        if (completion) completion(count);
    });
}
// SetOfflinePlaybackAllowedRequest { allowed = 1 } → SetOfflinePlaybackAllowedResponse { success = 1 }. Some builds
// answer with an empty acknowledgement and report the result only through the status stream: wait for it briefly.
void SAPOfflineAccessSet(BOOL enabled, void (^completion)(BOOL, NSString *)) {
    NSInteger previous = lastAccess;
    SAPCallOfflineCommandOnce(@"SetOfflinePlaybackAllowed", SAPProtoInteger(1, enabled ? 1 : 0), ^(NSData *reply, NSString *error) {
        BOOL accepted = SAPProtoNumber(SAPProtoFields(reply), 1, 0) != 0;
        if (accepted || error) {
            if (accepted) noteAccess(enabled);
            SAP_JOURNAL_ACTION(@"offline_access_set", @{@"enabled": @(enabled), @"accepted": @(accepted), @"error": error ?: @""});
            if (completion) completion(accepted, accepted ? nil : error);
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSInteger expected = enabled ? 1 : 0;
            BOOL confirmed = lastAccess == expected && previous != expected;
            SAP_JOURNAL_ACTION(@"offline_access_set", @{@"enabled": @(enabled), @"accepted": @(confirmed), @"error": @""});
            if (completion) completion(confirmed, nil);
        });
    });
}

// Spotify 9.2.4 and later show the Offline Backup row in Your Library only after the core's playable cache was told it
// was added there, as the "+" on the backup page does; that state moved into the core from an app setting Pixie never
// set, so the row is missing. While Offline access is on, Pixie adds it once per Spotify version: it counts as done once
// the core accepts, and a refusal waits for the next launch. Within a version the row is the user's: removing it is not
// undone. The command saves the row to the account, so it shows on the user's other devices too.
static NSString *const libraryAddedKey = @"PixieOfflineBackupAddedToLibrary";

// SetAddedToYourLibraryResponse { status { code = 1 } }: 200, or no code, is success.
BOOL SAPOfflineBackupLibraryAccepted(NSData *reply) {
    NSArray *fields = reply ? SAPProtoFields(reply) : nil;
    if (!fields) return NO;
    int32_t code = (int32_t)SAPProtoNumber(SAPProtoFields(SAPProtoData(fields, 1)), 1, 0);
    return code == 0 || (code >= 200 && code < 300);
}
BOOL SAPOfflineBackupLibraryInCore(NSString *version) {
    return [version isKindOfClass:NSString.class] && version.length && [version compare:@"9.2.4" options:NSNumericSearch] != NSOrderedAscending;
}
static void addToLibrary(void) {
    static BOOL attempted;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
    if (lastAccess != 1 || attempted || !SAPOfflineBackupLibraryInCore(version) || [[defaults stringForKey:libraryAddedKey] isEqual:version]) return;
    attempted = YES;
    SAPAddOfflineBackupToLibraryOnce(^(NSData *reply, NSString *error) {
        BOOL accepted = !error && SAPOfflineBackupLibraryAccepted(reply);
        if (accepted) [NSUserDefaults.standardUserDefaults setObject:version forKey:libraryAddedKey];
        SAP_JOURNAL_ACTION(@"offline_backup_library_added", @{@"accepted": @(accepted), @"spotify_version": version, @"error": error ?: @""});
    });
}

// OfflinePlaybackStatus { 2: allowed }. Spotify answers at once and again whenever the switch changes. A stream that
// ends or fails is opened again after a pause.
static void observeAccess(void) {
    static dispatch_block_t cancel;
    if (cancel) return;
    cancel = SAPSubscribeReadOnlyService(SAPOfflineService, @"SubscribeOfflinePlaybackStatus", NSData.data, ^(NSData *status, NSString *error) {
        NSArray *fields = status ? SAPProtoFields(status) : nil;
        if (fields) { noteAccess(SAPProtoNumber(fields, 2, 0) != 0); addToLibrary(); return; }
        if (!error) return;
        cancel = nil;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ observeAccess(); });
    });
}

// Spotify's own answers keep the backup page closed on this account even while the core holds tracks. With the core's
// backup on, the page also opens while Offline access is on; Spotify's own yes is kept.
static void openWhileOn(Class cls, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return;
    char type[8];
    method_getReturnType(method, type, sizeof(type));
    if (type[0] != 'B' && type[0] != 'c') return;
    BOOL (*original)(id, SEL) = (void *)method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^BOOL(id self) { return original(self, sel) || lastAccess == 1; }));
}
static BOOL hookEntry(void) {
    static BOOL provider, curation;
    Class availability = NSClassFromString(@"_TtC25Offline_PlayableCacheImpl47PlayableCacheAvailabilityProviderImplementation");
    Class handler = NSClassFromString(@"_TtC25Offline_PlayableCacheImpl42PlayableCacheCurationHandlerImplementation");
    if (!provider && availability) { openWhileOn(availability, @"isAvailable"); openWhileOn(availability, @"isAvailableAndWithEnoughContent"); provider = YES; }
    if (!curation && handler) { openWhileOn(handler, @"isCurated"); curation = YES; }
    return provider && curation;
}

void SAPInstallOfflineBackup(void) {
    if (!SAPOfflineBackupPatched()) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Until the stream answers, the state from the last launch decides the page and the entry points.
        NSInteger saved = [NSUserDefaults.standardUserDefaults integerForKey:savedAccessKey];
        if (saved > 0) lastAccess = saved - 1;
        dispatch_async(dispatch_get_main_queue(), ^{ observeAccess(); });
        // The Swift classes register during launch: retry for half a minute.
        __block NSUInteger tries = 0;
        __block void (^hook)(void);
        hook = ^{ if (!hookEntry() && ++tries < 30) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), hook); };
        dispatch_async(dispatch_get_main_queue(), hook);
    });
}
