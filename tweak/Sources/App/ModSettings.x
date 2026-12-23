// Settings: a Mod Settings row at the end of Spotify's settings list opens the mod's own page, its rows
// grouped by what they are under a heading each: Look (Redesigned UI's switch, Appearance, Tab bar, App language),
// Screens (Player, Lyrics and DJ in both looks, Home & Library in the native one, Home, Search, Library, Albums and
// Artists in the redesign), Sound (Karaoke, Spatial voice, Audio effects, AutoMix, Vibrations), Outside Spotify (Lock
// screen, Live Activity, AirPods gestures), Advanced (Premium, ads & privacy, Labs, and All flags, a searchable list
// of every flag with an override per flag) and More (Listening stats, and Mod, the build, its updates and links).
// Warnings lead the page with no heading. A row whose page is mostly one setting reads it out beside its chevron. The
// same row leads the side drawer's list (trees/test6.txt), above Your plan, so the page is a tap from
// Home, and holding Home on the tab bar opens it too. The tweaks read the switches when they run, so a
// change shows after Spotify restarts; the tab editor on the Tab bar page applies as soon as the bar lays
// out again.
//
// Tree (trees/settings.txt): SettingsListViewController.view > SettingsListCollectionView of
//   Element_List cells 402x56: 24pt icon at x 12, 13pt white title and 11pt gray subtitle at
//   x 48, 12pt chevron on the right. A pushed page (trees/settings notifications opened.txt) is a
//   UITableView bg #121212: header with an 11pt gray description at (16, 24), 53pt cells with the
#import "Core/SGCore.h"
#import "Shared/Haptics/SGHapticRelay.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Settings/SGModPage.h"
#import "ModSearchPage.h"
#import "Native/Home/Home.h"
#import "Redesigned/Home/Home.h"
#import "Redesigned/Library/Library.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/Flags/Flags.h"
#import "Shared/AudioEffects/AudioEffectsPage.h"
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/LiveActivity/LiveActivity.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/HeadGestures/HeadGestures.h"
#import "Shared/Player/PlayerSettings.h"
#import "Shared/Sing/Sing.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "App/About/About.h"
#import "App/Onboarding/Onboarding.h"
#import "Redesigned/Album/Album.h"
#import "Redesigned/Artist/Artist.h"
#import "Redesigned/Search/Search.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Lyrics/LyricsLook.h"
#import "Pages.h"

static const CGFloat kRowHeight = 56;
static char kRowKey, kInsetKey;

// Each part of Spotify on a tile of its own color, as Settings lists its own, so a row is found by its color.
static SGModRow *pageRow(NSString *title, NSString *symbol, UIColor *color, UIViewController *(^page)(void)) {
    SGModRow *row = SGWithTile(SGIndexedPageRow(title, page), symbol, color);
    row.isNew = ^BOOL { return SGSettingsPageIsNew(title); };
    row.opened = ^{ SGSettingsPageOpened(title); };
    return row;
}

static NSString *onOrOff(BOOL on) { return on ? @"On" : @"Off"; }

static UIViewController *modSettingsPage(void) {
    SGCheckForUpdate(NO);
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];
    // A build the lock screen cannot open leads the page, above the tweaks: it is the one thing here
    // that no switch can put right, and it is worth reading before anything else.
    SGModRow *signing = SGSigningWarningRow();
    NSMutableArray<SGModRow *> *warnings = [NSMutableArray arrayWithArray:SGEnvironmentWarningRows()];
    if (signing) [warnings insertObject:signing atIndex:0];
    // A free Apple ID's week runs out with no warning from iOS, so its date waits here too, not only under Mod.
    if (SGSigningWeekLong()) [warnings addObject:SGWithSymbol(SGSigningExpiryRow(), @"clock.badge.exclamationmark")];
    if (warnings.count) [sections addObject:SGSection(nil, warnings)];

    // The rows of one look are asked again as Redesigned UI is flipped, so the page shows what the restart brings.
    BOOL (^redesigned)(void) = ^BOOL { return SGRedesignedUIStored(); };
    BOOL (^native)(void) = ^BOOL { return !SGRedesignedUIStored(); };

    // A newer Vitrine Addon inside this Vitrine than the one installed: at the top, while it is so. Only the add-on's own
    // answer from SpringBoard makes it so, so only a jailbroken phone with the add-on shows it (SGHapticRelay.h).
    SGModRow *addonUpdate = SGWithTile(SGActionRow(@"Update Vitrine Addon", @"A newer add-on comes with this Vitrine", ^{ SGHapticAddonShareSoon(); }),
                                       @"arrow.down.circle.fill", UIColor.systemBlueColor);
    addonUpdate.visible = ^BOOL { return SGHapticAddonOutdated(); };
    [sections addObject:SGSection(nil, @[addonUpdate])];

    // The tile colors are the system palette's, in dark mode except where SGColorRGB gives a lighter or deeper shade.
    SGModRow *language = pageRow(@"App language", @"globe", SGColorRGB(0x5E5CE6), ^UIViewController *{ return SGLanguagePage(); });
    language.value = ^NSString *{ return SGLanguageSummary(); };
    [sections addObject:SGNotedSection(@"Look", @[
        SGRedesignedUIRow(),
        pageRow(@"Appearance", @"paintpalette.fill", UIColor.systemPurpleColor, ^UIViewController *{ return SGAppearancePage(); }),
        pageRow(@"Tab bar", @"rectangle.bottomthird.inset.filled", UIColor.systemGrayColor, ^UIViewController *{ return SGNavbarPage(); }),
        language,
    ], SGRestartNote)];

    // Home & Library holds only the native look's switches; the redesign has its album and artist pages instead.
    SGModRow *albums = pageRow(@"Albums", @"square.stack.fill", SGColorRGB(0x34C759), ^UIViewController *{ return SGRAlbumSettingsPage(); });
    albums.visible = redesigned;
    SGModRow *artists = pageRow(@"Artists", @"music.mic", SGColorRGB(0x30B0C7), ^UIViewController *{ return SGRArtistSettingsPage(); });
    artists.visible = redesigned;
    SGModRow *home = pageRow(@"Home & Library", @"house.fill", UIColor.systemBrownColor, ^UIViewController *{ return SGHomeSettingsPage(); });
    home.visible = native;
    SGModRow *redesignedHome = pageRow(@"Home", @"house.fill", UIColor.systemBrownColor, ^UIViewController *{ return SGRHomeSettingsPage(); });
    redesignedHome.visible = redesigned;
    SGModRow *search = pageRow(@"Search", @"magnifyingglass", UIColor.systemBlueColor, ^UIViewController *{
        return [[SGModPage alloc] initWithTitle:@"Search" intro:SGRestartNote sections:@[
            SGSection(nil, @[
                SGHideRow(@"Bottom Search", @"Moves the search field to the bottom tab bar.", SGRKeyBottomSearch),
                SGRSearchCodesRow(),
                SGRSearchResultColorRow(),
                SGRSearchTopCardRow(),
                SGRSearchCompletionRow(),
            ]),
        ] footer:nil];
    });
    search.visible = redesigned;
    SGModRow *redesignedLibrary = pageRow(@"Library", @"books.vertical.fill", UIColor.systemIndigoColor, ^UIViewController *{ return SGRLibrarySettingsPage(); });
    redesignedLibrary.visible = redesigned;
    // The player's background and the lyrics' look are the redesign's; an empty value shows the chevron alone.
    SGModRow *player = pageRow(@"Player", @"play.fill", UIColor.systemPinkColor, ^UIViewController *{ return SGPlayerSettingsPage(); });
    player.value = ^NSString *{ return redesigned() ? SGRPlayerBackgroundNames()[(NSUInteger)SGRPlayerBackground()] : @""; };
    SGModRow *lyrics = pageRow(@"Lyrics", @"quote.bubble.fill", UIColor.systemOrangeColor, ^UIViewController *{ return SGLyricsSettingsPage(); });
    lyrics.value = ^NSString *{ return redesigned() ? SGRLyricsLookSummary() : @""; };
    [sections addObject:SGSection(@"Screens", @[
        redesignedHome,
        search,
        redesignedLibrary,
        home,
        player,
        lyrics,
        albums,
        artists,
        pageRow(@"DJ", @"music.mic", SGColorRGB(0x4857D9), ^UIViewController *{ return SGDJSettingsPage(); }),
    ])];

    // Sing and the audio effects work on the sound, so both looks have them; Audio effects says how many are on.
    SGModRow *sing = pageRow(@"Karaoke", @"mic.fill", SGColorRGB(0x8C42B3), ^UIViewController *{ return SGSingSettingsPage(); });
    sing.value = ^NSString *{ return SGSingSummary(); };
    SGModRow *audioEffects = pageRow(@"Audio effects", @"slider.vertical.3", UIColor.systemRedColor, ^UIViewController *{ return SGDSPSettingsPage(); });
    audioEffects.value = ^NSString *{ return SGDSPSummary(); };
    // Spatial voice is Sing's too, and shows where the iPhone reads headphone motion, as on Sing's page.
    SGModRow *spatial = pageRow(@"Spatial voice", @"person.wave.2.fill", SGColorRGB(0x5856D6), ^UIViewController *{ return SGSpatialVoiceSettingsPage(); });
    spatial.value = ^NSString *{ return onOrOff(SGSingSpatial()); };
    spatial.visible = ^BOOL { return SGSingSpatialAvailable(); };
    // AutoMix sets Spotify's own Automix and Crossfade, which its player does under either look.
    SGModRow *autoMix = pageRow(@"AutoMix", @"arrow.triangle.merge", SGColorRGB(0xF05D6C), ^UIViewController *{ return SGAutoMixSettingsPage(); });
    autoMix.value = ^NSString *{ return SGAutoMixSummary(); };
    // Vibrations hook Spotify's own controls and its audio, so they answer under either look.
    SGModRow *vibrations = pageRow(@"Vibrations", @"waveform", UIColor.systemGreenColor, ^UIViewController *{ return SGVibrationsSettingsPage(); });
    vibrations.value = ^NSString *{ return SGVibrationsSummary(); };
    [sections addObject:SGSection(@"Sound", @[sing, spatial, audioEffects, autoMix, vibrations])];

    SGModRow *lockScreen = pageRow(@"Lock screen", @"lock.iphone", SGColorRGB(0x32ADE6), ^UIViewController *{ return SGLockScreenWidgetPage(); });
    // Below iOS 26 its page has no artwork to pick.
    if (@available(iOS 26.0, *)) lockScreen.value = ^NSString *{ return SGLockScreenArtworkSummary(); };
    NSMutableArray<SGModRow *> *outside = [NSMutableArray arrayWithObject:lockScreen];
    // The Live Activity works under both looks, where ActivityKit's card does.
    if (@available(iOS 17.0, *)) {
        SGModRow *liveActivity = pageRow(@"Live Activity", @"iphone", UIColor.systemOrangeColor, ^UIViewController *{ return SGLiveActivitySettingsPage(); });
        liveActivity.value = ^NSString *{ return onOrOff(SGFlag(SGKeyLiveActivity, NO)); };
        [outside addObject:liveActivity];
    }
    SGModRow *headGestures = pageRow(@"AirPods gestures", @"airpods", UIColor.systemCyanColor, ^UIViewController *{ return SGHeadGesturesSettingsPage(); });
    headGestures.value = ^NSString *{ return onOrOff(SGFlag(SGKeyHeadGestures, NO)); };
    [outside addObject:headGestures];
    [sections addObject:SGSection(@"Outside Spotify", outside)];

    SGModRow *mod = pageRow(@"Mod", @"info.circle", SGColorRGB(0x7D7D81), ^UIViewController *{ return SGAboutPage(); });
    mod.value = ^NSString *{ return @(SG_VERSION); };
    [sections addObjectsFromArray:@[
        SGSection(@"Advanced", @[
            pageRow(@"Premium, ads & privacy", @"hand.raised.fill", UIColor.systemBlueColor, ^UIViewController *{ return SGAdsSettingsPage(); }),
            pageRow(@"API keys", @"key.fill", UIColor.systemGrayColor, ^UIViewController *{ return SGAPIKeysPage(); }),
            pageRow(@"Labs", @"testtube.2", UIColor.systemGreenColor, ^UIViewController *{ return SGLabsPage(); }),
            pageRow(@"All flags", @"flag.fill", UIColor.systemOrangeColor, ^UIViewController *{ return SGAllFlagsPage(); }),
        ]),
        SGSection(@"More", @[
            pageRow(@"Listening stats", @"chart.bar.fill", UIColor.systemBlueColor, ^UIViewController *{ return SGListeningStatsPage(); }),
            mod,
        ]),
    ]];
    // These pages own their own data model, rather than SGModPage rows. Index their named controls
    // without instantiating the editors, loading data or enumerating Spotify's full flag table.
    for (SGModSection *section in sections) for (SGModRow *row in section.rows) {
        if ([row.title isEqualToString:@"Audio effects"]) {
            row.searchChildren = NO;
            row.searchAliases = SGDSPSettingsSearchTerms();
        } else if ([row.title isEqualToString:@"Tab bar"]) {
            row.searchChildren = NO;
            row.searchAliases = SGRedesignedUIStored()
                ? SGRNavbarSearchTerms()
                : @[@"Custom navbar", @"Add a tab", @"Split tabs", @"Use Spotify's order"];
        } else if ([row.title isEqualToString:@"All flags"]) {
            row.searchChildren = NO;
            row.searchAliases = @[@"Flag overrides", @"Remote config"];
        } else if ([row.title isEqualToString:@"Player"] && SGRedesignedUIStored()) {
            row.searchAliases = @[@"Background", @"Fluid", @"Animated", @"Visualizer", @"Black", @"Still", @"Colors"];
        }
    }
    SGModPage *page = [[SGModSearchPage alloc] initWithTitle:@"Vitrine" intro:nil sections:sections footer:nil];
    page.tiles = YES;
    return page;
}

#pragma mark - row in the settings list and the side drawer

// The last row of Spotify's settings list, chevron and all, or the first of the side drawer's,
// drawn like the drawer's own rows: no chevron, icon and title 4pt further in.
@interface SGModSettingsRow : UIControl
@property (nonatomic) BOOL drawer;
@end

@implementation SGModSettingsRow {
    UIImageView *_icon;
    UILabel *_title;
    UIImageView *_chevron;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _icon = SGSymbolView(@"slider.horizontal.3", 20, UIImageSymbolWeightRegular, 24);
    _title = [UILabel new];
    _title.text = SGL(@"Mod Settings");
    _title.textColor = UIColor.whiteColor;
    _chevron = SGSymbolView(@"chevron.right", 11, UIImageSymbolWeightSemibold, 12);
    for (UIView *v in @[_icon, _title, _chevron]) [self addSubview:v];
    [self addTarget:self action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _title.font = SGSpotifyListFont(self.drawer);
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height, lead = self.drawer ? 4 : 0;
    _icon.frame = CGRectMake(12 + lead, (height - 24) / 2, 24, 24);
    _title.frame = CGRectMake(48 + lead, 0, width - 96, height);
    _chevron.frame = CGRectMake(width - 24, (height - 12) / 2, 12, 12);
    _chevron.hidden = self.drawer;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.5 : 1;
}

static UINavigationController *navigationIn(UIViewController *page) {
    if ([page isKindOfClass:UINavigationController.class]) return (UINavigationController *)page;
    for (UIViewController *child in page.childViewControllers) {
        UINavigationController *found = navigationIn(child);
        if (found) return found;
    }
    return nil;
}

// The drawer is presented over the app, so its row closes it first and pushes onto the stack it
// was covering, the way the drawer's own rows open their pages.
- (void)open {
    UIViewController *owner = nil;
    for (UIResponder *r = self; r && !owner; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) owner = (UIViewController *)r;
    }
    UIViewController *presenting = self.drawer ? owner.presentingViewController : nil;
    if (!presenting) {
        SGShowPage(owner, modSettingsPage());
        return;
    }
    [presenting dismissViewControllerAnimated:YES completion:^{
        SGShowPage(navigationIn(presenting).topViewController ?: presenting, modSettingsPage());
    }];
}

@end

// The tab bar's controller holds no stack itself; the selected tab's sits among its parent's children.
void SGOpenModSettings(UIView *source) {
    UIViewController *owner = nil;
    for (UIResponder *r = source; r && !owner; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) owner = (UIViewController *)r;
    }
    UINavigationController *nav = nil;
    for (UIViewController *page = owner; page && !nav; page = page.parentViewController) nav = navigationIn(page);
    SGShowPage(nav.topViewController ?: SGTopController(), modSettingsPage());
}

// At the end of the settings list, or above the first row of the drawer's, with the inset for it
// added again whenever Spotify resets the inset.
static void placeRow(UICollectionView *list, SGModSettingsRow *row) {
    // The row took the fallback font if it laid out before the list had rows to read.
    if (SGAdoptFonts(list, row, row.drawer)) [row setNeedsLayout];
    CGFloat bottom = list.contentSize.height;
    row.hidden = !row.drawer && bottom <= 0;
    row.frame = CGRectMake(0, row.drawer ? -kRowHeight : bottom, list.bounds.size.width, kRowHeight);

    UIEdgeInsets inset = list.contentInset;
    NSValue *applied = objc_getAssociatedObject(list, &kInsetKey);
    if (applied && UIEdgeInsetsEqualToEdgeInsets(inset, applied.UIEdgeInsetsValue)) return;
    if (row.drawer) inset.top += kRowHeight;
    else inset.bottom += kRowHeight;
    objc_setAssociatedObject(list, &kInsetKey, [NSValue valueWithUIEdgeInsets:inset], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    list.contentInset = inset;
}

// Media quality, Playback, Account and most of the rest of settings are the same controller class
// as the list they were opened from, which is why the row turned up at the end of all of them.
// What is on the navigation stack is not that controller though: every page in the app is wrapped
// in a MusicAppPageHostingViewController (trees/settings notifications opened.txt), and Spotify
// pushes a settings sub page as a page of its own, leaving the list it came from on the stack
// underneath. So the settings list inside the lowest wrapper that holds one is the list the row
// belongs at the end of, and a controller with no stack to be found on keeps the row rather than
// losing it.
static UIViewController *settingsListIn(UIViewController *page, Class kind) {
    if ([page isKindOfClass:kind]) return page;
    for (UIViewController *child in page.childViewControllers) {
        UIViewController *found = settingsListIn(child, kind);
        if (found) return found;
    }
    return nil;
}

static BOOL isSettingsRoot(UIViewController *list) {
    for (UIViewController *page in list.navigationController.viewControllers) {
        UIViewController *found = settingsListIn(page, list.class);
        if (found) return found == list;
    }
    return YES;
}

// The class of the list the settings row was put on, so other lists' layouts can pass it by.
static Class sg_settingsList;

%hook _TtC21Settings_PlatformImpl26SettingsListViewController
- (void)viewDidLayoutSubviews {
    %orig;
    BOOL root = isSettingsRoot((UIViewController *)self);
    for (UIView *sub in ((UIViewController *)self).view.subviews) {
        if (![sub isKindOfClass:UICollectionView.class]) continue;
        SGModSettingsRow *row = objc_getAssociatedObject(sub, &kRowKey);
        // A page that laid itself out before it was on the stack looked like the list for as long
        // as that took; the row goes again as soon as it can be seen for what it is.
        if (!root) {
            [row removeFromSuperview];
            objc_setAssociatedObject(sub, &kRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            continue;
        }
        if (row) continue;
        sg_settingsList = sub.class;
        row = [[SGModSettingsRow alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(sub, &kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [sub addSubview:row];
    }
}
%end

// The drawer's list (trees/test6.txt: SideDrawerListCollectionView under the profile header, Your
// plan its first cell) is one of several collection views on the page, so it is found by name, and
// its class is kept for the list's own layout below to know it by. Spotify 9.1.78's private class is
// looked up at launch, so the list gets its row on its first layout, even before its controller's.
static NSString *const kDrawerList = @"_TtC23SideDrawer_ListPageImplP33_1D8CA7A9CC41E8D184AF8B9AAE4E684E28SideDrawerListCollectionView";
static Class sg_drawerList;

// Spotify can take the list's subviews away and fill it again while keeping the list itself, so a
// row that has lost its place is put back rather than a second one made.
static void attachDrawerRow(UICollectionView *list) {
    SGModSettingsRow *row = objc_getAssociatedObject(list, &kRowKey);
    if (!row) {
        row = [[SGModSettingsRow alloc] initWithFrame:CGRectZero];
        row.drawer = YES;
        objc_setAssociatedObject(list, &kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (row.superview != list) [list addSubview:row];
}

%hook _TtC23SideDrawer_ListPageImpl18ListViewController
- (void)viewDidLayoutSubviews {
    %orig;
    SGForEachView(((UIViewController *)self).view, ^(UIView *v) {
        if (![v isKindOfClass:UICollectionView.class] || !SGClassNamed(v.class, @"SideDrawerListCollectionView")) return;
        sg_drawerList = v.class;
        attachDrawerRow((UICollectionView *)v);
    });
}
%end

// The lists lay out after their controllers and again whenever their content changes. The drawer's
// can fill after its controller laid out, so its row is made or put back there too. Either list's row
// that Spotify took away with the list's subviews is put back before it is placed.
%hook UICollectionView
- (void)layoutSubviews {
    %orig;
    BOOL drawer = sg_drawerList && [self isKindOfClass:sg_drawerList];
    if (!drawer && !(sg_settingsList && [self isKindOfClass:sg_settingsList])) return;
    if (drawer) attachDrawerRow(self);
    SGModSettingsRow *row = objc_getAssociatedObject(self, &kRowKey);
    if (!row) return;
    if (row.superview != self) [self addSubview:row];
    placeRow(self, row);
}
%end

%ctor {
    sg_drawerList = NSClassFromString(kDrawerList);
    %init;
    SGRequireClasses(@[@"_TtC21Settings_PlatformImpl26SettingsListViewController", @"_TtC23SideDrawer_ListPageImpl18ListViewController"]);
    SGRegisterPages();
    SGCheckSigningOnce();
    SGWatchForUpdates();
}
