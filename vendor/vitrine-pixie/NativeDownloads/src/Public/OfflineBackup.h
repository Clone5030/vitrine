#pragma once
#import <Foundation/Foundation.h>
#import "OfflineBackupPatch.h"

// Offline Backup runs only when the build patched Spotify for it: without that patch the core turns Offline access on
// by itself, the server refuses that token (7028) and every download is removed. Vitrine finds this with dlsym.
BOOL SAPOfflineBackupPatched(void);

// The offline-backup account attribute, or nil when the build did not patch Spotify for it. The server sends
// DISABLED; from 9.2.6 the core serves the backup list only for UNRESTRICTED.
static inline NSString *SAPOfflineBackupValueForVersion(NSString *version) {
    if (!SAP_OFFLINE_BACKUP_PATCHED) return nil;
    return [version ?: @"" compare:@"9.2.6" options:NSNumericSearch] == NSOrderedAscending ? @"ENABLED" : @"UNRESTRICTED";
}
static inline NSString *SAPOfflineBackupValue(void) {
    return SAPOfflineBackupValueForVersion(NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"]);
}

// Watches Offline access, adds the Offline Backup row to Your Library once per Spotify version (9.2.4 and later) while
// it is on, and lets the backup page open. Does nothing unless the build patched Spotify for it.
void SAPInstallOfflineBackup(void);
void SAPAddOfflineBackupToLibraryOnce(void (^completion)(NSData *reply, NSString *error));
BOOL SAPOfflineBackupLibraryAccepted(NSData *reply);
BOOL SAPOfflineBackupLibraryInCore(NSString *version);

// Pixie 1.5's Offline Backup page.
extern NSString *const SAPOfflineBackupService;
// Posted when Offline access changes, from Spotify's settings or from Pixie.
extern NSString *const SAPOfflineAccessDidChangeNotification;
NSData *SAPOfflineBackupTracksRequest(NSUInteger length);
// The backup's track count from a GetTracks reply, or -1 when it is missing, unreadable or refused.
NSInteger SAPOfflineBackupTrackCount(NSData *reply);
// Reads the count (one read-only call); -1 when Spotify did not answer.
void SAPOfflineBackupRefreshCount(void (^completion)(NSInteger count));
// The last count read this launch, -1 before the first one.
NSInteger SAPOfflineBackupLastCount(void);
// Offline access as last reported by Spotify: 1 on, 0 off, -1 not reported yet.
NSInteger SAPOfflineAccessLastState(void);
// Sets Offline access as Spotify's own switch does. Turning it off removes every download, as Spotify warns.
void SAPOfflineAccessSet(BOOL enabled, void (^completion)(BOOL accepted, NSString *error));
