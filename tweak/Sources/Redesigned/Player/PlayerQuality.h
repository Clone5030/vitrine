// The streaming quality between the two times of the redesigned player (PlayerQuality.x, issue 164). Foundation
// only, so harness/player-quality can check the names on the Mac.
#import <Foundation/Foundation.h>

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
