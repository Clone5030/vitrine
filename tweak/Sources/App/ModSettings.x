// Settings: a Vitrine settings row above Account in Spotify's settings list opens the mod's own page, its rows
// grouped by what they are under a heading each: Look (Redesigned UI's switch, Appearance, Tab bar, Settings language),
// Screens (Home, Library, Albums, Artists, Player, Lyrics, DJ and Podcasts, with Search in the redesign and Playlists
// in the native look), Sound & vibrations (Karaoke, Stage, Audio effects, AutoMix, Vibrations), Outside Spotify (Lock
// screen, Live Activity, AirPods gestures), Premium, ads & privacy on its own, Advanced (API keys, Labs, and All flags, a searchable list
// of every flag with an override per flag) and More (Listening stats, and About, the build, its updates and links).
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
#import "Shared/Navigation/SafariLinks.h"
#import "Shared/Navigation/TabIcons.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Settings/SGModPage.h"
#import "Settings/SGGlowSwitch.h"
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
#import "Shared/VitrineDJ/VitrineDJ.h"
#import "Shared/Player/PlayerSettings.h"
#import "Shared/Sing/Sing.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "App/About/About.h"
#import "App/Onboarding/Onboarding.h"
#import "Native/Album/Album.h"
#import "Native/Artist/Artist.h"
#import "Native/Playlist/Playlist.h"
#import "Redesigned/Album/Album.h"
#import "Redesigned/Artist/Artist.h"
#import "Redesigned/Search/Search.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Lyrics/LyricsLook.h"
#import "Pages.h"

static const CGFloat kRowHeight = 56;
// The drawer row's pill. Its height leaves 9pt over and under the mark, as much as stands before it, and grows with
// larger text.
static const CGFloat kPillHeight = 116 / 3.0, kPillInset = 8;
static char kRowKey, kInsetKey;

// Each row on a tile of its group's color.
static SGModRow *pageRow(NSString *title, NSString *symbol, UIColor *color, UIViewController *(^page)(void)) {
    SGModRow *row = SGWithTile(SGIndexedPageRow(title, page), symbol, color);
    row.isNew = ^BOOL { return SGSettingsPageIsNew(title); };
    row.opened = ^{ SGSettingsPageOpened(title); };
    return row;
}

// One tile color for each group of the main page (SGLookTile, the first group's, is Pages.h's: Redesigned UI wears it too).
// White on them has a contrast of 3.7:1 or more.
static const NSInteger kLookTile = SGLookTile, kScreensTile = 0x0A78F0, kSoundTile = 0xE0305A, kOutsideTile = 0xDB5F00,
                       kPremiumTile = 0x0B7F8A, kGrayTile = 0x636366;

static NSString *onOrOff(BOOL on) { return on ? @"On" : @"Off"; }

static UIViewController *modSettingsPage(void) {
    SGCheckForUpdate(NO);
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];
    // A build the lock screen cannot open leads the page, above the tweaks: it is the one thing here
    // that no switch can put right, and it is worth reading before anything else.
    SGModRow *signing = SGSigningWarningRow();
    NSMutableArray<SGModRow *> *warnings = [NSMutableArray arrayWithArray:SGEnvironmentWarningRows()];
    if (signing) [warnings insertObject:signing atIndex:0];
    // A free Apple ID's week runs out with no warning from iOS, so its date waits here too, not only under About.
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

    SGModRow *language = pageRow(@"Settings language", @"globe", SGColorRGB(kLookTile), ^UIViewController *{ return SGLanguagePage(); });
    language.value = ^NSString *{ return SGLanguageSummary(); };
    [sections addObject:SGSection(@"Look", @[
        SGRedesignedUIRow(),
        pageRow(@"Appearance", @"paintpalette.fill", SGColorRGB(kLookTile), ^UIViewController *{ return SGAppearancePage(); }),
        pageRow(@"Tab bar & mini player", @"rectangle.bottomthird.inset.filled", SGColorRGB(kLookTile), ^UIViewController *{ return SGNavbarPage(); }),
        language,
    ])];

    // Both looks have a Home, Library, Albums and Artists, each with pages of its own; only the stored look's rows show.
    SGModRow *(^screen)(SGModRow *, BOOL (^)(void)) = ^SGModRow *(SGModRow *row, BOOL (^shows)(void)) {
        row.visible = shows;
        return row;
    };
    SGModRow *nativeHome = screen(pageRow(@"Home", @"house.fill", SGColorRGB(kScreensTile), ^UIViewController *{ return SGHomeSettingsPage(); }), native);
    nativeHome.searchAliases = @[@"Home & Library"];
    SGModRow *search = pageRow(@"Search", @"magnifyingglass", SGColorRGB(kScreensTile), ^UIViewController *{
        SGModRow *inBar = SGFormerly(SGHideRow(@"Search field in the tab bar", SGRSystemTabBarAvailable()
            ? @"In place of the one at the top of the page. Turns off Apple's tab bar" : @"In place of the one at the top of the page", SGRKeyBottomSearch), @"Bottom Search");
        // Apple's bar has no room for it, so each of the two turns the other off (NowPlayingBarSettings.m).
        inBar.changed = ^(BOOL on) {
            if (!on || !SGHidden(SGRKeySystemTabBar)) return;
            SGRestartWillChange(SGRKeySystemTabBar, ^id { return @(SGHidden(SGRKeySystemTabBar)); });
            SGSetEnabled(SGRKeySystemTabBar, NO);
        };
        return [[SGModPage alloc] initWithTitle:@"Search" intro:SGRestartNote sections:@[
            SGSection(nil, @[
                inBar,
                SGRSearchCodesRow(),
                SGRSearchResultColorRow(),
                SGRSearchTopCardRow(),
                SGRSearchCompletionRow(),
            ]),
        ] footer:nil];
    });
    search.visible = redesigned;
    // The player's background and the lyrics' look are the redesign's; an empty value shows the chevron alone.
    SGModRow *player = pageRow(@"Player", @"play.fill", SGColorRGB(kScreensTile), ^UIViewController *{ return SGPlayerSettingsPage(); });
    player.value = ^NSString *{ return redesigned() ? SGRPlayerBackgroundNames()[(NSUInteger)SGRPlayerBackground()] : @""; };
    SGModRow *lyrics = pageRow(@"Lyrics", @"quote.bubble.fill", SGColorRGB(kScreensTile), ^UIViewController *{ return SGLyricsSettingsPage(); });
    lyrics.value = ^NSString *{ return redesigned() ? SGRLyricsLookSummary() : @""; };
    SGModRow *dj = pageRow(@"DJ", @"dot.radiowaves.left.and.right", SGColorRGB(kScreensTile), ^UIViewController *{ return SGDJSettingsPage(); });
    dj.value = ^NSString *{ return onOrOff(SGFlag(SGKeyVitrineDJ, NO)); };
    [sections addObject:SGSection(@"Screens", @[
        screen(pageRow(@"Home", @"house.fill", SGColorRGB(kScreensTile), ^UIViewController *{ return SGRHomeSettingsPage(); }), redesigned),
        nativeHome,
        search,
        screen(pageRow(@"Library", @"books.vertical.fill", SGColorRGB(kScreensTile), ^UIViewController *{ return SGRLibrarySettingsPage(); }), redesigned),
        screen(pageRow(@"Library", @"books.vertical.fill", SGColorRGB(kScreensTile), ^UIViewController *{ return SGLibrarySettingsPage(); }), native),
        screen(pageRow(@"Playlists", @"music.note.list", SGColorRGB(kScreensTile), ^UIViewController *{ return SGPlaylistSettingsPage(); }), native),
        screen(pageRow(@"Albums", @"square.stack.fill", SGColorRGB(kScreensTile), ^UIViewController *{ return SGRAlbumSettingsPage(); }), redesigned),
        screen(SGFormerly(pageRow(@"Albums", @"square.stack.fill", SGColorRGB(kScreensTile), ^UIViewController *{ return SGAlbumSettingsPage(); }), @"Album"), native),
        screen(pageRow(@"Artists", @"music.mic", SGColorRGB(kScreensTile), ^UIViewController *{ return SGRArtistSettingsPage(); }), redesigned),
        screen(SGFormerly(pageRow(@"Artists", @"music.mic", SGColorRGB(kScreensTile), ^UIViewController *{ return SGArtistSettingsPage(); }), @"Artist"), native),
        player,
        lyrics,
        dj,
        pageRow(@"Podcasts", @"mic.badge.plus", SGColorRGB(kScreensTile), ^UIViewController *{ return SGPodcastsSettingsPage(); }),
    ])];

    // Sing and the audio effects work on the sound, so both looks have them; Audio effects says how many are on.
    SGModRow *sing = pageRow(@"Karaoke", @"mic.fill", SGColorRGB(kSoundTile), ^UIViewController *{ return SGSingSettingsPage(); });
    sing.value = ^NSString *{ return SGSingSummary(); };
    SGModRow *audioEffects = pageRow(@"Audio effects", @"slider.vertical.3", SGColorRGB(kSoundTile), ^UIViewController *{ return SGDSPSettingsPage(); });
    audioEffects.value = ^NSString *{ return SGDSPSummary(); };
    SGModRow *stage = pageRow(@"Stage", @"person.wave.2.fill", SGColorRGB(kSoundTile), ^UIViewController *{ return SGStageSettingsPage(YES); });
    stage.value = ^NSString *{ return onOrOff(SGStageOn()); };
    stage.visible = ^BOOL { return SGSingOSSupported(); };
    // AutoMix sets Spotify's own Automix and Crossfade, which its player does under either look.
    SGModRow *autoMix = pageRow(@"AutoMix", @"arrow.triangle.merge", SGColorRGB(kSoundTile), ^UIViewController *{ return SGAutoMixSettingsPage(); });
    autoMix.value = ^NSString *{ return SGAutoMixSummary(); };
    // Vibrations hook Spotify's own controls and its audio, so they answer under either look.
    SGModRow *vibrations = pageRow(@"Vibrations", @"waveform", SGColorRGB(kSoundTile), ^UIViewController *{ return SGVibrationsSettingsPage(); });
    vibrations.value = ^NSString *{ return SGVibrationsSummary(); };
    [sections addObject:SGSection(@"Sound & vibrations", @[sing, stage, audioEffects, autoMix, vibrations])];

    SGModRow *lockScreen = pageRow(@"Lock screen", @"lock.iphone", SGColorRGB(kOutsideTile), ^UIViewController *{ return SGLockScreenWidgetPage(); });
    // Below iOS 26 its page has no artwork to pick.
    if (@available(iOS 26.0, *)) lockScreen.value = ^NSString *{ return SGLockScreenArtworkSummary(); };
    NSMutableArray<SGModRow *> *outside = [NSMutableArray arrayWithObject:lockScreen];
    // The Live Activity works under both looks, where ActivityKit's card does.
    if (@available(iOS 17.0, *)) {
        SGModRow *liveActivity = pageRow(@"Live Activity", @"iphone", SGColorRGB(kOutsideTile), ^UIViewController *{ return SGLiveActivitySettingsPage(); });
        liveActivity.value = ^NSString *{ return onOrOff(SGFlag(SGKeyLiveActivity, NO)); };
        [outside addObject:liveActivity];
    }
    SGModRow *headGestures = pageRow(@"AirPods gestures", @"airpods", SGColorRGB(kOutsideTile), ^UIViewController *{ return SGHeadGesturesSettingsPage(); });
    headGestures.value = ^NSString *{ return onOrOff(SGFlag(SGKeyHeadGestures, NO)); };
    [outside addObject:headGestures];
    if (SGSafariLinksInstalled()) {
        SGSafariLinksSummary();   // Safari answers later, by the time the row is drawn
        SGModRow *safariLinks = pageRow(@"Safari links", @"safari.fill", UIColor.systemBlueColor, ^UIViewController *{ return SGSafariLinksPage(); });
        safariLinks.value = ^NSString *{ return SGSafariLinksSummary() ?: @""; };
        [outside addObject:safariLinks];
    }
    [sections addObject:SGSection(@"Outside Spotify", outside)];

    SGModRow *about = pageRow(@"About", @"info.circle", SGColorRGB(kGrayTile), ^UIViewController *{ return SGAboutPage(); });
    about.value = ^NSString *{ return SGUpdateVersion() ? SGUpdateStatus() : @(SG_VERSION); };
    [sections addObjectsFromArray:@[
        SGSection(nil, @[pageRow(@"Premium, ads & privacy", @"hand.raised.fill", SGColorRGB(kPremiumTile), ^UIViewController *{ return SGAdsSettingsPage(); })]),
        SGSection(@"Advanced", @[
            pageRow(@"API keys", @"key.fill", SGColorRGB(kGrayTile), ^UIViewController *{ return SGAPIKeysPage(); }),
            pageRow(@"Labs", @"testtube.2", SGColorRGB(kGrayTile), ^UIViewController *{ return SGLabsPage(); }),
            pageRow(@"All flags", @"flag.fill", SGColorRGB(kGrayTile), ^UIViewController *{ return SGAllFlagsPage(); }),
        ]),
        SGSection(@"More", @[
            pageRow(@"Listening stats", @"chart.bar.fill", SGColorRGB(kGrayTile), ^UIViewController *{ return SGListeningStatsPage(); }),
            about,
        ]),
    ]];
    // These pages own their own data model, rather than SGModPage rows. Index their named controls
    // without instantiating the editors, loading data or enumerating Spotify's full flag table.
    language.searchAliases = @[@"App language"];
    for (SGModSection *section in sections) for (SGModRow *row in section.rows) {
        if ([row.title isEqualToString:@"Audio effects"]) {
            row.searchChildren = NO;
            row.searchAliases = SGDSPSettingsSearchTerms();
        } else if ([row.title isEqualToString:@"Tab bar & mini player"]) {
            // Its mini player rows are indexed from the page; the tab editor's own controls are named here.
            row.searchAliases = [@[@"Tab bar"] arrayByAddingObjectsFromArray:SGRedesignedUIStored()
                ? SGRNavbarSearchTerms()
                : @[@"Custom tab bar", @"Custom navbar", @"Add a tab", @"Split tabs", @"Start page", @"Double tap and hold", @"Use Spotify's tabs", @"Use Spotify's order"]];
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

// Vitrine's mark in one color: the app icon's ball sliced by reeded glass. Each reed is a lens that turns its strip of
// the ball over, so its curve faces the middle. Four reeds, as more of them run together at this size.
// icons/source/vitrine-mark.svg is the same drawing on the same 24pt grid.
static UIImage *vitrineMark(void) {
    static UIImage *mark;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The right half from the middle out, mirrored for the left: upright on the outside, and falling by `drop` in a
        // quarter ellipse toward the middle. Half heights, in points.
        static const struct { CGFloat tall, drop; } reeds[] = {{10.3, 4.2}, {7.4, 7.4}};
        // Whole pixels at 3x: reeds of 13 and gaps of 5, so the middle gap is centered on a half pixel.
        const CGFloat center = 12 + 1 / 6.0, width = 13 / 3.0, gap = 5 / 3.0, corner = 0.3;
        const int steps = 40;
        UIImage *drawn = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(24, 24)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
            for (int i = 0; i < 2; i++) {
                CGFloat left = gap / 2 + i * (width + gap);
                for (int half = -1; half <= 1; half += 2) {
                    UIBezierPath *reed = [UIBezierPath bezierPath];
                    for (int side = -1; side <= 1; side += 2) {
                        for (int step = 0; step <= steps; step++) {
                            // Drawn smaller by the corner's radius, and a round stroke that wide brings the size back.
                            // Closer steps at the ends, where the curve is steep.
                            CGFloat along = (1 - cos(M_PI * (side < 0 ? step : steps - step) / steps)) / 2;
                            CGFloat x = corner + (width - 2 * corner) * along, inward = 1 - x / width;
                            CGFloat height = reeds[i].tall - reeds[i].drop * (1 - sqrt(1 - inward * inward)) - corner;
                            CGPoint point = CGPointMake(center + half * (left + x), 12 + side * height);
                            if (reed.empty) [reed moveToPoint:point];
                            else [reed addLineToPoint:point];
                        }
                    }
                    [reed closePath];
                    reed.lineWidth = corner * 2;
                    reed.lineJoinStyle = kCGLineJoinRound;
                    [reed fill];
                    [reed stroke];
                }
            }
        }];
        mark = [drawn imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    });
    return mark;
}

// The arrow of Spotify's own rows, in their grey; a system one where Spotify has no such glyph.
static UIView *rowChevron(void) {
    UIColor *grey = SGColorRGB(0xB3B3B3);
    UIView *chevron = SGTabIconView(@"chevronRight", NO, grey);
    if (!chevron || SGTabIconSymbolName(chevron)) {
        chevron = SGSymbolView(@"chevron.right", 16, UIImageSymbolWeightRegular, 16);
        chevron.tintColor = grey;
        chevron.contentMode = UIViewContentModeScaleAspectFit;
    }
    chevron.userInteractionEnabled = NO;
    return chevron;
}

// The row above Account in Spotify's settings list, description, chevron and all, or the first of the side drawer's: there a pill around its
// text with the rainbow of Redesigned UI's switch, and "New version" at its end while GitHub has a newer release. The pill
// starts at the edge of the drawer's profile card (8pt in), and the mark and title stand in the columns of Spotify's
// rows (x 16 and 52; measured on 9.2.10).
@interface SGModSettingsRow : UIControl
@property (nonatomic) BOOL drawer;
@property (nonatomic, readonly) CGFloat height;
@property (nonatomic) CGFloat room;   // what its list's inset has for it
// The title and the description of a row of Spotify's, for the fonts of the row's own.
@property (nonatomic, weak) UILabel *spotifyTitle, *spotifyDetail;
@end

@implementation SGModSettingsRow {
    UIImageView *_icon;
    UILabel *_title;
    UIView *_chevron;
    UILabel *_detail;
    CGFloat _measuredHeight, _measuredWidth;
    UIView *_pill;
    CAShapeLayer *_track;
    SGGlowRing *_ring;
    UILabel *_badge;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _icon = [[UIImageView alloc] initWithImage:vitrineMark()];
    _icon.tintColor = UIColor.whiteColor;
    _title = [UILabel new];
    _title.text = SGL(@"Vitrine settings");
    _title.textColor = UIColor.whiteColor;
    _title.adjustsFontSizeToFitWidth = YES;   // a long translation in large text
    _title.minimumScaleFactor = 0.5;
    for (UIView *v in @[_icon, _title]) [self addSubview:v];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = _title.text;
    [self addTarget:self action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    return self;
}

- (void)setDrawer:(BOOL)drawer {
    _drawer = drawer;
    if (!drawer || _pill) return;
    _pill = [UIView new];
    _pill.userInteractionEnabled = NO;
    // The switch's track, a shape as there: AMOLED turns a background this dark black.
    _track = [CAShapeLayer layer];
    _track.fillColor = SGColorRGB(0x141414).CGColor;
    [_pill.layer addSublayer:_track];
    _ring = [SGGlowRing new];
    _ring.still = YES;
    _ring.washBlur = 12;
    [_pill addSubview:_ring];
    [self insertSubview:_pill atIndex:0];
    _badge = [UILabel new];
    _badge.text = SGL(@"New version");
    _badge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    _badge.textColor = UIColor.blackColor;
    _badge.textAlignment = NSTextAlignmentCenter;
    _badge.backgroundColor = UIColor.whiteColor;
    _badge.layer.cornerRadius = 10;
    _badge.layer.masksToBounds = YES;
    _badge.hidden = YES;
    [self addSubview:_badge];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(readUpdate) name:SGUpdateCheckedNotification object:nil];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self readUpdate];
}

// Asked as the drawer opens and as a check lands, not on each layout: the answer goes through the stored releases.
- (void)readUpdate {
    BOOL hidden = !SGUpdateVersion();
    if (!_badge || _badge.hidden == hidden) return;
    _badge.hidden = hidden;
    self.accessibilityValue = hidden ? nil : _badge.text;
    [self setNeedsLayout];
}

// An even number of pixels at 3x, so the mark in its middle stays on whole ones.
- (CGFloat)pillHeight {
    return MAX(kPillHeight, ceil((SGSpotifyListFont(YES).lineHeight + 12) * 1.5) / 1.5);
}

// Off the row above which this one stands, so a new text size is Spotify's own; read off the list before that.
- (UIFont *)titleFont {
    return self.spotifyTitle.font ?: SGSpotifyListFont(NO);
}

// As Spotify's: 12pt from the edge and from the title, and as large as the text to the nearest 4pt.
- (CGFloat)arrow {
    return round(self.titleFont.pointSize / 4) * 4;
}

// Spotify's rows wrap what does not fit, with 8pt over and under the text and 4pt between the two labels. Measured
// again only for another width or font: the list asks on every frame it scrolls.
- (CGFloat)height {
    if (self.drawer) return kRowHeight + self.pillHeight - kPillHeight;
    if (!_detail) {
        _detail = [UILabel new];
        // The pages' own names, joined as Spotify joins its descriptions.
        _detail.text = [@[SGL(@"Appearance"), SGL(@"Lyrics"), SGL(@"Audio effects")] componentsJoinedByString:@" \u2022 "];
        _detail.textColor = SGColorRGB(0xB3B3B3);
        _title.numberOfLines = _detail.numberOfLines = 0;
        self.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", _title.text, _detail.text];
        [self addSubview:_detail];
    }
    UIFont *title = self.titleFont, *detail = self.spotifyDetail.font ?: _detail.font;
    CGFloat full = self.superview.bounds.size.width, width = full - 48 - self.arrow - 24;
    if (_measuredHeight && width == _measuredWidth && [title isEqual:_title.font] && [detail isEqual:_detail.font]) return _measuredHeight;
    _title.font = title;
    _detail.font = detail;
    _measuredWidth = width;
    CGSize room = CGSizeMake(width, CGFLOAT_MAX);
    BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat x = rtl ? full - 48 - width : 48;
    _title.frame = CGRectMake(x, 8, width, ceil([_title sizeThatFits:room].height));
    _detail.frame = CGRectMake(x, CGRectGetMaxY(_title.frame) + 4, width, ceil([_detail sizeThatFits:room].height));
    return _measuredHeight = CGRectGetMaxY(_detail.frame) + 8;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
    if (!self.drawer) {
        if (!_chevron) [self addSubview:_chevron = rowChevron()];
        CGFloat arrow = self.arrow;
        _icon.frame = SGMirrored(self, CGRectMake(12, (height - 24) / 2, 24, 24));
        CGRect end = SGMirrored(self, CGRectMake(width - 12 - arrow, (height - arrow) / 2, arrow, arrow));
        // By bounds and center: it points the other way right to left, and a frame set under a transform is undefined.
        _chevron.bounds = CGRectMake(0, 0, arrow, arrow);
        _chevron.center = CGPointMake(CGRectGetMidX(end), CGRectGetMidY(end));
        _chevron.transform = CGAffineTransformMakeScale(end.origin.x < width / 2 ? -1 : 1, 1);
        return;
    }
    _title.font = SGSpotifyListFont(YES);
    // The pill stands on the foot of the row, against the 16pt the profile card keeps above itself.
    CGFloat tall = self.pillHeight, top = height - tall, middle = top + tall / 2;
    CGFloat badge = _badge.hidden ? 0 : ceil(_badge.intrinsicContentSize.width) + 14;
    CGFloat after = badge ? 10 + badge + 9 : 12;   // from the title's end to the pill's; its font leaves 2pt more
    CGFloat text = MIN(ceil(_title.intrinsicContentSize.width), width - kPillInset - after - 52);
    _icon.frame = SGMirrored(self, CGRectMake(16, middle - 12, 24, 24));
    _title.frame = SGMirrored(self, CGRectMake(52, top, text, tall));
    _badge.frame = SGMirrored(self, CGRectMake(52 + text + 10, middle - 10, badge, 20));
    _pill.frame = SGMirrored(self, CGRectMake(kPillInset, top, 52 + text + after - kPillInset, tall));
    _ring.cornerRadius = tall / 2;
    _ring.frame = _pill.bounds;
    if (!CGRectEqualToRect(_track.bounds, _pill.bounds)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _track.frame = _pill.bounds;
        // Half the rim in, so the fill does not show past it.
        _track.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(_pill.bounds, 1, 1) cornerRadius:tall / 2].CGPath;
        [CATransaction commit];
    }
}

// The room beside the pill is not the button, nor is the first row of Spotify's under it.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.drawer) return [super pointInside:point withEvent:event];
    return CGRectContainsPoint(CGRectIntersection(CGRectInset(_pill.frame, -8, -8), self.bounds), point);
}

// VoiceOver taps the middle of what it is told the element covers: the row's middle can lie past a short pill's end.
- (CGRect)accessibilityFrame {
    return self.drawer ? UIAccessibilityConvertFrameToScreenCoordinates(_pill.frame, self) : [super accessibilityFrame];
}

- (BOOL)accessibilityActivate {
    [self open];
    return YES;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.5 : 1;
}

static UINavigationController *navigationIn(UIViewController *page) {
    if ([page isKindOfClass:UINavigationController.class]) return (UINavigationController *)page;
    // An iPhone Duo's tab bar controller has every tab's stack among its children.
    if ([page isKindOfClass:UITabBarController.class]) return navigationIn(((UITabBarController *)page).selectedViewController);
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

// The item of the first row in the settings list that opens a page (Account), kept on the list: over it stand the
// quick access tiles, which are gone from the list's cells once scrolled away.
static const void *kAnchorKey = &kAnchorKey;

static BOOL opensPage(UICollectionViewCell *cell) {
    UIView *content = cell.contentView;
    if (SGClassNamed(content.class, @"RootNavigationElement") || SGClassNamed(cell.class, @"RootNavigationElement")) return YES;
    for (UIView *v in cell.subviews) if (SGClassNamed(v.class, @"RootNavigationElement")) return YES;
    return NO;
}

// The y the row's foot stands at: the top of Account, or of the list where no such row is found. The room for the row is
// the list's top inset, so the cells before Account move up into it and Spotify's layout stays as it is. They are
// moved up rather than the others down because the list drops a cell by where its layout has it: the ones moved up
// leave the screen before that.
static CGFloat settingsRowFoot(UICollectionView *list, SGModSettingsRow *row, CGFloat height) {
    NSArray<UICollectionViewCell *> *cells = list.visibleCells;
    NSIndexPath *anchor = objc_getAssociatedObject(list, &kAnchorKey);
    NSIndexPath *first = nil;   // the first cell in the list now, whichever it is
    NSIndexPath *page = nil;
    UICollectionViewCell *pageCell = nil;
    for (UICollectionViewCell *cell in cells) {
        NSIndexPath *path = [list indexPathForCell:cell];
        if (!path) continue;
        if (!first || [path compare:first] == NSOrderedAscending) first = path;
        if ((!page || [path compare:page] == NSOrderedAscending) && opensPage(cell)) page = path, pageCell = cell;
    }
    // With a cell before it in sight, or none to be had, it is the first of its kind.
    BOOL leads = page && ([first compare:page] == NSOrderedAscending || (page.section == 0 && page.item == 0));
    // Another replaces it only when it comes earlier, or when the row there is no such row any more: a row of another
    // kind further down, first in sight, would lead the ones after it just so.
    UICollectionViewCell *held = anchor ? [list cellForItemAtIndexPath:anchor] : nil;
    if (leads && (!anchor || [page compare:anchor] == NSOrderedAscending || (held && !opensPage(held)))) {
        anchor = page;
        objc_setAssociatedObject(list, &kAnchorKey, anchor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (pageCell && !row.spotifyDetail) {
        __block UILabel *title = nil, *detail = nil;
        SGForEachView(pageCell, ^(UIView *v) {
            UILabel *label = [v isKindOfClass:UILabel.class] ? (UILabel *)v : nil;
            if (!label.text.length) return;
            if (!detail || label.font.pointSize < detail.font.pointSize) detail = label;
            if (!title || label.font.pointSize > title.font.pointSize) title = label;
        });
        row.spotifyTitle = title;
        row.spotifyDetail = detail;
    }
    BOOL there = anchor && anchor.section < list.numberOfSections && anchor.item < [list numberOfItemsInSection:anchor.section];
    CGFloat foot = there ? CGRectGetMinY([list layoutAttributesForItemAtIndexPath:anchor].frame) : 0;
    CGAffineTransform up = CGAffineTransformMakeTranslation(0, -height);
    for (UICollectionViewCell *cell in cells) {
        NSIndexPath *path = there ? [list indexPathForCell:cell] : nil;
        CGAffineTransform wanted = path && [path compare:anchor] == NSOrderedAscending ? up : CGAffineTransformIdentity;
        if (!CGAffineTransformEqualToTransform(cell.transform, wanted)) cell.transform = wanted;
    }
    return foot;
}

// Takes the row off a settings list that turned out to be a page's, with the room made for it.
static void removeSettingsRow(UICollectionView *list, SGModSettingsRow *row) {
    if (!row) return;
    [row removeFromSuperview];
    for (UICollectionViewCell *cell in list.visibleCells) cell.transform = CGAffineTransformIdentity;
    NSValue *applied = objc_getAssociatedObject(list, &kInsetKey);
    UIEdgeInsets inset = list.contentInset;
    if (applied && UIEdgeInsetsEqualToEdgeInsets(inset, applied.UIEdgeInsetsValue)) {
        inset.top -= row.room;
        list.contentInset = inset;
    }
    objc_setAssociatedObject(list, &kInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(list, &kAnchorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(list, &kRowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Above Account in the settings list, or above the first row of the drawer's, with the inset for it added again
// whenever Spotify resets the inset.
static void placeRow(UICollectionView *list, SGModSettingsRow *row) {
    // The row took the fallback font if it laid out before the list had rows to read.
    if (SGAdoptFonts(list, row, row.drawer)) [row setNeedsLayout];
    row.hidden = !row.drawer && list.contentSize.height <= 0;
    CGFloat height = row.height;
    CGFloat foot = row.drawer ? 0 : settingsRowFoot(list, row, height);
    // Right to left, UIKit turns the list over sideways and each cell back. The row is no cell, and turns itself back.
    UIView *page = list.superview;
    BOOL over = [list convertPoint:CGPointMake(1, 0) toView:page].x < [list convertPoint:CGPointZero toView:page].x;
    row.transform = CGAffineTransformMakeScale(over ? -1 : 1, 1);
    row.bounds = CGRectMake(0, 0, list.bounds.size.width, height);
    row.center = CGPointMake(list.bounds.size.width / 2, foot - height / 2);

    UIEdgeInsets inset = list.contentInset;
    NSValue *applied = objc_getAssociatedObject(list, &kInsetKey);
    BOOL kept = applied && UIEdgeInsetsEqualToEdgeInsets(inset, applied.UIEdgeInsetsValue);
    CGFloat more = kept ? height - row.room : height;   // the row grew or shrank with the text size
    if (fabs(more) < 0.01) return;
    row.room = height;
    inset.top += more;
    objc_setAssociatedObject(list, &kInsetKey, [NSValue valueWithUIEdgeInsets:inset], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL atTop = !row.drawer && !list.isDragging && list.contentOffset.y <= 0.5 - list.adjustedContentInset.top;
    list.contentInset = inset;
    // The settings list does not follow its inset, and would open with the tiles under the header.
    if (atTop) list.contentOffset = CGPointMake(list.contentOffset.x, -list.adjustedContentInset.top);
}

// Media quality, Playback, Account and most of the rest of settings are the same controller class
// as the list they were opened from, which is why the row turned up at the end of all of them.
// What is on the navigation stack is not that controller though: every page in the app is wrapped
// in a MusicAppPageHostingViewController (trees/settings notifications opened.txt), and Spotify
// pushes a settings sub page as a page of its own, leaving the list it came from on the stack
// underneath. So the settings list inside the lowest wrapper that holds one is the list the row
// belongs in, and a controller with no stack to be found on keeps the row rather than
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
            removeSettingsRow((UICollectionView *)sub, row);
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
