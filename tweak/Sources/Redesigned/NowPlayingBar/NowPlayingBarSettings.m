// The now playing bar's rows of the redesign, the Mini player section of the Player page
// (Redesigned/Player/PlayerSettings.m puts them there).
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Kit/SGRMiniatures.h"
#import "Redesigned/Navbar/Navbar.h"
#import "NowPlayingBar.h"

NSArray<SGModRow *> *SGRNowPlayingBarRows(void) {
    // The tab bar reads the switch as each scroll goes; a bar minimized when it goes off grows back at once.
    SGModRow *minimize = SGFormerly(SGSwitchRow(@"Minimize on scroll", @"The bar shrinks in between two tabs as you scroll down", SGRKeyNavbarMinimize), @"Apple Music style");
    minimize.changed = ^(BOOL on) {
        if (!on) {
            SGRSetTabBarScrollSquish(0, NO);
            SGRSetTabBarMinimized(NO, NO);
        }
        SGRRefreshTabBar();
        SGRNowPlayingBarFollowTabBar();
    };
    SGModRow *nextButton = SGOptionRow(@"Next button", @"Skip forward button next to play", SGRKeyBarNextButton);
    SGRWithLooks(nextButton, SGRMiniatureBar, SGRMiniatureBarNext);
    nextButton.changed = ^(BOOL on) {
        SGRRefreshNowPlayingBar();
    };
    SGModRow *progressBar = SGSwitchRow(@"Progress bar", @"Playback progress line along the bottom edge", SGRKeyBarProgress);
    SGRWithLooks(progressBar, SGRMiniatureBar, SGRMiniatureBarProgress);
    progressBar.changed = ^(BOOL on) {
        SGRRefreshNowPlayingBar();
    };
    SGModRow *compactBar = SGOptionRow(@"Compact mini player", @"A slimmer bar with smaller artwork. Also makes the minimized tab bar smaller", SGRKeyBarCompact);
    SGRWithLooks(compactBar, SGRMiniatureBar, SGRMiniatureBarCompact);
    compactBar.changed = ^(BOOL on) {
        SGRRefreshTabBar();
        SGRRefreshNowPlayingBar();
    };
    SGModRow *artworkShape = SGPickRow(@"Artwork shape", @"Cover art shape on the mini player",
                                         SGRKeyBarArtworkShape,
                                         @[@"Rounded square", @"Circle"],
                                         SGRBarArtworkShapeCircle);
    artworkShape.choiceNotes = @[
        @"Continuous rounded square matching Apple Music.",
        @"Circular cover art matching the classic Vitrine look.",
    ];
    artworkShape.chosen = ^(NSInteger index) {
        SGRRefreshNowPlayingBar();
    };
    // The capsule bar (iOS < 26) only: the glass bar always comes back as the page is scrolled up.
    SGModRow *expandOnUp = SGRLegacyTabBarOn() ? SGOptionRow(@"Expand on scroll up", @"Off: only at the top of the page or on a tap on a tab", SGRKeyNavbarExpandOnScrollUp) : nil;
    expandOnUp.waitsOn = SGRKeyNavbarMinimize;
    SGModRow *scrollSquish = !SGRLegacyTabBarOn() ? SGOptionRow(@"Scroll squish", @"Compresses the bar before minimizing", SGRKeyNavbarScrollSquish) : nil;
    scrollSquish.waitsOn = SGRKeyNavbarMinimize;
    scrollSquish.changed = ^(BOOL on) {
        if (!on) SGRSetTabBarScrollSquish(0, NO);
    };
    SGModRow *keepMinimized = !SGRLegacyTabBarOn() ? SGSwitchRow(@"Stay minimized in player", @"Keep the bar minimized when opening the player", SGRKeyNavbarKeepMinimized) : nil;
    keepMinimized.waitsOn = SGRKeyNavbarMinimize;
    SGModRow *inlineConnect = SGOptionRow(@"Device button when minimized", @"On the bar between the tabs", SGRKeyBarInlineConnect);
    inlineConnect.waitsOn = SGRKeyNavbarMinimize;
    inlineConnect.changed = ^(BOOL on) {
        SGRRefreshNowPlayingBar();
    };
    SGModRow *connect = SGFormerly(SGShownRow(@"Device button", @"On the full mini player", SGRHideBarConnect), @"Hide the device button");
    connect.changed = ^(BOOL on) {
        SGRRefreshNowPlayingBar();
    };
    NSMutableArray<SGModRow *> *rows = [NSMutableArray arrayWithObject:minimize];
    if (expandOnUp) [rows addObject:expandOnUp];
    if (scrollSquish) [rows addObject:scrollSquish];
    if (keepMinimized) [rows addObject:keepMinimized];
    [rows addObjectsFromArray:@[
        compactBar,
        progressBar,
        nextButton,
        artworkShape,
        connect,
        inlineConnect,
        // Spotify's own flag for the bar's save button, forced off: Spotify leaves the button out.
        SGFormerly(SGShownFlagRow(@"Like button", @"ios-feature-nowplayingbar.add_button"), @"Hide the like button"),
    ]];
    return rows;
}
