// The redesign's Player page in Mod Settings (App/Pages.m opens it in place of the native look's).
//
// It leads with a card of the player as the now playing track shows on it: the background chosen on the
// page edge to edge, and over its foot the cover, the title and the artist (gliding when too long) and how
// far the track has played. The progress is where the track was when the page appeared. With no track, the
// card shows the last one played (Shared/Player/SGLastTrack.h), its cover fetched and its Canvas looked up
// as the playing one's would be, and with none ever played, Not Playing over a gradient of the accent.
//
// The background is the player's own: a field of the same kind (Still, Colors, Fluid), for Animated
// the clip the player is playing (SGRPlayerMotionPreview) in place of the field, or, while the player has
// none, the playing track's clip looked up for the card while it is on screen, Fluid until it comes in and
// for a track with none, as in the player; the clip crosses over the field as it arrives, its poster first
// while its video decodes. And for Visualizer the hills over Fluid held still (SGRPlayerVisualiserPreview),
// moving with the song. It moves under the field's own conditions (in a window, Spotify in front, Reduce
// Motion and Low Power Mode off).
//
// The Background row (BackgroundPictures.m) has a swatch of each background, which scroll sideways, so a name is whole
// in every language, and under them what the one picked does. The Player style row (Theme/SkinPictures.m) has small
// players instead, the Standard one over the background picked. While another style is picked, a row says where the
// background still shows.
//
// Under the header: the rows that follow the choice (Animated's sources and its Low Data Mode switch; Fluid's
// five sliders and their Reset, for Animated and the Visualizer too, which show Fluid, which the card and the player follow as they move, SGRFluid.h), the Mini
// player section (Redesigned/NowPlayingBar/NowPlayingBarSettings.m), then the sections either look shares.
//
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGMotion.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRFlow.h"
#import "Redesigned/Kit/SGRFluid.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/Player/SGLastTrack.h"
#import "Player.h"
#import "PlayerChorus.h"
#import "PlayerQuality.h"
#import "Redesigned/Theme/PlayerSkin.h"

// The card's height as a share of its width, kept between the two bounds.
static const CGFloat kCardAspect = 0.5, kCardMinHeight = 168, kCardMaxHeight = 220;
static const CGFloat kCardRadius = 26;   // continuous, the radius of the page's own cards and then some
static const CGFloat kCardPadding = 16, kCoverSide = 64;

@interface SGRPlayerShowcase : UIView <SGPlayerStateObserver>
- (void)reloadTrack;
- (void)reloadBackgroundAnimated:(BOOL)animated;
- (void)reloadCover;
@end

@implementation SGRPlayerShowcase {
    SGRArtworkField *_field;
    UIView *_motion, *_visualiser;
    UIView *_fill;   // the cover over the card's top with Full width, nil without
    UIImageView *_cover;
    SGMarqueeLabel *_title, *_artist;
    UIView *_progress, *_progressFill;
    CGFloat _position;
    UIImage *_artwork;   // the cover shown, nil while the placeholder is
    NSString *_artworkOf;   // the last track whose cover the card asked for
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.clipsToBounds = YES;
    self.layer.cornerRadius = kCardRadius;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.backgroundColor = SGRNeutralField();
    self.userInteractionEnabled = NO;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitImage;
    self.accessibilityLabel = SGL(@"Player preview");

    _field = [[SGRArtworkField alloc] initWithFrame:frame];
    _field.showsBackdrop = YES;
    [self addSubview:_field];

    _cover = [UIImageView new];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES;
    _cover.layer.cornerCurve = kCACornerCurveContinuous;
    _cover.tintColor = SGRTertiary();
    _cover.backgroundColor = SGRSolidGlassFill();
    _cover.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightRegular];
    [self addSubview:_cover];

    // The card reads as one image; the words glide as the player's own do.
    _title = [SGMarqueeLabel new];
    _title.textColor = SGRPrimary();
    _title.isAccessibilityElement = NO;
    [self addSubview:_title];
    _artist = [SGMarqueeLabel new];
    _artist.textColor = SGRSecondary();
    _artist.isAccessibilityElement = NO;
    _title.partner = _artist;
    _artist.partner = _title;
    [self addSubview:_artist];

    // The player's slider as it is drawn at rest: a track, and in it a fill up to where the song is.
    _progress = [UIView new];
    _progress.backgroundColor = [UIColor colorWithWhite:1 alpha:0.2];
    _progress.clipsToBounds = YES;
    _progressFill = [UIView new];
    _progressFill.backgroundColor = SGRPrimary();
    [_progress addSubview:_progressFill];
    [self addSubview:_progress];

    [self readFonts];
    SGAddPlayerStateObserver(self);
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(artworkChanged) name:SGRNowPlayingArtworkDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(photoLoaded) name:SGRPlayerPhotoDidLoadNotification object:nil];
    [self reloadTrack];
    [self reloadBackgroundAnimated:NO];
    [self reloadCover];
    return self;
}

// The shape and size the player's cover has, on the card's.
- (void)reloadCover {
    _cover.layer.cornerRadius = SGRPlayerCoverRadius() > 0 ? 8 : 0;
    CGFloat scale = SGRPlayerCoverSize() / 100.0;
    _cover.transform = CGAffineTransformMakeScale(scale, scale);
    [self reloadFill];
}

// Full width as the player has it: the cover over the card's top, under the hills, and none beside the words. A clip covers it.
- (void)reloadFill {
    BOOL fills = _artwork && SGRPlayerCoverFillsFor(SGShownTrackNow().uri);
    _cover.hidden = fills;
    if (fills && !_motion) {
        _fill = SGRPlayerCoverPreview(_fill, _artwork);
        [self insertSubview:_fill aboveSubview:_field];
    } else {
        [_fill removeFromSuperview];
        _fill = nil;
    }
    [self setNeedsLayout];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)readFonts {
    _title.font = [UIFontMetrics.defaultMetrics scaledFontForFont:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]];
    _artist.font = [UIFontMetrics.defaultMetrics scaledFontForFont:[UIFont systemFontOfSize:15]];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if ([previous.preferredContentSizeCategory isEqualToString:self.traitCollection.preferredContentSizeCategory]) return;
    [self readFonts];
    [self setNeedsLayout];
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    [self reloadTrack];
}

- (void)artworkChanged {
    NSString *identity = nil;
    UIImage *image = SGRNowPlayingArtwork(NULL, &identity);
    if (image) [self showArtwork:image identity:identity];
}

- (void)showArtwork:(UIImage *)image identity:(NSString *)identity {
    static UIImage *placeholder;
    static UIColor *tint;
    if (!image && (!placeholder || ![tint isEqual:SGGreen()])) {
        tint = SGGreen();
        placeholder = SGPlaceholderArtwork(tint);
    }
    _cover.image = image ?: placeholder;
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    [_field setArtwork:_cover.image identity:image ? identity : @"placeholder" animated:self.window != nil];
    _artwork = image;
    [self reloadFill];
}

- (void)reloadTrack {
    SPTPlayerState *state = SGPlayerState();
    SGShownTrack *shown = SGShownTrackNow();
    _title.text = shown.title ?: SGL(@"Not Playing");
    _artist.text = shown.artist ?: @"";
    _position = shown.current && state.duration > 0 ? MIN(1, MAX(0, state.position / state.duration)) : 0;
    // The clip covers the field, and the hills move over it, which then holds still, as in the player.
    _field.motionHeld = state.isPaused || _motion != nil || _visualiser != nil;
    if (shown.current && SGRNowPlayingArtwork(NULL, NULL)) {
        [self artworkChanged];
    } else if (!shown.current && shown.artworkURL) {
        // The last track's cover, the placeholder until it comes.
        NSString *uri = shown.uri;
        if (![_artworkOf isEqualToString:uri]) [self showArtwork:nil identity:nil];
        _artworkOf = uri;
        __weak SGRPlayerShowcase *weakSelf = self;
        SGShownTrackArtwork(shown, ^(UIImage *image) {
            SGRPlayerShowcase *showcase = weakSelf;
            SGShownTrack *now = SGShownTrackNow();
            if (image && !now.current && [now.uri isEqualToString:uri]) [showcase showArtwork:image identity:[@"last:" stringByAppendingString:uri]];
        });
    } else {
        // Nothing ever played, or the playing track's cover still coming.
        _artworkOf = nil;
        [self showArtwork:nil identity:nil];
    }
    [self setNeedsLayout];
}

// The card on screen with Animated and no clip in it: one is looked up, and shown once it is in.
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window && !_motion && SGRPlayerBackground() == SGRPlayerBackgroundAnimated) [self reloadBackgroundAnimated:NO];
}

// The background chosen, read again; a new one crosses over when animated. The clip is the one playing, or
// looked up, when this is called: a track changed while the page shows keeps the last one until the page
// appears again. A clip is looked up only while the card is in a window.
- (void)reloadBackgroundAnimated:(BOOL)animated {
    SGRPlayerBackgroundKind kind = SGRPlayerBackground();
    __weak SGRPlayerShowcase *weakSelf = self;
    void (^arrived)(void) = !self.window ? nil : ^{
        SGRPlayerShowcase *showcase = weakSelf;
        if (showcase.window && !showcase->_motion && SGRPlayerBackground() == SGRPlayerBackgroundAnimated) [showcase reloadBackgroundAnimated:YES];
    };
    void (^apply)(void) = ^{
        SGRPlayerFieldSetBackground(self->_field, kind);
        [self->_motion removeFromSuperview];
        self->_motion = kind == SGRPlayerBackgroundAnimated ? SGRPlayerMotionPreview(arrived) : nil;
        if (self->_motion) [self insertSubview:self->_motion aboveSubview:self->_field];
        [self->_visualiser removeFromSuperview];
        self->_visualiser = kind == SGRPlayerBackgroundVisualiser ? SGRPlayerVisualiserPreview() : nil;
        if (self->_visualiser) [self insertSubview:self->_visualiser aboveSubview:self->_field];
        self->_field.motionHeld = SGPlayerState().isPaused || self->_motion != nil || self->_visualiser != nil;
        [self reloadFill];
    };
    self.accessibilityValue = [NSString stringWithFormat:SGL(@"%@ background"), SGL(SGRPlayerBackgroundNames()[(NSUInteger)kind])];
    if (animated && self.window) {
        // A crossfade, which Reduce Motion keeps: nothing moves.
        [UIView transitionWithView:self duration:SGRCrossfade options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                        animations:apply completion:nil];
    } else {
        apply();
    }
    [self setNeedsLayout];
}

// The page was the first to ask for the picture, which is read off the main thread.
- (void)photoLoaded {
    if (SGRPlayerBackground() == SGRPlayerBackgroundPhoto) [self reloadBackgroundAnimated:YES];
}

// The clip runs from the card's top at its width, as in the player, and its blur comes in from the
// seam under the controls, which on a card this short is over its foot, under the words.
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    CGFloat w = bounds.size.width, h = bounds.size.height;
    _field.frame = bounds;
    _field.backdropHeight = h;
    _motion.frame = bounds;
    _visualiser.frame = bounds;

    CGRect cover = CGRectMake(kCardPadding, h - kCardPadding - kCoverSide, kCoverSide, kCoverSide);
    _cover.bounds = (CGRect){CGPointZero, cover.size};   // not its frame: it is scaled
    _cover.center = CGPointMake(CGRectGetMidX(cover), CGRectGetMidY(cover));
    CGFloat x = _cover.hidden ? kCardPadding : CGRectGetMaxX(cover) + 12, width = w - kCardPadding - x;
    CGFloat line = 4, titleHeight = ceil(_title.font.lineHeight), artistHeight = ceil(_artist.font.lineHeight);
    CGFloat bottom = CGRectGetMaxY(cover);
    _progress.frame = CGRectMake(x, bottom - line - 2, width, line);
    _progress.layer.cornerRadius = line / 2;
    _progressFill.frame = CGRectMake(0, 0, round(width * _position), line);
    CGFloat textBottom = CGRectGetMinY(_progress.frame) - 10;
    _artist.frame = CGRectMake(x, textBottom - artistHeight, width, artistHeight);
    _title.frame = CGRectMake(x, CGRectGetMinY(_artist.frame) - titleHeight, width, titleHeight);
    _fill.frame = CGRectMake(0, 0, w, CGRectGetMidY(_title.frame));   // faded out behind the words
}

@end

#pragma mark - the page

@interface SGRPlayerPage : SGModPage
@property (nonatomic, strong) SGRPlayerShowcase *showcase;
- (void)backgroundPicked;
@end

@implementation SGRPlayerPage

- (void)viewDidLoad {
    [super viewDidLoad];
    self.showcase = [[SGRPlayerShowcase alloc] initWithFrame:CGRectMake(0, 0, 320, kCardMinHeight)];
    [self leadWithPreview:self.showcase below:@[]];
}

// The card scrolls away with the page, which is long.
- (BOOL)previewStays { return NO; }

- (CGFloat)layOutHeaderForWidth:(CGFloat)width {
    CGFloat inset = self.tableView.layoutMargins.left;
    CGFloat cardWidth = width - inset - self.tableView.layoutMargins.right;
    CGFloat cardHeight = round(MIN(kCardMaxHeight, MAX(kCardMinHeight, cardWidth * kCardAspect)));
    self.showcase.frame = CGRectMake(inset, 16, cardWidth, cardHeight);
    return CGRectGetMaxY(self.showcase.frame);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Customize Player can change all of it while the page is away.
    [self.showcase reloadTrack];
    [self.showcase reloadBackgroundAnimated:NO];
    [self.showcase reloadCover];
}

- (void)backgroundPicked {
    [self.showcase reloadBackgroundAnimated:YES];
}

@end

static SGModRow *fluidSlider(NSString *title, SGRFluidSetting setting, NSString *unit) {
    SGRFluidLimits l = SGRFluidLimitsOf(setting);
    SGModRow *row = SGSliderRow(title, nil, l.least, l.most, l.step, ^double { return SGRFluidValue(setting); },
                       ^(double value) { SGRSetFluidValue(setting, lround(value)); },
                       ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%@", value, unit]; });
    if (l.standard > l.least && l.standard < l.most) row.neutral = @(l.standard);
    return row;
}

SGModRow *SGRLyricsHideRow(void) {
    SGModRow *row = SGPickRow(@"Hide the controls", @"A few seconds after the last touch, the lyrics take the room",
                                SGRKeyLyricsAutoHide, @[@"Off", @"Everything", @"Keep the title"], SGRLyricsHideMode());
    row.choiceNotes = @[@"The controls stay", @"The lyrics take the whole player", @"The cover, the title and the top row stay; in landscape, the title"];
    return row;
}

UIViewController *SGRPlayerSettingsPage(NSArray *beforeControls, id onPlayer, NSArray *more) {
    SGModRow *lowData = SGOptionRow(@"Download in Low Data Mode", @"Up to about 7 MB a song", SGKeyMotionLowData);
    lowData.visible = ^BOOL { return SGRPlayerBackground() == SGRPlayerBackgroundAnimated; };
    SGModRow *sources = SGMotionSourcesRow();
    sources.visible = lowData.visible;

    __block __weak UITableViewController *weakPage;
    SGModRow *reset = SGEraseRow(@"Reset background sliders", nil, ^{
        SGAskToErase(SGL(@"Reset background sliders?"), SGL(@"Speed, warp, blur, saturation and brightness go back to their first values."), SGL(@"Reset"), ^{
            SGRResetFluidSettings();
            [weakPage.tableView reloadData];   // the sliders at once, rather than at the page's next tick
        });
    });
    NSArray<SGModRow *> *fluid = @[
        fluidSlider(@"Speed", SGRFluidSpeed, @"%"), fluidSlider(@"Warp", SGRFluidWarp, @"%"), fluidSlider(@"Blur", SGRFluidBlur, @""),
        fluidSlider(@"Saturation", SGRFluidSaturation, @"%"), fluidSlider(@"Brightness", SGRFluidBrightness, @"%"), reset,
    ];
    // Animated and the Visualizer are over the same Fluid, with the same values.
    for (SGModRow *row in fluid) row.visible = ^BOOL {
        SGRPlayerBackgroundKind kind = SGRPlayerBackground();
        return kind == SGRPlayerBackgroundFluid || kind == SGRPlayerBackgroundAnimated || kind == SGRPlayerBackgroundVisualiser;
    };
    // The Visualizer holds it still.
    fluid.firstObject.visible = ^BOOL {
        return SGRPlayerBackground() == SGRPlayerBackgroundFluid || SGRPlayerBackground() == SGRPlayerBackgroundAnimated;
    };

    SGModRow *choosePhoto = SGActionRow(@"Choose photo", @"Shown behind the whole player", ^{
        SGRPlayerPickPhoto(^{ [[(SGRPlayerPage *)weakPage showcase] reloadBackgroundAnimated:YES]; });
    });
    choosePhoto.visible = ^BOOL { return SGRPlayerBackground() == SGRPlayerBackgroundPhoto; };
    SGModRow *choruses = SGSwitchRow(@"Show choruses", nil, SGRKeyPlayerChoruses);
    choruses.info = @"Marks each chorus on the progress bar and adds a button that goes to the next one, only for songs whose lyrics name the chorus.";
    choruses.changed = ^(BOOL on) { SGRChorusRead(); };
    SGModRow *litDevice = SGSwitchRow(@"Color the device button", @"In the accent color, on headphones, a speaker or another device", SGRKeyPlayerLitDevice);
    litDevice.changed = ^(BOOL on) {
        (void)on;
        SGRPlayerRefreshConnect();
    };
    SGModRow *deviceName = SGOptionRow(@"Device name", @"Under the device button, on headphones, a speaker or another device. Always shown in landscape.", SGRKeyPlayerDeviceName);
    deviceName.changed = ^(BOOL on) { SGRPlayerDeviceNameChanged(); };
    SGModRow *covered = SGStatRow(@"Covered by the player style", nil);
    covered.subtitle = @"The background shows on the lyrics page and wherever the Standard player appears";
    covered.visible = ^BOOL { return SGRPlayerStylePicked() != SGRPlayerStyleStandard; };
    SGModRow *smooth = SGOptionRow(@"Smoother color motion", @"The background's colors drift more smoothly. Uses more battery", SGRKeyFlowSmooth);
    smooth.searchTerms = @[@"Background", @"Colors", @"Frame rate", @"Smooth", @"Battery"];
    smooth.visible = ^BOOL { return SGRPlayerBackground() == SGRPlayerBackgroundColours; };
    NSArray<SGModRow *> *cover = SGRPlayerCoverRows(^{ [[(SGRPlayerPage *)weakPage showcase] reloadCover]; });
    for (SGModRow *row in cover) {
        BOOL (^fits)(void) = row.visible;
        row.visible = ^BOOL { return SGRPlayerStylePicked() == SGRPlayerStyleStandard && (!fits || fits()); };
    }
    NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithObjects:
        SGSection(nil, @[SGRPlayerBackgroundRow(^{ [(SGRPlayerPage *)weakPage backgroundPicked]; }), covered, SGMotionRow(smooth), choosePhoto, sources, lowData]),
        SGNotedSection(@"Adjust background", fluid, @"Brightness above 100% can make white text harder to read. A paused song holds the "
                                   @"background still. Animated and Visualizer use these where they show Fluid."),
        SGSection(nil, @[SGRPlayerStyleRow(), SGSwitchRow(@"Landscape player", @"Turn the phone with the player open", SGRKeyLyricsLandscape)]),
        SGSection(nil, cover), nil];
    [sections addObjectsFromArray:beforeControls];
    [sections addObjectsFromArray:@[
        SGNotedSection(@"Controls", @[choruses,
                                      SGSwitchRow(@"Queue in the player", @"The queue button shows it in place of the cover", SGRKeyPlayerQueue),
                                      SGOptionRow(@"Streaming quality under the progress bar", nil, SGRKeyPlayerQuality),
                                      SGNeedsRestart(SGSwitchRow(@"Lyrics line", @"The words as they are sung, over the progress bar", SGRKeyPlayerLyricLine)),
                                      SGNeedsRestart(SGFormerly(SGSwitchRow(@"Volume slider", @"Under the controls, for the device that is playing", SGRKeyPlayerVolume), @"Volume")),
                                      SGNeedsRestart(SGFormerly(SGOptionRow(@"Buttons in the cover's color", @"Like, shuffle, repeat, device and queue", SGRKeyPlayerFollowsCover), @"Follow the cover")),
                                      litDevice, deviceName,
                                      SGNeedsRestart(SGOptionRow(@"Spotify's icons", @"Lyrics, device, queue and the AI DJ's button", SGRKeyPlayerSpotifyIcons))],
                       @"Streaming quality shows nothing while Lossless files is on."),
        onPlayer,
    ]];
    [sections addObjectsFromArray:more];
    // The background applies at once (SGRPlayerMenuSetBackground).
    SGRPlayerPage *page = [[SGRPlayerPage alloc] initWithTitle:@"Player" intro:nil sections:sections footer:nil];
    weakPage = page;
    return page;
}
