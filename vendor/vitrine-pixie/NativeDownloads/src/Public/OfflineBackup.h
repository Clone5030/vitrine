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
