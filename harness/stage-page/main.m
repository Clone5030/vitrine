// The Sing page (Shared/Sing/SingSettings.m) and the Stage page under it, with its drawing
// (SGStageView.m), on the real Settings/ framework; stubs.m stands in for Sing's state and plays the head's
// motion. The launch line sets things up and then plays actions, one every 0.7 s from 1 s in; screenshot after.
//
//     ./build.sh && xcrun simctl install <udid> build/StagePageHarness.app
//     xcrun simctl launch <udid> com.vojta.stagepageharness [setup...] [action...]
//
// Setup: keep (the stored Sing keys stay; otherwise they are cleared first), on (Stage and its Head tracking on), allowed or
// denied (what Motion & Fitness answers; unasked otherwise, so the drawing never listens), head=sweep (the head
// turning 45 degrees each way every 6 s), head=<degrees> (still, then turned that far left at 2 s and held), width=<points>
// (the window that narrow, centered), slow (animations at a tenth of their speed).
// Actions: stage (the Stage page opened, as Mod Settings does), move=<SGStagePlace>.<degrees>.<tenths of a meter> (a part placed), toggle=<section>.<row> (that row's switch flipped the way a tap
// does), pop, dump (the rows, the header's height and what VoiceOver reads on the drawing, to the log), lines (how the Sing card's lines move over the
// next 5 s: the frames where they jump back or ahead, to the log), scroll[=<points further>] (the Voice model section scrolled to), choose=<SGSingModelKind> and press=<a card button's title, _ for a space>
// (a tap on that card, after scroll).
// The Sing page's card: state=<SGSingState number> (Sing on for the states that are on), level=<0 to 2>, playing,
// paused=<MB> (no model, a stopped download that kept that much), title=<text> (the track's title, _ for a space), none (no track
// and none ever played), last (no track, Holocene the last one played), chunk=<ms> (the engine's tenths moving on in
// renders this long), model=<SGSingModelKind>, waiting, checking, failed (the last download), others=<MB> (the models
// not chosen), busy (the main thread held up to 30 ms at a time).
#import <AVFAudio/AVFAudio.h>
#import <objc/runtime.h>
#import <CoreMotion/CoreMotion.h>
#import <objc/runtime.h>
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Player/SGLastTrack.h"
#import "Shared/Sing/Sing.h"

extern CMAuthorizationStatus sg_motionAllowed;
extern SGSingState sg_singState;
extern long long sg_pausedBytes;
extern BOOL sg_playing;
extern double (^sg_headYaw)(double seconds);
extern double sg_renderChunk;
extern NSString *sg_trackTitle;
extern long sg_newestTenth;
extern BOOL sg_noTrack;
extern BOOL sg_waiting, sg_checking, sg_failed;
extern long long sg_otherBytes;

static void findViews(UIView *root, Class kind, NSMutableArray *found) {
    if ([root isKindOfClass:kind]) [found addObject:root];
    for (UIView *sub in root.subviews) findViews(sub, kind, found);
}

// The Sing card's lines read every frame: where one tenth of the song is on screen (its place in the levels drawn,
// from the newest tenth the stub handed out at the card's last read, and the line's slide on screen), and how it
// moved from the frame before: back to the right, or on by more than twice the pace, is a jump.
@interface LinesProbe : NSObject
@property (nonatomic, weak) UIView *card;
@end

extern BOOL sg_quiet, sg_spatialize;
extern NSUInteger sg_loudnessReads;
extern double sg_loud;
extern int sg_solo;

static double linear(double c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }
@interface SGStageView (Harness)
- (void)holdPart:(SGStagePlace)place at:(SGStageSpot)spot;
@end

@implementation LinesProbe {
    long _tenth;
    double _lastX, _lastTime, _travelled, _time;
    int _frames, _back, _ahead, _resting;
}
- (void)tick:(CADisplayLink *)link {
    // What the card drew in this turn of the run loop, committed, so the slide on screen goes with the levels read.
    [CATransaction flush];
    UIView *graph = [self.card valueForKey:@"graph"];
    CALayer *line = [self.card valueForKey:@"vocals"];
    NSNumber *slide = [line.presentationLayer valueForKeyPath:@"transform.translation.x"];
    CGFloat step = graph.bounds.size.width / 47;
    if (!_tenth) _tenth = sg_newestTenth - 10;
    double x = (_tenth - sg_newestTenth + 48) * step + slide.doubleValue, now = CACurrentMediaTime();
    if (_lastTime > 0) {
        double dx = x - _lastX, pace = step * (now - _lastTime) / 0.1;
        if (dx > 0.5) _back++;
        else if (-dx > 2 * pace + 0.5) _ahead++;
        else if (fabs(dx) < 0.05) _resting++;
        _travelled -= dx;
        _time += now - _lastTime;
        _frames++;
    }
    _lastX = x;
    _lastTime = now;
}
- (void)report {
    CGFloat step = ((UIView *)[self.card valueForKey:@"graph"]).bounds.size.width / 47;
    NSLog(@"[harness] lines over %d frames: %d jumped back, %d jumped ahead, %d resting, at %.2f tenths a tenth of a second",
          _frames, _back, _ahead, _resting, _time > 0 ? _travelled / step / (_time / 0.1) : 0);
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UINavigationController *nav;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    if (![args containsObject:@"keep"]) {
        for (NSString *key in store.dictionaryRepresentation.allKeys) {
            if ([key hasPrefix:@"spotifyglass.sing"]) [store removeObjectForKey:key];
        }
    }
    CGFloat width = 0;
    NSMutableArray<NSString *> *actions = [NSMutableArray array];
    for (NSString *arg in [args subarrayWithRange:NSMakeRange(1, args.count - 1)]) {
        if ([arg isEqualToString:@"on"]) {
            SGSetEnabled(SGKeyStage, YES);
            SGSetEnabled(SGKeyStageHead, YES);
        }
        else if ([arg isEqualToString:@"allowed"]) sg_motionAllowed = CMAuthorizationStatusAuthorized;
        else if ([arg isEqualToString:@"denied"]) sg_motionAllowed = CMAuthorizationStatusDenied;
        else if ([arg isEqualToString:@"head=sweep"]) sg_headYaw = ^double(double t) { return M_PI_4 * sin(2 * M_PI * t / 6); };
        else if ([arg hasPrefix:@"head="]) {
            double turn = [arg substringFromIndex:5].doubleValue * M_PI / 180;
            sg_headYaw = ^double(double t) {
                double s = fmin(1, fmax(0, (t - 2) / 0.6));
                return turn * s * s * (3 - 2 * s);
            };
        } else if ([arg hasPrefix:@"width="]) width = [arg substringFromIndex:6].doubleValue;
        else if ([arg hasPrefix:@"state="]) {
            sg_singState = (SGSingState)[arg substringFromIndex:6].integerValue;
            SGSetEnabled(SGKeySing, sg_singState > SGSingStateOff);
        } else if ([arg hasPrefix:@"level="]) SGSetSingLevel([arg substringFromIndex:6].floatValue);
        else if ([arg hasPrefix:@"paused="]) {
            sg_singState = SGSingStateNoModel;
            sg_pausedBytes = [arg substringFromIndex:7].longLongValue * 1000 * 1000;
        } else if ([arg hasPrefix:@"model="]) [store setInteger:[arg substringFromIndex:6].integerValue forKey:SGKeySingModel];
        else if ([arg isEqualToString:@"waiting"]) sg_waiting = YES;
        else if ([arg isEqualToString:@"checking"]) sg_checking = YES;
        else if ([arg isEqualToString:@"quiet"]) sg_quiet = YES;
        else if ([arg isEqualToString:@"spatialize"]) sg_spatialize = YES;
        else if ([arg isEqualToString:@"failed"]) {
            sg_singState = SGSingStateNoModel;
            sg_failed = YES;
        } else if ([arg hasPrefix:@"others="]) sg_otherBytes = [arg substringFromIndex:7].longLongValue * 1000 * 1000;
        else if ([arg isEqualToString:@"playing"]) sg_playing = YES;
        else if ([arg hasPrefix:@"chunk="]) sg_renderChunk = [arg substringFromIndex:6].doubleValue / 1000;
        else if ([arg hasPrefix:@"title="]) sg_trackTitle = [[arg substringFromIndex:6] stringByReplacingOccurrencesOfString:@"_" withString:@" "];
        else if ([arg isEqualToString:@"none"] || [arg isEqualToString:@"last"]) {
            sg_noTrack = YES;
            if ([arg isEqualToString:@"none"]) [store removeObjectForKey:SGKeyLastTrack];
            else [store setObject:@{@"uri": @"spotify:track:last", @"title": @"Holocene", @"artist": @"Bon Iver"} forKey:SGKeyLastTrack];
        }
        else if (![@[@"keep", @"slow", @"on", @"busy"] containsObject:arg]) [actions addObject:arg];
    }
    // busy: the main thread held up to 30 ms at a time, about every 50 ms, as Spotify's own work holds it.
    if ([args containsObject:@"busy"]) {
        NSTimer *busy = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) { usleep(arc4random_uniform(30000)); }];
        [NSRunLoop.mainRunLoop addTimer:busy forMode:NSRunLoopCommonModes];
    }

    CGRect screen = UIScreen.mainScreen.bounds;
    self.window = [[UIWindow alloc] initWithFrame:width > 0 ? CGRectMake((screen.size.width - width) / 2, 0, width, screen.size.height) : screen];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.nav = [[UINavigationController alloc] initWithRootViewController:SGSingSettingsPage()];
    self.window.rootViewController = self.nav;
    [self.window makeKeyAndVisible];
    if ([args containsObject:@"slow"]) self.window.layer.speed = 0.1;

    [actions enumerateObjectsUsingBlock:^(NSString *action, NSUInteger i, BOOL *stop) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((1 + 0.7 * i) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSLog(@"[harness] %@", action);
            [self run:action];
        });
    }];
    return YES;
}

- (UITableView *)table {
    return ((UITableViewController *)self.nav.topViewController).tableView;
}

- (void)run:(NSString *)action {
    NSArray<NSString *> *parts = [action componentsSeparatedByString:@"="];
    NSString *verb = parts.firstObject, *value = parts.count > 1 ? parts[1] : @"";
    UITableView *table = self.table;
    if ([verb isEqualToString:@"stage"]) {
        [self.nav pushViewController:SGStageSettingsPage(YES) animated:NO];
    } else if ([verb isEqualToString:@"toggle"]) {
        NSArray<NSString *> *at = [value componentsSeparatedByString:@"."];
        UITableViewCell *cell = [table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:at[1].integerValue inSection:at[0].integerValue]];
        NSMutableArray<UISwitch *> *switches = [NSMutableArray array];
        findViews(cell, UISwitch.class, switches);
        UISwitch *toggle = switches.firstObject;
        [toggle setOn:!toggle.on animated:YES];
        [toggle sendActionsForControlEvents:UIControlEventValueChanged];
    } else if ([verb isEqualToString:@"choose"] || [verb isEqualToString:@"press"]) {
        // On the Voice model card, scrolled to before: a segment chosen or a button pressed the way a tap does.
        BOOL choose = [verb isEqualToString:@"choose"];
        NSString *title = [value stringByReplacingOccurrencesOfString:@"_" withString:@" "];
        NSMutableArray *found = [NSMutableArray array];
        findViews([table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]], choose ? UISegmentedControl.class : UIButton.class, found);
        for (UIControl *control in found) {
            if (choose) {
                ((UISegmentedControl *)control).selectedSegmentIndex = value.integerValue;
                [control sendActionsForControlEvents:UIControlEventValueChanged];
                continue;
            }
            UIButton *button = (UIButton *)control;
            NSString *shown = (button.configuration.attributedTitle ?: [button attributedTitleForState:UIControlStateNormal]).string;
            if (![shown isEqualToString:title]) continue;
            [button sendActionsForControlEvents:UIControlEventTouchUpInside];
        }
        NSLog(@"[harness] %@: %lu controls", action, (unsigned long)found.count);
    } else if ([verb isEqualToString:@"scroll"]) {
        // The Voice model section's header at the top of what shows.
        // Under the pinned card; at the accessibility sizes the card scrolls away with the rows.
        CGFloat lead = SGAccessibilityTextSize() ? 0 : table.tableHeaderView.bounds.size.height;
        CGFloat y = [table rectForSection:1].origin.y - table.adjustedContentInset.top - lead;
        [table setContentOffset:CGPointMake(0, y + value.doubleValue) animated:NO];
        NSLog(@"[harness] section %@ inset %.0f lead %.0f, scrolled to %.0f", NSStringFromCGRect([table rectForSection:1]), table.adjustedContentInset.top, lead, y);
    } else if ([verb isEqualToString:@"move"]) {
        // move=<SGStagePlace>.<degrees>.<tenths of a meter>: a part placed as VoiceOver's steps place it.
        NSArray<NSString *> *to = [value componentsSeparatedByString:@"."];
        NSMutableArray<SGStageView *> *stages = [NSMutableArray array];
        findViews(self.window, SGStageView.class, stages);
        SGSetStageSpot(to[0].intValue, (SGStageSpot){to[1].floatValue, to[2].floatValue / 10});
        [stages.firstObject placeMarksAnimated:YES];
    } else if ([verb isEqualToString:@"hold"]) {
        // hold=<SGStagePlace>.<degrees>.<tenths of a meter>: a part in the hand there, not let go.
        NSArray<NSString *> *to = [value componentsSeparatedByString:@"."];
        NSMutableArray<SGStageView *> *stages = [NSMutableArray array];
        findViews(self.window, SGStageView.class, stages);
        [stages.firstObject holdPart:to[0].intValue at:(SGStageSpot){to[1].floatValue, to[2].floatValue / 10}];
    } else if ([verb isEqualToString:@"venue"]) {
        SGSetInt(SGKeyStageVenue, value.integerValue);
        NSMutableArray<SGStageView *> *stages = [NSMutableArray array];
        findViews(self.window, SGStageView.class, stages);
        [stages.firstObject refresh];
    } else if ([verb isEqualToString:@"lowpower"]) {
        // lowpower=<0 or 1>: Low Power Mode, which the simulator has no switch for, announced off the main thread as iOS does.
        BOOL low = value.boolValue;
        class_replaceMethod(object_getClass(NSProcessInfo.processInfo), @selector(isLowPowerModeEnabled),
                            imp_implementationWithBlock(^BOOL(NSProcessInfo *info) { return low; }), "B@:");
        NSLog(@"[harness] %@ says Low Power Mode is %@", object_getClass(NSProcessInfo.processInfo), NSProcessInfo.processInfo.lowPowerModeEnabled ? @"on" : @"off");
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:NSProcessInfoPowerStateDidChangeNotification object:nil];
        });
    } else if ([verb isEqualToString:@"spatial"]) {
        sg_spatialize = value.boolValue;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:AVAudioSessionSpatialPlaybackCapabilitiesChangedNotification object:nil];
        });
    } else if ([verb isEqualToString:@"reads"]) {
        // How often the lights read the loudness since the last time this was asked.
        static double last;
        double now = CACurrentMediaTime();
        NSLog(@"[harness] loudness read %lu times in %.1f s", (unsigned long)sg_loudnessReads, last ? now - last : 0);
        last = now;
        sg_loudnessReads = 0;
    } else if ([verb isEqualToString:@"voiceover"]) {
        // Each part as VoiceOver reads it, then moved by every means VoiceOver has.
        NSMutableArray<UIView *> *marks = [NSMutableArray array];
        findViews(self.window, NSClassFromString(@"SGStageMark"), marks);
        for (UIView *mark in marks) {
            if (mark.hidden) continue;
            NSMutableArray *said = [NSMutableArray arrayWithObject:mark.accessibilityValue];
            [mark accessibilityIncrement];
            [said addObject:mark.accessibilityValue];
            [mark accessibilityDecrement];
            [mark accessibilityDecrement];
            [said addObject:mark.accessibilityValue];
            for (UIAccessibilityCustomAction *each in mark.accessibilityCustomActions) {
                each.actionHandler(each);
                [said addObject:[NSString stringWithFormat:@"%@: %@", each.name, mark.accessibilityValue]];
            }
            NSLog(@"[harness] %@ (%@): %@", mark.accessibilityLabel, mark.accessibilityTraits & UIAccessibilityTraitAdjustable ? @"adjustable" : @"not adjustable", [said componentsJoinedByString:@" | "]);
        }
    } else if ([verb isEqualToString:@"loud"]) {
        sg_loud = value.doubleValue / 100;
        sg_solo = -1;
    } else if ([verb isEqualToString:@"solo"]) {
        sg_loud = 1;
        sg_solo = value.intValue;
    } else if ([verb isEqualToString:@"names"]) {
        // Each name left out or drawn over another part or name; and white's contrast on the brightest point under each, by WCAG,
        // with the floor's gray in the middle of its light.
        NSMutableArray<UIView *> *marks = [NSMutableArray array];
        findViews(self.window, NSClassFromString(@"SGStageMark"), marks);
        UIView *stage = marks.firstObject.superview;
        [marks filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UIView *mark, NSDictionary *b) { return !mark.hidden; }]];
        NSArray<UILabel *> *names = [marks valueForKey:@"name"];
        // The light alone: the drawings' own white lines hidden.
        for (UIView *mark in marks) mark.layer.opacity = 0;
        for (UILabel *name in names) name.hidden = YES;
        size_t w = (size_t)stage.bounds.size.width, h = (size_t)stage.bounds.size.height;
        NSMutableData *pixels = [NSMutableData dataWithLength:w * h * 4];
        uint8_t *p = pixels.mutableBytes;
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate(p, w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGContextTranslateCTM(context, 0, h);
        CGContextScaleCTM(context, 1, -1);
        UIGraphicsPushContext(context);
        [stage drawViewHierarchyInRect:stage.bounds afterScreenUpdates:YES];
        UIGraphicsPopContext();
        CGContextRelease(context);
        CGColorSpaceRelease(space);
        NSMutableArray *said = [NSMutableArray array];
        for (NSUInteger i = 0; i < marks.count; i++) {
            UILabel *name = names[i];
            name.hidden = NO;
            marks[i].layer.opacity = 1;
            double most = 0;
            for (int y = (int)CGRectGetMinY(name.frame); y < CGRectGetMaxY(name.frame); y++) for (int x = (int)CGRectGetMinX(name.frame); x < CGRectGetMaxX(name.frame); x++)
                if (x >= 0 && y >= 0 && x < (int)w && y < (int)h) most = fmax(most, linear(p[(y * w + x) * 4] / 255.0));
            CGPoint at = marks[i].center;
            NSMutableString *line = [NSMutableString stringWithFormat:@"%@ %.1f:1 floor %d", name.text, 1.05 / (most + 0.05), p[((size_t)at.y * w + (size_t)at.x) * 4]];
            if (name.alpha < 1) [line appendString:@" NAME MISSING"];
            for (NSUInteger j = 0; j < marks.count; j++) if (j != i && names[j].alpha > 0 && CGRectIntersectsRect(name.frame, names[j].frame)) [line appendFormat:@" OVER %@", names[j].text];
            [said addObject:line];
        }
        NSLog(@"[harness] names, %.0f pt, venue %ld: %@", self.window.bounds.size.width, (long)SGStageVenueNow(), [said componentsJoinedByString:@" | "]);
    } else if ([verb isEqualToString:@"picture"]) {
        // The window into <value>.png in Documents: for one wider than the screen (width=768).
        UIView *root = self.window;
        UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:root.bounds.size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [root drawViewHierarchyInRect:root.bounds afterScreenUpdates:NO];
        }];
        NSString *path = [NSHomeDirectory() stringByAppendingFormat:@"/Documents/%@.png", value];
        [UIImagePNGRepresentation(image) writeToFile:path atomically:YES];
    } else if ([verb isEqualToString:@"lines"]) {
        NSMutableArray<UIView *> *cards = [NSMutableArray array];
        findViews(self.window, NSClassFromString(@"SGSingCard"), cards);
        if (!cards.count) return;
        LinesProbe *probe = [LinesProbe new];
        probe.card = cards.firstObject;
        CADisplayLink *link = [CADisplayLink displayLinkWithTarget:probe selector:@selector(tick:)];
        [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [link invalidate];
            [probe report];
        });
    } else if ([verb isEqualToString:@"pop"]) {
        [self.nav popViewControllerAnimated:YES];
    } else if ([verb isEqualToString:@"dump"]) {
        UIView *header = table.tableHeaderView;
        NSLog(@"[harness] header %@ %.0fx%.0f; VoiceOver reads \"%@\", \"%@\"", NSStringFromClass(header.class), header.bounds.size.width,
              header.bounds.size.height, header.accessibilityLabel, header.accessibilityValue);
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            NSMutableArray<NSString *> *rows = [NSMutableArray array];
            for (NSInteger row = 0; row < [table numberOfRowsInSection:section]; row++) {
                UITableViewCell *cell = [table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]];
                NSMutableArray<UILabel *> *labels = [NSMutableArray array];
                findViews(cell.contentView, UILabel.class, labels);
                NSMutableArray<NSString *> *texts = [NSMutableArray array];
                for (UILabel *label in labels) if (label.text.length) [texts addObject:label.text];
                [rows addObject:[texts componentsJoinedByString:@" / "]];
            }
            NSLog(@"[harness] section %ld: %@", (long)section, [rows componentsJoinedByString:@", "]);
        }
    }
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        // The redesign's look: black, the redesign's own accent.
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGKeyRedesign];
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
