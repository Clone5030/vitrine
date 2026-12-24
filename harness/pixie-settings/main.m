// Opens one page (README.md has the words) and, with `check`, says whether Pixie's rows are drawn as Vitrine's are.
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "VitrineLook.h"

// The types Pixie calls Vitrine's functions with are the ones Vitrine declares.
#define SAME_FUNCTION(result, name, arguments) _Static_assert(__builtin_types_compatible_p(__typeof__(name), result arguments), #name);
#define SAME_NUMBER(name) _Static_assert(__builtin_types_compatible_p(__typeof__(name), const CGFloat), #name);
SAP_VITRINE_FUNCTIONS(SAME_FUNCTION)
SAP_VITRINE_NUMBERS(SAME_NUMBER)

UIViewController *SAPCreateDownloadsSettings(void);
UIViewController *SAPCreateLyricsSettings(void);
UIViewController *SAPCreateOfflineLibrary(UINavigationController *navigation);
@interface SAPOfflineLibraryProgress : NSObject
- (instancetype)initWithTracks:(NSArray<NSDictionary *> *)tracks;
@end
NSArray<NSDictionary *> *SAPOfflineLibraryCachedTracks(void);

static BOOL has(NSString *word) { return [NSProcessInfo.processInfo.arguments containsObject:word]; }

void *HarnessSymbol(void *image, const char *name) { return has(@"alone") ? NULL : dlsym(image, name); }

// Vitrine's own page with the rows of Pixie's main page.
static UIViewController *oursLikePixie(void) {
    UIViewController *(^none)(void) = ^UIViewController * { return nil; };
    SGModRow *(^row)(NSString *, NSString *, NSString *, UIColor *) = ^(NSString *title, NSString *subtitle, NSString *symbol, UIColor *tint) {
        SGModRow *row = SGPageRow(title, none);
        row.subtitle = subtitle;
        return SGWithTile(row, symbol, tint);
    };
    SGModRow *downloads = SGWithTile(SGOptionRow(@"Downloads", @"118 tracks · open in Spotify", @"harness.on"), @"clock.arrow.circlepath", UIColor.systemIndigoColor);
    SGModPage *page = [[SGModPage alloc] initWithTitle:@"Vitrine" intro:nil sections:@[
        SGSection(@"Recommended", @[row(@"Download quality is Normal", @"Tap to switch to High in Spotify settings", @"arrow.up.circle.fill", UIColor.systemGreenColor)]),
        SGSection(@"Offline Backup", @[downloads]),
        SGSection(@"Export", @[SGWithTile(SGOptionRow(@"Use Ogg format", nil, @"harness.off"), @"waveform", UIColor.systemBlueColor),
                               row(@"Downloaded tracks", @"Browse Spotify offline music", @"music.note.list", UIColor.systemGreenColor)]),
        SGSection(@"Troubleshooting", @[row(@"Troubleshooting", @"Quotas, offline devices and logs", @"wrench.and.screwdriver.fill", UIColor.systemGrayColor)]),
    ] footer:nil];
    page.tiles = YES;
    return page;
}

static NSString *color(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [[c resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]] getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"%02X%02X%02X/%.2f", (int)lround(r * 255), (int)lround(g * 255), (int)lround(b * 255), a];
}

// How a row is drawn, without what it says.
static NSString *look(UITableViewCell *cell) {
    UIListContentConfiguration *c = (id)cell.contentConfiguration;
    UISwitch *toggle = [cell.accessoryView isKindOfClass:UISwitch.class] ? (id)cell.accessoryView : nil;
    return [NSString stringWithFormat:@"title %@ %.1f, subtitle %@ %.1f, margins %@, image %@, card %@, separator %.1f, end %@ %@, traits %llx", color(c.textProperties.color), c.textProperties.font.pointSize,
            color(c.secondaryTextProperties.color), c.secondaryTextProperties.font.pointSize, NSStringFromDirectionalEdgeInsets(c.directionalLayoutMargins), NSStringFromCGSize(c.image.size),
            color(cell.backgroundColor), cell.separatorInset.left, cell.accessoryView.class, color(toggle ? toggle.onTintColor : cell.accessoryView.tintColor), cell.accessibilityTraits];
}

static UITableView *tableOf(UIViewController *page) { return ((UITableViewController *)page).tableView; }

static NSArray<UITableViewCell *> *rowsOf(UIViewController *page) {
    NSMutableArray *rows = [NSMutableArray array];
    UITableView *table = tableOf(page);
    for (NSInteger s = 0; s < table.numberOfSections; s++)
        for (NSInteger r = 0; r < [table numberOfRowsInSection:s]; r++)
            [rows addObject:[table.dataSource tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:r inSection:s]]];
    return rows;
}

static void report(UIViewController *page) {
    for (UITableViewCell *cell in rowsOf(page))
        NSLog(@"[row] \"%@\" = \"%@\" traits %llx, %@", cell.accessibilityLabel, cell.accessibilityValue, cell.accessibilityTraits, look(cell));
}

// The rows that both main pages have, by their titles.
static int compare(UIViewController *pixie, UIViewController *ours) {
    NSMutableDictionary<NSString *, NSString *> *looks = [NSMutableDictionary dictionary];
    for (UITableViewCell *cell in rowsOf(ours)) looks[((UIListContentConfiguration *)cell.contentConfiguration).text] = look(cell);
    int same = 0, failed = 0;
    for (UITableViewCell *cell in rowsOf(pixie)) {
        NSString *title = ((UIListContentConfiguration *)cell.contentConfiguration).text, *wanted = looks[title];
        if (!wanted) continue;
        BOOL equal = [look(cell) isEqual:wanted];
        same += equal;
        failed += !equal;
        if (!equal) NSLog(@"[check] FAIL %@\n  Pixie   %@\n  Vitrine %@", title, look(cell), wanted);
    }
    UITableView *a = tableOf(pixie), *b = tableOf(ours);
    BOOL tables = [color(a.backgroundColor) isEqual:color(b.backgroundColor)] && [color(a.separatorColor) isEqual:color(b.separatorColor)] && a.sectionHeaderTopPadding == b.sectionHeaderTopPadding;
    if (!tables) NSLog(@"[check] FAIL the tables differ");
    NSLog(@"[check] %d rows alike, %d differ, tables %@", same, failed, tables ? @"alike" : @"differ");
    return failed || !tables || same < 4;
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    SGSetEnabled(SGKeyRedesign, has(@"redesign"));
    [defaults setBool:YES forKey:@"harness.on"];
    if (has(@"restart")) {
        SGRestartWillChange(@"harness.restart", ^id { return @([defaults boolForKey:@"harness.changed"]); });
        [defaults setBool:![defaults boolForKey:@"harness.changed"] forKey:@"harness.changed"];
    }
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    if (has(@"rtl")) UIView.appearance.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:oursLikePixie()];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self open:nav]; });
    return YES;
}

- (void)open:(UINavigationController *)nav {
    UIViewController *page = nil;
    if (has(@"pixie")) page = SAPCreateDownloadsSettings();
    if (has(@"lyrics")) page = SAPCreateLyricsSettings();
    if (has(@"library")) page = SAPCreateOfflineLibrary(nav);
    NSDictionary *classes = @{@"status": @"SAPDetailsSettings", @"devices": @"SAPOfflineDevicesSettings", @"trouble": @"SAPTroubleshootingSettings"};
    for (NSString *word in classes) if (has(word)) page = [NSClassFromString(classes[word]) new];
    if (page) [nav pushViewController:page animated:NO];
    else page = nav.topViewController;
    if (has(@"library") && has(@"progress")) {
        id state = [page valueForKey:@"state"];
        [state setValue:[[SAPOfflineLibraryProgress alloc] initWithTracks:SAPOfflineLibraryCachedTracks()] forKey:@"progressModel"];
        [state setValue:[NSProgress progressWithTotalUnitCount:12] forKey:@"exportProgress"];
        [UIApplication.sharedApplication sendAction:NSSelectorFromString(@"refreshProgress") to:state from:nil forEvent:nil];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UITableView *table = tableOf(page);
        if (has(@"select")) [UIApplication.sharedApplication sendAction:NSSelectorFromString(@"toggleSelection") to:page from:nil forEvent:nil];
        if (has(@"bottom")) [table scrollRectToVisible:CGRectMake(0, table.contentSize.height - 1, 1, 1) animated:NO];
        if (has(@"ask")) {
            UISwitch *off = [UISwitch new];
            [UIApplication.sharedApplication sendAction:NSSelectorFromString(@"backupChanged:") to:page from:off forEvent:nil];
        }
        if (has(@"rows")) report(page);
        if (has(@"check")) exit(compare(page, nav.viewControllers.firstObject));
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ NSLog(@"[ready]"); });
    });
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
