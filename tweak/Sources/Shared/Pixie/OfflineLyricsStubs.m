// Links the branch without Pixie's offline-lyrics implementation. KaraokeSource.x
// references these two (declared in Lyrics.h); upstream's real versions live in the
// full OfflineLyrics.x, which stays out of builds on purpose. These stand-ins do
// nothing: never patched, no saved lines, so the player always takes the normal
// online path. If the real implementation is ever built, this file must go or the
// symbols will duplicate.

#import "Shared/Lyrics/Lyrics.h"

BOOL SGPixieOfflineLyricsOn(void) {
    return NO;
}

BOOL SGPixieSavedLines(NSString *trackID __unused, void (^done)(NSArray<SGKaraokeLine *> *lines, NSString *provider) __unused) {
    return NO;
}
