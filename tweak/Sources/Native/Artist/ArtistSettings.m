#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Artist.h"

UIViewController *SGArtistSettingsPage(void) {
    NSArray<SGModSection *> *sections = @[
        SGSection(@"Photo", @[
            SGOptionRow(@"Fade into a blur", nil, SGKeyArtistPhotoFade),
        ]),
        SGSection(@"Header", @[
            SGShownRow(@"Explore (video deck)", nil, SGHideArtistExplore),
            SGShownRow(@"Follow", nil, SGHideArtistFollow),
            SGShownRow(@"More options", nil, SGHideArtistMore),
            SGShownRow(@"Shuffle", nil, SGHideArtistShuffle),
            SGShownRow(@"Verified badge", nil, SGHideArtistVerified),
            SGShownRow(@"Monthly listeners", nil, SGHideArtistListeners),
        ]),
        SGSection(@"Tabs", @[
            SGFormerly(SGShownRow(@"Music, Video and Merch tabs", nil, SGHideArtistTabBar), @"Hide the tab bar"),
        ]),
        SGNotedSection(@"On the page", @[
            SGShownRow(@"Songs you liked", nil, SGHideArtistLikedSongs),
            SGShownRow(@"Popular", nil, SGHideArtistPopular),
            SGShownRow(@"Artist pick", nil, SGHideArtistPick),
            SGShownRow(@"Popular releases", nil, SGHideArtistReleases),
            SGShownRow(@"Featuring", nil, SGHideArtistFeaturing),
            SGShownRow(@"Music videos", nil, SGHideArtistVideos),
            SGShownRow(@"About", nil, SGHideArtistAbout),
            SGShownRow(@"Artist playlists", nil, SGHideArtistPlaylists),
            SGShownRow(@"Fans also like", nil, SGHideArtistFansAlsoLike),
            SGShownRow(@"Appears on", nil, SGHideArtistAppearsOn),
            SGShownRow(@"Discovered on", nil, SGHideArtistDiscoveredOn),
        ], @"Works only with Spotify in English."),
        SGNotedSection(@"Spotify's own", @[
            SGFlagRow(@"Share button in the header", @"ios-creator-impl.share_in_action_row_enabled_artist"),
            SGFlagRow(@"More options in the navigation bar", @"ios-creator-impl.context_menu_in_navigation_bar_enabled_artist"),
            SGFlagRow(@"Top collaborators", @"ios-creator-impl.is_top_collaborators_enabled"),
            SGFlagRow(@"Artist facts", @"ios-creator-impl.is_artist_facts_enabled"),
        ], @"On forces this feature on. Off lets Spotify decide."),
    ];
    return [[SGModPage alloc] initWithTitle:@"Artists" intro:nil sections:sections footer:nil];
}
