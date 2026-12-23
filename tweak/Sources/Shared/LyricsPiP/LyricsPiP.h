// The song's lyrics in the system's Picture in Picture window, over other apps, under either look. Started from the
// player's ⋯ or, when the page's switch is on, by leaving Spotify with the lyrics open.
#import <UIKit/UIKit.h>

@class SGModRow;

// SGLyricsPiPShape, an index into SGLyricsPiPTextScales, and SGLyricsPiPBackground (SGLyricsPiPFrame.h).
#define SGKeyLyricsPiPShape @"spotifyglass.lyricsPiP.shape"
#define SGKeyLyricsPiPTextSize @"spotifyglass.lyricsPiP.textSize"
#define SGKeyLyricsPiPBackground @"spotifyglass.lyricsPiP.background"
// Off by default.
#define SGKeyLyricsPiPAuto @"spotifyglass.lyricsPiP.auto"

// A menu's item that starts the window, or closes it while it is up. nil where there is nothing to start: a device
// without Picture in Picture, lyrics not read in this launch, a song without timed lyrics, an ad, an episode, or a
// video, which has the window for itself (Shared/Player/VideoPiP.x).
UIAction *SGLyricsPiPAction(void);
// The lyrics on screen, kept weakly, the last one told being the one meant: with the switch on, leaving Spotify while
// `lyrics` is in a window starts the window. Main thread.
void SGLyricsPiPWatch(UIView *lyrics);
// The window redraws in what the page now says. Main thread.
void SGLyricsPiPSettingsChanged(void);

// The Lyrics page's row, which opens the window's own page (LyricsPiPSettings.m).
SGModRow *SGLyricsPiPSettingsRow(void);
