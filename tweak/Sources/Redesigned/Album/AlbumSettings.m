#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Redesigned/Kit/SGRHeaderInfo.h"
#import "Redesigned/Kit/SGRMiniatures.h"
#import "Redesigned/Kit/SGRRestingCovers.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Album.h"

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
            SGAppliesAtOnce(SGSwitchRow(@"Animated mini player cover", @"Plays once when the album changes, up to 1 MB each", SGRKeyBarMotion)),
            SGAppliesAtOnce(SGOptionRow(@"Animated covers on Home and Search", @"One at a time when you stop scrolling or typing, only on Wi-Fi", SGRKeyRestingCovers)),
            SGRWithLooks(SGSwitchRow(@"Album notes", @"What Apple Music writes about an album, above its tracks, and its genre", SGRKeyAlbumNotes), SGRMiniatureNoNote, SGRMiniatureNote),
            SGAppliesAtOnce(SGOptionRow(@"Download in Low Data Mode", @"Also for the player and the lock screen", SGKeyMotionLowData)),
        ], @"Only the names of albums and artists are sent to Apple Music. With animated covers on Home and Search, that includes albums that are only on screen and the top result of a search. "
                          @"A cover stays still in Low Power Mode."),
        SGSection(@"Tracks", @[
            SGRWithLooks(SGSwitchRow(@"Track numbers", @"The number of each track, before its title", SGRKeyAlbumTrackNumbers), SGRMiniatureTracks, SGRMiniatureTrackNumbers),
            SGRWithLooks(SGAppliesAtOnce(SGOptionRow(@"Play counts", @"How often each track was played on Spotify, under its title", SGRKeyAlbumPlayCounts)), SGRMiniatureTracks, SGRMiniaturePlayCounts),
            SGFormerly(SGHiddenAtFirstRow(@"Artist under every track", @"Even when it is the album's own", SGRKeyAlbumHideTrackArtists), @"Repeated track artists"),
        ]),
        SGNotedSection(@"Under an album's tracks", @[
            SGHiddenAtFirstRow(@"More by the artist", nil, SGRKeyAlbumHideMoreBy),
            SGHiddenAtFirstRow(@"Related music videos", nil, SGRKeyAlbumHideVideos),
            SGHiddenAtFirstRow(@"Concerts", nil, SGRKeyAlbumHideConcerts),
            SGHiddenAtFirstRow(@"Merch", nil, SGRKeyAlbumHideMerch),
            SGHiddenAtFirstRow(@"You might also like", nil, SGRKeyAlbumHideYouMightLike),
            SGHiddenAtFirstRow(@"Everything else", @"Any other section Spotify sends", SGRKeyAlbumHideOther),
        ], @"Vitrine recognizes sections by their English names. With Spotify in another language, Everything else controls them all."),
    ] footer:nil];
}
