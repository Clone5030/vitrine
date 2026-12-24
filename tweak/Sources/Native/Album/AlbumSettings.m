#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Album.h"

UIViewController *SGAlbumSettingsPage(void) {
    NSArray<SGModSection *> *sections = @[
        SGSection(@"Header", @[
            SGOptionRow(@"Artwork background", nil, SGKeyAlbumBackdrop),
            SGShownRow(@"Explore (video deck)", nil, SGHideAlbumExplore),
            SGShownRow(@"Add to library", nil, SGHideAlbumAddTo),
            SGShownRow(@"Download", nil, SGHideAlbumDownload),
            SGShownRow(@"More options", nil, SGHideAlbumMore),
        ]),
        SGNotedSection(@"On the page", @[
            SGShownRow(@"More by the artist", nil, SGHideAlbumMoreBy),
            SGShownRow(@"Related music videos", nil, SGHideAlbumVideos),
            SGShownRow(@"Concerts", nil, SGHideAlbumConcerts),
            SGShownRow(@"Merch", nil, SGHideAlbumMerch),
            SGShownRow(@"You might also like", nil, SGHideAlbumYouMightLike),
        ], @"Works only with Spotify in English."),
    ];
    return [[SGModPage alloc] initWithTitle:@"Albums" intro:nil sections:sections footer:nil];
}
