// The streaming quality between the two times of the redesigned player (PlayerQuality.x, issue 164), and the menu a tap
// on it opens (PlayerQualityMenu.x). Checked by harness/player-quality.
#import <UIKit/UIKit.h>

// Off until switched on; applies at the next report of the player.
#define SGRKeyPlayerQuality @"spotifyglass.redesign.player.streamingQuality"

// The label for what -[SPTPlaybackQuality bitrateLevelToString:] calls the level of the file playing (its table is the
// same in 9.1.78, 9.1.90 and 9.2.10: unknown_bitrate_level, low, normal, high, very_high, hifi, hifi_24, petrel).
// hifi and hifi_24 are read as Spotify's two lossless tiers, 16 and 24 bit. nil for unknown, petrel, whose meaning
// nothing tells, and anything newer.
static inline NSString *SGRQualityName(NSString *level) {
    return @{@"low": @"Low", @"normal": @"Normal", @"high": @"High", @"very_high": @"Very High",
             @"hifi": @"Lossless", @"hifi_24": @"Lossless"}[level ?: @""];
}

// That label for the file playing now, not translated; nil while nothing tells. Whatever the switch says. Main thread.
NSString *SGRPlayerQualityNow(void);

// Spotify's streaming quality setting, as its page stores it (seen on 9.1.90 and 9.2.10): 0 automatic, then the levels
// of the file playing from low on. nil for a number that nothing is known of.
static inline NSString *SGRQualitySettingName(NSInteger setting) {
    NSArray<NSString *> *names = @[@"Automatic", @"Low", @"Normal", @"High", @"Very High", @"Lossless"];
    return setting >= 0 && setting < (NSInteger)names.count ? names[setting] : nil;
}

// What the menu offers. `account` is the account's "audio-quality", by which Spotify's page locks Very High. Lossless is only
// there when it is the one stored: Spotify's page asks about crossfade and headphone effects before it turns it on.
static inline NSArray<NSNumber *> *SGRQualityChoices(NSString *account, NSInteger stored) {
    NSMutableArray<NSNumber *> *choices = [@[@0, @1, @2, @3] mutableCopy];
    for (NSInteger more = 4; more <= 5; more++) {
        if (stored == more || (more == 4 && account.integerValue >= 1)) [choices addObject:@(more)];
    }
    return choices;
}

UIMenu *SGRQualityMenu(void);
// Another level was picked for the connection in use: until it plays, the chip says what comes next. All on the main thread.
void SGRQualityPicked(NSInteger setting, BOOL cellular);
// Spotify holds the pick now. A level above the one playing starts at once, or when a paused song goes on (PlayerReplay.h).
void SGRQualityTakenUp(NSInteger setting);
// The setting was changed elsewhere, on Spotify's page.
void SGRQualityStored(NSInteger setting, BOOL cellular);
// The pick was for a connection that is no longer the one in use.
void SGRQualityForgetPick(void);
// No network: the song could not be loaded again, so the pick waits for the next one.
void SGRQualityWaitForNext(void);
// Watches for that while a pick waits (PlayerQualityMenu.x).
void SGRQualityWatchConnection(BOOL on, BOOL cellular);
// What it holds, answered on the main thread: the levels for the connection in use, and Spotify's page. Only the page, and why,
// while Data Saver holds the level or Spotify plays on another device.
void SGRQualityOffer(void (^answer)(NSArray<UIMenuElement *> *sections));
