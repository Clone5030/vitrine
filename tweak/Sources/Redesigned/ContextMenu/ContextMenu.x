// The redesign's ⋯ as an owned dropdown. Spotify's sheet remains the source of live actions.
//
// The player's ⋯ is a pull-down button of the mod's (SGRMenuFront) and its sheet lives in a window of the
// mod's (SGRSheetWindow); everything below about opening the menu over a sheet already up is a page's ⋯.
//
// The sheet is ContextMenu_InternalImpl.ContextMenuViewController, presented on its own or as the root of
// ContextMenuNativeNavigationController; its rows are a table sized to its content (Shared/Player/
// SpeedPitchMenu.x and harness/menu say more), each a ContextMenuTableViewCell whose only ivar is the
// containedView Spotify draws the row in (nm on 9.1.78). So a row is read off the cell it fills -- its words
// from its labels, its glyph from its image view or else drawn off the small view at its leading edge -- and
// picked through the table's own delegate, as a tap on it would be.
//
// What UIKit does was checked in the simulator against harness/system-menu/ (iOS 27): a presentation's
// container exists from the presented controller's viewWillAppear: on, not when presentViewController: returns,
// so that is where the sheet is hidden; a menu asked for while the sheet's presentation is still under way
// comes up only some of the time (most of the time on a first showing, not on a second right after a first),
// and the presentation takes 0.2 s and more to end even unanimated, so the menu is asked for a turn after
// viewWillAppear: and, when that does not come, again from the presentation's completion, the sheet going up
// unanimated for that to be soon; -performPrimaryAction brings the menu up over the hidden sheet and calls
// willDisplayMenuForConfiguration: before it returns; a pick runs the action's handler before
// willEndForConfiguration:, so by the end of the menu's dismissal it is known whether there was one; a deferred
// element in a submenu is asked for its items when that submenu opens, not with the menu, so More's rows are
// not kept from one menu to the next: by the time More is opened the sheet has nearly always read them.
#import <objc/message.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "SGRContextMenuRows.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/ArtistBlock/ArtistBlock.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/LyricsTranslation/BatchTranslation.h"
#import "ContextMenu.h"
#import "ContextMenuNative26.h"
#import "SGRDropdownController.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Playlist/Playlist.h"

// After a pick of Spotify's, how long its sheet has to start going, or to push a page of its own (which shows
// it at once), before it is taken to have stayed up for some other reason and is shown.
static const NSTimeInterval kSettle = 1;
static NSString *const kDJPreviewRowsChanged = @"Vitrine.Dropdown.DJPreviewRowsChanged";
// How often the sheet is asked for its rows until it has them.
static const NSTimeInterval kRowsPoll = 0.1;
// How long a pick made before the sheet has its live rows waits for them before the sheet is shown, and a menu before it
// says that they did not load.
static const NSTimeInterval kQuickWait = 4;
// How long the player's menu waits for Spotify's sheet once its ⋯ action has been run for it.
static const NSTimeInterval kRequestWindow = 3;
// How long a row that opens a page of Spotify's (Sleep timer's times) has for the page to come and show its rows.
static const NSTimeInterval kPageWait = 4;

static NSString *const kSheetClass = @"_TtC24ContextMenu_InternalImpl25ContextMenuViewController";
static NSString *const kTopMenu = @"com.vitrine.systemmenu.top";
static NSString *const kQuickMenu = @"com.vitrine.systemmenu.quick";
static NSString *const kMoreMenu = @"com.vitrine.systemmenu.more";
// The last complete set of Spotify's rows for each kind of sheet, for More to show before the live ones come.
static NSString *const kStoredRowsKey = @"spotifyglass.redesign.player.menuRows";
// The rows seen to open a page of Spotify's, by title, for each kind of sheet: More shows them as submenus from then on.
static NSString *const kPageRowsKey = @"spotifyglass.redesign.player.menuPageRows";
// The rows a page of Spotify's had when it was last read, by kind and row, so its menu opens at once the next time,
// before Spotify has brought the page (Sleep timer's takes half a second): {"title": heading, "rows": [[title, subtitle]]}.
static NSString *const kPageMenusKey = @"spotifyglass.redesign.player.menuPages";
// The rows seen to open a page that is no menu (Show Spotify Code, View song credits), by kind: from then on such a page
// is left to come up as Spotify's, with its own animation, never held hidden first.
// The key before (menuPlainRows) also holds rows learned by mistake from a menu of UIKit's own, so it is not read.
static NSString *const kPlainRowsKey = @"spotifyglass.redesign.player.menuPlainRows2";
// Sleep timer's item number (9.1.78), a submenu from the start.
static NSString *const kSleepTimerItem = @"51";

static char kAnchorKey, kFrontKey, kPlacedKey, kSessionKey, kSpecialRowsKey, kPresenterDimmerKey;

@class SGRMenuSession;
static void pageKinds(UIView *button, SGRMenuSession *session);
static void specialKinds(UIView *source, SGRMenuSession *session);
static NSNotificationName const kSortRowsChanged = @"Vitrine.PlaylistSort.RowsChanged";
@class SGRMenuAnchor;
static SGRMenuAnchor *anchorIn(UIView *host);
@class SGRMenuFront;
static void openFreshMenu(SGRMenuFront *front);
// The session whose pick is being fired on its hidden sheet, for a page the row pushes inside the sheet.
static __weak SGRMenuSession *sg_firing;
// The menu asking Spotify for its sheet, and when: the next presentation is that sheet. Held until the sheet comes or
// kRequestWindow is over: a menu closed before that is let go by its button, with a pick still waiting for the sheet or
// the sheet still to be dropped as it comes.
static SGRMenuSession *sg_requesting;
// Hold an explicit source request even if the user dismisses its loading panel.
static SGRMenuSession *sg_pendingSpecial;
static __weak SGRMenuSession *sg_dispatchingSpecial;
static CFTimeInterval sg_requestedAt;
// The session whose sheet is in the mod's own window, and the presentation the mod is making itself.
static __weak SGRMenuSession *sg_hosted;
static BOOL sg_redirecting;
static __weak UIView *sg_playlistSortSource;
static CFTimeInterval sg_playlistSortAt;

void SGRNotePlaylistSortSource(UIView *button) {
    if (!SGBelowiOS26() || !button.window) return;
    sg_playlistSortSource = button;
    sg_playlistSortAt = CACurrentMediaTime();
}

static UIView *takePlaylistSortSource(void) {
    UIView *button = sg_playlistSortSource;
    sg_playlistSortSource = nil;
    return button.window && CACurrentMediaTime() - sg_playlistSortAt <= kRequestWindow ? button : nil;
}

// A picker inside Spotify's Navigation sheet, or presented directly. Never
// count an unrelated context menu or a Library picker without a Sort claim.
static UIViewController *sortPickerIn(UIViewController *controller) {
    if (!controller) return nil;
    Class picker = NSClassFromString(@"SPTSortingFilteringPickerViewController");
    if (picker && [controller isKindOfClass:picker]) return controller;
    for (UIViewController *child in controller.childViewControllers) {
        UIViewController *found = sortPickerIn(child);
        if (found) return found;
    }
    return nil;
}
// A page a row presented as a sheet of its own (Sleep timer's), kept hidden while the menu shows its rows.
static __weak UIViewController *sg_pageSheet;
// The player's quick items: what the item says, its symbol, the title of Spotify's row it fires (compared
// without case) and that row's item number, the accessibility identifier of its Encore ListRow on 9.1.78. The
// number is matched first, so a sheet in another language still finds them; the title is the fallback.
static NSArray<NSArray<NSString *> *> *quickItems(void) {
    return @[@[SGL(@"Share"), @"square.and.arrow.up", @"share", @"9"],
             @[SGL(@"Add to Playlist"), @"text.badge.plus", @"add to playlist", @"19"],
             @[SGL(@"Add to Queue"), @"text.line.last.and.arrowtriangle.forward", @"add to queue", @"11"]];
}

// Spotify's switch for lyrics in the player, kept with the quick items: its row's name here, and its item numbers, one for
// each state. Its title says the state too and is translated ("Lyrics • On"), so only the numbers are matched.
static NSString *const kLyricsRow = @"lyrics", *const kLyricsOffNumber = @"28", *const kLyricsOnNumber = @"29";

// Which quick items (their rows' titles) the last sheet of each kind had.
static NSMutableDictionary<NSString *, NSArray<NSString *> *> *sg_quickSeen;

#pragma mark - the sheet

// Spotify's ContextMenuViewController in what was presented: itself, the root of its navigation controller, or
// a child of a controller wrapped around either.
// Matched by class, not by name: NSStringFromClass gives a Swift class's readable name ("Module.Class") on
// iOS 27, never the mangled one kSheetClass holds.
static UIViewController *sheetIn(UIViewController *presented) {
    static Class sheetClass;
    if (!sheetClass) sheetClass = NSClassFromString(kSheetClass);
    if (!presented) return nil;
    if ([presented isKindOfClass:sheetClass] || [presented isKindOfClass:SGRLibraryCreateSheetClass()]) return presented;
    if ([presented isKindOfClass:UINavigationController.class]) {
        UIViewController *root = ((UINavigationController *)presented).viewControllers.firstObject;
        if ([root isKindOfClass:sheetClass] || [root isKindOfClass:SGRLibraryCreateSheetClass()]) return root;
    }
    for (UIViewController *child in presented.childViewControllers) {
        UIViewController *sheet = sheetIn(child);
        if (sheet) return sheet;
    }
    return nil;
}

// Whether what is presented is a ⋯ sheet, or Spotify's sheet container still empty: that one gets its sheet only as it
// appears.
static BOOL mayHoldSheet(UIViewController *presented) {
    if (sheetIn(presented)) return YES;
    Class container = SGRSwiftClass(@"NavigationUI_SheetImpl", @"ContainerViewController");
    return container && [presented isKindOfClass:container] && !presented.childViewControllers.count;
}

static UITableView *tableIn(UIView *root, int depth) {
    if ([root isKindOfClass:UITableView.class]) return (UITableView *)root;
    if (!root || depth > 5) return nil;
    for (UIView *child in root.subviews) {
        UITableView *table = tableIn(child, depth + 1);
        if (table) return table;
    }
    return nil;
}

static NSInteger rowCount(UITableView *table) {
    NSInteger rows = 0;
    for (NSInteger section = 0; section < table.numberOfSections; section++) rows += [table numberOfRowsInSection:section];
    return rows;
}


// Fires a control as a tap on it would: its primary action's handlers if it has any, else its touch up inside
// ones (the mod's own watchers left out of the count), else its accessibility activation. What it did, for the log.
static NSString *fireControl(UIControl *control) {
    if (!control) return @"nothing to fire";
    __block UIControlEvents events = 0;
    if ([control respondsToSelector:@selector(enumerateEventHandlers:)]) {
        [control enumerateEventHandlers:^(UIAction *action, id target, SEL selector, UIControlEvents handled, BOOL *stop) {
            // The mod's own watcher of the ⋯ (Shared/Player/SpeedPitchMenu.x) is not Spotify's action.
            if (!action && SGClassEndsWith([target class], @"TapWatcher")) return;
            events |= handled;
        }];
    }
    if (events & UIControlEventPrimaryActionTriggered) {
        [control sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
        return [NSString stringWithFormat:@"%@'s primary action", NSStringFromClass(control.class)];
    }
    if (events & UIControlEventTouchUpInside) {
        [control sendActionsForControlEvents:UIControlEventTouchUpInside];
        return [NSString stringWithFormat:@"%@'s touch up inside", NSStringFromClass(control.class)];
    }
    BOOL done = [control accessibilityActivate];
    return [NSString stringWithFormat:@"%@'s accessibility activation (%@, events 0x%lx)", NSStringFromClass(control.class), done ? @"taken" : @"refused", (unsigned long)events];
}

// Picks the row as a tap would; a row that answers to no delegate is tapped through the first control in it.
// Only the cells on screen exist, so a row further down is scrolled to first (the table is hidden).
static void selectRow(UITableView *table, NSIndexPath *path) {
    id<UITableViewDelegate> delegate = table.delegate;
    if ([delegate respondsToSelector:@selector(tableView:willSelectRowAtIndexPath:)]) path = [delegate tableView:table willSelectRowAtIndexPath:path];
    if (!path) return;
    if ([delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) {
        [table selectRowAtIndexPath:path animated:NO scrollPosition:UITableViewScrollPositionNone];
        [delegate tableView:table didSelectRowAtIndexPath:path];
        return;
    }
    UITableViewCell *cell = [table cellForRowAtIndexPath:path];
    if (!cell && path.section < table.numberOfSections && path.row < [table numberOfRowsInSection:path.section]) {
        [table scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
        [table layoutIfNeeded];
        cell = [table cellForRowAtIndexPath:path];
    }
    UIControl *control = (UIControl *)SGFirstView(cell, ^BOOL(UIView *view) {
        return [view isKindOfClass:UIControl.class] && view.userInteractionEnabled;
    });
    SGLog(@"system menu: the sheet's table has no didSelect, so %@ (row %ld%@)", fireControl(control), (long)path.row, cell ? @"" : @", no cell");
}

// The mod's own rows in the table's header or footer view: the view itself or its children, controls of the
// mod's (SG…) with a label. Spotify's own header (the track it is for) is not one.
static NSArray<UIControl *> *modRowsIn(UIView *slot) {
    if (!slot || slot.bounds.size.height < 1) return @[];
    NSMutableArray<UIControl *> *rows = [NSMutableArray array];
    for (UIView *view in [slot isKindOfClass:UIControl.class] ? @[slot] : slot.subviews) {
        if ([view isKindOfClass:UIControl.class] && SGRContextMenuShows(view) && view.accessibilityLabel.length
            && SGClassStartsWith(view.class, @"SG")) [rows addObject:(UIControl *)view];
    }
    return rows;
}

// A page's rows that are no table (Voice language's): Encore's list rows, each a control, top to bottom.
static NSArray<UIControl *> *listRowsIn(UIView *root) {
    NSMutableArray<UIControl *> *rows = [NSMutableArray array];
    SGForEachView(root, ^(UIView *view) {
        if (![view isKindOfClass:UIControl.class] || !SGClassNamed(view.class, @"ListRow") || !SGRContextMenuShowsIn(view, root)) return;
        for (UIView *outer in rows) if ([view isDescendantOfView:outer]) return;
        [rows addObject:(UIControl *)view];
    });
    [rows sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ya = [a convertRect:a.bounds toView:root].origin.y, yb = [b convertRect:b.bounds toView:root].origin.y;
        return ya < yb ? NSOrderedAscending : ya > yb ? NSOrderedDescending : NSOrderedSame;
    }];
    return rows;
}

// The words at the top of a page of Spotify's sheet ("Stop audio in").
static NSString *headingIn(UIView *root) {
    __block NSString *heading = nil;
    SGFirstView(root, ^BOOL(UIView *view) {
        if (![view.accessibilityIdentifier isEqualToString:@"Components.UI.ContextMenuHeading.Label"]) return NO;
        heading = view.accessibilityLabel.length ? view.accessibilityLabel : SGRContextMenuLabels(view).firstObject.text;
        return heading != nil;
    });
    return heading;
}

static UIViewController *outermost(UIViewController *controller) {
    while (controller.parentViewController) controller = controller.parentViewController;
    return controller;
}

// The page sheet kept hidden (sg_pageSheet), hidden again as it lays out and appears: its container exists from
// viewWillAppear: on, before it has drawn a frame.
static void hidePageSheet(UIViewController *controller) {
    UIViewController *page = sg_pageSheet;
    if (!page || outermost(controller) != page) return;
    UIView *container = page.presentationController.containerView;
    container.alpha = 0;
    container.userInteractionEnabled = NO;
}

static BOOL sessionHides(UIViewController *sheet);

BOOL SGRSystemMenuHolds(UIViewController *sheet) {
    if (!SGBelowiOS26()) return SGRSystemMenuHoldsIOS26(sheet);
    return (sg_pageSheet && sheet == sg_pageSheet) || sessionHides(sheet);
}

static NSString *pageMenuIdentifier(NSString *title) {
    return [@"com.vitrine.systemmenu.page." stringByAppendingString:title ?: @""];
}

static NSString *controllersIn(UIViewController *presented);

static UIMenu *inlineGroup(NSArray<UIMenuElement *> *children) {
    return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:children];
}

#pragma mark - one menu

@class SGRMenuAnchor;

// One ⋯ tap: the sheet Spotify presented, the anchor the menu comes from, and what was picked.
//
// The player's ⋯ (`direct`) opens its menu itself, from a button of the mod's over Spotify's ⋯ (SGRMenuFront),
// before Spotify has done anything: Spotify's sheet is asked for (requestSheet, Spotify's ⋯ action run from
// code) once the menu is up, and presented in a window of the mod's own under the app's (adoptSheet), unseen,
// for its rows and to run them. A page's ⋯ is the other way round: Spotify's sheet comes first, from its tap,
// and the menu is opened over it, hidden (takeOver, open).
@interface SGRMenuSession : NSObject
@property (nonatomic) BOOL direct;
@property (nonatomic) BOOL libraryCreate;
@property (nonatomic) BOOL playlistSort;
@property (nonatomic, weak) UIView *specialNativeSource;
@property (nonatomic) BOOL moreSortResolved, moreSortVisible;
@property (nonatomic, strong) SGRMenuSession *transitionParent;
@property (nonatomic) BOOL waitingForSortTransition;
@property (nonatomic, strong) UIView *moreSortSource;
@property (nonatomic, copy) NSString *moreSortTitle;
// The mod's button over the player's ⋯ this menu was opened from, to open a fresh menu from when Spotify's sheet has gone.
@property (nonatomic, weak) UIView *front;
// Spotify's ⋯ (direct), whose action brings its sheet up, and the controller Spotify presented that sheet from.
@property (nonatomic, weak) UIControl *spotify;
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, weak) UIViewController *presented;
@property (nonatomic, weak) SGRMenuAnchor *anchor;
@property (nonatomic, copy) SGRMenuItems items;
@property (nonatomic, copy) NSString *kind;
// A page's: the rows stored for its kind of page, when none are stored for the page itself (kind).
@property (nonatomic, copy) NSString *fallbackKind;
@property (nonatomic) BOOL displayed, revealed, ended, opened;
// A page's ⋯ touched with no rows stored for it: the menu waits for Spotify's rows and opens whole, from code, rather
// than on the system's loading row.
@property (nonatomic) BOOL openWhenRead;
@property (nonatomic, copy) void (^pick)(void);
// When the ⋯ was touched (0 for a pinned ⋯, whose touch is the Kit's) and when the sheet was taken over, for
// the log of where the time to the menu goes.
@property (nonatomic) CFTimeInterval touchedAt, takenAt;
- (void)open;
- (void)tryEarly;
- (void)present;
- (void)shown;
- (void)reveal;
- (void)revealPage;
- (void)hide;
- (void)restorePresenterDimmers;
- (void)menuEnded;
- (UIView *)container;
- (void)requestSheet;
- (void)adoptSheet:(UIViewController *)presented from:(UIViewController *)presenter completion:(void (^)(void))completion;
- (void)rowPresented;
// A row picked (`fire:` or a submenu opening) pushed `page` inside the hidden sheet or presented it: whether the
// session keeps it hidden to read its rows into the menu (pageArrived, once it is in).
- (BOOL)takePage:(UIViewController *)page presented:(BOOL)presented;
- (void)pageArrived;
- (UIMenu *)livePageMenu;
- (void)closePage:(dispatch_block_t)then;
- (BOOL)readPage;
- (BOOL)isDJPreviewPage:(NSString *)title;
- (void)refreshDJPreviewRows;
- (void)watchDJPreviewPage;
- (void)activateDJPreview:(SGRSheetRow *)row;
- (BOOL)beginDJPickerTransition;
- (void)readNativePlaySlots;
- (void)activateDJRootPreview:(SGRSheetRow *)row;
- (void)hidePage;
- (UIMenu *)ownedMenu;
- (void)captureMoreSort;
- (BOOL)beginMoreSortTransition;
- (void)startMoreSortTransition;
- (BOOL)beginSpecial;
- (void)completeSpecialRows;
- (BOOL)isMoreSortTitle:(NSString *)title identifier:(NSString *)identifier;
- (BOOL)showOwnedMenu:(UIMenu *)menu;
- (void)showSheetIfNoMenu;
- (void)sheetArrived;
- (NSArray<UIMenuElement *> *)unavailable;
- (void)refreshMore;
// The rows stored for this menu's kind, nil when none are.
- (NSArray<UIMenuElement *> *)storedElements;
@end

// An invisible button over the ⋯ that only hosts the menu. It takes touches only while the menu is up
// (UIKit will not present a menu from a view that takes none), so a tap on the ⋯ reaches the ⋯.
@interface SGRMenuAnchor : UIButton
@property (nonatomic, strong) SGRMenuSession *session;
@end

// The player's ⋯ as a pull-down button of the mod's own: an invisible button over
// Spotify's ⋯ that takes its touches and opens the menu on touch down, as UIKit opens any button's menu, so the
// menu waits for nothing of Spotify's and Spotify's ⋯ action does not run on the tap. Its menu is made afresh
// as it opens, with a session of its own.
@interface SGRMenuFront : SGRMenuAnchor
@property (nonatomic) BOOL libraryCreate;
@property (nonatomic, weak) UIControl *spotify;
@property (nonatomic, copy) SGRMenuItems items;
@property (nonatomic, copy) SGRMenuKind kind;
@end

@implementation SGRMenuAnchor

@end

static void openFreshMenu(SGRMenuFront *front);

@implementation SGRMenuFront

- (BOOL)accessibilityActivate {
    if (!self.enabled) return NO;
    if (!SGRDropdownIsPresentingFrom(self)) openFreshMenu(self);
    return YES;
}



- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (SGRDropdownIsPresentingFrom(self)) return;
    openFreshMenu(self);
    if (touches.count == 1) SGRDropdownBeginSourceTouch(self, touches.anyObject);
}

// Source cleanup stays on the control; only raw event cancellation ends
// the presentation's separate contact.
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    if (!self.session) [self sendActionsForControlEvents:UIControlEventTouchUpOutside];
}

@end


#pragma mark - the mod's window for Spotify's sheet

// The player's menu is a presentation of UIKit's own from the player, so while it is up nothing else can be
// presented there: Spotify's sheet, asked for once the menu is up, would be turned down (simulator, iOS 27). It is
// presented instead in a window of the mod's under the app's, where it lays out and gets its rows unseen. Shown,
// the window comes up over the app's until the sheet is gone. A touch that lands on nothing of the sheet's goes
// through it.
@interface SGRSheetWindow : UIWindow
@end
@implementation SGRSheetWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self || hit == self.rootViewController.viewIfLoaded ? nil : hit;
}
@end

static SGRSheetWindow *sg_host;

static SGRSheetWindow *hostWindow(UIWindowScene *scene) {
    if (!scene) return nil;
    if (sg_host.windowScene != scene) {
        sg_host = [[SGRSheetWindow alloc] initWithWindowScene:scene];
        UIViewController *root = [UIViewController new];
        root.view.backgroundColor = UIColor.clearColor;
        sg_host.rootViewController = root;
        sg_host.backgroundColor = UIColor.clearColor;
        sg_host.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    }
    sg_host.windowLevel = UIWindowLevelNormal - 1;
    sg_host.hidden = NO;
    return sg_host;
}

// The mod's window over the app's while the sheet in it is shown, and back under once it is gone.
static void lowerWhenEmpty(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (sg_host.windowLevel < UIWindowLevelNormal) return;
        if (sg_host.rootViewController.presentedViewController) {
            lowerWhenEmpty();
            return;
        }
        sg_host.windowLevel = UIWindowLevelNormal - 1;
    });
}

BOOL SGRSystemMenuShowsSheet(void) {
    if (!SGBelowiOS26()) return SGRSystemMenuShowsSheetIOS26();
    return sg_host.windowLevel > UIWindowLevelNormal && sg_host.rootViewController.presentedViewController;
}

// Spotify's sheet, asked for and not shown. In a wide window UIKit takes it from the mod's window into Spotify's (simulator, iOS 27).
static BOOL sessionHides(UIViewController *sheet) {
    SGRMenuSession *session = sg_hosted;
    return session.presented && session.presented == sheet && !session.revealed;
}

static void raiseHost(UIWindow *window) {
    // There it would come up under the sideways player.
    if (window && window != sg_host) SGRPlayerShowLandscape(NO);
    if (!window || window != sg_host || sg_host.windowLevel >= UIWindowLevelNormal) return;
    // Over the landscape player (PlayerLandscape.x) too, which stays: Spotify takes this sheet down when the scene turns.
    sg_host.windowLevel = UIWindowLevelNormal + 2;
    lowerWhenEmpty();
}


@implementation SGRMenuSession {
    // The sheet's rows in its groups (the mod's header rows, each section, the mod's footer rows), nil until
    // the sheet has them; read once.
    NSArray<NSArray<SGRSheetRow *> *> *_groups;
    __weak UITableView *_table;
    // Run once the rows are read: More's items, a quick pick waiting for its row.
    NSMutableArray<dispatch_block_t> *_whenRead;
    // A quick pick is waiting for the rows, which keeps the poll going after the menu has gone.
    BOOL _waiting;
    // The quick row as the menu shows it, to know whether the rows changed it.
    NSString *_quickShown;
    NSTimer *_poll;
    CFTimeInterval _openedAt, _askedAt;
    NSUInteger _sortReadAttempts;
    NSMapTable<UIView *, NSNumber *> *_hiddenDimmers;
    NSMapTable<UIView *, NSArray *> *_presenterDimmers;
    NSArray<SGRSheetRow *> *_nativePlayRows;
    NSTimer *_nativePlayPoll;
    // The menu is asked for while the sheet's presentation is still under way, which UIKit takes only some of
    // the time; if it does not come, it is asked for again once the sheet is up.
    // Direct: Spotify's sheet asked for, and when; it did not come; the menu closed with nothing for it to do,
    // so it goes as it comes; a row picked on it presented something of Spotify's.
    BOOL _requested, _failed, _dropOnArrival, _rowPresented, _arrived;
    CFTimeInterval _requestedAt;
    // The row fired last (fire:), whose page, should it open one, is shown as a menu of its own.
    SGRSheetRow *_firedRow;
    // A page of Spotify's a row opened, kept hidden: the row, the page (pushed inside the sheet or presented as a sheet of
    // its own), its rows and heading as read, and the poll for them. The page's rows open as a menu of their own from the ⋯.
    SGRSheetRow *_pageRow;
    __weak UIViewController *_page;
    BOOL _pagePresented, _djPickerHosted;
    NSArray<SGRSheetRow *> *_pageRows;
    NSString *_pageTitle;
    NSTimer *_pagePoll;
    // The menu closed with nothing picked (a page still on its way goes as it comes); a menu opened again from code, for
    // a page or back from one, not up yet.
    BOOL _menuGone;
    // The row of a page picked from its stored rows (a submenu) before the page came, to pick on it once it has; the row
    // fired opens a page that is no menu; when the page came.
    NSString *_pagePick;
    BOOL _firedPlain;
    CFTimeInterval _pageCameAt;
}

- (UIViewController *)sheet {
    return self.playlistSort ? sortPickerIn(self.presented) : sheetIn(self.presented);
}

// The presentation's container, which the sheet is hidden in. Asked of the controller UIKit presented: a
// controller inside it (the sheet, taken over as it appeared inside one of Spotify's) would answer with a
// presentation controller of its own, made then, holding nothing.
- (UIView *)container {
    UIViewController *outer = self.presented;
    while (outer.parentViewController) outer = outer.parentViewController;
    return outer.presentationController.containerView;
}

- (void)open {
    if (self.opened) return;
    self.opened = YES;
    SGRMenuAnchor *anchor = self.anchor;
    if (!anchor.window || !self.presented.presentingViewController) {
        SGLog(@"system menu: the ⋯ left the screen before its menu could open, Spotify's sheet shown");
        [self reveal];
        return;
    }
    _openedAt = CACurrentMediaTime();
    // A turn later, so the menu never comes up in the same turn as the touch that opened Spotify's sheet.
    dispatch_async(dispatch_get_main_queue(), ^{ [self present]; });
}

- (void)tryEarly {
    // Owned presentation starts only once the source sheet is ready. Trying
    // during UIKit's own presentation caused duplicate open/restart cycles.
}

// The menu up from the anchor, at once, with what needs nothing of the sheet; Spotify's rows are read after it is
// asked for, so the time they take is not the menu's.
- (void)present {
    if (self.displayed || self.ended || self.revealed) return;
    if (self.playlistSort && ![self readRows]) {
        // The sorting picker often builds its list after presentation. Keep
        // the native sheet hidden while it loads, never substitute fake rows.
        if (++_sortReadAttempts <= 12 && self.presented.presentingViewController && self.anchor.window) {
            __weak SGRMenuSession *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf present];
            });
        } else {
            [self reveal];
        }
        return;
    }
    if ([self.sheet isKindOfClass:SGRLibraryCreateSheetClass()] && ![self readRows]) {
        [self reveal];
        return;
    }
    if (!_whenRead) _whenRead = [NSMutableArray array];
    SGRMenuAnchor *anchor = self.anchor;
    if (!anchor.window || !self.presented.presentingViewController) {
        SGLog(@"system menu: the ⋯ left the screen before its menu could open, Spotify's sheet shown");
        [self reveal];
        return;
    }
    if (!_askedAt) _askedAt = CACurrentMediaTime();
    anchor.session = self;
    if (![self showOwnedMenu:[self ownedMenu]]) {
        anchor.session = nil;
        [self reveal];
        return;
    }
    if (![self readRows]) [self pollRows];
}

// Where the time from the ⋯ touch to the menu on screen went, in seconds after the touch (after the takeover for
// a pinned ⋯).
- (void)shown {
    if (self.displayed) return;
    self.displayed = YES;
    if (!_whenRead) _whenRead = [NSMutableArray array];
    if (self.direct) {
        SGLog(@"system menu: the player's menu is up %.3f s after the touch down on its ⋯ (Spotify's sheet not asked for yet)",
              CACurrentMediaTime() - self.touchedAt);
        // A turn later, so nothing of Spotify's stands in the way of the menu's first frames.
        dispatch_async(dispatch_get_main_queue(), ^{ [self requestSheet]; });
        return;
    }
    CFTimeInterval now = CACurrentMediaTime(), from = self.touchedAt ?: self.takenAt;
    SGLog(@"system menu: the menu is up %.2f s after the %@: Spotify's sheet taken over at %.2f, first asked for at %.2f%@, %@",
          now - from, self.touchedAt ? @"⋯ touch" : @"takeover", self.takenAt - from, _askedAt - from,
          @"", _openedAt ? [NSString stringWithFormat:@"the sheet up at %.2f", _openedAt - from] : @"before the sheet was up");
}

#pragma mark Spotify's sheet, for the player's menu

// Runs Spotify's ⋯ action from code, as the tap the menu kept from it would have: its sheet comes up, is taken
// for this menu (the presentation hook) and goes into the mod's window.
- (void)requestSheet {
    if (!self.direct || self.presented || (_requested && !_failed) || (self.ended && !self.pick && !_waiting)) return;
    // A page's ⋯ is noted as touched, as a tap on it would have been, so what puts rows of its own on the page's sheet
    // (Sort and Mix, PlaylistMenu.x) knows which page the sheet is for. Noted, not sent a touch down: that would fire the
    // button's other touch down targets too.
    if (!self.items && !self.specialNativeSource) SGRPinnedMoreNoteTap(self.spotify);
    _requested = YES;
    _failed = NO;   // a pick made after the first sheet never came asks again
    _requestedAt = CACurrentMediaTime();
    // An earlier menu of the same ⋯ closed before its sheet came: that sheet is this menu's. Asked for again, a second one
    // would come up as Spotify's.
    SGRMenuSession *earlier = sg_requesting;
    BOOL onItsWay = !self.specialNativeSource && !earlier.specialNativeSource && earlier.ended && earlier.spotify == self.spotify
        && _requestedAt - sg_requestedAt <= kRequestWindow;
    sg_requesting = self;
    sg_requestedAt = _requestedAt;
    // Speed and pitch's sheet test (and Edit info's) counts the ⋯'s touch, which the menu kept from Spotify's ⋯. The
    // player's only: a page's sheet taken for the player's got Edit info for the local file that plays.
    if (self.items) SGPlayerMenuMarkPlayers();
    NSString *how = nil;
    if (self.specialNativeSource) {
        sg_pendingSpecial = self;
        sg_dispatchingSpecial = self;
        if (self.libraryCreate) SGRNoteLibraryCreateSource(self.specialNativeSource);
        if (self.playlistSort) SGRNotePlaylistSortSource(self.anchor.superview ?: self.anchor);
        SGRActivate(self.specialNativeSource);
        sg_dispatchingSpecial = nil;
        how = @"explicit native dropdown source";
    } else how = onItsWay ? @"the menu before it" : fireControl(self.spotify);
    SGLog(@"system menu: Spotify's sheet asked for, %.3f s after the touch down, by %@", _requestedAt - self.touchedAt, how);
    __weak SGRMenuSession *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRequestWindow * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRMenuSession *session = weakSelf;
        if (session && sg_requesting == session) sg_requesting = nil;
        if (!session || session.presented || session->_groups) return;
        if (sg_pendingSpecial == session) sg_pendingSpecial = nil;
        session->_failed = YES;
        if (session.specialNativeSource && !session.ended) {
            if (session.displayed) SGRDropdownUpdate(session.anchor, [UIMenu menuWithChildren:[session unavailable]]);
            else {
                if (session.transitionParent) SGRDropdownDismissFrom(session.anchor);
                else {
                    session.ended = YES;
                    if (session.anchor.session == session) session.anchor.session = nil;
                }
            }
        } else [session refreshMore];
        SGLog(@"system menu: Spotify's sheet did not come %.0f s after it was asked for", kRequestWindow);
        session->_waiting = NO;
        NSArray<dispatch_block_t> *waiting = session->_whenRead;
        session->_whenRead = [NSMutableArray array];
        for (dispatch_block_t block in waiting) block();
    });
}

// A page's ⋯ that waits for its rows (openWhenRead) and has no menu up once Spotify's sheet has had its time
// (kRequestWindow): its sheet came with no rows, or slowly, so the sheet itself is shown, and rows read after that open
// no menu. A sheet that never came is not the menu's to show: Spotify's ⋯ got nothing either.
- (void)showSheetIfNoMenu {
    __weak SGRMenuSession *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRequestWindow * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRMenuSession *session = weakSelf;
        if (!session || !session.openWhenRead || session.displayed || session.ended) return;
        session.openWhenRead = NO;
        SGLog(@"system menu: no page menu %.0f s after the touch, %@", kRequestWindow, session.presented ? @"Spotify's sheet shown" : @"and no sheet came");
        [session reveal];
    });
}

// Spotify's sheet, asked for, on its way up from `presenter`: presented in the mod's window instead, unseen.
- (void)adoptSheet:(UIViewController *)presented from:(UIViewController *)presenter completion:(void (^)(void))completion {
    self.presented = presented;
    self.presenter = presenter;
    self.takenAt = CACurrentMediaTime();
    SGRPinnedMoreSpend();
    objc_setAssociatedObject(presented, &kSessionKey, self, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    sg_hosted = self;
    SGRSheetWindow *host = hostWindow(presenter.viewIfLoaded.window.windowScene ?: self.anchor.window.windowScene);
    SGLog(@"system menu: Spotify's sheet (%@) came %.3f s after it was asked for, %.3f s after the touch down; kept in the mod's window",
          controllersIn(presented), self.takenAt - _requestedAt, self.takenAt - self.touchedAt);
    UIViewController *root = host.rootViewController;
    void (^present)(void) = ^{
        // A newer menu's sheet came while the one before this was going.
        if (sg_hosted != self) return;
        sg_redirecting = YES;
        [root presentViewController:presented animated:NO completion:^{
            if (completion) completion();
            [self sheetArrived];
        }];
        sg_redirecting = NO;
        [self hide];
    };
    // An earlier sheet still there (its menu closed while it came) goes first.
    if (root.presentedViewController) [root dismissViewControllerAnimated:NO completion:present];
    else present();
}

- (void)sheetArrived {
    _arrived = YES;
    if (_dropOnArrival && !_waiting) {
        // Spotify's container came with something else in it.
        if (!self.sheet && !self.specialNativeSource) {
            [self reveal];
            return;
        }
        [self.presented.presentingViewController dismissViewControllerAnimated:NO completion:nil];
        return;
    }
    if (![self readRows]) {
        [self pollRows];
        if (self.specialNativeSource) {
            __weak SGRMenuSession *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kQuickWait*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                SGRMenuSession *live = weakSelf;
                if (live && !live->_groups && !live.ended && !live.revealed) [live reveal];
            });
        }
    }
}

// Something of Spotify's was presented while a row picked on this sheet fired: the row's own sheet.
- (void)rowPresented {
    _rowPresented = YES;
}

#pragma mark the menu

// A page's ⋯: Spotify's rows, waited for. The player's: the quick row, the player's items and More, none of
// them waited for; More's rows are, when More is opened before the sheet has them.
// UIMenu is a data model only. Owned dropdowns resolve More from the latest
// stored/live Spotify rows; never ask UIKit to build a deferred _UIContextMenuView.
// Capture the model visibility before requesting the hidden native sheet.
// That sheet may relayout the page, but must not change this open menu's rows.
- (void)captureMoreSort {
    if (self.moreSortResolved) return;
    self.moreSortResolved = YES;
    if (self.items || self.playlistSort) return;
    NSString *title = nil;
    BOOL visible = NO;
    self.moreSortSource = SGRPlaylistMoreSortSource(self.spotify ?: self.anchor.superview, &title, &visible);
    self.moreSortTitle = title;
    self.moreSortVisible = visible;
}
// Keep the More presentation alive while resolving the actual sort picker.
// A cold cache leaves the original panel in place, never a loading row.
- (BOOL)beginMoreSortTransition {
    if (self.waitingForSortTransition) return YES;
    if (self.ended || self.moreSortVisible || !self.moreSortSource.window || !SGRDropdownHoldForRows(self.anchor)) return NO;
    self.waitingForSortTransition = YES;
    if (_groups || self.presented.presentingViewController || !_requested) {
        [self startMoreSortTransition];
    } else {
        // A More sheet already on its way must not be confused with Sort.
        __weak SGRMenuSession *weakSelf = self;
        if (!_whenRead) _whenRead = [NSMutableArray array];
        [_whenRead addObject:^{ [weakSelf startMoreSortTransition]; }];
        _waiting = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRequestWindow*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRMenuSession *live = weakSelf;
            if (live.waitingForSortTransition && !live.ended && live.anchor.session == live)
                SGRDropdownDismissFrom(live.anchor);
        });
    }
    return YES;
}
- (void)startMoreSortTransition {
    SGRMenuAnchor *anchor = self.anchor;
    if (!self.waitingForSortTransition || self.ended || anchor.session != self || !SGRDropdownIsPresentingFrom(anchor)) return;
    self.waitingForSortTransition = NO;
    UIView *source = self.moreSortSource;
    UIView *more = self.spotify ?: anchor.superview;
    if (!source.window || !more.window) { SGRDropdownDismissFrom(anchor); return; }
    SGRMenuSession *next = [SGRMenuSession new];
    next.transitionParent = self;
    next.direct = YES; next.opened = YES; next.playlistSort = YES;
    next.touchedAt = next.takenAt = CACurrentMediaTime();
    next.anchor = anchor; next.specialNativeSource = source;
    specialKinds(more, next);
    // Freeze the old reader before dismissing its hidden sheet. The finish
    // block for the shared glass now routes to the new session.
    self.ended = YES;
    _waiting = NO; [_poll invalidate]; _poll = nil;
    [_whenRead removeAllObjects]; self.pick = nil;
    if (sg_requesting == self) sg_requesting = nil;
    anchor.session = next;
    void (^open)(void) = ^{
        if (next.ended || anchor.session != next || !SGRDropdownIsPresentingFrom(anchor)) return;
        if (![next beginSpecial]) { SGRDropdownDismissFrom(anchor); }
    };
    UIViewController *presented = self.presented;
    if (presented.presentingViewController && !presented.isBeingDismissed)
        [presented dismissViewControllerAnimated:NO completion:open];
    else open();
}

- (BOOL)isMoreSortTitle:(NSString *)title identifier:(NSString *)identifier {
    return self.moreSortSource && SGRPlaylistMatchesSortRow(self.moreSortTitle, title, identifier);
}

- (UIMenu *)ownedMenu {
    [self captureMoreSort];
    NSArray<UIMenuElement *> *rows = _groups ? [self rowElements] : [self storedElements];
    if (self.libraryCreate || self.playlistSort) {
        return rows.count ? [UIMenu menuWithTitle:@"" image:nil identifier:kTopMenu options:0 children:rows] : nil;
    }
    if (!rows.count && _failed) rows = [self unavailable];
    if (!rows.count) {
        UIAction *pending = [UIAction actionWithTitle:SGL(@"Loading options…") image:nil identifier:@"Vitrine.Dropdown.DeferredStatus" handler:^(UIAction *action) {}];
        pending.attributes = UIMenuElementAttributesDisabled;
        rows = @[pending];
    }
    if (!self.items) {
        NSArray<UIMenuElement *> *children = [self pageElements:rows];
        // One canonical Sort action, independent of both cached and native More rows.
        NSString *title = self.moreSortTitle;
        if (self.moreSortSource && title.length && !self.moreSortVisible) {
            __weak SGRMenuSession *weakSelf = self;
            UIAction *sort = [UIAction actionWithTitle:title image:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
                identifier:SGRDropdownSortAction handler:^(UIAction *picked) {
                if (![weakSelf beginMoreSortTransition]) weakSelf.pick = ^{ [weakSelf fireTitle:title identifier:nil]; };
            }];
            // Put Sort inside the first ordinary group, never in its own
            // inline group (which adds an unwanted divider).
            NSMutableArray<UIMenuElement *> *merged = [children mutableCopy];
            NSUInteger position = 0;
            if ([merged.firstObject isKindOfClass:UIMenu.class] && [((UIMenu *)merged.firstObject).identifier isEqualToString:kQuickMenu]) position = 1;
            if (position < merged.count && [merged[position] isKindOfClass:UIMenu.class] &&
                (((UIMenu *)merged[position]).options & UIMenuOptionsDisplayInline)) {
                UIMenu *group = (UIMenu *)merged[position];
                merged[position] = inlineGroup([@[sort] arrayByAddingObjectsFromArray:group.children]);
            } else [merged insertObject:sort atIndex:position];
            children = merged;
        }
        return [UIMenu menuWithTitle:@"" image:nil identifier:kTopMenu options:0 children:children];
    }
    NSMutableArray<UIMenuElement *> *children = [NSMutableArray array];
    UIMenu *quick = [self quickRow];
    if (quick) [children addObject:quick];
    UIMenu *go = [self goGroup];
    if (go) [children addObject:go];
    NSArray<UIMenuElement *> *ours = [self ownItems];
    if (ours.count) [children addObject:inlineGroup(ours)];
    if (rows.count) {
        UIMenu *more = [UIMenu menuWithTitle:SGL(@"More") image:[UIImage systemImageNamed:@"ellipsis.circle"]
                              identifier:kMoreMenu options:0 children:rows];
        [children addObject:inlineGroup(@[more])];
    }
    return [UIMenu menuWithTitle:@"" image:nil identifier:kTopMenu options:0 children:children];
}

// Use exactly the stored-row path used by the other direct menus. On a
// cold cache there are no truthful rows to show: wait invisibly, never
// display a placeholder panel or expose the source sheet while it loads.
- (BOOL)beginSpecial {
    UIMenu *menu = [self ownedMenu];
    if (menu) return [self showOwnedMenu:menu];
    if (!self.anchor.window || !self.specialNativeSource) return NO;
    [self requestSheet];
    return YES;
}
- (void)completeSpecialRows {
    [self storeRows];
    if (self.direct && !self.displayed && !self.ended && !self.revealed) {
        if (!self.anchor.window) { self.ended = YES; [self dismissAll]; return; }
        if (![self showOwnedMenu:[self ownedMenu]]) { [self reveal]; return; }
    } else [self refreshMore];
    NSArray<dispatch_block_t> *waiting = _whenRead;
    _whenRead = [NSMutableArray array];
    for (dispatch_block_t block in waiting) block();
}

- (BOOL)showOwnedMenu:(UIMenu *)menu {
    SGRMenuAnchor *anchor = self.anchor;
    if (!anchor.window || !menu) return NO;
    __weak SGRMenuSession *weakSelf = self;
    if (self.transitionParent) {
        BOOL moved = SGRDropdownMorphToRows(anchor, ^UIMenu *{ return [weakSelf ownedMenu]; }, kSortRowsChanged, self);
        if (moved) [self shown];
        return moved;
    }
    BOOL opened = SGRDropdownPresent(anchor, menu, ^(UIMenuElement *selection) {
        SGRMenuSession *session = weakSelf;
        if (anchor.session.transitionParent == session && session) session = anchor.session;
        if (!session) return;
        if (selection) SGRDropdownPerformAction(selection);
        [session menuEnded];
        if ([anchor isKindOfClass:SGRMenuFront.class])
            [anchor sendActionsForControlEvents:UIControlEventTouchUpOutside];
        if (anchor.session == session) anchor.session = nil;
    });
    if (opened) [self shown];
    return opened;
}


- (UIMenuElement *)elementFor:(SGRSheetRow *)row {
    // The DJ picker inside More must be our owned action, even when Spotify attaches
    // a UIMenu to its native button. A native submenu bypasses the hosted morph.
    if (row.nativePlay || [self isDJPreviewPage:row.title]) return [self actionFor:row];
    if ([row.control isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)row.control;
        if (button.menu) return button.menu;
    }
    if (!self.playlistSort && row.path && row.enabled) {
        UIMenu *page = [self storedPageMenuFor:row.title identifier:row.identifier image:row.image subtitle:row.subtitle];
        if (page) return page;
    }
    return [self actionFor:row];
}

#pragma mark pages a row opens

static NSString *pageMenuKey(NSString *kind, NSString *title) {
    return [NSString stringWithFormat:@"%@|%@", kind, title];
}

// The kind the rows that open pages are kept under: a page's kind of page, else the player's kind of track.
- (NSString *)pageRowsKind {
    if (self.fallbackKind.length) return self.fallbackKind;
    return self.kind.length ? self.kind : @"track";
}

// Whether the row opens a page of Spotify's: Sleep timer, and every row seen to open one on a sheet of this kind. Such a
// row's page is waited for longer (kPageWait): Sleep timer's took 1.06 s on the phone, past kSettle.
- (BOOL)usesDJPreviewRows {
    return [self.kind isEqualToString:@"dj"] && SGUseLegacyGlass() && !UIAccessibilityIsReduceMotionEnabled();
}

- (BOOL)isDJPreviewPage:(NSString *)title {
    return title.length && [self usesDJPreviewRows] && [title caseInsensitiveCompare:@"Pick your DJ"] == NSOrderedSame;
}

- (BOOL)opensPage:(NSString *)title identifier:(NSString *)identifier {
    if ([self isDJPreviewPage:title]) return YES;
    if ([identifier isEqualToString:kSleepTimerItem]) return YES;
    if (!title.length) return NO;
    NSArray *titles = [NSUserDefaults.standardUserDefaults dictionaryForKey:kPageRowsKey][[self pageRowsKind]];
    return [titles isKindOfClass:NSArray.class] && [titles containsObject:title];
}

// Takes `title` out of the titles kept under `key` for this kind, and its stored page with it. Nothing is written when
// it was not there.
- (void)forget:(NSString *)title under:(NSString *)key {
    if (!title.length) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *kind = [self pageRowsKind];
    NSMutableDictionary *all = [[defaults dictionaryForKey:key] mutableCopy];
    NSArray *titles = [all[kind] isKindOfClass:NSArray.class] ? all[kind] : nil;
    if ([titles containsObject:title]) {
        NSMutableArray *left = [titles mutableCopy];
        [left removeObject:title];
        all[kind] = left;
        [defaults setObject:all forKey:key];
    }
    NSMutableDictionary *pages = [[defaults dictionaryForKey:kPageMenusKey] mutableCopy];
    if (pages[pageMenuKey(kind, title)]) {
        [pages removeObjectForKey:pageMenuKey(kind, title)];
        [defaults setObject:pages forKey:kPageMenusKey];
    }
}

- (void)learnPageRow:(SGRSheetRow *)row {
    [self forget:row.title under:kPlainRowsKey];
    if (!row.title.length || [self opensPage:row.title identifier:row.identifier]) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *all = [[defaults dictionaryForKey:kPageRowsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *kind = [self pageRowsKind];
    NSArray *titles = [all[kind] isKindOfClass:NSArray.class] ? all[kind] : @[];
    all[kind] = [titles arrayByAddingObject:row.title];
    [defaults setObject:all forKey:kPageRowsKey];
    SGLog(@"system menu: %@ opens a page of its own, a submenu from now on", row.title);
}

// Whether the row was seen to open a page that is no menu on a sheet of this kind.
- (BOOL)opensPlainPage:(NSString *)title {
    NSArray *titles = [NSUserDefaults.standardUserDefaults dictionaryForKey:kPlainRowsKey][[self pageRowsKind]];
    return title.length && [titles isKindOfClass:NSArray.class] && [titles containsObject:title];
}

- (void)learnPlainRow:(SGRSheetRow *)row {
    [self forget:row.title under:kPageRowsKey];
    if (!row.title.length || [self opensPlainPage:row.title]) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *all = [[defaults dictionaryForKey:kPlainRowsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *kind = [self pageRowsKind];
    NSArray *titles = [all[kind] isKindOfClass:NSArray.class] ? all[kind] : @[];
    all[kind] = [titles arrayByAddingObject:row.title];
    [defaults setObject:all forKey:kPlainRowsKey];
    SGLog(@"system menu: %@ opens a page that is no menu, Spotify's from now on", row.title);
}

// The rows stored for the page `title` opens on a sheet of this kind, nil when none are.
- (NSDictionary *)storedPageFor:(NSString *)title {
    if (!title.length || [self isDJPreviewPage:title]) return nil;
    NSDictionary *page = [NSUserDefaults.standardUserDefaults dictionaryForKey:kPageMenusKey][pageMenuKey([self pageRowsKind], title)];
    return [page isKindOfClass:NSDictionary.class] && [page[@"rows"] isKindOfClass:NSArray.class] && [page[@"rows"] count] ? page : nil;
}

// Whether Spotify's own sleep timer is set. Sleep timer's page has a row to turn it off only then, so while one runs its
// rows are read live, neither kept nor offered from the ones kept.
static BOOL spotifyTimerRuns(void) {
    SPTPlayerState *state = SGPlayerState();
    return [state respondsToSelector:@selector(sleepTimer)] && state.sleepTimer.type;
}

// The open page's rows kept for the next menu: title, subtitle and whether it is the one picked.
- (void)storePage {
    if (!_pageRow.title.length || !_pageRows.count || [self isDJPreviewPage:_pageRow.title]) return;
    if ([_pageRow.identifier isEqualToString:kSleepTimerItem] && spotifyTimerRuns()) return;
    NSMutableArray *rows = [NSMutableArray array];
    BOOL hasNativePlay = NO;
    for (SGRSheetRow *row in _pageRows) {
        if (row.nativePlay) hasNativePlay = YES;
        if (!row.title.length || !row.enabled) continue;
        // Sleep timer's check is the time set when it was read, which runs out: its stored rows carry none.
        BOOL checked = row.checked && ![_pageRow.identifier isEqualToString:kSleepTimerItem];
        [rows addObject:@{@"title": row.title, @"subtitle": row.subtitle ?: @"", @"checked": @(checked)}];
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *all = [[defaults dictionaryForKey:kPageMenusKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSDictionary *page = @{@"title": _pageTitle ?: _pageRow.title, @"rows": rows};
    NSString *key = pageMenuKey([self pageRowsKind], _pageRow.title);
    if (hasNativePlay) {
        if (all[key]) { [all removeObjectForKey:key]; [defaults setObject:all forKey:kPageMenusKey]; }
        return;
    }
    if ([all[key] isEqual:page]) return;
    all[key] = page;
    [defaults setObject:all forKey:kPageMenusKey];
}

// A row whose page's rows are stored, as a submenu of them: opening it touches nothing of Spotify's, so nothing is
// presented under the menu while it is up (a presentation took the menu down on the phone). A pick fires the row on
// the hidden sheet once the menu has gone and picks the same row on the page it opens (pageRead). Nil when none are
// stored, or for a row never seen to open a page.
- (UIMenu *)storedPageMenuFor:(NSString *)title identifier:(NSString *)identifier image:(UIImage *)image subtitle:(NSString *)subtitle {
    NSDictionary *page = [self storedPageFor:title];
    if (!page || ([identifier isEqualToString:kSleepTimerItem] && spotifyTimerRuns())) return nil;
    __weak SGRMenuSession *weakSelf = self;
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    for (NSDictionary *row in page[@"rows"]) {
        NSString *name = [row isKindOfClass:NSDictionary.class] ? row[@"title"] : nil;
        if (![name isKindOfClass:NSString.class]) continue;
        UIAction *action = [UIAction actionWithTitle:name image:nil identifier:nil handler:^(UIAction *picked) {
            weakSelf.pick = ^{ [weakSelf firePageTitled:title identifier:identifier thenPick:name]; };
        }];
        NSString *sub = row[@"subtitle"];
        if ([sub isKindOfClass:NSString.class] && sub.length) action.subtitle = sub;
        if ([row[@"checked"] isEqual:@YES]) action.state = UIMenuElementStateOn;
        [actions addObject:action];
    }
    if (!actions.count) return nil;
    NSString *heading = [page[@"title"] isKindOfClass:NSString.class] ? page[@"title"] : nil;
    UIMenu *rows = [UIMenu menuWithTitle:heading && ![heading isEqualToString:title] ? heading : @"" image:nil identifier:nil
                                 options:UIMenuOptionsDisplayInline children:actions];
    UIMenu *menu = [UIMenu menuWithTitle:title image:image identifier:pageMenuIdentifier(title) options:0 children:@[rows]];
    if (subtitle.length) menu.subtitle = subtitle;
    return menu;
}

// The row `title` fired, and `pick` picked on the page it opens.
- (void)firePageTitled:(NSString *)title identifier:(NSString *)identifier thenPick:(NSString *)pick {
    SGLog(@"system menu: %@ picked from %@'s stored rows", pick, title);
    _pagePick = pick;
    [self fireTitle:title identifier:identifier];
}

// A row picked as a tap on it would be, on the hidden sheet.
- (void)press:(SGRSheetRow *)row {
    if (row.nativePlay) {
        UITableView *table = row.table ?: _table;
        UIView *root = nil;
        if (row.nativePlaySlot == 1) root = table.tableHeaderView;
        else if (row.nativePlaySlot == 2) root = table.tableFooterView;
        else if (row.path && row.path.section < table.numberOfSections && row.path.row < [table numberOfRowsInSection:row.path.section]) {
            UITableViewCell *cell = [table cellForRowAtIndexPath:row.path];
            if (!cell) {
                [table scrollToRowAtIndexPath:row.path atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
                [table layoutIfNeeded];
                cell = [table cellForRowAtIndexPath:row.path];
            }
            root = cell;
        }
        if (!row.table && !row.path && !row.nativePlaySlot && _page) {
            UIView *pageRoot = _pagePresented ? sheetIn(_page).viewIfLoaded : _page.viewIfLoaded;
            if (row.nativePlayRoot && (row.nativePlayRoot == pageRoot || [row.nativePlayRoot isDescendantOfView:pageRoot])) {
                for (UILabel *label in SGRContextMenuLabels(row.nativePlayRoot))
                    if ([label.text isEqualToString:row.nativePlayOwner]) root = row.nativePlayRoot;
            }
            if (!root && !row.nativePlayOwner.length) root = pageRoot;
            else if (!root) for (UIControl *candidate in listRowsIn(pageRoot)) {
                BOOL match = NO;
                for (UILabel *label in SGRContextMenuLabels(candidate)) if ([label.text isEqualToString:row.nativePlayOwner]) match = YES;
                if (match) { root = candidate; break; }
            }
        }
        UIControl *play = SGRContextMenuPlayControl(root);
        BOOL ownerMatches = !row.nativePlayOwner.length;
        for (UILabel *label in SGRContextMenuLabels(root)) if ([label.text isEqualToString:row.nativePlayOwner]) ownerMatches = YES;
        BOOL same = ownerMatches && [play.accessibilityLabel isEqualToString:row.title] &&
            (!row.identifier.length || [play.accessibilityIdentifier isEqualToString:row.identifier]);
        if (!same || !play.window || !SGRContextMenuPlayEnabled(play, root)) {
            if ([self isDJPreviewPage:_pageRow.title]) { [self refreshDJPreviewRows]; return; }
            if ([self.kind isEqualToString:@"dj"] && SGRDropdownIsPresentingFrom(self.anchor)) { [self readNativePlaySlots]; [self refreshMore]; return; }
            if (_page) [self revealPage]; else [self reveal];
            return;
        }
        // Preview is a nested Encore button. Do not use the enclosing
        // ListRow's accessibility activation or table selection as fallback.
        if ([self isDJPreviewPage:_pageRow.title]) {
            __block UIControlEvents events = 0;
            if ([play respondsToSelector:@selector(enumerateEventHandlers:)]) {
                [play enumerateEventHandlers:^(UIAction *action, id target, SEL selector, UIControlEvents handled, BOOL *stop) {
                    if (action || (target && selector)) events |= handled;
                }];
            }
            UIControlEvents activation = events & UIControlEventTouchUpInside ? UIControlEventTouchUpInside :
                (events & UIControlEventPrimaryActionTriggered ? UIControlEventPrimaryActionTriggered : 0);
            if (activation) [play sendActionsForControlEvents:activation];
        } else fireControl(play);
        return;
    }
    if (row.control) {
        if ([self.sheet isKindOfClass:SGRLibraryCreateSheetClass()]) SGRActivate(row.control);
        else [row.control sendActionsForControlEvents:UIControlEventTouchUpInside];
        return;
    }
    UITableView *table = _table;
    if (!table.window) return;
    NSIndexPath *path = SGRContextMenuFindRow(table, row);
    if (path) {
        selectRow(table, path);
        return;
    }
    SGLog(@"system menu: %@ is no longer in Spotify's sheet, which is shown", row.title);
    if (sg_firing == self) sg_firing = nil;
    _firedRow = nil;
    [self reveal];
}

- (BOOL)takePage:(UIViewController *)page presented:(BOOL)presented {
    if (self.revealed || _page || _firedPlain || self.libraryCreate || self.playlistSort) return NO;
    // A sheet of the row's own that is no menu (song credits) is shown as it is. Spotify's sheet container
    // (NavigationUI_SheetImpl.ContainerViewController, Sleep timer's on the phone) puts its menu in only as it appears, so
    // one that holds nothing yet is taken, and let go as soon as it has appeared without a menu (readPage's poll).
    if (presented && !sheetIn(page)) {
        if (page.childViewControllers.count || [page isKindOfClass:UIAlertController.class] || [page isKindOfClass:UIActivityViewController.class]) return NO;
    }
    // The row picked: its page opens as a menu of its own from the ⋯ once the picked one has gone. Not a submenu of the
    // menu still up: on the phone that menu went away as the page was presented under it.
    if (!_firedRow.path) return NO;
    _pageRow = _firedRow;
    // The pick's own check (fire:) is over: the page is the menu's now, even once Back has closed it.
    _firedRow = nil;
    _page = page;
    _pagePresented = presented;
    if (presented) sg_pageSheet = page;
    return YES;
}

- (void)hidePage {
    if (_pagePresented) hidePageSheet(_page);
}

- (void)pageArrived {
    [_pagePoll invalidate];
    _pageCameAt = CACurrentMediaTime();
    CFTimeInterval started = CACurrentMediaTime();
    // The poll holds the session: Spotify takes its card down before it presents song credits, and with it went the
    // session, so a page that came late was never shown.
    // timer: exact (a 0.1 s poll for the page sheet, which the user waits to see; it ends when the page is read or after kPageWait)
    _pagePoll = [NSTimer timerWithTimeInterval:kRowsPoll repeats:YES block:^(NSTimer *timer) {
        if (!self->_page) {
            [timer invalidate];
            return;
        }
        if ([self readPage]) {
            [timer invalidate];
            [self pageRead];
        } else if ([self pageIsNoMenu]) {
            [timer invalidate];
            [self pageUnread];
        } else if (CACurrentMediaTime() - started >= kPageWait) {
            [timer invalidate];
            [self pageUnread];
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:_pagePoll forMode:NSRunLoopCommonModes];
}

// A sheet taken while it held nothing yet that has appeared with no menu in it: a page of another kind (song credits).
// A page pushed inside the sheet is a menu's when it carries a menu's heading (context-menu-header-view, Voice language's
// has one as it comes); Show Spotify Code has none, and waited out kPageWait for rows it never has.
- (BOOL)pageIsNoMenu {
    UIViewController *page = _page;
    if ([self isDJPreviewPage:_pageRow.title]) return NO;
    if (!page.viewIfLoaded.window || CACurrentMediaTime() - _pageCameAt < 0.3) return NO;
    if (_pagePresented) return !page.isBeingPresented && !sheetIn(page);
    BOOL heading = SGFirstView(page.view, ^BOOL(UIView *view) {
        return [view.accessibilityIdentifier isEqualToString:@"context-menu-header-view"];
    }) != nil;
    return !heading;
}

// A voice row and its embedded Preview are different native actions.
- (SGRSheetRow *)previewIn:(UIView *)root owner:(SGRSheetRow *)owner table:(UITableView *)table slot:(NSInteger)slot {
    UIControl *control = SGRContextMenuPlayControl(root);
    if (!control) return nil;
    SGRSheetRow *row = [SGRSheetRow new];
    row.nativePlay = YES;
    row.nativePlayRoot = root;
    row.nativePlaySlot = slot;
    row.nativePlayOwner = owner.nativePlay ? nil : owner.title;
    row.path = owner.path;
    row.table = table;
    row.control = control;
    row.title = control.accessibilityLabel;
    row.subtitle = row.nativePlayOwner;
    row.identifier = control.accessibilityIdentifier;
    row.enabled = SGRContextMenuPlayEnabled(control, root);
    NSString *symbol = [row.title.lowercaseString hasPrefix:@"pause"] ? @"pause.fill" : @"play.fill";
    row.image = SGRContextMenuGlyph(control, row.title) ?: [UIImage systemImageNamed:symbol];
    return row;
}

// The page's rows: a table's (Sleep timer's sheet), else Encore's list rows (Voice language's page).
- (BOOL)readPage {
    UIViewController *page = _page;
    UIView *root = _pagePresented ? sheetIn(page).viewIfLoaded : page.viewIfLoaded;
    if (!root) return NO;
    [root layoutIfNeeded];
    NSMutableArray<SGRSheetRow *> *rows = [NSMutableArray array];
    BOOL djPreview = [self isDJPreviewPage:_pageRow.title];
    NSUInteger previews = 0;
    UITableView *table = tableIn(root, 0);
    if (table && rowCount(table)) {
        [table layoutIfNeeded];
        CGPoint originalOffset = table.contentOffset;
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            for (NSInteger index = 0; index < [table numberOfRowsInSection:section]; index++) {
                NSIndexPath *path = [NSIndexPath indexPathForRow:index inSection:section];
                if (djPreview && ![table cellForRowAtIndexPath:path]) {
                    [table scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
                    [table layoutIfNeeded];
                }
                SGRSheetRow *row = [self rowAt:path inTable:table];
                row.table = table;
                if (row) [rows addObject:row];
                if (!djPreview) continue;
                SGRSheetRow *preview = [self previewIn:[table cellForRowAtIndexPath:path] owner:row table:table slot:0];
                preview.path = path;
                if (row.nativePlay) previews++;
                else if (preview) { [rows addObject:preview]; previews++; }
            }
        }
        if (djPreview) {
            [table setContentOffset:originalOffset animated:NO];
            [table layoutIfNeeded];
            for (NSInteger slot = 1; slot <= 2; slot++) {
                SGRSheetRow *preview = [self previewIn:(slot == 1 ? table.tableHeaderView : table.tableFooterView) owner:nil table:table slot:slot];
                if (preview) { [rows addObject:preview]; previews++; }
            }
        }
    } else {
        for (UIControl *control in listRowsIn(root)) {
            NSArray<UILabel *> *labels = SGRContextMenuLabels(control);
            if (!labels.count) continue;
            SGRSheetRow *row = [SGRSheetRow new];
            row.control = control;
            row.title = labels[0].text;
            if (labels.count > 1) row.subtitle = labels[1].text;
            row.image = SGRContextMenuGlyph(control, row.title);
            row.enabled = control.enabled && control.userInteractionEnabled;
            row.checked = SGRContextMenuChecked(control);
            [rows addObject:row];
            if (djPreview) {
                SGRSheetRow *preview = [self previewIn:control owner:row table:nil slot:0];
                if (preview && (preview.control == control || SGRContextMenuIsPlayTitle(row.title))) {
                    preview.nativePlayOwner = nil;
                    preview.subtitle = nil;
                    [rows removeLastObject]; [rows addObject:preview]; previews++;
                } else if (preview) { [rows addObject:preview]; previews++; }
            }
        }
        if (djPreview && !previews) {
            SGRSheetRow *preview = [self previewIn:root owner:nil table:nil slot:0];
            if (preview) { [rows addObject:preview]; previews++; }
        }
    }
    // The native voice rows are enough to open the existing dropdown.
    // Preview may arrive later; it must never gate the picker presentation.
    if (!rows.count) return NO;
    _pageRows = rows;
    _pageTitle = headingIn(root);
    return YES;
}

- (void)refreshDJPreviewRows {
    if (self.ended || self.revealed || !_page || ![self isDJPreviewPage:_pageRow.title] ||
        !SGRDropdownIsPresentingFrom(self.anchor)) return;
    NSArray<SGRSheetRow *> *old = _pageRows;
    if (![self readPage]) return;
    BOOL changed = old.count != _pageRows.count;
    for (NSUInteger i = 0; !changed && i < old.count; i++) {
        SGRSheetRow *a = old[i], *b = _pageRows[i];
        changed = a.nativePlay != b.nativePlay || a.enabled != b.enabled || a.checked != b.checked ||
            ![(a.title ?: @"") isEqualToString:(b.title ?: @"")] ||
            ![(a.subtitle ?: @"") isEqualToString:(b.subtitle ?: @"")] ||
            ![(a.identifier ?: @"") isEqualToString:(b.identifier ?: @"")];
    }
    if (changed) {
        if (_djPickerHosted) [NSNotificationCenter.defaultCenter postNotificationName:kDJPreviewRowsChanged object:self];
        else SGRDropdownUpdate(self.anchor, [self livePageMenu]);
    }
}

- (void)watchDJPreviewPage {
    if (![self isDJPreviewPage:_pageRow.title]) return;
    __weak SGRMenuSession *weakSelf = self;
    __weak UIViewController *expected = _page;
    for (NSNumber *delay in @[@0.15, @0.4, @0.8, @1.5, @2.5]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRMenuSession *session = weakSelf;
            if (session && expected && session->_page == expected) [session refreshDJPreviewRows];
        });
    }
}

- (void)pageRead {
    if (sg_firing == self) sg_firing = nil;
    SGLog(@"system menu: %@ opened %@ with %lu rows, shown as a menu of its own", _pageRow.title, _pageTitle ?: @"a page", (unsigned long)_pageRows.count);
    [self learnPageRow:_pageRow];
    [self storePage];
    if (_menuGone) {
        [self dismissAll];
        return;
    }
    NSString *want = _pagePick;
    _pagePick = nil;
    if (want) {
        for (SGRSheetRow *row in _pageRows) {
            if (![row.title isEqualToString:want]) continue;
            [self firePageRow:row];
            return;
        }
        SGLog(@"system menu: %@'s page no longer has %@, its rows shown", _pageRow.title, want);
    }
    [self showPageMenu];
    [self watchDJPreviewPage];
}

- (void)pageUnread {
    if (sg_firing == self) sg_firing = nil;
    SGLog(@"system menu: the page %@ opened %@%@", _pageRow.title, [self pageIsNoMenu] ? @"is no menu" : [NSString stringWithFormat:@"showed no rows in %.0f s", kPageWait],
          @", so it is shown");
    // A row whose page showed no rows is no page row any more: its next tap does not wait kPageWait for one, and a page
    // taken by mistake is not kept as its submenu.
    if ([self pageIsNoMenu]) [self learnPlainRow:_pageRow];
    else [self forget:_pageRow.title under:kPageRowsKey];
    _pagePick = nil;
    if (_menuGone) [self dismissAll];
    else {
        [self revealPage];
        if (_djPickerHosted) SGRDropdownDismissFrom(self.anchor);
    }
}

- (void)activateDJPreview:(SGRSheetRow *)row {
    if (!_page || self.ended || self.revealed || !row.enabled) return;
    [self press:row];
    if (self.revealed) { SGRDropdownDismissFrom(self.anchor); return; }
    __weak SGRMenuSession *weakSelf = self;
    for (NSNumber *delay in @[@0.20, @0.75]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRMenuSession *session = weakSelf;
            if (!session || session.ended || session.revealed || !session->_page || !SGRDropdownIsPresentingFrom(session.anchor)) return;
            [session refreshDJPreviewRows];
        });
    }
}

- (NSArray<UIMenuElement *> *)pageRowElements {
    __weak SGRMenuSession *weakSelf = self;
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    BOOL dj = [self isDJPreviewPage:_pageRow.title];
    for (NSUInteger i = 0; i < _pageRows.count; i++) {
        SGRSheetRow *row = _pageRows[i];
        BOOL preview = dj && row.nativePlay;
        SGRSheetRow *next = i+1 < _pageRows.count ? _pageRows[i+1] : nil;
        SGRSheetRow *prior = i ? _pageRows[i-1] : nil;
        BOOL pairedVoice = dj && !preview && next.nativePlay && [next.nativePlayOwner isEqualToString:row.title];
        BOOL pairedPreview = preview && prior && !prior.nativePlay && [row.nativePlayOwner isEqualToString:prior.title];
        NSString *identifier = pairedVoice ? [SGRDropdownDJVoicePrefix stringByAppendingFormat:@"%lu", (unsigned long)i] :
            pairedPreview ? [SGRDropdownDJPreviewPrefix stringByAppendingFormat:@"%lu", (unsigned long)(i-1)] :
            preview ? @"Vitrine.Dropdown.DJPreview" : nil;
        // The voice row used to borrow the nested play glyph. Its entire
        // width selected the voice, including that misleading picture.
        UIAction *action = [UIAction actionWithTitle:row.title image:pairedVoice ? nil : row.image identifier:identifier handler:^(UIAction *picked) {
            if (preview) [weakSelf activateDJPreview:row];
            else weakSelf.pick = ^{ [weakSelf firePageRow:row]; };
        }];
        action.subtitle = row.subtitle;
        if (row.checked) action.state = UIMenuElementStateOn;
        if (!row.enabled) action.attributes = UIMenuElementAttributesDisabled;
        [actions addObject:action];
    }
    return actions;
}

// The page's rows as a menu of their own from the ⋯, under the page's heading, with a way back to the menu.
- (UIMenu *)livePageMenu {
    __weak SGRMenuSession *weakSelf = self;
    NSString *backID = _djPickerHosted && [self isDJPreviewPage:_pageRow.title] ? SGRDropdownDJBackAction : nil;
    UIAction *back = [UIAction actionWithTitle:SGL(@"Back") image:[UIImage systemImageNamed:@"chevron.backward"] identifier:backID handler:^(UIAction *picked) {
        SGRMenuSession *session = weakSelf;
        if (session && session->_djPickerHosted && SGRDropdownReturnHostedRows(session.anchor)) {
            session->_djPickerHosted = NO;
            // Return only the native page. More and the original session
            // remain presented, so there is no menuEnded/reopenWith cycle.
            [session closePage:^{}];
            return;
        }
        if (session) session.pick = ^{ [weakSelf backFromPage]; };
    }];
    UIMenu *menu = [UIMenu menuWithTitle:_pageTitle ?: _pageRow.title image:nil identifier:pageMenuIdentifier(_pageRow.title) options:0
                                children:@[inlineGroup(@[back]), inlineGroup([self pageRowElements])]];
    return menu;
}
- (BOOL)beginDJPickerTransition {
    if (![self isDJPreviewPage:@"Pick your DJ"] || !SGRDropdownHoldForRows(self.anchor)) return NO;
    _djPickerHosted = YES;
    [self fireTitle:@"Pick your DJ" identifier:nil];
    return YES;
}

- (void)showPageMenu {
    if (_djPickerHosted && [self isDJPreviewPage:_pageRow.title]) {
        __weak SGRMenuSession *weakSelf = self;
        if (SGRDropdownMorphToRows(self.anchor, ^UIMenu *{ return [weakSelf livePageMenu]; }, kDJPreviewRowsChanged, self)) {
            return;
        }
        _djPickerHosted = NO;
    }
    [self reopenWith:[self livePageMenu]];
}

// Back from a page's own menu: the page closed and the menu opened again, once the page's menu has gone.
// The session is held strongly until then. Where Spotify took its card down (Sleep timer's, which held it), only the
// pick's own wait (fire:, kPageWait) holds it once the menu has ended, so a Back more than 4 s after the times came found
// it gone and the menu never came back (9.1.90, iOS 26.3 simulator). The blocks are UIKit's and the queue's, let go once
// they have run, so nothing is kept alive after.
- (void)backFromPage {
    SGRMenuSession *session = self;
    _djPickerHosted = NO;
    [self closePage:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            // Spotify took its card down for the page (Sleep timer's): the menu opens as a tap on the ⋯ opens it, on
            // the rows stored, with a card asked for afresh.
            if (!session.presented.presentingViewController && session.front) openFreshMenu((SGRMenuFront *)session.front);
            else [session reopenWith:[session ownedMenu]];
        });
    }];
}

// A menu of the session's opened again from the ⋯, from code. From the hidden anchor inside the ⋯ for the player's
// too, as a menu that waited for its rows is (readRows): one asked of the mod's button over the ⋯ never came.
- (void)reopenWith:(UIMenu *)menu {
    SGRMenuAnchor *anchor = self.anchor;
    BOOL sheetUp = self.presented.presentingViewController || (_pagePresented && _page.presentingViewController);
    if (!anchor.window || !sheetUp || self.revealed) {
        [self dismissAll];
        return;
    }
    self.ended = NO;
    self.displayed = NO;
    self.pick = nil;
    _menuGone = NO;
    anchor.session = self;
    if (![self showOwnedMenu:menu]) {
        anchor.session = nil;
        if (_page) [self revealPage];
        else [self reveal];
    }
}

// The rows were stored as the page came, before the pick: its one check moves to the row picked, so the next menu's submenu
// has it there. A page with none checked, or several, is no single choice and stays as it was read.
- (void)storePagePick:(SGRSheetRow *)picked {
    // Its rows are stored without a check, and those of a timer that a pick just turned off not at all.
    if ([_pageRow.identifier isEqualToString:kSleepTimerItem]) return;
    SGRSheetRow *was = nil;
    for (SGRSheetRow *row in _pageRows) {
        if (!row.checked) continue;
        if (was) return;
        was = row;
    }
    if (!was || was == picked || ![_pageRows containsObject:picked]) return;
    was.checked = NO;
    picked.checked = YES;
    [self storePage];
}

// A row of the page's picked, on the page still hidden; the page and the sheet under it go once it has had its time.
- (void)firePageRow:(SGRSheetRow *)row {
    if (!_page) {
        SGLog(@"system menu: %@'s page went before %@ could be picked on it", _pageRow.title, row.title);
        [self dismissAll];
        return;
    }
    if (row.nativePlay) {
        [self press:row];
        // Preview is not a selection. Keep the existing dropdown and native picker alive.
        if ([self isDJPreviewPage:_pageRow.title]) [self watchDJPreviewPage];
        return;
    }
    if (row.table) {
        NSIndexPath *path = SGRContextMenuFindRow(row.table, row);
        if (!path) {
            SGLog(@"system menu: %@ is no longer on %@'s page, which is shown", row.title, _pageRow.title);
            [self revealPage];
            return;
        }
        if (row.table.window) selectRow(row.table, path);
        SGLog(@"system menu: %@ picked on %@'s page", row.title, _pageRow.title);
    } else {
        SGLog(@"system menu: %@ picked on %@'s page by %@", row.title, _pageRow.title, fireControl(row.control));
    }
    [self storePagePick:row];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSettle * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.revealed) [self dismissAll];
    });
}

// A page that showed no rows as the menu's: shown as Spotify's, the sheet under it going once it has gone.
- (void)revealPage {
    UIViewController *page = _page;
    if (!_pagePresented || !page) {
        [self reveal];
        return;
    }
    sg_pageSheet = nil;
    self.revealed = YES;
    // Shown where it is: taken down and presented again, Spotify's sheet came up 0 points high, only its dimming
    // showing (song credits).
    raiseHost(page.presentationController.containerView.window);
    SGRContextMenuShowPage(page);
    [self dropSheetWhenPageGone:page];
}

- (void)dropSheetWhenPageGone:(UIViewController *)page {
    __weak UIViewController *weakPage = page;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *still = weakPage;
        if (still.presentingViewController && !still.isBeingDismissed) {
            [self dropSheetWhenPageGone:still];
            return;
        }
        UIViewController *sheet = self.presented;
        if (sheet.presentingViewController && !sheet.isBeingDismissed) [sheet.presentingViewController dismissViewControllerAnimated:NO completion:nil];
    });
}

// The page let go of, nothing waiting for it.
- (void)clearPage {
    [_pagePoll invalidate];
    _pagePoll = nil;
    if (sg_pageSheet && sg_pageSheet == _page) sg_pageSheet = nil;
    if (sg_firing == self) sg_firing = nil;
    _page = nil;
    _pageRow = nil;
    _pageRows = nil;
    _pageTitle = nil;
    _pagePresented = NO;
}

// The open page closed, the sheet left as it was before the row: pushed, popped; presented, dismissed.
- (void)closePage:(dispatch_block_t)then {
    UIViewController *page = _page;
    BOOL presented = _pagePresented;
    [self clearPage];
    if (page && presented && page.presentingViewController && !page.isBeingDismissed) {
        [page.presentingViewController dismissViewControllerAnimated:NO completion:then];
        return;
    }
    if (page && !presented && page.navigationController.topViewController == page) [page.navigationController popViewControllerAnimated:NO];
    then();
}

- (void)dismissAll {
    UIViewController *page = _pagePresented ? _page : nil;
    UIViewController *sheet = self.presented;
    [self clearPage];
    void (^dropSheet)(void) = ^{
        if (sheet.presentingViewController && !sheet.isBeingDismissed) {
            [sheet.presentingViewController dismissViewControllerAnimated:NO completion:^{ [self restorePresenterDimmers]; }];
        } else if (!sheet.presentingViewController && !sheet.isBeingDismissed) {
            [self restorePresenterDimmers];
        }
    };
    if (page.presentingViewController && !page.isBeingDismissed) [page.presentingViewController dismissViewControllerAnimated:NO completion:dropSheet];
    else dropSheet();
}

- (NSArray<UIMenuElement *> *)rowElements {
    NSMutableArray<UIMenuElement *> *groups = [NSMutableArray array];
    if (_nativePlayRows.count && [self usesDJPreviewRows]) {
        NSMutableArray *actions = [NSMutableArray array];
        for (SGRSheetRow *row in _nativePlayRows) [actions addObject:[self actionFor:row]];
        [groups addObject:inlineGroup(actions)];
    }
    [self captureMoreSort];
    for (NSArray<SGRSheetRow *> *group in _groups) {
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
        for (SGRSheetRow *row in group) {
            if (!row.quick && ![self isMoreSortTitle:row.title identifier:row.identifier])
                [actions addObject:(self.libraryCreate || self.playlistSort) ? [self actionFor:row] : [self elementFor:row]];
        }
        if (actions.count) [groups addObject:inlineGroup(actions)];
    }
    return groups;
}

// Shown when Spotify's sheet never came, so More is not left loading.
- (NSArray<UIMenuElement *> *)unavailable {
    UIAction *none = [UIAction actionWithTitle:SGL(@"Spotify's options did not load") image:nil identifier:nil handler:^(UIAction *action) {}];
    none.attributes = UIMenuElementAttributesDisabled;
    return @[none];
}

static NSString *storedKey(NSString *kind) {
    return [NSString stringWithFormat:@"%@.%@", kStoredRowsKey, kind.length ? kind : @"track"];
}

// Pages whose own rows are kept, the latest last: only so many, so the store does not grow with every page opened.
static const NSUInteger kStoredPages = 24;

static void rememberPage(NSString *kind) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *listKey = [kStoredRowsKey stringByAppendingString:@".pages"];
    NSMutableArray<NSString *> *pages = [[defaults arrayForKey:listKey] mutableCopy] ?: [NSMutableArray array];
    if ([pages.lastObject isEqual:kind]) return;
    [pages removeObject:kind];
    [pages addObject:kind];
    while (pages.count > kStoredPages) {
        [defaults removeObjectForKey:storedKey(pages.firstObject)];
        [defaults removeObjectForKey:[storedKey(pages.firstObject) stringByAppendingString:@".quick"]];
        [pages removeObjectAtIndex:0];
    }
    [defaults setObject:pages forKey:listKey];
}

// The rows the last sheet of this kind had, as stored: title, subtitle, enabled and glyph, but for the quick ones.
// Picking one waits for the live rows and fires the row of that title (fireTitle).
- (NSArray<UIMenuElement *> *)storedElements {
    if (!self.direct && !self.kind.length) return nil;
    BOOL special = self.libraryCreate || self.playlistSort;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    // Where a playlist URI is unavailable, still remember the actual rows
    // on this source view for repeat openings, without borrowing another page's rows.
    UIView *cacheOwner = self.specialNativeSource ?: self.anchor.superview;
    NSArray<NSArray<NSDictionary *> *> *groups = special && !self.kind.length
        ? objc_getAssociatedObject(cacheOwner, &kSpecialRowsKey) : [defaults arrayForKey:storedKey(self.kind)];
    NSString *from = self.kind;
    if (![groups isKindOfClass:NSArray.class] && self.fallbackKind.length) {
        groups = [defaults arrayForKey:storedKey(self.fallbackKind)];
        from = self.fallbackKind;
    }
    if (![groups isKindOfClass:NSArray.class]) return nil;
    // The quick items the stored rows' sheet had, for this menu's quick row (pageElements:).
    if (!special && !self.items && !sg_quickSeen[self.kind ?: @""]) {
        NSArray *quick = [defaults arrayForKey:[storedKey(from) stringByAppendingString:@".quick"]];
        if ([quick isKindOfClass:NSArray.class]) {
            if (!sg_quickSeen) sg_quickSeen = [NSMutableDictionary dictionary];
            sg_quickSeen[self.kind ?: @""] = quick;
        }
    }
    __weak SGRMenuSession *weakSelf = self;
    NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];
    [self captureMoreSort];
    for (NSArray<NSDictionary *> *group in groups) {
        if (![group isKindOfClass:NSArray.class]) continue;
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
        for (NSDictionary *row in group) {
            NSString *title = [row isKindOfClass:NSDictionary.class] ? row[@"title"] : nil;
            if (![title isKindOfClass:NSString.class]) continue;
            // Playback controls are transient, not borrowed from another
            // page's cache. Old caches may contain a stale Play row too.
            if ([self.kind isEqualToString:@"dj"] && [self usesDJPreviewRows] && SGRContextMenuIsPlayTitle(title)) continue;
            if ([self isMoreSortTitle:title identifier:row[@"identifier"]]) continue;
            // Rows stored before the menu itself had them.
            if (self.items && SGRMenuIsGoRow(row[@"identifier"]) && ![row[@"enabled"] isEqual:@NO]) continue;
            UIImage *image = self.playlistSort ? nil : SGRContextMenuStoredGlyph(title, row);
            BOOL picker = [self isDJPreviewPage:title];
            NSString *rowID = [row[@"identifier"] isKindOfClass:NSString.class] ? row[@"identifier"] : nil;
            NSString *identifier = picker ? SGRDropdownDJPickerAction : nil;
            if (self.playlistSort) identifier = [SGRDropdownSortOption stringByAppendingFormat:@".%@", title];
            UIAction *action = [UIAction actionWithTitle:title image:image identifier:identifier handler:^(UIAction *picked) {
                if (!picker || ![weakSelf beginDJPickerTransition]) weakSelf.pick = ^{ [weakSelf fireTitle:title identifier:rowID]; };
            }];
            NSString *subtitle = row[@"subtitle"];
            if ([subtitle isKindOfClass:NSString.class]) action.subtitle = subtitle;
            else subtitle = nil;
            if ([row[@"enabled"] isEqual:@NO]) action.attributes = UIMenuElementAttributesDisabled;
            if (self.playlistSort && [row[@"checked"] boolValue]) action.state = UIMenuElementStateOn;
            UIMenu *page = (self.libraryCreate || self.playlistSort || [row[@"enabled"] isEqual:@NO]) ? nil : [self storedPageMenuFor:title identifier:rowID image:image subtitle:action.subtitle];
            [actions addObject:page ?: action];
        }
        if (actions.count) [elements addObject:inlineGroup(actions)];
    }
    return elements;
}

// Keeps a complete read of the rows (all but the quick ones) for the next menu of this kind, when it differs.
- (void)storeRows {
    NSMutableArray *groups = [NSMutableArray array];
    for (NSArray<SGRSheetRow *> *group in _groups) {
        NSMutableArray *rows = [NSMutableArray array];
        for (SGRSheetRow *row in group) {
            if (row.quick || !row.title.length || row.nativePlay) continue;
            NSMutableDictionary *stored = [@{@"title": row.title, @"enabled": @(row.enabled)} mutableCopy];
            if (row.subtitle.length) stored[@"subtitle"] = row.subtitle;
            if (row.identifier.length) stored[@"identifier"] = row.identifier;
            if (self.playlistSort) stored[@"checked"] = @(row.checked);
            [rows addObject:stored];
        }
        if (rows.count) [groups addObject:rows];
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (!groups.count) return;
    SGRContextMenuStoreGlyphs(_groups);
    if ((self.libraryCreate || self.playlistSort) && !self.kind.length) {
        UIView *cacheOwner = self.specialNativeSource ?: self.anchor.superview;
        if (cacheOwner) objc_setAssociatedObject(cacheOwner, &kSpecialRowsKey, [groups copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    // A page's quick items go with its rows, which leave them out, so a menu opened from the stored rows after a relaunch
    // has its quick row too.
    if (!self.items && !(self.libraryCreate || self.playlistSort)) {
        NSArray<NSString *> *quick = sg_quickSeen[self.kind ?: @""] ?: @[];
        for (NSString *kind in @[self.kind ?: @"", self.fallbackKind ?: @""]) {
            NSString *key = [storedKey(kind) stringByAppendingString:@".quick"];
            if (kind.length && ![[defaults arrayForKey:key] isEqual:quick]) [defaults setObject:quick forKey:key];
        }
    }
    if (![[defaults arrayForKey:storedKey(self.kind)] isEqual:groups]) [defaults setObject:groups forKey:storedKey(self.kind)];
    if (self.kind.length && ((self.libraryCreate || self.playlistSort) || (self.fallbackKind.length && ![self.kind isEqualToString:self.fallbackKind]))) rememberPage(self.kind);
    if (self.fallbackKind.length && ![[defaults arrayForKey:storedKey(self.fallbackKind)] isEqual:groups]) {
        [defaults setObject:groups forKey:storedKey(self.fallbackKind)];
    }
}

// The live rows came while More shows the stored ones or the loading row: More is put right in place.
- (void)refreshMore {
    if (!self.displayed || self.ended) return;
    if (self.transitionParent) [NSNotificationCenter.defaultCenter postNotificationName:kSortRowsChanged object:self];
    else SGRDropdownUpdate(self.anchor, [self ownedMenu]);
}

- (void)activateDJRootPreview:(SGRSheetRow *)row {
    if (self.ended || self.revealed || !row.enabled || !self.presented.presentingViewController) return;
    [self press:row];
    __weak SGRMenuSession *weakSelf = self;
    for (NSNumber *delay in @[@0.2, @0.75]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRMenuSession *session = weakSelf;
            if (!session || session.ended || session.revealed || !SGRDropdownIsPresentingFrom(session.anchor)) return;
            [session readNativePlaySlots]; [session refreshMore];
        });
    }
}

- (UIAction *)actionFor:(SGRSheetRow *)row {
    __weak SGRMenuSession *weakSelf = self;
    BOOL preview = row.nativePlay && [self usesDJPreviewRows];
    BOOL picker = [self isDJPreviewPage:row.title];
    NSString *identifier = preview ? @"Vitrine.Dropdown.DJPreview" : (picker ? SGRDropdownDJPickerAction : nil);
    if (self.playlistSort) identifier = [SGRDropdownSortOption stringByAppendingFormat:@".%@", row.title];
    UIAction *action = [UIAction actionWithTitle:row.title image:row.image identifier:identifier handler:^(UIAction *picked) {
        if (preview) [weakSelf activateDJRootPreview:row];
        else if (!picker || ![weakSelf beginDJPickerTransition]) weakSelf.pick = ^{ [weakSelf fire:row]; };
    }];
    action.subtitle = row.subtitle;
    if (self.playlistSort && row.checked) action.state = UIMenuElementStateOn;
    if (!row.enabled) action.attributes = UIMenuElementAttributesDisabled;
    return action;
}

- (SGRSheetRow *)rowForQuick:(NSString *)quick {
    for (NSArray<SGRSheetRow *> *group in _groups) {
        for (SGRSheetRow *row in group) if ([row.quick isEqualToString:quick]) return row;
    }
    return nil;
}

// Share, Add to playlist and Add to queue as a row of three, those this sheet has: once it has its rows, the
// ones found in them; before, the ones the last sheet of this kind had, or all three.
- (UIMenu *)quickRow {
    NSArray<NSString *> *seen = sg_quickSeen[self.kind ?: @""];
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    NSMutableString *shown = [NSMutableString string];
    __weak SGRMenuSession *weakSelf = self;
    for (NSArray<NSString *> *item in quickItems()) {
        NSString *quick = item[2];
        SGRSheetRow *row = [self rowForQuick:quick];
        if (_groups ? !row : (seen && ![seen containsObject:quick])) continue;
        UIAction *action = [UIAction actionWithTitle:item[0] image:[UIImage systemImageNamed:item[1]] identifier:nil handler:^(UIAction *picked) {
            weakSelf.pick = ^{ [weakSelf fireQuick:quick]; };
        }];
        if (row && !row.enabled) action.attributes = UIMenuElementAttributesDisabled;
        [actions addObject:action];
        [shown appendFormat:@"%@%@; ", quick, row && !row.enabled ? @" (grayed out)" : @""];
    }
    _quickShown = shown;
    if (!actions.count) return nil;
    UIMenu *row = [UIMenu menuWithTitle:@"" image:nil identifier:kQuickMenu options:UIMenuOptionsDisplayInline children:actions];
    // Medium, a symbol over a short label: the HIG keeps small, symbols alone, for actions as closely related
    // as Bold and Italic, and gives medium to three important ones, which these are.
    row.preferredElementSize = UIMenuElementSizeMedium;
    return row;
}

// Go to Album and Go to Artist, those Spotify's sheet has: once its rows are in, by them; before, by the last sheet of this
// kind, or by the kind.
- (UIMenu *)goGroup {
    NSArray<NSString *> *seen = sg_quickSeen[self.kind ?: @""];
    __weak SGRMenuSession *weakSelf = self;
    return SGRMenuGoGroup(^BOOL(NSString *number) {
        if (self->_groups) return [self rowForQuick:number] != nil;
        return seen ? [seen containsObject:number] : SGRMenuKindGoes(self.kind);
    }, ^(NSString *number) {
        weakSelf.pick = ^{ [weakSelf fireQuick:number]; };
    });
}

// The mod's items for the player, the lyrics switch among them only while Spotify's sheet has its row: by the rows once
// they are in, by the last sheet of this kind before.
- (NSArray<UIMenuElement *> *)ownItems {
    SGRSheetRow *row = [self rowForQuick:kLyricsRow];
    BOOL has = _groups ? row != nil : [sg_quickSeen[self.kind ?: @""] containsObject:kLyricsRow];
    NSMutableArray<UIMenuElement *> *items = [self.items() mutableCopy];
    NSUInteger at = [items indexOfObjectPassingTest:^BOOL(UIMenuElement *item, NSUInteger index, BOOL *stop) {
        return [item isKindOfClass:UIAction.class] && [((UIAction *)item).identifier isEqualToString:SGRMenuLyricsSwitch];
    }];
    if (at == NSNotFound) return items;
    if (!has) {
        [items removeObjectAtIndex:at];
        return items;
    }
    UIAction *item = (UIAction *)items[at];
    __weak SGRMenuSession *weakSelf = self;
    UIAction *passed = [UIAction actionWithTitle:item.title image:item.image identifier:item.identifier handler:^(UIAction *picked) {
        weakSelf.pick = ^{ [weakSelf fireQuick:kLyricsRow]; };
    }];
    passed.subtitle = item.subtitle;
    if (row && !row.enabled) passed.attributes = UIMenuElementAttributesDisabled;
    items[at] = passed;
    return items;
}

// The rows came in while the menu is up: the quick row is put right if they changed it.
- (void)refreshQuickRow {
    if (!self.displayed || self.ended) return;
    SGRDropdownUpdate(self.anchor, [self ownedMenu]);
}

#pragma mark the rows

- (void)rowsFailed {
    SGLog(@"system menu: Spotify's sheet had no rows %.0f s after it came", kQuickWait);
    _failed = YES;
    [self refreshMore];
}

- (void)pollRows {
    if (_poll) return;
    __weak SGRMenuSession *weakSelf = self;
    CFTimeInterval started = CACurrentMediaTime();
    // In the common modes, so a scroll through the menu does not hold the rows back.
    // timer: exact (a 0.1 s poll for the menu's rows, which the user waits to see; it ends when they are read or the menu ends)
    _poll = [NSTimer timerWithTimeInterval:kRowsPoll repeats:YES block:^(NSTimer *timer) {
        SGRMenuSession *session = weakSelf;
        if (!session || (session.ended && !session->_waiting) || [session readRows]) {
            [timer invalidate];
            if (session) session->_poll = nil;
        } else if (!session->_waiting && CACurrentMediaTime() - started >= kQuickWait
                   && !session.libraryCreate && !session.playlistSort) {
            // The sheet came with no rows: the menu says so. A pick made after this waits for them again (fireQuick:).
            [timer invalidate];
            session->_poll = nil;
            [session rowsFailed];
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:_poll forMode:NSRunLoopCommonModes];
}

// Spotify can build the preview controls after its table has loaded. Only
// inspect the real header/footer, and update the open menu when that live
// action changes. Never cache the availability of playback.
- (void)readNativePlaySlots {
    UITableView *table = _table;
    if (!table || ![self.kind isEqualToString:@"dj"]) return;
    NSMutableArray<SGRSheetRow *> *rows = [NSMutableArray array];
    for (NSInteger slot = 1; slot <= 2; slot++) {
        UIView *root = slot == 1 ? table.tableHeaderView : table.tableFooterView;
        UIControl *control = SGRContextMenuPlayControl(root);
        if (!control) continue;
        BOOL duplicate = NO;
        for (NSArray<SGRSheetRow *> *group in _groups) for (SGRSheetRow *row in group)
            if (SGRContextMenuIsPlayTitle(row.title)) duplicate = YES;
        if (duplicate) continue;
        SGRSheetRow *row = [SGRSheetRow new];
        row.nativePlay = YES;
        row.nativePlaySlot = slot;
        row.title = control.accessibilityLabel;
        row.identifier = control.accessibilityIdentifier;
        row.enabled = SGRContextMenuPlayEnabled(control, root);
        row.image = SGRContextMenuGlyph(control, row.title) ?: [UIImage systemImageNamed:@"play.fill"];
        [rows addObject:row];
    }
    BOOL tableChanged = NO;
    for (UITableViewCell *cell in table.visibleCells) {
        NSIndexPath *path = [table indexPathForCell:cell];
        UIControl *control = SGRContextMenuPlayControl(cell);
        if (!control || !path) continue;
        SGRSheetRow *existing = nil;
        for (NSArray<SGRSheetRow *> *group in _groups) for (SGRSheetRow *row in group)
            if ([row.path isEqual:path] && SGRContextMenuIsPlayTitle(row.title)) existing = row;
        BOOL enabled = SGRContextMenuPlayEnabled(control, cell);
        if (existing) {
            if (!existing.nativePlay || existing.enabled != enabled || ![existing.title isEqualToString:control.accessibilityLabel] ||
                ![(existing.identifier ?: @"") isEqualToString:(control.accessibilityIdentifier ?: @"")]) {
                existing.nativePlay = YES;
                existing.enabled = enabled;
                existing.title = control.accessibilityLabel;
                existing.identifier = control.accessibilityIdentifier;
                existing.image = SGRContextMenuGlyph(control, existing.title) ?: [UIImage systemImageNamed:@"play.fill"];
                tableChanged = YES;
            }
            continue;
        }
        // A preview card can contain descriptive labels plus an independent
        // Play button. Keep its original row and mirror the real button too.
        SGRSheetRow *row = [SGRSheetRow new];
        row.nativePlay = YES;
        row.path = path;
        row.title = control.accessibilityLabel;
        row.identifier = control.accessibilityIdentifier;
        row.enabled = enabled;
        row.image = SGRContextMenuGlyph(control, row.title) ?: [UIImage systemImageNamed:@"play.fill"];
        [rows addObject:row];
    }
    BOOL changed = tableChanged || rows.count != _nativePlayRows.count;
    if (!changed) for (NSUInteger i = 0; i < rows.count; i++) {
        SGRSheetRow *a = rows[i], *b = _nativePlayRows[i];
        if (a.nativePlaySlot != b.nativePlaySlot || a.enabled != b.enabled ||
            ((a.path || b.path) && ![a.path isEqual:b.path]) || ![a.title isEqualToString:b.title] ||
            ![(a.identifier ?: @"") isEqualToString:(b.identifier ?: @"")]) { changed = YES; break; }
    }
    if (!changed) return;
    _nativePlayRows = [rows copy];
    if (_nativePlayPoll) [self refreshMore];
}

- (void)watchNativePlaySlots {
    if (![self usesDJPreviewRows] || _nativePlayPoll || self.ended) return;
    [self readNativePlaySlots];
    __weak SGRMenuSession *weakSelf = self;
    CFTimeInterval until = CACurrentMediaTime() + 2.0;
    _nativePlayPoll = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
        SGRMenuSession *session = weakSelf;
        if (!session || session.ended || session.revealed || !session->_table.window || CACurrentMediaTime() >= until) {
            [timer invalidate];
            if (session) session->_nativePlayPoll = nil;
            return;
        }
        [session readNativePlaySlots];
    }];
    _nativePlayPoll.tolerance = 0.01;
    [NSRunLoop.mainRunLoop addTimer:_nativePlayPoll forMode:NSRunLoopCommonModes];
}

// Reads the sheet's rows once it has them, and runs what waited for them. Whether they are read.
- (BOOL)readRows {
    if (_groups) return YES;
    if (self.playlistSort) {
        UIView *root = self.sheet.viewIfLoaded;
        [root layoutIfNeeded];
        UITableView *table = tableIn(root, 0);
        NSInteger count = rowCount(table);
        if (!table || !count || ![table.delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) return NO;
        [table layoutIfNeeded];
        NSMutableArray *groups = [NSMutableArray array];
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            NSMutableArray *rows = [NSMutableArray array];
            for (NSInteger index = 0; index < [table numberOfRowsInSection:section]; index++) {
                NSIndexPath *path = [NSIndexPath indexPathForRow:index inSection:section];
                SGRSheetRow *row = [self rowAt:path inTable:table];
                // Do not display a partial list or guess its actions.
                if (!row) return NO;
                UITableViewCell *cell = [table cellForRowAtIndexPath:path];
                row.checked = row.checked || cell.accessoryType == UITableViewCellAccessoryCheckmark ||
                    (cell.accessibilityTraits & UIAccessibilityTraitSelected) != 0;
                // The picker's view model says which rule is on; its cell only draws it.
                UIViewController *picker = self.sheet;
                id model = [picker respondsToSelector:@selector(viewModel)] ? [picker valueForKey:@"viewModel"] : nil;
                SEL selected = NSSelectorFromString(@"isItemSelectedAtIndexPath:");
                if ([model respondsToSelector:selected]) row.checked = ((BOOL (*)(id, SEL, id))objc_msgSend)(model, selected, path);
                row.image = nil;
                [rows addObject:row];
            }
            if (rows.count) [groups addObject:rows];
        }
        if (!groups.count) return NO;
        _table = table;
        _groups = groups;
        [self completeSpecialRows];
        return YES;
    }
    if ([self.sheet isKindOfClass:SGRLibraryCreateSheetClass()]) {
        NSArray<SGRSheetRow *> *rows = SGRReadLibraryCreateRows(self.sheet.viewIfLoaded);
        if (!rows.count) return NO;
        _groups = @[rows];
        [self completeSpecialRows];
        return YES;
    }
    UITableView *table = tableIn(self.sheet.viewIfLoaded, 0);
    if (!table || rowCount(table) == 0) return NO;
    SGAlbumQueueInstall(self.sheet);
    SGBatchTranslationInstall(self.sheet);
    SGSongBlockInstall(self.sheet);
    SGStatsMenuInstall(self.sheet);
    CFTimeInterval started = CACurrentMediaTime();
    [table layoutIfNeeded];
    _table = table;
    NSMutableArray<NSArray<SGRSheetRow *> *> *groups = [NSMutableArray array];
    NSArray<SGRSheetRow *> *header = [self modRows:modRowsIn(table.tableHeaderView)];
    if (header.count) [groups addObject:header];
    NSUInteger read = 0;
    for (NSInteger section = 0; section < table.numberOfSections; section++) {
        NSMutableArray<SGRSheetRow *> *rows = [NSMutableArray array];
        for (NSInteger index = 0; index < [table numberOfRowsInSection:section]; index++) {
            SGRSheetRow *row = [self rowAt:[NSIndexPath indexPathForRow:index inSection:section] inTable:table];
            if (row) [rows addObject:row];
        }
        read += rows.count;
        if (rows.count) [groups addObject:rows];
    }
    NSArray<SGRSheetRow *> *footer = [self modRows:modRowsIn(table.tableFooterView)];
    if (footer.count) [groups addObject:footer];
    _groups = groups;
    [self watchNativePlaySlots];
    CFTimeInterval now = CACurrentMediaTime(), from = self.touchedAt ?: self.takenAt;
    SGLog(@"system menu: %lu of Spotify's rows and %lu of the mod's read in %.0f ms, %.2f s after the %@", (unsigned long)read,
          (unsigned long)(header.count + footer.count), (now - started) * 1000, now - from, self.touchedAt ? @"⋯ touch" : @"takeover");
    if (self.items) [self matchQuick];
    else [self matchPageQuick];
    if (self.direct || self.kind.length) [self storeRows];
    // A page's menu: its anchor's menu becomes the rows themselves. UIKit builds the menu it shows again from the
    // anchor's (the one asked for while the sheet came up is never on screen), so the menu comes up whole instead of
    // from its loading row, growing down as the rows come (device, 2026-10-23).
    // Not while the menu is up: a button given a new menu as its own shows that one over it, a
    // second menu over the first. The menu up is put right in place instead (refreshMore, the deferred rows).
    if (!self.items && self.anchor && !self.ended && !self.displayed) {
        SGRDropdownUpdate(self.anchor, [self ownedMenu]);
    }
    if (self.openWhenRead && !self.ended && !self.displayed) {
        self.openWhenRead = NO;
        // From the hidden anchor inside the ⋯, as the page's menus opened from Spotify's sheet are (present): the mod's
        // button over the ⋯ had turned the touch down, and a menu asked of it from code then never came (Spotify's
        // sheet shown instead, a second later).
        UIView *button = self.anchor.superview;
        if (button) {
            self.anchor = anchorIn(button);
            [self present];
        }
        // Should the menu not come up, Spotify's sheet is shown, so the tap still gets its options.
        __weak SGRMenuSession *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRMenuSession *session = weakSelf;
            if (!session || session.displayed || session.ended || session.revealed) return;
            SGLog(@"system menu: the page's menu did not open from code, Spotify's sheet shown");
            [session reveal];
        });
    }

    NSArray<dispatch_block_t> *waiting = _whenRead;
    _whenRead = [NSMutableArray array];
    for (dispatch_block_t block in waiting) block();
    [self refreshQuickRow];
    [self refreshMore];
    return YES;
}

- (SGRSheetRow *)rowAt:(NSIndexPath *)path inTable:(UITableView *)table {
    return [self usesDJPreviewRows] ? SGRContextMenuReadDJRow(table, path) : SGRContextMenuReadRow(table, path);
}

- (NSArray<SGRSheetRow *> *)modRows:(NSArray<UIControl *> *)controls {
    NSMutableArray<SGRSheetRow *> *rows = [NSMutableArray array];
    for (UIControl *control in controls) {
        SGRSheetRow *row = [SGRSheetRow new];
        row.control = control;
        row.identifier = control.accessibilityIdentifier;
        row.title = control.accessibilityLabel;
        row.image = SGRContextMenuGlyph(control, row.title);
        row.enabled = YES;
        [rows addObject:row];
    }
    return rows;
}

// Marks Spotify's rows that are quick items, remembers which this kind of sheet has, and says so in the log,
// once a kind.
// A page's: the quick row only when its sheet has all three (Share, Add to Playlist, Add to Queue), as the player's has
// them; with fewer, its rows stay as they are, none taken out of the list.
- (void)matchPageQuick {
    [self matchQuick];
    NSUInteger found = 0;
    for (NSArray<SGRSheetRow *> *group in _groups) for (SGRSheetRow *row in group) if (row.quick) found++;
    if (found == quickItems().count) return;
    for (NSArray<SGRSheetRow *> *group in _groups) for (SGRSheetRow *row in group) row.quick = nil;
    if (!sg_quickSeen) sg_quickSeen = [NSMutableDictionary dictionary];
    sg_quickSeen[self.kind ?: @""] = @[];
}

// A page's whole menu: its quick row when it has all three, then its rows.
- (NSArray<UIMenuElement *> *)pageElements:(NSArray<UIMenuElement *> *)rows {
    NSArray<NSString *> *seen = sg_quickSeen[self.kind ?: @""];
    BOOL all = _groups ? [self rowForQuick:@"share"] && [self rowForQuick:@"add to playlist"] && [self rowForQuick:@"add to queue"]
                       : seen.count == quickItems().count;
    UIMenu *quick = all ? [self quickRow] : nil;
    return quick ? [@[quick] arrayByAddingObjectsFromArray:rows] : rows;
}

- (void)matchQuick {
    NSString *kind = self.kind ?: @"";
    NSMutableArray<NSString *> *found = [NSMutableArray array];
    NSMutableArray<NSString *> *every = [NSMutableArray array];
    for (NSArray<SGRSheetRow *> *group in _groups) {
        for (SGRSheetRow *row in group) {
            if (!row.path) continue;
            [every addObject:[NSString stringWithFormat:@"%@ (%@)", row.title, row.identifier ?: @"no id"]];
            NSString *title = [row.title.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            for (NSArray<NSString *> *item in quickItems()) {
                if (!([row.identifier isEqualToString:item[3]] || [title isEqualToString:item[2]]) || [found containsObject:item[2]]) continue;
                row.quick = item[2];
                [found addObject:item[2]];
            }
            // One that Spotify grays out leads nowhere, and stays under More as Spotify has it.
            if (self.items && row.enabled && SGRMenuIsGoRow(row.identifier) && ![found containsObject:row.identifier]) {
                row.quick = row.identifier;
                [found addObject:row.identifier];
            }
            // Out of More only where the mod's item stands for it.
            if (self.items && SGRPlayerLyricLineOn() && ([row.identifier isEqualToString:kLyricsOffNumber] || [row.identifier isEqualToString:kLyricsOnNumber])) {
                row.quick = kLyricsRow;
                [found addObject:kLyricsRow];
            }
        }
    }
    if (!sg_quickSeen) sg_quickSeen = [NSMutableDictionary dictionary];
    sg_quickSeen[kind] = found;
    static NSMutableSet<NSString *> *logged;
    if (!logged) logged = [NSMutableSet set];
    if ([logged containsObject:kind] || logged.count >= 4) return;
    [logged addObject:kind];
    SGLog(@"system menu: the rows of a %@ sheet: %@", kind.length ? kind : @"player", [every componentsJoinedByString:@", "]);
    SGLog(@"system menu: quick items matched by number or title: %@", found.count ? [found componentsJoinedByString:@", "] : @"none");
}

#pragma mark the pick

// A quick item picked: its row fired, after the rows come in if they are not in yet, for up to kQuickWait;
// with no such row, or none in time, Spotify's sheet is shown, so the pick is never lost.
- (void)fireQuick:(NSString *)quick {
    if (_groups) {
        [self fireQuickNow:quick];
        return;
    }
    SGLog(@"system menu: %@ picked before the sheet had its rows, waiting up to %.0f s", quick, kQuickWait);
    _waiting = YES;
    __weak SGRMenuSession *weakSelf = self;
    if (!_whenRead) _whenRead = [NSMutableArray array];
    [_whenRead addObject:^{ [weakSelf fireQuickNow:quick]; }];
    if (self.direct) [self requestSheet];
    if (self.presented) [self pollRows];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kQuickWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRMenuSession *session = weakSelf;
        if (!session || !session->_waiting) return;
        session->_waiting = NO;
        SGLog(@"system menu: the sheet had no rows %.0f s after %@ was picked, Spotify's sheet shown", kQuickWait, quick);
        [session reveal];
    });
}

// A stored row picked: the live row of that title and identifier (nil for a row stored without one) is fired once the
// rows are in.
- (void)fireTitle:(NSString *)title identifier:(NSString *)identifier {
    if (!_groups) {
        SGLog(@"system menu: %@ picked from the stored rows, waiting up to %.0f s for Spotify's", title, kQuickWait);
        _waiting = YES;
        __weak SGRMenuSession *weakSelf = self;
        if (!_whenRead) _whenRead = [NSMutableArray array];
        [_whenRead addObject:^{
            SGRMenuSession *session = weakSelf;
            // No sheet came for the pick: it is not asked for once more.
            if (session && (session->_groups || session.presented)) [session fireTitle:title identifier:identifier];
        }];
        [self requestSheet];
        if (self.presented) [self pollRows];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kQuickWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRMenuSession *session = weakSelf;
            if (!session || !session->_waiting) return;
            session->_waiting = NO;
            SGLog(@"system menu: the sheet had no rows %.0f s after %@ was picked, Spotify's sheet shown", kQuickWait, title);
            [session reveal];
        });
        return;
    }
    _waiting = NO;
    if (!self.playlistSort) {
        UIView *more = self.spotify ?: self.anchor.superview;
        UIView *sort = self.moreSortSource;
        if (sort && !self.moreSortVisible && [self isMoreSortTitle:title identifier:nil]) {
            UIViewController *presented = self.presented;
            void (^openSort)(void) = ^{
                if (!SGROpenLegacyPlaylistSort(more, sort)) {
                    SGRNotePlaylistSortSource(more); SGRActivate(sort);
                }
            };
            if (presented.presentingViewController) [presented dismissViewControllerAnimated:NO completion:openSort];
            else openSort();
            return;
        }
    }
    for (NSArray<SGRSheetRow *> *group in _groups) {
        for (SGRSheetRow *row in group) {
            if ([row.title isEqualToString:title] && (!identifier || [row.identifier isEqualToString:identifier])) {
                if ((self.libraryCreate || self.playlistSort) && !row.enabled) { [self dismissAll]; return; }
                [self fire:row];
                return;
            }
        }
    }
    SGLog(@"system menu: Spotify's rows no longer have %@, its sheet shown", title);
    [self reveal];
}

- (void)fireQuickNow:(NSString *)quick {
    _waiting = NO;
    SGRSheetRow *row = [self rowForQuick:quick];
    if (row) {
        [self fire:row];
        return;
    }
    SGLog(@"system menu: this sheet has no %@ row, Spotify's sheet shown", quick);
    [self reveal];
}

// A row of the sheet's fired, on the sheet still hidden under where the menu was.
- (void)fire:(SGRSheetRow *)row {
    UIViewController *presented = self.presented;
    if (!presented.presentingViewController || self.revealed) return;
    // A page still open (its menu closed with a pick of the root menu's) is closed first, so the row is picked on the sheet
    // as it was.
    if (_pageRow) {
        __weak SGRMenuSession *weakSelf = self;
        [self closePage:^{ [weakSelf fire:row]; }];
        return;
    }
    sg_firing = self;
    _rowPresented = NO;
    _firedRow = row;
    _firedPlain = ![self isDJPreviewPage:row.title] && [self opensPlainPage:row.title];
    [self press:row];
    // A row that opens a page has its page read into a menu of its own (takePage); one that leaves the sheet up some other
    // way shows it after kSettle, or kPageWait for a row known to open a page, which Spotify can take longer than kSettle
    // to bring.
    NSTimeInterval settle = [self opensPage:row.title identifier:row.identifier] ? kPageWait : kSettle;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(settle * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // A page the row opened is the menu's now (takePage).
        if (self->_firedRow != row) return;
        if (sg_firing == self) sg_firing = nil;
        UIViewController *still = self.presented;
        if (self.revealed || !still.presentingViewController || still.isBeingDismissed || !still.viewIfLoaded.window) return;
        // Spotify put up a sheet of the row's own (Sleep timer's): that is what shows; the card it came from goes,
        // unseen, never over it.
        if (self->_rowPresented) {
            SGLog(@"system menu: the row picked (%@) put up a sheet of its own, Spotify's hidden card goes unseen", row.title);
            [still.presentingViewController dismissViewControllerAnimated:NO completion:nil];
            return;
        }
        if (self.playlistSort && row.path) {
            [self dismissAll];
            return;
        }
        UINavigationController *navigation = self.sheet.navigationController;
        SGLog(@"system menu: the row picked (%@) left Spotify's sheet up without pushing a page, so it is shown (it holds %@%@)", row.title,
              navigation ? [[navigation.viewControllers valueForKey:@"class"] componentsJoinedByString:@" > "] : NSStringFromClass(self.sheet.class),
              still.presentedViewController ? [NSString stringWithFormat:@", and presents %@", NSStringFromClass(still.presentedViewController.class)] : @"");
        [self reveal];
        if (self->_djPickerHosted) SGRDropdownDismissFrom(self.anchor);
    });
}

// The menu is gone. A pick is fired now, on the sheet still hidden under it; anything else leaves the sheet
// nothing to do, so it goes. Done a turn later, once the menu's own presentation is off the sheet.
- (void)menuEnded {
    if (self.ended) return;
    self.ended = YES;
    [_nativePlayPoll invalidate];
    _nativePlayPoll = nil;
    void (^pick)(void) = self.pick;
    self.pick = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presented = self.presented;
        if (self.revealed) return;
        // The player's menu with no sheet yet: a pick asks for it and waits for its rows; with no pick, a sheet
        // still on its way goes as it comes.
        // Not a page's own menu: Spotify let go of its sheet for the page, which is what is up.
        // A sheet that has come but waits for the one before it to go (adoptSheet) is still on its way too.
        if (self.direct && !self->_page && (!presented || !self->_arrived)) {
            if (pick) pick();
            else self->_dropOnArrival = YES;
            return;
        }
        // A page's own menu whose sheet Spotify took down (Sleep timer's) still has the page to pick on or let go of.
        if (!presented.presentingViewController && !self->_page) return;
        if (!pick) {
            self->_menuGone = YES;
            [self dismissAll];
            // Never a hidden sheet left behind: should UIKit have turned the dismissal down, it is asked again.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIViewController *still = self.presented;
                if (!still.presentingViewController || still.isBeingDismissed || self.revealed) return;
                SGLog(@"system menu: Spotify's hidden sheet was still up after the menu closed, dismissed again");
                [still.presentingViewController dismissViewControllerAnimated:NO completion:nil];
            });
            return;
        }
        pick();
    });
}

// UIKit also paints a 12% UIDimmingView inside the presenting drop-shadow
// wrapper, outside Navigation's hidden UITransitionView. Follow only the
// presenter's own ancestry: never search the window for every dimming view.
- (void)hidePresenterDimmerForContainer:(UIView *)container {
    if (!SGUseLegacyGlass() || !container.window || container.window == sg_host) return;
    UIViewController *outer = outermost(self.presented);
    UIView *root = (outer.presentingViewController ?: self.presenter).viewIfLoaded;
    if (root.window != container.window) root = self.anchor;
    if (root.window != container.window || [root isDescendantOfView:container]) return;
    for (UIView *branch = root; branch && branch != container.window; branch = branch.superview) {
        if (!SGClassIs(branch.class, @"UIDropShadowView")) continue;
        BOOL found = NO;
        for (UIView *dimmer in branch.subviews) {
            if (!SGClassIs(dimmer.class, @"UIDimmingView") || [root isDescendantOfView:dimmer]) continue;
            found = YES;
            if (!_presenterDimmers) _presenterDimmers = [NSMapTable weakToStrongObjectsMapTable];
            NSArray *held = [_presenterDimmers objectForKey:dimmer];
            if (held && objc_getAssociatedObject(dimmer, &kPresenterDimmerKey) == held && dimmer.layer.mask == held[0]) continue;
            NSArray *prior = objc_getAssociatedObject(dimmer, &kPresenterDimmerKey);
            id original = prior && dimmer.layer.mask == prior[0] ? prior[1] : (id)dimmer.layer.mask ?: NSNull.null;
            CALayer *mask = [CALayer layer]; // empty, so UIKit may still animate its own dimmer opacity
            NSArray *record = @[mask, original];
            [_presenterDimmers setObject:record forKey:dimmer];
            objc_setAssociatedObject(dimmer, &kPresenterDimmerKey, record, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            dimmer.layer.mask = mask;
            [CATransaction commit];
        }
        if (found) break;
    }
}

- (void)restorePresenterDimmers {
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (UIView *dimmer in _presenterDimmers) {
        NSArray *held = [_presenterDimmers objectForKey:dimmer];
        // A subsequent owned sheet may already have taken over this same view.
        if (objc_getAssociatedObject(dimmer, &kPresenterDimmerKey) != held) continue;
        if (dimmer.layer.mask == held[0]) dimmer.layer.mask = held[1] == NSNull.null ? nil : held[1];
        objc_setAssociatedObject(dimmer, &kPresenterDimmerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [_presenterDimmers removeAllObjects];
    [CATransaction commit];
}

// Spotify's sheet as it would have been: what the menu falls back to, and what a row that opens a page of
// the sheet's own leads to. Speed and pitch's block comes back into it (SGPlayerMenuReplaced).
// The sheet unseen and out of the way of touches, so one left up for any reason never stands between a finger
// and the player.
- (void)hide {
    UIView *container = self.container;
    container.alpha = 0;
    container.userInteractionEnabled = NO;
    if ((self.libraryCreate || self.playlistSort) && container.window != sg_host) {
        [self hidePresenterDimmerForContainer:container];
        if (!_hiddenDimmers) _hiddenDimmers = [NSMapTable weakToStrongObjectsMapTable];
        for (UIView *sibling in container.superview.subviews) {
            if (sibling == container || sibling == self.anchor) continue;
            NSString *name = NSStringFromClass(sibling.class).lowercaseString;
            if (![name containsString:@"dimming"] && ![name containsString:@"dimview"]) continue;
            if (![_hiddenDimmers objectForKey:sibling]) [_hiddenDimmers setObject:@(sibling.layer.opacity) forKey:sibling];
            [CATransaction begin]; [CATransaction setDisableActions:YES]; sibling.layer.opacity = 0; [CATransaction commit];
        }
    }
}

- (void)reveal {
    if (self.revealed || !self.presented) return;
    self.revealed = YES;
    if ((self.direct && (self.libraryCreate || self.playlistSort)) || _djPickerHosted) SGRDropdownDismissFrom(self.anchor);
    _djPickerHosted = NO;
    UIView *container = self.container;
    raiseHost(container.window);
    [self restorePresenterDimmers];
    for (UIView *dimmer in _hiddenDimmers) dimmer.layer.opacity = [[_hiddenDimmers objectForKey:dimmer] floatValue];
    [_hiddenDimmers removeAllObjects];
    container.userInteractionEnabled = YES;
    SGRAnimate(SGRMotionFade, ^{ container.alpha = 1; }, nil);
    [self.sheet.viewIfLoaded setNeedsLayout];
}

@end

// The session on the sheet or a controller it is inside of. With `fresh`, as the sheet appears, a session whose
// menu has opened is an earlier showing's (a controller Spotify kept and shows again): it is let go, so this
// showing is looked at afresh rather than left to a session that is over.
static SGRMenuSession *sessionFor(UIViewController *controller, BOOL fresh) {
    for (UIViewController *vc = controller; vc; vc = vc.parentViewController) {
        SGRMenuSession *session = objc_getAssociatedObject(vc, &kSessionKey);
        if (!session) continue;
        if (!fresh || !session.opened || session.direct) return session;
        SGLog(@"system menu: a ⋯ sheet appears again holding an earlier showing's session (on %@), let go", NSStringFromClass(vc.class));
        objc_setAssociatedObject(vc, &kSessionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return nil;
}

BOOL SGPlayerMenuReplaced(UIViewController *menu) {
    if (!SGBelowiOS26()) return SGPlayerMenuReplacedIOS26(menu);
    SGRMenuSession *session = sessionFor(menu, NO);
    return session && !session.revealed;
}

#pragma mark - the ⋯

void SGRSystemMenuWatch(UIView *button, SGRMenuItems items, SGRMenuKind kind) {
    if (!SGBelowiOS26()) {
        SGRSystemMenuWatchIOS26(button, items, kind);
        return;
    }
    if (![button isKindOfClass:UIControl.class]) return;
    SGRMenuFront *front = objc_getAssociatedObject(button, &kFrontKey);
    if (!front) {
        front = [SGRMenuFront buttonWithType:UIButtonTypeCustom];
        [front addTarget:front action:@selector(accessibilityActivate) forControlEvents:UIControlEventPrimaryActionTriggered];
        front.showsMenuAsPrimaryAction = NO;
        // No UIKit menu provider: SGRDropdownController handles the presentation.
        // UIKit opens a button's menu on touch down only while the button holds one; a finger's touch on a
        // button with none is taken and opens nothing (phone, and harness/system-menu with a finger's touch,
        // 2026-10-06; -performPrimaryAction, which the harness tapped with before, opens the menu either way).
        front.menu = nil;
        front.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        front.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        front.isAccessibilityElement = YES;
        front.accessibilityTraits = UIAccessibilityTraitButton;
        objc_setAssociatedObject(button, &kFrontKey, front, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGLog(@"system menu: the %@ (%@) opens the menu from a button of the mod's over it", items ? @"player's ⋯" : @"page's pinned ⋯",
              NSStringFromClass(button.class));
    }
    front.spotify = (UIControl *)button;
    front.items = items;
    front.kind = kind;
    // VoiceOver reaches the mod's button rather than Spotify's ⋯, with the ⋯'s own words, so it opens the menu too.
    // The words are read on every pass: a row's cell is used again for another song.
    if (button.accessibilityLabel.length) front.accessibilityLabel = button.accessibilityLabel;
    if (button.isAccessibilityElement) button.isAccessibilityElement = NO;
    if (!front.accessibilityLabel.length) front.accessibilityLabel = SGL(@"More");
    BOOL placed = front.superview != button;
    if (placed) [button addSubview:front];
    else if (button.subviews.lastObject != front) [button bringSubviewToFront:front];
    if (!CGRectEqualToRect(front.frame, button.bounds)) { front.frame = button.bounds; placed = YES; }
    // Where the mod's button sits in the window next to the ⋯, and what a touch at the ⋯'s middle would reach,
    // so the phone log shows the placement: once per change of the one over the other, of the ⋯'s size or of
    // what the touch reaches, not of where the header is (the player's open and close move it every frame).
    if (!placed && objc_getAssociatedObject(front, &kPlacedKey)) return;
    if (!button.window || button.bounds.size.width <= 0) return;
    CGRect over = [front convertRect:front.bounds toView:nil], under = [button convertRect:button.bounds toView:nil];
    CGPoint middle = CGPointMake(CGRectGetMidX(under), CGRectGetMidY(under));
    UIView *hit = [button.window hitTest:middle withEvent:nil];
    NSString *reaches = hit == front ? @"it" : NSStringFromClass(hit.class);
    NSString *key = [NSString stringWithFormat:@"%@ %@ %@", NSStringFromCGPoint(CGPointMake(over.origin.x - under.origin.x, over.origin.y - under.origin.y)),
                     NSStringFromCGSize(over.size), NSStringFromCGSize(under.size)];
    key = [key stringByAppendingFormat:@" %@", reaches];
    if (![key isEqualToString:objc_getAssociatedObject(front, &kPlacedKey)]) {
        objc_setAssociatedObject(front, &kPlacedKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
        SGLog(@"system menu: the mod's ⋯ at %@ over Spotify's at %@ in the window; a touch at the ⋯'s middle reaches %@",
              NSStringFromCGRect(over), NSStringFromCGRect(under), reaches);
    }
}

UIControl *SGRSystemMenuFront(UIView *button) {
    if (!SGBelowiOS26()) return SGRSystemMenuFrontIOS26(button);
    return objc_getAssociatedObject(button, &kFrontKey);
}

void SGRSystemMenuRefresh(UIView *button) {
    SGRMenuAnchor *front = objc_getAssociatedObject(button, &kFrontKey), *anchor = objc_getAssociatedObject(button, &kAnchorKey);
    [front.session refreshMore];
    [anchor.session refreshMore];
}

static SGRMenuAnchor *anchorIn(UIView *host) {
    SGRMenuAnchor *anchor = objc_getAssociatedObject(host, &kAnchorKey);
    if (!anchor) {
        anchor = [SGRMenuAnchor buttonWithType:UIButtonTypeCustom];
        anchor.showsMenuAsPrimaryAction = NO;
        // The anchor is a placement/lifecycle token, never a UIKit menu provider.
        anchor.userInteractionEnabled = NO;
        // VoiceOver reaches the ⋯ itself, whose tap brings the menu up the same way.
        anchor.isAccessibilityElement = NO;
        anchor.accessibilityElementsHidden = YES;
        anchor.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        anchor.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(host, &kAnchorKey, anchor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (anchor.superview != host) [host addSubview:anchor];
    anchor.frame = host.bounds;
    return anchor;
}

static void specialKinds(UIView *source, SGRMenuSession *session) {
    pageKinds(source, session);
    NSString *page = session.kind;
    if (session.playlistSort && (!page.length || [page isEqualToString:session.fallbackKind])) {
        session.kind = nil;
        session.fallbackKind = nil;
        return;
    }
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"unknown";
    NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject ?: NSLocale.preferredLanguages.firstObject ?: @"unknown";
    NSString *prefix = session.playlistSort ? @"sort" : @"create";
    session.kind = page.length ? [NSString stringWithFormat:@"special.%@.%@.%@.%@", prefix, build, language, page] : nil;
    session.fallbackKind = nil;
}

void SGRWatchLegacyLibraryCreateDropdown(UIView *source) {
    if (!SGBelowiOS26() || ![source isKindOfClass:UIControl.class]) return;
    SGRSystemMenuWatch(source, nil, nil);
    SGRMenuFront *front = objc_getAssociatedObject(source, &kFrontKey);
    front.libraryCreate = YES;
    front.accessibilityLabel = source.accessibilityLabel ?: @"Create";
}

BOOL SGROpenLegacyPlaylistSort(UIView *source, UIView *nativeSource) {
    if (!SGBelowiOS26() || !source.window || !nativeSource) return NO;
    SGRMenuAnchor *anchor = anchorIn(source);
    if (SGRDropdownIsPresentingFrom(anchor) || (anchor.session && !anchor.session.ended && !anchor.session.revealed)) return YES;
    SGRMenuSession *session = [SGRMenuSession new];
    session.direct = YES; session.opened = YES; session.playlistSort = YES;
    session.touchedAt = session.takenAt = CACurrentMediaTime();
    session.anchor = anchor; session.specialNativeSource = nativeSource;
    specialKinds(source, session);
    anchor.session = session;
    if ([session beginSpecial]) return YES;
    anchor.session = nil;
    return NO;
}

// A menu of the player's ⋯ opened from code as a tap on it opens one: a session of its own on the rows stored, and
// Spotify's sheet asked for once it is up (shown). From the hidden anchor inside the ⋯, as readRows opens one.
static void openFreshMenu(SGRMenuFront *front) {
    if (!front.window || !front.spotify || SGRDropdownIsPresentingFrom(front)) return;
    if (front.libraryCreate && front.session && !front.session.ended && !front.session.revealed) return;
    SGRMenuSession *session = [SGRMenuSession new];
    session.direct = YES;
    session.opened = YES;
    session.touchedAt = session.takenAt = CACurrentMediaTime();
    session.front = front;
    session.spotify = front.spotify;
    session.items = front.items;
    session.libraryCreate = front.libraryCreate;
    if (front.libraryCreate) session.specialNativeSource = front.spotify;
    session.kind = front.kind ? front.kind() : nil;
    if (front.libraryCreate) specialKinds(front.spotify, session);
    else if (!front.items) pageKinds(front.spotify, session);
    session.anchor = front;
    front.session = session;
    if (!(front.libraryCreate ? [session beginSpecial] : [session showOwnedMenu:[session ownedMenu]])) {
        front.session = nil;
        if (front.libraryCreate) { SGRNoteLibraryCreateSource(front.spotify); SGRActivate(front.spotify); }
    }
}

// A page's ⋯ was touched this recently: a context menu sheet that is not taken over now is worth a line saying why.
static BOOL claimRecent(void) {
    return SGRPinnedMoreRecentButton() != nil;
}

// Why a sheet was not taken over: every time while a ⋯ touch is recent, so the next log of a ⋯ that opened
// Spotify's sheet says why; a few times otherwise, since every other context menu in the app passes here too.
static void whyNot(NSString *via, BOOL recent, NSString *reason) {
    static int logged;
    if (recent || logged++ < 4) SGLog(@"system menu: a sheet %@, not taken over: %@", via, reason);
}

// The controllers from `presented` down, for the log of a presentation that held no sheet.
static NSString *controllersIn(UIViewController *presented) {
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithObject:NSStringFromClass(presented.class)];
    if ([presented isKindOfClass:UINavigationController.class]) {
        for (UIViewController *vc in ((UINavigationController *)presented).viewControllers) [names addObject:NSStringFromClass(vc.class)];
    }
    for (UIViewController *child in presented.childViewControllers) [names addObject:NSStringFromClass(child.class)];
    return [names componentsJoinedByString:@" > "];
}

// Which page the ⋯ is on, read where the rest of the mod reads it: spt_pageURI or URI on the page's controllers, the
// album's or playlist's model (Shared/AlbumQueue's SGEntityPage, looked up by name: the menu harness has no Swift), or
// else the id at the end of Spotify's ⋯'s identifier (Components.UI.ContextMenuButton-<id>), all an artist page gives.
static NSString *pageIdentity(UIViewController *page, UIView *button) {
    Class entityPage = NSClassFromString(@"SGEntityPage");
    for (UIViewController *vc = page; vc; vc = vc.parentViewController) {
        for (NSString *name in @[@"spt_pageURI", @"URI"]) {
            SEL selector = NSSelectorFromString(name);
            if (![vc respondsToSelector:selector]) continue;
            id value = ((id (*)(id, SEL))objc_msgSend)(vc, selector);
            NSString *uri = [value isKindOfClass:NSURL.class] ? ((NSURL *)value).absoluteString : [value isKindOfClass:NSString.class] ? value : nil;
            if (uri.length) return uri;
        }
        if ([entityPage respondsToSelector:@selector(entityURI:)]) {
            id uri = ((id (*)(id, SEL, id))objc_msgSend)(entityPage, @selector(entityURI:), vc);
            if ([uri isKindOfClass:NSString.class] && [uri length]) return uri;
        }
    }
    UIView *spotify = [button respondsToSelector:@selector(source)] ? [button valueForKey:@"source"] : button;
    NSString *identifier = [spotify isKindOfClass:UIView.class] ? spotify.accessibilityIdentifier : nil;
    NSString *prefix = @"Components.UI.ContextMenuButton-";
    return identifier.length > prefix.length && [identifier hasPrefix:prefix] ? [identifier substringFromIndex:prefix.length] : nil;
}

// The kinds a page's rows are stored under: the page itself (pageIdentity), and its kind of page, by its controller's
// class, for a page whose own are not stored yet. Rows stored for another page of the kind show only until the live ones
// come, a fraction of a second, and a row picked before then fires only if the page's own sheet has a row of that
// title; otherwise the sheet itself is shown.
static void pageKinds(UIView *button, SGRMenuSession *session) {
    UIViewController *page = nil;
    for (UIResponder *r = button.nextResponder; r && !page; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) page = (UIViewController *)r;
    }
    if (!page) return;
    NSString *identity = pageIdentity(page, button);
    session.fallbackKind = [@"page." stringByAppendingString:NSStringFromClass(page.class)];
    session.kind = identity.length ? [@"page." stringByAppendingString:identity] : session.fallbackKind;
}

// Whether this sheet is a watched ⋯'s, and if so its session, with the sheet's presentation now the menu's.
// `via` says which way in asked, for the log.
static SGRMenuSession *takeOver(UIViewController *presented, NSString *via) {
    if (sortPickerIn(presented)) {
        UIView *button = takePlaylistSortSource();
        if (!button) return nil;
        SGRMenuSession *session = [SGRMenuSession new];
        session.playlistSort = YES;
        session.takenAt = CACurrentMediaTime();
        session.presented = presented;
        session.anchor = anchorIn(button);
        specialKinds(button, session);
        objc_setAssociatedObject(presented, &kSessionKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return session;
    }
    BOOL recent = claimRecent();
    UIViewController *sheet = sheetIn(presented);
    if (!sheet) {
        if (recent) SGLog(@"system menu: %@ presented soon after a page's ⋯ touch holds no ⋯ sheet (%@)", NSStringFromClass(presented.class),
                          controllersIn(presented));
        return nil;
    }
    // While a row picked on a menu's sheet fires, what comes up is that row's (Sleep timer's own sheet), never
    // a new ⋯ menu.
    if (sg_firing) {
        whyNot(via, YES, @"it came while a picked row fired, so it is the row's");
        return nil;
    }
    if (sg_pageSheet && outermost(presented) == sg_pageSheet) return nil;
    BOOL library = [sheet isKindOfClass:SGRLibraryCreateSheetClass()];
    UIView *button = library ? SGRTakeLibraryCreateSource() : SGRPinnedMoreRecentButton();
    CFTimeInterval touchedAt = 0;
    if (!button) {
        whyNot(via, recent, @"no page's ⋯ was touched");
        return nil;
    }
    if (!button.window) {
        whyNot(via, YES, [NSString stringWithFormat:@"the ⋯ touched (%@) is off screen", NSStringFromClass(button.class)]);
        return nil;
    }
    static BOOL canPresent, checked;
    if (!checked) {
        checked = YES;
        canPresent = [UIControl instancesRespondToSelector:NSSelectorFromString(@"performPrimaryAction")]
                  || [UIContextMenuInteraction instancesRespondToSelector:NSSelectorFromString(@"_presentMenuAtLocation:")];
    }
    if (!canPresent) {
        whyNot(via, YES, @"this iOS has no way to open a button's menu from code");
        return nil;
    }
    SGRMenuSession *session = [SGRMenuSession new];
    session.libraryCreate = library;
    session.touchedAt = touchedAt;
    session.takenAt = CACurrentMediaTime();
    session.presented = presented;
    session.anchor = anchorIn(button);
    if (library) specialKinds(button, session);
    else pageKinds(button, session);
    if (!library) SGRPinnedMoreSpend();
    objc_setAssociatedObject(presented, &kSessionKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGLog(@"system menu: the ⋯ sheet taken over %@ (%@)", via, session.items ? @"the player's" : @"a page's");
    return session;
}

// Should neither appearance call come to a sheet taken over as it laid out, its menu opens once its
// presentation is over all the same: looked at every tenth of a second for up to 3 s.
static SGRMenuSession *bindLateSpecial(UIViewController *controller) {
    SGRMenuSession *session = sg_pendingSpecial;
    if (!session || !(session.libraryCreate || session.playlistSort) || session.presented ||
        CACurrentMediaTime() - sg_requestedAt > kRequestWindow) return nil;
    UIViewController *outer = outermost(controller);
    if (!outer.presentingViewController) return nil;
    sg_pendingSpecial = nil; sg_requesting = nil;
    if (session.libraryCreate) SGRTakeLibraryCreateSource();
    if (session.playlistSort) takePlaylistSortSource();
    session.presented = outer;
    session.presenter = outer.presentingViewController;
    objc_setAssociatedObject(outer, &kSessionKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [session hide];
    dispatch_async(dispatch_get_main_queue(), ^{ [session sheetArrived]; });
    return session;
}

static void openWhenUp(SGRMenuSession *session, UIViewController *sheet, int tries) {
    __weak UIViewController *weakSheet = sheet;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *up = weakSheet;
        if (session.opened || !up) return;
        UIViewController *outer = up;
        while (outer.parentViewController) outer = outer.parentViewController;
        if ((!up.viewIfLoaded.window || outer.isBeingPresented) && tries < 30) {
            openWhenUp(session, up, tries + 1);
            return;
        }
        SGLog(@"system menu: the ⋯ sheet taken over as it laid out did not say it appeared, its menu opened anyway");
        [session open];
    });
}

// A row picked on the hidden sheet that pushes a page inside it (Voice language's): the page goes in without its slide
// and stays hidden, its rows read into the menu (takePage); a page whose rows do not read is shown, on the sheet.
%hook UINavigationController
- (void)pushViewController:(UIViewController *)page animated:(BOOL)animated {
    SGRMenuSession *session = sg_firing;
    UIView *container = session.container;
    if (!session || session.revealed || !container || ![self.viewIfLoaded isDescendantOfView:container]) {
        %orig;
        return;
    }
    if ([session takePage:page presented:NO]) {
        SGLog(@"system menu: the row picked pushed %@ inside Spotify's hidden sheet, read for the menu", NSStringFromClass(page.class));
        %orig(page, NO);
        [session pageArrived];
        return;
    }
    sg_firing = nil;
    SGLog(@"system menu: the row picked pushed %@ inside Spotify's sheet, which is shown on it", NSStringFromClass(page.class));
    %orig(page, NO);
    [session reveal];
}
%end

%hook UIViewController
- (void)presentViewController:(UIViewController *)presented animated:(BOOL)animated completion:(void (^)(void))completion {
    // UIKit's own menu is neither the sheet asked for nor the picked row's page. Taken as the page, it stayed up unseen,
    // and nothing could be presented until a relaunch.
    if (sg_redirecting || SGRContextMenuIsSystem(presented)) {
        %orig;
        return;
    }
    UIWindow *in = self.viewIfLoaded.window;
    // The sheet the player's menu asked Spotify for: into the mod's window, unseen. Once its menu has closed or its
    // ⋯ has left the screen, the user can have opened something else: only a sheet is taken then.
    SGRMenuSession *requesting = sg_requesting;
    BOOL special = requesting.libraryCreate || requesting.playlistSort;
    UIViewController *candidateSheet = requesting.libraryCreate ? sheetIn(presented) : nil;
    NSString *outerName = NSStringFromClass(presented.class);
    BOOL expected = (!special && ((!requesting.ended && requesting.anchor.window) || mayHoldSheet(presented))) ||
        (requesting.libraryCreate && [candidateSheet isKindOfClass:SGRLibraryCreateSheetClass()]) ||
        (requesting.playlistSort && sortPickerIn(presented)) ||
        (sg_dispatchingSpecial == requesting && [outerName containsString:@"Sheet"]);
    if (requesting && expected && in != sg_host && CACurrentMediaTime() - sg_requestedAt <= kRequestWindow && !SGIsAlertController(presented)) {
        sg_requesting = nil;
        if (sg_pendingSpecial == requesting) sg_pendingSpecial = nil;
        if (requesting.libraryCreate) SGRTakeLibraryCreateSource();
        if (requesting.playlistSort) takePlaylistSortSource();
        [requesting adoptSheet:presented from:self completion:completion];
        return;
    }
    SGRMenuSession *firing = sg_firing;
    // A row's page as a sheet of its own (Sleep timer's), hidden, its rows read into the menu. Spotify presents it from
    // the player, which UIKit turns down while the player's menu is up (a submenu keeps it up): it goes up from the hidden
    // sheet instead, over which it stays hidden.
    if (firing && [firing takePage:presented presented:YES]) {
        UIViewController *from = firing.presented;
        while (from.presentedViewController && !from.presentedViewController.isBeingDismissed) from = from.presentedViewController;
        if (!from.viewIfLoaded.window) from = self;
        SGLog(@"system menu: the row picked presents %@ from %@, which goes up from %@, hidden, read for the menu", controllersIn(presented),
              NSStringFromClass(self.class), NSStringFromClass(from.class));
        sg_redirecting = YES;
        [from presentViewController:presented animated:NO completion:^{
            if (completion) completion();
            [firing hidePage];
        }];
        sg_redirecting = NO;
        [firing hidePage];
        [firing pageArrived];
        return;
    }
    if (firing) {
        SGLog(@"system menu: while a picked row fires, %@ presents %@", NSStringFromClass(self.class), NSStringFromClass(presented.class));
        [firing rowPresented];
    }
    // Spotify presenting from its sheet in the mod's window, or from under it, while that sheet is hidden: it goes
    // up from Spotify's own presenter instead, in Spotify's window, where it can be seen.
    SGRMenuSession *hosted = sg_hosted;
    if (in && in == sg_host && hosted && !hosted.revealed && presented != hosted.presented) {
        UIViewController *from = hosted.presenter;
        while (from.presentedViewController && !from.presentedViewController.isBeingDismissed) from = from.presentedViewController;
        if (from) {
            SGLog(@"system menu: %@ presented from Spotify's hidden sheet goes up from %@ instead", NSStringFromClass(presented.class), NSStringFromClass(from.class));
            sg_redirecting = YES;
            [from presentViewController:presented animated:animated completion:completion];
            sg_redirecting = NO;
            return;
        }
    }
    SGRMenuSession *session = takeOver(presented, @"as it is presented");
    if (!session) {
        %orig;
        return;
    }
    %orig(presented, NO, ^{
        if (completion) completion();
        if (session.libraryCreate || session.playlistSort) [session hide];
        [session open];
    });
    if ((session.libraryCreate || session.playlistSort) && !session.revealed) [session hide];
}
%end

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
// A sheet Spotify puts up some other way than presentViewController: (the player's ⋯ on a phone), or inside a
// controller of its own that held no sheet yet when it was presented, is taken over as it first lays out or
// appears, from the same claim, and its menu opened once it has appeared.
//
// Its first layout can come before its presentation's container exists, so it is hidden at each layout and in
// viewWillAppear:, the first moment the container does exist, before it has drawn a frame; its dimming too, so
// the screen does not darken under the menu.
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *sheet = (UIViewController *)self;
    SGRMenuSession *session = sessionFor(sheet, NO);
    // Only a sheet on its way up, not one that was up before the ⋯ was touched laying out again.
    UIViewController *outer = sheet;
    while (outer.parentViewController) outer = outer.parentViewController;
    if (!session && claimRecent() && (!sheet.viewIfLoaded.window || outer.isBeingPresented)) {
        session = takeOver(sheet, @"as it lays out");
        if (session) openWhenUp(session, sheet, 0);
    }
    // Until its menu opens: a session that has opened hides its sheet itself, or is an earlier showing's. The
    // player's sheet stays hidden at every layout until it is shown.
    if (session && (!session.opened || session.direct) && !session.revealed) [session hide];
    hidePageSheet(sheet);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    SGRMenuSession *session = sessionFor((UIViewController *)self, YES);
    if (!session) session = takeOver((UIViewController *)self, @"as it appears");
    if (session && !session.revealed) [session hide];
    hidePageSheet((UIViewController *)self);
    if (session && !session.direct) dispatch_async(dispatch_get_main_queue(), ^{ [session tryEarly]; });
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    SGRMenuSession *session = sessionFor((UIViewController *)self, NO);
    if (session && !session.opened) [session open];
}
%end

// Some special sheets dismiss themselves when their native row is fired.
// Restore the external mask on the actual Navigation sheet's disappearance
// as well as on our explicit dismissal and fallback paths.
@interface SGRLegacyNavigationSheetContainer : UIViewController @end
%group SGRLegacyHiddenSheetLifecycle
%hook SGRLegacyNavigationSheetContainer
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    UIViewController *controller = (UIViewController *)self;
    SGRMenuSession *session = sessionFor(controller, NO);
    if (session && session.presented == controller &&
        (controller.isBeingDismissed || !controller.presentingViewController || !controller.viewIfLoaded.window)) {
        [session restorePresenterDimmers];
    }
}
%end
%end

// The pinned ⋯ of the playlist, album, artist and profile pages opens its menu the way the player's does: a button of the
// mod's over it takes the touch and opens the menu at once, on the rows that page had last, and Spotify's sheet is asked
// for once the menu is up, in the mod's window, its rows put in as they come. Opened from Spotify's sheet instead (the
// takeover below, still there for a ⋯ the Kit does not pin), a menu took two taps now and then and opened on a loading
// row.
static void watchPinnedMore(SGRMirrorButton *button) {
    SGRSystemMenuWatch(button, nil, nil);
}

%ctor {
    // Keep the reference iOS 26 implementation untouched. Own only Legacy dropdowns.
    if (!SGRedesignedUI() || !SGBelowiOS26()) return;
    %init;
    if (SGUseLegacyGlass()) {
        Class navigationSheet = SGRSwiftClass(@"NavigationUI_SheetImpl", @"ContainerViewController");
        if (navigationSheet) {
            %init(SGRLegacyHiddenSheetLifecycle, SGRLegacyNavigationSheetContainer = navigationSheet);
        }
    }
    SGRPinnedMoreHook = watchPinnedMore;
    SGRPassController(NSClassFromString(@"SPTSortingFilteringPickerViewController"), ^(UIViewController *controller) {
        SGRMenuSession *session = sessionFor(controller, NO) ?: bindLateSpecial(controller);
        // Some wrappers receive their picker only during layout, too late
        // for the original presentViewController: interception. Consume a
        // recent explicit Sort claim at the picker, just like Library Create.
        if (!session) {
            UIViewController *outer = outermost(controller);
            if (!outer.presentingViewController && !outer.isBeingPresented) return;
            if (!outer.isBeingPresented && !controller.viewIfLoaded.window) return;
            if (!sg_playlistSortSource.window || CACurrentMediaTime() - sg_playlistSortAt > kRequestWindow) return;
            session = takeOver(outer, @"when the sort picker appears");
            if (session) openWhenUp(session, controller, 0);
        }
        if (session.playlistSort && !session.revealed) [session hide];
    });
    SGRPassController(SGRLibraryCreateSheetClass(), ^(UIViewController *controller) {
        SGRMenuSession *session = sessionFor(controller, NO) ?: bindLateSpecial(controller);
        if (!session) {
            UIViewController *outer = outermost(controller);
            if (!outer.isBeingPresented && !controller.viewIfLoaded.window) return;
            session = takeOver(outer, @"as the create sheet appears");
            if (session) openWhenUp(session, controller, 0);
        }
        if (session && !session.revealed) [session hide];
    });
    SGRequireClasses(@[kSheetClass]);
}
