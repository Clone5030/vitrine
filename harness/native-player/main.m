// The native player's scrub and cover room on the simulator: Native/Player/PlayerScrub.x and
// PlayerDeclutter.x run over mocks under Spotify's class names, and each check logs ok or WRONG. The log
// ends with `native player checks: n of m right -- PASS` or `FAIL`.
//
//     scrub   a mock of the progress bar's slider tracked in code (issue #172): the player list's pan off
//             while it tracks, back at its end, at a cancel and when the slider leaves the window, a pan
//             that was off already left off, and a sideways list between them left alone
//     steps   the same bar given the song's position 20 times a second (Shared/Player/ProgressBarSteps.x): it moves
//             once a pixel, once a second in a long episode, and at once for a seek, a new song and a finger
//     ticks   the display link behind that bar: Spotify's handler runs once a pixel and at each new second of the time
//             played and the time left, and at once for a new state, a seek and a finger
//     cover   Spotify's layout for a track with lyrics, a smaller cover over the preview (issue #77):
//             untouched with Lyrics preview shown, the cover a centered square of its room with it hidden,
//             and a small cover and a tilt view outside the cover cell untouched
//     footer  Queue, Share and Connect each hidden by its own switch in the footer's first layout pass, where
//             the unit's view lays out before the row under it has given its buttons a width
#import <UIKit/UIKit.h>
#import "Native/Player/NowPlaying.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/SponsorBlock/SGSponsorBlockOverlay.h"

// PlayerScrub.x hands the slider to SponsorBlock's segment bar, which is not under test here.
@implementation SGSponsorBlockOverlay
+ (void)attachToSlider:(UIView *)slider {}
+ (void)sliderLaidOut:(UIView *)slider {}
+ (void)refreshAll {}
@end

#pragma mark - Spotify's classes, mocked

// Hooked by PlayerDeclutter.x but not looked at here.
@interface _TtC12Element_List18CollectionViewCell : UICollectionViewCell @end
@implementation _TtC12Element_List18CollectionViewCell @end
@interface _TtC20NowPlaying_ModesImpl28PlaybackControlsElementsUnit : UIViewController @end
@implementation _TtC20NowPlaying_ModesImpl28PlaybackControlsElementsUnit @end
@interface _TtC20NowPlaying_ModesImpl18FooterElementsUnit : UIViewController @end
@implementation _TtC20NowPlaying_ModesImpl18FooterElementsUnit @end
@interface _TtC20NowPlaying_ModesImpl23InformationElementsUnit : UIViewController @end
@implementation _TtC20NowPlaying_ModesImpl23InformationElementsUnit @end

@interface _TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl : UIView @end
@implementation _TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl @end
@interface _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView : UIView @end
@implementation _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView @end
@interface _TtC22Lyrics_NPVContainerKit19LyricsContainerView : UIView @end
@implementation _TtC22Lyrics_NPVContainerKit19LyricsContainerView
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 64); }
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(size.width, 64); }
@end

static BOOL sg_tracking;

// The progress bar's slider, tracking without a touch so it can be scrubbed in code.
@interface _TtCO17NowPlaying_ECMKit11ProgressBar6Slider : UISlider @end
@implementation _TtCO17NowPlaying_ECMKit11ProgressBar6Slider
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event { return YES; }
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {}
- (void)cancelTrackingWithEvent:(UIEvent *)event {}
- (BOOL)isTracking { return sg_tracking; }
@end

// The now playing platform ProgressBarSteps.x asks for the position.
@interface HarnessPlayer : NSObject <SGNowPlayingPlayer>
@property (nonatomic) SPTPlayerState *playerState;
@property (nonatomic) double position, duration;
@end
@implementation HarnessPlayer
@end
static HarnessPlayer *sg_player;
id<SGNowPlayingPlayer> SGNowPlayingPlayer(void) { return sg_player; }

// The display link's target: shows the position on the bar and as the two times.
static UISlider *sg_linkBar;
static NSUInteger sg_shown;
static double sg_shownSecond, sg_shownLeft;
@interface _TtC23NowPlaying_ElementsImplP33_DF1AB6997AA3B81D0CB076B1262C83C211WeakWrapper : NSObject @end
@implementation _TtC23NowPlaying_ElementsImplP33_DF1AB6997AA3B81D0CB076B1262C83C211WeakWrapper
- (void)displayLinkFired:(CADisplayLink *)link {
    sg_shown++;
    sg_linkBar.value = sg_player.position;
    sg_shownSecond = floor(sg_player.position);
    sg_shownLeft = floor(sg_player.duration - sg_player.position);
}
@end

#pragma mark - checks

static NSUInteger sg_right, sg_checks;

static void check(NSString *step, BOOL ok, NSString *detail) {
    sg_checks++;
    if (ok) sg_right++;
    NSLog(@"[harness] %@: %@ -- %@", step, detail ?: @"", ok ? @"ok" : @"WRONG");
}

static void hideLyricsPreview(BOOL hidden) {
    [NSUserDefaults.standardUserDefaults setBool:hidden forKey:SGHideLyricsInline];
}

static void runScrubChecks(UIWindow *window) {
    UIScrollView *list = [[UIScrollView alloc] initWithFrame:window.bounds];
    list.accessibilityIdentifier = @"scrolling_npv_collection_view_accessibility_identifier";
    list.contentSize = CGSizeMake(window.bounds.size.width, window.bounds.size.height * 3);
    [window addSubview:list];
    // A sideways list between the slider and the player's, which the scrub must not take for it.
    UIScrollView *sideways = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 500, window.bounds.size.width, 60)];
    sideways.contentSize = CGSizeMake(window.bounds.size.width * 2, 60);
    [list addSubview:sideways];
    UISlider *slider = [[_TtCO17NowPlaying_ECMKit11ProgressBar6Slider alloc] initWithFrame:CGRectMake(24, 20, 300, 20)];
    [sideways addSubview:slider];
    UIPanGestureRecognizer *pan = list.panGestureRecognizer;
    UITouch *none = nil;

    [slider beginTrackingWithTouch:none withEvent:nil];
    check(@"scrub held while scrubbing", !pan.enabled && sideways.panGestureRecognizer.enabled,
          [NSString stringWithFormat:@"list pan %d, sideways pan %d", pan.enabled, sideways.panGestureRecognizer.enabled]);
    [slider endTrackingWithTouch:none withEvent:nil];
    check(@"scrub back at the end", pan.enabled, nil);
    [slider beginTrackingWithTouch:none withEvent:nil];
    [slider cancelTrackingWithEvent:nil];
    check(@"scrub back at a cancel", pan.enabled, nil);
    [slider beginTrackingWithTouch:none withEvent:nil];
    [slider removeFromSuperview];
    check(@"scrub back when the slider left the window", pan.enabled, nil);
    [sideways addSubview:slider];
    pan.enabled = NO;
    [slider beginTrackingWithTouch:none withEvent:nil];
    [slider endTrackingWithTouch:none withEvent:nil];
    check(@"scrub, a pan off already left off", !pan.enabled, nil);
    [list removeFromSuperview];
}

// How often the bar moves in 10 s of a song told 20 times a second.
static NSUInteger moves(UISlider *bar, float from) {
    NSUInteger count = 0;
    for (int i = 1; i <= 200; i++) {
        float before = bar.value;
        bar.value = from + i * 0.05f;
        if (bar.value != before) count++;
    }
    return count;
}

static void runStepChecks(UIWindow *window) {
    UISlider *bar = [[_TtCO17NowPlaying_ECMKit11ProgressBar6Slider alloc] initWithFrame:CGRectMake(24, 20, 300, 20)];
    [window addSubview:bar];
    [window layoutIfNeeded];
    CGFloat pixels = 300 * bar.traitCollection.displayScale;
    bar.maximumValue = 200;
    NSUInteger song = moves(bar, 0), expected = round(10 * pixels / 200);
    check(@"steps, a song moves the bar a pixel at a time", song > 0 && song <= expected + 1 && fabsf(bar.value - 10) <= 200 / pixels,
          [NSString stringWithFormat:@"%lu moves in 10 s, %lu pixels, at %.2f", (unsigned long)song, (unsigned long)expected, bar.value]);
    bar.value = 100;
    check(@"steps, a seek shows at once", bar.value == 100, nil);
    sg_tracking = YES;
    bar.value = 100.01f;
    sg_tracking = NO;
    check(@"steps, a finger moves it by less", bar.value == 100.01f, nil);
    bar.value = 0;
    check(@"steps, a new song starts at once", bar.value == 0, nil);
    bar.maximumValue = 4 * 3600;
    NSUInteger episode = moves(bar, 0);
    check(@"steps, a long episode's bar is never more than a second behind", episode >= 8 && episode <= 10 && bar.value >= 9,
          [NSString stringWithFormat:@"%lu moves in 10 s, at %.2f", (unsigned long)episode, bar.value]);
    [bar removeFromSuperview];
}

static void runTickChecks(UIWindow *window) {
    UISlider *bar = sg_linkBar = [[_TtCO17NowPlaying_ECMKit11ProgressBar6Slider alloc] initWithFrame:CGRectMake(24, 20, 300, 20)];
    [window addSubview:bar];
    [window layoutIfNeeded];
    sg_player = [HarnessPlayer new];
    sg_player.duration = bar.maximumValue = 200.4;
    sg_player.playerState = (SPTPlayerState *)[NSObject new];
    id target = [_TtC23NowPlaying_ElementsImplP33_DF1AB6997AA3B81D0CB076B1262C83C211WeakWrapper new];
    __block CADisplayLink *link = [CADisplayLink displayLinkWithTarget:target selector:@selector(displayLinkFired:)];
    void (^tick)(double) = ^(double position) {
        sg_player.position = position;
        [target displayLinkFired:link];
    };
    double pixel = 200.4 / (300 * bar.traitCollection.displayScale);
    BOOL times = YES, near = YES;
    for (int i = 0; i <= 200; i++) {
        double at = 30.02 + i * 0.05;
        tick(at);
        times &= sg_shownSecond == floor(at) && sg_shownLeft == floor(200.4 - at);
        near &= fabs(bar.value - at) < pixel + 0.001;
    }
    NSUInteger most = ceil(10 / pixel) + 22;
    check(@"ticks, both times are right at every tick", times, nil);
    check(@"ticks, the bar is never a pixel behind", near, nil);
    check(@"ticks, those that show nothing new are left out", sg_shown >= 20 && sg_shown <= most,
          [NSString stringWithFormat:@"%lu of 201 shown, at most %lu wanted", (unsigned long)sg_shown, (unsigned long)most]);
    BOOL (^shows)(double) = ^BOOL(double position) {
        NSUInteger before = sg_shown;
        tick(position);
        return sg_shown > before;
    };
    tick(50.5);
    check(@"ticks, the same place again is left out", !shows(50.5), nil);
    sg_player.playerState = (SPTPlayerState *)[NSObject new];
    check(@"ticks, a new state shows at once", shows(50.5) && !shows(50.5), nil);
    check(@"ticks, a seek shows at once", shows(120.5) && bar.value == 120.5f, nil);
    sg_tracking = YES;
    check(@"ticks, all of them under a finger", shows(120.5) && shows(120.5), nil);
    sg_tracking = NO;
    [bar removeFromSuperview];
    bar.frame = CGRectZero;
    BOOL same = shows(120.55), next = shows(121.01), after = shows(121.06);
    check(@"ticks, a bar with no window and no width gets each second", !same && next && !after && fabsf(bar.value - 121.01f) < 0.001f,
          [NSString stringWithFormat:@"shown %d %d %d, width %.0f, at %.2f", same, next, after, bar.bounds.size.width, bar.value]);
    sg_linkBar = nil;
    link = [CADisplayLink displayLinkWithTarget:target selector:@selector(displayLinkFired:)];
    check(@"ticks, a link that moves no bar gets each second", shows(120.5) && !shows(120.55) && shows(121.01), nil);
    sg_player = nil;
    check(@"ticks, all of them before the player has reported", shows(120.5) && shows(120.5), nil);
}

// CoverArtCellImpl > a plain view (the room) > the tilt view and the preview under it, the tilt view
// holding the cover pinned to its size, as Spotify's ElementView is.
static UIView *coverCell(UIWindow *window, Class cellClass, CGRect roomFrame, UIView **tiltOut, UIView **previewOut) {
    UIView *cell = [[cellClass alloc] initWithFrame:window.bounds];
    [window addSubview:cell];
    UIView *room = [[UIView alloc] initWithFrame:roomFrame];
    [cell addSubview:room];
    CGFloat side = roomFrame.size.width;
    CGFloat small = round(side * 0.8);
    UIView *tilt = [[_TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView alloc]
                    initWithFrame:CGRectMake(round((side - small) / 2), 0, small, small)];
    UIView *cover = [[UIView alloc] initWithFrame:tilt.bounds];
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [tilt addSubview:cover];
    [room addSubview:tilt];
    UIView *preview = [[_TtC22Lyrics_NPVContainerKit19LyricsContainerView alloc] initWithFrame:CGRectMake(0, small + 8, side, 64)];
    [room addSubview:preview];
    *tiltOut = tilt;
    *previewOut = preview;
    return cell;
}

static void runCoverChecks(UIWindow *window) {
    Class cellClass = _TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl.class;
    CGRect roomFrame = CGRectMake(24, 120, 354, 430);
    CGRect square = CGRectMake(0, round((430 - 354) / 2.0), 354, 354);
    UIView *tilt, *preview;

    hideLyricsPreview(NO);
    UIView *cell = coverCell(window, cellClass, roomFrame, &tilt, &preview);
    CGRect before = tilt.frame, previewBefore = preview.frame;
    [cell setNeedsLayout];
    [cell layoutIfNeeded];
    [tilt setNeedsLayout];
    [tilt layoutIfNeeded];
    check(@"cover, preview shown, untouched", CGRectEqualToRect(tilt.frame, before) && CGRectEqualToRect(preview.frame, previewBefore)
          && !preview.hidden, [NSString stringWithFormat:@"cover %@, preview %@", NSStringFromCGRect(tilt.frame), NSStringFromCGRect(preview.frame)]);
    [cell removeFromSuperview];

    hideLyricsPreview(YES);
    cell = coverCell(window, cellClass, roomFrame, &tilt, &preview);
    [cell setNeedsLayout];
    [cell layoutIfNeeded];
    check(@"cover, preview hidden takes no room", preview.hidden && CGSizeEqualToSize(preview.frame.size, CGSizeZero)
          && CGSizeEqualToSize(preview.intrinsicContentSize, CGSizeZero) && CGSizeEqualToSize([preview sizeThatFits:roomFrame.size], CGSizeZero),
          [NSString stringWithFormat:@"frame %@, intrinsic %@", NSStringFromCGRect(preview.frame), NSStringFromCGSize(preview.intrinsicContentSize)]);
    UIView *picture = tilt.subviews.firstObject;
    check(@"cover, preview hidden, fills its room", CGRectEqualToRect(tilt.frame, square) && CGSizeEqualToSize(picture.bounds.size, square.size),
          [NSString stringWithFormat:@"cover %@, picture %@", NSStringFromCGRect(tilt.frame), NSStringFromCGSize(picture.bounds.size)]);
    // Spotify sizing the tilt view again on a pass of its own, without the cell laying out.
    tilt.frame = CGRectMake(40, 0, 280, 280);
    [tilt setNeedsLayout];
    [tilt layoutIfNeeded];
    check(@"cover, a later pass of Spotify's", CGRectEqualToRect(tilt.frame, square), NSStringFromCGRect(tilt.frame));
    [cell removeFromSuperview];

    // The bar's 40pt cover, and a tilt view outside the player's cover cell (an album header), stay as they are.
    cell = coverCell(window, cellClass, CGRectMake(16, 16, 40, 52), &tilt, &preview);
    before = tilt.frame;
    [cell setNeedsLayout];
    [cell layoutIfNeeded];
    check(@"cover, a small one untouched", CGRectEqualToRect(tilt.frame, before), NSStringFromCGRect(tilt.frame));
    [cell removeFromSuperview];
    cell = coverCell(window, UIView.class, roomFrame, &tilt, &preview);
    before = tilt.frame;
    [tilt setNeedsLayout];
    [tilt layoutIfNeeded];
    check(@"cover, outside the cover cell untouched", CGRectEqualToRect(tilt.frame, before), NSStringFromCGRect(tilt.frame));
    [cell removeFromSuperview];
    hideLyricsPreview(NO);
}

// What the footer's row holds, named as PlayerDeclutter.x tells them apart.
@interface HarnessConnectButton : UIView @end
@implementation HarnessConnectButton @end
@interface HarnessEncoreButton : UIView @end
@implementation HarnessEncoreButton @end
@interface HarnessQueueButton : UIView @end
@implementation HarnessQueueButton @end

// One layout pass of a new footer with only `key` switched on: the opacity of Connect, Share and Queue.
static NSString *footerWith(UIWindow *window, NSString *key) {
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:key];
    UIViewController *unit = [_TtC20NowPlaying_ModesImpl18FooterElementsUnit new];
    unit.view.frame = CGRectMake(0, 600, 402, 44);
    UIStackView *row = [UIStackView new];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [unit.view addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:unit.view.leadingAnchor constant:10],
        [row.trailingAnchor constraintEqualToAnchor:unit.view.trailingAnchor constant:-10],
        [row.topAnchor constraintEqualToAnchor:unit.view.topAnchor], [row.heightAnchor constraintEqualToConstant:44]]];
    NSArray<UIView *> *items = @[[HarnessConnectButton new], [UIView new], [HarnessEncoreButton new], [HarnessQueueButton new]];
    NSArray<NSNumber *> *widths = @[@153, @0, @44, @47];
    for (NSUInteger i = 0; i < items.count; i++) {
        [row addArrangedSubview:items[i]];
        if (i != 1) [items[i].widthAnchor constraintEqualToConstant:widths[i].doubleValue].active = YES;
    }
    [window addSubview:unit.view];
    [unit.view layoutIfNeeded];
    NSString *(^alphas)(void) = ^{ return [NSString stringWithFormat:@"%.0f %.0f %.0f", items[0].alpha, items[2].alpha, items[3].alpha]; };
    NSString *seen = alphas();
    // Turned while Spotify runs: opening the player again lays nothing out.
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:key];
    [unit viewWillAppear:NO];
    NSString *back = alphas();
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:key];
    [unit viewWillAppear:NO];
    check([key stringByAppendingString:@" turned off and on, at the next opening"], [back isEqualToString:@"1 1 1"] && [alphas() isEqualToString:seen],
          [NSString stringWithFormat:@"%@, then %@", back, alphas()]);
    [unit.view removeFromSuperview];
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:key];
    return seen;
}

static void runFooterChecks(UIWindow *window) {
    NSString *seen = footerWith(window, SGHideConnect);
    check(@"footer, Connect hidden at the first layout", [seen isEqualToString:@"0 1 1"], seen);
    seen = footerWith(window, SGHideShare);
    check(@"footer, Share hidden at the first layout", [seen isEqualToString:@"1 0 1"], seen);
    seen = footerWith(window, SGHideQueue);
    check(@"footer, Queue hidden at the first layout", [seen isEqualToString:@"1 1 0"], seen);
}

#pragma mark - app

@interface Delegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation Delegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [UIViewController new];
    self.window.backgroundColor = UIColor.blackColor;
    [self.window makeKeyAndVisible];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        runScrubChecks(self.window);
        runStepChecks(self.window);
        runTickChecks(self.window);
        runCoverChecks(self.window);
        runFooterChecks(self.window);
        NSLog(@"[harness] native player checks: %lu of %lu right -- %@", (unsigned long)sg_right, (unsigned long)sg_checks,
              sg_right == sg_checks ? @"PASS" : @"FAIL");
    });
    return YES;
}
@end

// Before every %ctor, so the native look's gate reads on.
__attribute__((constructor(101))) static void sg_harnessDefaults(void) {
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"spotifyglass.redesign"];
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(Delegate.class));
    }
}
