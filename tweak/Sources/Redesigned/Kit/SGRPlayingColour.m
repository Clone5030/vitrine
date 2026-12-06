#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "SGRBridges.h"
#import "SGRPalette.h"
#import "SGRTokens.h"
#import "SGRPlayingColour.h"

NSNotificationName const SGRPlayingColourDidChangeNotification = @"spotifyglass.redesign.playingColourDidChange";

static UIColor *sg_colour;
// The picture sg_colour is of, or is being read for.
static NSString *sg_picture;

// The picture without how it was had: a screen's copy of the cover and the fetched one are the same cover, and
// SGRNowPlayingArtwork's identity ends in "#" and the way it was had.
static NSString *pictureOf(NSString *identity) {
    NSRange mark = [identity rangeOfString:@"#" options:NSBackwardsSearch];
    return mark.location == NSNotFound ? identity : [identity substringToIndex:mark.location];
}

static void post(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGRPlayingColourDidChangeNotification object:nil];
}

static void refresh(void) {
    NSString *identity = nil;
    // The published artwork outlives the track: it is the player's only while a track is in it.
    UIImage *image = SGURIString(SGPlayerState().track.URI) ? SGRNowPlayingArtwork(NULL, &identity) : nil;
    NSString *picture = image ? pictureOf(identity) : nil;
    if (picture == sg_picture || [picture isEqualToString:sg_picture]) return;
    sg_picture = picture;
    if (!picture) {
        sg_colour = nil;
        post();
        return;
    }
    [SGRPalette tintForImage:image surface:SGRElevated(UIColor.blackColor) strong:YES completion:^(UIColor *tint) {
        // Another cover was published while this one was read.
        if (![picture isEqualToString:sg_picture]) return;
        // Not read: forgotten, so the next report tries it again.
        if (!tint) {
            sg_picture = nil;
            return;
        }
        sg_colour = tint;
        post();
    }];
}

// Called for the track and the pause, not for the position.
@interface SGRPlayingColourFollower : NSObject <SGPlayerStateObserver>
@end

@implementation SGRPlayingColourFollower
- (void)playerStateDidChange:(SPTPlayerState *)state {
    refresh();
}
@end

UIColor *SGRPlayingColour(void) {
    static SGRPlayingColourFollower *follower;
    if (!follower) {
        follower = [SGRPlayingColourFollower new];
        SGAddPlayerStateObserver(follower);
        [NSNotificationCenter.defaultCenter addObserverForName:SGRNowPlayingArtworkDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            refresh();
        }];
        // A cover may be published already.
        refresh();
    }
    return sg_colour;
}
