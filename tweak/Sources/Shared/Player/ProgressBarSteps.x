// Spotify's progress bar (NowPlaying_ECMKit.ProgressBar.Slider, a UISlider: the line on the now playing bar and the
// bar of the full screen player) gets the song's position 20 times a second, and lays itself out and is drawn again
// each time. A song of three minutes moves it six pixels a second. The line lies at the bottom of the screen: a frame
// that changes it together with something further up has all between them drawn again, the glass included, so on Home
// it was most of the drawing. Here the bar takes a position only once it is a pixel further, or a second, so what
// reads the bar (VoiceOver, a finger taking hold) is never more than that behind on a long episode.
//
// The position comes from a display link (NowPlaying_ElementsImpl.DurationTrackerImpl) whose only reader builds the
// state of the bar and the times beside it anew, and writes both times out with NSDateComponentsFormatter: most of
// what the main thread does while the player is open, where two or three such links run: the player's, the now playing
// bar's under it on some versions, and one for a view in no window, which sets the times and leaves its bar alone. A
// tick that would show the same two seconds and the same pixel is left out whole. A new player state and a seek change
// what is compared, so their next tick runs. Buffering shows from a timer of Spotify's own.
#import "Core/SGCore.h"
#import "PlayerState.h"

// Whether `value` shows on the bar. One that has no width yet takes a step a second.
static BOOL moves(UISlider *bar, float value) {
    // The range is the song's length in seconds.
    CGFloat pixels = bar.bounds.size.width * bar.traitCollection.displayScale;
    return bar.tracking || fabsf(value - bar.value) >= (pixels > 0 ? MIN(1, (bar.maximumValue - bar.minimumValue) / pixels) : 1);
}

// What a display link last showed, and the bar it moves.
@interface SGShownPosition : NSObject
@property (nonatomic, weak) UISlider *bar;
@property (nonatomic, weak) SPTPlayerState *state;
@property (nonatomic) double second, secondsLeft;
@end
@implementation SGShownPosition
@end

static SGShownPosition *sg_ticking;

%hook _TtCO17NowPlaying_ECMKit11ProgressBar6Slider
- (void)setValue:(float)value {
    UISlider *bar = (UISlider *)self;
    sg_ticking.bar = bar;
    if (bar.bounds.size.width > 0 && !moves(bar, value)) return;
    %orig;
}
%end

%hook _TtC23NowPlaying_ElementsImplP33_DF1AB6997AA3B81D0CB076B1262C83C211WeakWrapper
- (void)displayLinkFired:(CADisplayLink *)link {
    static char key;
    id<SGNowPlayingPlayer> player = SGNowPlayingPlayer();
    SPTPlayerState *state = player.playerState;
    double position = player.position, second = floor(position), secondsLeft = floor(fabs(player.duration - position));
    SGShownPosition *shown = objc_getAssociatedObject(link, &key);
    UISlider *bar = shown.bar;
    if (state && state == shown.state && second == shown.second && secondsLeft == shown.secondsLeft && !(bar && moves(bar, position))) return;
    if (!shown) objc_setAssociatedObject(link, &key, shown = [SGShownPosition new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    shown.state = state;
    shown.second = second;
    shown.secondsLeft = secondsLeft;
    sg_ticking = shown;
    %orig;
    sg_ticking = nil;
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtCO17NowPlaying_ECMKit11ProgressBar6Slider",
                       @"_TtC23NowPlaying_ElementsImplP33_DF1AB6997AA3B81D0CB076B1262C83C211WeakWrapper"]);
}
