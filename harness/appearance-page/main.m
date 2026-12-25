// Mod Settings > Appearance as App/Pages.m builds it, with the real rows of either look's accent
// (Native/Appearance/AppearanceSettings.m, Redesigned/Kit/SGRAppearanceSettings.m), the font rows and their import
// (Shared/Fonts/FontImport.m) and the Settings/ framework, stubs.m for the hooks. The launch line sets the keys up
// and then plays actions, one every 0.9 s from 1 s in; screenshot after.
//
//     ./build.sh && xcrun simctl install <udid> build/AppearancePageHarness.app
//     xcrun simctl launch --console-pty <udid> com.vojta.appearancepageharness [setup...] [action...]
//
// Setup: keep (the stored settings stay; otherwise every spotifyglass.accent / .redesign.accent / .font key is
// cleared first), redesign (the redesign's rows), albums (the redesign's Albums page instead), pictures (a test page:
// picture rows of four and six cards, the second waiting on a switch, both counted in the restart bar), looks (every
// pair of drawings an ⓘ shows, in the order of SGRMiniatures.h), narrow (a
// window 375 pt wide, the smallest iPhone's), accent=<hex|-1>, raccent=<hex|-1>, font=<n>.
// Actions: swatch=<n> (the redesign's nth accent circle tapped), open=<section>.<row> (the row's menu opened as a tap does), menu=<section>.<row>:<n> (its nth item
// picked), select=<section>.<row> (a tap on the row), color=<hex> (the open picker moved there), confirm (its
// checkmark), card=<section>.<row>:<n> (a picture row's nth card tapped), show=<section>.<row> (scrolled to it), info=<section>.<row> (the row's ⓘ tapped), pick=<0|1> (Off or On in what it opened), close (the sheet dismissed without it), import=<path,path> (those files handed to the font import as
// Files would), dismiss (whatever is presented goes), gone (a font preview that is
// freed before the listening log answers it), dump (the stored keys and every row with what it reads).
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Native/Appearance/Appearance.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Kit/SGRHeaderInfo.h"
#import "Redesigned/Kit/SGRMiniatures.h"
#import "Redesigned/Album/Album.h"
#import "Redesigned/Kit/SGRAccentSwatches.h"
#import "Shared/Fonts/Fonts.h"
#import "App/SGFontPreview.h"
#import "Shared/ListeningStats/SGPlayLog.h"

extern SGPlayLog *sg_harnessLog;

static void findViews(UIView *root, Class kind, NSMutableArray *found) {
    if ([root isKindOfClass:kind]) [found addObject:root];
    for (UIView *sub in root.subviews) findViews(sub, kind, found);
}

static NSInteger hex(NSString *text) {
    return [text isEqualToString:@"-1"] ? -1 : (NSInteger)strtol(text.UTF8String, NULL, 16);
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UINavigationController *nav;
@end

@implementation AppDelegate

// SGAppearancePage's sections, the Redesigned UI switch standing in for either first row.
- (UIViewController *)appearancePage {
    SGModRow *look = SGOptionRow(@"Redesigned UI", nil, SGKeyRedesign);
    look.glows = YES;
    return [[SGModPage alloc] initWithTitle:@"Appearance" intro:SGRestartNote sections:@[
        SGSection(nil, @[SGWithSymbol(look, @"sparkles")]),
        SGSection(nil, SGFlag(SGKeyRedesign, NO) ? SGRAppearanceRows() : SGNativeAppearanceRows()),
        SGAppFontSection([SGFontPreview new]),
    ] footer:nil];
}

- (UIViewController *)picturePage {
    static NSInteger six;
    SGModRow *(^row)(NSString *, NSArray *, NSInteger *) = ^(NSString *title, NSArray *choices, NSInteger *at) {
        return SGPictureRow(title, choices, ^NSInteger { return *at; }, ^(NSInteger index) { *at = index; NSLog(@"[harness] %@ set to %ld", title, (long)index); },
                            ^UIImage *(NSInteger index, CGSize size) {
            NSLog(@"[harness] drew %@ %ld", title, (long)index);
            return SGRMiniatureImage((SGRMiniature)(index % 5), size);
        });
    };
    static NSInteger four;
    SGModRow *gate = SGOptionRow(@"Show looks", nil, @"spotifyglass.harness.gate");
    SGModRow *many = row(@"Six looks", @[@"Small", @"Full width", @"Numbers", @"Counts", @"Note", @"Zusammengefasst"], &six);
    many.waitsOn = @"spotifyglass.harness.gate";
    return [[SGModPage alloc] initWithTitle:@"Pictures" intro:SGRestartNote sections:@[
        SGSection(nil, @[row(@"Four looks", @[@"Small", @"Full width", @"Numbers", @"Counts"], &four), gate, many]),
    ] footer:nil];
}

- (UIViewController *)looksPage {
    static const SGRMiniature pairs[][2] = {
        {SGRMiniatureSquareCover, SGRMiniatureDiscCover}, {SGRMiniatureArtistName, SGRMiniatureArtistLogo}, {SGRMiniatureArtists, SGRMiniatureAIBadge},
        {SGRMiniatureCircledTick, SGRMiniaturePlainTick}, {SGRMiniatureLibrary, SGRMiniatureLibraryColor}, {SGRMiniatureBar, SGRMiniatureBarNext},
        {SGRMiniatureBar, SGRMiniatureBarProgress}, {SGRMiniatureBar, SGRMiniatureBarCompact},
    };
    NSMutableArray<SGModRow *> *rows = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(pairs) / sizeof(pairs[0]); i += 2) {
        [rows addObject:SGPictureRow([NSString stringWithFormat:@"%zu", i], @[@"Off", @"On", @"Off ", @"On "], ^NSInteger { return 1; }, ^(NSInteger index) {},
                                     ^UIImage *(NSInteger index, CGSize size) { return SGRMiniatureImage(pairs[i + index / 2][index % 2], size); })];
    }
    return [[SGModPage alloc] initWithTitle:@"Looks" intro:nil sections:@[SGSection(nil, rows)] footer:nil];
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    // The family grouping the font import goes by: one shared name passes, a mix, a missing name or no face does not.
    NSCAssert([SGFontSingleFamily(@[@"Inter", @"Inter", @"Inter"]) isEqualToString:@"Inter"], @"one family");
    NSCAssert([SGFontSingleFamily(@[@"Inter"]) isEqualToString:@"Inter"], @"one face");
    NSCAssert(!SGFontSingleFamily(@[@"Inter", @"Lato"]), @"two families");
    NSCAssert(!SGFontSingleFamily(@[@"Inter", @""]), @"a face without a family");
    NSCAssert(!SGFontSingleFamily(@[]), @"no faces");
    NSLog(@"[harness] family grouping ok");
    // Save button took over the key of the Plain checkmark switch, whose stored on and off are its first two looks.
    id kept = [store objectForKey:SGRKeySaveLook];
    NSArray *stored = @[@YES, @NO, @0, @1, @2, @3, @-1, @""];
    NSArray<NSNumber *> *looks = @[@(SGRSaveLookPlain), @(SGRSaveLookCircle), @(SGRSaveLookCircle), @(SGRSaveLookPlain), @(SGRSaveLookStar),
                                   @(SGRSaveLookCircle), @(SGRSaveLookCircle), @(SGRSaveLookCircle)];
    for (NSUInteger i = 0; i < stored.count; i++) {
        if ([stored[i] isEqual:@""]) [store removeObjectForKey:SGRKeySaveLook];   // never touched
        else [store setObject:stored[i] forKey:SGRKeySaveLook];
        SGPrefsChanged();
        BOOL right = SGRSaveLookPicked() == looks[i].integerValue;
        NSLog(@"[harness] save button stored as %@ reads %ld -- %@", stored[i], (long)SGRSaveLookPicked(), right ? @"ok" : @"WRONG");
        // Read by a version that still has the switch, both looks without circles are on.
        if (SGHidden(SGRKeySaveLook) != (looks[i].integerValue != SGRSaveLookCircle) && i < 5) NSLog(@"[harness] save button %@ as a switch -- WRONG", stored[i]);
    }
    if (kept) [store setObject:kept forKey:SGRKeySaveLook];
    else [store removeObjectForKey:SGRKeySaveLook];
    SGPrefsChanged();
    if (![args containsObject:@"keep"]) {
        for (NSString *key in store.dictionaryRepresentation.allKeys) {
            if ([key hasPrefix:@"spotifyglass.accent"] || [key hasPrefix:@"spotifyglass.redesign.accent"] || [key hasPrefix:@"spotifyglass.font"] ||
                [key isEqualToString:SGKeyRedesign] || [key isEqualToString:SGRKeyFullBleedCovers] || [key hasPrefix:@"spotifyglass.harness"]) [store removeObjectForKey:key];
        }
    }
    NSMutableArray<NSString *> *actions = [NSMutableArray array];
    for (NSString *arg in [args subarrayWithRange:NSMakeRange(1, args.count - 1)]) {
        if ([arg isEqualToString:@"redesign"]) SGSetEnabled(SGKeyRedesign, YES);
        else if ([arg hasPrefix:@"accent="]) SGSetInt(SGKeyAccent, hex([arg substringFromIndex:7]));
        else if ([arg hasPrefix:@"raccent="]) SGSetInt(SGRKeyAccent, hex([arg substringFromIndex:8]));
        else if ([arg hasPrefix:@"font="]) SGSetInt(SGKeyAppFont, [arg substringFromIndex:5].integerValue);
        else if (![arg isEqualToString:@"keep"] && ![arg isEqualToString:@"albums"] && ![arg isEqualToString:@"pictures"] && ![arg isEqualToString:@"looks"] && ![arg isEqualToString:@"narrow"] && ![arg hasPrefix:@"-"] && ![arg hasPrefix:@"UICT"]) [actions addObject:arg];
    }

    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    if ([args containsObject:@"narrow"]) self.window.frame = CGRectMake(0, 0, 375, 667);
    self.nav = [[UINavigationController alloc] initWithRootViewController:[args containsObject:@"albums"] ? SGRAlbumSettingsPage()
        : [args containsObject:@"looks"] ? [self looksPage] : [args containsObject:@"pictures"] ? [self picturePage] : [self appearancePage]];
    self.window.rootViewController = self.nav;
    [self.window makeKeyAndVisible];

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

- (UIButton *)buttonAt:(NSString *)text {
    return [self buttonAt:text index:0];
}

- (UIButton *)buttonAt:(NSString *)text index:(NSInteger)index {
    NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
    findViews([self.table cellForRowAtIndexPath:[self pathFrom:text]], UIButton.class, buttons);
    return index < (NSInteger)buttons.count ? buttons[(NSUInteger)index] : nil;
}

- (UIColorPickerViewController *)picker {
    UINavigationController *sheet = (UINavigationController *)self.nav.presentedViewController;
    return [sheet isKindOfClass:UINavigationController.class] ? (UIColorPickerViewController *)sheet.viewControllers.firstObject : nil;
}

- (void)run:(NSString *)action {
    NSArray<NSString *> *parts = [action componentsSeparatedByString:@"="];
    NSString *verb = parts.firstObject, *value = parts.count > 1 ? parts[1] : @"";
    UITableView *table = self.table;
    if ([verb isEqualToString:@"open"]) {
        UIButton *button = [self buttonAt:value];
        if (@available(iOS 17.4, *)) [button performPrimaryAction];
    } else if ([verb isEqualToString:@"menu"]) {
        NSArray<NSString *> *at = [value componentsSeparatedByString:@":"];
        UIButton *button = [self buttonAt:at[0]];
        UIAction *item = (UIAction *)button.menu.children[(NSUInteger)at[1].integerValue];
        NSLog(@"[harness] menu offers %@, picking %@", [[button.menu.children valueForKey:@"title"] componentsJoinedByString:@" / "], item.title);
        [item performWithSender:button target:nil];
    } else if ([verb isEqualToString:@"card"]) {
        NSArray<NSString *> *at = [value componentsSeparatedByString:@":"];
        NSMutableArray<UIControl *> *cards = [NSMutableArray array];
        findViews([table cellForRowAtIndexPath:[self pathFrom:at[0]]].contentView, NSClassFromString(@"SGPictureCard"), cards);
        UIControl *card = cards[(NSUInteger)at[1].integerValue];
        NSLog(@"[harness] tapping %@ (enabled %d, %.0f x %.0f pt)", card.accessibilityLabel, card.enabled, card.bounds.size.width, card.bounds.size.height);
        UIView *hit = [table hitTest:[card convertPoint:CGPointMake(card.bounds.size.width / 2, card.bounds.size.height / 2) toView:table] withEvent:nil];
        NSLog(@"[harness] a touch there lands on %@, hint %@", hit.class, card.accessibilityHint);
        if (card.enabled) [card sendActionsForControlEvents:UIControlEventTouchUpInside];
        NSLog(@"[harness] full bleed %d, selected trait %d, restart count %lu", SGEnabled(SGRKeyFullBleedCovers),
              (card.accessibilityTraits & UIAccessibilityTraitSelected) != 0, (unsigned long)SGRestartCount());
    } else if ([verb isEqualToString:@"info"]) {
        [[self buttonAt:value] sendActionsForControlEvents:UIControlEventTouchUpInside];
    } else if ([verb isEqualToString:@"pick"]) {
        UIViewController *panel = self.nav.presentedViewController;
        NSMutableArray<UIControl *> *cards = [NSMutableArray array];
        findViews(panel.view, NSClassFromString(@"SGPictureCard"), cards);
        NSLog(@"[harness] %@ of %.0f x %.0f pt offers %@", panel.popoverPresentationController.class, panel.view.bounds.size.width, panel.view.bounds.size.height,
              [[cards valueForKey:@"accessibilityLabel"] componentsJoinedByString:@" / "]);
        NSLog(@"[harness] hint %@, selected %d", cards.firstObject.accessibilityHint, (int)[[cards valueForKey:@"selected"] indexOfObject:@YES]);
        [cards[(NSUInteger)value.integerValue] sendActionsForControlEvents:UIControlEventTouchUpInside];
    } else if ([verb isEqualToString:@"show"]) {
        [table scrollToRowAtIndexPath:[self pathFrom:value] atScrollPosition:UITableViewScrollPositionTop animated:NO];
    } else if ([verb isEqualToString:@"toggle"]) {
        NSMutableArray<UISwitch *> *toggles = [NSMutableArray array];
        findViews([table cellForRowAtIndexPath:[self pathFrom:value]].accessoryView ?: [table cellForRowAtIndexPath:[self pathFrom:value]], UISwitch.class, toggles);
        [toggles.firstObject setOn:!toggles.firstObject.on animated:YES];
        [toggles.firstObject sendActionsForControlEvents:UIControlEventValueChanged];
    } else if ([verb isEqualToString:@"swatch"]) {
        [[self buttonAt:@"1.0" index:value.integerValue] sendActionsForControlEvents:UIControlEventTouchUpInside];
    } else if ([verb isEqualToString:@"select"]) {
        [table.delegate tableView:table didSelectRowAtIndexPath:[self pathFrom:value]];
    } else if ([verb isEqualToString:@"color"]) {
        self.picker.selectedColor = SGColorRGB(hex(value));
    } else if ([verb isEqualToString:@"confirm"]) {
        UIBarButtonItem *done = self.picker.navigationItem.rightBarButtonItem;
        NSLog(@"[harness] the sheet's bar: left %@, right %@", self.picker.navigationItem.leftBarButtonItems, done);
        [UIApplication.sharedApplication sendAction:done.action to:done.target from:done forEvent:nil];
    } else if ([verb isEqualToString:@"close"]) {
        UIBarButtonItem *close = self.picker.navigationItem.leftBarButtonItem;
        [UIApplication.sharedApplication sendAction:close.action to:close.target from:close forEvent:nil];
    } else if ([verb isEqualToString:@"dismiss"]) {
        [self.nav dismissViewControllerAnimated:YES completion:nil];
    } else if ([verb isEqualToString:@"gone"]) {
        sg_harnessLog = [[SGPlayLog alloc] initWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"gone.log"]];
        SGPlay *play = [SGPlay new];
        play.end = 1700000000;
        play.ms = 60000;
        play.uri = @"spotify:track:gone";
        play.title = @"A song";
        play.artist = @"An artist";
        [sg_harnessLog record:play];
        __weak SGFontPreview *gone;
        @autoreleasepool {
            SGFontPreview *preview = [SGFontPreview new];
            gone = preview;
            [self.window addSubview:preview];
            [preview removeFromSuperview];
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [sg_harnessLog read:^(NSArray<SGPlay *> *plays) { NSLog(@"[harness] the log of %lu answered, the preview is %@", (unsigned long)plays.count, gone ? @"still there" : @"gone"); }];
        });
    } else if ([verb isEqualToString:@"import"]) {
        // After a tap on the card that adds a font, the delegate of the picker it opened, so the card reloads as it does there.
        UIDocumentPickerViewController *open = (UIDocumentPickerViewController *)self.nav.presentedViewController;
        id picker = [open isKindOfClass:UIDocumentPickerViewController.class] ? open.delegate : [NSClassFromString(@"SGFontPicker") new];
        [open dismissViewControllerAnimated:NO completion:nil];
        NSLog(@"[harness] on screen %@, its delegate %@", open.class, [picker class]);
        NSMutableArray<NSURL *> *urls = [NSMutableArray array];
        for (NSString *path in [value componentsSeparatedByString:@","]) [urls addObject:[NSURL fileURLWithPath:path]];
        [picker documentPicker:[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFont] asCopy:YES] didPickDocumentsAtURLs:urls];
    } else if ([verb isEqualToString:@"delete"]) {
        // The card's Delete, as VoiceOver reaches it; the long press that opens the menu needs a finger.
        NSArray<NSString *> *at = [value componentsSeparatedByString:@":"];
        NSMutableArray<UIControl *> *cards = [NSMutableArray array];
        findViews([table cellForRowAtIndexPath:[self pathFrom:at[0]]].contentView, NSClassFromString(@"SGPictureCard"), cards);
        NSLog(@"[harness] %lu cards: %@", (unsigned long)cards.count, [[cards valueForKey:@"accessibilityLabel"] componentsJoinedByString:@" / "]);
        if (at[1].integerValue >= (NSInteger)cards.count) return;
        UIAccessibilityCustomAction *action = cards[(NSUInteger)at[1].integerValue].accessibilityCustomActions.firstObject;
        NSLog(@"[harness] card %@ offers %@", value, action.name ?: @"nothing");
        if (action) action.actionHandler(action);
    } else if ([verb isEqualToString:@"dump"]) {
        NSDictionary *all = NSUserDefaults.standardUserDefaults.dictionaryRepresentation;
        for (NSString *key in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            if ([key hasPrefix:@"spotifyglass.accent"] || [key hasPrefix:@"spotifyglass.redesign.accent"] || [key hasPrefix:@"spotifyglass.font"])
                NSLog(@"[harness] stored %@ = %@", key, [all[key] isKindOfClass:NSNumber.class] && [all[key] integerValue] >= 0 ? [NSString stringWithFormat:@"%06lX", (long)[all[key] integerValue]] : all[key]);
        }
        NSLog(@"[harness] in effect: native #%06lX, redesign #%06lX", (long)SGAccentRGB(), (long)SGRAccentRGB());
        // What Fonts.x's launch would get.
        NSLog(@"[harness] the launch finds %@", [SGCustomFontFaces() valueForKey:@"postscriptName"]);
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            NSMutableArray<NSString *> *rows = [NSMutableArray array];
            for (NSInteger row = 0; row < [table numberOfRowsInSection:section]; row++) {
                UITableViewCell *cell = [table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]];
                NSMutableArray<UILabel *> *labels = [NSMutableArray array];
                findViews(cell.accessoryView, UILabel.class, labels);
                UIButton *button = [self buttonAt:[NSString stringWithFormat:@"%ld.%ld", (long)section, (long)row]];
                NSString *reads = button ? [NSString stringWithFormat:@"menu \"%@\" (VoiceOver: %@, %@)", button.configuration.attributedTitle.string, button.accessibilityLabel, button.accessibilityValue]
                                         : labels.firstObject.text;
                NSString *title = [(UIListContentConfiguration *)cell.contentConfiguration text];
                if ([cell isKindOfClass:NSClassFromString(@"SGRAccentCell")]) {
                    findViews(cell.contentView, UIButton.class, (NSMutableArray *)(labels = [NSMutableArray array]));
                    title = @"circles";
                    for (UIButton *circle in (NSArray<UIButton *> *)labels) {
                        if (circle.selected) reads = [NSString stringWithFormat:@"%lu circles, selected %@ %@, %.1f x %.1f pt", (unsigned long)labels.count, circle.accessibilityLabel, circle.accessibilityValue ?: @"", circle.bounds.size.width, circle.bounds.size.height];
                    }
                }
                [rows addObject:[NSString stringWithFormat:@"%@ [%@]", title, reads ?: @""]];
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
