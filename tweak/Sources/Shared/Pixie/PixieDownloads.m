#import <dlfcn.h>
#import "Core/SGFlagForce.h"
#import "PixieDownloads.h"

typedef void (*SGPixieTrackDownloader)(NSString *, NSString *, void (^)(NSString *), void (^)(NSString *, BOOL));
typedef void (*SGPixieBanner)(NSString *, BOOL);
typedef void (*SGPixieStateReader)(NSString *, void (^)(NSInteger));

static SGPixieTrackDownloader downloader(void) {
    static SGPixieTrackDownloader download;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ download = dlsym(RTLD_DEFAULT, "SAPDownloadTrackReporting"); });
    return download;
}

static SGPixieBanner banner(void) {
    static SGPixieBanner show;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ show = dlsym(RTLD_DEFAULT, "SAPShowBanner"); });
    return show;
}

typedef void (*SGPixieArtistPicker)(NSString *, NSString *, UIViewController *);
static SGPixieArtistPicker artistPicker(void) {
    static SGPixieArtistPicker show;
    static dispatch_once_t once;
    // Without Pixie's downloader there is no Pixie: a second failed lookup would search every image again (26 ms).
    dispatch_once(&once, ^{ if (downloader()) show = dlsym(RTLD_DEFAULT, "SAPShowArtistDownloads"); });
    return show;
}

BOOL SGPixieCanShowArtistDownloads(void) {
    return artistPicker() != NULL;
}

void SGPixieShowArtistDownloads(NSString *uri, NSString *name, UIViewController *presenter) {
    SGPixieArtistPicker show = artistPicker();
    if (show) show(uri, name, presenter);
}

// With Pixie in the IPA, Spotify's own Manage downloads screen and its list of devices. An override from the
// All flags page still wins. dyld maps every image before running initializers, so Pixie is found here.
__attribute__((constructor)) static void forceRemoteDownloads(void) {
    if (!downloader()) return;
    // Offline Backup's switch (Settings, Offline access) is shown only when the build patched Spotify for it; the
    // switch stays the user's.
    BOOL (*backup)(void) = dlsym(RTLD_DEFAULT, "SAPOfflineBackupPatched");
    BOOL offlineBackup = backup && backup();
    SGRegisterFlagForcer(NO, ^id(NSString *key) {
        return [key isEqualToString:@"ios-feature-remotedownloads-ui.enable_remote_downloads"] ||
               [key isEqualToString:@"ios-feature-remotedownloads-offline2.enable_manager"] ||
               [key isEqualToString:@"ios-feature-remotedownloads-offline2.enable_all_devices"] ||
               (offlineBackup && [key isEqualToString:@"ios-feature-settings.enable_offline_listening_toggle"]) ? @YES : nil;
    }, nil);
}

BOOL SGPixieCanDownloadTrack(NSString *uri) {
    return downloader() && [uri isKindOfClass:NSString.class] && [uri hasPrefix:@"spotify:track:"];
}

void SGPixieDownloadTrack(NSString *uri, NSString *title) {
    if (!SGPixieCanDownloadTrack(uri)) return;
    SGPixieBanner show = banner();
    if (!show) return;
    // Pixie's first line says the download started; the lines between are progress the banner would only flash.
    __block BOOL started = NO;
    downloader()(uri, title, ^(NSString *message) {
        if (started) return;
        started = YES;
        show(message, NO);
    }, ^(NSString *message, BOOL failure) { show(message, failure); });
}

void SGPixieReadTrackState(NSString *uri, NSTimeInterval timeout, void (^done)(SGPixieTrackState state)) {
    static SGPixieStateReader read;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (downloader()) read = dlsym(RTLD_DEFAULT, "SAPReadTrackOfflineState");
    });
    if (!read || !SGPixieCanDownloadTrack(uri)) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(SGPixieTrackUnknown); });
        return;
    }
    __block BOOL answered = NO;
    void (^answer)(SGPixieTrackState) = ^(SGPixieTrackState state) {
        if (answered) return;
        answered = YES;
        done(state);
    };
    // Pixie's read gives up only after 8 s; a menu cannot wait that long.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        answer(SGPixieTrackUnknown);
    });
    // Spotify's codes, as Pixie's header lists them.
    read(uri, ^(NSInteger code) {
        answer(code < 0 ? SGPixieTrackUnknown : code == 3 ? SGPixieTrackDownloaded
             : code >= 4 ? SGPixieTrackDownloading : SGPixieTrackNotDownloaded);
    });
}

BOOL SGPixieLoaded(void) {
    return downloader() != NULL;
}
