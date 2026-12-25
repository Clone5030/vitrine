// Checks the choruses of the redesigned player without Spotify (PlayerChorus.m): where they lie on the bar, when the
// button to the next one is there, where it goes and that a touch on it is its own (PlayerChorusBar.x), with the song,
// the lyrics and the seek played by this file.
// Exits non-zero on the first wrong answer.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Player/PlayerChorus.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

@interface FakeState : NSObject
@property (nonatomic) double duration, playbackSpeed;
@property (nonatomic, readonly) double position, positionAsOfTimestamp;
@property (nonatomic, readonly) NSString *track;
@property (nonatomic) BOOL isPaused;
@end

@interface FakeApplication : NSObject
@property (nonatomic) UIApplicationState applicationState;
@end
@implementation FakeApplication
@end

static FakeState *sg_state;
static NSString *sg_track;
static NSArray<SGKaraokeLine *> *sg_lines;
static NSInteger sg_position, sg_delay, sg_sought = -1, sg_seeks, sg_forgotten;
static id<SGPlayerStateObserver> sg_observer;
static BOOL sg_on = YES;

@implementation FakeState
- (double)position { return sg_position / 1000.0; }
- (double)positionAsOfTimestamp { return sg_position / 1000.0; }
- (NSString *)track { return sg_track; }
@end

NSNotificationName const SGKaraokeLinesKeptNotification = @"kept";
SPTPlayerState *SGPlayerState(void) { return (SPTPlayerState *)sg_state; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) { sg_observer = observer; }
NSString *SGKaraokeTrackIn(SPTPlayerState *state) { return ((FakeState *)state).track; }
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *track) { return [track isEqualToString:sg_track] ? sg_lines : nil; }
NSInteger SGLyricsDelayMs(void) { return sg_delay; }
NSInteger SGLyricsTrackOffsetMs(NSString *track) { return [track isEqualToString:@"c"] ? 4000 : 0; }
void SGRSeekTapForget(void) { sg_forgotten++; }
void SGKaraokeSeek(NSInteger ms) {
    // A tap on the bar a moment before would take the song back to its place.
    CHECK(sg_forgotten == ++sg_seeks);
    sg_sought = ms;
}
void SGPlayFeedback(SGFeedback feedback) {}
void SGScrubSetMarks(NSArray<NSNumber *> *marks) {}
BOOL SGEnabled(NSString *key) { return sg_on; }
BOOL SGHidden(NSString *key) { return NO; }
NSString *SGL(NSString *text) { return text; }
void SGLogRemember(NSString *line) {}
const CGFloat SGRRadiusArtwork = 8;
UIFont *SGRMonospacedDigitsFont(UIFont *font) { return font; }
BOOL SGRedesignAvailable(void) { return YES; }
static BOOL sg_redesign = YES;   // on while the constructors run, for the hooks on the two classes below
BOOL SGRedesignedUI(void) { return sg_redesign; }
Class SGRDJClass(NSString *name) { return Nil; }
void SGRequireClasses(NSArray<NSString *> *names) {}

// Spotify's, as PlayerChorusBar.x hooks them.
@interface _TtC20NowPlaying_ModesImpl19DurationElementUnit : UIViewController
@end
@implementation _TtC20NowPlaying_ModesImpl19DurationElementUnit
@end
@interface _TtCO17NowPlaying_ECMKit11ProgressBar6Slider : UISlider
@end
@implementation _TtCO17NowPlaying_ECMKit11ProgressBar6Slider
// On screen for the hook that follows, with no app here to have a window.
static BOOL sg_shown;
- (void)didMoveToWindow { sg_shown = YES; }
- (UIWindow *)window {
    BOOL shown = sg_shown;
    sg_shown = NO;
    return shown ? (UIWindow *)NSNull.null : nil;
}
@end

static SGKaraokeLine *line(NSInteger start, NSInteger end, NSInteger chorus) {
    SGKaraokeLine *line = SGKaraokeStaticLines(@[@"la"]).firstObject;
    line.start = start;
    line.end = end;
    line.timing = SGKaraokeTimingLine;
    line.chorus = chorus;
    return line;
}

static void run(NSTimeInterval seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static void report(NSInteger position) {
    sg_position = position;
    [sg_observer playerStateDidReport:SGPlayerState()];
}

// The player's rows as Spotify stacks them (9.2.10): the controls start 10 points before the row of the times ends, and
// lie over it. The button keeps its touches there, and the controls theirs.
static void checkTouches(void) {
    UIView *stack = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 402, 272)];
    UIView *times = [[UIView alloc] initWithFrame:CGRectMake(0, 99, 402, 41)], *controls = [[UIView alloc] initWithFrame:CGRectMake(0, 130, 402, 88)];
    UIView *row = [[UIView alloc] initWithFrame:CGRectMake(24, 26, 354, 15)];
    UILabel *taken = [UILabel new], *remaining = [UILabel new];
    taken.font = remaining.font = [UIFont systemFontOfSize:11];
    taken.text = remaining.text = @"0:21";
    [row addSubview:taken];
    [times addSubview:row];
    UIButton *play = [[UIButton alloc] initWithFrame:CGRectMake(169, 16, 64, 64)];
    [controls addSubview:play];
    [stack addSubview:times];
    [stack addSubview:controls];
    CHECK(SGRChorusAhead());
    SGRChorusPlaceBetween(times, taken, remaining, 0);
    [stack layoutIfNeeded];
    UIView *button = times.subviews.lastObject;
    CHECK([button isKindOfClass:SGRChorusButton.class]);
    CGPoint middle = [stack convertPoint:CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds)) fromView:button];
    CHECK(CGRectContainsPoint(controls.frame, middle));   // the button lies under the controls
    CHECK([stack hitTest:middle withEvent:nil] == button);
    CHECK([stack hitTest:CGPointMake(middle.x, middle.y - 6) withEvent:nil] == button);
    CHECK([stack hitTest:CGPointMake(middle.x, 148) withEvent:nil] == play);   // within the button's reach, and the control's own
    CHECK([stack hitTest:CGPointMake(60, middle.y) withEvent:nil] == controls);
}

static SGRChorusMarks *marksIn(UIView *bar) {
    for (UIView *view in bar.subviews) if ([view isKindOfClass:SGRChorusMarks.class]) return (SGRChorusMarks *)view;
    return nil;
}

static UISlider *newBar(void) {
    UISlider *bar = [[_TtCO17NowPlaying_ECMKit11ProgressBar6Slider alloc] initWithFrame:CGRectMake(0, 0, 354, 20)];
    // The iPhone's drawing of a slider, which the Mac's is not: the track in a clipped half.
    Class drawing = NSClassFromString(@"_UISlideriOSVisualElement");
    if (!drawing) objc_registerClassPair(drawing = objc_allocateClassPair(UIView.class, "_UISlideriOSVisualElement", 0));
    UIView *drawn = [[drawing alloc] initWithFrame:bar.bounds], *half = [[UIView alloc] initWithFrame:CGRectMake(0, 6, 177, 7)];
    half.clipsToBounds = YES;
    [drawn addSubview:half];
    [bar addSubview:drawn];
    return bar;
}

int main(void) {
    @autoreleasepool {
        sg_redesign = NO;
        // A bar on screen before the lyrics come, of a paused song: nothing but the notification lays its marks out.
        // The other has laid out too but is not on screen until after them.
        UISlider *bar = newBar(), *late = newBar();
        [bar didMoveToWindow];
        [bar layoutIfNeeded];
        [late layoutIfNeeded];
        CHECK(!marksIn(bar) && !marksIn(late));
        sg_state = [FakeState new];
        sg_state.duration = 200;
        sg_state.playbackSpeed = 1;
        sg_track = @"a";
        // Turned on in the settings before the restart that brings the redesign: no marks for the native look.
        sg_lines = @[line(50000, 70000, 1)];
        SGRChorusRead();
        CHECK(!SGRChorusShares());
        sg_lines = nil;
        sg_redesign = YES;
        [sg_observer playerStateDidChange:SGPlayerState()];
        CHECK(!SGRChorusShares() && !SGRChorusAhead());
        SGRChorusJump();
        CHECK(sg_seeks == 0);

        // The lyrics come after the song began. 50 to 70 s, and 150 to 160 s.
        sg_lines = @[line(10000, 14000, 0), line(50000, 70000, 1), line(80000, 90000, 0), line(150000, 160000, 2), line(170000, 171000, 0)];
        [NSNotificationCenter.defaultCenter postNotificationName:SGKaraokeLinesKeptNotification object:@"b"];
        CHECK(!SGRChorusShares());
        [NSNotificationCenter.defaultCenter postNotificationName:SGKaraokeLinesKeptNotification object:@"a"];
        CHECK(SGRChorusShares().count == 2 && SGRChorusAhead());
        CHECK(marksIn(bar) && !marksIn(bar).hidden && marksIn(bar).subviews.count == 2);
        CHECK(!marksIn(late));
        [late didMoveToWindow];
        CHECK(marksIn(late) && marksIn(late).subviews.count == 2);
        CHECK(fabs(SGRChorusShares()[0].CGPointValue.x - 0.25) < 1e-6 && fabs(SGRChorusShares()[0].CGPointValue.y - 0.35) < 1e-6);

        // On a bar: in its places, never too short to see, one where two nearly touch, inside the bar at its end.
        CHECK(SGRChorusStretches(400).count == 2 && SGRChorusStretches(400)[0].CGPointValue.x == 100 && SGRChorusStretches(400)[0].CGPointValue.y == 140);
        CHECK(SGRChorusStretches(100)[1].CGPointValue.y - SGRChorusStretches(100)[1].CGPointValue.x == 10);
        CHECK(SGRChorusStretches(20).count == 1 && SGRChorusStretches(20)[0].CGPointValue.y <= 20 && SGRChorusStretches(0).count == 0);

        checkTouches();

        // Two quick taps before the player has said a word go one chorus each; a third goes nowhere and leaves the button.
        SGRChorusButton *button = [SGRChorusButton new];
        SGRChorusJump();
        CHECK(sg_sought == 50000);
        SGRChorusJump();
        CHECK(sg_sought == 150000 && sg_seeks == 2);
        SGRChorusJump();
        CHECK(sg_seeks == 2 && SGRChorusAhead() && !button.hidden);
        report(150200);
        CHECK(SGRChorusAhead());
        run(2);
        CHECK(!SGRChorusAhead() && button.accessibilityElementsHidden == NO && !button.isAccessibilityElement);
        run(0.7);
        CHECK(button.hidden);

        // Sought back, it is there again; also when that was within the moment after a jump.
        report(1000);
        CHECK(SGRChorusAhead() && !button.hidden && button.isAccessibilityElement);
        report(100000);
        SGRChorusJump();
        CHECK(sg_sought == 150000);
        report(2000);
        run(2);
        CHECK(SGRChorusAhead());
        SGRChorusJump();
        CHECK(sg_sought == 50000);
        run(2);

        // The last chorus coming by itself takes the button away, sooner at twice the speed, and not while paused.
        sg_state.playbackSpeed = 2;
        report(147000);   // a second of listening before the last second
        CHECK(SGRChorusAhead());
        sg_position = 149100;
        run(1.5);
        CHECK(!SGRChorusAhead());
        sg_state.playbackSpeed = 1;
        sg_state.isPaused = YES;
        report(148900);
        CHECK(SGRChorusAhead());
        sg_position = 149100;
        run(0.6);
        CHECK(SGRChorusAhead());
        sg_state.isPaused = NO;

        // In the background no timer waits for the last chorus; coming to the front looks again.
        FakeApplication *application = [FakeApplication new];
        application.applicationState = UIApplicationStateBackground;
        Method shared = class_getClassMethod(UIApplication.class, @selector(sharedApplication));
        IMP own = method_setImplementation(shared, imp_implementationWithBlock(^id(id class) { return application; }));
        report(148500);
        sg_position = 149100;
        run(1.5);
        CHECK(SGRChorusAhead());
        application.applicationState = UIApplicationStateActive;
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
        CHECK(!SGRChorusAhead());
        method_setImplementation(shared, own);

        // The lyrics' delay moves the marks and the seek alike.
        sg_delay = 2000;
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsDelayDidChangeNotification object:nil];
        CHECK(fabs(SGRChorusShares()[0].CGPointValue.x - 0.26) < 1e-6);
        report(0);
        SGRChorusJump();
        CHECK(sg_sought == 52000);
        sg_delay = 0;

        // Another song: nothing of the last one's, not even its jump.
        sg_track = @"b";
        sg_position = 0;
        [sg_observer playerStateDidChange:SGPlayerState()];
        CHECK(SGRChorusAhead());
        SGRChorusJump();
        CHECK(sg_sought == 50000);
        // A song with an offset of its own has it from its first report.
        sg_track = @"c";
        [sg_observer playerStateDidChange:SGPlayerState()];
        CHECK(fabs(SGRChorusShares()[0].CGPointValue.x - 0.27) < 1e-6);
        sg_track = @"b";
        [sg_observer playerStateDidChange:SGPlayerState()];
        // Lines of a longer recording: what starts past this one's end is left out.
        sg_state.duration = 100;
        report(0);
        CHECK(SGRChorusShares().count == 1);
        sg_on = NO;
        SGRChorusRead();
        CHECK(!SGRChorusShares() && !SGRChorusAhead());
        CHECK(marksIn(bar).hidden);
        sg_on = YES;
        sg_track = nil;   // an ad, an episode
        SGRChorusRead();
        CHECK(!SGRChorusShares());
        printf("chorus: all checks passed\n");
    }
    return 0;
}
