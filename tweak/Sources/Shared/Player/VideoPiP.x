// Picture in Picture for Spotify's videos (music videos and podcasts), under either look, on until switched off.
//
// Spotify's players already hand their layer to an AVPictureInPictureController that starts as the app goes to the
// background; only the surface the video is on has to allow it. On the iPhone that follows the server's
// ios-feature-nowplaying.picture_in_picture, and on the iPad it is never allowed for a music video (both seen on 9.2.10
// in the simulator, 2026-12-22). Only the player's surface is allowed here, not the now playing bar's.
#import "Core/SGCore.h"
#import "PlayerSettings.h"

@interface SPTVideoSurfaceImpl : UIView
@property (nonatomic, copy) NSString *identifier;
@end

%hook SPTVideoSurfaceImpl
- (void)setAllowsPictureInPicture:(BOOL)allows {
    if (!SGInt(SGKeyPictureInPicture, YES)) allows = NO;   // unset after a reset, Spotify's answer stands
    else if (SGEnabled(SGKeyPictureInPicture) && [self.identifier isEqualToString:@"now-playing-view"]) allows = YES;
    %orig(allows);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"SPTVideoSurfaceImpl"]);
}
