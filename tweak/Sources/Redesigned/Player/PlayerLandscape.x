// Player redesign: the player turns sideways with the phone onto a landscape screen of its own, laid out as the Music
// app's is and in the shares of michaelmelita1's design (PR 199). The cover, or its clip, fills the screen's leading
// side from edge to edge and fades into the field (PlayerLandscapeCover.m). The trailing side has the title and the
// artist with the add button and the ⋯, then the progress bar, the controls and the volume, or the lyrics in their
// place, and the lyrics, Connect and queue buttons along the bottom.
//
// It is a second face of the portrait player, which goes on under it: whether the lyrics are open is the portrait
// player's to say (SGRPlayerLyricsOpen), and what only Spotify's buttons do, this screen's fire there. Once it is
// opaque the portrait player's field, clip, visualizer and lines hold still (SGRSetCoveringWindow).
//
// On a wide screen, an iPad's or an open iPhone Duo's, it has two sides with the lyrics open (PlayerSides.h): the cover with
// everything one touches under it, and the lyrics beside them, where nothing fades. Spotify turns by itself there and has its own
// player for the cover alone, so the screen is only the lyrics'.
//
// Over the lyrics the buttons fade after a few seconds without a touch, by the portrait player's rules: a tap or a
// scroll back brings them, a tap on a timed line seeks. "Exit Full Screen" at the top of the ⋯ menu turns the screen
// back to portrait, as VoiceOver's escape does, for a phone held flat or on its side; the screen stays shut then until
// the phone has stood upright again. Anything Spotify presents turns it back too, since Spotify lays its screens out
// upright.
//
// Spotify's iPhone Info.plist allows portrait only, and UIKit asks the app delegate's
// -application:supportedInterfaceOrientationsForWindow: in its place where there is one. So the delegate
// answers landscape for this screen's own window and portrait for every other, and the scene is asked to
// turn while the window is up. With Landscape app on the answers are those of Pages/AppLandscape.x.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Core/SGViewTree.h"
#import "Redesigned/Kit/SGROrientation.h"
#import "Redesigned/Kit/SGRSideways.h"
#import "Redesigned/Lyrics/SGRKaraokeView.h"
#import "Redesigned/Lyrics/SGRSingButton.h"
#import "Shared/ArtistBlock/ArtistBlock.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Lyrics/KaraokeLines.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Navigation/TabItems.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PlayerVoice.h"
#import "Shared/Sing/Sing.h"
#import "Shared/VitrineDJ/VitrineDJ.h"
#import "Redesigned/ContextMenu/ContextMenu.h"
#import "Player.h"
#import "SGRLyricLine.h"
#import "PlayerChorus.h"
#import "PlayerLandscape.h"
#import "PlayerSides.h"

// The trailing column, as shares of the screen's width, and the rows on it, as shares of its height. A screen taller
// than an iPhone's keeps the rows this close together in its middle, the last one at its bottom.
static const CGFloat kColumnLeft = 0.495, kColumnRight = 0.944, kTallest = 480;
static const CGFloat kHeadRow = 0.222, kBarRow = 0.372, kPlayRow = 0.524, kPlayRowAlone = 0.6, kVolumeRow = 0.675, kFootRow = 0.862;
static const CGFloat kLinesHeadRow = 0.135, kLinesTop = 0.235, kLinesBottom = 0.815, kAloneTop = 0.06, kAloneBottom = 0.95;
static const CGFloat kSidesAnchor = 0.36;   // of the height, where the sung line rests beside the controls
static const CGFloat kVolumeInset = 7;
static const CGFloat kLyricsButtons = 34;   // SGRKaraokeView has the middle of its own this far above its foot
static const CGFloat kCoverShare = 0.93;   // of the column's left: the picture is no wider than this
static const CGFloat kButton = 44, kBarTouch = 52, kVolumeHeight = 32, kHeadGap = 46, kCloseDrag = 60, kLineLift = 8;
static const CGFloat kPlaySize = 38, kSkipSize = 28, kJumpSize = 26, kModeSize = 18, kFootSize = 20, kMoreSize = 20, kAddSize = 22;
static const NSTimeInterval kLandscapeRest = 4, kProgressTick = 0.5;
static const double kJump = 15;   // seconds, an episode's two buttons
static const CGFloat kSkipDrag = 56, kSkipSpeed = 500, kSkipSlide = 40;   // the title's swipe: what skips, and how far the text slides
static const CGFloat kHeadOver = 16, kHeadUnder = 6;   // what the title and the artist take of a touch above and below them
static const NSTimeInterval kSkipWait = 0.5;   // for the new song, before the text goes back
static char kAddKey, kMoreKey, kShuffleKey, kRepeatKey, kCloseKey, kQueueKey, kTitleKey, kArtistKey;

static UIWindow *sg_window;
// Shut from the screen: turning the phone again does not reopen it until it has stood upright.
static BOOL sg_shut;

// Opaque once shown: the player under it holds its lines, field and visualizer still until it goes.
static void coverWith(UIWindow *window) {
    if (window && window == sg_window && window.alpha >= 1) SGRSetCoveringWindow(window);
}

BOOL SGRIsLandscapePlayer(UIWindow *window) {
    return window && window == sg_window;
}

static BOOL isPad(void) {
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
}

static UIWindowScene *appScene(void);
static void orientationChanged(void);

static BOOL isOpenDuo(void) {
    return !isPad() && SGRWideBothWays(appScene().coordinateSpace.bounds.size);
}

// Spotify turns by itself there.
static BOOL spotifyTurns(void) {
    return isPad() || isOpenDuo();
}

// Whether the player has closed onto an app that turns with the phone, which is on its side already (Pages/AppLandscape.x).
static BOOL closedOntoTurningApp(void) {
    return SGRAppTurns() && !SGPlayerIsOpen();
}

// What the scene goes back to.
static UIInterfaceOrientationMask wayBack(void) {
    if (closedOntoTurningApp()) return UIInterfaceOrientationMaskAllButUpsideDown;
    return spotifyTurns() ? UIInterfaceOrientationMaskAll : UIInterfaceOrientationMaskPortrait;
}

static UIControl *spotifyControl(NSString *identifier, const void *key) {
    UIView *view = SGRFindByIdentifier(SGRPlayerSpotifyView(), identifier, key);
    return [view isKindOfClass:UIControl.class] ? (UIControl *)view : nil;
}

static UIControl *addControl(void) { return spotifyControl(@"Components.UI.AddToButton", &kAddKey); }
static UIControl *shuffleControl(void) { return spotifyControl(@"Components.UI.ShuffleButton", &kShuffleKey); }
static UIControl *closeControl(void) { return spotifyControl(@"now-playing-minimize-button", &kCloseKey); }
static UIControl *repeatControl(void) { return spotifyControl(@"Nowplaying-RepeatButton", &kRepeatKey); }

static id<SPTPlayer> player(void) {
    id player = SGKaraokePlayer();
    return [player respondsToSelector:@selector(pause:)] ? player : nil;
}

#pragma mark - the screen

@interface SGRLandscapeLyricsController : UIViewController <SGPlayerStateObserver, UIGestureRecognizerDelegate>
@end

@implementation SGRLandscapeLyricsController {
    SGRArtworkField *_field;
    SGRLandscapeCover *_cover;
    UIView *_head, *_text;           // the title and the artist: what is touched, and in it what a swipe slides
    CGFloat _leaving, _slidFrom;     // the side the text went to with a skip (-1, 1) until it is back; where the finger took it
    NSUInteger _slide;               // counts the swipes
    SGMarqueeLabel *_title, *_artist;
    SGRGlyphButton *_refuse, *_add, *_more;   // _refuse: the DJ's X, as in the upright player (PlayerHeader.x)
    UIView *_controls;               // everything the lyrics take the place of
    SGRPlayerScrubber *_scrubber;
    SGRLyricLineView *_line;         // the one being sung, nil when it is switched off
    SGRChorusButton *_chorus;
    SGRGlyphButton *_shuffle, *_previous, *_play, *_next, *_repeat;
    UIControl *_volume;              // nil when the volume row is switched off
    SGRGlyphButton *_lyricsButton, *_route, *_queue;
    UILabel *_routeName;
    UIView *_stage;                  // the lines' own view: the karaoke view dims every sibling it has
    SGRKaraokeView *_lyrics;         // made the first time they are open, and kept
    BOOL _lines;                     // the lyrics are on the column
    BOOL _alone;                     // and the buttons are away
    SGRPlayerSides _sides;           // for the size it has now
    BOOL _touching, _episode;
    NSString *_uri;                  // the track _artist is of
    BOOL _voice;                     // or the DJ's words before it
    NSTimer *_rest, *_progress;
    UITapGestureRecognizer *_wake;
}

// Portrait once the screen is on its way out, or the scene could not turn back while it fades.
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return sg_window.rootViewController == self ? UIInterfaceOrientationMaskLandscape : wayBack();
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    return YES;
}

- (void)colorArtist {
    _artist.textColor = SGRPlayerArtistColor(_field);
}

- (void)applyFonts {
    _title.font = SGRPlayerTitleFont(UIContentSizeCategoryExtraExtraExtraLarge);
    _artist.font = SGRPlayerArtistFont(UIContentSizeCategoryExtraExtraExtraLarge);
    [self colorArtist];
    _routeName.font = SGRFont(UIFontTextStyleCaption1, UIFontWeightSemibold, UIContentSizeCategoryExtraLarge);
    _routeName.textColor = SGRSecondary();
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self applyFonts];
    [self.view setNeedsLayout];
}

- (SGRGlyphButton *)button:(NSString *)symbol size:(CGFloat)size label:(NSString *)label in:(UIView *)host tap:(void (^)(SGRLandscapeLyricsController *screen))tap {
    SGRGlyphButton *button = [SGRGlyphButton buttonWithSymbol:symbol pointSize:size title:SGL(label)];
    __weak SGRLandscapeLyricsController *weakSelf = self;
    button.onTap = ^{
        SGRLandscapeLyricsController *screen = weakSelf;
        if (screen) tap(screen);
    };
    [host addSubview:button];
    return button;
}

// A tap on the title or the artist does what the upright player's does, and a swipe skips. VoiceOver has the two as buttons,
// as upright, with the skips as their actions.
- (void)makeHead {
    _head = [UIView new];
    _head.clipsToBounds = YES;
    _text = [UIView new];
    [_head addSubview:_text];
    __weak SGRLandscapeLyricsController *weakSelf = self;
    BOOL (^change)(NSInteger) = ^BOOL(NSInteger way) {
        [weakSelf changeTrack:way];
        return YES;
    };
    NSArray<UIAccessibilityCustomAction *> *actions = @[
        [[UIAccessibilityCustomAction alloc] initWithName:SGL(@"Next track") actionHandler:^BOOL(UIAccessibilityCustomAction *action) { return change(1); }],
        [[UIAccessibilityCustomAction alloc] initWithName:SGL(@"Previous track") actionHandler:^BOOL(UIAccessibilityCustomAction *action) { return change(-1); }],
    ];
    for (SGMarqueeLabel *label in @[_title, _artist]) {
        [_text addSubview:label];
        label.accessibilityTraits = UIAccessibilityTraitButton;
        label.accessibilityCustomActions = actions;
    }
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(headTapped:)];
    UIPanGestureRecognizer *swipe = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(headSwiped:)];
    for (UIGestureRecognizer *recognizer in @[tap, swipe]) {
        recognizer.delegate = self;
        [_head addGestureRecognizer:recognizer];
    }
    [self.view addSubview:_head];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIView *view = self.view;
    view.backgroundColor = UIColor.blackColor;
    // Spotify's player is still there under the screen.
    view.accessibilityViewIsModal = YES;

    // The player's own field behind the screen, so the colors carry over from the portrait player.
    _field = [[SGRArtworkField alloc] initWithFrame:view.bounds];
    _field.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _field.showsBackdrop = YES;
    SGRPlayerFieldSetBackground(_field, SGRPlayerBackground());
    [view addSubview:_field];
    _cover = [SGRLandscapeCover new];
    [view addSubview:_cover];
    [self artworkChanged];

    _stage = [UIView new];
    _stage.alpha = 0;
    _controls = [[UIView alloc] initWithFrame:view.bounds];
    _controls.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [view addSubview:_controls];

    _title = [SGMarqueeLabel new];
    _title.textColor = UIColor.whiteColor;
    _artist = [SGMarqueeLabel new];
    _title.partner = _artist;
    _artist.partner = _title;
    [self makeHead];
    _add = [self button:SGRPlainCheckOn() ? SGRSaveSymbol(NO) : @"plus.circle" size:kAddSize label:@"Add to playlist" in:view tap:^(SGRLandscapeLyricsController *screen) {
        SGRActivate(addControl());
        [screen readButtonsLater];
    }];
    _refuse = [self button:@"xmark" size:kAddSize label:@"Not this song" in:view tap:^(SGRLandscapeLyricsController *screen) { SGVitrineDJRefuse(); }];
    _refuse.hidden = YES;
    _more = [self button:@"ellipsis" size:kMoreSize label:@"More" in:view tap:^(SGRLandscapeLyricsController *screen) {
        SGRActivate(spotifyControl(@"Context menu", &kMoreKey));
    }];

    _scrubber = [SGRPlayerScrubber new];
    _scrubber.seeked = ^(double seconds) { SGKaraokeSeek(lround(seconds * 1000)); };
    [_controls addSubview:_scrubber];
    if (SGRPlayerLyricLineOn()) {
        _line = [SGRLyricLineView new];
        [_controls insertSubview:_line belowSubview:_scrubber];
        [self holdLine];
    }
    _chorus = [SGRChorusButton new];
    [_chorus addTarget:_scrubber action:@selector(forgetSeek) forControlEvents:UIControlEventTouchUpInside];
    [_controls addSubview:_chorus];
    _shuffle = [self button:@"shuffle" size:kModeSize label:@"Shuffle" in:_controls tap:^(SGRLandscapeLyricsController *screen) {
        SGRActivate(shuffleControl());
    }];
    _repeat = [self button:@"repeat" size:kModeSize label:@"Repeat" in:_controls tap:^(SGRLandscapeLyricsController *screen) {
        SGRActivate(repeatControl());
    }];
    _previous = [self button:@"backward.fill" size:kSkipSize label:@"Previous track" in:_controls tap:^(SGRLandscapeLyricsController *screen) { [screen skip:-1]; }];
    _play = [self button:@"pause.fill" size:kPlaySize label:@"Pause" in:_controls tap:^(SGRLandscapeLyricsController *screen) { [screen togglePlay]; }];
    _next = [self button:@"forward.fill" size:kSkipSize label:@"Next track" in:_controls tap:^(SGRLandscapeLyricsController *screen) { [screen skip:1]; }];
    if (SGRPlayerVolumeOn()) {
        _volume = SGRPlayerMakeVolumeRow();
        [_controls addSubview:_volume];
    }

    _lyricsButton = SGRPlayerMakeLyricsButton();
    [view addSubview:_lyricsButton];
    _route = [self button:@"airplayaudio" size:kFootSize label:@"Devices" in:view tap:^(SGRLandscapeLyricsController *screen) { SGRPlayerOpenConnect(); }];
    _routeName = [UILabel new];
    _routeName.textAlignment = NSTextAlignmentCenter;
    _routeName.isAccessibilityElement = NO;
    [view addSubview:_routeName];
    _queue = [self button:@"list.bullet" size:kFootSize label:@"Queue" in:view tap:^(SGRLandscapeLyricsController *screen) {
        UIControl *queue = spotifyControl(@"QueueButtonNowPlaying", &kQueueKey);
        if (queue) SGRActivate(queue);
        else SGOpenSpotifyURI([NSURL URLWithString:@"spotify:now-playing:queue"]);   // the AI DJ's player has no button of Spotify's
    }];
    _queue.glyph.tintColor = SGRSecondary();
    if (SGRPlayerSpotifyIcons()) SGRPlayerEncoreGlyphIn(_queue, @"queue");
    [self applyFonts];
    __weak SGRLandscapeLyricsController *weakSelf = self;
    SGRPlayerLandscapeMenuWatch(_more, ^{ [weakSelf turnBack]; });

    _wake = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(wake)];
    _wake.delegate = self;
    _wake.cancelsTouchesInView = NO;
    _wake.delaysTouchesEnded = NO;
    _wake.enabled = NO;
    [view addGestureRecognizer:_wake];
    if (SGRAppTurns()) {
        // Not a swipe recognizer, which gives up on a finger that takes half a second.
        UIPanGestureRecognizer *down = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(draggedDown:)];
        down.delegate = self;
        [view addGestureRecognizer:down];
    }

    SGAddPlayerStateObserver(self);
    [self playerStateDidChange:SGPlayerState()];
    [self showRoute];
    [self showLyrics];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(artworkChanged) name:SGRNowPlayingArtworkDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(colorArtist) name:SGRFieldColorChangedNotification object:_field];
    [center addObserver:self selector:@selector(holdField) name:SGRPlayerMotionDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(showRoute) name:SGRPlayerRouteDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(wake) name:UIAccessibilityVoiceOverStatusDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(wake) name:UIAccessibilitySwitchControlStatusDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(becameActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(willResignActive) name:UIApplicationWillResignActiveNotification object:nil];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_rest invalidate];
    [_progress invalidate];
}

- (void)becameActive {
    [self runProgress];
    [self restartRest];
}

// The buttons are there on the way back, as in the portrait player.
- (void)willResignActive {
    [self stopProgress];
    [self setAlone:NO];
    [_rest invalidate];
    _rest = nil;
}

- (BOOL)upright {
    return !spotifyTurns() && self.view.bounds.size.height > self.view.bounds.size.width;
}

// The volume row after what it stands in: as it comes back it has iOS look for a volume in sight (PlayerVolume.m).
- (void)fadeControls {
    _controls.alpha = [self linesOverControls] ? 0 : 1;
    _volume.alpha = _controls.alpha;
}

// The lyrics have taken the place of the controls, which they do not beside them.
- (BOOL)linesOverControls {
    return _lines && !_sides.two;
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGSize size = self.view.bounds.size;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGRect fold = SGFoldIn(self.view);
    BOOL two = _sides.two;
    _sides = SGRPlayerSidesFor(size.width, size.height, safe.top, safe.left, safe.right, CGRectGetMinX(fold), CGRectGetMaxX(fold));
    if (two == _sides.two) return;
    _cover.framed = _sides.two;
    [self fadeControls];
    if (_alone) [self setAlone:NO];
    [self holdLine];
    [self runProgress];
    [self showModes];
    [self restartRest];
}

// The sung line is not said twice: beside the lyrics it goes. It goes too while Spotify's lyrics are switched off.
- (void)holdLine {
    BOOL wanted = SGRPlayerLyricLineWanted();
    _line.held = _lines || !wanted;
    _line.alpha = wanted ? 1 : 0;
    _line.hidden = _lines && _sides.two;
}

- (CGFloat)columnRight {
    CGFloat width = self.view.bounds.size.width;
    return round(MIN(width * kColumnRight, width - self.view.safeAreaInsets.right));
}

// The rows under the cover, on their side of a wide screen.
- (void)layOutSides {
    CGFloat left = _sides.column, column = _sides.cover, right = left + column, foot = _sides.coverTop + column;
    _cover.frame = CGRectMake(left, _sides.coverTop, column, column);
    [self placeHead:foot + SGRSideHead left:left right:right];
    [self placeBar:foot + SGRSideBar left:left right:right];
    [self placePlay:foot + (_volume ? SGRSidePlay : SGRSidePlayAlone) left:left right:right];
    // The row keeps room outside its glyphs: they stand on the column's edges.
    _volume.frame = CGRectMake(left - kVolumeInset, foot + SGRSideVolume - kVolumeHeight / 2, column + 2 * kVolumeInset, kVolumeHeight);
    [self placeFoot:foot + SGRSideFoot left:left right:right];
    [self placeStage];
}

- (void)placeButton:(UIView *)button x:(CGFloat)x y:(CGFloat)y {
    button.bounds = CGRectMake(0, 0, kButton, kButton);
    button.center = CGPointMake(round(x), y);
}

// The glyphs stand on the column's two edges, the 44pt squares they are touched in past them. In a right to left language
// ⋯ and + are on the left, as in the upright player.
- (void)placeHead:(CGFloat)middle left:(CGFloat)left right:(CGFloat)right {
    BOOL rtl = SGRRightToLeft(self.view);
    CGFloat end = rtl ? left + kMoreSize / 2 : right - kMoreSize / 2;
    [self placeButton:_more x:end y:middle];
    [self placeButton:_add x:rtl ? end + kHeadGap : end - kHeadGap y:middle];
    CGFloat titleHeight = ceil(_title.font.lineHeight), artistHeight = ceil(_artist.font.lineHeight);
    UIView *last = _add.hidden ? _more : _add;
    [self placeButton:_refuse x:last.center.x + (rtl ? kHeadGap : -kHeadGap) y:middle];
    CGRect beside = (_refuse.hidden ? last : _refuse).frame;
    CGFloat textLeft = rtl ? CGRectGetMaxX(beside) : left, textWidth = (rtl ? right : CGRectGetMinX(beside)) - textLeft;
    CGFloat textTop = round(middle - (titleHeight + artistHeight) / 2);
    // The two open different pages, so each gets more to touch than its line; less below, where the progress bar's touches begin.
    CGFloat over = kHeadOver;
    _head.frame = CGRectMake(textLeft, textTop - over, textWidth, over + titleHeight + artistHeight + kHeadUnder);
    // Not its frame: a swipe may have it slid.
    _text.bounds = _head.bounds;
    _text.center = CGPointMake(CGRectGetMidX(_head.bounds), CGRectGetMidY(_head.bounds));
    _title.frame = CGRectMake(0, over, textWidth, titleHeight);
    _artist.frame = CGRectMake(0, over + titleHeight, textWidth, artistHeight);
}

- (void)placeBar:(CGFloat)y left:(CGFloat)left right:(CGFloat)right {
    _scrubber.frame = CGRectMake(left, y - kBarTouch / 4, right - left, kBarTouch);
    // In the middle between the artist and the bar.
    CGFloat sung = [SGRLyricLineView rowHeight];
    _line.frame = CGRectMake(left, round((CGRectGetMaxY(_head.frame) - kHeadUnder + y - sung) / 2), right - left, sung);
    [_scrubber layoutIfNeeded];
    CGRect played = [_scrubber convertRect:_scrubber.played.frame toView:_controls];
    [_chorus placeAt:CGPointMake(CGRectGetMidX(_scrubber.frame), CGRectGetMidY(played)) like:_scrubber.played];
}

- (void)placePlay:(CGFloat)y left:(CGFloat)left right:(CGFloat)right {
    CGFloat column = right - left;
    [self placeButton:_shuffle x:left + kModeSize / 2 y:y];
    [self placeButton:_previous x:left + column * 0.25 y:y];
    [self placeButton:_play x:left + column * 0.5 y:y];
    [self placeButton:_next x:left + column * 0.75 y:y];
    [self placeButton:_repeat x:right - kModeSize / 2 y:y];
}

- (void)placeFoot:(CGFloat)y left:(CGFloat)left right:(CGFloat)right {
    [self placeButton:_lyricsButton x:left + kFootSize / 2 y:y];
    [self placeButton:_route x:(left + right) / 2 y:y];
    [self placeButton:_queue x:right - kFootSize / 2 y:y];
    _routeName.frame = CGRectMake(left + kButton, y + kFootSize / 2 + 4, right - left - 2 * kButton, ceil(_routeName.font.lineHeight));
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (_sides.two) {
        [self layOutSides];
        return;
    }
    CGFloat width = self.view.bounds.size.width, height = self.view.bounds.size.height, rows = MIN(height, kTallest);
    CGFloat left = round(width * kColumnLeft), right = [self columnRight], column = right - left;
    CGFloat (^row)(CGFloat) = ^CGFloat(CGFloat share) { return round(height / 2 + (share - 0.5) * rows); };

    // A phone always ends up on its side: the picture is laid out for that from the first pass, upright still, so it does
    // not change size as the screen turns.
    BOOL upright = [self upright];
    CGFloat tall = upright ? width : height, picture = MIN(tall, round((upright ? height : width) * kColumnLeft * kCoverShare));
    _cover.frame = CGRectMake(0, 0, picture, tall);

    [self placeHead:_lines ? round(kLinesHeadRow * rows) : row(kHeadRow) - (_line && SGRPlayerLyricLineWanted() ? kLineLift : 0) left:left right:right];
    [self placeBar:row(kBarRow) left:left right:right];
    [self placePlay:row(_volume ? kPlayRow : kPlayRowAlone) left:left right:right];
    _volume.frame = CGRectMake(left, row(kVolumeRow) - kVolumeHeight / 2, column, kVolumeHeight);
    [self placeFoot:round(height - (1 - kFootRow) * rows) left:left right:right];
    [self placeStage];
}

- (void)placeStage {
    // The lines are measured anew for each width, and the upright one is only passed through on a turn.
    if ([self upright]) return;
    if (_sides.two) {
        // From the top to where the lyrics' buttons stand on one line with the controls' last row, and the sung line a little
        // higher than the middle.
        CGFloat foot = _sides.coverTop + _sides.cover + SGRSideFoot + kLyricsButtons;
        _stage.frame = CGRectMake(_sides.lines - SGKaraokeMargin, 0, _sides.linesWidth + 2 * SGKaraokeMargin, foot);
        _lyrics.frame = _stage.bounds;
        _lyrics.anchor = round(_stage.bounds.size.height * kSidesAnchor);
        [_lyrics layoutIfNeeded];
        return;
    }
    CGFloat width = self.view.bounds.size.width, height = self.view.bounds.size.height, rows = MIN(height, kTallest);
    CGFloat left = round(width * kColumnLeft), column = [self columnRight] - left;
    // The lines have a margin of their own inside their view, so their text starts at the column's edge. On their own
    // they take the screen's height, the sung line staying where it is.
    CGFloat top = round(kLinesTop * rows), bottom = round(height - (1 - kLinesBottom) * rows), sung = top + SGKaraokeAnchorIn(bottom - top);
    CGFloat stageTop = _alone && SGRLyricsHideMode() != SGRLyricsHideControls ? round(kAloneTop * height) : top;
    CGFloat stageBottom = _alone ? round(kAloneBottom * height) : bottom;
    _stage.frame = CGRectMake(left - SGKaraokeMargin, stageTop, column + 2 * SGKaraokeMargin, stageBottom - stageTop);
    _lyrics.frame = _stage.bounds;
    _lyrics.anchor = sung - stageTop;
    // On their own the lines seek only where they reached with the buttons there (PlayerLyrics.x).
    if (_alone) {
        _lyrics.seeksBelow = top - stageTop;
        _lyrics.seeksAbove = bottom - stageTop;
    }
    [_lyrics layoutIfNeeded];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self readButtonsLater];
    [self runProgress];
    [self restartRest];
}

// The window comes up clear and fades in as the scene turns, so the screen is never seen laid out upright.
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    UIWindow *window = self.view.window;
    if (!window || window != sg_window) return;
    // An iPhone Duo opened under a screen without lyrics has no place for it.
    [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        if (spotifyTurns()) orientationChanged();
    }];
    if (size.width <= size.height) return;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        window.alpha = 1;
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        coverWith(window);
    }];
}

#pragma mark - what is shown

- (void)artworkChanged {
    NSString *identity = nil;
    UIImage *art = SGRNowPlayingArtwork(NULL, &identity);
    if (art) [_field setArtwork:art identity:identity animated:YES];
    [self showModes];
}

- (void)showBackground {
    SGRPlayerFieldSetBackground(_field, SGRPlayerBackground());
}

// Still under a clip, as the portrait player's field is: two moving pictures would each cost their own.
- (void)holdField {
    _field.motionHeld = SGPlayerState().isPaused || SGRPlayerMotionClip(NULL);
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (!state) return;
    state = SGPlayerVoiceShown(state);
    BOOL voice = SGPlayerVoice();
    NSString *uri = SGURIString(state.track.URI);
    _title.paused = _artist.paused = state.isPaused;
    _title.text = state.track.trackTitle;
    if (![uri isEqualToString:_uri] || voice != _voice) {
        _uri = uri;
        _voice = voice;
        // Every artist, as Spotify's own line has them. An episode has none, and its show is its album.
        NSArray<NSString *> *artists = [SGArtistsOfTrack(state.track) valueForKey:SGArtistName];
        _artist.text = artists.count ? [artists componentsJoinedByString:@", "] : state.track.artistName.length ? state.track.artistName : state.track.metadata[@"album_title"];
        _artist.isAccessibilityElement = _artist.text.length > 0;
        if (_leaving) [self textBackFrom:-_leaving];
        [self readButtonsLater];
    }
    [_play.glyph setSymbol:state.isPaused ? @"play.fill" : @"pause.fill" animated:YES];
    _play.accessibilityLabel = _play.largeContentTitle = SGL(state.isPaused ? @"Play" : @"Pause");
    BOOL episode = [uri hasPrefix:@"spotify:episode:"];
    if (episode != _episode) {
        _episode = episode;
        [self showJump:_previous symbol:episode ? @"gobackward.15" : @"backward.fill" label:episode ? @"Back 15 seconds" : @"Previous track"];
        [self showJump:_next symbol:episode ? @"goforward.15" : @"forward.fill" label:episode ? @"Forward 15 seconds" : @"Next track"];
    }
    _scrubber.userInteractionEnabled = ![uri hasPrefix:@"spotify:ad:"];
    [self holdField];
    [self showModes];
    [self readAdd];
    BOOL refuses = SGVitrineDJCanRefuse();
    if (_refuse.hidden == refuses) {
        _refuse.hidden = !refuses;
        [self.view setNeedsLayout];
    }
    // A pause brings the buttons back and keeps them; playing again, from here or anywhere, starts the clock.
    if (state.isPaused) [self wake];
    else if (!_rest && !_alone) [self restartRest];
    [self runProgress];
}

// Every report: a seek, repeat, and playback moved to another device, which the change above says nothing of.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    [self showProgress];
    [self showModes];
    [self showRoute];
}

- (void)showJump:(SGRGlyphButton *)button symbol:(NSString *)symbol label:(NSString *)label {
    button.glyph.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:_episode ? kJumpSize : kSkipSize];
    [button.glyph setSymbol:symbol animated:NO];
    button.accessibilityLabel = button.largeContentTitle = SGL(label);
    [button setNeedsLayout];
}

// Shuffle and repeat are there where Spotify's own are, and under the switches that hide those.
- (void)showModes {
    if ([self linesOverControls]) return;
    SPTPlayerOptions *options = SGPlayerState().options;
    [self showMode:_shuffle on:options.shufflingContext symbol:@"shuffle"
              from:SGHidden(SGRKeyPlayerHideShuffle) ? nil : shuffleControl()];
    [self showMode:_repeat on:options.repeatingContext || options.repeatingTrack symbol:options.repeatingTrack ? @"repeat.1" : @"repeat"
              from:SGHidden(SGRKeyPlayerHideRepeat) ? nil : repeatControl()];
}

- (void)showMode:(SGRGlyphButton *)button on:(BOOL)on symbol:(NSString *)symbol from:(UIControl *)control {
    button.hidden = !control;
    if (!control) return;
    if (button.enabled != control.enabled) button.enabled = control.enabled;
    [button.glyph setSymbol:symbol animated:YES];
    UIColor *color = on ? SGRPlayerLitColor() : SGRSecondary();
    if (![button.glyph.tintColor isEqual:color]) button.glyph.tintColor = color;
    // Spotify's words for the state it is in ("Shuffle", "Smart Shuffle"), in the app's language.
    if (control.accessibilityLabel.length) button.accessibilityLabel = control.accessibilityLabel;
    button.accessibilityValue = control.accessibilityValue;
    button.selected = on;
}

// The add button shows what Spotify's shows. Its view changes a while after the track does or a tap, and says nothing
// of it, so it is read again then.
- (void)readAdd {
    UIControl *add = addControl();
    if (_add.hidden != !add) {
        _add.hidden = !add;
        [self.view setNeedsLayout];
    }
    if (!add) return;
    BOOL saved = add.selected;
    [_add.glyph setSymbol:SGRPlainCheckOn() ? SGRSaveSymbol(saved) : saved ? @"checkmark.circle.fill" : @"plus.circle" animated:YES];
    _add.glyph.tintColor = saved ? SGRPlayerLitColor() : SGRPrimary();
    if (add.accessibilityLabel.length) _add.accessibilityLabel = add.accessibilityLabel;
}

- (void)readButtonsLater {
    [self readAdd];
    __weak SGRLandscapeLyricsController *weakSelf = self;
    // Shuffle and repeat too: a player opened from an app on its side has Spotify's own only then, and a paused song reports nothing.
    SGRRepeatViewPass(self.view, @[@0.4, @1.2, @2.5], ^(UIView *view) {
        [weakSelf readAdd];
        [weakSelf showModes];
    });
}

- (void)showRoute {
    SGRPlayerShowRoute(_route.glyph);
    [_route setNeedsLayout];
    NSString *name = SGRPlayerRouteName();
    _routeName.text = name;
    _route.accessibilityValue = name;
}

#pragma mark - progress

- (void)showProgress {
    if ([self linesOverControls]) return;
    SPTPlayerState *state = SGPlayerVoiceShown(SGPlayerState());
    [_scrubber showPosition:state.isPaused ? state.positionAsOfTimestamp : state.position duration:state.duration];
}

- (void)stopProgress {
    [_progress invalidate];
    _progress = nil;
}

// Only while the bar is there to be seen and the song moves it.
- (void)runProgress {
    [self showProgress];
    BOOL run = ![self linesOverControls] && self.view.window && !SGPlayerState().isPaused && UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    if (run == (_progress != nil)) return;
    [self stopProgress];
    if (!run) return;
    __weak SGRLandscapeLyricsController *weakSelf = self;
    _progress = [NSTimer timerWithTimeInterval:kProgressTick repeats:YES block:^(NSTimer *timer) { [weakSelf showProgress]; }];
    _progress.tolerance = kProgressTick / 10;
    [NSRunLoop.mainRunLoop addTimer:_progress forMode:NSRunLoopCommonModes];
}

#pragma mark - controls

// These buttons carry no identifier of Spotify's for ControlHaptics.x to know them by, so they play their own tap. The
// ones that fire a button of Spotify's leave it to that one.
- (void)togglePlay {
    BOOL paused = SGPlayerState().isPaused;
    SGPlayFeedback(paused ? SGFeedbackPlay : SGFeedbackPause);
    // At the touch: the state that says so arrives a beat later.
    [_play.glyph setSymbol:paused ? @"pause.fill" : @"play.fill" animated:YES];
    if (paused) [player() resume:nil];
    else [player() pause:nil];
}

- (void)skip:(NSInteger)way {
    SGPlayFeedback(SGFeedbackSkip);
    if (_episode) SGKaraokeSeek(MIN(SGKaraokePositionMs() + way * kJump * 1000, SGPlayerState().duration * 1000));
    else [self changeTrack:way];
}

- (void)changeTrack:(NSInteger)way {
    if (way < 0) [player() skipToPreviousTrackWithOptions:nil];
    else [player() skipToNextTrackWithOptions:nil];
}

// Spotify's own tap on the upright player's title or artist, under this screen: the page it opens closes the player, as the
// ⋯ menu's Go to album does. An artist without a tap of its own opens what the title does.
- (void)headTapped:(UITapGestureRecognizer *)tap {
    UIView *title = SGRFindByIdentifier(SGRPlayerSpotifyView(), @"now-playing-title-label", &kTitleKey);
    UIView *artist = SGRFindByIdentifier(SGRPlayerSpotifyView(), @"now-playing-subtitle-label", &kArtistKey);
    BOOL onArtist = [tap locationInView:_text].y >= CGRectGetMinY(_artist.frame);
    BOOL opened = (onArtist && fireTapRecognizers(artist)) || fireTapRecognizers(title);
    if (!opened) SGLog(@"redesign player: landscape, the upright title takes no tap");
}

// The text follows the finger and goes past kSkipDrag; the new song's comes in from the other side. When there is none (an ad,
// a song that only starts over) the text goes back the way it went. Reduce Motion has it fade in its place.
- (void)headSwiped:(UIPanGestureRecognizer *)pan {
    CGFloat moved = [pan translationInView:_head].x, speed = [pan velocityInView:_head].x, x = _slidFrom + moved;
    BOOL still = SGRReduceMotion();
    UIView *text = _text;
    if (pan.state == UIGestureRecognizerStateBegan) {
        // From where the slide before has got to.
        _slidFrom = still ? 0 : text.layer.presentationLayer.affineTransform.tx;
        _leaving = 0;
        _slide++;
        [text.layer removeAllAnimations];
        text.transform = CGAffineTransformMakeTranslation(_slidFrom, 0);
        text.alpha = 1;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        if (still) return;
        text.transform = CGAffineTransformMakeTranslation(x, 0);
        text.alpha = 1 - 0.6 * MIN(1, fabs(x) / kSkipDrag / 2);
    } else if (pan.state == UIGestureRecognizerStateEnded && moved * speed >= 0 && (fabs(moved) > kSkipDrag || fabs(speed) > kSkipSpeed)) {
        // Far enough, or fast enough the way it went.
        CGFloat side = moved < 0 ? -1 : 1;
        NSUInteger slide = _slide;
        _leaving = side;
        SGRAnimate(SGRMotionExit, ^{
            if (!still) text.transform = CGAffineTransformMakeTranslation(x + side * kSkipSlide, 0);
            text.alpha = 0;
        }, nil);
        SGPlayFeedback(SGFeedbackSkip);
        [self changeTrack:(side < 0) != SGRRightToLeft(self.view) ? 1 : -1];
        __weak SGRLandscapeLyricsController *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSkipWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRLandscapeLyricsController *screen = weakSelf;
            if (screen && screen->_slide == slide && screen->_leaving) [screen textBackFrom:side];
        });
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        SGRAnimate(SGRMotionLayout, ^{
            text.transform = CGAffineTransformIdentity;
            text.alpha = 1;
        }, nil);
    }
}

- (void)textBackFrom:(CGFloat)side {
    _leaving = 0;
    UIView *text = _text;
    [text.layer removeAllAnimations];
    text.alpha = 0;
    text.transform = SGRReduceMotion() ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(side * kSkipSlide, 0);
    SGRAnimate(SGRMotionLayout, ^{ text.transform = CGAffineTransformIdentity; }, nil);
    SGRAnimate(SGRMotionFade, ^{ text.alpha = 1; }, nil);
}

- (void)turnBack {
    sg_shut = YES;
    SGRPlayerShowLandscape(NO);
}

// A swipe down closes the player onto an app on its side: Spotify's own arrow, under this screen, which goes once the player
// has (followPlayer).
- (void)draggedDown:(UIPanGestureRecognizer *)pan {
    if (pan.state != UIGestureRecognizerStateEnded || [pan velocityInView:self.view].y < 0) return;
    if ([pan translationInView:self.view].y > kCloseDrag) [closeControl() sendActionsForControlEvents:UIControlEventTouchUpInside];
}

// VoiceOver's two-finger scrub.
- (BOOL)accessibilityPerformEscape {
    [self turnBack];
    return YES;
}

#pragma mark - the lyrics

// The lyrics or the controls on the column, as the portrait player has them open or not: one crossfade, the title and
// its buttons moving to their row in it.
- (void)showLyrics {
    SGRPlayerLyricsButtonFollow(_lyricsButton);
    BOOL lines = SGRPlayerLyricsOpen();
    if (lines == _lines) return;
    _lines = lines;
    [self holdLine];
    _alone = NO;
    _wake.enabled = NO;
    UIView *view = self.view, *stage = _stage;
    if (lines) {
        if (!_lyrics) [self makeLyrics];
        _lyrics.seeksBelow = _lyrics.seeksAbove = 0;   // closed on their own, they kept the limits of that
        // Out of the window while they are away, so their display link stops with them.
        [view insertSubview:stage aboveSubview:_controls];
        // In its place before it fades in, or it would grow into it.
        [UIView performWithoutAnimation:^{ [self placeStage]; }];
    }
    [self runProgress];
    [self showModes];
    void (^change)(void) = ^{
        stage.alpha = lines ? 1 : 0;
        [self fadeControls];
        [self showButtons:YES];
        [view setNeedsLayout];
        [view layoutIfNeeded];
    };
    void (^done)(BOOL) = ^(BOOL finished) {
        if (!self->_lines) [stage removeFromSuperview];
    };
    if (view.window) SGRAnimateLayout(view, change, done);
    else {
        change();
        done(YES);
    }
    [self restartRest];
    SGLog(@"redesign player: landscape %@", lines ? @"with the lyrics" : @"with the controls");
}

- (void)makeLyrics {
    _lyrics = [[SGRKaraokeView alloc] initWithFrame:_stage.bounds];
    _lyrics.keepsSing = YES;
    __weak SGRLandscapeLyricsController *weakSelf = self;
    _lyrics.browsingBegan = ^(BOOL onward) {
        if (onward) [weakSelf rest];
        else [weakSelf wake];
    };
    [_stage addSubview:_lyrics];
}

- (void)showButtons:(BOOL)shown {
    // Keeping the title (Player.h), the title and the artist stay over the lines.
    NSArray<UIView *> *fading = @[_refuse, _add, _more, _lyricsButton, _route, _routeName, _queue];
    if (SGRLyricsHideMode() != SGRLyricsHideControls) fading = [fading arrayByAddingObject:_head];
    for (UIView *view in fading) view.alpha = shown ? 1 : 0;
    // Its own mark of whether there are lyrics to open, over the alpha just written.
    if (shown && !_lyricsButton.enabled) _lyricsButton.enabled = NO;
    _lyrics.extrasHidden = !shown;
}

- (void)setAlone:(BOOL)alone {
    if (alone == _alone || (alone && (![self linesOverControls] || SGKeepsControlsUp()))) return;
    _alone = alone;
    _wake.enabled = alone;
    if (!alone) {
        // The tap that brought the buttons back is still being handed round, and must not seek.
        _lyrics.seeksBelow = CGFLOAT_MAX;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_alone) return;
            self->_lyrics.seeksBelow = self->_lyrics.seeksAbove = 0;
        });
    }
    // Back at a touch, away on their own time, each from where the other had got to, as in the portrait player.
    SGRAnimateLayout(_stage, ^{
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    }, nil);
    SGRAnimate(alone ? SGRMotionFade : SGRMotionRespond, ^{ [self showButtons:!alone]; }, nil);
    [self restartRest];
}

- (void)rest {
    if (!self.presentedViewController) [self setAlone:YES];
}

- (void)wake {
    [self setAlone:NO];
    [self restartRest];
}

- (void)restartRest {
    [_rest invalidate];
    _rest = nil;
    if (![self linesOverControls] || _alone || _touching || SGRLyricsHideMode() == SGRLyricsHideOff || SGPlayerState().isPaused || SGKeepsControlsUp()
        || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    __weak SGRLandscapeLyricsController *weakSelf = self;
    _rest = [NSTimer scheduledTimerWithTimeInterval:kLandscapeRest repeats:NO block:^(NSTimer *timer) {
        SGRLandscapeLyricsController *screen = weakSelf;
        if (!screen) return;
        // A menu or a sheet over the lines keeps the buttons up, and so does Sing getting ready: the clock runs again.
        if (SGSingCurrentState() != SGSingStatePreparing) [screen rest];
        if (!screen->_alone) [screen restartRest];
    }];
}

// From the window, of every touch on the screen.
- (void)touching:(BOOL)touching {
    if (touching == _touching) return;
    _touching = touching;
    if (touching) SGRPlayerLyricsStayAway();
    if (!_alone) [self restartRest];
}

// The swipe down and the title's across. Across elsewhere, a finger is on the progress bar or the volume.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (![recognizer isKindOfClass:UIPanGestureRecognizer.class]) return YES;
    CGPoint velocity = [(UIPanGestureRecognizer *)recognizer velocityInView:self.view];
    return recognizer.view == _head ? fabs(velocity.x) > fabs(velocity.y) : velocity.y > fabs(velocity.x);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return recognizer == _wake;
}

// A touch on Sing's mic is the mic's, and one on a line that seeks is the line's: neither brings the buttons back.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    // Over the lines alone a touch on the title only brings the buttons back.
    if (recognizer.view == _head) return !_alone;
    // The swipe down: on the lines a finger scrolls.
    if (recognizer != _wake) return ![touch.view isDescendantOfView:_stage];
    for (UIView *view = touch.view; view; view = view.superview) {
        if ([view isKindOfClass:SGRSingButton.class]) return NO;
        if (view == _lyrics) return ![_lyrics tapSeeksAt:[touch locationInView:_lyrics]];
    }
    return YES;
}

@end

@interface SGRLandscapeWindow : UIWindow
@end

@implementation SGRLandscapeWindow
- (void)sendEvent:(UIEvent *)event {
    [super sendEvent:event];
    if (event.type != UIEventTypeTouches || self != sg_window) return;
    BOOL touching = NO;
    for (UITouch *touch in [event touchesForWindow:self]) {
        if (touch.phase != UITouchPhaseEnded && touch.phase != UITouchPhaseCancelled) touching = YES;
    }
    [(SGRLandscapeLyricsController *)self.rootViewController touching:touching];
}
@end

#pragma mark - turning

static void answerForOrientations(void) {
    static dispatch_once_t once;
    if (SGRAppTurns()) return;   // every window may turn by then
    dispatch_once(&once, ^{
        SGRAnswerOrientations(^UIInterfaceOrientationMask(UIWindow *window) { return SGRIsLandscapePlayer(window) ? UIInterfaceOrientationMaskLandscape : 0; });
    });
}

// A landscape window still clear when no turn is coming to fade it in.
static void reveal(UIWindow *window) {
    if (!window || window != sg_window || window.alpha >= 1) return;
    SGRAnimate(SGRMotionFade, ^{ window.alpha = 1; }, ^(BOOL finished) { coverWith(window); });
}

// Over an app on its side the screen comes up in front of a picture of it: Spotify's window turns upright for its player at
// once, which would show through the fade.
static void riseOverApp(UIWindow *window, UIWindowScene *scene) {
    UIView *picture = [scene.screen snapshotViewAfterScreenUpdates:NO], *screen = window.rootViewController.view;
    [window insertSubview:picture atIndex:0];
    window.alpha = 1;
    screen.alpha = 0;
    SGRAnimate(SGRMotionFade, ^{ screen.alpha = 1; }, ^(BOOL finished) {
        [picture removeFromSuperview];
        coverWith(window);
    });
}

// refused: what to do when iOS does not turn the scene. Main queue.
static void requestOrientations(UIWindowScene *scene, UIInterfaceOrientationMask mask, dispatch_block_t refused) {
    UIWindowSceneGeometryPreferencesIOS *preferences = [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:mask];
    [scene requestGeometryUpdateWithPreferences:preferences errorHandler:^(NSError *error) {
        SGLog(@"redesign player: the scene did not turn: %@", SGErrorCode(error));
        if (refused) dispatch_async(dispatch_get_main_queue(), refused);
    }];
}

static SGRLandscapeLyricsController *shownScreen(void) {
    return (SGRLandscapeLyricsController *)sg_window.rootViewController;
}

static void followPlayer(void);

void SGRPlayerLandscapeLyricsChanged(void) {
    [shownScreen() showLyrics];
    // Left by Exit Full Screen, it is asked for again by the next opening of the lyrics where nobody turns the device for it.
    if (spotifyTurns() && !SGRPlayerLyricsOpen()) sg_shut = NO;
    followPlayer();
}

void SGRPlayerLandscapeLyricLineChanged(void) {
    SGRLandscapeLyricsController *screen = shownScreen();
    UIView *view = screen.viewIfLoaded;
    if (!view.window) {
        [screen holdLine];
        return;
    }
    SGRAnimateLayout(view, ^{
        [screen holdLine];
        [view setNeedsLayout];
        [view layoutIfNeeded];
    }, nil);
}

void SGRPlayerLandscapeVideoChanged(void) {
    followPlayer();
}

void SGRPlayerLandscapeBackgroundChanged(void) {
    [shownScreen() showBackground];
}

static UIWindow *giveKeyBack(UIWindowScene *scene, UIWindow *from) {
    for (UIWindow *other in scene.windows) {
        if (other == from || other.hidden || other.windowLevel != UIWindowLevelNormal) continue;
        [other makeKeyWindow];
        return other;
    }
    return nil;
}

static UIWindowScene *appScene(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) return (UIWindowScene *)scene;
    }
    return nil;
}

void SGRPlayerShowLandscape(BOOL show) {
    UIWindowScene *scene = sg_window ? sg_window.windowScene : appScene();
    if (!scene) return;
    if (show && !sg_window) {
        answerForOrientations();
        sg_window = [[SGRLandscapeWindow alloc] initWithWindowScene:scene];
        sg_window.windowLevel = UIWindowLevelNormal + 1;
        // The window is the mod's own, so what it presents (a menu, Sing's alerts, a line's meanings) is dark too.
        sg_window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        sg_window.alpha = 0;
        sg_window.rootViewController = [SGRLandscapeLyricsController new];
        [sg_window makeKeyAndVisible];
        // In a phone's scene that stays upright the screen has no place: it goes, and is shut until the phone has stood
        // upright, or it would be asked for again at once. One that turns by itself does, whatever this request came to.
        __weak UIWindow *asked = sg_window;
        requestOrientations(scene, UIInterfaceOrientationMaskLandscape, ^{
            if (!asked || asked != sg_window) return;
            if (spotifyTurns() || UIInterfaceOrientationIsLandscape(scene.interfaceOrientation)) {
                reveal(asked);
                return;
            }
            sg_shut = YES;
            SGRPlayerShowLandscape(NO);
        });
        if (UIInterfaceOrientationIsLandscape(scene.interfaceOrientation)) {
            if (SGRAppTurns()) riseOverApp(sg_window, scene);
            else reveal(sg_window);
        }
        SGLog(@"redesign player: turned sideways");
    } else if (!show && sg_window) {
        UIWindow *window = sg_window;
        sg_window = nil;
        SGRSetCoveringWindow(nil);
        window.userInteractionEnabled = NO;
        // A sheet up over the lines (a line's meanings) goes with them, or it would be left on a hidden window.
        [window.rootViewController dismissViewControllerAnimated:NO completion:nil];
        [window.rootViewController setNeedsUpdateOfSupportedInterfaceOrientations];
        requestOrientations(scene, wayBack(), nil);
        // Spotify's window turns as it becomes key. Onto an app on its side that has to be under this one, not after it.
        if (closedOntoTurningApp()) {
            [giveKeyBack(scene, window) layoutIfNeeded];
            SGRAppPlaceUnderPlayer();
        }
        // Faded out as the scene turns back; the player is key again once it is gone, unless the screen
        // came back meanwhile.
        SGRAnimate(SGRMotionFade, ^{ window.alpha = 0; }, ^(BOOL finished) {
            window.hidden = YES;
            // The screen goes with the window, and its lines' display link with it.
            window.rootViewController = nil;
            if (sg_window) return;
            giveKeyBack(scene, window);
            // The app's safe area follows only now, and UIKit moves an album by the difference.
            if (closedOntoTurningApp()) dispatch_async(dispatch_get_main_queue(), ^{ SGRAppPlaceUnderPlayer(); });
            // The phone may have been laid on its side again meanwhile, when this window still counted as over the player.
            followPlayer();
        });
        SGLog(@"redesign player: turned back");
    }
}

// What the player shows has a place on the screen: a music video stays in Spotify's player, and where Spotify turns by itself
// the screen is only the lyrics'.
static BOOL belongs(void) {
    return SGRPlayerLyricsOpen() || (!spotifyTurns() && !SGRPlayerVideoShowing());
}

// A phone lying flat or upside down keeps the app the way it was, and so its player.
static BOOL onItsSide(void) {
    // An open iPhone Duo says it is upright when its app is on its side, and the other way round (simulator, iOS 27).
    if (isOpenDuo()) return UIInterfaceOrientationIsLandscape(appScene().interfaceOrientation);
    UIDeviceOrientation orientation = UIDevice.currentDevice.orientation;
    if (UIDeviceOrientationIsLandscape(orientation)) return YES;
    if (!(SGRAppTurns() || isPad()) || orientation == UIDeviceOrientationPortrait) return NO;
    return UIInterfaceOrientationIsLandscape(appScene().interfaceOrientation);
}

// The screen goes with what it has no place for, and comes on a phone already on its side once the player is open and
// still with nothing over it.
static void followPlayer(void) {
    if (sg_window) {
        if (!belongs() || closedOntoTurningApp()) SGRPlayerShowLandscape(NO);
    } else if (onItsSide() && !sg_shut && SGEnabled(SGRKeyLyricsLandscape) && belongs()
               && SGPlayerIsOpen() && (SGRAppTurns() || !SGRPlayerIsTransitioning()) && !SGRPlayerCoveredBySheet()) {
        SGRPlayerShowLandscape(YES);
    }
}

// Only a phone keeps its app as it was when it is turned upside down.
static BOOL standsUpright(void) {
    if (isOpenDuo()) return !onItsSide();
    UIDeviceOrientation orientation = UIDevice.currentDevice.orientation;
    return isPad() ? UIDeviceOrientationIsPortrait(orientation) : orientation == UIDeviceOrientationPortrait;
}

static void orientationChanged(void) {
    if (standsUpright()) {
        sg_shut = NO;
        SGRPlayerShowLandscape(NO);
    } else followPlayer();
}

// Something of Spotify's came up in a window under the screen: a device picker, the queue, an alert.
%hook UIViewController
- (void)presentViewController:(UIViewController *)presented animated:(BOOL)animated completion:(void (^)(void))completion {
    %orig;
    if (!sg_window || SGRSystemMenuHolds(presented)) return;
    // Where it came up, not where it was asked for: the ⋯ menu takes Spotify's sheet into an unseen window of its own.
    UIWindow *window = presented.presentingViewController.viewIfLoaded.window;
    if (window && window != sg_window && window.windowLevel == UIWindowLevelNormal) SGRPlayerShowLandscape(NO);
}

// And went, by a swipe as well: a phone still on its side has the player back on its side.
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (!sg_window && self.isBeingDismissed && SGPlayerIsOpen()) dispatch_async(dispatch_get_main_queue(), ^{ followPlayer(); });
}
%end

// The ⋯ menu's Go to album. A phone's player closes for it; an iPad's and an open iPhone Duo's stays up beside the page, which
// opened unseen under this screen. A page inside a sheet (Show Spotify Code) is shown with its sheet.
%hook SPNavigationController
- (void)pushViewController:(UIViewController *)page animated:(BOOL)animated {
    %orig;
    UIViewController *stack = (UIViewController *)self;
    // A stack that is not on screen yet is a sheet being made: its first page is pushed as well.
    if (!sg_window || !spotifyTurns() || !stack.viewIfLoaded.window || stack.presentingViewController) return;
    sg_shut = YES;
    SGRPlayerShowLandscape(NO);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIDevice.currentDevice beginGeneratingDeviceOrientationNotifications];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:UIDeviceOrientationDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (NSThread.isMainThread) orientationChanged();
            else dispatch_async(dispatch_get_main_queue(), ^{ orientationChanged(); });
        }];
        // The phone may have turned while the player was on its way up.
        [center addObserverForName:SGPlayerTransitionEndedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (closedOntoTurningApp()) sg_shut = NO;
            dispatch_async(dispatch_get_main_queue(), ^{ followPlayer(); });
        }];
        // From an app on its side it comes up at once, over Spotify's opening of an upright player.
        if (SGRAppTurns()) [center addObserverForName:SGPlayerTransitionNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (SGPlayerIsOpen()) followPlayer();
        }];
    });
}
