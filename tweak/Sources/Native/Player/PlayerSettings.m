// The native player's settings: Spotify's own player screen and the parts of it to hide, and the queue
// and devices flags. The Player page that holds them is App/Pages.m's.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "NowPlaying.h"
#import "Shared/Flags/Flags.h"

NSArray<SGModSection *> *SGNativePlayerScreenSections(NSArray<SGModRow *> *shared) {
    return @[
        SGSection(@"Player screen", @[
            SGOptionRow(@"Artwork background", nil, SGKeyPlayerBackdrop),
            SGOptionRow(@"Glass header buttons", nil, SGKeyPlayer),
            SGFormerly(SGShownFlagRow(@"Canvas", @"ios-feature-canvas.canvas_enabled"), @"Disable Canvas"),
        ]),
        SGSection(@"On the player", [@[
            SGWithPartSymbol(SGShownRow(@"Lyrics preview", nil, SGHideLyricsInline), @"quote.bubble"),
            SGWithPartSymbol(SGShownRow(@"Shuffle", nil, SGHideShuffle), @"shuffle"),
            SGWithPartSymbol(SGShownRow(@"Repeat", nil, SGHideRepeat), @"repeat"),
            SGWithPartSymbol(SGShownRow(@"Add to playlist", nil, SGHideAddTo), @"plus.circle"),
            SGWithPartSymbol(SGShownRow(@"Queue", nil, SGHideQueue), @"list.bullet"),
            SGWithPartSymbol(SGShownRow(@"Share", nil, SGHideShare), @"square.and.arrow.up"),
            SGWithPartSymbol(SGShownRow(@"Connect to a device", nil, SGHideConnect), @"hifispeaker"),
        ] arrayByAddingObjectsFromArray:shared]),
        SGSection(@"Cards below the player", @[
            SGWithPartSymbol(SGShownRow(@"Lyrics", nil, SGHideLyricsCard), @"quote.bubble"),
            SGWithPartSymbol(SGShownRow(@"About the artist", nil, SGHideAboutArtist), @"person.crop.square"),
            SGWithPartSymbol(SGShownRow(@"Related videos", nil, SGHideRelatedVideos), @"play.rectangle"),
            SGWithPartSymbol(SGShownRow(@"SongDNA", nil, SGHideSongDNA), @"point.3.connected.trianglepath.dotted"),
            SGWithPartSymbol(SGShownRow(@"Live events", nil, SGHideLiveEvents), @"ticket"),
            SGWithPartSymbol(SGShownRow(@"Explore the artist", nil, SGHideExploreArtist), @"safari"),
            SGWithPartSymbol(SGShownRow(@"Credits", nil, SGHideCredits), @"list.bullet.rectangle"),
            SGWithPartSymbol(SGShownRow(@"Merch", nil, SGHideMerch), @"bag"),
            SGWithPartSymbol(SGShownRow(@"Recommendations", nil, SGHideRecommendations), @"star"),
        ]),
        SGNotedSection(@"Spotify's own", @[
            SGFlagRow(@"Sheet style player", @"ios-feature-nowplaying.sheet_style_npv"),
            SGFlagRow(@"Redesigned header", @"ios-feature-nowplaying.new_redesign_header_with_context_menu_enabled"),
            SGFlagRow(@"New progress slider", @"ios-feature-encoreexperiments.new_npv_slider_enabled"),
            SGFlagRow(@"Expand the sticky header on tap", @"ios-feature-nowplaying.expand_sticky_header_on_tap"),
        ], @"On forces this feature on. Off lets Spotify decide."),
    ];
}

SGModRow *SGGlassLyricsRow(void) {
    return SGOptionRow(@"Glass lyrics", nil, SGKeyLyricsCard);
}

UIViewController *SGQueueSettingsPage(void) {
    return [[SGModPage alloc] initWithTitle:@"Queue & devices" intro:SGRestartNote sections:SGKnownFlags(@[
        SGSection(@"Bottom sheets", @[
            SGFlagRow(@"Queue as a bottom sheet", @"ios-feature-nowplaying.bottom_sheet_queue_enabled"),
            SGFlagRow(@"Connect as a bottom sheet", @"ios-feature-nowplaying-elements.enable_connect_bottom_sheet"),
            SGFlagRow(@"Connect sheet from the video switcher", @"ios-playbackcontrol-audiovideoswitcher-impl.enable_connect_bottom_sheet"),
        ]),
        SGSection(@"Queue", @[
            SGFlagRow(@"Queue flip transition", @"ios-feature-nowplaying.queue_flip_transition_enabled"),
            SGFlagRow(@"Play next in the context menu", @"ios-feature-queue.is_play_next_context_menu_enabled"),
            // Its name on 9.2.10; a build shows the row of the name its Spotify has.
            SGFlagRow(@"Play next in the context menu", @"ios-feature-queue.is_play_next_in_context_menus_enabled"),
        ]),
    ]) footer:@"On forces this feature on. Off lets Spotify decide."];
}
