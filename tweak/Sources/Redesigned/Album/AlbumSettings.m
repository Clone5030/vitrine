#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Redesigned/Kit/SGRHeaderInfo.h"
#import "Redesigned/Kit/SGRMiniatures.h"
#import "Album.h"

static SGModRow *drawn(SGModRow *row, SGRMiniature kind) {
    row.thumbnail = ^UIImage *(CGSize size) { return SGRMiniatureImage(kind, size); };
    return row;
}

UIViewController *SGRAlbumSettingsPage(void) {
    // An album without the disc has the cover picked on the Appearance page.
    SGRMiniature cover = SGEnabled(SGRKeyFullBleedCovers) ? SGRMiniatureFullCover : SGRMiniatureSquareCover;
    return [[SGModPage alloc] initWithTitle:@"Albums" intro:SGRestartNote sections:@[
        SGSection(nil, @[
            SGRWithLooks(SGAppliesAtOnce(SGOptionRow(@"CD cover", @"A square cover with a disc of it that slides out from behind; "
                                                     @"an animated cover still fills the top", SGRKeyAlbumDisc)), cover, SGRMiniatureDiscCover),
        ]),
        SGNotedSection(@"Apple Music", @[
            SGSwitchRow(@"Animated covers", @"At the top of an album that has one, about 5 MB each", SGRKeyAlbumMotion),
            drawn(SGSwitchRow(@"Album notes", @"What Apple Music writes about an album, under its tracks, and its genre", SGRKeyAlbumNotes), SGRMiniatureNote),
            SGAppliesAtOnce(SGOptionRow(@"Download in Low Data Mode", nil, SGKeyMotionLowData)),
        ], @"Only the album's name is sent to Apple Music. A cover stays still in Low Power Mode."),
        SGSection(@"Tracks", @[
            drawn(SGSwitchRow(@"Track numbers", @"The number of each track, before its title", SGRKeyAlbumTrackNumbers), SGRMiniatureTrackNumbers),
            drawn(SGAppliesAtOnce(SGOptionRow(@"Play counts", @"How often each track was played on Spotify, under its title", SGRKeyAlbumPlayCounts)), SGRMiniaturePlayCounts),
        ]),
        SGSection(@"Hide on an album's page", @[
            SGSwitchRow(@"Repeated track artists", @"The artist under a track when it is the album's own", SGRKeyAlbumHideTrackArtists),
        ]),
        SGNotedSection(@"Hide under an album's tracks", @[
            SGSwitchRow(@"More by the artist", nil, SGRKeyAlbumHideMoreBy),
            SGSwitchRow(@"Related music videos", nil, SGRKeyAlbumHideVideos),
            SGSwitchRow(@"Concerts", nil, SGRKeyAlbumHideConcerts),
            SGSwitchRow(@"Merch", nil, SGRKeyAlbumHideMerch),
            SGSwitchRow(@"You might also like", nil, SGRKeyAlbumHideYouMightLike),
            SGSwitchRow(@"Everything else", @"Any other section Spotify sends", SGRKeyAlbumHideOther),
        ], @"Sections are told apart by their English names. With Spotify in another language, Everything else "
           @"covers them all."),
    ] footer:nil];
}
