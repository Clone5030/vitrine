// Customize Player, from the player's ⋯: the player's look in a glass sheet that ends under the cover, so that each
// pick is seen on the player above it. It holds only rows that change what is on screen then:
//
//     the cover up     Player style, Background, Cover shape, Cover size
//     a style up       Player style, since a style has a background and a cover of its own
//     the lyrics up    Lyrics style (the presets) and Background
//
// The rows are the Player page's own and store where those do; what needs a restart is left to that page. A phone on
// its side and an iPad have no room under the cover: there the same page is a popover from the ⋯, without the player
// style, which is for an upright iPhone.
//
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Lyrics/LyricsLook.h"
#import "Redesigned/Theme/PlayerSkin.h"
#import "Player.h"

static const CGFloat kPopoverWidth = 340, kBarHeight = 56;
static const CGFloat kUnderCover = 12, kLeastHeight = 280;

#pragma mark - the cover's rows

static UIImage *coverPicture(NSInteger shape, CGSize size) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor colorWithWhite:0.16 alpha:1] setFill];
        UIRectFill((CGRect){CGPointZero, size});
        BOOL full = shape == 2;
        CGFloat inset = full ? 0 : size.width * 0.18;
        CGRect cover = CGRectMake(inset, inset, size.width - 2 * inset, full ? size.height * 0.8 : size.width - 2 * inset);
        [[UIBezierPath bezierPathWithRoundedRect:cover cornerRadius:shape == 0 ? size.width * 0.14 : 0] addClip];
        UIColor *top = SGColorRGB(0x6A55C8), *foot = SGColorRGB(0xEE7E5C);
        // Full width ends in the background instead of at an edge.
        NSArray *colors = full ? @[(id)top.CGColor, (id)foot.CGColor, (id)[foot colorWithAlphaComponent:0].CGColor] : @[(id)top.CGColor, (id)foot.CGColor];
        CGGradientRef drawn = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)colors, full ? (CGFloat[]){0, 0.6, 1} : NULL);
        CGContextDrawLinearGradient(context.CGContext, drawn, cover.origin, CGPointMake(cover.origin.x, CGRectGetMaxY(cover)), 0);
        CGGradientRelease(drawn);
    }];
}

NSArray<SGModRow *> *SGRPlayerCoverRows(void (^changed)(void)) {
    // An iPad's player is too wide for the third.
    BOOL phone = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
    SGModRow *shape = SGPictureRow(@"Cover shape", phone ? @[@"Rounded", @"Square", @"Full width"] : @[@"Rounded", @"Square"],
                                   ^NSInteger { return SGRPlayerCoverFills() ? 2 : SGInt(SGRKeyPlayerCoverShape, 0) == 1; },
                                   ^(NSInteger index) {
                                       SGSetInt(SGRKeyPlayerCoverShape, index);
                                       SGRPlayerCoverLookChanged();
                                       if (changed) changed();
                                   },
                                   ^UIImage *(NSInteger index, CGSize size) { return coverPicture(index, size); });
    shape.pictureSize = CGSizeMake(56, 56);
    if (phone) {
        shape.choiceNotes = @[@"A card with rounded corners.", @"A card with square corners.",
                              @"Fills the top of the player and fades into the background. Only for songs, on an upright iPhone."];
        shape.searchTerms = @[@"Edge to edge", @"Full screen cover"];
    }
    SGModRow *size = SGSliderRow(@"Cover size", nil, SGRPlayerCoverSizeLeast, 100, 5, ^double { return SGRPlayerCoverSize(); },
                                 ^(double value) {
                                     SGSetInt(SGRKeyPlayerCoverSize, lround(value));
                                     SGRPlayerCoverLookChanged();
                                     if (changed) changed();
                                 },
                                 ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value]; });
    size.visible = ^BOOL { return !SGRPlayerCoverFills(); };
    return @[shape, size];
}

#pragma mark - the lyrics' presets

// Three lines of a preset from its own numbers: as thick as its words are large and as far apart, the two not sung as
// soft as its blur, the sung one in its glow.
static UIImage *lyricsPicture(SGRLyricsLook look, CGSize size) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef drawing = context.CGContext;
        [[UIColor colorWithWhite:0.16 alpha:1] setFill];
        UIRectFill((CGRect){CGPointZero, size});
        CGFloat unit = size.height / 100, thick = (look.size - 14) * unit, step = thick + (look.spacing - 6) * unit;
        CGFloat x = 12 * size.width / 100, widths[] = {0.6, 0.76, 0.48};
        for (int i = 0; i < 3; i++) {
            CGRect line = CGRectMake(x, size.height / 2 + (i - 1) * step - thick / 2, size.width * widths[i], thick);
            UIBezierPath *bar = [UIBezierPath bezierPathWithRoundedRect:line cornerRadius:thick / 2];
            CGContextSaveGState(drawing);
            if (i == 1) {
                if (look.glow > 0) CGContextSetShadowWithColor(drawing, CGSizeZero, 9 * look.glow * unit, UIColor.whiteColor.CGColor);
                [UIColor.whiteColor setFill];
                [bar fill];
            } else {
                UIColor *dim = [UIColor colorWithWhite:1 alpha:0.42];
                if (look.blur > 0) {
                    // The line itself is off the card, and only its soft shadow on it.
                    CGFloat away = size.width * 2;
                    CGContextSetShadowWithColor(drawing, CGSizeMake(away, 0), 5 * look.blur * unit, dim.CGColor);
                    [bar applyTransform:CGAffineTransformMakeTranslation(-away, 0)];
                    [UIColor.whiteColor setFill];
                } else [dim setFill];
                [bar fill];
            }
            CGContextRestoreGState(drawing);
        }
    }];
}

static SGModRow *lyricsRow(void) {
    SGModRow *row = SGPictureRow(@"Lyrics Style", SGRLyricsLookPresetNames(), ^NSInteger { return SGRLyricsLookPresetIndex(SGRLyricsLookNow()); },
                                 ^(NSInteger index) { SGRSetLyricsLook(SGRLyricsLookPreset((NSUInteger)index), nil); },
                                 ^UIImage *(NSInteger index, CGSize size) { return lyricsPicture(SGRLyricsLookPreset((NSUInteger)index), size); });
    row.pictureSize = CGSizeMake(72, 72);
    row.visible = ^BOOL { return SGRPlayerLyricsOpen(); };
    return row;
}

#pragma mark - the page

@interface SGRCustomizePage : SGModPage
@property (nonatomic) BOOL popover;
@end

@implementation SGRCustomizePage {
    CGFloat _fitted;
    UIControl *_player;
}

// The sheet's own glass shows through, rather than the black every page is given, a little darkened so that the names
// under the pictures read over a light style too.
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
}

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    cell.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
}

// Spotify's bars are under the player.
- (void)updateSettingsInsets {}

// The player over the sheet takes no touches of its own, so a tap there closes the sheet, and a pull cannot take the
// player away from under it.
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    UIView *container = self.navigationController.presentationController.containerView;
    if (self.popover || _player || !container) return;
    _player = [[UIControl alloc] initWithFrame:container.bounds];
    _player.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_player addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [container insertSubview:_player atIndex:0];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat height = self.tableView.contentSize.height;
    if (!self.popover || height <= 0 || height == _fitted) return;
    _fitted = height;
    CGFloat most = self.view.window.bounds.size.height * 0.8;
    self.navigationController.preferredContentSize = CGSizeMake(kPopoverWidth, MIN(height + kBarHeight, most > 0 ? most : 400));
}

- (void)close {
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)accessibilityPerformEscape {
    [self close];
    return YES;
}

- (void)photoPicked {
    [self readValues];
    [self refreshVisibility];
}

@end

static SGRCustomizePage *customizePage(BOOL popover) {
    __block __weak SGRCustomizePage *weakPage;
    BOOL sideways = SGRCoveredByWindow(SGRPlayerSpotifyView());
    // What is under a style, a video or a moving cover, or on the screen a phone on its side has, is not there to change.
    BOOL (^coverUp)(void) = ^BOOL { return !SGRPlayerStageOpen() && !SGRPlayerSkinShowing() && !SGRPlayerVideoShowing() && !SGRPlayerMotionShowing(); };

    SGModRow *style = SGRPlayerStyleRow();
    style.subtitle = nil;
    style.visible = ^BOOL { return !popover && !SGRPlayerStageOpen() && SGRPlayerSkinFits(); };
    SGModRow *styled = SGStatRow(@"This style has its own background and cover", nil);
    styled.visible = ^BOOL { return !popover && SGRPlayerSkinShowing(); };

    BOOL (^backgroundUp)(void) = ^BOOL { return sideways || !SGRPlayerSkinShowing(); };
    SGModRow *background = SGRPlayerBackgroundRow(^{});
    background.choiceNotes = nil;   // the player shows what it does
    background.visible = backgroundUp;
    void (^picked)(NSInteger) = background.setSegmentIndex;
    background.setSegmentIndex = ^(NSInteger index) {
        if (index != SGRPlayerBackgroundPhoto || SGRPlayerHasPhoto()) {
            picked(index);
            return;
        }
        // None picked yet: the picker first, and the background stays as it is when that is canceled.
        SGRPlayerBackgroundKind before = SGRPlayerBackground();
        SGRPlayerPickPhoto(^{
            // A large picture takes a while, and a background chosen meanwhile stands.
            if (SGRPlayerBackground() == before) picked(index);
            [weakPage photoPicked];
        });
    };
    SGModRow *photo = SGActionRow(@"Change Photo…", nil, ^{ SGRPlayerPickPhoto(^{ SGRPlayerLandscapeBackgroundChanged(); }); });
    photo.visible = ^BOOL { return backgroundUp() && SGRPlayerBackground() == SGRPlayerBackgroundPhoto; };
    SGModRow *animated = SGStatRow(@"A song without a moving cover shows Fluid", nil);
    animated.subtitle = @"While a moving cover plays, it takes the place of the still one";
    animated.visible = ^BOOL { return backgroundUp() && SGRPlayerBackground() == SGRPlayerBackgroundAnimated; };

    NSArray<SGModRow *> *cover = SGRPlayerCoverRows(nil);
    for (SGModRow *row in cover) {
        BOOL (^fits)(void) = row.visible;
        row.visible = ^BOOL { return !sideways && coverUp() && (!fits || fits()); };
    }

    SGRCustomizePage *page = [[SGRCustomizePage alloc] initWithTitle:@"Customize Player" intro:nil sections:@[
        SGSection(nil, @[lyricsRow()]),
        SGSection(nil, @[style, styled]),
        SGSection(nil, @[background, photo, animated]),
        SGSection(nil, cover),
    ] footer:nil];
    page.popover = popover;
    weakPage = page;
    return page;
}

// From the foot of the screen to just under the room the player gives its cover.
static CGFloat sheetHeight(CGFloat most) {
    UIWindow *window = SGRPlayerField().window;
    CGRect cover = window ? SGRPlayerArtworkAreaIn(window) : CGRectNull;
    CGFloat height = most * 0.5;
    if (!CGRectIsNull(cover)) height = window.bounds.size.height - CGRectGetMaxY(cover) - kUnderCover - window.safeAreaInsets.bottom;
    return MIN(MAX(height, kLeastHeight), most * 0.6);
}

static void showCustomize(UIView *from) {
    UITraitCollection *traits = from.traitCollection;
    BOOL popover = traits.verticalSizeClass == UIUserInterfaceSizeClassCompact || traits.horizontalSizeClass == UIUserInterfaceSizeClassRegular;
    SGRCustomizePage *page = customizePage(popover);
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
    if (popover) {
        nav.preferredContentSize = CGSizeMake(kPopoverWidth, 300);
        SGPresentPopover(nav, from);
        return;
    }
    // Below iOS 26 a sheet has no glass of its own to show through.
    nav.view.backgroundColor = SGBelowiOS26() ? SGPageBackground() : UIColor.clearColor;
    page.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                          target:page action:@selector(close)];
    SGPresentDark(nav);
    UISheetPresentationController *sheet = nav.sheetPresentationController;
    NSString *underCover = @"underCover";
    sheet.detents = @[[UISheetPresentationControllerDetent customDetentWithIdentifier:underCover
        resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> context) { return sheetHeight(context.maximumDetentValue); }]];
    sheet.largestUndimmedDetentIdentifier = underCover;
    sheet.prefersGrabberVisible = YES;
    SGPresentAfterMenu(nav);
}

UIAction *SGRPlayerCustomizeItem(UIView *more) {
    __weak UIView *from = more;
    return [UIAction actionWithTitle:SGL(@"Customize Player") image:[UIImage systemImageNamed:@"paintbrush"]
                          identifier:@"com.vitrine.player.customize" handler:^(__unused UIAction *action) {
        if (from) showCustomize(from);
    }];
}
