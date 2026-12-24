// Apple Music's animated cover over the still one, outside the album page and the player: in the mini player
// (NowPlayingBar/BarMotion.m) and on Home and in Search (SGRRestingCovers.h). It plays through once, muted, and the still cover is
// back: one that went on would draw the eye, and the battery, for as long as the page is open. One plays at a time in the
// whole app. The still cover stays under it, so nothing shows until the clip has a frame, and what Spotify copies of the
// screen (renderInContext:) has the still one.
//
// Threading: main thread only.
#import <UIKit/UIKit.h>

@interface SGRMovingCover : UIView
// Plays `file` over `still`, filling it, and cut as `still` cuts what is in it. The one that plays elsewhere goes.
+ (instancetype)play:(NSURL *)file over:(UIView *)still;
// The one that plays now, nil for none.
+ (instancetype)playing;
// Whether a cover in `view` may move now: on screen, the app in front, the player closed and not on its way, and neither
// Reduce Motion, Low Power Mode, Auto-Play Video Previews off nor a hot phone against it. One that plays goes as soon as
// this ends.
+ (BOOL)mayPlayIn:(UIView *)view;
@property (nonatomic, readonly) NSTimeInterval played;   // seconds into the clip
@property (nonatomic, readonly) BOOL ranOut;             // the clip came to its end
// The frame it is on fades away over `duration`; at once for 0.
- (void)leaveOver:(NSTimeInterval)duration;
@end

// The one that played has ended or been sent away; none plays as this is posted. Main thread, object nil.
extern NSNotificationName const SGRMovingCoverDidEndNotification;
