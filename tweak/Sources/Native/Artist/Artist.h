// Artist: parts of the artist page hidden one switch each (Artist.x). An unset switch is off.
#import <UIKit/UIKit.h>

#define SGKeyArtistPhotoFade @"spotifyglass.artistPhotoFade"

#define SGHideArtistExplore @"spotifyglass.hide.artistExplore"
#define SGHideArtistFollow @"spotifyglass.hide.artistFollow"
#define SGHideArtistMore @"spotifyglass.hide.artistMore"
#define SGHideArtistShuffle @"spotifyglass.hide.artistShuffle"
#define SGHideArtistVerified @"spotifyglass.hide.artistVerified"
#define SGHideArtistListeners @"spotifyglass.hide.artistListeners"

#define SGHideArtistTabBar @"spotifyglass.hide.artistTabBar"

#define SGHideArtistLikedSongs @"spotifyglass.hide.artistLikedSongs"
#define SGHideArtistPopular @"spotifyglass.hide.artistPopular"
#define SGHideArtistPick @"spotifyglass.hide.artistPick"
#define SGHideArtistReleases @"spotifyglass.hide.artistReleases"
#define SGHideArtistFeaturing @"spotifyglass.hide.artistFeaturing"
#define SGHideArtistVideos @"spotifyglass.hide.artistVideos"
#define SGHideArtistAbout @"spotifyglass.hide.artistAbout"
#define SGHideArtistPlaylists @"spotifyglass.hide.artistPlaylists"
#define SGHideArtistFansAlsoLike @"spotifyglass.hide.artistFansAlsoLike"
#define SGHideArtistAppearsOn @"spotifyglass.hide.artistAppearsOn"
#define SGHideArtistDiscoveredOn @"spotifyglass.hide.artistDiscoveredOn"

UIViewController *SGArtistSettingsPage(void);   // opened from the Home & Library page

// Native action-row button; called by the existing artist header layout hooks.
void SGArtistUpdateDownloads(UIView *header);
