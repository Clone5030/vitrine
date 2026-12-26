// The redesign's Home page of Mod Settings: Top picks and where its cards come from, what stays on Home, and
// one switch per shelf Home has shown lately (HomeShelves.m). Every switch is read as Home lays out, so a
// change needs a restart (SGRestartNote).
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGMotion.h"
#import "Home.h"

static NSString *const kFirstShelf = @"First shelf";

UIViewController *SGRHomeSettingsPage(void) {
    NSArray<NSString *> *shelves = SGRHomeShelvesSeen();
    NSArray<NSString *> *sources = [@[kFirstShelf] arrayByAddingObjectsFromArray:shelves];
    SGModRow *from = SGMenuRow(@"Cards from", sources, ^NSString *{ return SGRHomeTopPicksFrom() ?: kFirstShelf; }, ^(NSInteger index) {
        SGRestartWillChange(SGRKeyHomeTopPicksFrom, ^id { return SGRHomeTopPicksFrom(); });
        if (index == 0) [NSUserDefaults.standardUserDefaults removeObjectForKey:SGRKeyHomeTopPicksFrom];
        else [NSUserDefaults.standardUserDefaults setObject:sources[(NSUInteger)index] forKey:SGRKeyHomeTopPicksFrom];
        SGPrefsChanged();
    });
    SGModRow *look = SGFormerly(SGSwitchRow(@"Styled Home", @"Top picks, tinted shortcuts and a glass title", SGRKeyHomeLook), @"Home look");
    SGModRow *topPicks = SGRHomeTopPicksRow();
    topPicks.waitsOn = SGRKeyHomeLook;
    from.waitsOn = SGRKeyHomeTopPicks;
    SGModRow *colour = SGSwitchRow(@"Color behind Top picks", nil, SGRKeyHomeTopPicksColour);
    colour.waitsOn = SGRKeyHomeTopPicks;
    SGModRow *heading = SGOptionRow(@"Show Top picks heading", @"The shelf's own heading over its cards", SGRKeyHomeTopPicksHeading);
    heading.waitsOn = SGRKeyHomeTopPicks;
    SGModRow *glass = SGOptionRow(@"Glass shortcut tiles", @"The tiles are clear Liquid Glass, without their cover's color", SGRKeyHomeGlassTiles);
    glass.waitsOn = SGRKeyHomeLook;
    // The wash lives with the Home look (HomeHeader.x).
    SGModRow *playing = SGOptionRow(@"Playing song's color", @"Home takes the color of the song in the player", SGRKeyHomePlayingColour);
    playing.waitsOn = SGRKeyHomeLook;

    NSMutableArray<SGModRow *> *rows = [NSMutableArray array];
    for (NSString *identity in shelves) [rows addObject:SGShownRow(identity, nil, SGRHomeShelfHideKey(identity))];
    if (!rows.count) [rows addObject:SGStatRow(@"None seen yet", ^NSString *{ return @""; })];

    NSMutableArray<SGModRow *> *onHome = [NSMutableArray arrayWithObjects:playing, SGShownRow(@"Shortcuts", nil, SGRKeyHomeHideShortcuts), nil];
    // The title keeps its place with iOS 26's own edge effect (keepTitle, HomeHeader.x).
    if (SGRedesignAvailable()) [onHome addObject:SGOptionRow(@"Title stays on scroll", @"The title, the avatar and the pill stay at the top as Home scrolls under them", SGRKeyHomeKeepTitle)];
    SGModRow *ring = SGOptionRow(@"Keep the Friday ring turning", @"Around the pill at the top, on New Music Friday. Uses more battery", SGRKeyHomeFridayRing);
    ring.info = @"When this is off, the ring turns once when you open Spotify, and again after half an hour away.";
    ring.searchTerms = @[@"New Music Friday", @"Ring", @"Pill", @"Animation", @"Battery"];
    ring.waitsOn = SGRKeyHomeLook;
    [onHome addObject:SGMotionRow(ring)];
    [onHome addObjectsFromArray:@[
        SGOptionRow(@"Song suggestions", @"Spotify's carousel of songs to try, when Home offers one", SGRKeyHomeSongSuggestions),
        SGOptionRow(@"Video and playlist previews", @"The cards that play as Home scrolls", SGRKeyHomePreviews),
    ]];

    return [[SGModPage alloc] initWithTitle:@"Home" intro:SGRestartNote sections:@[
        SGNotedSection(nil, @[look, glass, topPicks, from, colour, heading],
                       @"A shelf Home does not show today leaves Top picks off until it is back."),
        SGSection(@"On Home", onHome),
        SGNotedSection(@"Shelves", rows, @"The shelves Home has shown in the last 30 days. A shelf is known by its heading, so one "
                                         @"Spotify names differently in another language is listed again."),
    ] footer:nil];
}
