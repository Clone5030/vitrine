// Redesigned/ContextMenu/ContextMenu.x and Redesigned/Player/PlayerMenu.m run for real against a mock of
// Spotify's player ⋯ and its context menu sheet (its class name, a table of rows that are Encore-style ListRow
// controls and no didSelect, as on the phone), and the system menu checked as it comes up.
//
//     THEOS=$HOME/theos ./build.sh && xcrun simctl install <udid> build/SystemMenuHarness.app
//     xcrun simctl launch --console-pty <udid> com.vitrine.systemmenuharness <scenario>
//
// The ⋯ is the mod's own pull-down button over Spotify's ⋯, and a tap on it is a finger's touch (../tabbar/touch.m),
// down and up, at its middle: UIKit opens the button's menu on the touch down. (Tapped with -performPrimaryAction
// before, the harness missed that a finger's touch on a button holding no menu yet opened nothing, 2026-10-06.)
// Every scenario taps at 1 s and prints PASS or FAIL lines, then `done` (README.md lists them). A pick or a
// submenu is opened the way a finger on the menu does it, through the menu view's own selection
// (_UIContextMenuView's _handleSelectionForElement:, the harness's only private call).
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "Headers/SPTPlayer.h"
#import "Redesigned/ContextMenu/ContextMenu.h"
#import "Redesigned/Player/Player.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Player/PodcastChapters.h"
#import "Shared/Player/SleepTimer.h"
#import "Shared/Sing/Sing.h"

// The album footer is exercised by harness/album-queue and the Spotify simulator test. These
// player-menu fixtures do not provide an album page or the shared album footer.
void SGAlbumQueueInstall(UIViewController *menu) {}
void SGBatchTranslationInstall(UIViewController *menu) {}
void SGSongBlockInstall(UIViewController *menu) {}
void SGStatsMenuInstall(UIViewController *menu) {}
BOOL SGIsAlertController(UIViewController *controller) { return [controller isKindOfClass:UIAlertController.class]; }
void SGPlayerStylePanel(UIView *content) {}

// touch.m: a finger's touches, through UIKit's own recognizers.
extern void SGHarnessTap(UIWindow *window, CGPoint point);

static NSString *scenario(void) {
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    return arguments.count > 1 ? arguments.lastObject : @"rows";
}

static BOOL is(NSString *run) {
    return [scenario() isEqualToString:run];
}

static void check(BOOL ok, NSString *what) {
    NSLog(@"[harness] %@ %@", ok ? @"PASS" : @"FAIL", what);
}

static void after(NSTimeInterval seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

// Runs `then` once `condition` holds, or after `limit` seconds whether or not it does; looks every 10 ms.
static void waitFor(BOOL (^condition)(void), NSTimeInterval limit, dispatch_block_t then) {
    if (condition() || limit <= 0) {
        then();
        return;
    }
    after(0.01, ^{ waitFor(condition, limit - 0.01, then); });
}

#pragma mark - what the menu's code calls

static double sg_speed = 1;
static float sg_pitch, sg_reverb;
static BOOL sg_follows = YES;
extern NSUInteger sg_customized;   // stubs.m
extern BOOL sg_singOn;             // stubs.m, and Karaoke's state
extern SGSingState sg_singState;
double SGPlayerSpeed(void) { return sg_speed; }
BOOL SGPlayerSpeedAllowed(void) { return YES; }
void SGSetPlayerSpeed(double speed) { sg_speed = speed; NSLog(@"[harness] speed %.2f", speed); }
void SGPlayerShowSpeedPitchPanel(UIView *from) { NSLog(@"[harness] speed and pitch panel requested"); }
float SGPlayerPitch(void) { return sg_pitch; }
void SGSetPlayerPitch(float semitones) { sg_pitch = semitones; NSLog(@"[harness] pitch %.0f", semitones); }
BOOL SGPlayerPitchAvailable(void) { return YES; }
BOOL SGPlayerPitchFollowsSpeed(void) { return sg_follows; }
void SGSetPlayerPitchFollowsSpeed(BOOL follows) { sg_follows = follows; }
float SGPlayerReverb(void) { return sg_reverb; }
void SGPlayerSetReverb(float amount) { sg_reverb = amount; }
static NSUInteger sg_marked;
void SGPlayerMenuMarkPlayers(void) { sg_marked++; }
// Lyrics Source (LyricsSources.m, LyricsPick.m): every source off, so the menu offers no Lyrics Source, and the
// rest is never asked.
NSString *SGKaraokePlayingTrack(void) { return @"harness"; }
BOOL SGLyricsEnabled(void) { return NO; }
NSArray<NSString *> *SGLyricsOrder(void) { return @[]; }
SGLyricsProvider *SGLyricsProviderFor(NSString *key) { return nil; }
NSString *SGLyricsCreditFor(NSString *trackID) { return nil; }
// The lyrics source picker's offers and timing (PlayerMenu.m's Lyrics Source row), and its panel: none here.
SGKaraokeTiming SGKaraokeLinesTiming(NSArray<SGKaraokeLine *> *lines) { return SGKaraokeTimingNone; }
// Lyrics Timing (PlayerMenu.m): no lines, so the menu offers no Lyrics Timing.
NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *trackID) { return nil; }
NSInteger SGLyricsTrackOffsetMs(NSString *trackID) { return 0; }
void SGLyricsSetTrackOffsetMs(NSString *trackID, NSInteger ms) {}
BOOL SGLyricsIsAnotherSong(NSString *trackID, SGLyricsResult *result) { return NO; }
void SGLyricsAskOffers(NSString *trackID) {}
NSDictionary<NSString *, NSString *> *SGLyricsOffersUnanswered(NSString *trackID) { return @{}; }
NSNotificationName const SGLyricsOffersDidChangeNotification = @"SGLyricsOffersDidChangeNotification";
int sg_karaokePanels;
void SGPresentPopover(UIViewController *panel, UIView *from) { sg_karaokePanels += [panel.title isEqualToString:@"Karaoke"]; NSLog(@"[harness] popover %@", NSStringFromClass(panel.class)); }
NSString *SGLyricsChosenSource(NSString *trackID) { return nil; }
NSDictionary<NSString *, SGLyricsResult *> *SGLyricsOffersSoFar(NSString *trackID, NSArray<NSString *> **asking) { return @{}; }
void SGLyricsChooseSource(NSString *trackID, NSString *key) {}
void SGLyricsChooseAutomatic(NSString *trackID) {}
// An episode playing in the chapter scenarios, whose chapters are asked for as the menu opens; nothing otherwise.
static NSString *const kEpisode = @"spotify:episode:harness";
static BOOL chapterRun(void) { return is(@"chapters") || is(@"nochapters"); }
@interface SGHarnessTrack : NSObject
@property (nonatomic, readonly) NSString *URI, *trackTitle;
@end
@implementation SGHarnessTrack
- (NSString *)URI { return kEpisode; }
- (NSString *)trackTitle { return nil; }
@end
@interface SGHarnessState : NSObject
@property (nonatomic, readonly) SGHarnessTrack *track;
@property (nonatomic, readonly) NSString *contextURI;
@property (nonatomic, readonly) BOOL isPaused;
@property (nonatomic, readonly) double position;
@end
@implementation SGHarnessState
- (SGHarnessTrack *)track { return [SGHarnessTrack new]; }
- (NSString *)contextURI { return @"spotify:show:harness"; }
- (BOOL)isPaused { return NO; }
- (double)position { return 10; }
@end

// The player of `modes`: it keeps shuffle and repeat, says what Spotify refuses, and writes down each command it takes.
@interface SGHarnessModes : NSObject
@property (nonatomic, copy) NSString *URI, *trackTitle, *contextURI;
@property (nonatomic, readonly) BOOL shufflingContext, repeatingContext, repeatingTrack;
@property (nonatomic, copy) NSSet<NSString *> *disallowTogglingShuffleReasons, *disallowTogglingRepeatContextReasons, *disallowTogglingRepeatTrackReasons;
@property (nonatomic, strong) NSMutableArray<NSString *> *told;
@end
@implementation SGHarnessModes
// The state, its track, its options and its restrictions in one object.
- (id)state { return self; }
- (id)track { return self; }
- (id)options { return self; }
- (id)restrictions { return self; }
- (BOOL)isPaused { return NO; }
- (double)position { return 10; }
- (id)setShufflingContext:(BOOL)on { _shufflingContext = on; [self.told addObject:on ? @"shuffle on" : @"shuffle off"]; return nil; }
- (id)setRepeatingContext:(BOOL)on { _repeatingContext = on; [self.told addObject:on ? @"context on" : @"context off"]; return nil; }
- (id)setRepeatingTrack:(BOOL)on { _repeatingTrack = on; [self.told addObject:on ? @"track on" : @"track off"]; return nil; }
@end
static SGHarnessModes *sg_modes;
static BOOL sg_modesDJ;   // the ⋯ is the one of Spotify's DJ
NSString *const SGDJMark = @"spotify:internal:vitrine-dj:";
SPTPlayerState *SGPlayerState(void) { return sg_modes ? (id)sg_modes : chapterRun() ? (id)[SGHarnessState new] : nil; }
id SGPlayer(void) { return sg_modes; }
id SGKaraokePlayer(void) { return nil; }
NSInteger SGKaraokePositionMs(void) { return -1; }
NSString *SGURIString(id uri) { return chapterRun() || sg_modes ? uri : nil; }

NSNotificationName const SGPodcastChaptersDidLoadNotification = @"SGPodcastChaptersDidLoadNotification";
@implementation SGPodcastChapter
@end
static BOOL sg_chaptersIn, sg_chaptersFailed;
static NSUInteger sg_chaptersAsked;
NSArray<SGPodcastChapter *> *SGPodcastChaptersForURI(NSString *episode) { return sg_chaptersIn ? @[[SGPodcastChapter new]] : nil; }
BOOL SGPodcastChaptersFailedForURI(NSString *episode) { return sg_chaptersFailed; }
SGPodcastChapter *SGPodcastChapterAt(SPTPlayerState *state, NSInteger ms) { return sg_chaptersIn ? [SGPodcastChapter new] : nil; }
void SGPodcastChaptersPrefetch(NSString *episode) {
    if (sg_chaptersAsked++) return;
    after(3, ^{
        if (is(@"chapters")) sg_chaptersIn = YES;
        else sg_chaptersFailed = YES;
        // Another string of the same episode, as the player gives.
        [NSNotificationCenter.defaultCenter postNotificationName:SGPodcastChaptersDidLoadNotification object:[kEpisode mutableCopy]];
    });
}
static SGSleepTimerMode sg_timerSet;
SGSleepTimerMode SGSleepTimerCurrentMode(void) { return sg_timerSet; }
NSDate *SGSleepTimerEnd(void) { return nil; }
void SGSetSleepTimer(SGSleepTimerMode mode, NSTimeInterval seconds) { sg_timerSet = mode; }
void SGSleepTimerNoteNativeCleared(void) {}
UIView *SGRPinnedMoreRecentButton(void) { return nil; }
void SGRPinnedMoreSpend(void) {}
@class SGRMirrorButton;
void (*SGRPinnedMoreHook)(SGRMirrorButton *button);
void SGRPinnedMoreNoteTap(UIView *button) {}

// Every action and submenu the menu makes, by its title, so the harness can pick or open one.
static NSMutableDictionary<NSString *, UIMenuElement *> *sg_elements;
static IMP sg_actionWithTitle, sg_menuWithTitle;
static UIAction *recordAction(id self, SEL _cmd, NSString *title, UIImage *image, NSString *identifier, UIActionHandler handler) {
    UIAction *action = ((UIAction *(*)(id, SEL, NSString *, UIImage *, NSString *, UIActionHandler))sg_actionWithTitle)(self, _cmd, title, image, identifier, handler);
    if (title) sg_elements[title] = action;
    return action;
}
static UIMenu *recordMenu(id self, SEL _cmd, NSString *title, UIImage *image, NSString *identifier, UIMenuOptions options, NSArray *children) {
    UIMenu *menu = ((UIMenu *(*)(id, SEL, NSString *, UIImage *, NSString *, UIMenuOptions, NSArray *))sg_menuWithTitle)(self, _cmd, title, image, identifier, options, children);
    if (title.length) sg_elements[title] = menu;
    return menu;
}

#pragma mark - Spotify's sheet

// Spotify's switch for lyrics in the player (`lyrics`): its row has another title and item number in each state.
static BOOL sg_lyricsOff;

// The rows of 9.1.78's player sheet, with their item numbers; Sleep timer last, below what the sheet shows.
static NSArray<NSArray<NSString *> *> *spotifyRows(void) {
    if (is(@"podcast")) return @[@[@"text.badge.plus", @"Add to queue", @"11"], @[@"square.stack", @"Go to show", @"40"], @[@"square.and.arrow.up", @"Share", @"9"]];
    NSMutableArray *rows = [@[@[@"plus.circle", @"Add to playlist", @"19"], @[@"text.badge.plus", @"Add to queue", @"11"],
                              @[@"square.and.arrow.up", @"Share", @"9"], @[@"dot.radiowaves.left.and.right", @"Go to radio", @"10"],
                              @[@"quote.bubble", @"Lyrics", @"30"]] mutableCopy];
    // Spotify's words for its two rows are another language's here, and one artist's row another's than several artists': the
    // mod may know them by their numbers alone (36 and 38 on 9.1.90 and 9.2.10).
    if (!is(@"gotonone")) {
        [rows addObject:@[@"square.stack", @"Zum Album", @"36"]];
        [rows addObject:@[@"music.mic", is(@"gotoartists") ? @"Zu den Künstlern" : @"Zum Künstler", @"38"]];
    }
    if (is(@"lyrics")) [rows insertObject:sg_lyricsOff ? @[@"quote.bubble", @"Lyrics • Off", @"28"] : @[@"quote.bubble", @"Lyrics • On", @"29"] atIndex:0];
    for (int i = 0; i < 9; i++) [rows addObject:@[@"circle", [NSString stringWithFormat:@"Row %d", i + 1], [NSString stringWithFormat:@"%d", 60 + i]]];
    // The DJ's Voice language: a row the mod does not know opens a page (item 0, as on the phone).
    if (is(@"pagepopup")) [rows addObject:@[@"globe", @"Voice language", @"0"]];
    if (is(@"credits") || is(@"creditslate")) [rows addObject:@[@"music.mic", @"View song credits", @"0"]];
    [rows addObject:@[@"moon", @"Sleep timer", @"51"]];
    return rows;
}

static NSString *sg_selected;
static NSUInteger sg_spotifyTaps;
// The sheet waits for the harness to give it its rows (sg_rowsAfter seconds after it loads, or never).
static BOOL sg_rowsHeld, sg_rowsNever;
static NSTimeInterval sg_rowsAfter;

// A row of the mod's own in the sheet's header, as Redesigned/Playlist/PlaylistMenu.x puts Sort there.
@interface SGHarnessSortRow : UIControl
@end
@implementation SGHarnessSortRow
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    UIImageView *glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.up.arrow.down"]];
    glyph.frame = CGRectMake(16, 16, 24, 24);
    [self addSubview:glyph];
    self.accessibilityLabel = @"Sort";
    [self addTarget:self action:@selector(fired) forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (void)fired {
    UIViewController *sheet = nil;
    for (UIResponder *responder = self; responder && !sheet; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UINavigationController.class]) sheet = (UIViewController *)responder;
    }
    sg_selected = @"Sort";
    [sheet.presentingViewController dismissViewControllerAnimated:YES completion:^{ NSLog(@"[harness] sort fired"); }];
}
@end

// Spotify's row: an Encore ListRow, a control whose identifier is the item number, acting on touch up inside.
@interface SGHarnessListRow : UIControl
@property (nonatomic, copy) NSString *title;
@end
@implementation SGHarnessListRow
@end

// Encore's icon, as the checkmark at the end of a page's picked row.
@interface SGHarnessIconView : UIView
@end
@implementation SGHarnessIconView
@end

// A page a row pushes inside the sheet, as Voice language's (Endless_DJSettingsLanguagePageImpl): a heading and Encore
// list rows in a stack, no table, the picked one with a checkmark at its end. A row picked does nothing to the sheet.
@interface SGHarnessOptionsPage : UIViewController
@property (nonatomic, copy) NSString *heading;
@property (nonatomic, copy) NSArray<NSString *> *options;
@end
@implementation SGHarnessOptionsPage
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.heading;
    self.view.backgroundColor = UIColor.darkGrayColor;
    UILabel *heading = [[UILabel alloc] initWithFrame:CGRectMake(44, 11, 300, 22)];
    heading.text = self.heading;
    heading.accessibilityIdentifier = @"Components.UI.ContextMenuHeading.Label";
    [self.view addSubview:heading];
    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectMake(0, 52, 390, 56 * self.options.count)];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.distribution = UIStackViewDistributionFillEqually;
    [self.view addSubview:stack];
    [self.options enumerateObjectsUsingBlock:^(NSString *option, NSUInteger index, BOOL *stop) {
        SGHarnessListRow *row = [[SGHarnessListRow alloc] initWithFrame:CGRectMake(0, 0, 390, 56)];
        row.accessibilityIdentifier = @"Encore.ListRow";
        row.title = option;
        [row addTarget:self action:@selector(picked:) forControlEvents:UIControlEventTouchUpInside];
        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(12, 17, 300, 22)];
        label.text = option;
        [row addSubview:label];
        if (index == 0) [row addSubview:[[SGHarnessIconView alloc] initWithFrame:CGRectMake(354, 20, 16, 16)]];
        [stack addArrangedSubview:row];
    }];
}
- (void)picked:(SGHarnessListRow *)row {
    sg_selected = row.title;
    NSLog(@"[harness] picked %@ on the %@ page", row.title, self.heading);
}
@end

// A sheet of a row's own that is no menu (song credits). Taken down once, it shows nothing from then on, as Spotify's.
@interface SGHarnessCredits : UIViewController
@property (nonatomic, strong) UILabel *names;
@end
@implementation SGHarnessCredits
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.darkGrayColor;
    self.names = [[UILabel alloc] initWithFrame:CGRectMake(24, 24, 300, 22)];
    self.names.text = @"Performed by";
    [self.view addSubview:self.names];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [self.names removeFromSuperview];
}
@end

@class SGHarnessPlayer;
static SGHarnessPlayer *sg_player;

// The songs of an album (`song`, `songquick`, `songnever`): Encore's list row with Spotify's ⋯ in it, both under Spotify's
// class names, which the mod's button goes over with no call from the page.
static BOOL songRun(void) { return is(@"song") || is(@"songquick") || is(@"songnever") || is(@"songdouble"); }
@interface _TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow : UIControl
@end
@implementation _TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow
@end
@interface _TtC19LegacyUI_ECMCoreKitP33_7AC6ABDB5A3E514EA5239D6986C3C90912EncoreButton : UIButton
@end
@implementation _TtC19LegacyUI_ECMCoreKitP33_7AC6ABDB5A3E514EA5239D6986C3C90912EncoreButton
@end

@interface _TtC24ContextMenu_InternalImpl25ContextMenuViewController : UIViewController <UITableViewDataSource>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic) BOOL loaded, sleepOptions;
- (void)giveRows;
@end

// Spotify's own transitioning delegate under its class name, which makes its sheets popovers in a wide window (`popover`),
// here on a phone too.
@interface _TtC22NavigationUI_SheetImpl20TransitionController : NSObject <UIViewControllerTransitioningDelegate, UIPopoverPresentationControllerDelegate>
@property (nonatomic, weak) UIView *more;
@end
@implementation _TtC22NavigationUI_SheetImpl20TransitionController
- (UIPresentationController *)presentationControllerForPresentedViewController:(UIViewController *)presented presentingViewController:(UIViewController *)presenting sourceViewController:(UIViewController *)source {
    UIPopoverPresentationController *popover = [[UIPopoverPresentationController alloc] initWithPresentedViewController:presented presentingViewController:presenting];
    popover.sourceView = self.more;
    popover.sourceRect = self.more.bounds;
    popover.delegate = self;
    return popover;
}
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traits {
    return UIModalPresentationNone;
}
@end

@interface SGHarnessPlayer : UIViewController
@property (nonatomic, strong) UIButton *more, *arrow;
@property (nonatomic, strong) _TtC22NavigationUI_SheetImpl20TransitionController *transition;
@property (nonatomic, strong) UIView *header;
@property (nonatomic) NSUInteger arrowTaps, frontDowns, frontUps, frontCancels;
@property (nonatomic, weak) UINavigationController *sheet;
@property (nonatomic, weak) UIViewController *sleepSheet;
@property (nonatomic, copy) NSArray<UIButton *> *songs;
// The song whose ⋯ Spotify's sheet was last asked for by, 1 and up.
@property (nonatomic) NSInteger song;
- (void)presentSleepOptions;
@end

@implementation _TtC24ContextMenu_InternalImpl25ContextMenuViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.07 alpha:1];
    self.loaded = self.sleepOptions || !sg_rowsHeld;
    self.table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.rowHeight = 64;
    self.table.dataSource = self;
    self.table.allowsSelection = NO;
    [self.table registerClass:UITableViewCell.class forCellReuseIdentifier:@"row"];
    if (is(@"sort")) {
        UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 56)];
        SGHarnessSortRow *sort = [[SGHarnessSortRow alloc] initWithFrame:header.bounds];
        sort.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        sort.selected = YES;
        [header addSubview:sort];
        self.table.tableHeaderView = header;
    }
    [self.view addSubview:self.table];
    if (!self.loaded && !sg_rowsNever && sg_rowsAfter > 0) {
        __weak typeof(self) weakSelf = self;
        after(sg_rowsAfter, ^{ [weakSelf giveRows]; });
    }
}

- (void)giveRows {
    if (self.loaded) return;
    self.loaded = YES;
    [self.table reloadData];
    NSLog(@"[harness] the sheet has its rows");
}

- (NSArray<NSArray<NSString *> *> *)rows {
    if (self.sleepOptions) return @[@[@"timer", @"1 minute", @"s1"], @[@"timer", @"5 minutes", @"s5"]];
    return spotifyRows();
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.loaded ? self.rows.count : 0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row" forIndexPath:indexPath];
    for (UIView *old in cell.contentView.subviews) [old removeFromSuperview];
    NSArray<NSString *> *row = self.rows[indexPath.row];
    SGHarnessListRow *control = [[SGHarnessListRow alloc] initWithFrame:cell.contentView.bounds];
    control.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    control.accessibilityIdentifier = row[2];
    control.title = row[1];
    [control addTarget:self action:@selector(rowTapped:) forControlEvents:UIControlEventTouchUpInside];
    UIImageView *glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:row[0]]];
    glyph.frame = CGRectMake(16, 20, 24, 24);
    glyph.tintColor = UIColor.whiteColor;
    [control addSubview:glyph];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(56, 0, 280, 64)];
    title.text = row[1];
    // Lyrics grayed out, as for a track no source has them for.
    title.textColor = [row[1] isEqualToString:@"Lyrics"] ? [UIColor colorWithWhite:1 alpha:0.3] : UIColor.whiteColor;
    [control addSubview:title];
    [cell.contentView addSubview:control];
    cell.backgroundColor = UIColor.clearColor;
    return cell;
}

// Share opens a page of its own inside the sheet; Sleep timer opens its options, inside the sheet 0.3 s later
// (`sleep`) or as a context menu sheet of its own presented from the player (`sleeppresent`); every other row
// does its thing and closes the sheet.
- (void)rowTapped:(SGHarnessListRow *)row {
    sg_selected = row.title;
    NSLog(@"[harness] selected %@", row.title);
    if ([row.title hasPrefix:@"Lyrics • "]) sg_lyricsOff = !sg_lyricsOff;
    UINavigationController *navigation = self.navigationController;
    if ([row.title isEqualToString:@"Share"]) {
        UIViewController *page = [UIViewController new];
        page.title = @"Share page";
        page.view.backgroundColor = UIColor.darkGrayColor;
        [navigation pushViewController:page animated:YES];
        return;
    }
    if ([row.title isEqualToString:@"Zu den Künstlern"]) {
        after(0.3, ^{
            SGHarnessOptionsPage *page = [SGHarnessOptionsPage new];
            page.heading = @"Künstler";
            page.options = @[@"First artist", @"Second artist"];
            [navigation pushViewController:page animated:YES];
        });
        return;
    }
    if ([row.title isEqualToString:@"Voice language"] || ([row.title isEqualToString:@"Sleep timer"] && !is(@"sleeppresent") && !(is(@"sleepwrapped") || is(@"sleepback")))) {
        BOOL sleep = [row.title isEqualToString:@"Sleep timer"];
        after(0.3, ^{
            SGHarnessOptionsPage *page = [SGHarnessOptionsPage new];
            page.heading = sleep ? @"Stop audio in" : @"Choose a voice";
            page.options = sleep ? @[@"1 minute", @"5 minutes"] : @[@"English", @"German", @"French"];
            [navigation pushViewController:page animated:YES];
        });
        return;
    }
    if ([row.title isEqualToString:@"View song credits"]) {
        // Spotify takes the card down first; the page can come late (`creditslate`).
        BOOL late = is(@"creditslate");
        if (late) [navigation.presentingViewController dismissViewControllerAnimated:NO completion:nil];
        after(late ? 0.9 : 0.3, ^{ [(UIViewController *)sg_player presentViewController:[SGHarnessCredits new] animated:YES completion:nil]; });
        return;
    }
    if ([row.title isEqualToString:@"Sleep timer"]) {
        // The card stays while Spotify presents the timer's own sheet from the player (`sleeppresent`), or, as on the
        // phone in 2026-11, Spotify takes the card down first (`sleepwrapped`).
        if ((is(@"sleepwrapped") || is(@"sleepback"))) {
            [navigation.presentingViewController dismissViewControllerAnimated:NO completion:^{ after(0.3, ^{ [sg_player presentSleepOptions]; }); }];
        } else {
            after(0.3, ^{ [sg_player presentSleepOptions]; });
        }
        return;
    }
    [navigation.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

@end

// A controller of Spotify's own presented in place of the sheet's navigation controller, which it puts the sheet
// into only as it appears (`wrapped`), as NavigationUI_SheetImpl.ContainerViewController does on the phone.
@interface SGHarnessWrapper : UIViewController
@property (nonatomic, strong) UINavigationController *inner;
@end
@implementation SGHarnessWrapper
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.inner.parentViewController) return;
    [self addChildViewController:self.inner];
    self.inner.view.frame = self.view.bounds;
    self.inner.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.inner.view];
    [self.inner didMoveToParentViewController:self];
}
@end

#pragma mark - the player

static UIView *menuView(UIView *root) {
    if ([NSStringFromClass(root.class) isEqualToString:@"_UIContextMenuView"]) return root;
    for (UIView *child in root.subviews) {
        UIView *found = menuView(child);
        if (found) return found;
    }
    return nil;
}

static UIView *openMenu(void) {
    for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) {
        for (UIWindow *window in scene.windows) {
            UIView *found = menuView(window);
            if (found) return found;
        }
    }
    return nil;
}

// Whether a label in the open menu reads exactly `title`.
static BOOL menuShows(NSString *title) {
    __block BOOL found = NO;
    UIView *menu = openMenu();
    void (^walk)(UIView *);
    __block __weak void (^weakWalk)(UIView *);
    weakWalk = walk = ^(UIView *view) {
        if ([view isKindOfClass:UILabel.class] && !view.hidden && view.window && [((UILabel *)view).text isEqualToString:title]) found = YES;
        for (UIView *child in view.subviews) weakWalk(child);
    };
    if (menu) walk(menu);
    return found;
}

static BOOL menuShowsAll(NSArray<NSString *> *titles) {
    for (NSString *title in titles) if (!menuShows(title)) return NO;
    return YES;
}

// Where the label reading exactly `title` stands in the open menu, or -1.
static CGFloat menuRowY(NSString *title) {
    __block CGFloat y = -1;
    void (^walk)(UIView *);
    __block __weak void (^weakWalk)(UIView *);
    weakWalk = walk = ^(UIView *view) {
        if ([view isKindOfClass:UILabel.class] && [((UILabel *)view).text isEqualToString:title]) y = [view convertRect:view.bounds toView:nil].origin.y;
        for (UIView *child in view.subviews) weakWalk(child);
    };
    UIView *menu = openMenu();
    if (menu) walk(menu);
    return y;
}

static BOOL menuShowsAny(NSArray<NSString *> *titles) {
    for (NSString *title in titles) if (menuShows(title)) return YES;
    return NO;
}

// Whether the open menu has a spinner, the system's loading row.
static BOOL loadingShown(void) {
    __block BOOL found = NO;
    void (^walk)(UIView *);
    __block __weak void (^weakWalk)(UIView *);
    weakWalk = walk = ^(UIView *view) {
        if ([view isKindOfClass:UIActivityIndicatorView.class] && !view.hidden) found = YES;
        for (UIView *child in view.subviews) weakWalk(child);
    };
    UIView *menu = openMenu();
    if (menu) walk(menu);
    return found;
}

static void pick(NSString *title) {
    UIView *menu = openMenu();
    UIMenuElement *element = sg_elements[title];
    NSLog(@"[harness] picking %@ (%@)", title, element ? @"made" : @"never made");
    if (menu && element) ((void (*)(id, SEL, id))objc_msgSend)(menu, NSSelectorFromString(@"_handleSelectionForElement:"), element);
}

// A song in a playlist with both buttons hidden, nothing on and nothing refused.
static void freshModes(void) {
    sg_modes = [SGHarnessModes new];
    sg_modes.URI = @"spotify:track:harness";
    sg_modes.contextURI = @"spotify:playlist:harness";
    sg_modes.told = [NSMutableArray array];
    sg_modes.disallowTogglingShuffleReasons = sg_modes.disallowTogglingRepeatContextReasons = sg_modes.disallowTogglingRepeatTrackReasons = [NSSet set];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGRKeyPlayerHideShuffle];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGRKeyPlayerHideRepeat];
}

// The menu's Shuffle and Repeat rows as one line: each one's subtitle, then what Repeat's submenu has, the checked row in
// brackets and a dimmed one after a minus. "-" stands for a row that is not there.
static NSString *modesShown(void) {
    UIAction *shuffle = (UIAction *)sg_elements[@"Shuffle"];
    UIMenu *repeat = (UIMenu *)sg_elements[@"Repeat"];
    NSMutableArray<NSString *> *rows = [NSMutableArray array];
    for (UIAction *row in repeat.children) {
        NSString *title = row.state == UIMenuElementStateOn ? [NSString stringWithFormat:@"[%@]", row.title] : row.title;
        [rows addObject:row.attributes & UIMenuElementAttributesDisabled ? [@"-" stringByAppendingString:title] : title];
    }
    return [NSString stringWithFormat:@"%@ | %@%@", shuffle ? shuffle.subtitle : @"-", repeat ? repeat.subtitle : @"-",
            repeat ? [NSString stringWithFormat:@": %@", [rows componentsJoinedByString:@", "]] : @""];
}

@implementation SGHarnessPlayer

// Each case: what it is, how the player stands, what the menu must say, the row to pick (or none) and what Spotify is told.
- (void)runModes:(dispatch_block_t)finish {
    NSSet *no = [NSSet setWithObject:@"mft_disallow"];
    void (^nothing)(void) = ^{};
    void (^repeatsSong)(void) = ^{ [sg_modes setRepeatingContext:YES]; [sg_modes setRepeatingTrack:YES]; };
    NSString *all = @"Off | Off: [Off], Playlist or Album, This Song";
    NSArray<NSArray *> *cases = @[
        @[@"both hidden, both off", nothing, all, @"Shuffle", @"shuffle on"],
        @[@"shuffle on", ^{ [sg_modes setShufflingContext:YES]; }, @"On | Off: [Off], Playlist or Album, This Song", @"Shuffle", @"shuffle off"],
        @[@"off to the playlist", nothing, all, @"Playlist or Album", @"context on"],
        @[@"off to the song", nothing, all, @"This Song", @"context on, track on"],
        @[@"playlist to the song", ^{ [sg_modes setRepeatingContext:YES]; }, @"Off | Playlist or Album: Off, [Playlist or Album], This Song", @"This Song", @"track on"],
        @[@"song to the playlist", ^{ repeatsSong(); }, @"Off | This Song: Off, Playlist or Album, [This Song]", @"Playlist or Album", @"track off"],
        @[@"song to off", ^{ repeatsSong(); }, @"Off | This Song: Off, Playlist or Album, [This Song]", @"Repeat>Off", @"context off, track off"],
        @[@"the row already checked", ^{ [sg_modes setRepeatingContext:YES]; }, @"Off | Playlist or Album: Off, [Playlist or Album], This Song", @"Playlist or Album", @""],
        @[@"shuffle's button shown", ^{ [NSUserDefaults.standardUserDefaults setBool:NO forKey:SGRKeyPlayerHideShuffle]; }, @"- | Off: [Off], Playlist or Album, This Song"],
        @[@"repeat's button shown", ^{ [NSUserDefaults.standardUserDefaults setBool:NO forKey:SGRKeyPlayerHideRepeat]; }, @"Off | -"],
        @[@"Spotify refuses shuffle", ^{ sg_modes.disallowTogglingShuffleReasons = no; }, @"- | Off: [Off], Playlist or Album, This Song"],
        @[@"Spotify refuses repeat", ^{ sg_modes.disallowTogglingRepeatContextReasons = sg_modes.disallowTogglingRepeatTrackReasons = no; }, @"Off | -"],
        @[@"only the song's repeat refused", ^{ sg_modes.disallowTogglingRepeatTrackReasons = no; }, @"Off | Off: [Off], Playlist or Album", @"Playlist or Album", @"context on"],
        @[@"only the playlist's repeat refused", ^{ sg_modes.disallowTogglingRepeatContextReasons = no; }, @"Off | Off: [Off], This Song", @"This Song", @"track on"],
        @[@"the song repeats, the playlist's refused", ^{ repeatsSong(); sg_modes.disallowTogglingRepeatContextReasons = no; },
          @"Off | This Song: Playlist or Album, [This Song]", @"Playlist or Album", @"track off"],
        @[@"an episode", ^{ sg_modes.URI = @"spotify:episode:harness"; }, @"- | -"],
        @[@"an ad", ^{ sg_modes.URI = @"spotify:ad:harness"; }, @"- | -"],
        @[@"a file of the listener's own", ^{ sg_modes.URI = @"spotify:local:a:b:c:10"; }, all],
        @[@"Vitrine DJ", ^{ sg_modes.contextURI = [SGDJMark stringByAppendingString:@"1"]; }, @"- | -"],
        @[@"Spotify's DJ", ^{ sg_modesDJ = YES; }, @"- | -"],
    ];
    [self.front.contextMenuInteraction dismissMenu];
    [self closeMenuThen:^{ [self runModes:cases at:0 then:finish]; }];
}

- (void)runModes:(NSArray<NSArray *> *)cases at:(NSUInteger)i then:(dispatch_block_t)finish {
    if (i == cases.count) {
        finish();
        return;
    }
    NSArray *one = cases[i];
    sg_modesDJ = NO;
    freshModes();
    ((void (^)(void))one[1])();
    [sg_modes.told removeAllObjects];
    if (sg_modesDJ) SGRDJPlayerMenuWatch(self.more);
    else SGRPlayerMenuWatch(self.more);
    [sg_elements removeAllObjects];
    [self tap:^(CFTimeInterval took) {
        NSString *shown = modesShown();
        check(openMenu() && [shown isEqualToString:one[2]], [NSString stringWithFormat:@"%@: %@", one[0], shown]);
        // On screen too, in their place: Sleep Timer, Shuffle, Repeat, Customize Player, without those that are left out.
        NSMutableArray<NSNumber *> *places = [NSMutableArray array];
        for (NSString *title in @[@"Sleep Timer", @"Shuffle", @"Repeat", @"Customize Player"]) if (sg_elements[title]) [places addObject:@(menuRowY(title))];
        check([places.firstObject doubleValue] > 0 && [places isEqual:[places sortedArrayUsingSelector:@selector(compare:)]] &&
              menuShows(@"Shuffle") == (sg_elements[@"Shuffle"] != nil) && menuShows(@"Repeat") == (sg_elements[@"Repeat"] != nil),
              [NSString stringWithFormat:@"%@: the open menu has them after Sleep Timer", one[0]]);
        if (one.count > 3) {
            // "Repeat>Off" is Repeat's own Off: Sleep Timer and others have rows of that name.
            NSArray<NSString *> *path = [one[3] componentsSeparatedByString:@">"];
            UIMenuElement *row = sg_elements[path.lastObject];
            for (UIAction *child in ((UIMenu *)sg_elements[@"Repeat"]).children) if (![one[3] isEqual:@"Shuffle"] && [child.title isEqualToString:path.lastObject]) row = child;
            if ([row isKindOfClass:UIAction.class]) [(UIAction *)row performWithSender:nil target:nil];
            NSString *told = [sg_modes.told componentsJoinedByString:@", "];
            check(row && [told isEqualToString:one[4]], [NSString stringWithFormat:@"%@: a pick of %@ tells Spotify \"%@\"", one[0], path.lastObject, told]);
        }
        [self.front.contextMenuInteraction dismissMenu];
        waitFor(^BOOL { return self.sheetGone && !openMenu(); }, 4, ^{ after(0.7, ^{ [self runModes:cases at:i + 1 then:finish]; }); });
    }];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.25 green:0.1 blue:0.2 alpha:1];
    // Spotify's header row (trees/clean/player/01.txt: HeaderElementsUnit's view is a 402x48 row holding the
    // down arrow, 48x48 at x 12, and the ⋯, 48x48 at the trailing edge), each button with the redesign's 44pt
    // glass circle first among its subviews, taking no touches (SGRGlassInside).
    self.header = [[UIView alloc] initWithFrame:CGRectMake(0, 70, 402, 48)];
    [self.view addSubview:self.header];
    self.arrow = [self headerButton:@"chevron.down" at:12 identifier:@"now-playing-minimize-button" label:@"Minimize"];
    [self.arrow addTarget:self action:@selector(arrowTapped) forControlEvents:UIControlEventTouchUpInside];
    self.more = [self headerButton:@"ellipsis" at:342 identifier:@"Context menu" label:@"More options"];
    [self.more addTarget:self action:@selector(moreTapped) forControlEvents:UIControlEventTouchUpInside];
    SGRPlayerMenuWatch(self.more);
    if (songRun()) [self addSongs];
    // The press PlayerHeader.x's glyph dims by: down, and up or drag out (not the cancel UIKit sends as the
    // menu comes up, which the mod's button turns into a touch up outside once the menu ends).
    [self.front addTarget:self action:@selector(frontDown) forControlEvents:UIControlEventTouchDown];
    [self.front addTarget:self action:@selector(frontUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchDragExit];
    [self.front addTarget:self action:@selector(frontCancel) forControlEvents:UIControlEventTouchCancel];
}

// As PlayerHeader.x does on every layout.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (sg_modesDJ) SGRDJPlayerMenuWatch(self.more);
    else SGRPlayerMenuWatch(self.more);
}

- (UIButton *)headerButton:(NSString *)symbol at:(CGFloat)x identifier:(NSString *)identifier label:(NSString *)label {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.frame = CGRectMake(x, 0, 48, 48);
    button.accessibilityIdentifier = identifier;
    button.accessibilityLabel = label;
    UIVisualEffectView *circle = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    circle.frame = CGRectMake(2, 2, 44, 44);
    circle.layer.cornerRadius = 22;
    circle.clipsToBounds = YES;
    circle.userInteractionEnabled = NO;
    [button insertSubview:circle atIndex:0];
    [self.header addSubview:button];
    return button;
}

// Two songs and, under them, a ⋯ that is in no row.
- (void)addSongs {
    NSMutableArray<UIButton *> *songs = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        UIView *row = i < 2 ? [_TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow new] : [UIView new];
        row.frame = CGRectMake(0, 500 + 64 * i, 402, 64);
        [self.view addSubview:row];
        UIButton *more = [_TtC19LegacyUI_ECMCoreKitP33_7AC6ABDB5A3E514EA5239D6986C3C90912EncoreButton buttonWithType:UIButtonTypeCustom];
        [more setImage:[UIImage systemImageNamed:@"ellipsis"] forState:UIControlStateNormal];
        more.frame = CGRectMake(346, 8, 48, 48);
        more.tag = i + 1;
        more.accessibilityIdentifier = @"Components.UI.ContextMenuButton";
        more.accessibilityLabel = @"More options";
        [more addTarget:self action:@selector(songTapped:) forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:more];
        [songs addObject:more];
    }
    self.songs = songs;
}

- (void)songTapped:(UIButton *)more {
    self.song = more.tag;
    [self moreTapped];
}

- (UIButton *)frontOf:(UIView *)button {
    for (UIView *view in button.subviews) if ([NSStringFromClass(view.class) isEqualToString:@"SGR26MenuFront"]) return (UIButton *)view;
    return nil;
}

// Whether the row of song `i` has the light surface behind what it holds, on or on its way in.
- (BOOL)lit:(NSInteger)i {
    UIView *first = self.songs[i].superview.subviews.firstObject;
    return first != self.songs[i] && first.alpha > 0;
}

- (void)closeMenuThen:(dispatch_block_t)then {
    for (UIButton *song in self.songs) {
        for (UIView *view in song.subviews) if ([view isKindOfClass:UIButton.class]) [((UIButton *)view).contextMenuInteraction dismissMenu];
    }
    waitFor(^BOOL { return !openMenu() && self.sheetGone; }, 4, ^{ after(0.5, then); });
}

// Three menus opened faster than their sheets come and go (each other tap closes one), then a pick in the last one.
- (void)pickAfterQuickMenus:(dispatch_block_t)finish {
    sg_selected = nil;
    for (int i = 0; i < 5; i++) after(0.12 * i, ^{ SGHarnessTap(self.view.window, [self.songs[0] convertPoint:CGPointMake(24, 24) toView:nil]); });
    after(0.12 * 4 + 1.5, ^{
        check(openMenu() != nil, @"the last of three quick menus is up");
        pick(@"Go to radio");
        [self gone:@"picked Go to radio in it" selected:@"Go to radio" from:CACurrentMediaTime() finish:finish];
    });
}

// A second tap `gap` seconds after the one that opened the menu, at the same place, for each gap: the menu opens over its ⋯,
// so the tap can land on one of its rows.
- (void)doubleTap:(NSArray<NSNumber *> *)gaps then:(dispatch_block_t)then {
    if (!gaps.count) {
        then();
        return;
    }
    sg_selected = nil;
    CGPoint at = [self.songs[1] convertPoint:CGPointMake(24, 24) toView:nil];
    SGHarnessTap(self.view.window, at);
    after(gaps.firstObject.doubleValue, ^{ SGHarnessTap(self.view.window, at); });
    after(gaps.firstObject.doubleValue + 1.5, ^{
        check(!sg_selected, [NSString stringWithFormat:@"a second tap %@ s after the first picks nothing (%@)", gaps.firstObject, sg_selected]);
        [self closeMenuThen:^{ [self doubleTap:[gaps subarrayWithRange:NSMakeRange(1, gaps.count - 1)] then:then]; }];
    });
}

- (void)runSongs:(dispatch_block_t)finish {
    UIButton *one = self.songs[0], *two = self.songs[1];
    if (is(@"songdouble")) {
        [self touch:two];
        after(1.5, ^{ [self closeMenuThen:^{ [self doubleTap:@[@0.1, @0.15, @0.2, @0.3, @0.4] then:finish]; }]; });
        return;
    }
    if (is(@"songnever")) {
        [self touch:one];
        after(0.5, ^{
            check([self lit:0] && !openMenu(), @"the row is lit while the menu waits for Spotify's rows");
            waitFor(^BOOL { return self.sheetShown; }, 4, ^{
                check(self.sheetShown && !openMenu(), @"with no rows, Spotify's own sheet is shown");
                after(0.4, ^{
                    check(![self lit:0], @"and the row is no longer lit");
                    finish();
                });
            });
        });
        return;
    }
    if (is(@"songquick")) {
        for (int i = 0; i < 40; i++) after(0.12 * i, ^{ SGHarnessTap(self.view.window, [self.songs[i % 2] convertPoint:CGPointMake(24, 24) toView:nil]); });
        after(0.12 * 40 + 3, ^{
            NSLog(@"[harness] after 40 quick taps on two songs: menu %@, Spotify's ⋯ asked %lu times", openMenu() ? @"up" : @"down", (unsigned long)sg_spotifyTaps);
            check(!self.sheetShown, @"no sheet of Spotify's was left on screen");
            check(!sg_selected, [NSString stringWithFormat:@"no tap picked a row (%@)", sg_selected]);
            [self closeMenuThen:^{
                check(self.sheetGone, @"once the menu is closed no hidden sheet is left");
                check(![self lit:0] && ![self lit:1], [NSString stringWithFormat:@"and no lit row (%d %d)", [self lit:0], [self lit:1]]);
                [self touch:two];
                waitFor(^BOOL { return openMenu() != nil; }, 3, ^{
                    after(0.5, ^{
                        check(openMenu() != nil && self.song == 2, [NSString stringWithFormat:@"the next tap opens the menu of its own song (%ld)", (long)self.song]);
                        [self closeMenuThen:^{ [self pickAfterQuickMenus:finish]; }];
                    });
                });
            }];
        });
        return;
    }
    check([self frontOf:one] && [self frontOf:two] && ![self frontOf:self.songs[2]], @"the mod's ⋯ is over the ⋯ of both songs, and not over one that is in no row");
    check([[self frontOf:one].accessibilityLabel isEqualToString:@"More options"], @"VoiceOver reaches it with the ⋯'s own label");
    // Two fingers on two songs, nothing stored yet: only one of them gets a menu, and it is that song's.
    [self touch:one];
    [self touch:two];
    waitFor(^BOOL { return openMenu() != nil; }, 3, ^{
        after(0.5, ^{
            check(menuShows(@"Go to radio"), @"the first menu opens with Spotify's rows");
            check(sg_spotifyTaps == 1 && self.song == 1, [NSString stringWithFormat:@"Spotify was asked for one sheet, the first song's (%lu, song %ld)", (unsigned long)sg_spotifyTaps, (long)self.song]);
            check([self lit:0] && ![self lit:1], @"its row is lit, the other is not");
            check(self.sheet && !self.sheetShown, @"Spotify's sheet is there, unseen");
            [self closeMenuThen:^{
                check(![self lit:0] && self.sheetGone, @"closed: the row is no longer lit and the hidden sheet is gone");
                sg_rowsHeld = YES;
                CFTimeInterval tapped = CACurrentMediaTime();
                [self touch:two];
                waitFor(^BOOL { return openMenu() != nil; }, 3, ^{
                    CFTimeInterval took = CACurrentMediaTime() - tapped;
                    check(openMenu() && took < 0.5 && menuShows(@"Go to radio"), [NSString stringWithFormat:@"the next song's menu is up %.0f ms after the touch, with the rows of the one before", took * 1000]);
                    check([self lit:1] && ![self lit:0], @"the second row is lit");
                    after(0.6, ^{
                        pick(@"Go to radio");
                        after(0.5, ^{
                            check(!sg_selected, @"a pick waits for the song's own rows");
                            [self.mockSheet giveRows];
                            [self gone:@"picked Go to radio" selected:@"Go to radio" from:CACurrentMediaTime() finish:^{
                                check(self.song == 2, @"and it was the second song's");
                                check(![self lit:1], @"its row is no longer lit");
                                finish();
                            }];
                        });
                    });
                });
            }];
        });
    });
}

- (void)arrowTapped {
    self.arrowTaps++;
    NSLog(@"[harness] Spotify's down arrow action ran");
}

- (void)frontDown {
    self.frontDowns++;
}

- (void)frontUp {
    self.frontUps++;
}

- (void)frontCancel {
    self.frontCancels++;
}

// A finger on `button`'s middle.
- (void)touch:(UIView *)button {
    CGPoint middle = [button convertPoint:CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds)) toView:nil];
    NSLog(@"[harness] a finger taps %@ at %@ (hit view %@)", button.accessibilityIdentifier, NSStringFromCGPoint(middle),
          NSStringFromClass([button.window hitTest:middle withEvent:nil].class));
    SGHarnessTap(button.window, middle);
}

// What Spotify's ⋯ does: build its sheet and present it, animated.
- (void)moreTapped {
    sg_spotifyTaps++;
    NSLog(@"[harness] Spotify's ⋯ action ran");
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:[_TtC24ContextMenu_InternalImpl25ContextMenuViewController new]];
    self.sheet = navigation;
    if (is(@"wrapped")) {
        SGHarnessWrapper *wrapper = [SGHarnessWrapper new];
        wrapper.inner = navigation;
        [self presentViewController:wrapper animated:YES completion:nil];
        return;
    }
    if (is(@"popover")) {
        navigation.modalPresentationStyle = UIModalPresentationCustom;
        self.transition = [_TtC22NavigationUI_SheetImpl20TransitionController new];
        self.transition.more = self.more;
        navigation.transitioningDelegate = self.transition;
    }
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)presentSleepOptions {
    _TtC24ContextMenu_InternalImpl25ContextMenuViewController *options = [_TtC24ContextMenu_InternalImpl25ContextMenuViewController new];
    options.sleepOptions = YES;
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:options];
    UIViewController *sheet = navigation;
    // As on the phone: Spotify's sheet container, which puts the menu in only as it appears.
    if ((is(@"sleepwrapped") || is(@"sleepback"))) {
        SGHarnessWrapper *wrapper = [SGHarnessWrapper new];
        wrapper.inner = navigation;
        sheet = wrapper;
    }
    self.sleepSheet = sheet;
    NSLog(@"[harness] Spotify presents the sleep timer's own sheet");
    [self presentViewController:sheet animated:YES completion:nil];
}

- (UIButton *)front {
    for (UIView *view in self.more.subviews) if ([NSStringFromClass(view.class) isEqualToString:@"SGR26MenuFront"]) return (UIButton *)view;
    return nil;
}

// A finger's tap on the ⋯, which the mod's button over it takes and opens its menu on, as UIKit opens any
// button's menu. The time from the touch down to the menu on screen, looked at every 10 ms.
- (void)tap:(void (^)(CFTimeInterval took))up {
    CFTimeInterval tapped = CACurrentMediaTime();
    [self touch:self.more];
    waitFor(^BOOL { return openMenu() != nil; }, 3, ^{
        CFTimeInterval took = CACurrentMediaTime() - tapped;
        NSLog(@"[harness] the menu view is on screen %.0f ms after the touch down", took * 1000);
        if (up) up(openMenu() ? took : -1);
    });
}

- (UIWindow *)sheetWindow {
    return self.sheet.viewIfLoaded.window;
}

- (CGFloat)sheetAlpha {
    UIViewController *outer = self.sheet;
    while (outer.parentViewController) outer = outer.parentViewController;
    UIView *container = outer.presentationController.containerView;
    return container ? container.alpha : -1;
}

// Seen: in the app's window, or in the mod's window raised over it, its container opaque.
- (BOOL)sheetShown {
    UIWindow *window = self.sheetWindow;
    return window && self.sheetAlpha == 1 && (window == self.view.window || window.windowLevel > self.view.window.windowLevel);
}

- (BOOL)sheetGone {
    return !self.sheet.viewIfLoaded.window;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    static BOOL started;
    if (started) return;
    started = YES;
    after(1, ^{ [self run:scenario()]; });
}

static NSArray<NSString *> *quickTitles(void) {
    return @[@"Share", @"Add to Playlist", @"Add to Queue"];
}

- (_TtC24ContextMenu_InternalImpl25ContextMenuViewController *)mockSheet {
    return (id)self.sheet.viewControllers.firstObject;
}

- (void)run:(NSString *)run {
    void (^finish)(void) = ^{
        NSLog(@"[harness] done");
        exit(0);
    };
    sg_rowsHeld = is(@"loading") || is(@"quick") || is(@"quicklate") || is(@"podcast") || is(@"stored") || is(@"songnever") || is(@"gotoold") || is(@"goto") || is(@"gotoartist") || is(@"gotonone");
    sg_rowsNever = is(@"quicklate") || is(@"songnever");
    sg_rowsAfter = is(@"quick") ? 1.2 : is(@"gotoold") ? 2.5 : is(@"loading") || is(@"podcast") || is(@"goto") || is(@"gotoartist") || is(@"gotonone") ? 1.5 : 0;

    if (songRun()) {
        [self runSongs:finish];
        return;
    }
    if ([run isEqualToString:@"arrow"]) {
        // The header's other button keeps its own touches: a finger on the down arrow runs Spotify's action and
        // opens no menu; one on the ⋯ then reaches the mod's button, whose touch down opens the menu.
        UIView *front = self.front;
        CGRect over = [front convertRect:front.bounds toView:nil], under = [self.more convertRect:self.more.bounds toView:nil];
        check(CGRectEqualToRect(over, under), [NSString stringWithFormat:@"the mod's ⋯ sits over Spotify's exactly (%@ over %@)", NSStringFromCGRect(over), NSStringFromCGRect(under)]);
        check(self.more.subviews.lastObject == front && self.more.subviews.firstObject != front, @"it is over the ⋯'s glass circle and glyph");
        check(!front.isAccessibilityElement || front.accessibilityLabel.length > 0, @"VoiceOver reaches it with the ⋯'s own label");
        check([self.arrow.window hitTest:CGPointMake(CGRectGetMidX([self.arrow convertRect:self.arrow.bounds toView:nil]), 94) withEvent:nil] != front, @"a touch on the arrow does not reach the mod's ⋯");
        [self touch:self.arrow];
        after(0.5, ^{
            check(self.arrowTaps == 1, [NSString stringWithFormat:@"Spotify's down arrow action ran (%lu)", (unsigned long)self.arrowTaps]);
            check(self.frontDowns == 0 && !openMenu() && sg_spotifyTaps == 0, @"the mod's ⋯ saw no touch, no menu came, Spotify's ⋯ action did not run");
            [self tap:^(CFTimeInterval took) {
                check(took >= 0, @"a finger on the ⋯ opens the menu");
                check(self.frontDowns == 1, [NSString stringWithFormat:@"the mod's ⋯ sent its touch down (%lu)", (unsigned long)self.frontDowns]);
                check(self.arrowTaps == 1, @"the arrow's action did not run again");
                // The finger lifted 0.08 s after the touch down; the press holds while the menu is up.
                after(0.5, ^{
                    check(self.frontUps == 0, [NSString stringWithFormat:@"with the menu up the press holds: no touch up yet (canceled %lu)", (unsigned long)self.frontCancels]);
                    [self.front.contextMenuInteraction dismissMenu];
                    waitFor(^BOOL { return self.frontUps > 0; }, 2, ^{
                        check(self.frontUps == 1, [NSString stringWithFormat:@"the menu's end lets the press go (%lu)", (unsigned long)self.frontUps]);
                        finish();
                    });
                });
            }];
        });
        return;
    }

    if ([run isEqualToString:@"timing"]) {
        // Ten taps, each closed again, and each time to the menu on screen.
        __block int round = 0;
        NSMutableArray<NSNumber *> *times = [NSMutableArray array];
        // Kept by itself until the last round lets it go.
        __block void (^next)(void);
        next = ^{
            if (round++ == 10) {
                // The first tap of a launch pays for UIKit's menu classes loading; the other nine are the measure.
                NSArray *sorted = [[times subarrayWithRange:NSMakeRange(1, times.count - 1)] sortedArrayUsingSelector:@selector(compare:)];
                NSLog(@"[harness] tap to menu on screen over %lu taps: median %.0f ms, best %.0f ms, worst %.0f ms", (unsigned long)sorted.count,
                      [sorted[sorted.count / 2] doubleValue] * 1000, [sorted.firstObject doubleValue] * 1000, [sorted.lastObject doubleValue] * 1000);
                check([sorted[sorted.count / 2] doubleValue] < 0.25, @"the median tap brings the menu up within 250 ms");
                next = nil;
                finish();
                return;
            }
            [self tap:^(CFTimeInterval took) {
                [times addObject:@(took)];
                after(0.5, ^{
                    [self.front.contextMenuInteraction dismissMenu];
                    after(1.5, ^{ next(); });
                });
            }];
        };
        next();
        return;
    }

    [self tap:^(CFTimeInterval took) {
        // The simulator's first menu of a launch is slow (UIKit loading its menu classes); `timing` measures the rest.
        check(took >= 0 && took < 1, [NSString stringWithFormat:@"the menu is on screen %.0f ms after the tap", took * 1000]);
        check(self.front.userInteractionEnabled, @"the mod's ⋯ takes touches");
        check(menuShowsAll(@[@"Speed, Pitch & Reverb", @"Sleep Timer", @"Customize Player", @"More"]), @"the player's own items and More are in it");
        check(menuShowsAll(quickTitles()), @"the quick row has Share, Add to Playlist and Add to Queue");
        check(!menuShowsAny(@[@"Go to radio", @"Lyrics", @"Sleep timer"]), @"Spotify's other rows are not at the top level");
        // Spotify's sheet is asked for once the menu is up, into the mod's window, under the app's.
        waitFor(^BOOL { return self.sheetWindow != nil; }, 2, ^{
            check(sg_spotifyTaps == 1, [NSString stringWithFormat:@"Spotify's ⋯ action ran once, from code (%lu)", (unsigned long)sg_spotifyTaps]);
            check(sg_marked == 1, @"Speed and pitch was told the sheet is the player's");
            check(self.sheetWindow && self.sheetWindow != self.view.window && self.sheetWindow.windowLevel < self.view.window.windowLevel,
                  @"Spotify's sheet is in the mod's window, under the app's");
            check(!self.sheetShown, @"Spotify's sheet is not seen");
            check(openMenu() != nil, @"the menu is still up");
            [self run:run finish:finish];
        });
    }];
}

// Waits for the sheet and the menu to go, then reports.
- (void)gone:(NSString *)what selected:(NSString *)selected from:(CFTimeInterval)from finish:(dispatch_block_t)finish {
    waitFor(^BOOL { return self.sheetGone && !openMenu(); }, 6, ^{
        check(self.sheetGone, [NSString stringWithFormat:@"%@: Spotify's sheet went, %.2f s later", what, CACurrentMediaTime() - from]);
        if (selected) check([sg_selected isEqualToString:selected], [NSString stringWithFormat:@"Spotify's %@ was selected (%@)", selected, sg_selected]);
        check(self.front.userInteractionEnabled, @"the mod's ⋯ still takes touches");
        finish();
    });
}

- (void)run:(NSString *)run finish:(dispatch_block_t)finish {
    if ([run isEqualToString:@"rows"] || [run isEqualToString:@"sort"] || [run isEqualToString:@"wrapped"] || [run isEqualToString:@"popover"]) {
        after(0.3, ^{
            pick(@"More");
            waitFor(^BOOL { return menuShows(@"Go to radio"); }, 3, ^{
                check(menuShowsAll(@[@"Go to radio", @"Lyrics", @"Sleep timer"]), @"More holds the rest of Spotify's rows, Sleep timer below the sheet's fold too");
                check(!menuShowsAny(@[@"Add to playlist", @"Add to queue"]), @"More leaves out the rows the quick row has");
                check(!sg_elements[@"Karaoke"], @"no Karaoke where it cannot run");
                check(!sg_elements[@"Lyrics Line"] || !menuShows(@"Lyrics Line"), @"a sheet with no switch for lyrics has no Lyrics Line");
                if ([run isEqualToString:@"sort"]) {
                    check(menuShows(@"Sort"), @"the mod's row in the sheet's header is in More");
                    UIAction *sort = (UIAction *)sg_elements[@"Sort"], *radio = (UIAction *)sg_elements[@"Go to radio"];
                    check(sort.state == UIMenuElementStateOn && radio.state == UIMenuElementStateOff, @"it is checked, as its control is selected, and Spotify's row is not");
                }
                after(0.3, ^{
                    NSString *title = [run isEqualToString:@"sort"] ? @"Sort" : @"Go to radio";
                    pick(title);
                    [self gone:[@"picked " stringByAppendingString:title] selected:title from:CACurrentMediaTime() finish:finish];
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"goto"] || [run isEqualToString:@"gotoartist"]) {
        // The two rows stand in the menu itself, and not a second time under More.
        NSString *title = [run isEqualToString:@"goto"] ? @"Go to Album" : @"Go to Artist", *spotify = [run isEqualToString:@"goto"] ? @"Zum Album" : @"Zum Künstler";
        check(menuShowsAll(@[@"Go to Album", @"Go to Artist"]), @"the first menu of a song has both before Spotify's rows are in");
        after(2.5, ^{
            check(menuShowsAll(@[@"Go to Album", @"Go to Artist"]), @"it has both with the rows in");
            pick(@"More");
            waitFor(^BOOL { return menuShows(@"Go to radio"); }, 3, ^{
                check(!menuShowsAny(@[@"Zum Album", @"Zum Künstler"]), @"More leaves them out");
                pick(title);
                [self gone:[@"picked " stringByAppendingString:title] selected:spotify from:CACurrentMediaTime() finish:finish];
            });
        });
        return;
    }
    if ([run isEqualToString:@"gotoold"]) {
        // The rows stored by an earlier version of the mod still hold the two.
        pick(@"More");
        waitFor(^BOOL { return menuShows(@"Row 1"); }, 3, ^{
            check(menuShows(@"Row 1") && !menuShowsAny(@[@"Zum Album", @"Zum Künstler"]), @"More's stored rows leave them out");
            pick(@"Go to Album");
            [self gone:@"picked Go to Album" selected:@"Zum Album" from:CACurrentMediaTime() finish:finish];
        });
        return;
    }
    if ([run isEqualToString:@"gotonone"]) {
        // A song whose sheet has neither row, which the menu learns only once the rows are in.
        check(menuShowsAll(@[@"Go to Album", @"Go to Artist"]), @"both are there before Spotify's rows are in");
        waitFor(^BOOL { return !menuShowsAny(@[@"Go to Album", @"Go to Artist"]); }, 3, ^{
            check(!menuShowsAny(@[@"Go to Album", @"Go to Artist"]), @"a sheet without the two rows takes them out of the open menu");
            check(menuShowsAll(quickTitles()), @"and leaves the rest");
            [self.front.contextMenuInteraction dismissMenu];
            waitFor(^BOOL { return self.sheetGone && !openMenu(); }, 3, ^{
                after(1, ^{
                    [self tap:^(CFTimeInterval took) {
                        check(openMenu() && !menuShowsAny(@[@"Go to Album", @"Go to Artist"]), @"the next menu does not have them");
                        [self.front.contextMenuInteraction dismissMenu];
                        after(1, finish);
                    }];
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"gotoartists"]) {
        // Several artists: Spotify's row opens a page of them, which comes up as a menu; the next menu's row is an action again,
        // not a submenu of the artists before.
        pick(@"Go to Artist");
        waitFor(^BOOL { return menuShows(@"Second artist"); }, 5, ^{
            check(menuShowsAll(@[@"First artist", @"Second artist"]), @"the artists are a menu of their own");
            pick(@"Second artist");
            [self gone:@"picked the second artist" selected:@"Second artist" from:CACurrentMediaTime() finish:^{
                after(1, ^{
                    [self tap:^(CFTimeInterval took) {
                        check(menuShows(@"Go to Artist") && [sg_elements[@"Go to Artist"] isKindOfClass:UIAction.class] && !menuShows(@"Zu den Künstlern"), @"the next menu's row is an action, not the artists before");
                        [self.front.contextMenuInteraction dismissMenu];
                        after(1, finish);
                    }];
                });
            }];
        });
        return;
    }
    if ([run isEqualToString:@"lyrics"]) {
        // Spotify's switch for lyrics in the player: the mod's Lyrics Line stands for its row.
        waitFor(^BOOL { return menuShows(@"Lyrics Line"); }, 3, ^{
            check(menuShows(@"Lyrics Line"), @"Lyrics Line came into the open menu with the sheet's rows");
            pick(@"More");
            waitFor(^BOOL { return menuShows(@"Go to radio"); }, 3, ^{
                check(!menuShows(@"Lyrics • On"), @"More leaves Spotify's row for it out");
                [self.front.contextMenuInteraction dismissMenu];
                waitFor(^BOOL { return self.sheetGone && !openMenu(); }, 3, ^{
                    after(1, ^{
                        [self tap:^(CFTimeInterval took) {
                            check(menuShows(@"Lyrics Line"), @"the next menu has it from the start");
                            pick(@"Lyrics Line");
                            [self gone:@"picked Lyrics Line" selected:@"Lyrics • On" from:CACurrentMediaTime() finish:^{
                                after(1, ^{
                                    [self tap:^(CFTimeInterval again) {
                                        after(1.5, ^{   // the live rows are in
                                            check(menuShows(@"Lyrics Line"), @"with the lyrics off the menu still has it");
                                            pick(@"Lyrics Line");
                                            [self gone:@"picked Lyrics Line again" selected:@"Lyrics • Off" from:CACurrentMediaTime() finish:finish];
                                        });
                                    }];
                                });
                            }];
                        }];
                    });
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"karaoke"]) {
        // The mod's own row opens Karaoke's panel, whose switch it is; the next menu says what Karaoke is doing.
        check(menuShows(@"Karaoke") && [((UIAction *)sg_elements[@"Karaoke"]).subtitle isEqualToString:@"Off"], @"Karaoke is in the menu, Off");
        pick(@"Karaoke");
        [self gone:@"picked Karaoke" selected:nil from:CACurrentMediaTime() finish:^{
            check(sg_karaokePanels == 1 && !sg_singOn, @"the pick opened the panel and switched nothing");
            sg_singOn = YES;
            after(1, ^{
                [self tap:^(CFTimeInterval took) {
                    check(menuShows(@"Karaoke") && [((UIAction *)sg_elements[@"Karaoke"]).subtitle isEqualToString:@"On"], @"the next menu says On");
                    after(1, ^{
                        pick(@"Karaoke");
                        [self gone:@"picked Karaoke again" selected:nil from:CACurrentMediaTime() finish:^{
                            check(sg_karaokePanels == 2 && sg_singOn, @"the second pick opened it again, Karaoke still on");
                            sg_singState = SGSingStateBehind;
                            after(1, ^{
                                [self tap:^(CFTimeInterval again) {
                                    check(menuShows(@"Too slow"), @"on, but slower than the song: the page's words, not On");
                                    finish();
                                }];
                            });
                        }];
                    });
                }];
            });
        }];
        return;
    }
    if ([run isEqualToString:@"modes"]) {
        [self runModes:finish];
        return;
    }
    if ([run isEqualToString:@"loading"]) {
        // The first menu ever: More shows the system's loading row until the rows come, 1.5 s after the sheet.
        pick(@"More");
        after(0.3, ^{
            check(openMenu() && !menuShows(@"Go to radio"), @"More has no rows before the sheet has them");
            waitFor(^BOOL { return menuShows(@"Go to radio"); }, 4, ^{
                check(menuShows(@"Go to radio"), @"Spotify's rows came into the open More");
                after(0.3, ^{
                    pick(@"Go to radio");
                    [self gone:@"picked Go to radio" selected:@"Go to radio" from:CACurrentMediaTime() finish:finish];
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"stored"]) {
        // A second menu, its sheet's rows held back: More shows the first one's rows at once, and a pick on them
        // waits for the live ones.
        pick(@"More");
        after(0.6, ^{
            check(!menuShows(@"Go to radio"), @"the first menu has no stored rows: More waits for the live ones");
            [self.mockSheet giveRows];
            waitFor(^BOOL { return menuShows(@"Go to radio"); }, 3, ^{
                [self.front.contextMenuInteraction dismissMenu];
                waitFor(^BOOL { return self.sheetGone && !openMenu(); }, 3, ^{
                    check(self.sheetGone, @"the first menu closed with no pick took its sheet with it");
                    after(1, ^{
                        [self tap:^(CFTimeInterval took) {
                            check(took >= 0 && took < 0.5, [NSString stringWithFormat:@"the second menu is on screen %.0f ms after the tap", took * 1000]);
                            pick(@"More");
                            after(0.15, ^{
                                check(menuShowsAll(@[@"Go to radio", @"Sleep timer"]), @"More shows the stored rows at once, the live ones not in yet");
                                check(!self.mockSheet.loaded, @"(the live rows are not in)");
                                pick(@"Go to radio");
                                after(0.8, ^{
                                    check(!self.sheetGone && ![sg_selected isEqualToString:@"Go to radio"], @"the pick waits for the live rows");
                                    [self.mockSheet giveRows];
                                    [self gone:@"picked Go to radio from the stored rows" selected:@"Go to radio" from:CACurrentMediaTime() finish:finish];
                                });
                            });
                        }];
                    });
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"quick"] || [run isEqualToString:@"quicklate"]) {
        BOOL late = [run isEqualToString:@"quicklate"];
        pick(late ? @"Add to Playlist" : @"Add to Queue");
        CFTimeInterval picked = CACurrentMediaTime();
        after(0.5, ^{ check(!self.sheetShown && !self.sheetGone, @"the sheet stays hidden while the pick waits for its row"); });
        if (!late) {
            [self gone:@"Add to Queue picked before the rows (they came 1.2 s after the sheet)" selected:@"Add to queue" from:picked finish:finish];
            return;
        }
        waitFor(^BOOL { return self.sheetShown; }, 6, ^{
            check(self.sheetShown, [NSString stringWithFormat:@"with no rows in 4 s Spotify's sheet is shown (%.1f s after the pick)", CACurrentMediaTime() - picked]);
            check(!sg_selected, @"nothing was selected");
            finish();
        });
        return;
    }
    if ([run isEqualToString:@"podcast"]) {
        waitFor(^BOOL { return !menuShows(@"Add to Playlist"); }, 4, ^{
            check(!menuShows(@"Add to Playlist"), @"once the rows are in, the quick item this sheet has no row for is gone");
            check(menuShowsAll(@[@"Share", @"Add to Queue", @"More"]), @"the other quick items and More are still there");
            pick(@"More");
            waitFor(^BOOL { return menuShows(@"Go to show"); }, 3, ^{
                check(menuShows(@"Go to show"), @"More holds the podcast's other rows");
                after(0.3, ^{
                    pick(@"Go to show");
                    [self gone:@"picked Go to show" selected:@"Go to show" from:CACurrentMediaTime() finish:finish];
                });
            });
        });
        return;
    }
    if (chapterRun()) {
        // The first menu of an episode: its chapters come, or fail, 3 s after the ⋯, with the Sleep Timer submenu open.
        BOOL found = is(@"chapters");
        pick(@"Sleep Timer");
        waitFor(^BOOL { return menuShows(@"End of Episode"); }, 1, ^{
            check(menuShowsAll(@[@"5 Minutes", @"End of Episode"]), @"the submenu is up before the chapters are in");
            check(!menuShows(@"End of Chapter"), @"with no End of Chapter yet");
            waitFor(^BOOL { return found ? menuShows(@"End of Chapter") : sg_chaptersFailed; }, 5, ^{
                after(1, ^{
                    check(menuShows(@"End of Chapter") == found, found ? @"End of Chapter came into the open submenu" : @"chapters that failed bring no End of Chapter");
                    check(menuShowsAll(@[@"5 Minutes", @"End of Episode"]), @"the other rows are still there");
                    check(!menuShowsAny(@[@"Loading…"]) && !loadingShown(), @"no loading row is left");
                    if (!found) { finish(); return; }
                    pick(@"End of Chapter");
                    after(1, ^{
                        check(sg_timerSet == SGSleepTimerEndOfChapter, @"picking it sets the timer");
                        finish();
                    });
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"close"]) {
        after(0.3, ^{
            [self.front.contextMenuInteraction dismissMenu];
            CFTimeInterval closed = CACurrentMediaTime();
            // The sheet timed alone: the simulator's menu takes a second and more to fade out on its own.
            __block CFTimeInterval took = -1;
            waitFor(^BOOL { if (took < 0 && self.sheetGone) took = CACurrentMediaTime() - closed; return self.sheetGone && !openMenu(); }, 4, ^{
                check(self.sheetGone && took < 1, [NSString stringWithFormat:@"closing with no pick took the hidden sheet away, %.2f s later", took]);
                check(!sg_selected, @"nothing was selected");
                [self tap:^(CFTimeInterval took) {
                    check(took >= 0 && took < 0.5, [NSString stringWithFormat:@"a second tap opens the menu again, %.0f ms after it", took * 1000]);
                    finish();
                }];
            });
        });
        return;
    }
    if ([run isEqualToString:@"again"]) {
        // The ⋯ touched again 0.7 s after the pick, which is still held (kSettle): UIKit's menu is not taken for the
        // row's page, so it stays up, and a third touch opens one too.
        after(0.3, ^{
            pick(@"More");
            waitFor(^BOOL { return menuShows(@"Go to radio"); }, 3, ^{
                pick(@"Go to radio");
                after(0.7, ^{
                    [self tap:^(CFTimeInterval took) {
                        check(took >= 0, @"a touch right after the pick opens the menu");
                        after(1.5, ^{
                            check(openMenu() != nil, @"it is still up 1.5 s later");
                            [self.front.contextMenuInteraction dismissMenu];
                            waitFor(^BOOL { return !openMenu(); }, 3, ^{
                                after(1, ^{
                                    [self tap:^(CFTimeInterval again) {
                                        check(again >= 0, @"and so does the next touch");
                                        finish();
                                    }];
                                });
                            });
                        });
                    }];
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"subpage"]) {
        after(0.3, ^{
            pick(@"Share");
            waitFor(^BOOL { return self.sheetShown && [self.sheet.topViewController.title hasSuffix:@"page"]; }, 4, ^{
                check([sg_selected isEqualToString:@"Share"], [NSString stringWithFormat:@"Spotify's row was tapped (%@)", sg_selected]);
                check(self.sheetShown, @"the sheet is shown, over the player");
                check([self.sheet.topViewController.title hasSuffix:@"page"], [NSString stringWithFormat:@"on the page the row pushed (%@)", self.sheet.topViewController.title]);
                waitFor(^BOOL { return !openMenu(); }, 3, ^{
                    check(!openMenu(), @"the menu is gone");
                    // Closed, the mod's window goes back under the app's.
                    [self.sheet.presentingViewController dismissViewControllerAnimated:NO completion:nil];
                    after(0.6, ^{
                        check(self.view.window.windowLevel > [self.front.window windowLevel] - 1 && !self.sheetWindow, @"the sheet closed, nothing of the mod's stays over the player");
                        UIWindow *host = nil;
                        for (UIWindow *window in self.view.window.windowScene.windows) if ([NSStringFromClass(window.class) isEqualToString:@"SGR26SheetWindow"]) host = window;
                        check(host.windowLevel < self.view.window.windowLevel, [NSString stringWithFormat:@"the mod's window is back under the app's (level %.0f)", host.windowLevel]);
                        finish();
                    });
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"credits"] || [run isEqualToString:@"creditslate"]) {
        after(0.3, ^{
            pick(@"More");
            waitFor(^BOOL { return menuShows(@"View song credits"); }, 3, ^{
                pick(@"View song credits");
                after(3, ^{
                    UIWindow *host = nil;
                    for (UIWindow *window in self.view.window.windowScene.windows) if ([NSStringFromClass(window.class) isEqualToString:@"SGR26SheetWindow"]) host = window;
                    UIViewController *top = self.view.window.rootViewController;
                    if (host.windowLevel > self.view.window.windowLevel) top = host.rootViewController;
                    while (top.presentedViewController) top = top.presentedViewController;
                    SGHarnessCredits *credits = [top isKindOfClass:SGHarnessCredits.class] ? (SGHarnessCredits *)top : nil;
                    UIView *container = credits.presentationController.containerView;
                    check(credits.names.window && container.alpha == 1 && container.userInteractionEnabled, @"the row's own page is shown the first time, with what it holds");
                    check(!openMenu(), @"the menu is gone");
                    [credits.presentingViewController dismissViewControllerAnimated:YES completion:nil];
                    after(2, ^{
                        check(!host.rootViewController.presentedViewController && host.windowLevel < self.view.window.windowLevel, @"closed, Spotify's hidden sheet goes and the mod's window is back under the app's");
                        finish();
                    });
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"sleep"] || [run isEqualToString:@"sleeppresent"] || [run isEqualToString:@"sleepwrapped"]) {
        BOOL presents = ![run isEqualToString:@"sleep"];
        after(0.3, ^{
            pick(@"More");
            waitFor(^BOOL { return menuShows(@"Sleep timer"); }, 3, ^{
                pick(@"Sleep timer");
                // The menu goes, the row fires on the hidden sheet, and the page's rows open as a menu of their own.
                waitFor(^BOOL { return menuShows(@"5 minutes"); }, 6, ^{
                    // The pushed page has Spotify's heading; the presented mock sheet has none, so the row's title stands for it.
                    check(menuShowsAll(@[@"Back", @"1 minute", @"5 minutes"]) && menuShows(presents ? @"Sleep timer" : @"Stop audio in"),
                          @"Sleep timer's page opens as a menu of its own, under its heading, with Back");
                    check([sg_selected isEqualToString:@"Sleep timer"], [NSString stringWithFormat:@"Spotify's Sleep timer row was tapped (%@)", sg_selected]);
                    check(!self.sheetShown, @"Spotify's sheet stays hidden");
                    if (presents) {
                        UIViewController *sleepSheet = self.sleepSheet;
                        UIView *container = sleepSheet.presentationController.containerView;
                        // With the card gone (sleepwrapped) there is no hidden sheet to go up from: it stays in the app's window.
                        check(sleepSheet.viewIfLoaded.window != nil && ((is(@"sleepwrapped") || is(@"sleepback")) || sleepSheet.viewIfLoaded.window != self.view.window),
                              @"the sleep timer's own sheet is up (in the mod's window while the card is there)");
                        check(container.alpha == 0 && !container.userInteractionEnabled, @"and hidden, taking no touches");
                    } else {
                        check([self.sheet.topViewController.title isEqualToString:@"Stop audio in"], @"the options page is pushed in the hidden sheet");
                    }
                    check(sg_spotifyTaps == 1, @"Spotify's ⋯ action ran only once");
                    pick(@"5 minutes");
                    CFTimeInterval picked = CACurrentMediaTime();
                    waitFor(^BOOL { return !openMenu() && self.sheetGone && !self.sleepSheet.viewIfLoaded.window; }, 6, ^{
                        check([sg_selected isEqualToString:@"5 minutes"], [NSString stringWithFormat:@"the page's 5 minutes was picked (%@)", sg_selected]);
                        check(self.sheetGone && !self.sleepSheet.viewIfLoaded.window, [NSString stringWithFormat:@"the page and the sheet went, unseen, %.2f s later", CACurrentMediaTime() - picked]);
                        check(self.front.userInteractionEnabled, @"the mod's ⋯ still takes touches");
                        finish();
                    });
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"sleepback"]) {
        after(0.3, ^{
            pick(@"More");
            waitFor(^BOOL { return menuShows(@"Sleep timer"); }, 3, ^{
                pick(@"Sleep timer");
                waitFor(^BOOL { return menuShows(@"5 minutes"); }, 6, ^{
                    check(self.sheetGone, @"Spotify took its card down for the timer's sheet");
                    // Back once the times have been read, as a person does: past kPageWait (4 s), when nothing of the
                    // pick holds the menu's session any more. Picked at once, the pick's own wait held it alive and hid
                    // that the menu then never came back (Spotify 9.1.90, iOS 26.3 simulator).
                    after(4.5, ^{
                        pick(@"Back");
                        waitFor(^BOOL { return menuShows(@"More") && !menuShows(@"5 minutes"); }, 5, ^{
                            check(menuShows(@"More"), @"Back, 4.5 s after the times came, opens the menu again though the card is gone");
                            check(!self.sleepSheet.viewIfLoaded.window, @"and the timer's sheet went");
                            waitFor(^BOOL { return sg_spotifyTaps == 2; }, 4, ^{
                                check(sg_spotifyTaps == 2, [NSString stringWithFormat:@"a fresh card was asked for (%lu taps)", (unsigned long)sg_spotifyTaps]);
                                finish();
                            });
                        });
                    });
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"pagepopup"]) {
        after(0.3, ^{
            pick(@"More");
            waitFor(^BOOL { return menuShows(@"Voice language"); }, 3, ^{
                pick(@"Voice language");
                // The menu goes, the row fires, its page is pushed hidden and its rows open as a menu of their own.
                waitFor(^BOOL { return menuShows(@"German"); }, 5, ^{
                    check(menuShowsAll(@[@"Choose a voice", @"Back", @"English", @"German", @"French"]), @"the page's rows open as a menu of their own, under its heading, with Back");
                    UIAction *english = (UIAction *)sg_elements[@"English"];
                    check(english.state == UIMenuElementStateOn, @"the page's picked row is checked");
                    check(!self.sheetShown, @"Spotify's sheet stays hidden, on the page");
                    NSDictionary *learned = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"spotifyglass.redesign.player.menuPageRows"];
                    check([learned[@"track"] containsObject:@"Voice language"], [NSString stringWithFormat:@"Voice language is kept as a row that opens a page (%@)", learned]);
                    pick(@"Back");
                    waitFor(^BOOL { return menuShows(@"More"); }, 4, ^{
                        check(menuShows(@"More") && !menuShows(@"German"), @"Back opens the menu again");
                        check([self.sheet.topViewController isKindOfClass:_TtC24ContextMenu_InternalImpl25ContextMenuViewController.class], @"and the page is popped off the hidden sheet");
                        pick(@"More");
                        waitFor(^BOOL { return menuShows(@"Voice language"); }, 3, ^{
                            pick(@"Voice language");
                            waitFor(^BOOL { return menuShows(@"German"); }, 6, ^{
                                check(menuShowsAll(@[@"English", @"German"]) && !menuShows(@"Back"), @"picked again, its page's stored rows open at once as a submenu of More");
                                pick(@"German");
                                CFTimeInterval picked = CACurrentMediaTime();
                                waitFor(^BOOL { return !openMenu() && self.sheetGone; }, 6, ^{
                                    check([sg_selected isEqualToString:@"German"], [NSString stringWithFormat:@"German was picked on the page (%@)", sg_selected]);
                                    check(self.sheetGone, [NSString stringWithFormat:@"the sheet went, unseen, %.2f s later", CACurrentMediaTime() - picked]);
                                    check(sg_spotifyTaps == 1, @"Spotify's ⋯ action ran only once");
                                    NSDictionary *pages = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"spotifyglass.redesign.player.menuPages"];
                                    NSMutableArray<NSString *> *ticked = [NSMutableArray array];
                                    for (NSDictionary *page in pages.allValues)
                                        for (NSDictionary *row in page[@"rows"]) if ([row[@"checked"] boolValue]) [ticked addObject:row[@"title"]];
                                    check([ticked isEqualToArray:@[@"German"]], [NSString stringWithFormat:@"the next menu has the check on German (%@)", ticked]);
                                    finish();
                                });
                            });
                        });
                    });
                });
            });
        });
        return;
    }
    if ([run isEqualToString:@"customize"]) {
        pick(@"Customize Player");
        check(sg_customized == 1, @"Customize Player ran once");
        [self gone:@"picked Customize Player" selected:nil from:CACurrentMediaTime() finish:finish];
        return;
    }
    check(NO, [NSString stringWithFormat:@"no scenario %@", run]);
    finish();
}

@end

@interface SGHarnessApp : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation SGHarnessApp
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    sg_player = [SGHarnessPlayer new];
    self.window.rootViewController = sg_player;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

// Before every %ctor, so the redesign's gate reads on; and no rows stored from an earlier run.
__attribute__((constructor(101))) static void sgr_harnessDefaults(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:YES forKey:@"spotifyglass.redesign"];
    // Below iOS 26 (the iOS 16 simulator) the redesign runs only as untested, and a run that exits at once must not count
    // as a launch that hung (Core/SGUIMode.m).
    [defaults setBool:YES forKey:@"spotifyglass.redesign.untested"];
    [defaults removeObjectForKey:@"spotifyglass.redesign.untested.starting"];
    for (NSString *key in defaults.dictionaryRepresentation.allKeys) {
        if ([key hasPrefix:@"spotifyglass.redesign.player.menu"]) {
            [defaults removeObjectForKey:key];
        }
    }
    if (is(@"gotoold")) {
        [defaults setObject:@[@[@{@"title": @"Zum Album", @"enabled": @YES, @"identifier": @"36"}, @{@"title": @"Zum Künstler", @"enabled": @YES, @"identifier": @"38"},
                                @{@"title": @"Row 1", @"enabled": @YES, @"identifier": @"60"}]] forKey:@"spotifyglass.redesign.player.menuRows.track"];
    }
    sg_elements = [NSMutableDictionary dictionary];
    Method make = class_getClassMethod(UIAction.class, @selector(actionWithTitle:image:identifier:handler:));
    sg_actionWithTitle = method_setImplementation(make, (IMP)recordAction);
    Method menu = class_getClassMethod(UIMenu.class, @selector(menuWithTitle:image:identifier:options:children:));
    sg_menuWithTitle = method_setImplementation(menu, (IMP)recordMenu);
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(SGHarnessApp.class));
    }
}
