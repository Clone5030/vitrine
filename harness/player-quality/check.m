// Checks the redesigned player's streaming quality chip and its menu without Spotify (PlayerQuality.x, PlayerQualityMenu.x): the
// names, which levels are offered, that a pick stores the one setting of the connection in use, when none are offered, and that
// a touch on the chip is its own and not the bar's, the next chorus's or the play button's. The settings, the connection and
// Data Saver are played by this file. Exits non-zero on the first wrong answer.
#import <objc/message.h>
#import <Network/Network.h>
#import "Redesigned/Player/PlayerQuality.h"
#import "Redesigned/Player/PlayerChip.h"
#import "Redesigned/Player/PlayerChorus.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/SpotifyPrefs/SpotifyPrefs.h"

#define CHECK(cond) do { if (!(cond)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)

@interface FakePreferences : NSObject
@property (nonatomic) NSInteger audioPlayBitrate, audioPlayBitrateNonMetered;
@end
@implementation FakePreferences
@synthesize audioPlayBitrate = _audioPlayBitrate, audioPlayBitrateNonMetered = _audioPlayBitrateNonMetered;
// Spotify's getters and setters wait for its core thread.
- (NSInteger)audioPlayBitrate { CHECK(!NSThread.isMainThread); return _audioPlayBitrate; }
- (NSInteger)audioPlayBitrateNonMetered { CHECK(!NSThread.isMainThread); return _audioPlayBitrateNonMetered; }
- (void)setAudioPlayBitrate:(NSInteger)level { CHECK(!NSThread.isMainThread); _audioPlayBitrate = level; }
- (void)setAudioPlayBitrateNonMetered:(NSInteger)level { CHECK(!NSThread.isMainThread); _audioPlayBitrateNonMetered = level; }
@end

@interface FakeQuality : NSObject
@property (nonatomic) NSUInteger bitrateLevel;
@end
@implementation FakeQuality
- (NSString *)bitrateLevelToString:(NSUInteger)level { return @[@"unknown_bitrate_level", @"low", @"normal", @"high", @"very_high"][level]; }
@end
@interface FakeState : NSObject
@property (nonatomic) FakeQuality *playbackQuality;
@end
@implementation FakeState
@end

// Spotify's, as the two files hook them.
@interface SPTDataSaverController : NSObject
@property (nonatomic) BOOL dataSaverIsActive;
@end
@implementation SPTDataSaverController
- (id)initWithPreferences:(id)a localSettings:(id)b automaticDataSaverController:(id)c localOverrideEnabled:(BOOL)d dynamicDataSaverStreamQualityEnabled:(BOOL)e { return [super init]; }
@end
@interface _TtC20NowPlaying_ModesImpl19DurationElementUnit : UIViewController
@end
@implementation _TtC20NowPlaying_ModesImpl19DurationElementUnit
@end
@interface _TtCO17NowPlaying_ECMKit11ProgressBar6Slider : UISlider
@end
@implementation _TtCO17NowPlaying_ECMKit11ProgressBar6Slider
- (void)didMoveToWindow {}
@end

static FakePreferences *sg_preferences;
static FakeState *sg_state;
static NSString *sg_account = @"0", *sg_opened;
static BOOL sg_cellular, sg_elsewhere, sg_ahead;

SPTPreferences *SGSpotifyPreferences(void) { return (id)sg_preferences; }
dispatch_queue_t SGSpotifyPreferencesQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("preferences", DISPATCH_QUEUE_SERIAL); });
    return queue;
}
bool nw_path_uses_interface_type(nw_path_t path, nw_interface_type_t type) { return type == nw_interface_type_cellular && sg_cellular; }
NSString *SGAccountAttribute(NSString *key) { return [key isEqualToString:@"audio-quality"] ? sg_account : nil; }
BOOL SGRPlayerPlaysElsewhere(void) { return sg_elsewhere; }
BOOL SGOpenSpotifyURI(NSURL *uri) { sg_opened = uri.absoluteString; return YES; }
SPTPlayerState *SGPlayerState(void) { return (SPTPlayerState *)sg_state; }
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {}
BOOL SGHidden(NSString *key) { return [key isEqualToString:SGRKeyPlayerQuality]; }
NSString *SGL(NSString *text) { return text; }
void SGLogRemember(NSString *line) {}
BOOL SGRedesignedUI(void) { return YES; }
Class SGRDJClass(NSString *name) { return Nil; }
void SGRequireClasses(NSArray<NSString *> *names) {}
const CGFloat SGRRadiusArtwork = 8;
UIFont *SGRMonospacedDigitsFont(UIFont *font) { return font; }
BOOL SGRedesignAvailable(void) { return YES; }

// The chorus's own state (PlayerChorus.m) is not wanted here, only a button beside the chip.
NSNotificationName const SGRChorusDidChangeNotification = @"chorus";
NSArray<NSValue *> *SGRChorusShares(void) { return nil; }
BOOL SGRChorusAhead(void) { return sg_ahead; }
void SGRChorusStart(void) {}
@implementation SGRChorusMarks
- (void)placeOn:(CGRect)bar {}
@end
@implementation SGRChorusButton
- (void)takeLook:(UILabel *)time {}
- (void)placeAt:(CGPoint)middle like:(UILabel *)time {}
- (CGSize)intrinsicContentSize { return CGSizeMake(66, 20); }
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(-_reach.top, -_reach.left, -_reach.bottom, -_reach.right)), point);
}
@end

static NSArray<UIMenu *> *offered(void) {
    __block NSArray *got;
    SGRQualityOffer(^(NSArray<UIMenuElement *> *sections) {
        CHECK(NSThread.isMainThread);
        CHECK(!got);
        got = sections;
    });
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!got && end.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    CHECK(got);
    return got;
}

static NSString *titles(UIMenu *menu) { return [[menu.children valueForKey:@"title"] componentsJoinedByString:@","]; }

static NSString *ticked(UIMenu *menu) {
    NSMutableArray *names = [NSMutableArray array];
    for (UIAction *row in menu.children) if (row.state == UIMenuElementStateOn) [names addObject:row.title];
    return [names componentsJoinedByString:@","];
}

static void pick(UIMenu *menu, NSUInteger row) {
    [(UIAction *)menu.children[row] performWithSender:nil target:nil];
    dispatch_sync(SGSpotifyPreferencesQueue(), ^{});
}

static void stored(NSInteger cellular, NSInteger wifi) {
    dispatch_sync(SGSpotifyPreferencesQueue(), ^{});
    __block NSInteger a, b;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(SGSpotifyPreferencesQueue(), ^{ a = sg_preferences.audioPlayBitrate; b = sg_preferences.audioPlayBitrateNonMetered; dispatch_semaphore_signal(done); });
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    CHECK(a == cellular && b == wifi);
}

static void set(NSInteger cellular) {
    dispatch_async(SGSpotifyPreferencesQueue(), ^{ sg_preferences.audioPlayBitrate = cellular; });
}

static void checkNames(void) {
    CHECK([SGRQualityName(@"low") isEqual:@"Low"]);
    CHECK([SGRQualityName(@"normal") isEqual:@"Normal"]);
    CHECK([SGRQualityName(@"high") isEqual:@"High"]);
    CHECK([SGRQualityName(@"very_high") isEqual:@"Very High"]);
    CHECK([SGRQualityName(@"hifi") isEqual:@"Lossless"]);
    CHECK([SGRQualityName(@"hifi_24") isEqual:@"Lossless"]);
    for (NSString *unproved in @[@"unknown_bitrate_level", @"petrel", @"", @"hifi_32"]) CHECK(!SGRQualityName(unproved));
    CHECK(!SGRQualityName(nil));
    CHECK(!SGRQualitySettingName(-1) && !SGRQualitySettingName(6));
}

static void checkMenu(void) {
    CHECK(offered().count == 1 && !offered()[0].title.length);   // Spotify has not read its settings yet
    sg_preferences = [FakePreferences new];
    NSArray<UIMenu *> *menu = offered();
    CHECK(menu.count == 2 && [menu[0].title hasPrefix:@"Streaming quality on Wi-Fi"]);
    CHECK([titles(menu[0]) isEqual:@"Automatic,Low,Normal,High"] && [ticked(menu[0]) isEqual:@"Automatic"]);
    pick(menu[0], 3);
    stored(0, 3);
    CHECK([ticked(offered()[0]) isEqual:@"High"]);
    sg_cellular = YES;
    menu = offered();
    CHECK([menu[0].title hasPrefix:@"Streaming quality on cellular"] && [ticked(menu[0]) isEqual:@"Automatic"]);
    pick(menu[0], 1);
    stored(1, 3);
    // Very High for the accounts Spotify's page has it open for, Lossless only where it is what is stored.
    sg_account = @"1";
    CHECK([titles(offered()[0]) isEqual:@"Automatic,Low,Normal,High,Very High"]);
    sg_account = @"0";
    set(5);
    CHECK([titles(offered()[0]) isEqual:@"Automatic,Low,Normal,High,Lossless"] && [ticked(offered()[0]) isEqual:@"Lossless"]);
    set(9);
    CHECK([titles(offered()[0]) isEqual:@"Automatic,Low,Normal,High"] && !ticked(offered()[0]).length);
    // Data Saver holds the cellular level, and only that.
    static SPTDataSaverController *saver;
    saver = [[SPTDataSaverController alloc] initWithPreferences:nil localSettings:nil automaticDataSaverController:nil localOverrideEnabled:NO dynamicDataSaverStreamQualityEnabled:NO];
    saver.dataSaverIsActive = YES;
    menu = offered();
    CHECK(menu.count == 1 && [menu[0].title isEqual:@"Data Saver is on"]);
    sg_cellular = NO;
    CHECK(offered().count == 2);
    sg_elsewhere = YES;
    menu = offered();
    CHECK(menu.count == 1 && [menu[0].title isEqual:@"Playing on another device"]);
    pick(menu[0], 0);
    CHECK([sg_opened isEqual:@"spotify:settings:quality"]);
}

// The player's rows as Spotify stacks them (9.2.10): the bar takes touches down to 27 in its unit, the times stand from 31 on,
// and the row of controls lies over the unit's end.
static void checkTouches(void) {
    sg_state = [FakeState new];
    sg_state.playbackQuality = [FakeQuality new];
    sg_state.playbackQuality.bitrateLevel = 3;
    UIView *stack = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 402, 272)];
    _TtC20NowPlaying_ModesImpl19DurationElementUnit *unit = [_TtC20NowPlaying_ModesImpl19DurationElementUnit new];
    unit.view = [[UIView alloc] initWithFrame:CGRectMake(8, 92, 386, 39)];
    UIView *times = unit.view, *controls = [[UIView alloc] initWithFrame:CGRectMake(8, 137, 386, 88)];
    UISlider *bar = [[UISlider alloc] initWithFrame:CGRectMake(22, 10, 342, 17)];
    UIView *row = [[UIView alloc] initWithFrame:CGRectMake(24, 26, 338, 13)];
    for (NSString *name in @[@"now-playing-time-take-label-internal", @"now-playing-time-remaning-label-internal"]) {
        UILabel *time = [[UILabel alloc] initWithFrame:CGRectMake(0, 5, 30, 13)];
        time.font = [UIFont systemFontOfSize:11];
        time.text = @"0:21";
        time.accessibilityIdentifier = name;
        [row addSubview:time];
    }
    [times addSubview:bar];
    row.userInteractionEnabled = NO;   // Spotify lets touches through it
    [times addSubview:row];
    UIButton *play = [[UIButton alloc] initWithFrame:CGRectMake(161, 16, 64, 64)];
    [controls addSubview:play];
    [stack addSubview:times];
    [stack addSubview:controls];
    [unit viewDidLayoutSubviews];
    [stack layoutIfNeeded];
    UIButton *chip = (UIButton *)times.subviews.lastObject;
    CHECK([NSStringFromClass(chip.class) isEqual:@"SGRQualityChip"]);
    CHECK(chip.showsMenuAsPrimaryAction && chip.menu.children.count == 1 && chip.accessibilityTraits & UIAccessibilityTraitButton);
    CHECK([chip.accessibilityValue isEqual:@"High"] && chip.accessibilityHint.length);
    CGRect place = [stack convertRect:chip.bounds fromView:chip];
    CHECK(place.size.height >= 43.5 && place.size.width >= 44);
    CGFloat middle = CGRectGetMidX(place), left = CGRectGetMinX(place) + 2;
    CHECK(fabs(middle - 201) < 1);
    CHECK([stack hitTest:CGPointMake(middle, 92 + 26) withEvent:nil] == bar);
    CHECK([stack hitTest:CGPointMake(middle, 92 + 29) withEvent:nil] == chip);
    CHECK([stack hitTest:CGPointMake(middle, 150) withEvent:nil] == chip);   // over the controls' empty top
    CHECK([stack hitTest:CGPointMake(middle, 156) withEvent:nil] == play);
    // The Duo's rows are closer: the play button's area begins on the chip.
    CGFloat face = CGRectGetMaxY(place) - SGRChipReach.bottom;
    controls.frame = CGRectOffset(controls.frame, 0, -16);
    CHECK([stack hitTest:CGPointMake(middle, face - 1) withEvent:nil] == chip);
    CHECK([stack hitTest:CGPointMake(middle, face + 9) withEvent:nil] == chip);
    CHECK([stack hitTest:CGPointMake(middle, face + 11) withEvent:nil] == play);
    // Nor does it matter how deep in the unit over it the empty view lies.
    UIView *deep = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 386, 16)];
    [controls addSubview:deep];
    CHECK([stack hitTest:CGPointMake(middle, 125) withEvent:nil] == chip);
    [deep removeFromSuperview];
    controls.frame = CGRectOffset(controls.frame, 0, 16);
    // Another unit in the stack for a while, with a chip of its own, and this one back.
    [times removeFromSuperview];
    _TtC20NowPlaying_ModesImpl19DurationElementUnit *other = [_TtC20NowPlaying_ModesImpl19DurationElementUnit new];
    @autoreleasepool {
        other.view = [[UIView alloc] initWithFrame:times.frame];
        [stack insertSubview:other.view atIndex:0];
        SGRChipTakesTouches(other.view, [UIButton new]);
        [other.view removeFromSuperview];
        other = nil;
    }
    [stack insertSubview:times atIndex:0];
    [unit viewDidLayoutSubviews];
    CHECK([stack hitTest:CGPointMake(middle, face - 1) withEvent:nil] == chip);
    CHECK([stack hitTest:CGPointMake(left - 20, 145) withEvent:nil] == controls);
    CHECK(SGRChipAt(times, [times convertPoint:CGPointMake(middle, 125) fromView:stack]) == chip);
    // With the button to the next chorus beside it, each up to the middle between them.
    sg_ahead = YES;
    [unit viewDidLayoutSubviews];
    [stack setNeedsLayout];
    [times setNeedsUpdateConstraints];
    [stack updateConstraintsIfNeeded];
    [stack layoutIfNeeded];
    [times setNeedsLayout];
    [times layoutIfNeeded];
    UIControl *chorus = (UIControl *)times.subviews.lastObject;
    CHECK([chorus isKindOfClass:SGRChorusButton.class]);
    CGFloat edge = CGRectGetMinX([stack convertRect:chorus.bounds fromView:chorus]) - SGRChipApart / 2;
    CHECK([stack hitTest:CGPointMake(edge - 1, 128) withEvent:nil] == chip);
    CHECK([stack hitTest:CGPointMake(edge + 1, 128) withEvent:nil] == chorus);
    // Gone with the quality.
    sg_state.playbackQuality.bitrateLevel = 0;
    [unit viewDidLayoutSubviews];
    CHECK(chip.hidden && SGRChipAt(times, [times convertPoint:CGPointMake(left, 125) fromView:stack]) != chip);
}

int main(void) {
    @autoreleasepool {
        checkNames();
        checkMenu();
        checkTouches();
    }
    printf("player quality: ok\n");
    return 0;
}
