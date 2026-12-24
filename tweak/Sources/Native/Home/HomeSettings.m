#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Home.h"
#import "Shared/Flags/Flags.h"

// Grayed out while the gradient is off, and set all the same: it can be made ready before it is turned on.
static SGModRow *choiceRow(NSString *title, SGHomeChoice choice) {
    SGModRow *row = SGPickRow(title, nil, SGHomeChoiceKey(choice), SGHomeChoiceNames(choice), SGHomeChoiceDefault(choice));
    row.dimsWithout = SGKeyHomeGradient;
    return row;
}

UIViewController *SGLibrarySettingsPage(void) {
    return [[SGModPage alloc] initWithTitle:@"Library" intro:nil sections:SGKnownFlags(@[
        SGNotedSection(nil, @[
            SGFlagRow(@"Denser rows", @"ios-feature-yourlibaryx.denser_rows_enabled"),
            SGFlagRow(@"Sort playlists by recently updated", @"ios-feature-yourlibaryx.recently_updated_playlists_sort_enabled"),
            SGFlagRow(@"Sort artists by recently updated", @"ios-feature-yourlibaryx.recently_updated_artists_sort_enabled"),
            SGFlagRow(@"Recents", @"ios-feature-yourlibaryx.recents_enabled"),
            SGFlagRow(@"Recents sort order", @"ios-feature-yourlibaryx.recents_sort_order_enabled"),
            SGFlagRow(@"Library settings", @"ios-feature-yourlibaryx.library_settings_enabled"),
            SGFlagRow(@"Library Pro", @"ios-feature-yourlibaryx.your_library_pro_enabled"),
        ], @"On forces this feature on. Off lets Spotify decide."),
    ]) footer:@"To move a pinned item in Your Library, hold it until it lifts, then drag right away. The order stays on this device."];
}

UIViewController *SGHomeSettingsPage(void) {
    SGModRow *color = SGHomeGradientColorRow();
    color.dimsWithout = SGKeyHomeGradient;
    return [[SGModPage alloc] initWithTitle:@"Home" intro:nil sections:SGKnownFlags(@[
        SGSection(nil, @[
            SGFormerly(SGNeedsRestart(SGOptionRow(@"Gradient", nil, SGKeyHomeGradient)), @"Show"),
            color,
            choiceRow(@"Strength", SGHomeChoiceStrength),
            choiceRow(@"Height", SGHomeChoiceHeight),
        ]),
        // Home stays loaded, so its sections and pills hide or come back only at the next launch.
        SGNotedSection(@"On Home", @[
            SGShownRow(@"Filter pills", nil, SGHideHomePills),
            SGShownRow(@"Shortcuts grid", nil, SGHideHomeShortcuts),
            SGShownRow(@"Promo cards", nil, SGHideHomePromo),
            SGShownRow(@"Preview cards", nil, SGHideHomePreviews),
        ], SGRestartNote),
        SGNotedSection(@"Spotify's own", @[
            SGFlagRow(@"Pull to refresh", @"ios-home-evopage-impl.pull_to_refresh_enabled"),
        ], @"On forces this feature on. Off lets Spotify decide."),
    ]) footer:nil];
}
