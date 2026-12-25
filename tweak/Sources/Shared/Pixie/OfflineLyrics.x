// Lyrics for Pixie's downloads, offline. When Spotify is asked to download a track, album or playlist, Pixie names its
// tracks (vendor/vitrine-pixie/NativeDownloads/src/Spotify/OfflineLyrics.m); the sources are asked for each one in
// turn, and the lines go into Spotify's own offline lyrics table (OfflineLyricsStore.swift). A removed download puts
// back what was there. Only in builds where Pixie patched Spotify to read that table (SAPOfflineLyricsPatched), and
// nothing is saved with every lyrics source off: the mod then leaves Spotify's lyrics alone.
//
// Pixie's Lyrics page (Pixie Download Manager > Lyrics) drives the same queue through SGPixieLyricsBridge: it shows
// what is saved, turns saving off and on, asks for the lyrics of every song already downloaded and deletes them all.
// Without Pixie in the IPA nothing here runs: the notifications never come, nothing calls the bridge, and
// launch reads one setting and writes nothing.
#import <Network/Network.h>
#import <dlfcn.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "PixieDownloads.h"

@interface SGOfflineLyricsStore : NSObject
+ (void)save:(NSString *)trackID texts:(NSArray<NSString *> *)texts starts:(NSArray<NSNumber *> *)starts synced:(BOOL)synced
    provider:(NSString *)provider done:(void (^)(NSString *error, BOOL later))done;
+ (void)remove:(NSArray<NSString *> *)trackIDs done:(void (^)(NSString *error))done;
+ (void)lines:(NSString *)trackID done:(void (^)(NSArray<NSString *> *texts, NSArray<NSNumber *> *starts, BOOL synced,
                                                  NSString *provider))done;
+ (void)statistics:(void (^)(NSArray<NSString *> *trackIDs, int64_t bytes))done;
@end

typedef void (*SGPixieMetadata)(NSString *, void (^)(NSDictionary *));

static NSString *const kTrackPrefix = @"spotify:track:";
// Off only when the user turned it off on Pixie's Lyrics page.
static NSString *const kSavingKey = @"spotifyglass.pixieOfflineLyrics";
// Pixie's Lyrics page refreshes on this (the name its Eevee counterpart posts).
static NSString *const kChangedNotification = @"EeveeOfflineLyricsSettingsChanged";
// Pixie's exports, looked up on first use: Pixie's dylib may load after this one.
static SGPixieMetadata sg_metadata;
static BOOL patched(void) {
    static BOOL patched;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (!SGPixieLoaded()) return;
        BOOL (*exported)(void) = dlsym(RTLD_DEFAULT, "SAPOfflineLyricsPatched");
        patched = exported && exported();
        sg_metadata = dlsym(RTLD_DEFAULT, "SAPFetchOfflineLyricsMetadata");
    });
    return patched;
}
BOOL SGPixieOfflineLyricsOn(void) {
    return patched();
}
// The player's lines for a song with saved lyrics when the sources answered nothing (offline): read back from our own
// row and made into lines as a source's page lines are (♪ and an empty line are breaks; untimed text stays untimed).
BOOL SGPixieSavedLines(NSString *trackID, void (^done)(NSArray<SGKaraokeLine *> *lines, NSString *provider)) {
    if (!trackID.length || !patched()) return NO;
    [SGOfflineLyricsStore lines:trackID done:^(NSArray<NSString *> *texts, NSArray<NSNumber *> *starts, BOOL synced,
                                               NSString *provider) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSArray<SGKaraokeLine *> *lines = !texts.count ? nil
                : synced ? SGKaraokeEstimatedLines(starts, texts) : SGKaraokeStaticLines(texts);
            if (lines.count) SGLog(@"offline lyrics: %@ shown from the saved lyrics (%@), %lu lines", trackID,
                                   provider ?: @"Vitrine", (unsigned long)lines.count);
            done(lines.count ? lines : nil, provider.length ? provider : @"Vitrine");
        });
    }];
    return YES;
}
static BOOL savingOn(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:kSavingKey];
    return [value isKindOfClass:NSNumber.class] ? [value boolValue] : YES;
}
// Main queue: the tracks still to ask for, in order, and whether one is being asked for now.
static NSMutableOrderedSet<NSString *> *sg_pending;
static NSString *sg_asking;
// The download of the track being asked for was removed meanwhile: its answer is not saved.
static BOOL sg_askingRemoved;
// Cancel was tapped meanwhile and it was the Lyrics page's or a refresh's: its answer is saved, but it is not asked for again.
static BOOL sg_askingCancelled;
// Names from Pixie's catalog, so a song asked for from the Lyrics page needs no metadata request.
static NSMutableDictionary<NSString *, NSDictionary *> *sg_names;
// The Lyrics page's batch: the tracks it asked for and how each ended.
static NSMutableSet<NSString *> *sg_batch;
static NSUInteger sg_batchTotal, sg_batchDone, sg_batchSaved, sg_batchFailed, sg_batchNotFound, sg_batchSkipped;
// The catalog read Pixie runs before a batch, and the songs it found.
static BOOL sg_scanning;
static NSInteger sg_scanDone, sg_scanTotal;
static NSArray<NSString *> *sg_library;
// What the store holds, read when the page asks and after each change.
static NSSet<NSString *> *sg_saved;
static int64_t sg_savedBytes;
static BOOL sg_statsLoaded, sg_statsLoading, sg_statsFailed;
// The sources the saved lyrics were made under. When they change (another source picked, the order or word timing
// changed, Spicy Lyrics got its key, an imported LRC file added or deleted), every saved song is asked for again with
// the new ones, as Eevee does after a provider switch, one at a time with a pause between them (askNext). The old lines
// stay until the new ones are saved, and stay for good where the new sources have none.
static NSString *const kSourcesKey = @"spotifyglass.pixieOfflineLyricsSources";
// Songs still to ask the current sources for, kept across launches: saved ones of a refresh cut short, and ones whose
// request failed, whose lines could not be written or that came while there was no network.
static NSString *const kRefreshKey = @"spotifyglass.pixieOfflineLyricsRefresh";
static NSMutableOrderedSet<NSString *> *sg_refresh;

// Posted on the main queue: the Pixie page observes on the main queue, and a post from another thread would wait
// for it, hanging the app if the main queue waits for that thread.
static void changed(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ changed(); });
        return;
    }
    [NSNotificationCenter.defaultCenter postNotificationName:kChangedNotification object:nil];
}
static void setup(void) {
    if (sg_pending) return;
    sg_pending = [NSMutableOrderedSet orderedSet];
    sg_names = [NSMutableDictionary dictionary];
    sg_batch = [NSMutableSet set];
    sg_refresh = [NSMutableOrderedSet orderedSet];
    for (id trackID in [NSUserDefaults.standardUserDefaults arrayForKey:kRefreshKey])
        if ([trackID isKindOfClass:NSString.class]) [sg_refresh addObject:trackID];
}
static void askNext(void);

// The user's imported LRC files, by name, read once and again after each import or delete. A file that matches a
// Spotify track wins over every source, so its lines are saved like a source's answer; a change to the files asks
// the saved songs again (sourcesSignature).
static NSString *sg_importedFiles;
static NSString *importedFiles(void) {
    if (!sg_importedFiles) sg_importedFiles = [SGImportedLRCFiles() componentsJoinedByString:@"/"];
    return sg_importedFiles;
}

// As Vitrine's own lyrics cache names what its files were made under (LyricsSources.m, cacheOrder): the order, the
// timing asked for, whether two sources are joined and whether Spicy Lyrics has its key; and, while the imported files are a source, which files
// there are. Read on the main queue at each settings change, so nothing here touches the disk or the Keychain
// more than once.
static NSString *sourcesSignature(void) {
    NSMutableArray<NSString *> *order = [SGLyricsOrder() mutableCopy];
    BOOL imported = [order containsObject:SGImportedLRCKey];
    [order removeObject:SGImportedLRCKey];
    NSString *files = imported && importedFiles().length ? [@"+lrc:" stringByAppendingString:importedFiles()] : @"";
    return [NSString stringWithFormat:@"%@%@%@%@%@", [order componentsJoinedByString:@","],
            SGFlag(SGKeyLyricsPreferWordTiming, NO) ? @"+words" : @"", SGLyricsJoinsPair() ? @"+pair" : @"", SGSpicyLyricsKeySet() ? @"+spicy" : @"", files];
}
static void saveRefresh(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (sg_refresh.count) {
        NSArray *items = sg_refresh.array;
        SGPrefsWriteUnmemoized(^{ [defaults setObject:items forKey:kRefreshKey]; });
    } else if ([defaults objectForKey:kRefreshKey] != nil) {
        SGPrefsWriteUnmemoized(^{ [defaults removeObjectForKey:kRefreshKey]; });
    }
}
// Asks the current sources again for these songs, shown on the Lyrics page as a batch.
static void queueRefresh(NSArray<NSString *> *ids) {
    if (!ids.count) return;
    if (!sg_batch.count) sg_batchTotal = sg_batchDone = sg_batchSaved = sg_batchFailed = sg_batchNotFound = sg_batchSkipped = 0;
    for (NSString *trackID in ids) {
        [sg_refresh addObject:trackID];
        if (![sg_batch containsObject:trackID]) { [sg_batch addObject:trackID]; sg_batchTotal++; }
        [sg_pending addObject:trackID];
    }
    saveRefresh();
    askNext();
    changed();
}
// Once what is saved is known: goes on with a refresh cut short, and starts one when the sources changed. The first
// time (no sources recorded yet, as after updating to this build) saved songs are asked for again too, since what
// they were made under is not known.
static void checkSources(void) {
    if (!sg_statsLoaded || !patched() || !SGLyricsEnabled() || !savingOn()) return;
    setup();
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    static BOOL resumed;
    if (!resumed) {
        resumed = YES;
        if (sg_refresh.count) SGLog(@"offline lyrics: going on with %lu songs to ask the current sources for", (unsigned long)sg_refresh.count);
        queueRefresh([NSArray arrayWithArray:sg_refresh.array]);
    }
    NSString *now = sourcesSignature(), *before = [defaults stringForKey:kSourcesKey];
    if ([now isEqualToString:before]) return;
    [defaults setObject:now forKey:kSourcesKey];
    if (!sg_saved.count) return;
    SGLog(@"offline lyrics: sources changed (%@ -> %@), asking again for %lu saved songs", before ?: @"not recorded", now,
          (unsigned long)sg_saved.count);
    NSArray<NSString *> *order = sg_library ?: @[];
    NSMutableOrderedSet<NSString *> *ids = [NSMutableOrderedSet orderedSetWithCapacity:sg_saved.count];
    for (NSString *trackID in order) if ([sg_saved containsObject:trackID]) [ids addObject:trackID];
    [ids unionSet:sg_saved];
    queueRefresh(ids.array);
}
// Asked again while a read is out: read once more when it is back, so the page never keeps an old size.
static BOOL sg_statsAgain;
static void readStatistics(void) {
    if (sg_statsLoading) { sg_statsAgain = YES; return; }
    sg_statsLoading = YES;
    [SGOfflineLyricsStore statistics:^(NSArray<NSString *> *ids, int64_t bytes) {
        dispatch_async(dispatch_get_main_queue(), ^{
            sg_statsLoading = NO;
            sg_statsFailed = !ids;
            if (ids) {
                sg_saved = [NSSet setWithArray:ids];
                sg_savedBytes = bytes;
                sg_statsLoaded = YES;
                changed();
                checkSources();
            } else {
                // Not told to the page, which would read again at once.
                SGLog(@"offline lyrics: what is saved could not be read");
            }
            if (sg_statsAgain) { sg_statsAgain = NO; readStatistics(); }
        });
    }];
}

// Saving can be switched on at any time, which is a change of the defaults too: until then nothing is read. After a read that
// failed the next is the page's, a saved song's or the next launch's, as Spotify writes its defaults all the time; changed
// sources wait for it.
static void sourcesMayHaveChanged(void) {
    if (!savingOn()) return;
    if (sg_statsLoaded) checkSources();
    else if (!sg_statsFailed) readStatistics();
}

static NSArray<NSString *> *trackIDs(NSArray *uris) {
    NSMutableArray *ids = [NSMutableArray array];
    for (NSString *uri in uris)
        if ([uri isKindOfClass:NSString.class] && [uri hasPrefix:kTrackPrefix]) [ids addObject:[uri substringFromIndex:kTrackPrefix.length]];
    return ids;
}

// A batch track has ended one way or another.
static void batchNote(NSString *trackID, NSUInteger *counter) {
    if (![sg_batch containsObject:trackID]) return;
    [sg_batch removeObject:trackID];
    sg_batchDone++;
    if (counter) (*counter)++;
    changed();
}

// The pause after each song, so each site gets at least this long between two requests.
static const NSTimeInterval kPause = 1;
// Main queue: the pause after a song is running.
static BOOL sg_resting;

// Main queue. With no network nothing is asked for; once it is back, the songs whose request failed are asked for again.
static BOOL sg_offline;
static void watchNetwork(void) {
    static nw_path_monitor_t monitor;
    if (monitor) return;
    monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        BOOL offline = nw_path_get_status(path) == nw_path_status_unsatisfied;
        if (offline == sg_offline) return;
        sg_offline = offline;
        SGLog(@"offline lyrics: %@, %lu songs to ask for again", offline ? @"no network" : @"the network is back", (unsigned long)sg_refresh.count);
        if (offline || !SGLyricsEnabled() || !savingOn()) return;
        queueRefresh([NSArray arrayWithArray:sg_refresh.array]);
        askNext();
    });
    nw_path_monitor_start(monitor);
}

// One track at a time, so a playlist does not ask every source for every song at once; the playing song goes first.
static void askNext(void) {
    if (sg_asking || sg_resting || !sg_pending.count) return;
    watchNetwork();
    if (sg_offline) {
        // Kept, in case Spotify is closed before the network is back.
        [sg_refresh unionOrderedSet:sg_pending];
        saveRefresh();
        return;
    }
    NSString *playing = SGKaraokePlayingTrack();
    NSString *trackID = playing && [sg_pending containsObject:playing] ? playing : sg_pending.firstObject;
    [sg_pending removeObject:trackID];
    sg_asking = trackID;
    sg_askingRemoved = sg_askingCancelled = NO;
    // A refresh asks the current sources, not the answer Vitrine kept in memory under the old ones.
    BOOL refreshing = [sg_refresh containsObject:trackID];
    if (refreshing) SGLyricsRestoreKept(trackID, nil);
    void (^next)(BOOL) = ^(BOOL answered) {
        if (refreshing && answered && [sg_refresh containsObject:trackID]) {
            [sg_refresh removeObject:trackID];
            saveRefresh();
        }
        sg_asking = nil;
        sg_resting = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kPause * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            sg_resting = NO;
            askNext();
        });
    };
    void (^fetch)(NSDictionary *) = ^(NSDictionary *metadata) {
        // Most sources search by name, and the player names only what it plays.
        SGLyricsNoteTrackNames(trackID, metadata[@"name"], metadata[@"artist_name"]);
        SGLyricsFetchFilled(trackID, ^(SGLyricsResult *result) {
            // The sources keep an answer for a song that has no lyrics, and none when a request failed.
            if (!result && !sg_askingRemoved && !SGLyricsKeptAnswer(trackID)) {
                BOOL again = savingOn() && !sg_askingCancelled;   // turned off or cancelled while it was out
                SGLog(@"offline lyrics: a request failed for %@, %@", trackID, again ? @"asked again at the next launch or once the network is back" : @"cancelled");
                if (again) [sg_refresh addObject:trackID];
                saveRefresh();
                batchNote(trackID, &sg_batchFailed);
                next(NO);
                return;
            }
            if (!result.texts.count || sg_askingRemoved) {
                if (!sg_askingRemoved) SGLog(@"offline lyrics: no lyrics for %@", trackID);
                batchNote(trackID, sg_askingRemoved ? NULL : &sg_batchNotFound);
                next(YES);
                return;
            }
            [SGOfflineLyricsStore save:trackID texts:result.texts starts:result.starts synced:result.synced
                              provider:result.provider ?: @"Vitrine" done:^(NSString *error, BOOL later) {
                if (error) SGLog(@"offline lyrics: %@ not saved: %@", trackID, error);
                else SGLog(@"offline lyrics: %@ saved, %lu lines from %@", trackID, (unsigned long)result.texts.count, result.provider);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!error) {
                        sg_saved = [(sg_saved ?: [NSSet set]) setByAddingObject:trackID];
                        // The page's count and size: songs are saved one at a time, and a read asked for while
                        // one is out is made once when it is back.
                        readStatistics();
                    }
                    // Turned off, cancelled or removed while it was written: not asked for again.
                    BOOL again = later && savingOn() && !sg_askingCancelled && !sg_askingRemoved;
                    if (again) {
                        [sg_refresh addObject:trackID];
                        saveRefresh();
                    }
                    batchNote(trackID, error ? &sg_batchFailed : &sg_batchSaved);
                    next(!again);
                });
            }];
        });
    };
    NSDictionary *known = sg_names[trackID];
    if (known) fetch(known);
    else if (sg_metadata) sg_metadata([kTrackPrefix stringByAppendingString:trackID], fetch);
    else fetch(nil);
}

// The bridge Pixie's Lyrics page talks to. Class methods only, on the main queue. Only Pixie's page calls it.
@interface SGPixieLyricsBridge : NSObject
@end
@implementation SGPixieLyricsBridge
+ (NSDictionary *)settingsSnapshot {
    setup();
    // Without the patch nothing is read: a read would create our table in Spotify's lyrics_offline.sqlite3.
    if (!sg_statsLoaded && patched()) readStatistics();
    NSArray<NSString *> *order = SGLyricsOrder();
    NSString *source = order.count ? (SGLyricsProviderFor(order.firstObject).name ?: order.firstObject) : nil;
    NSUInteger missing = 0;
    for (NSString *trackID in sg_library) if (![sg_saved containsObject:trackID]) missing++;
    BOOL known = sg_library != nil && sg_statsLoaded;
    // Why nothing can be saved, shown under the page's download row.
    NSString *reason = !patched() ? SGL(@"This Spotify version cannot show saved lyrics offline yet")
        : !SGLyricsEnabled() ? SGL(@"Turn on a lyrics source in Vitrine's Lyrics settings first") : nil;
    return @{
        @"unavailable_reason": reason ?: @"",
        @"enabled": @(savingOn()),
        @"available": @(patched() && SGLyricsEnabled()),
        @"source": source ?: @"—",
        @"tracks": @(sg_saved.count),
        @"bytes": @(sg_savedBytes),
        @"genius_tracks": @0,
        @"library_known": @(known),
        @"library_total": @(sg_library.count),
        @"library_missing": @(missing),
        @"all_saved": @(known && missing == 0),
        @"statistics_loading": @(patched() && !sg_statsLoaded),
        @"scan_active": @(sg_scanning),
        @"scan_completed": @(sg_scanDone),
        @"scan_total": @(sg_scanTotal),
        @"batch": @{@"active": @(sg_batch.count > 0), @"kind": @"download",
                    @"total": @(sg_batchTotal), @"completed": @(sg_batchDone), @"saved": @(sg_batchSaved),
                    @"skipped": @(sg_batchSkipped), @"failed": @(sg_batchFailed), @"not_found": @(sg_batchNotFound)},
    };
}
+ (void)cancelDownloads {
    setup();
    // Stopped by the user: a refresh of saved songs stops too (they keep the lines they have).
    if (sg_asking && ([sg_batch containsObject:sg_asking] || [sg_refresh containsObject:sg_asking])) sg_askingCancelled = YES;
    [sg_pending removeObjectsInArray:sg_batch.allObjects];
    // With no network sg_refresh holds what a download asked for itself too: that song has nothing saved yet, and stays.
    for (NSString *trackID in sg_refresh) if ([sg_saved containsObject:trackID]) [sg_pending removeObject:trackID];
    [sg_batch removeAllObjects];
    [sg_refresh removeAllObjects];
    saveRefresh();
    sg_scanning = NO;
    changed();
}
+ (void)setDownloadsEnabled:(BOOL)enabled {
    setup();
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:kSavingKey];
    if (!enabled) {
        [sg_pending removeAllObjects];
        [self cancelDownloads];
    }
    changed();
}
+ (void)beginLibraryScan {
    sg_scanning = YES;
    sg_scanDone = sg_scanTotal = 0;
    changed();
}
+ (void)libraryScanProgress:(NSInteger)done total:(NSInteger)total {
    sg_scanDone = done;
    sg_scanTotal = total;
    changed();
}
+ (void)endLibraryScan {
    sg_scanning = NO;
    changed();
}
// Pixie's catalog of downloaded songs: asks for the lyrics of each one with no saved lyrics of ours.
+ (void)downloadForTracks:(NSArray<NSDictionary *> *)tracks {
    setup();
    sg_scanning = NO;
    NSMutableArray<NSString *> *library = [NSMutableArray array];
    for (NSDictionary *track in tracks) {
        if (![track isKindOfClass:NSDictionary.class]) continue;
        NSString *trackID = trackIDs(@[track[@"uri"] ?: @""]).firstObject;
        if (!trackID) continue;
        [library addObject:trackID];
        NSMutableDictionary *names = [NSMutableDictionary dictionary];
        if ([track[@"name"] isKindOfClass:NSString.class]) names[@"name"] = track[@"name"];
        if ([track[@"artist_name"] isKindOfClass:NSString.class]) names[@"artist_name"] = track[@"artist_name"];
        sg_names[trackID] = names;
    }
    sg_library = library;
    sg_batchTotal = sg_batchDone = sg_batchSaved = sg_batchFailed = sg_batchNotFound = sg_batchSkipped = 0;
    [sg_batch removeAllObjects];
    if (patched() && SGLyricsEnabled() && savingOn()) {
        for (NSString *trackID in library) {
            if ([sg_saved containsObject:trackID] || [sg_batch containsObject:trackID]) continue;
            [sg_batch addObject:trackID];
            [sg_pending addObject:trackID];
        }
        sg_batchTotal = sg_batch.count;
        askNext();
    }
    changed();
}
+ (void)deleteSavedLyricsWithCompletion:(void (^)(NSString *error))completion {
    setup();
    [self cancelDownloads];
    if (!patched()) {
        if (completion) completion(nil);
        return;
    }
    if (sg_asking) sg_askingRemoved = YES;
    [SGOfflineLyricsStore remove:nil done:^(NSString *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) SGLog(@"offline lyrics: removing every row failed: %@", error);
            sg_statsLoaded = NO;
            readStatistics();
            if (completion) completion(error);
            changed();
        });
    }];
}
@end

%ctor {
    setup();
    // Pixie posts on the main queue; queue:nil runs the blocks there without waiting on it. A removed download takes its
    // saved lyrics with it with every source off too.
    [NSNotificationCenter.defaultCenter addObserverForName:@"SAPOfflineLyricsRemoved" object:nil queue:nil
                                                usingBlock:^(NSNotification *note) {
        if (!patched()) return;
        BOOL all = [note.userInfo[@"all"] boolValue];
        NSArray<NSString *> *ids = all ? nil : trackIDs(note.userInfo[@"tracks"]);
        if (all) [sg_pending removeAllObjects];
        else [sg_pending removeObjectsInArray:ids];
        if (all) [sg_refresh removeAllObjects];
        else [sg_refresh removeObjectsInArray:ids];
        saveRefresh();
        // A removed song leaves the Lyrics page's batch too, except the one being asked for: its answer ends it.
        for (NSString *trackID in (all ? sg_batch.allObjects : ids))
            if (![trackID isEqual:sg_asking]) batchNote(trackID, NULL);
        if (sg_asking && (all || [ids containsObject:sg_asking])) sg_askingRemoved = YES;
        [SGOfflineLyricsStore remove:ids done:^(NSString *error) {
            if (error) SGLog(@"offline lyrics: removing %@ failed: %@", all ? @"every download" : ids, error);
            dispatch_async(dispatch_get_main_queue(), ^{ sg_statsLoaded = NO; changed(); });
        }];
    }];
    if (!SGLyricsEnabled()) return;
    [NSNotificationCenter.defaultCenter addObserverForName:@"SAPOfflineLyricsRequested" object:nil queue:nil
                                                usingBlock:^(NSNotification *note) {
        if (!patched() || !savingOn()) return;
        [sg_pending addObjectsFromArray:trackIDs(note.userInfo[@"tracks"])];
        askNext();
    }];
    // Pixie's dylib loads with the app's other libraries, all before the main queue first runs (under LiveContainer
    // too: one dlopen loads them all), though its constructor may run after this one. So whether it patched Spotify
    // is asked on the main queue's first turn. Without Pixie patched() is NO and nothing is read. Then: a refresh cut
    // short goes on, and changed sources start one.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!patched()) return;
        sourcesMayHaveChanged();
        // The Lyrics settings live in the standard defaults. The change is posted on the thread that wrote the
        // default, often one of Spotify's own: it is taken there (no queue), never waited for on the main queue,
        // since a writer that waits for the main queue while the main queue waits for it hangs the app (seen at an
        // offline launch). Changes made together are checked once, on the main queue's next turn.
        // An imported LRC file added or deleted (posted on the main thread) can change what a saved song should have.
        [NSNotificationCenter.defaultCenter addObserverForName:SGImportedLRCDidChangeNotification object:nil
                                                         queue:nil usingBlock:^(__unused NSNotification *note) {
            sg_importedFiles = nil;
            sourcesMayHaveChanged();
        }];
        // A song saved under another version's name, as Spotify listed it: its saved lines may be that version's.
        [NSNotificationCenter.defaultCenter addObserverForName:SGLyricsRenamedNotification object:nil
                                                         queue:nil usingBlock:^(NSNotification *note) {
            if (savingOn() && [sg_saved containsObject:note.object]) queueRefresh(@[note.object]);
        }];
        static atomic_bool scheduled;
        [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil
                                                         queue:nil usingBlock:^(__unused NSNotification *note) {
            if (atomic_exchange(&scheduled, true)) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                atomic_store(&scheduled, false);
                sourcesMayHaveChanged();
            });
        }];
    });
}
