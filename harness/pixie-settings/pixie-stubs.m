// What Pixie's pages ask for and this harness leaves out: fixed downloads, devices and lyrics. Nothing here changes anything.
#import <UIKit/UIKit.h>
#import "ArtistArtworkLoader.h"
#import "AudioProbeUI.h"
#import "Diagnostics.h"
#import "DiagnosticTrace.h"
#import "OfflineDevices.h"
#import "NativeDownloadQuality.h"
#import "OfflineBackup.h"
#import "OfflineLibraryPackage.h"
#import "SpotifyCacheClear.h"
#import "OfflineLibraryCatalog.h"
#import "OfflineLibraryDelete.h"
#import "OfflineLibraryExport.h"
#import "PixieFeedback.h"
#import "TrackExport.h"

static BOOL has(NSString *word) { return [NSProcessInfo.processInfo.arguments containsObject:word]; }

@implementation SAPSettingsActions
+ (NSDictionary *)snapshot {
    return @{@"report": @{@"track_journal": @{@"state_counts": @{@"downloaded": @118, @"downloading": @2, @"waiting": @1, @"error": @4}}},
             @"diagnostics": @"Audio diagnostics disabled", @"journal_summary": @"Downloaded: 118\nWaiting: 1\nErrors: 4", @"download_active": @NO,
             @"key_request_mode": @{@"configured_mode": @0, @"configuration_source": @"verified_direct_instruction"},
             @"jailbreak_bootstrap": @{@"native_patches_ready": @YES, @"reason": @"applied", @"detected_spotify_version": @"9.1.90"}};
}
+ (NSDictionary *)snapshotForDetails:(BOOL)journal { return self.snapshot; }
+ (void)loadDetails:(BOOL)journal completion:(void (^)(NSDictionary *))completion { completion(self.snapshot); }
+ (void)perform:(SAPSettingsAction)action {}
+ (void)refreshDownloadCompatibility:(void (^)(NSDictionary *))completion { if (completion) completion(@{@"status": @"complete"}); }
@end

void SAPPreviewOfflineDeviceSlots(void (^completion)(NSDictionary *, NSString *)) {
    NSArray *devices = @[
        @{@"device_id": @"11111111", @"cache_id": @"aaaaaaaa", @"name": @"iPhone", @"offline_enabled": @YES, @"is_current_device": @YES, @"selection_token": @"1"},
        @{@"device_id": @"22222222", @"cache_id": @"bbbbbbbb", @"name": @"iPad", @"offline_enabled": @YES, @"is_current_device": @NO, @"selection_token": @"2"},
        @{@"device_id": @"33333333", @"cache_id": @"cccccccc", @"name": @"Old iPhone", @"offline_enabled": @NO, @"is_current_device": @NO, @"selection_token": @"3"}];
    completion(@{@"id": @"plan", @"created_at": @(NSDate.date.timeIntervalSince1970), @"devices": has(@"empty") ? @[] : devices, @"free_licenses": @3, @"max_licenses": @5,
                 @"native_read_status": @"complete", @"direct_read_status": @"received", @"quota_source": @"direct", @"actions_allowed": @YES}, nil);
}
void SAPDisableOfflineDevice(NSString *plan, NSString *token, void (^completion)(NSDictionary *, NSString *)) { completion(nil, @"harness"); }
void SAPEnableOfflineOnCurrentDevice(void (^completion)(NSDictionary *, NSString *)) { completion(nil, @"harness"); }
NSString *SAPDownloadCompatibilityText(NSDictionary *report) { return @"Device licenses: 3 of 5 free."; }

// Vitrine's bridge to its lyrics sources, by the name Pixie looks for.
@interface SGPixieLyricsBridge : NSObject
@end
@implementation SGPixieLyricsBridge
+ (NSDictionary *)settingsSnapshot {
    return @{@"available": @YES, @"enabled": @(!has(@"empty")), @"saved": @412, @"tracks": @412, @"bytes": @(3400000), @"scan_active": @NO,
             @"batch": has(@"progress") ? @{@"active": @YES, @"completed": @48, @"total": @130, @"saved": @40, @"skipped": @5, @"failed": @1, @"not_found": @2} : @{}};
}
@end

NSString *const SAPOfflineAccessDidChangeNotification = @"SAPOfflineAccessDidChange";
NSString *const SAPNativeDownloadQualityOfferDidChangeNotification = @"SAPNativeDownloadQualityOfferDidChange";
BOOL SAPOfflineBackupPatched(void) { return YES; }
NSInteger SAPOfflineAccessLastState(void) { return 1; }
NSInteger SAPOfflineBackupLastCount(void) { return 118; }
void SAPOfflineBackupRefreshCount(void (^completion)(NSInteger)) { completion(118); }
void SAPOfflineAccessSet(BOOL enabled, void (^completion)(BOOL, NSString *)) { completion(NO, @"harness"); }
BOOL SAPShouldOfferNativeDownloadQuality(void) { return YES; }
BOOL SAPDismissNativeDownloadQualityOfferAndOpenSettings(void) { return YES; }
void SAPShowBanner(NSString *text, BOOL failure) {}
void SAPPlayResultFeedback(BOOL failure) {}
void SAPJournalNoteAction(NSString *name, NSDictionary *facts) {}

NSArray<NSDictionary *> *SAPOfflineLibraryCachedTracks(void) {
    NSArray *artists = @[@"First artist", @"Second artist", @"An artist with a longer name than fits"];
    NSMutableArray *tracks = [NSMutableArray array];
    for (int i = 0; i < 12; i++) {
        NSString *artist = artists[i % 3];
        [tracks addObject:@{@"uri": [NSString stringWithFormat:@"spotify:track:%d", i], @"name": [NSString stringWithFormat:@"Song %d", i + 1],
                            @"artist_name": artist, @"artist_uri": [@"spotify:artist:" stringByAppendingFormat:@"%d", i % 3], @"album_name": [NSString stringWithFormat:@"Album %d", i % 2 + 1],
                            @"album_uri": [NSString stringWithFormat:@"spotify:album:%d-%d", i % 3, i % 2], @"year": @2024, @"metadata_complete": @YES}];
    }
    return tracks;
}
dispatch_block_t SAPFetchOfflineLibrary(void (^progress)(NSUInteger, NSUInteger), void (^completion)(NSArray<NSDictionary *> *, NSString *)) {
    dispatch_async(dispatch_get_main_queue(), ^{ completion(SAPOfflineLibraryCachedTracks(), nil); });
    return ^{};
}
void SAPUpdateOfflineLibraryCachedTracks(NSArray<NSDictionary *> *tracks) {}

// Downloading, exporting and deleting: none happens here.
NSString *const SAPOfflineLibraryDeleteBusyError = @"busy";
NSProgress *SAPDeleteOfflineLibrarySelection(NSArray<NSDictionary *> *rows, void (^event)(NSDictionary *), void (^completion)(NSArray<NSDictionary *> *, NSString *)) { return nil; }
NSProgress *SAPExportOfflineLibrarySelectionWithEvents(NSArray<NSDictionary *> *tracks, BOOL zip, void (^event)(NSDictionary *),
                                                       void (^completion)(NSURL *, NSArray<NSDictionary *> *, NSString *)) { return nil; }
NSUInteger SAPAppendOfflineLibrarySelection(NSProgress *operation, NSArray<NSDictionary *> *tracks) { return 0; }
void SAPReleaseOfflineLibraryPackage(NSURL *package) {}
void SAPClearSpotifyCache(void (^completion)(NSDictionary *, NSString *)) {}
NSString *SAPAudioExportFormat(void) { return @"m4a"; }

// No covers: the tracks above have no address for one.
char SAPArtistArtworkURLKey;
@implementation SAPArtistArtworkLoader
+ (instancetype)shared { return nil; }
@end

bool SAPTraceIsActive(void) { return false; }
uint64_t SAPTraceGeneration(void) { return 0; }
void SAPTraceSetEnabled(bool enabled, const char *reason) {}
SAPTraceID SAPTraceBegin(NSString *kind, NSString *source, NSDictionary *facts) { return 0; }
void SAPTraceEvent(const char *category, const char *stage, SAPTraceID operation, NSDictionary *facts) {}
void SAPTraceEventAtGeneration(const char *category, const char *stage, SAPTraceID operation, NSDictionary *facts, uint64_t generation) {}

NSNotificationName const SAPDiagnosticsDidChangeNotification = @"SAPDiagnosticsDidChange";
bool SAPDiagnosticsEnabled(void) { return true; }
void SAPDiagnosticsSetEnabled(bool enabled) {}
