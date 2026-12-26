// The now playing bar's rows of the redesign, the Mini player section of the Tab bar & mini player page
// (Redesigned/Navbar/NavbarSettings.m puts them there).
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Kit/SGRMiniatures.h"
#import "Redesigned/Navbar/Navbar.h"
#import "NowPlayingBar.h"

NSArray<SGModRow *> *SGRNowPlayingBarRows(void) {
    // The tab bar reads the switch as each scroll goes; a bar minimized when it goes off grows back at once.
    SGModRow *minimize = SGFormerly(SGSwitchRow(@"Minimize on scroll", @"The bar shrinks in between two tabs as you scroll down", SGRKeyNavbarMinimize), @"Apple Music style");
    minimize.changed = ^(BOOL on) {
        SGRUIKitTabBarMinimizeChanged();
        if (!on) {
            SGRSetTabBarScrollSquish(0, NO);
            SGRSetTabBarMinimized(NO, NO);
        }
        SGRRefreshTabBar();
        SGRNowPlayingBarFollowTabBar();
    };
    // What the switches say until they are set, which is what the bar does.
    BOOL slim = SGRBarSlim(nil);
    SGModRow *nextButton = (slim ? SGSwitchRow : SGOptionRow)(@"Next button", @"Skip forward button next to play", SGRKeyBarNextButton);
    SGRWithLooks(nextButton, SGRMiniatureBar, SGRMiniatureBarNext);
    nextButton.changed = ^(BOOL on) {
        SGRRefreshNowPlayingBar();
    };
    SGModRow *progressBar = SGSwitchRow(@"Progress bar", @"Playback progress line along the bottom edge", SGRKeyBarProgress);
    SGRWithLooks(progressBar, SGRMiniatureBar, SGRMiniatureBarProgress);
    progressBar.changed = ^(BOOL on) {
        SGRRefreshNowPlayingBar();
    };
    SGModRow *compactBar = (SGRBarCompactByDefault(nil) ? SGSwitchRow : SGOptionRow)(@"Compact mini player", @"A slimmer bar with smaller artwork. Also makes the minimized tab bar smaller", SGRKeyBarCompact);
    SGRWithLooks(compactBar, SGRMiniatureBar, SGRMiniatureBarCompact);
    compactBar.changed = ^(BOOL on) {
        SGRRefreshTabBar();
        SGRRefreshNowPlayingBar();
    };
    SGModRow *artworkShape = SGPickRow(@"Artwork shape", @"Cover art shape on the mini player",
                                         SGRKeyBarArtworkShape,
                                         @[@"Rounded square", @"Circle"],
                                         slim ? SGRBarArtworkShapeRoundedSquare : SGRBarArtworkShapeCircle);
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
    // Turned off under the native look, or here before the button had a key of its own, it is Spotify's flag that is off.
    id likeFlag = SGFlagOverride(SGRBarLikeFlag);
    BOOL likeHidden = slim || (likeFlag && ![likeFlag boolValue]);
    SGModRow *like = (likeHidden ? SGHiddenAtFirstRow : SGShownRow)(@"Like button", @"On the full mini player", SGRHideBarLike);
    like.searchTerms = [like.searchTerms arrayByAddingObjectsFromArray:@[@"Add button", @"Save button"]];
    like = SGFormerly(like, @"Hide the like button");
    like.changed = ^(BOOL on) {
        // Turned off under the native look, or here before the button had a switch of its own.
        if (on && SGFlagOverride(SGRBarLikeFlag)) SGSetFlagOverride(SGRBarLikeFlag, nil);
        SGRRefreshNowPlayingBar();
    };
    SGModRow *motion = SGAppliesAtOnce(SGSwitchRow(@"Animated mini player cover", @"Plays once when the album changes, up to 1 MB each", SGRKeyBarMotion));
    motion.info = @"Only the names of albums and artists are sent to Apple Music. The cover stays still in Low Power Mode.";
    NSMutableArray<SGModRow *> *rows = [NSMutableArray arrayWithObject:minimize];
    BOOL uikit = SGRUIKitTabBarOn();
    if (SGRSystemTabBarAvailable()) {
        SGModRow *apple = SGNeedsRestart(SGOptionRow(@"Apple's tab bar", @"iOS draws and shrinks the bar, not Vitrine. Turns off the search field in it", SGRKeySystemTabBar));
        // Search's field needs the mod's own bar, so each of the two turns the other off (App/ModSettings.x).
        apple.changed = ^(BOOL on) {
            if (!on || !SGHidden(SGRKeyBottomSearch)) return;
            SGRestartWillChange(SGRKeyBottomSearch, ^id { return @(SGHidden(SGRKeyBottomSearch)); });
            SGSetEnabled(SGRKeyBottomSearch, NO);
        };
        [rows addObject:apple];
    }
    if (expandOnUp) [rows addObject:expandOnUp];
    if (scrollSquish && !uikit) [rows addObject:scrollSquish];
    if (keepMinimized && !uikit) [rows addObject:keepMinimized];
    if (!uikit) [rows addObject:compactBar];   // UIKit's place for the mini player has one height
    [rows addObjectsFromArray:@[
        progressBar,
        nextButton,
        artworkShape,
        motion,
        connect,
        inlineConnect,
        like,
    ]];
    return rows;
}
