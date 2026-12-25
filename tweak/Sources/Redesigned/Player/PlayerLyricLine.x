// The line being sung, between the artist and the progress bar (SGRLyricLine.h), and the room it stands in. It takes the
// place of Spotify's own preview, which was several rows between the cover and the title and shrank the cover for them.
//
// Tree (trees/clean/player/01.txt): id=npv.bottomStackView holds the information unit (the title and the artist, 8 points
// under them) and the duration unit (the progress bar, 10 points down) one after the other; the AI DJ's player has units
// of its own in the same order. The room is the stack's own spacing between the two, so Spotify makes the band of the
// cover over the stack that much lower itself, and everything under the line stands where it did. It is there for a whole
// song that has timed lyrics, never for a line: nothing moves as lines come and go. Where the rows have the Music app's
// places (PlayerRows.m) it is there for every song. The line is a view of the stack's that
// it does not arrange, tied to the duration unit.
//
// The line obeys Spotify's own switch for lyrics in the player, one for all songs: with it off a song is as one without
// lyrics here. Spotify shows the switch as a chip over the title ("Hide lyrics") and as a row of the track's menu, each by a
// flag. The chip is kept away, as it goes on saying the old state after the row was used, and the row is always there: the
// player's menu has it as Lyrics Line (PlayerMenu.m).
//
// The preview sits under the cover in its cell: hidden, and the cover takes its room back. Spotify picks its class, on
// either version: Lyrics_NPVContainerKit.LyricsContainerView or Lyrics_NPVElementsKitImpl.LyricsElementWrapperView.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Theme/PlayerSkin.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PlayerVoice.h"
#import "Player.h"
#import "SGRLyricLine.h"

static const CGFloat kAround = 8;         // the room is the line's height and this
static const CGFloat kInfoFoot = 8, kBarHead = 10;   // empty under the artist, and over the bar
static const CGFloat kPreviewRoom = 100;   // what Spotify's preview takes from the cover, as measured on 9.1.90
static const CGFloat kNearer = 4;         // how far the line is under the middle between them
// The cover is not made smaller than this for a line, and a view under it is not the player's cover.
static const CGFloat kCoverLeast = 200;
// How long the room waits for a new song's lyrics before it is given back.
static const NSTimeInterval kLookGrace = 3;

static __weak UIViewController *sg_info;
static __weak UIViewController *sg_duration;
static __weak UIStackView *sg_stack;
static SGRLyricLineView *sg_line;
static NSLayoutConstraint *sg_height, *sg_bottom, *sg_leading, *sg_trailing;
static BOOL sg_wanted, sg_stands;   // the song has a line, and the player has the room for it
static BOOL sg_off;                 // Spotify's switch, as last read
static char kGivenKey;              // the room a stack has for it
static BOOL sg_waiting;
static NSUInteger sg_wait;
static NSString *sg_uri;

BOOL SGRPlayerLyricLineOn(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ on = SGEnabled(SGRKeyPlayerLyricLine); });
    return on;
}

BOOL SGRPlayerLyricLineWanted(void) {
    return sg_wanted;
}

static CGFloat roomHeight(void) {
    return [SGRLyricLineView rowHeight] + kAround;
}

CGFloat SGRPlayerLyricLineRoom(void) {
    return SGRPlayerLyricLineOn() ? roomHeight() : kPreviewRoom;
}

CGFloat SGRPlayerLyricLineGiven(UIStackView *stack) {
    return [objc_getAssociatedObject(stack, &kGivenKey) doubleValue];
}

static UIStackView *stackOf(UIView *info, UIView *duration) {
    for (UIView *view = info; view.superview; view = view.superview) {
        if ([view.superview isKindOfClass:UIStackView.class] && [((UIStackView *)view.superview).arrangedSubviews containsObject:view]
            && [duration isDescendantOfView:view.superview]) return (UIStackView *)view.superview;
    }
    return nil;
}

// The arranged view of the stack a unit is in.
static UIView *arranged(UIView *view, UIStackView *stack) {
    while (view && view.superview != stack) view = view.superview;
    return view;
}

static void hold(void) {
    BOOL away = SGRPlayerLyricsOpen() || !sg_stands;
    sg_line.held = away || !SGPlayerIsOpen() || SGRPlayerSkinShowing();
    CGFloat alpha = away ? 0 : 1;
    if (sg_line.alpha == alpha) return;
    if (sg_line.window && !SGRPlayerIsTransitioning()) SGRAnimate(SGRMotionFade, ^{ sg_line.alpha = alpha; }, nil);
    else sg_line.alpha = alpha;
}

static void place(BOOL animated) {
    UIView *info = sg_info.viewIfLoaded, *duration = sg_duration.viewIfLoaded;
    UIStackView *stack = info && duration ? stackOf(info, duration) : nil;
    if (!stack) return;
    UIView *above = arranged(info, stack), *below = arranged(duration, stack);
    CGFloat spacing = [stack customSpacingAfterView:above];
    CGFloat given = spacing == UIStackViewSpacingUseDefault ? 0 : spacing, room = roomHeight();
    // The band the cover has with no room given.
    CGRect band = SGRPlayerArtworkAreaIn(stack);
    BOOL fits = CGRectIsNull(band) || band.size.height + given - room >= kCoverLeast;
    sg_stands = sg_wanted && fits;
    // The slot stays, empty, for a song without a line, so the title stands still from song to song.
    BOOL gives = fits && (sg_wanted || SGRPlayerSpacesRows(stack));
    if (!sg_line) {
        sg_line = [SGRLyricLineView new];
        sg_line.alpha = 0;
        sg_line.translatesAutoresizingMaskIntoConstraints = NO;
    }
    if (sg_stack != stack || sg_line.superview != stack || sg_bottom.secondItem != below) {
        [sg_line removeFromSuperview];
        [stack addSubview:sg_line];
        sg_stack = stack;
        sg_height = [sg_line.heightAnchor constraintEqualToConstant:0];
        sg_bottom = [sg_line.bottomAnchor constraintEqualToAnchor:below.topAnchor];
        sg_leading = [sg_line.leadingAnchor constraintEqualToAnchor:stack.leadingAnchor];
        sg_trailing = [sg_line.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor];
        [NSLayoutConstraint activateConstraints:@[sg_leading, sg_trailing, sg_height, sg_bottom]];
    }
    // An iPhone Duo opens and closes under the same stack.
    CGFloat side = SGRPlayerSide(stack);
    if (sg_leading.constant != side) {
        sg_leading.constant = side;
        sg_trailing.constant = -side;
    }
    // Between the artist and the bar, a little nearer the bar.
    CGFloat height = [SGRLyricLineView rowHeight];
    if (sg_height.constant != height) sg_height.constant = height;
    CGFloat middle = kNearer - round((room + kInfoFoot - kBarHead - height) / 2);
    if (sg_bottom.constant != middle) sg_bottom.constant = middle;
    if (fabs(given - (gives ? room : 0)) > 0.5) {
        void (^give)(void) = ^{
            objc_setAssociatedObject(stack, &kGivenKey, @(gives ? room : 0), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [stack setCustomSpacing:gives ? room : UIStackViewSpacingUseDefault afterView:above];
        };
        UIView *host = SGRPlayerSpotifyView();
        if (animated && host.window && !SGRPlayerIsTransitioning()) {
            SGRAnimateLayout(host, ^{
                give();
                [host layoutIfNeeded];
            }, nil);
        } else {
            give();
        }
        SGLog(@"redesign player: %@ for the sung line", gives ? [NSString stringWithFormat:@"%.0fpt", room] : @"no room");
    }
    hold();
}

static void want(BOOL wanted) {
    if (sg_wanted == wanted) return;
    sg_wanted = wanted;
    place(YES);
    SGRPlayerLandscapeLyricLineChanged();
}

// Where Spotify keeps its switch (Lyrics_NPVElementsKitImpl.LyricsSwitchObserverImpl, read in 9.1.90 and 9.2.10): one bool
// for the whole app, written as either control is tapped and read back at launch. Spotify writes it only where its flag
// ios-feature-lyrics.persistent_selected_state_enabled is on; with none written the line shows.
static NSString *const kSpotifySwitch = @"lyricsButtonNPVEnabled";

BOOL SGRPlayerLyricsSwitchedOff(void) {
    id on = [NSUserDefaults.standardUserDefaults objectForKey:kSpotifySwitch];
    return [on isKindOfClass:NSNumber.class] && ![on boolValue];
}

static void ask(void);

static void waitThenAsk(void) {
    NSUInteger wait = ++sg_wait;
    sg_waiting = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLookGrace * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (wait != sg_wait) return;
        sg_waiting = NO;
        ask();
    });
}

// Whether the song playing gets a line. Between two songs the room stays as it is until the new one's timed lyrics are in
// or known to be missing (plain ones can come in first, with the timed still asked for), and through the AI DJ's talking.
static void ask(void) {
    if (sg_off) {
        want(NO);
        return;
    }
    // The song just reported: the player itself still names the one before as a song begins.
    NSString *uri = SGURIString(SGPlayerState().track.URI), *track = SGKaraokeTrackIn(SGPlayerState());
    if ([uri hasPrefix:@"spotify:media:"] || SGPlayerVoice()) return;
    if (uri != sg_uri && ![uri isEqualToString:sg_uri]) {
        sg_uri = uri;
        waitThenAsk();
    }
    if (track && SGRLyricRowLines(SGKaraokeLinesForTrack(track))) want(YES);
    else if (!sg_wanted || sg_waiting) return;
    else if (track && (SGKaraokeLooking(track) || SGLyricsFetching(track))) waitThenAsk();
    else want(NO);
}

void SGRPlayerLyricLineUpdate(void) {
    if (!SGRPlayerLyricLineOn()) return;
    ask();
    hold();
    [sg_line follow];
}

@interface SGRPlayerLyricLineWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGRPlayerLyricLineWatcher
- (void)playerStateDidChange:(SPTPlayerState *)state {
    ask();
}
- (void)linesKept:(NSNotification *)note {
    if ([note.object isEqual:SGKaraokeTrackIn(SGPlayerState())]) ask();
}
// Spotify's switch, on the thread that wrote it.
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL off = SGRPlayerLyricsSwitchedOff();
        if (sg_off == off) return;
        sg_off = off;
        SGLog(@"redesign player: Spotify's lyrics switch is %@", off ? @"off" : @"on");
        ask();
    });
}
// A player style came or went too.
- (void)covered:(NSNotification *)note {
    hold();
}
@end

static SGRPlayerLyricLineWatcher *sg_watcher;

static void unitLaidOut(UIViewController *unit, BOOL info) {
    // The AI DJ's units and the ordinary ones are both alive after a change of mode: the one on screen counts.
    if (!unit.viewIfLoaded.window && (info ? sg_info : sg_duration).viewIfLoaded.window) return;
    if (info) sg_info = unit;
    else sg_duration = unit;
    place(NO);
}

%hook _TtC20NowPlaying_ModesImpl23InformationElementsUnit
- (void)viewDidLayoutSubviews {
    %orig;
    unitLaidOut((UIViewController *)self, YES);
}
%end

%hook _TtC20NowPlaying_ModesImpl19DurationElementUnit
- (void)viewDidLayoutSubviews {
    %orig;
    unitLaidOut((UIViewController *)self, NO);
}
%end

%group SGRDJInformationLine
%hook SGRDJInformationUnit
- (void)viewDidLayoutSubviews {
    %orig;
    unitLaidOut((UIViewController *)self, YES);
}
%end
%end

%group SGRDJDurationLine
%hook SGRDJDurationUnit
- (void)viewDidLayoutSubviews {
    %orig;
    unitLaidOut((UIViewController *)self, NO);
}
%end
%end

#pragma mark - Spotify's preview

static Class tiltClass(void) {
    static Class tilt;
    if (!tilt) tilt = NSClassFromString(@"_TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView");
    return tilt;
}

// The largest square of the view the cover sits in, centered. Bounds and a center: the tilt view carries a transform.
static void fillRoom(UIView *tilt) {
    CGRect room = tilt.superview.bounds;
    CGFloat side = MIN(room.size.width, room.size.height);
    if (side < kCoverLeast) return;
    CGPoint middle = CGPointMake(round(CGRectGetMinX(room) + (room.size.width - side) / 2) + side / 2,
                                 round(CGRectGetMinY(room) + (room.size.height - side) / 2) + side / 2);
    CGRect bounds = (CGRect){tilt.bounds.origin, CGSizeMake(side, side)};
    if (CGRectEqualToRect(tilt.bounds, bounds) && CGPointEqualToPoint(tilt.center, middle)) return;
    tilt.bounds = bounds;
    tilt.center = middle;
    [tilt setNeedsLayout];
}

// The preview and the cover are laid out by the same view, which gives the cover a new place, and no new size, as the
// preview grows.
static void fillBeside(UIView *preview) {
    for (UIView *view in preview.superview.subviews) {
        if ([view isKindOfClass:tiltClass()]) fillRoom(view);
    }
}

static BOOL inCoverCell(UIView *tilt) {
    static Class cell;
    if (!cell) cell = NSClassFromString(@"_TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl");
    for (UIView *view = tilt.superview; view; view = view.superview) {
        if ([view isKindOfClass:cell]) return YES;
    }
    return NO;
}

// The older one.
%hook _TtC22Lyrics_NPVContainerKit19LyricsContainerView
- (void)setHidden:(BOOL)hidden {
    %orig(YES);
}
- (void)didMoveToWindow {
    %orig;
    ((UIView *)self).hidden = YES;
}
- (void)layoutSubviews {
    %orig;
    fillBeside((UIView *)self);
}
%end

// The one 9.1.90 and 9.2.10 showed.
%hook _TtC25Lyrics_NPVElementsKitImpl24LyricsElementWrapperView
- (void)setHidden:(BOOL)hidden {
    %orig(YES);
}
- (void)didMoveToWindow {
    %orig;
    ((UIView *)self).hidden = YES;
}
- (void)layoutSubviews {
    %orig;
    fillBeside((UIView *)self);
}
%end

%hook _TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl
- (void)layoutSubviews {
    %orig;
    SGForEachView((UIView *)self, ^(UIView *view) {
        if ([view isKindOfClass:tiltClass()]) fillRoom(view);
    });
}
%end

// Again before the tilt view lays out, so the cover, and the corners and shadow PlayerArtwork.x puts on it, follow.
%hook _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView
// Spotify also moves it up for the preview after its last layout pass: in a player beside an iPad's page the cover stood under
// the header.
- (void)setCenter:(CGPoint)center {
    %orig;
    if (inCoverCell((UIView *)self)) fillRoom((UIView *)self);
}
- (void)layoutSubviews {
    if (inCoverCell((UIView *)self)) fillRoom((UIView *)self);
    %orig;
}
%end

%ctor {
    // Registered whatever the switch says: the flag rows elsewhere lock to these while it is on.
    SGRedesignForceFlags(@"player lyrics", @{
        @"ios-feature-lyrics.lyrics_entry_point_enabled": @NO,           // the chip
        @"ios-feature-lyrics.lyrics_context_menu_toggle_enabled": @YES,  // the row
        @"ios-feature-lyrics.persistent_selected_state_enabled": @YES,   // the state kept in kSpotifySwitch
    });
    if (!SGRedesignedUI() || !SGRPlayerLyricLineOn()) return;
    %init;
    Class djInformation = SGRDJClass(@"DJMInformationUnitViewController"), djDuration = SGRDJClass(@"DJMDurationElementsUnit");
    if (djInformation) %init(SGRDJInformationLine, SGRDJInformationUnit = djInformation);
    if (djDuration) %init(SGRDJDurationLine, SGRDJDurationUnit = djDuration);
    sg_watcher = [SGRPlayerLyricLineWatcher new];
    sg_off = SGRPlayerLyricsSwitchedOff();
    [NSUserDefaults.standardUserDefaults addObserver:sg_watcher forKeyPath:kSpotifySwitch options:0 context:NULL];
    SGAddPlayerStateObserver(sg_watcher);
    [NSNotificationCenter.defaultCenter addObserver:sg_watcher selector:@selector(linesKept:) name:SGKaraokeLinesKeptNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:sg_watcher selector:@selector(covered:) name:SGRCoveringWindowDidChangeNotification object:nil];
    // The player has opened, or is about to close.
    SGRObservePlayerTransition(sg_watcher, ^(id owner) { hold(); }, ^(id owner) { place(YES); });
    SGRequireClasses(@[
        @"_TtC20NowPlaying_ModesImpl23InformationElementsUnit",
        @"_TtC20NowPlaying_ModesImpl19DurationElementUnit",
        @"_TtC22Lyrics_NPVContainerKit19LyricsContainerView",
        @"_TtC25Lyrics_NPVElementsKitImpl24LyricsElementWrapperView",
        @"_TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView",
    ]);
}
