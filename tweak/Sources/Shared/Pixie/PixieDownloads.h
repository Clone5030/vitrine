// Pixie's functions that either look calls: the player menu's track download and the artist header's picker.
// Pixie (SpotifyAudioProbe.dylib) may not be in the IPA, so they are found with dlsym.
#import <UIKit/UIKit.h>

// Whether Pixie is loaded with its artist download picker.
BOOL SGPixieCanShowArtistDownloads(void);
// Presents Pixie's download picker for the artist at `uri` over `presenter`. Main thread.
void SGPixieShowArtistDownloads(NSString *uri, NSString *name, UIViewController *presenter);

// Whether Pixie is loaded and `uri` is a Spotify track it can download (not an episode, a local file or the DJ).
BOOL SGPixieCanDownloadTrack(NSString *uri);
// Starts Pixie's download of `uri` and shows each status line in Pixie's banner. Main thread.
void SGPixieDownloadTrack(NSString *uri, NSString *title);

typedef NS_ENUM(NSInteger, SGPixieTrackState) {
    SGPixieTrackUnknown,        // Pixie could not read it in time: offer Download as before
    SGPixieTrackNotDownloaded,  // includes a failed or expired download, which a new download fixes
    SGPixieTrackDownloading,    // downloading, waiting, or waiting for a redownload
    SGPixieTrackDownloaded,
};
// Asks Pixie for the track's download state. `done` runs once on the main thread, with Unknown when Pixie has
// not answered within `timeout` seconds.
void SGPixieReadTrackState(NSString *uri, NSTimeInterval timeout, void (^done)(SGPixieTrackState state));
