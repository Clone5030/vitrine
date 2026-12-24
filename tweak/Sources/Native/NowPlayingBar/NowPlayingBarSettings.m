#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "NowPlayingBar.h"

UIViewController *SGNowPlayingBarSettingsPage(void) {
    return [[SGModPage alloc] initWithTitle:@"Mini player" intro:SGRestartNote sections:@[
        SGSection(nil, @[
            SGFormerly(SGShownRow(@"Device button", nil, SGHideBarConnect), @"Hide the device button"),
            SGFormerly(SGShownFlagRow(@"Like button", @"ios-feature-nowplayingbar.add_button"), @"Save button"),
        ]),
        SGNotedSection(@"Spotify's own", @[
            SGFlagRow(@"Two lines of track info", @"ios-feature-nowplayingbar.two_lines_information_unit"),
            SGFlagRow(@"Queue badge", @"ios-feature-nowplayingbar.queue_badge"),
            SGFlagRow(@"Hold and drag to resize", @"ios-feature-nowplayingbar.hold_and_drag_to_resize"),
            SGFlagRow(@"Video in the mini player", @"ios-feature-nowplaying.video_in_miniplayer"),
            SGFlagRow(@"Bar to cover art animation", @"ios-feature-nowplaying.bartocoverart_animation_enabled"),
            SGFlagRow(@"Mini player transition animations", @"ios-feature-nowplaying.miniplayer_transition_animations"),
        ], @"On forces this feature on. Off lets Spotify decide."),
    ] footer:nil];
}
