// Spotify's progress bar (NowPlaying_ECMKit.ProgressBar.Slider, a UISlider: the line on the now playing bar and the
// bar of the full screen player) gets the song's position 20 times a second, and lays itself out and is drawn again
// each time. A song of three minutes moves it six pixels a second. The line lies at the bottom of the screen: a frame
// that changes it together with something further up has all between them drawn again, the glass included, so on Home
// it was most of the drawing. Here the bar takes a position only once it is a pixel further, or a second, so what
// reads the bar (VoiceOver, a finger taking hold) is never more than that behind on a long episode.
#import "Core/SGCore.h"

%hook _TtCO17NowPlaying_ECMKit11ProgressBar6Slider
- (void)setValue:(float)value {
    UISlider *bar = (UISlider *)self;
    // The range is the song's length in seconds.
    CGFloat pixels = bar.bounds.size.width * bar.traitCollection.displayScale;
    if (pixels > 0 && fabsf(value - bar.value) < MIN(1, (bar.maximumValue - bar.minimumValue) / pixels) && !bar.tracking) return;
    %orig;
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtCO17NowPlaying_ECMKit11ProgressBar6Slider"]);
}
