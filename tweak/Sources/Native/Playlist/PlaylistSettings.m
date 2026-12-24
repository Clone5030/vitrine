#import "Settings/SGModPage.h"
#import "Playlist.h"

UIViewController *SGPlaylistSettingsPage(void) {
    return [[SGModPage alloc] initWithTitle:@"Playlists" intro:nil sections:@[
        SGSection(@"Header", @[
            SGOptionRow(@"Artwork background", nil, SGKeyPlaylistBackdrop),
            SGShownRow(@"Cover artwork", nil, SGHidePlaylistArtwork),
            SGShownRow(@"Description", nil, SGHidePlaylistDescription),
            SGShownRow(@"Creator and collaborators", nil, SGHidePlaylistCreator),
            SGShownRow(@"Length and saves", nil, SGHidePlaylistLength),
        ]),
        SGSection(@"Buttons", @[
            SGShownRow(@"Video", nil, SGHidePlaylistVideo),
            SGShownRow(@"Add to library", nil, SGHidePlaylistAddTo),
            SGShownRow(@"Download", nil, SGHidePlaylistDownload),
            SGShownRow(@"Share", nil, SGHidePlaylistShare),
            SGFormerly(SGShownRow(@"More options", nil, SGHidePlaylistMore), @"More"),
        ]),
        SGSection(@"Above the tracks", @[
            SGShownRow(@"Curation pills", nil, SGHidePlaylistPills),
            SGShownRow(@"Find and sort bar", nil, SGHidePlaylistFind),
        ]),
    ] footer:nil];
}
