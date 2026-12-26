// Mod Settings' main page as App/ModSettings.x builds it, opened the way holding Home opens it
// (SGOpenModSettings), with the real App/Pages.m behind its Redesigned UI switch and the real Settings/
// framework; stubs.m stands in for every page a row opens. The launch line sets the look up and then plays
// actions, one every 0.9 s from 1 s in; screenshot after.
//
//     THEOS=$HOME/theos ./build.sh && xcrun simctl install <udid> build/ModSettingsHarness.app
//     xcrun simctl launch <udid> com.vitrine.modsettingsharness [setup...] [action...]
//
// Setup: redesign (Redesigned UI stored on), bars (stand-ins for the tab bar and the now playing bar), rtl (right to
// left), legacy (Legacy Liquid Glass on), warning (a red environment row at the top), keep (the stored
// look stays; otherwise it is cleared first), pixie and clover (that extra is in the build; the order is the one they load in).
// Actions: sampler (a page with one of every kind of row under a pinned preview), scroll=<points from the top>, search
// (the settings search opened as VoiceOver's action does), type=<text> (into its field), close (its close
// button), back (the page popped), toggle=<section>.<row> (that row's switch flipped the way a tap does), cancel (the alert that
// switch brings up closed with Later), bottom (scrolled to the end), dump (the rows of each section and
// what each reads beside its chevron, to the log), gated (a page of a switch, ten rows, a headed and noted
// section of twelve rows shown only while the switch is on, and a row that comes by itself), later (that row
// let come; the page's ticker brings it), top (scrolled to the start), layout (the scroll offset, and each
// section's rows and heading and note heights, to the log), needs (the Lock screen artwork section below iOS
// 26), styles (the same section from iOS 26, with Lyrics chosen), tap=<section>.<row> (that row selected, and the alert it brings up logged), rows (the row the mod adds to
// Spotify's settings list and drawer, after each list is emptied of its subviews, counted to the log), ticks (how often
// the values on screen are read in the next 2.5 s: 0 on a page whose values stand still), minimize and expand (with
// bars: the player into the minimized tab bar's row and back, where the search field is on the way logged), field (where it is now),
// more=<title>,<title>... (whether the last section is More with exactly these rows, to the log).
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGModPage.h"
#import "Settings/SGMotion.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"

// Spotify's page protocol, so SGRegisterPages finds one and the page is pushed as on the phone.
@protocol SPTPageController <NSObject>
@end

BOOL SGHarnessWarning;
extern NSUInteger SGHarnessReads;

static void findViews(UIView *root, Class kind, NSMutableArray *found) {
    if ([root isKindOfClass:kind]) [found addObject:root];
    for (UIView *sub in root.subviews) findViews(sub, kind, found);
}

// With `rows` on the launch line, Spotify's settings list controller and the side drawer's list by their own
// names, made before ModSettings.x's %ctor hooks them (constructor priorities hold within this binary).
static const char *const kDrawerClass = "_TtC23SideDrawer_ListPageImplP33_1D8CA7A9CC41E8D184AF8B9AAE4E684E28SideDrawerListCollectionView";
static const char *const kSettingsClass = "_TtC21Settings_PlatformImpl26SettingsListViewController";

__attribute__((constructor(101))) static void harnessClasses(void) {
    if (![NSProcessInfo.processInfo.arguments containsObject:@"rows"]) return;
    objc_registerClassPair(objc_allocateClassPair(UICollectionView.class, kDrawerClass, 0));
    objc_registerClassPair(objc_allocateClassPair(UIViewController.class, kSettingsClass, 0));
}

// Each hooks the page on the main queue, as Clover does in the app: the one named first is first.
static void loadExtra(NSString *name) {
    void *image = dlopen([NSBundle.mainBundle.bundlePath stringByAppendingFormat:@"/%@.dylib", name].fileSystemRepresentation, RTLD_NOW);
    if (!image) NSLog(@"[harness] %@ did not load: %s", name, dlerror());
    void (*install)(void) = image ? dlsym(image, "SAPInstallDownloadSettings") : NULL;
    if (install) dispatch_async(dispatch_get_main_queue(), ^{ install(); });
}

static BOOL sg_later;
static NSString *const kGate = @"spotifyglass.harness.gate";

static UIViewController *gatedPage(void) {
    SGSetEnabled(kGate, NO);
    NSMutableArray<SGModRow *> *filler = [NSMutableArray array], *gated = [NSMutableArray array];
    for (int i = 0; i < 10; i++) [filler addObject:SGStatRow([NSString stringWithFormat:@"Filler %d", i + 1], ^NSString *{ return @"-"; })];
    for (int i = 0; i < 12; i++) {
        SGModRow *row = SGStatRow([NSString stringWithFormat:@"Gated %d", i + 1], ^NSString *{ return @"on"; });
        row.visible = ^BOOL { return SGFlag(kGate, NO); };
        [gated addObject:row];
    }
    SGModRow *later = SGStatRow(@"Came by itself", ^NSString *{ return @"later"; });
    later.visible = ^BOOL { return sg_later; };
    return [[SGModPage alloc] initWithTitle:@"Gated" intro:nil sections:@[
        SGSection(@"Gate", [@[SGOptionRow(@"Show the gated rows", nil, kGate)] arrayByAddingObjectsFromArray:filler]),
        SGNotedSection(@"Gated", gated, @"A note under the gated rows, which goes with them."),
        SGSection(@"Later", @[later]),
    ] footer:nil];
}

static UIView *numberCard(void) {
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 350, 150)];
    card.backgroundColor = SGCardBackground();
    card.layer.cornerRadius = 26;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    for (int i = 0; i < 2; i++) {
        UILabel *part = [[UILabel alloc] initWithFrame:CGRectMake(24, 28 + 52 * i, 200, 36)];
        part.text = i ? @"Second part" : @"First part";
        part.textColor = UIColor.whiteColor;
        part.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
        [part sizeToFit];
        [card addSubview:part];
    }
    return card;
}

// One of every kind of row under a pinned preview, on keys of the harness's own.
@interface SamplerPage : SGModPage
@property (nonatomic, strong) UIView *card;
@end

@implementation SamplerPage
- (void)viewDidLoad {
    [super viewDidLoad];
    self.card = numberCard();
    [self leadWithPreview:self.card below:nil];
}
- (CGFloat)layOutHeaderForWidth:(CGFloat)width {
    CGFloat side = self.tableView.layoutMargins.left, inner = width - side - self.tableView.layoutMargins.right;
    self.card.frame = CGRectMake(side, 8, inner, 150);
    return CGRectGetMaxY(self.card.frame);
}
@end

static NSString *const kSample = @"spotifyglass.harness.sample.";
static NSString *sample(NSString *name) { return [kSample stringByAppendingString:name]; }

static UIImage *sampleDrawing(NSInteger index, CGSize size) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [@[UIColor.systemIndigoColor, UIColor.systemTealColor, UIColor.systemOrangeColor][(NSUInteger)index % 3] setFill];
        [context fillRect:(CGRect){CGPointZero, size}];
        [[UIColor colorWithWhite:1 alpha:0.8] setFill];
        for (int i = 0; i < 4; i++) UIRectFill(CGRectMake(10, 14 + 18 * i, size.width - 20 - 12 * ((i + index) % 3), 7));
    }];
}

static UIViewController *samplerPage(void) {
    __block double percent = 120, level = 0;
    __block NSInteger look = 0, side = 1;
    SGModRow *size = SGSliderRow(@"Size", nil, 50, 200, 5, ^double { return percent; }, ^(double v) { percent = v; },
                                 ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f%%", v]; });
    SGModRow *bass = SGSliderRow(@"Bass", @"Raises or lowers the low end", -12, 12, 0.5, ^double { return level; }, ^(double v) { level = v; },
                                 ^NSString *(double v) { return [NSString stringWithFormat:@"%+.1f dB", v]; });
    size.neutral = @100;
    bass.neutral = @0;
    __block __weak SamplerPage *made;
    SGModRow *gate = SGOptionRow(@"Second part", @"What the rows under it need", sample(@"gate"));
    SGModRow *waiting = SGOptionRow(@"Follow the cover", nil, sample(@"follow"));
    waiting.waitsOn = gate.key;
    gate.changed = ^(BOOL on) { [made ringInPreview:^UIView *{ return made.card.subviews.lastObject; }]; };
    SGModRow *waitingSlider = SGSliderRow(@"Strength", nil, 0, 100, 5, ^double { return 40; }, ^(double v) {},
                                          ^NSString *(double v) { return [NSString stringWithFormat:@"%.0f%%", v]; });
    waitingSlider.waitsOn = gate.key;
    SGModRow *pictures = SGPictureRow(@"Look", @[@"Quiet", @"Even", @"Loud"], ^NSInteger { return look; }, ^(NSInteger i) { look = i; },
                                      ^UIImage *(NSInteger i, CGSize box) { return sampleDrawing(i, box); });
    SGModRow *segments = SGSegmentRow(@"Alignment", nil, @[@"Left", @"Center", @"Right"], ^NSInteger { return side; }, ^(NSInteger i) { side = i; });
    segments.swatch = ^UIColor *{ return UIColor.systemPinkColor; };
    segments.colorAction = ^{ NSLog(@"[harness] color tapped"); };
    SGModRow *info = SGOptionRow(@"With pictures", @"Its button shows both looks", sample(@"info"));
    info.looks = ^UIImage *(BOOL on, CGSize box) { return sampleDrawing(on, box); };
    SGModRow *restart = SGNeedsRestart(SGOptionRow(@"Needs a restart", nil, sample(@"restart")));
    SGModRow *page = SGPageRow(@"A new page", ^UIViewController *{ return gatedPage(); });
    page.isNew = ^BOOL { return YES; };
    page.value = ^NSString *{ return @"Off"; };
    SamplerPage *sampler = [[SamplerPage alloc] initWithTitle:@"Sampler" intro:nil sections:@[
        SGSection(@"Sliders", @[size, bass]),
        SGNotedSection(@"Waiting", @[gate, waiting, waitingSlider], @"The rows under the switch wait for it."),
        SGSection(@"Choices", @[pictures, segments, info,
            SGMenuRow(@"Menu", @[@"Spotify", @"Artwork"], ^NSString *{ return @"Spotify"; }, ^(NSInteger i) {}),
            SGPickRow(@"List", nil, sample(@"list"), @[@"Small", @"Medium", @"Large"], 1), page]),
        SGSection(@"Restart", @[restart, SGActionRow(@"Reset", nil, ^{})]),
    ] footer:nil];
    made = sampler;
    return sampler;
}

// Stand-ins for Spotify's tab bar and now playing bar, under the names the pages look for.
static UIView *sg_card;

// The player into the minimized tab bar's row or back, as the redesign's Apple Music style takes it.
static void movePlayer(BOOL minimized) {
    [UIView animateWithDuration:0.4 animations:^{
        sg_card.transform = minimized ? CGAffineTransformMakeTranslation(0, 67) : CGAffineTransformIdentity;
        SGPlayerBarMoved();
    }];
}

static void addBars(UIWindow *window) {
    CGFloat width = window.bounds.size.width, height = window.bounds.size.height;
    CGRect frames[] = {CGRectMake(0, height - 83, width, 83), CGRectMake(0, height - 83 - 64, width, 64)};
    const char *names[] = {"_TtC23NavigationUI_TabBarImpl10TabBarView", "NowPlaying_BarPageImpl"};
    for (int i = 0; i < 2; i++) {
        Class class = objc_allocateClassPair(UIView.class, names[i], 0);
        objc_registerClassPair(class);
        UIView *bar = [[class alloc] initWithFrame:frames[i]];
        // The player is a card inside a view that stays in place while the card moves, as Spotify's is.
        UIView *shown = i ? [[UIView alloc] initWithFrame:CGRectMake(21, 0, width - 42, 56)] : bar;
        shown.backgroundColor = [UIColor colorWithWhite:0.16 alpha:0.96];
        shown.layer.cornerRadius = i ? 24 : 0;
        if (i) [bar addSubview:sg_card = shown];
        [window addSubview:bar];
    }
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UINavigationController *nav;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSLog(@"[harness] page protocol %@", NSStringFromProtocol(@protocol(SPTPageController)));
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    if (![args containsObject:@"keep"]) {
        SGSetEnabled(SGKeyRedesign, NO);
        SGSetEnabled(SGKeyRedesignUntested, NO);
    }
    for (NSString *key in NSUserDefaults.standardUserDefaults.dictionaryRepresentation) {
        if ([key hasPrefix:kSample]) [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
    }
    NSMutableArray<NSString *> *actions = [NSMutableArray array];
    BOOL bars = NO, rtl = NO;
    for (NSString *arg in [args subarrayWithRange:NSMakeRange(1, args.count - 1)]) {
        if ([arg isEqualToString:@"redesign"]) SGSetEnabled(SGKeyRedesign, YES);
        else if ([arg isEqualToString:@"warning"]) SGHarnessWarning = YES;
        else if ([arg isEqualToString:@"bars"]) bars = YES;
        else if ([arg isEqualToString:@"pixie"] || [arg isEqualToString:@"clover"]) loadExtra(arg);
        else if ([arg isEqualToString:@"rtl"]) rtl = YES;
        else if ([arg isEqualToString:@"legacy"]) SGSetEnabled(SGKeyLegacyGlass, YES);
        else if (![arg isEqualToString:@"keep"]) [actions addObject:arg];
    }

    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIViewController *home = [UIViewController new];
    home.view.backgroundColor = UIColor.blackColor;
    self.nav = [[UINavigationController alloc] initWithRootViewController:home];
    self.window.rootViewController = self.nav;
    [self.window makeKeyAndVisible];
    if (bars) addBars(self.window);
    if (SGRedesignedUI()) SGPlayerBarDrop = ^CGFloat { return sg_card.transform.ty; };
    if (rtl) self.window.traitOverrides.layoutDirection = UITraitEnvironmentLayoutDirectionRightToLeft;
    dispatch_async(dispatch_get_main_queue(), ^{ SGOpenModSettings(home.view); });

    [actions enumerateObjectsUsingBlock:^(NSString *action, NSUInteger i, BOOL *stop) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((1 + 0.9 * i) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSLog(@"[harness] %@", action);
            [self run:action];
        });
    }];
    return YES;
}

- (UITableView *)table {
    return ((UITableViewController *)self.nav.topViewController).tableView;
}

- (NSIndexPath *)pathFrom:(NSString *)text {
    NSArray<NSString *> *at = [text componentsSeparatedByString:@"."];
    return [NSIndexPath indexPathForRow:at[1].integerValue inSection:at[0].integerValue];
}

- (void)logField:(NSString *)when {
    NSMutableArray<UITextField *> *fields = [NSMutableArray array];
    findViews(self.window, UITextField.class, fields);
    UIView *field = fields.firstObject;
    while (field && ![NSStringFromClass(field.class) isEqualToString:@"SGModSearchBar"]) field = field.superview;
    CALayer *card = sg_card.layer.presentationLayer;
    NSLog(@"[harness] field at %@: %@ (going to %@), card drop %.1f, list inset %.0f", when, NSStringFromCGRect([field.layer.presentationLayer frame]),
          NSStringFromCGRect(field.frame), card.affineTransform.ty, self.table.contentInset.bottom);
}

// The rainbow of Redesigned UI's switch goes round once as the page opens and once as it is switched on.
- (void)runRainbow {
    UIControl *(^glow)(void) = ^UIControl *{
        NSMutableArray *found = [NSMutableArray array];
        findViews(self.table, NSClassFromString(@"SGGlowSwitch"), found);
        return found.firstObject;
    };
    CALayer *(^colors)(void) = ^CALayer *{ return [[glow() valueForKey:@"_ring"] valueForKey:@"_rimColors"]; };
    // The angle the colors are drawn at, and the turn they have.
    void (^check)(NSString *, BOOL) = ^(NSString *moment, BOOL turns) {
        CABasicAnimation *turn = (CABasicAnimation *)[colors() animationForKey:@"turn"];
        CGFloat angle = [[(colors().presentationLayer ?: colors()) valueForKeyPath:@"transform.rotation.z"] doubleValue];
        // Core Animation may take an ended turn away late.
        if (turn && CACurrentMediaTime() > [colors() convertTime:turn.beginTime + turn.duration toLayer:nil]) turn = nil;
        BOOL right = colors() && (turns ? turn && turn.repeatCount <= 1 && fabs([turn.toValue doubleValue] - 2 * M_PI) < 1e-6 : !turn && fabs(angle) < 1e-3);
        NSLog(@"[harness] rainbow %@: %@, at %.3f -- %@", moment, turn ? @"turns once" : @"rests", angle, right ? @"ok" : @"WRONG");
    };
    void (^at)(NSTimeInterval, dispatch_block_t) = ^(NSTimeInterval seconds, dispatch_block_t block) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
    };
    check(@"as the page opens", YES);
    at(5, ^{
        check(@"after its turn, where it began", NO);
        [self.table reloadData];
    });
    at(6, ^{
        check(@"after a reload", NO);
        [glow() accessibilityActivate];
    });
    at(6.3, ^{ check(@"switched on", YES); });
    at(7.5, ^{ check(@"switched on, in the page's new switch", YES); });
    at(11, ^{
        check(@"after that turn, where it began", NO);
        [glow() accessibilityActivate];
    });
    at(12.5, ^{ check(@"switched off", NO); });
}

// With Keep the rainbow turning on it never ends, until the switch is off. Low Power Mode stops it unless its own switch is on.
- (void)runEndlessRainbow {
    static BOOL low;
    method_setImplementation(class_getInstanceMethod(NSProcessInfo.class, @selector(isLowPowerModeEnabled)), imp_implementationWithBlock(^BOOL(id info) { return low; }));
    void (^flip)(NSString *, BOOL) = ^(NSString *key, BOOL on) {
        SGSetEnabled(key, on);
        [NSNotificationCenter.defaultCenter postNotificationName:SGMotionChangedNotification object:nil];
    };
    void (^check)(NSString *, BOOL) = ^(NSString *moment, BOOL turns) {
        NSMutableArray *found = [NSMutableArray array];
        findViews(self.table, NSClassFromString(@"SGGlowSwitch"), found);
        CALayer *colors = [[found.firstObject valueForKey:@"_ring"] valueForKey:@"_rimColors"];
        CAAnimation *turn = [colors animationForKey:@"turn"];
        BOOL right = colors && (turns ? turn.repeatCount > 1e6 : !turn);
        NSLog(@"[harness] rainbow %@: %@ -- %@", moment, turn.repeatCount > 1 ? @"turns on" : turn ? @"turns once" : @"rests", right ? @"ok" : @"WRONG");
    };
    void (^at)(NSTimeInterval, dispatch_block_t) = ^(NSTimeInterval seconds, dispatch_block_t block) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
    };
    flip(SGKeyMotionLowPower, NO);
    flip(SGKeyMotionRainbow, YES);
    check(@"switched to endless", YES);
    at(6, ^{
        check(@"endless, after a turn's time", YES);
        [self.table reloadData];
    });
    at(7, ^{
        check(@"endless, after a reload", YES);
        low = YES;
        flip(SGKeyMotionRainbow, YES);
        check(@"endless, in Low Power Mode", NO);
        flip(SGKeyMotionLowPower, YES);
        check(@"endless, in Low Power Mode with its switch", YES);
        low = NO;
        flip(SGKeyMotionLowPower, NO);
        flip(SGKeyMotionRainbow, NO);
        check(@"switched back", NO);
    });
}

- (void)run:(NSString *)action {
    NSArray<NSString *> *parts = [action componentsSeparatedByString:@"="];
    NSString *verb = parts.firstObject, *value = parts.count > 1 ? parts[1] : @"";
    UITableView *table = self.table;
    if ([verb isEqualToString:@"toggle"]) {
        NSMutableArray<UIControl *> *controls = [NSMutableArray array];
        findViews([table cellForRowAtIndexPath:[self pathFrom:value]].accessoryView, UIControl.class, controls);
        UIControl *toggle = nil;
        for (UIControl *control in controls) if ([control respondsToSelector:@selector(setOn:animated:)]) toggle = control;
        if (!toggle) { NSLog(@"[harness] no switch at %@", value); return; }
        [(id)toggle setOn:![(id)toggle isOn] animated:YES];
        [toggle sendActionsForControlEvents:UIControlEventValueChanged];
    } else if ([verb isEqualToString:@"cancel"]) {
        UIAlertController *alert = (UIAlertController *)self.nav.presentedViewController;
        if (![alert isKindOfClass:UIAlertController.class]) return;
        NSLog(@"[harness] alert \"%@\": %@", alert.title, alert.message);
        [alert dismissViewControllerAnimated:YES completion:nil];
    } else if ([verb isEqualToString:@"bottom"]) {
        [table setContentOffset:CGPointMake(0, MAX(-table.adjustedContentInset.top, table.contentSize.height - table.bounds.size.height + table.adjustedContentInset.bottom)) animated:NO];
    } else if ([verb isEqualToString:@"sampler"]) {
        [self.nav pushViewController:samplerPage() animated:NO];
    } else if ([verb isEqualToString:@"scroll"]) {
        [table setContentOffset:CGPointMake(0, value.doubleValue - table.adjustedContentInset.top) animated:NO];
    } else if ([verb isEqualToString:@"search"]) {
        [table.accessibilityCustomActions.firstObject actionHandler](table.accessibilityCustomActions.firstObject);
    } else if ([verb isEqualToString:@"type"]) {
        NSMutableArray<UITextField *> *fields = [NSMutableArray array];
        findViews(self.window, UITextField.class, fields);
        [fields.firstObject insertText:value];
    } else if ([verb isEqualToString:@"minimize"] || [verb isEqualToString:@"expand"]) {
        movePlayer([verb isEqualToString:@"minimize"]);
        // What is on screen partway, and where it ends: the field moves with the card, not ahead of it.
        for (NSNumber *after in @[@0.1, @0.2, @0.6]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(after.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self logField:after.stringValue]; });
        }
    } else if ([verb isEqualToString:@"field"]) {
        [self logField:@"now"];
    } else if ([verb isEqualToString:@"back"]) {
        [self.nav popViewControllerAnimated:YES];
    } else if ([verb isEqualToString:@"close"]) {
        NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
        findViews(self.window, UIButton.class, buttons);
        for (UIButton *button in buttons) if ([button.accessibilityIdentifier isEqualToString:@"vitrine.settings.search.close"]) [button sendActionsForControlEvents:UIControlEventTouchUpInside];
    } else if ([verb isEqualToString:@"gated"]) {
        [self.nav pushViewController:gatedPage() animated:NO];
    } else if ([verb isEqualToString:@"rows"]) {
        // The row ModSettings.x adds to Spotify's settings list and to the side drawer's list, each emptied of its
        // subviews afterward as Spotify can do, then laid out again.
        NSUInteger (^count)(UIView *) = ^NSUInteger(UIView *list) {
            NSUInteger n = 0;
            for (UIView *sub in list.subviews) n += [NSStringFromClass(sub.class) isEqualToString:@"SGModSettingsRow"];
            return n;
        };
        void (^empty)(UIView *) = ^(UIView *list) {
            for (UIView *sub in [list.subviews copy]) [sub removeFromSuperview];
            [list setNeedsLayout];
            [list layoutIfNeeded];
        };
        UICollectionView *drawer = [[NSClassFromString(@(kDrawerClass)) alloc] initWithFrame:CGRectMake(0, 0, 390, 600)
                                                                         collectionViewLayout:[UICollectionViewFlowLayout new]];
        [self.window addSubview:drawer];
        [drawer layoutIfNeeded];
        NSUInteger drawerFirst = count(drawer);
        empty(drawer);
        UIViewController *settings = [NSClassFromString(@(kSettingsClass)) new];
        UICollectionView *list = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 0, 390, 600) collectionViewLayout:[UICollectionViewFlowLayout new]];
        [settings.view addSubview:list];
        [settings viewDidLayoutSubviews];
        [list layoutIfNeeded];
        NSUInteger settingsFirst = count(list);
        empty(list);
        NSLog(@"[harness] rows: drawer %lu on its first layout, %lu after it was emptied; settings %lu, %lu after it was emptied",
              (unsigned long)drawerFirst, (unsigned long)count(drawer), (unsigned long)settingsFirst, (unsigned long)count(list));
        [drawer removeFromSuperview];
    } else if ([verb isEqualToString:@"needs"]) {
        [self.nav pushViewController:[[SGModPage alloc] initWithTitle:@"Lock screen" intro:nil sections:@[
            SGSection(@"Lock screen artwork", @[SGLockScreenArtworkNeedsRow()]),
        ] footer:nil] animated:NO];
    } else if ([verb isEqualToString:@"styles"]) {
        SGSetInt(SGKeyLockScreenArtwork, SGLockArtworkLyrics);
        [self.nav pushViewController:[[SGModPage alloc] initWithTitle:@"Lock screen" intro:nil sections:@[
            SGSection(@"Lock screen artwork", SGLockScreenMotionRows()),
        ] footer:nil] animated:NO];
        CFTimeInterval start = CACurrentMediaTime();
        [self.nav.view layoutIfNeeded];
        NSLog(@"[harness] styles: the page laid out in %.0f ms", (CACurrentMediaTime() - start) * 1000);
    } else if ([verb isEqualToString:@"tap"]) {
        NSIndexPath *path = [self pathFrom:value];
        [table.delegate tableView:table didSelectRowAtIndexPath:path];
        UIAlertController *alert = (UIAlertController *)self.nav.presentedViewController;
        if ([alert isKindOfClass:UIAlertController.class]) NSLog(@"[harness] alert \"%@\": %@", alert.title, alert.message);
    } else if ([verb isEqualToString:@"endless"]) {
        [self runEndlessRainbow];
    } else if ([verb isEqualToString:@"rainbow"]) {
        [self runRainbow];
    } else if ([verb isEqualToString:@"top"]) {
        [table setContentOffset:CGPointMake(0, -table.adjustedContentInset.top) animated:NO];
    } else if ([verb isEqualToString:@"later"]) {
        sg_later = YES;
    } else if ([verb isEqualToString:@"layout"]) {
        UIEdgeInsets inset = table.adjustedContentInset;
        NSLog(@"[harness] offset %.0f of room %.0f", table.contentOffset.y + inset.top, table.bounds.size.height - inset.top - inset.bottom);
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            NSLog(@"[harness] section %ld: %ld rows, heading %.0f pt, note %.0f pt", (long)section, (long)[table numberOfRowsInSection:section],
                  [table rectForHeaderInSection:section].size.height, [table rectForFooterInSection:section].size.height);
        }
    } else if ([verb isEqualToString:@"ticks"]) {
        NSUInteger before = SGHarnessReads;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSLog(@"[harness] ticks: %lu values read in 2.5 s", (unsigned long)(SGHarnessReads - before));
        });
    } else if ([verb isEqualToString:@"more"]) {
        SGModSection *last = ((SGModPage *)self.nav.topViewController).settingsSections.lastObject;
        NSString *rows = [[last.rows valueForKey:@"title"] componentsJoinedByString:@","];
        BOOL right = [last.title isEqualToString:@"More"] && [rows isEqualToString:value];
        NSLog(@"[harness] more %@: the last section is %@ with %@", right ? @"ok" : @"FAILED", last.title, rows);
    } else if ([verb isEqualToString:@"dump"]) {
        NSLog(@"[harness] Redesigned UI stored %d", SGRedesignedUIStored());
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            NSMutableArray<NSString *> *rows = [NSMutableArray array];
            for (NSInteger row = 0; row < [table numberOfRowsInSection:section]; row++) {
                NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:section];
                UITableViewCell *cell = [table.dataSource tableView:table cellForRowAtIndexPath:path];
                NSMutableArray<UILabel *> *labels = [NSMutableArray array];
                findViews(cell.accessoryView, UILabel.class, labels);
                NSString *text = [(UIListContentConfiguration *)cell.contentConfiguration text];
                [rows addObject:labels.count ? [NSString stringWithFormat:@"%@ [%@]", text, labels.firstObject.text] : text];
            }
            NSLog(@"[harness] section %ld: %@", (long)section, [rows componentsJoinedByString:@", "]);
        }
    }
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
