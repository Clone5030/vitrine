#import <stdatomic.h>
#import "PlayerVoice.h"

NSNotificationName const SGPlayerVoiceDidChangeNotification = @"SGPlayerVoiceDidChange";

static atomic_bool sSpeaks;

BOOL SGPlayerVoice(void) { return atomic_load(&sSpeaks); }

void SGPlayerSetVoice(BOOL speaks) {
    if (atomic_exchange(&sSpeaks, speaks) == speaks) return;
    [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerVoiceDidChangeNotification object:nil];
}

SPTPlayerState *SGPlayerVoiceShown(SPTPlayerState *state) {
    if (!SGPlayerVoice() || !state.track) return state;
    static NSDictionary *metadata;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The cover of Spotify's own DJ, which Home shows too (DJArtwork.x).
        NSString *cover = @"https://lexicon-assets.spotifycdn.com/Your-DJ-Cover-Art-300.png";
        metadata = @{@"is_narration": @"true", @"title": @"DJ", @"artist_name": @"", @"album_title": @"",
                     @"image_small_url": cover, @"image_url": cover, @"image_large_url": cover, @"image_xlarge_url": cover};
    });
    id track = [(id<NSCopying>)state.track copyWithZone:nil], shown = [(id<NSCopying>)state copyWithZone:nil];
    [track setValue:metadata forKey:@"metadata"];
    [shown setValue:track forKey:@"track"];
    // With no length the player shows no time, and nothing on its bar moves.
    for (NSString *key in @[@"positionAsOfTimestamp", @"playbackSpeed", @"duration"]) [shown setValue:@0 forKey:key];
    return shown;
}
