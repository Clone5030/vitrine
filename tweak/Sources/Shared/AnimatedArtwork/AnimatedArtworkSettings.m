// What the lock screen fills the screen with, the lyrics' style and whether the downloads run in Low Data
// Mode. iOS 26 and up only.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "SGLyricsClipPicture.h"
#import "Settings/SGPageStyle.h"
#import "AnimatedArtwork.h"
#import "Shared/Haptics/SGHapticRelay.h"
#import "Shared/Lyrics/Lyrics.h"

SGLockArtwork SGLockScreenArtwork(void) {
    if (@available(iOS 26.0, *)) {
        // The old switch's YES and NO read as Moving artwork and Off, the enum's first two.
        static dispatch_once_t once;
        dispatch_once(&once, ^{ SGMigrateKey(SGKeyLockScreenMotion, SGKeyLockScreenArtwork); });
        return (SGLockArtwork)SGInt(SGKeyLockScreenArtwork, SGLockArtworkOff);
    }
    return SGLockArtworkOff;
}

// SGLockArtwork's names, in its order.
static NSArray<NSString *> *artworkNames(void) {
    return @[@"Off", @"Moving artwork", @"Lyrics", @"Every song", @"Moving artwork with lyrics"];
}

NSString *SGLockScreenArtworkSummary(void) {
    NSInteger artwork = SGLockScreenArtwork();
    NSArray<NSString *> *names = artworkNames();
    return names[(NSUInteger)(artwork >= 0 && artwork < (NSInteger)names.count ? artwork : SGLockArtworkOff)];
}

// Read as each song and line comes, on a page whose other rows wait for a restart.
static NSArray<SGModRow *> *atOnce(NSArray<SGModRow *> *rows) {
    for (SGModRow *row in rows) row.appliesAtOnce = YES;
    return rows;
}

NSArray *SGLockScreenMotionRows(void) {
    if (@available(iOS 26.0, *)) {
        SGLockScreenArtwork();   // moves the old switch over before the row reads the new key
        SGModRow *style = SGPictureRow(@"Lyrics style", @[@"Still", @"Animated", @"Poster", @"Record", @"Chat"],
                                       ^NSInteger { return SGInt(SGKeyLockScreenLyricsStyle, 0); },
                                       ^(NSInteger index) { SGSetInt(SGKeyLockScreenLyricsStyle, index); },
                                       ^UIImage *(NSInteger index, CGSize size) { return SGLyricsClipPicture(index, size); });
        style.slowPicture = YES;   // a blur and laid out text each
        style.subtitle = @"How each line is drawn. With moving artwork, for songs that have none";
        style.visible = ^BOOL { return SGLockArtworkShowsLyrics(SGLockScreenArtwork()); };
        SGModRow *translation = SGOptionRow(@"Translation under the line", @"A line with a translation shows it dimmed under it, "
                                                                           @"in the next line's place", SGKeyLockScreenLyricsTranslation);
        translation.visible = style.visible;
        SGModRow *lowData = SGOptionRow(@"Download in Low Data Mode", @"Moving artwork, up to about 7 MB a song", SGKeyMotionLowData);
        lowData.visible = ^BOOL {
            SGLockArtwork artwork = SGLockScreenArtwork();
            return artwork == SGLockArtworkMotion || artwork == SGLockArtworkEverySong || artwork == SGLockArtworkMotionLyrics;
        };
        SGModRow *sources = SGMotionSourcesRow();
        sources.visible = lowData.visible;
        SGModRow *star = SGOptionRow(@"Switch with the star", @"The lock screen widget's star swaps the moving artwork for the lyrics "
                                                             @"and back. It takes the place of Spotify's like and dislike buttons",
                                     SGKeyLockScreenStar);
        star.visible = ^BOOL { return SGLockScreenArtwork() != SGLockArtworkOff; };
        star.willChange = ^{ SGLockScreenStarWillChange(); };
        SGModRow *artwork = SGChoiceRow(@"Full-screen artwork", @"The Canvas or Apple Music's animated cover, or the lyrics a line at a time. "
                                                                @"Every song puts the cover over a moving blur of it where a song has neither. "
                                                                @"Moving artwork with lyrics puts the lines over the Canvas or animated cover",
                                        SGKeyLockScreenArtwork, artworkNames(), SGLockArtworkOff);
        artwork.willChange = ^{
            SGLockScreenStarWillChange();
            SGKaraokeReaderWillChange();
        };
        return atOnce(@[
            artwork,
            style,
            translation,
            star,
            sources,
            lowData,
        ]);
    }
    // Below iOS 26 with a jailbreak the add-on in SpringBoard draws the cover full screen itself, in place of the row that
    // says the lock screen needs iOS 26. iOS 26 and later never come here: their own lock screen artwork is the rows above.
    if (SGHapticEverywhereOffered()) {
        SGModRow *cover = SGOptionRow(@"Canvas for the large cover", @"Tap the lock screen player's cover: it opens the screen's width across, the widgets under the clock hidden, with the Canvas or Apple Music's animated cover in its place where the song has one. Drawn by Vitrine Addon", SGKeyLockCoverAddon);
        cover.changed = ^(BOOL on) {
            SGHapticRelaySendLockArt();
            if (on && !SGHapticRelayAvailable()) SGHapticAddonExplain(SGL(@"The full-screen artwork"));
        };
        SGModRow *lyrics = SGSwitchRow(@"Lyrics on the large cover", @"A button in the lock screen player, while the large cover is open, puts the song's lyrics over the Canvas, and takes them away again", SGKeyLockCoverLyrics);
        lyrics.changed = ^(BOOL on) { SGHapticRelaySendLockArt(); };
        lyrics.waitsOn = SGKeyLockCoverAddon;
        cover.willChange = lyrics.willChange = ^{ SGKaraokeReaderWillChange(); };
        // The add-on's update, offered here as on the Vibrations page: it draws this screen too.
        SGModRow *update = SGActionRow(@"Update Vitrine Addon", @"A newer add-on comes with this Vitrine", ^{ SGHapticAddonShareSoon(); });
        update.visible = ^BOOL { return SGHapticAddonOutdated(); };
        return atOnce(@[cover, lyrics, update]);
    }
    return @[SGLockScreenArtworkNeedsRow()];
}

// Below iOS 26 the section stays, with one row that says why there is nothing to pick.
SGModRow *SGLockScreenArtworkNeedsRow(void) {
    return SGStatActionRow(@"Full-screen artwork", nil, ^NSString *{ return @"Needs iOS 26"; }, ^{
        NSString *message = [NSString stringWithFormat:SGL(@"This iPhone has iOS %@. The lock screen takes moving artwork "
                                                       @"from apps from iOS 26 on, so the Canvas and Apple Music's animated "
                                                       @"covers can show there once the iPhone is updated."), UIDevice.currentDevice.systemVersion];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Needs iOS 26") message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    });
}
