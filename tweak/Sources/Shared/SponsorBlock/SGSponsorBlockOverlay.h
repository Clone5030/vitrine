// Colored segment overlay for Spotify's Now Playing progress bar.
// Ported from EeveeSpotify Reincarnated (GPL-3.0).

#import <UIKit/UIKit.h>

@interface SGSponsorBlockOverlay : NSObject

// As the slider comes on screen, and whenever its look changed.
+ (void)attachToSlider:(UIView *)slider;
// From its layout, 20 times a second while a song plays: for a slider attached before.
+ (void)sliderLaidOut:(UIView *)slider;
+ (void)refreshAll;

@end
