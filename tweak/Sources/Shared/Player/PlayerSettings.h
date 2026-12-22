// Settings of the player that hold for either look.
#import <UIKit/UIKit.h>

UIViewController *SGLockScreenWidgetPage(void);

// Switch to video hidden from the player under either look (VideoSwitch.x), off until switched on.
#define SGKeyHideVideoSwitch @"spotifyglass.hide.videoSwitch"

// A video keeps playing in the system's small window outside Spotify, under either look (VideoPiP.x). On until switched off.
#define SGKeyPictureInPicture @"spotifyglass.pictureInPicture"

// A tap on the cover opens Spotify's full screen cover unless this is on, under either look: each look's
// handleTap hook on CoverArtTiltView (PlayerGestures.x) returns before Spotify's. Off until switched on.
#define SGKeyHideFullScreenCover @"spotifyglass.hide.fullScreenCover"

// Long pauses in podcasts and audiobooks play shorter, under either look (TrimSilence.x). Off until switched on.
#define SGKeyTrimSilence @"spotifyglass.trimSilence"
#define SGKeyTrimSilenceSaved @"spotifyglass.trimSilence.saved"   // seconds
void SGTrimSilenceChanged(void);

@class SGModSection;
SGModSection *SGTrimSilenceSection(void);
SGModSection *SGDJSettingsSection(void);
