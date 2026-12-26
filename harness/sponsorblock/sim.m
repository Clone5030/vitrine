// The segment editor as the player opens it, driven through its own table, with stand-ins for Spotify's player and
// the rest of the tweak, and mock.py on 127.0.0.1 as the server. Prints a line for each check, then quits.
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/SponsorBlock/SGSponsorBlock.h"
#import "Shared/SponsorBlock/SGSponsorBlockAPI.h"
#import "Shared/SponsorBlock/SGSponsorBlockContribute.h"
#import "Shared/SponsorBlock/SGSponsorBlockEditor.h"
#import "Shared/SponsorBlock/SGSponsorBlockOverlay.h"
#import "Shared/SponsorBlock/SGSponsorBlockSkipper.h"

static NSString *server;

#pragma mark - stand-ins

static NSString *playing;   // nil: an ad
UIColor *SGAccentMark(void) { return UIColor.systemGreenColor; }

@implementation SGSponsorBlockSkipper
+ (instancetype)sharedSkipper { static SGSponsorBlockSkipper *one; if (!one) one = [self new]; return one; }
- (NSString *)currentEpisodeID { return playing; }
- (double)episodeDuration { return 600; }
- (void)start {}
- (void)playerStateDidChange:(SPTPlayerState *)state {}
@end

@interface FakeState : NSObject
@property (nonatomic) BOOL isPaused;
@property (nonatomic) double position, positionAsOfTimestamp;
@property (nonatomic) id track;
@end
@implementation FakeState
@end

static FakeState *state;
SPTPlayerState *SGPlayerState(void) { return (id)state; }
id SGPlayer(void) { return nil; }

@implementation SGSponsorBlockOverlay
+ (void)refreshAll {}
@end

void SGSponsorBlockReload(void) { [SGSponsorBlockAPI forgetCachedSegments]; }
void SGSponsorBlockSeek(double seconds) {}
NSArray<NSString *> *SGSponsorBlockAllCategories(void) { return @[@"sponsor", @"selfpromo", @"intro"]; }
UIColor *SGSponsorBlockCategoryColor(NSString *category) { return UIColor.systemGreenColor; }
NSString *SGSponsorBlockCategoryDisplayName(NSString *category) { return category; }

NSString *SGL(NSString *english) { return english; }
BOOL SGFlag(NSString *key, BOOL fallback) { return YES; }
NSInteger SGInt(NSString *key, NSInteger fallback) { return fallback; }
NSString *SGString(NSString *key) { return [NSUserDefaults.standardUserDefaults stringForKey:key]; }
void SGPrefsChanged(void) {}
void SGPrefsWriteUnmemoized(void (^write)(void)) { write(); }
UIColor *SGGreen(void) { return UIColor.systemGreenColor; }
BOOL SGAccessibilityTextSize(void) { return UIContentSizeCategoryIsAccessibilityCategory(UIApplication.sharedApplication.preferredContentSizeCategory); }
UIViewController *SGTopController(void) {
    UIViewController *top = UIApplication.sharedApplication.delegate.window.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
    return top;
}
void SGPresentDark(UIViewController *controller) {}
void SGPresentAfterMenu(UIViewController *controller) { [SGTopController() presentViewController:controller animated:YES completion:nil]; }

// The notice the editor finds by name; its last title is kept for the checks.
static NSString *noticed;
@interface SGAlbumQueueNotice : NSObject
+ (void)showIn:(UIWindow *)window title:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol;
@end
@implementation SGAlbumQueueNotice
+ (void)showIn:(UIWindow *)window title:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol { noticed = title; }
@end

#pragma mark - driving

static int failures;
static void check(BOOL passed, NSString *what) {
    failures += !passed;
    printf("%s %s\n", passed ? "ok  " : "FAIL", what.UTF8String);
    fflush(stdout);
}

static void wait_(double seconds) {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static id findView(UIView *root, BOOL (^is)(UIView *)) {
    if (is(root)) return root;
    for (UIView *sub in root.subviews) {
        id found = findView(sub, is);
        if (found) return found;
    }
    return nil;
}

static NSString *cellText(UITableViewCell *cell) {
    UIListContentConfiguration *content = (id)cell.contentConfiguration;
    return [NSString stringWithFormat:@"%@|%@", content.text, content.secondaryText ?: @""];
}

static UINavigationController *sheet(void) {
    UIViewController *top = UIApplication.sharedApplication.delegate.window.rootViewController.presentedViewController;
    return [top isKindOfClass:UINavigationController.class] ? (id)top : nil;
}

static UITableViewController *editor(void) { return sheet().viewControllers.firstObject; }

static void closeAll(void) {
    UIViewController *root = UIApplication.sharedApplication.delegate.window.rootViewController;
    if (root.presentedViewController) [root dismissViewControllerAnimated:NO completion:nil];
    wait_(1);
}

static void openEditor(NSString *episode) {
    closeAll();
    playing = episode;
    SGSponsorBlockShowContribute();
    wait_(1);
    sheet().sheetPresentationController.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierLarge;
    wait_(1.5);
}

static void storeDraft(NSString *episode, NSString *category, double start, double end) {
    SGSponsorBlockDraft *draft = [SGSponsorBlockDraft new];
    draft.category = category;
    draft.start = start;
    draft.end = end;
    SGSponsorBlockSaveDraft(draft, episode);
}

static void tap(UITableViewController *page, NSInteger section, NSInteger row) {
    [page tableView:page.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]];
}

// The draft section's row that reads `title`.
static void tapDraftRow(NSString *title) {
    UITableViewController *page = editor();
    for (NSInteger row = 0; row < [page.tableView numberOfRowsInSection:1]; row++) {
        UITableViewCell *cell = [page tableView:page.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:1]];
        if ([cellText(cell) hasPrefix:title]) return tap(page, 1, row);
    }
    check(NO, [@"no row " stringByAppendingString:title]);
}

// The Now button on the Start row as it is on screen.
static UIButton *nowButton(void) {
    UITableViewCell *cell = [editor().tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
    return findView(cell.accessoryView, ^BOOL(UIView *view) { return [view isKindOfClass:UIButton.class]; });
}

static NSDictionary *mockLast(void) {
    NSData *data = [NSData dataWithContentsOfURL:[NSURL URLWithString:[server stringByAppendingString:@"/_last"]]];
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}

// Review and submit, then Submit publicly on the page it pushes. Returns that page.
static UITableViewController *submit(void) {
    tapDraftRow(@"Review and submit");
    wait_(1);
    UITableViewController *confirm = (id)sheet().topViewController;
    tap(confirm, 1, 0);
    return confirm;
}

static NSString *alertTitle(void) {
    UIViewController *top = SGTopController();
    return [top isKindOfClass:UIAlertController.class] ? top.title : @"none";
}

static BOOL held(UITableViewController *confirm) {
    return confirm.navigationItem.hidesBackButton && sheet().modalInPresentation && !sheet().interactivePopGestureRecognizer.enabled;
}

#pragma mark - the checks

static void checkNotLive(void) {
    storeDraft(@"ep", @"sponsor", 10, 20);
    state.position = 50;
    openEditor(@"ep");
    UIButton *now = nowButton();
    check(now.enabled, @"Now is on while the episode plays");
    for (NSString *other in @[@"", @"another"]) {
        playing = other.length ? other : nil;
        wait_(0.6);
        check(!nowButton().enabled, other.length ? @"Now is off during another episode" : @"Now is off during an ad");
        // The button as it was drawn before the change, tapped before the table caught up.
        [now sendActionsForControlEvents:UIControlEventTouchUpInside];
        check(SGSponsorBlockDrafts(@"ep").firstObject.start == 10, @"and marks nothing");
        playing = @"ep";
        wait_(0.6);
        check(nowButton().enabled, @"Now is on again with the episode back");
    }
}

static void checkSending(void) {
    storeDraft(@"slow-ep", @"sponsor", 10, 20);
    storeDraft(@"slow-ep", @"intro", 30, 40);
    openEditor(@"slow-ep");
    NSInteger before = [mockLast()[@"count"] integerValue];
    UITableViewController *confirm = submit();
    check(held(confirm), @"while sending: no back button, back swipe or swipe down");
    // Left all the same, and a second page opened on the other draft.
    [sheet() popViewControllerAnimated:NO];
    wait_(0.3);
    tap(editor(), 2, 0);
    wait_(0.3);
    submit();
    wait_(0.3);
    [sheet() popViewControllerAnimated:NO];
    wait_(4);
    check([mockLast()[@"count"] integerValue] == before + 1, @"a second page sends nothing while the first is open");
    check(!sheet().modalInPresentation && sheet().interactivePopGestureRecognizer.enabled, @"the sheet is free again");
    UITableViewController *page = editor();
    check([page.tableView numberOfRowsInSection:2] == 0, @"the open editor dropped the sent draft");
    @try {
        for (NSInteger row = 0; row < [page.tableView numberOfRowsInSection:2]; row++) {
            [page tableView:page.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:2]];
        }
        check(YES, @"and every draft row can still be drawn");
    } @catch (NSException *exception) {
        check(NO, [@"drawing the draft rows threw " stringByAppendingString:exception.name]);
    }
}

static void checkOutcomes(void) {
    for (NSArray *outcome in @[@[@"refuse-409", @"Submission Refused"], @[@"drop-ep", @"Submission Not Confirmed"]]) {
        storeDraft(outcome[0], @"sponsor", 10, 20);
        openEditor(outcome[0]);
        submit();
        wait_(2);
        check([alertTitle() isEqualToString:outcome[1]], [NSString stringWithFormat:@"%@ says \"%@\" (%@)", outcome[0], outcome[1], alertTitle()]);
        check(!sheet().modalInPresentation && sheet().interactivePopGestureRecognizer.enabled, @"and the sheet is free again");
        check(SGSponsorBlockDrafts(outcome[0]).count == 1, @"and the draft stays");
    }
}

// Run with -UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL to see the clock row grow.
static void checkAccessibility(void) {
    openEditor(@"ep");
    UILabel *clock = findView(editor().tableView.tableHeaderView, ^BOOL(UIView *view) { return [view isKindOfClass:UILabel.class]; });
    check(clock.bounds.size.height >= floor(clock.font.lineHeight),
          [NSString stringWithFormat:@"the clock is not cut: %.0f pt for %.0f pt type", clock.bounds.size.height, clock.font.lineHeight]);
    for (NSArray *wanted in @[@[@2, @"Category"], @[@3, @"Action"]]) {
        NSIndexPath *path = [NSIndexPath indexPathForRow:[wanted[0] integerValue] inSection:1];
        UIButton *button = (id)[editor() tableView:editor().tableView cellForRowAtIndexPath:path].accessoryView;
        check([button.accessibilityLabel isEqualToString:wanted[1]] && button.accessibilityValue.length,
              [NSString stringWithFormat:@"the %@ button is named: %@, %@", wanted[1], button.accessibilityLabel, button.accessibilityValue]);
    }
}

static void checkActions(void) {
    openEditor(@"ep");
    NSMutableArray *rows = [NSMutableArray array];
    UITableViewController *page = editor();
    for (NSInteger row = 0; row < [page.tableView numberOfRowsInSection:3]; row++) {
        [rows addObject:cellText([page tableView:page.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:3]])];
    }
    NSString *all = [rows componentsJoinedByString:@"; "];
    check(rows.count == 4 && [all containsString:@"Mute · "] && [all containsString:@"Whole episode"] && [all containsString:@"Skip · "],
          [NSString stringWithFormat:@"the editor lists every kind: %@", all]);

    // The fetch the skipper and the player's bar use, by whichever signature this code has.
    __block NSArray<SGSponsorBlockSegment *> *fetched = nil;
    [SGSponsorBlockAPI forgetCachedSegments];
    void (^done)(NSArray *, NSError *) = ^(NSArray *segments, NSError *error) { fetched = segments; };
    SEL with = NSSelectorFromString(@"fetchSegmentsForEpisode:categories:actionTypes:completion:");
    BOOL typed = [SGSponsorBlockAPI respondsToSelector:with];
    SEL selector = typed ? with : NSSelectorFromString(@"fetchSegmentsForEpisode:categories:completion:");
    NSInvocation *call = [NSInvocation invocationWithMethodSignature:[SGSponsorBlockAPI methodSignatureForSelector:selector]];
    call.selector = selector;
    NSString *episode = @"ep";
    NSArray *categories = SGSponsorBlockAllCategories(), *types = nil;
    [call setArgument:&episode atIndex:2];
    [call setArgument:&categories atIndex:3];
    if (typed) [call setArgument:&types atIndex:4];
    [call setArgument:&done atIndex:typed ? 5 : 4];
    [call invokeWithTarget:SGSponsorBlockAPI.class];
    wait_(1);
    check(fetched.count == 2 && [[fetched valueForKey:@"actionType"] isEqualToArray:@[@"skip", @"skip"]], @"the skipper's fetch still gets skip segments only");
}

static NSArray<NSString *> *listed(void) {
    NSMutableArray *rows = [NSMutableArray array];
    UITableViewController *page = editor();
    for (NSInteger row = 0; row < [page.tableView numberOfRowsInSection:3]; row++) {
        [rows addObject:cellText([page tableView:page.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:3]])];
    }
    return rows;
}

// The submitted segment's row that holds `text` votes it wrong from its menu.
static void voteWrong(NSString *text) {
    UITableViewController *page = editor();
    for (NSInteger row = 0; row < (NSInteger)listed().count; row++) {
        if (![listed()[row] containsString:text]) continue;
        UITableViewCell *cell = [page tableView:page.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:3]];
        UIButton *button = findView(cell, ^BOOL(UIView *view) { return [view isKindOfClass:UIButton.class]; });
        for (UIAction *action in button.menu.children) {
            if (![action.title isEqualToString:@"This segment is wrong"]) continue;
            UIControl *host = [UIControl new];
            [host addAction:action forControlEvents:UIControlEventPrimaryActionTriggered];
            [host sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
        }
        wait_(2);
        return;
    }
    check(NO, [@"no segment " stringByAppendingString:text]);
}

static void checkVotes(void) {
    openEditor(@"ep");
    NSUInteger before = listed().count;
    voteWrong(@"Mute · ");
    check([alertTitle() isEqualToString:@"Vote Not Confirmed"], [NSString stringWithFormat:@"a vote with no answer says \"Vote Not Confirmed\" (%@)", alertTitle()]);
    check(listed().count == before, @"and the list is as it was");
    openEditor(@"ep");
    noticed = nil;
    voteWrong(@"Skip · ");
    check([noticed isEqualToString:@"Vote sent"], [NSString stringWithFormat:@"a vote says \"Vote sent\" in a notice (%@)", noticed]);
    check(listed().count == before - 1, @"and the open editor lists what the server has now");
}

static void checkID(void) {
    NSString *plus = @"abcdefghij+klmnopqrstuvwxyz123456";
    check(SGSponsorBlockSetUserID(plus, server), @"a pasted ID is kept");
    check(![NSUserDefaults.standardUserDefaults.dictionaryRepresentation.description containsString:plus], @"and not in the preferences");
    check([SGSponsorBlockUserID(server) isEqualToString:plus], @"and read back");
    SGSponsorBlockResetUserID(server);
    check(SGSponsorBlockUserID(server) == nil, @"Reset ID removes it");
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [UIViewController new];
    [self.window makeKeyAndVisible];
    // A timer, so the checks may spin the run loop.
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:NO block:^(NSTimer *timer) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
        [defaults setObject:server forKey:SGKeySponsorBlockServerURL];
        state = [FakeState new];
        if ([NSProcessInfo.processInfo.arguments containsObject:@"show"]) {
            storeDraft(@"ep", @"Unpaid/Self Promotion", 60, 90);
            openEditor(@"ep");
            wait_(1);
            editor().tableView.contentOffset = CGPointMake(0, 600);   // the draft's rows
            return;
        }
        checkID();
        checkNotLive();
        checkAccessibility();
        checkActions();
        checkOutcomes();
        checkSending();
        checkVotes();
        SGSponsorBlockResetUserID(server);   // nothing left in the simulator's Keychain
        printf(failures ? "%d failed\n" : "all passed\n", failures);
        fflush(stdout);
        exit(failures != 0);
    }];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        server = argc > 1 ? @(argv[1]) : @"";
        if (![server hasPrefix:@"http://127.0.0.1:"]) return 2;
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
