#import "Redesigned/Kit/SGRGlass.h"
#import "ContextMenuNative26.h"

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
#import "Redesigned/Player/Player.h"
#import "Redesigned/Playlist/Playlist.h"

// After a pick of Spotify's, how long its sheet has to start going, or to push a page of its own (which shows
// it at once), before it is taken to have stayed up for some other reason and is shown.
static const NSTimeInterval kSettle = 1;
// How often the sheet is asked for its rows until it has them.
static const NSTimeInterval kRowsPoll = 0.1;
// How long a pick made before the sheet has its live rows waits for them before the sheet is shown, and a menu before it
// says that they did not load.
static const NSTimeInterval kQuickWait = 4;
// How long the player's menu waits for Spotify's sheet once its ⋯ action has been run for it.
static const NSTimeInterval kRequestWindow = 3;
// The ⋯ under a menu below iOS 26: how fast it goes as the menu comes, and how long after the menu starts to go it comes
// back, as the menu has shrunk most of the way into it.
static const NSTimeInterval kButtonFade = 0.12, kButtonBackDelay = 0.12;
// How long a row that opens a page of Spotify's (Sleep timer's times) has for the page to come and show its rows.
static const NSTimeInterval kPageWait = 4;
// A song's menu comes up over its ⋯, so the second of two quick taps lands on one of its rows. From when a pick counts.
static const NSTimeInterval kDoubleTap = 0.5;
// The surface under a row whose menu is up: how far in from the screen's sides, its corners and how light it is.
static const CGFloat kLitInset = 8, kLitRadius = 12, kLitAlpha = 0.1;

static NSString *const kSheetClass = @"_TtC24ContextMenu_InternalImpl25ContextMenuViewController";
static NSString *const kListRowClass = @"_TtCE16Encore_LayoutKitO16EncoreFoundation6Encore7ListRow";
static NSString *const kTopMenu = @"com.vitrine.systemmenu.top";
static NSString *const kQuickMenu = @"com.vitrine.systemmenu.quick";
static NSString *const kOwnMenu = @"com.vitrine.systemmenu.own";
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

static char kAnchorKey, kFrontKey, kPlacedKey, kSessionKey, kLitKey, kMoreKey;
static NSUInteger sg_dropdownMenuDepth;
BOOL SGRDropdownMenuIsOpenedFromButtonIOS26(void) { return sg_dropdownMenuDepth > 0; }

@class SGR26MenuSession;
static void pageKinds(UIView *button, SGR26MenuSession *session);
@class SGR26MenuAnchor;
static SGR26MenuAnchor *anchorIn(UIView *host);
@class SGR26MenuFront;
static void openFreshMenu(SGR26MenuFront *front);
static void rowKinds(UIView *button, SGR26MenuSession *session);
static void lightRow(UIView *button, BOOL lit);
static NSString *songOf(UIView *button);
// The session whose pick is being fired on its hidden sheet, for a page the row pushes inside the sheet.
static __weak SGR26MenuSession *sg_firing;
// The menu that opens once its rows are read (openWhenRead), while it waits.
static __weak SGR26MenuSession *sg_waiting;
// The menu asking Spotify for its sheet, and when: the next presentation is that sheet. Held until the sheet comes or
// kRequestWindow is over: a menu closed before that is let go by its button, with a pick still waiting for the sheet or
// the sheet still to be dropped as it comes.
static SGR26MenuSession *sg_requesting;
static CFTimeInterval sg_requestedAt;
// The session whose sheet is in the mod's own window, and the presentation the mod is making itself.
static __weak SGR26MenuSession *sg_hosted;
static BOOL sg_redirecting;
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

BOOL SGRSystemMenuHoldsIOS26(UIViewController *sheet) {
    return sg_pageSheet && sheet == sg_pageSheet;
}

static NSString *pageMenuIdentifier(NSString *title) {
    return [@"com.vitrine.systemmenu.page." stringByAppendingString:title ?: @""];
}

static NSString *controllersIn(UIViewController *presented);

static UIMenu *inlineGroup(NSArray<UIMenuElement *> *children) {
    return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:children];
}

#pragma mark - one menu

@class SGR26MenuAnchor;

// One ⋯ tap: the sheet Spotify presented, the anchor the menu comes from, and what was picked.
//
// The player's ⋯ (`direct`) opens its menu itself, from a button of the mod's over Spotify's ⋯ (SGR26MenuFront),
// before Spotify has done anything: Spotify's sheet is asked for (requestSheet, Spotify's ⋯ action run from
// code) once the menu is up, and presented in a window of the mod's own under the app's (adoptSheet), unseen,
// for its rows and to run them. A page's ⋯ is the other way round: Spotify's sheet comes first, from its tap,
// and the menu is opened over it, hidden (takeOver, open).
@interface SGR26MenuSession : NSObject
@property (nonatomic) BOOL direct;
// The mod's button over the player's ⋯ this menu was opened from, to open a fresh menu from when Spotify's sheet has gone.
@property (nonatomic, weak) UIView *front;
// Spotify's ⋯ (direct), whose action brings its sheet up, and the controller Spotify presented that sheet from.
@property (nonatomic, weak) UIControl *spotify;
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, weak) UIViewController *presented;
@property (nonatomic, weak) SGR26MenuAnchor *anchor;
@property (nonatomic, copy) SGRMenuItems items;
@property (nonatomic, copy) NSString *kind;
// A page's: the rows stored for its kind of page, when none are stored for the page itself (kind).
@property (nonatomic, copy) NSString *fallbackKind;
// A row's: which song its ⋯ was for at the touch (songOf). Nil for the player's and a page's.
@property (nonatomic, copy) NSString *song;
@property (nonatomic) BOOL displayed, revealed, ended, opened;
// A page's ⋯ touched with no rows stored for it: the menu waits for Spotify's rows and opens whole, from code, rather
// than on the system's loading row.
@property (nonatomic) BOOL openWhenRead;
@property (nonatomic, copy) void (^pick)(void);
// When the ⋯ was touched (0 for a pinned ⋯, whose touch is the Kit's) and when the sheet was taken over, for
// the log of where the time to the menu goes.
@property (nonatomic) CFTimeInterval touchedAt, takenAt, shownAt;
- (void)open;
- (void)tryEarly;
- (void)present;
- (void)shown;
- (void)reveal;
- (void)hide;
- (void)menuEnded;
- (UIView *)container;
- (void)requestSheet;
- (void)adoptSheet:(UIViewController *)presented from:(UIViewController *)presenter completion:(void (^)(void))completion;
- (void)rowPresented;
// A row picked (`fire:` or a submenu opening) pushed `page` inside the hidden sheet or presented it: whether the
// session keeps it hidden to read its rows into the menu (pageArrived, once it is in).
- (BOOL)takePage:(UIViewController *)page presented:(BOOL)presented;
- (void)pageArrived;
- (void)hidePage;
- (UIMenu *)menu;
- (void)showSheetIfNoMenu;
// The rows stored for this menu's kind, nil when none are.
- (NSArray<UIMenuElement *> *)storedElements;
@end

// An invisible button over the ⋯ that only hosts the menu. It takes touches only while the menu is up
// (UIKit will not present a menu from a view that takes none), so a tap on the ⋯ reaches the ⋯.
@interface SGR26MenuAnchor : UIButton
@property (nonatomic, strong) SGR26MenuSession *session;
@end

// The player's ⋯ as a pull-down button of the mod's own (HIG, Pull-down buttons): an invisible button over
// Spotify's ⋯ that takes its touches and opens the menu on touch down, as UIKit opens any button's menu, so the
// menu waits for nothing of Spotify's and Spotify's ⋯ action does not run on the tap. Its menu is made afresh
// as it opens, with a session of its own.
@interface SGR26MenuFront : SGR26MenuAnchor
@property (nonatomic, weak) UIControl *spotify;
@property (nonatomic, copy) SGRMenuItems items;
@property (nonatomic, copy) SGRMenuKind kind;
// Over the ⋯ of a song or an episode in a list.
@property (nonatomic) BOOL row;
@end

@implementation SGR26MenuAnchor

// iOS 26's menu takes the place of the button it opens from: the button goes as the menu comes out of it and is back as
// the menu goes. Below iOS 26 the ⋯ under the menu is faded out for as long as the menu is up, rather than standing
// beside it. Its alpha before is put back, whatever the page had it at.
static char kFadedAlphaKey;

// iOS 26 opens a button's menu from the button's top, where the button was; below iOS 26 UIKit hangs it from the
// button's middle, a half button lower. It hangs from the top here.
- (CGPoint)menuAttachmentPointForConfiguration:(UIContextMenuConfiguration *)configuration {
    CGPoint point = [super menuAttachmentPointForConfiguration:configuration];
    if (@available(iOS 26.0, *)) return point;
    return CGPointMake(point.x, CGRectGetMinY(self.bounds));
}

static void fadeButton(UIView *button, BOOL away) {
    if (@available(iOS 26.0, *)) return;
    if (!button) return;
    NSNumber *was = objc_getAssociatedObject(button, &kFadedAlphaKey);
    if (away) {
        if (was) return;
        objc_setAssociatedObject(button, &kFadedAlphaKey, @(button.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView animateWithDuration:kButtonFade delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{ button.alpha = 0; } completion:nil];
        return;
    }
    if (!was) return;
    objc_setAssociatedObject(button, &kFadedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // The page set the ⋯'s alpha itself while the menu was up (the fade left it at 0): that is the one it keeps.
    if (button.alpha > 0.01) return;
    [UIView animateWithDuration:kButtonFade delay:kButtonBackDelay options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ button.alpha = was.doubleValue; } completion:nil];
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willDisplayMenuForConfiguration:configuration animator:animator];
    SGRGlassGroupMenuTransition(self, YES, animator, NO);
    [self.session shown];
    sg_dropdownMenuDepth++;
    // The ⋯ this anchor covers: the page's pinned one, or Spotify's for the player's (the mod's button sits inside it).
    fadeButton(self.superview, YES);
    lightRow(self.superview, YES);
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willEndForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willEndForConfiguration:configuration animator:animator];
    SGRGlassGroupMenuTransition(self, NO, animator, NO);
    fadeButton(self.superview, NO);
    lightRow(self.superview, NO);
    if (sg_dropdownMenuDepth) sg_dropdownMenuDepth--;
    SGR26MenuSession *session = self.session;
    self.session = nil;
    self.userInteractionEnabled = [self isKindOfClass:SGR26MenuFront.class];
    // At once, not at the end of the menu's dismissal: on the phone that end never came (the animator's
    // completion never ran), so every pick and close waited out a 3 s limit with the hidden sheet over the
    // player. The pick fires a turn later, which the sheet takes while the menu is still fading.
    [session menuEnded];
    // The player's ⋯ is pressed for as long as its menu is up (the touch that opened it was canceled at once,
    // as the menu came): its targets for the press  are told now that it is let go.
    if ([self isKindOfClass:SGR26MenuFront.class]) [self sendActionsForControlEvents:UIControlEventTouchUpOutside];
}

@end

@implementation SGR26MenuFront

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
    // Opened from code by the session that waited for its rows (openWhenRead): its menu, from the sheet it has, and no
    // second session asking Spotify for a second sheet.
    SGR26MenuSession *pending = self.session;
    if (pending && pending.presented && !pending.displayed && !pending.ended && !pending.revealed) {
        self.menu = [pending menu];
        return [super contextMenuInteraction:interaction configurationForMenuAtLocation:location];
    }
    // Touched again while Spotify's sheet is on its way: the menu comes with it.
    if (pending.openWhenRead && !pending.ended) return nil;
    // Two of them touched at once: while the first one's sheet is on its way it would be taken for this one's, and a pick
    // would act on the wrong song, and while the first one's menu waits for its rows this one would come up with it. The
    // same ⋯ can be another song's by then, its cell used again.
    SGR26MenuSession *other = sg_waiting && !sg_waiting.ended ? sg_waiting : sg_requesting;
    if (other && CACurrentMediaTime() - sg_requestedAt <= kRequestWindow
        && (other.spotify != self.spotify || (self.row && ![other.song isEqualToString:songOf(self.spotify)]))) return nil;
    SGR26MenuSession *session = [SGR26MenuSession new];
    session.direct = YES;
    session.opened = YES;
    session.touchedAt = session.takenAt = CACurrentMediaTime();
    session.anchor = self;
    session.front = self;
    session.spotify = self.spotify;
    session.items = self.items;
    session.kind = self.kind ? self.kind() : nil;
    // A page's pinned ⋯: its rows, stored under the page and its kind of page, and no quick row or More.
    if (self.row) rowKinds(self.spotify, session);
    else if (!self.items) pageKinds(self.spotify, session);
    self.session = session;
    // Nothing stored for this page or its kind yet: no menu at the touch, which would open on the system's loading row
    // and then have the rows laid over it. Spotify's sheet is asked for now, unseen, and the menu opens from here once
    // its rows are read (readRows), a fraction of a second later.
    if (!self.items && ![session storedElements].count) {
        session.openWhenRead = YES;
        sg_waiting = session;
        lightRow(self.superview, YES);
        [session requestSheet];
        [session showSheetIfNoMenu];
        return nil;
    }
    self.menu = [session menu];
    return [super contextMenuInteraction:interaction configurationForMenuAtLocation:location];
}

// One line per touch down, so the phone log says the finger reached the mod's button and what it held then.
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    SGLog(@"system menu: touch down on the mod's ⋯ at %@ in the window (menu %@, %@)", NSStringFromCGRect([self convertRect:self.bounds toView:nil]),
          self.menu ? @"held" : @"none", self.enabled && self.userInteractionEnabled ? @"taking touches" : @"not taking touches");
}

// UIKit cancels the touch as the menu comes up, and the press holds until the menu ends (willEndForConfiguration:).
// A touch canceled with no menu up is a touch let go.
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
@interface SGR26SheetWindow : UIWindow
@end
@implementation SGR26SheetWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self || hit == self.rootViewController.viewIfLoaded ? nil : hit;
}
@end

static SGR26SheetWindow *sg_host;

static SGR26SheetWindow *hostWindow(UIWindowScene *scene) {
    if (!scene) return nil;
    if (sg_host.windowScene != scene) {
        sg_host = [[SGR26SheetWindow alloc] initWithWindowScene:scene];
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

BOOL SGRSystemMenuShowsSheetIOS26(void) {
    return sg_host.windowLevel > UIWindowLevelNormal && sg_host.rootViewController.presentedViewController;
}

// `presented` is about to go up from another window than Spotify asked for, the mod's or back in Spotify's: `more`, the ⋯
// of its menu, is what a popover comes from there (TransitionController's hook below).
static void comesFrom(UIViewController *presented, UIView *more) {
    objc_setAssociatedObject(presented, &kMoreKey, more, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void raiseHost(UIWindow *window) {
    // A picked row's own page (song credits) can be up in Spotify's window, under the sideways player.
    if (window && window != sg_host) SGRPlayerShowLandscape(NO);
    if (!window || window != sg_host || sg_host.windowLevel >= UIWindowLevelNormal) return;
    // Over the landscape player (PlayerLandscape.x) too, which stays: Spotify takes this sheet down when the scene turns.
    sg_host.windowLevel = UIWindowLevelNormal + 2;
    lowerWhenEmpty();
}

// The anchor's menu brought up from code: -performPrimaryAction, or the interaction's own way should that not bring it
// (`up` says whether it came).
static void openAnchorMenu(SGR26MenuAnchor *anchor, BOOL (^up)(void)) {
    SEL perform = NSSelectorFromString(@"performPrimaryAction");
    if ([anchor respondsToSelector:perform]) ((void (*)(id, SEL))objc_msgSend)(anchor, perform);
    if (up()) return;
    UIContextMenuInteraction *interaction = anchor.contextMenuInteraction;
    for (id<UIInteraction> each in anchor.interactions) {
        if (!interaction && [(id)each isKindOfClass:UIContextMenuInteraction.class]) interaction = (UIContextMenuInteraction *)each;
    }
    SEL present = NSSelectorFromString(@"_presentMenuAtLocation:");
    if ([interaction respondsToSelector:present]) {
        CGPoint middle = CGPointMake(CGRectGetMidX(anchor.bounds), CGRectGetMidY(anchor.bounds));
        ((void (*)(id, SEL, CGPoint))objc_msgSend)(interaction, present, middle);
    }
}

@implementation SGR26MenuSession {
    BOOL _showedStored;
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
    // The same for Go to Album and Go to Artist: the numbers of those shown.
    NSString *_goShown;
    BOOL _switchShown;   // the lyrics switch is among the menu's items
    NSTimer *_poll;
    CFTimeInterval _openedAt, _askedAt;
    // The menu is asked for while the sheet's presentation is still under way, which UIKit takes only some of
    // the time; if it does not come, it is asked for again once the sheet is up.
    BOOL _early, _wasEarly;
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
    BOOL _pagePresented;
    NSArray<SGRSheetRow *> *_pageRows;
    NSString *_pageTitle;
    NSTimer *_pagePoll;
    // The menu closed with nothing picked (a page still on its way goes as it comes); a menu opened again from code, for
    // a page or back from one, not up yet.
    BOOL _menuGone, _reopening;
    // The row of a page picked from its stored rows (a submenu) before the page came, to pick on it once it has; the row
    // fired opens a page that is no menu; when the page came.
    NSString *_pagePick;
    BOOL _firedPlain;
    CFTimeInterval _pageCameAt;
}

- (UIViewController *)sheet {
    return sheetIn(self.presented);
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
    SGR26MenuAnchor *anchor = self.anchor;
    if (!anchor.window || !self.presented.presentingViewController) {
        SGLog(@"system menu: the ⋯ left the screen before its menu could open, Spotify's sheet shown");
        [self reveal];
        return;
    }
    _openedAt = CACurrentMediaTime();
    // A turn later, so the menu never comes up in the same turn as the touch that opened Spotify's sheet.
    dispatch_async(dispatch_get_main_queue(), ^{ [self present]; });
}

// The first try, a turn after the sheet starts to appear, before its presentation is over: the wait for that is
// the most the mod adds between the touch and the menu (0.2 s and more in the simulator, even unanimated). UIKit
// brings a menu up then only some of the time, so a try that does not come is let go and open asks again once
// the sheet is up.
- (void)tryEarly {
    if (self.opened || self.displayed || self.ended || self.revealed) return;
    _early = _wasEarly = YES;
    [self present];
}

// The menu up from the anchor, at once, with what needs nothing of the sheet; Spotify's rows are read after it is
// asked for, so the time they take is not the menu's.
- (void)present {
    if (self.displayed || self.ended || self.revealed) return;
    if ([self.sheet isKindOfClass:SGRLibraryCreateSheetClass()] && ![self readRows]) {
        [self reveal];
        return;
    }
    if (!_whenRead) _whenRead = [NSMutableArray array];
    SGR26MenuAnchor *anchor = self.anchor;
    if (!anchor.window || !self.presented.presentingViewController) {
        SGLog(@"system menu: the ⋯ left the screen before its menu could open, Spotify's sheet shown");
        [self reveal];
        return;
    }
    if (!_askedAt) _askedAt = CACurrentMediaTime();
    anchor.session = self;
    anchor.menu = [self menu];
    anchor.userInteractionEnabled = YES;
    openAnchorMenu(anchor, ^BOOL{ return self.displayed; });
    // Both ways answer before they return; one more turn is given for an OS that answers a moment later.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.displayed && !self.ended && self->_early) {
            self->_early = NO;
            anchor.userInteractionEnabled = NO;
            anchor.session = nil;
            static int logged;
            if (logged++ < 3) SGLog(@"system menu: the menu asked for while Spotify's sheet came up did not come, asked again once it is up");
            return;
        }
        self->_early = NO;
        if (!self.displayed && !self.ended) {
            SGLog(@"system menu: the menu did not come up, Spotify's sheet shown");
            anchor.userInteractionEnabled = NO;
            anchor.session = nil;
            [self reveal];
            return;
        }
        if (![self readRows]) [self pollRows];
    });
}

// Where the time from the ⋯ touch to the menu on screen went, in seconds after the touch (after the takeover for
// a pinned ⋯).
- (void)shown {
    if (_reopening) {
        _reopening = NO;
        return;
    }
    if (self.displayed) return;
    self.displayed = YES;
    self.shownAt = CACurrentMediaTime();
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
          _wasEarly ? @" while the sheet came up" : @"", _openedAt ? [NSString stringWithFormat:@"the sheet up at %.2f", _openedAt - from] : @"before the sheet was up");
}

#pragma mark Spotify's sheet, for the player's menu

// Runs Spotify's ⋯ action from code, as the tap the menu kept from it would have: its sheet comes up, is taken
// for this menu (the presentation hook) and goes into the mod's window.
- (void)requestSheet {
    if (!self.direct || self.presented || (_requested && !_failed)) return;
    if (!self.items) SGRPinnedMoreNoteTap(self.spotify);
    _requested = YES;
    _failed = NO;   // a pick made after the first sheet never came asks again
    _requestedAt = CACurrentMediaTime();
    // An earlier menu of the same ⋯ closed before its sheet came: that sheet is this menu's. Asked for again, a second one
    // would come up as Spotify's.
    SGR26MenuSession *earlier = sg_requesting;
    BOOL onItsWay = earlier.ended && earlier.spotify == self.spotify && _requestedAt - sg_requestedAt <= kRequestWindow;
    sg_requesting = self;
    sg_requestedAt = _requestedAt;
    // Speed and pitch's sheet test (and Edit info's) counts the ⋯'s touch, which the menu kept from Spotify's ⋯. The
    // player's only: a page's sheet taken for the player's got Edit info for the local file that plays.
    if (self.items) SGPlayerMenuMarkPlayers();
    NSString *how = onItsWay ? @"the menu before it" : fireControl(self.spotify);
    SGLog(@"system menu: Spotify's sheet asked for, %.3f s after the touch down, by %@", _requestedAt - self.touchedAt, how);
    __weak SGR26MenuSession *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRequestWindow * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGR26MenuSession *session = weakSelf;
        if (session && sg_requesting == session) sg_requesting = nil;
        if (!session || session.presented || session->_groups) return;
        session->_failed = YES;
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
    __weak SGR26MenuSession *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRequestWindow * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGR26MenuSession *session = weakSelf;
        if (!session || !session.openWhenRead || session.displayed || session.ended) return;
        session.openWhenRead = NO;
        sg_waiting = nil;
        lightRow(session.spotify, NO);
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
    SGR26SheetWindow *host = hostWindow(presenter.viewIfLoaded.window.windowScene ?: self.anchor.window.windowScene);
    SGLog(@"system menu: Spotify's sheet (%@) came %.3f s after it was asked for, %.3f s after the touch down; kept in the mod's window",
          controllersIn(presented), self.takenAt - _requestedAt, self.takenAt - self.touchedAt);
    UIViewController *root = host.rootViewController;
    void (^present)(void) = ^{
        // A newer menu's sheet came while the one before this was going.
        if (sg_hosted != self) return;
        comesFrom(presented, self.spotify);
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
        if (!self.sheet) {
            [self reveal];
            return;
        }
        [self.presented.presentingViewController dismissViewControllerAnimated:NO completion:nil];
        return;
    }
    if (![self readRows]) [self pollRows];
}

// Something of Spotify's was presented while a row picked on this sheet fired: the row's own sheet.
- (void)rowPresented {
    _rowPresented = YES;
}

#pragma mark the menu

// A page's ⋯: Spotify's rows, waited for. The player's: the quick row, the player's items and More, none of
// them waited for; More's rows are, when More is opened before the sheet has them.
- (UIMenu *)menu {
    if (!self.items) return [UIMenu menuWithTitle:@"" image:nil identifier:kTopMenu options:0 children:@[[self deferredRows]]];
    NSMutableArray<UIMenuElement *> *children = [NSMutableArray array];
    UIMenu *quick = [self quickRow];
    if (quick) [children addObject:quick];
    UIMenu *go = [self goGroup];
    if (go) [children addObject:go];
    NSArray<UIMenuElement *> *ours = [self ownItems];
    if (ours.count) [children addObject:[UIMenu menuWithTitle:@"" image:nil identifier:kOwnMenu options:UIMenuOptionsDisplayInline children:ours]];
    // More opens Spotify's rows as a submenu over the menu: as a section of the menu itself they made a long menu that
    // scrolled badly.
    UIMenu *more = [UIMenu menuWithTitle:SGL(@"More") image:[UIImage systemImageNamed:@"ellipsis.circle"] identifier:kMoreMenu options:0 children:@[[self deferredRows]]];
    [children addObject:inlineGroup(@[more])];
    return [UIMenu menuWithTitle:@"" image:nil identifier:kTopMenu options:0 children:children];
}

// The sheet's rows as menu items, but for the quick ones. Uncached: every menu reads the sheet it was opened with.
- (UIDeferredMenuElement *)deferredRows {
    __weak SGR26MenuSession *weakSelf = self;
    return [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        SGR26MenuSession *session = weakSelf;
        if (!session || session->_groups) {
            completion(session ? (session.items ? [session rowElements] : [session pageElements:[session rowElements]]) : @[]);
            return;
        }
        // The rows the last sheet of this kind had, at once, the live ones put in when they come: the player's for the
        // kind of track, a page's for that page or, failing it, for its kind of page. So no menu opens on the system's
        // loading row (every page's menu did, for the 0.2 s its sheet took).
        NSArray<UIMenuElement *> *stored = [session storedElements];
        if (stored.count) {
            session->_showedStored = YES;
            completion(session.items ? stored : [session pageElements:stored]);
            return;
        }
        if (session.direct) [session requestSheet];
        if (session->_failed) {
            completion([session unavailable]);
            return;
        }
        SGLog(@"system menu: Spotify's rows asked for before the sheet has them");
        [session->_whenRead addObject:^{
            SGR26MenuSession *read = weakSelf;
            NSArray<UIMenuElement *> *elements = read ? (read->_groups ? (read.items ? [read rowElements] : [read pageElements:[read rowElements]]) : [read unavailable]) : @[];
            completion(elements);
            // UIKit can leave its loading row up although the rows were handed to it: the menu it shows is built
            // again after this one, and its deferred element is never asked (the songs liked by one artist, device
            // 2026-10-23). The visible menu is then given the rows in place of it, tried as the menu comes on screen.
            for (NSNumber *after in @[@0.15, @0.45, @0.9]) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(after.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    SGR26MenuSession *later = weakSelf;
                    if (!later || later.ended) return;
                    [later.anchor.contextMenuInteraction updateVisibleMenuWithBlock:^UIMenu *(UIMenu *visible) {
                        NSUInteger at = [visible.children indexOfObjectPassingTest:^BOOL(UIMenuElement *child, NSUInteger index, BOOL *stop) {
                            return [child isKindOfClass:UIDeferredMenuElement.class];
                        }];
                        if (at == NSNotFound) return visible;
                        NSMutableArray<UIMenuElement *> *children = [visible.children mutableCopy];
                        [children replaceObjectsInRange:NSMakeRange(at, 1) withObjectsFromArray:elements];
                        return [visible menuByReplacingChildren:children];
                    }];
                });
            }
        }];
    }];
}

- (UIMenuElement *)elementFor:(SGRSheetRow *)row {
    if ([row.control isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)row.control;
        if (button.menu && button.showsMenuAsPrimaryAction) return button.menu;
    }
    if (row.path && row.enabled) {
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
- (BOOL)opensPage:(NSString *)title identifier:(NSString *)identifier {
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
    // A song's page is its own (its artists): the one before it is no submenu for the next.
    if (!title.length || self.song) return nil;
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
    if (!_pageRow.title.length || !_pageRows.count) return;
    if ([_pageRow.identifier isEqualToString:kSleepTimerItem] && spotifyTimerRuns()) return;
    NSMutableArray *rows = [NSMutableArray array];
    for (SGRSheetRow *row in _pageRows) {
        if (!row.title.length || !row.enabled) continue;
        // Sleep timer's check is the time set when it was read, which runs out: its stored rows carry none.
        BOOL checked = row.checked && ![_pageRow.identifier isEqualToString:kSleepTimerItem];
        [rows addObject:@{@"title": row.title, @"subtitle": row.subtitle ?: @"", @"checked": @(checked)}];
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *all = [[defaults dictionaryForKey:kPageMenusKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSDictionary *page = @{@"title": _pageTitle ?: _pageRow.title, @"rows": rows};
    NSString *key = pageMenuKey([self pageRowsKind], _pageRow.title);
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
    __weak SGR26MenuSession *weakSelf = self;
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

- (void)firePageTitled:(NSString *)title identifier:(NSString *)identifier thenPick:(NSString *)pick {
    SGLog(@"system menu: %@ picked from %@'s stored rows", pick, title);
    _pagePick = pick;
    [self fireTitle:title identifier:identifier];
}

// A row picked as a tap on it would be, on the hidden sheet.
- (void)press:(SGRSheetRow *)row {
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
    if (self.revealed || _page || _firedPlain) return NO;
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

// The page is in: its rows are looked for every tenth of a second, until kPageWait.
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
    if (!page.viewIfLoaded.window || CACurrentMediaTime() - _pageCameAt < 0.3) return NO;
    // A presented one that has appeared with no menu in it, whether it holds a page of another kind or nothing.
    if (_pagePresented) return !page.isBeingPresented && !sheetIn(page);
    BOOL heading = SGFirstView(page.view, ^BOOL(UIView *view) {
        return [view.accessibilityIdentifier isEqualToString:@"context-menu-header-view"];
    }) != nil;
    return !heading;
}

// The page's rows: a table's (Sleep timer's sheet), else Encore's list rows (Voice language's page).
- (BOOL)readPage {
    UIViewController *page = _page;
    UIView *root = _pagePresented ? sheetIn(page).viewIfLoaded : page.viewIfLoaded;
    if (!root) return NO;
    [root layoutIfNeeded];
    NSMutableArray<SGRSheetRow *> *rows = [NSMutableArray array];
    UITableView *table = tableIn(root, 0);
    if (table && rowCount(table)) {
        [table layoutIfNeeded];
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            for (NSInteger index = 0; index < [table numberOfRowsInSection:section]; index++) {
                SGRSheetRow *row = [self rowAt:[NSIndexPath indexPathForRow:index inSection:section] inTable:table];
                row.table = table;
                if (row) [rows addObject:row];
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
        }
    }
    if (!rows.count) return NO;
    _pageRows = rows;
    _pageTitle = headingIn(root);
    return YES;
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
    else [self revealPage];
}

- (NSArray<UIMenuElement *> *)pageRowElements {
    __weak SGR26MenuSession *weakSelf = self;
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    for (SGRSheetRow *row in _pageRows) {
        UIAction *action = [UIAction actionWithTitle:row.title image:row.image identifier:nil handler:^(UIAction *picked) {
            weakSelf.pick = ^{ [weakSelf firePageRow:row]; };
        }];
        action.subtitle = row.subtitle;
        if (row.checked) action.state = UIMenuElementStateOn;
        if (!row.enabled) action.attributes = UIMenuElementAttributesDisabled;
        [actions addObject:action];
    }
    return actions;
}

// The page's rows as a menu of their own from the ⋯, under the page's heading, with a way back to the menu.
- (void)showPageMenu {
    __weak SGR26MenuSession *weakSelf = self;
    UIAction *back = [UIAction actionWithTitle:SGL(@"Back") image:[UIImage systemImageNamed:@"chevron.backward"] identifier:nil handler:^(UIAction *picked) {
        weakSelf.pick = ^{ [weakSelf backFromPage]; };
    }];
    UIMenu *menu = [UIMenu menuWithTitle:_pageTitle ?: _pageRow.title image:nil identifier:pageMenuIdentifier(_pageRow.title) options:0
                                children:@[inlineGroup(@[back]), inlineGroup([self pageRowElements])]];
    [self reopenWith:menu];
}

// Back from a page's own menu: the page closed and the menu opened again, once the page's menu has gone.
// The session is held strongly until then. Where Spotify took its card down (Sleep timer's, which held it), only the
// pick's own wait (fire:, kPageWait) holds it once the menu has ended, so a Back more than 4 s after the times came found
// it gone and the menu never came back (9.1.90, iOS 26.3 simulator). The blocks are UIKit's and the queue's, let go once
// they have run, so nothing is kept alive after.
- (void)backFromPage {
    SGR26MenuSession *session = self;
    [self closePage:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            // Spotify took its card down for the page (Sleep timer's): the menu opens as a tap on the ⋯ opens it, on
            // the rows stored, with a card asked for afresh.
            if (!session.presented.presentingViewController && session.front) openFreshMenu((SGR26MenuFront *)session.front);
            else [session reopenWith:[session menu]];
        });
    }];
}

// A menu of the session's opened again from the ⋯, from code. From the hidden anchor inside the ⋯ for the player's
// too, as a menu that waited for its rows is (readRows): one asked of the mod's button over the ⋯ never came.
- (void)reopenWith:(UIMenu *)menu {
    SGR26MenuAnchor *anchor = self.anchor;
    if ([anchor isKindOfClass:SGR26MenuFront.class] && anchor.superview) anchor = anchorIn(anchor.superview);
    // The sheet may be gone by now: Spotify takes its card down before it presents Sleep timer's sheet from the player
    // (phone, 2026-11-03). The page is what the menu needs then.
    BOOL sheetUp = self.presented.presentingViewController || (_pagePresented && _page.presentingViewController);
    if (!anchor.window || !sheetUp || self.revealed) {
        SGLog(@"system menu: the menu could not open again (%@)", !anchor.window ? @"the ⋯ left the screen" : self.revealed ? @"Spotify's sheet is shown" : @"Spotify's sheet and page are gone");
        [self dismissAll];
        return;
    }
    self.anchor = anchor;
    self.ended = NO;
    self.pick = nil;
    _menuGone = NO;
    _reopening = YES;
    anchor.session = self;
    anchor.menu = menu;
    anchor.userInteractionEnabled = YES;
    openAnchorMenu(anchor, ^BOOL{ return !self->_reopening; });
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_reopening) return;
        self->_reopening = NO;
        self.ended = YES;
        anchor.userInteractionEnabled = NO;
        anchor.session = nil;
        SGLog(@"system menu: the menu did not open again, Spotify's sheet shown");
        if (self->_page) [self revealPage];
        else [self reveal];
    });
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
        if (sheet.presentingViewController && !sheet.isBeingDismissed) [sheet.presentingViewController dismissViewControllerAnimated:NO completion:nil];
    };
    if (page.presentingViewController && !page.isBeingDismissed) [page.presentingViewController dismissViewControllerAnimated:NO completion:dropSheet];
    else dropSheet();
}

- (BOOL)hidesPinnedSortRow:(NSString *)title identifier:(NSString *)identifier {
    NSString *sortTitle = nil;
    BOOL visible = NO;
    UIView *source = SGRPlaylistMoreSortSource(self.spotify ?: self.anchor.superview, &sortTitle, &visible);
    return source && visible && SGRPlaylistMatchesSortRow(sortTitle, title, identifier);
}

- (NSArray<UIMenuElement *> *)rowElements {
    NSMutableArray<UIMenuElement *> *groups = [NSMutableArray array];
    for (NSArray<SGRSheetRow *> *group in _groups) {
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
        for (SGRSheetRow *row in group) {
            if (!row.quick && ![self hidesPinnedSortRow:row.title identifier:row.identifier])
                [actions addObject:[self elementFor:row]];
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
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray<NSArray<NSDictionary *> *> *groups = [defaults arrayForKey:storedKey(self.kind)];
    NSString *from = self.kind;
    if (![groups isKindOfClass:NSArray.class] && self.fallbackKind.length) {
        groups = [defaults arrayForKey:storedKey(self.fallbackKind)];
        from = self.fallbackKind;
    }
    if (![groups isKindOfClass:NSArray.class]) return nil;
    // The quick items the stored rows' sheet had, for this menu's quick row (pageElements:).
    if (!self.items && !sg_quickSeen[self.kind ?: @""]) {
        NSArray *quick = [defaults arrayForKey:[storedKey(from) stringByAppendingString:@".quick"]];
        if ([quick isKindOfClass:NSArray.class]) {
            if (!sg_quickSeen) sg_quickSeen = [NSMutableDictionary dictionary];
            sg_quickSeen[self.kind ?: @""] = quick;
        }
    }
    __weak SGR26MenuSession *weakSelf = self;
    NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];
    for (NSArray<NSDictionary *> *group in groups) {
        if (![group isKindOfClass:NSArray.class]) continue;
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
        for (NSDictionary *row in group) {
            NSString *title = [row isKindOfClass:NSDictionary.class] ? row[@"title"] : nil;
            if (![title isKindOfClass:NSString.class] || [self hidesPinnedSortRow:title identifier:row[@"identifier"]]) continue;
            NSString *identifier = [row[@"identifier"] isKindOfClass:NSString.class] ? row[@"identifier"] : nil;
            // Rows stored before the menu itself had them.
            if (self.items && SGRMenuIsGoRow(identifier) && ![row[@"enabled"] isEqual:@NO]) continue;
            UIImage *image = SGRContextMenuStoredGlyph(title, row);
            UIAction *action = [UIAction actionWithTitle:title image:image identifier:nil handler:^(UIAction *picked) {
                weakSelf.pick = ^{ [weakSelf fireTitle:title identifier:identifier]; };
            }];
            NSString *subtitle = row[@"subtitle"];
            if ([subtitle isKindOfClass:NSString.class]) action.subtitle = subtitle;
            else subtitle = nil;
            if ([row[@"enabled"] isEqual:@NO]) action.attributes = UIMenuElementAttributesDisabled;
            UIMenu *page = [row[@"enabled"] isEqual:@NO] ? nil : [self storedPageMenuFor:title identifier:identifier image:image subtitle:action.subtitle];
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
            if (row.quick || !row.title.length) continue;
            NSMutableDictionary *stored = [@{@"title": row.title, @"enabled": @(row.enabled)} mutableCopy];
            if (row.subtitle.length) stored[@"subtitle"] = row.subtitle;
            if (row.identifier.length) stored[@"identifier"] = row.identifier;
            [rows addObject:stored];
        }
        if (rows.count) [groups addObject:rows];
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (!groups.count) return;
    SGRContextMenuStoreGlyphs(_groups);
    // A page's quick items go with its rows, which leave them out, so a menu opened from the stored rows after a relaunch
    // has its quick row too.
    if (!self.items) {
        NSArray<NSString *> *quick = sg_quickSeen[self.kind ?: @""] ?: @[];
        for (NSString *kind in @[self.kind ?: @"", self.fallbackKind ?: @""]) {
            NSString *key = [storedKey(kind) stringByAppendingString:@".quick"];
            if (kind.length && ![[defaults arrayForKey:key] isEqual:quick]) [defaults setObject:quick forKey:key];
        }
    }
    if (![[defaults arrayForKey:storedKey(self.kind)] isEqual:groups]) [defaults setObject:groups forKey:storedKey(self.kind)];
    if (self.fallbackKind.length && ![self.kind isEqualToString:self.fallbackKind]) rememberPage(self.kind);
    if (self.fallbackKind.length && ![[defaults arrayForKey:storedKey(self.fallbackKind)] isEqual:groups]) {
        [defaults setObject:groups forKey:storedKey(self.fallbackKind)];
    }
}

// The live rows came while More shows the stored ones or the loading row: More is put right in place.
- (void)refreshMore {
    if (!self.displayed || self.ended) return;
    NSArray<UIMenuElement *> *live = [self rowElements];
    // A page's menu that opened on stored rows: the whole of it is put right, as it shows.
    if (!self.items) {
        if (!_showedStored) return;
        NSArray<UIMenuElement *> *whole = [self pageElements:live];
        [self.anchor.contextMenuInteraction updateVisibleMenuWithBlock:^UIMenu *(UIMenu *visible) {
            if (![visible.identifier isEqualToString:kTopMenu]) return visible;
            return [visible menuByReplacingChildren:whole];
        }];
        return;
    }
    // More is a section of the menu up now, so the menu up is the top one: its More child is put right.
    [self.anchor.contextMenuInteraction updateVisibleMenuWithBlock:^UIMenu *(UIMenu *visible) {
        if ([visible.identifier isEqualToString:kMoreMenu]) return [visible menuByReplacingChildren:live];
        if (![visible.identifier isEqualToString:kTopMenu]) return visible;
        NSMutableArray<UIMenuElement *> *children = [visible.children mutableCopy];
        NSUInteger at = [children indexOfObjectPassingTest:^BOOL(UIMenuElement *child, NSUInteger index, BOOL *stop) {
            return [child isKindOfClass:UIMenu.class] && [((UIMenu *)child).identifier isEqualToString:kMoreMenu];
        }];
        if (at == NSNotFound) return visible;
        children[at] = [(UIMenu *)children[at] menuByReplacingChildren:live];
        return [visible menuByReplacingChildren:children];
    }];
}

- (UIAction *)actionFor:(SGRSheetRow *)row {
    __weak SGR26MenuSession *weakSelf = self;
    UIAction *action = [UIAction actionWithTitle:row.title image:row.image identifier:nil handler:^(UIAction *picked) {
        weakSelf.pick = ^{ [weakSelf fire:row]; };
    }];
    action.subtitle = row.subtitle;
    // The mod's own rows alone: a row of Spotify's counts as checked for any glyph at its end.
    if (row.control && row.checked) action.state = UIMenuElementStateOn;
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
    __weak SGR26MenuSession *weakSelf = self;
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
    NSMutableString *shown = [NSMutableString string];
    __weak SGR26MenuSession *weakSelf = self;
    UIMenu *group = SGRMenuGoGroup(^BOOL(NSString *number) {
        BOOL has = self->_groups ? [self rowForQuick:number] != nil : seen ? [seen containsObject:number] : SGRMenuKindGoes(self.kind);
        if (has) [shown appendFormat:@"%@; ", number];
        return has;
    }, ^(NSString *number) {
        weakSelf.pick = ^{ [weakSelf fireQuick:number]; };
    });
    _goShown = shown;
    return group;
}

// The mod's items for the player, the lyrics switch among them only while Spotify's sheet has its row: by the rows once
// they are in, by the last sheet of this kind before.
- (NSArray<UIMenuElement *> *)ownItems {
    SGRSheetRow *row = [self rowForQuick:kLyricsRow];
    BOOL has = _groups ? row != nil : [sg_quickSeen[self.kind ?: @""] containsObject:kLyricsRow];
    _switchShown = has;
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
    __weak SGR26MenuSession *weakSelf = self;
    UIAction *passed = [UIAction actionWithTitle:item.title image:item.image identifier:item.identifier handler:^(UIAction *picked) {
        weakSelf.pick = ^{ [weakSelf fireQuick:kLyricsRow]; };
    }];
    passed.subtitle = item.subtitle;
    if (row && !row.enabled) passed.attributes = UIMenuElementAttributesDisabled;
    items[at] = passed;
    return items;
}

// The group `identifier` of a menu's groups put right: replaced, taken out (nil), or put in at `place`.
static void putGroup(NSMutableArray<UIMenuElement *> *children, NSString *identifier, UIMenu *group, NSUInteger place) {
    NSUInteger at = [children indexOfObjectPassingTest:^BOOL(UIMenuElement *child, NSUInteger index, BOOL *stop) {
        return [child isKindOfClass:UIMenu.class] && [((UIMenu *)child).identifier isEqualToString:identifier];
    }];
    if (at != NSNotFound && group) children[at] = group;
    else if (at != NSNotFound) [children removeObjectAtIndex:at];
    else if (group) [children insertObject:group atIndex:place];
}

// The rows came in while the menu is up: the quick row, and Go to Album and Go to Artist, are put right if they changed them.
- (void)refreshQuickRow {
    if (!self.items || !self.displayed || self.ended) return;
    NSString *before = _quickShown, *goBefore = _goShown;
    UIMenu *quick = [self quickRow], *go = [self goGroup];
    BOOL quickChanged = ![before isEqualToString:_quickShown], goChanged = ![goBefore isEqualToString:_goShown];
    if (!quickChanged && !goChanged) return;
    if (quickChanged) SGLog(@"system menu: the quick row is now %@(was %@)", _quickShown.length ? _quickShown : @"empty ", before.length ? before : @"empty");
    [self.anchor.contextMenuInteraction updateVisibleMenuWithBlock:^UIMenu *(UIMenu *visible) {
        // Only the top level, never a submenu that happens to be showing.
        if (![visible.identifier isEqualToString:kTopMenu]) return visible;
        NSMutableArray<UIMenuElement *> *children = [visible.children mutableCopy];
        if (quickChanged) putGroup(children, kQuickMenu, quick, 0);
        if (goChanged) putGroup(children, SGRMenuGoIdentifier, go, quick ? 1 : 0);
        return [visible menuByReplacingChildren:children];
    }];
}

// The same for the lyrics switch among the mod's items.
- (void)refreshOwnItems {
    if (!self.items || !self.displayed || self.ended || _switchShown == ([self rowForQuick:kLyricsRow] != nil)) return;
    NSArray<UIMenuElement *> *ours = [self ownItems];
    [self.anchor.contextMenuInteraction updateVisibleMenuWithBlock:^UIMenu *(UIMenu *visible) {
        if (![visible.identifier isEqualToString:kTopMenu]) return visible;
        NSMutableArray<UIMenuElement *> *children = [visible.children mutableCopy];
        for (NSUInteger i = 0; i < children.count; i++) {
            UIMenu *group = (UIMenu *)children[i];
            if ([group isKindOfClass:UIMenu.class] && [group.identifier isEqualToString:kOwnMenu]) children[i] = [group menuByReplacingChildren:ours];
        }
        return [visible menuByReplacingChildren:children];
    }];
}

#pragma mark the rows

- (void)rowsFailed {
    SGLog(@"system menu: Spotify's sheet had no rows %.0f s after it came", kQuickWait);
    _failed = YES;
    NSArray<dispatch_block_t> *waiting = _whenRead;
    _whenRead = [NSMutableArray array];
    for (dispatch_block_t block in waiting) block();
}

- (void)pollRows {
    if (_poll) return;
    __weak SGR26MenuSession *weakSelf = self;
    CFTimeInterval started = CACurrentMediaTime();
    // In the common modes, so a scroll through the menu does not hold the rows back.
    // timer: exact (a 0.1 s poll for the menu's rows, which the user waits to see; it ends when they are read or the menu ends)
    _poll = [NSTimer timerWithTimeInterval:kRowsPoll repeats:YES block:^(NSTimer *timer) {
        SGR26MenuSession *session = weakSelf;
        if (!session || (session.ended && !session->_waiting) || [session readRows]) {
            [timer invalidate];
            if (session) session->_poll = nil;
        } else if (!session->_waiting && CACurrentMediaTime() - started >= kQuickWait) {
            // The sheet came with no rows: the menu says so. A pick made after this waits for them again (fireQuick:).
            [timer invalidate];
            session->_poll = nil;
            [session rowsFailed];
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:_poll forMode:NSRunLoopCommonModes];
}

// Reads the sheet's rows once it has them, and runs what waited for them. Whether they are read.
- (BOOL)readRows {
    if (_groups) return YES;
    if ([self.sheet isKindOfClass:SGRLibraryCreateSheetClass()]) {
        NSArray<SGRSheetRow *> *rows = SGRReadLibraryCreateRows(self.sheet.viewIfLoaded);
        if (!rows.count) return NO;
        _groups = @[rows];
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
        self.anchor.menu = [UIMenu menuWithTitle:@"" image:nil identifier:kTopMenu options:0 children:[self pageElements:[self rowElements]]];
    }
    if (self.openWhenRead && !self.ended && !self.displayed) {
        self.openWhenRead = NO;
        sg_waiting = nil;
        if (self.song && ![self.song isEqualToString:songOf(self.spotify)]) {
            // The list moved while the menu waited, and the ⋯ is another song's now.
            lightRow(self.spotify, NO);
            [self menuEnded];
            return YES;
        }
        // From the hidden anchor inside the ⋯, as the page's menus opened from Spotify's sheet are (present): the mod's
        // button over the ⋯ had turned the touch down, and a menu asked of it from code then never came (Spotify's
        // sheet shown instead, a second later).
        UIView *button = self.anchor.superview;
        if (button) {
            self.anchor = anchorIn(button);
            [self present];
        }
        // Should the menu not come up, Spotify's sheet is shown, so the tap still gets its options.
        __weak SGR26MenuSession *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGR26MenuSession *session = weakSelf;
            if (!session || session.displayed || session.ended || session.revealed) return;
            SGLog(@"system menu: the page's menu did not open from code, Spotify's sheet shown");
            [session reveal];
        });
    }

    NSArray<dispatch_block_t> *waiting = _whenRead;
    _whenRead = [NSMutableArray array];
    for (dispatch_block_t block in waiting) block();
    [self refreshQuickRow];
    [self refreshOwnItems];
    [self refreshMore];
    return YES;
}

- (SGRSheetRow *)rowAt:(NSIndexPath *)path inTable:(UITableView *)table {
    return SGRContextMenuReadRow(table, path);
}

- (NSArray<SGRSheetRow *> *)modRows:(NSArray<UIControl *> *)controls {
    NSMutableArray<SGRSheetRow *> *rows = [NSMutableArray array];
    for (UIControl *control in controls) {
        SGRSheetRow *row = [SGRSheetRow new];
        row.control = control;
        row.title = control.accessibilityLabel;
        row.image = SGRContextMenuGlyph(control, row.title);
        row.enabled = YES;
        row.checked = control.selected;
        [rows addObject:row];
    }
    return rows;
}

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
    __weak SGR26MenuSession *weakSelf = self;
    if (!_whenRead) _whenRead = [NSMutableArray array];
    [_whenRead addObject:^{ [weakSelf fireQuickNow:quick]; }];
    if (self.direct) [self requestSheet];
    if (self.presented) [self pollRows];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kQuickWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGR26MenuSession *session = weakSelf;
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
        __weak SGR26MenuSession *weakSelf = self;
        if (!_whenRead) _whenRead = [NSMutableArray array];
        [_whenRead addObject:^{
            SGR26MenuSession *session = weakSelf;
            // No sheet came for the pick: it is not asked for once more.
            if (session && (session->_groups || session.presented)) [session fireTitle:title identifier:identifier];
        }];
        [self requestSheet];
        if (self.presented) [self pollRows];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kQuickWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGR26MenuSession *session = weakSelf;
            if (!session || !session->_waiting) return;
            session->_waiting = NO;
            SGLog(@"system menu: the sheet had no rows %.0f s after %@ was picked, Spotify's sheet shown", kQuickWait, title);
            [session reveal];
        });
        return;
    }
    _waiting = NO;
    for (NSArray<SGRSheetRow *> *group in _groups) {
        for (SGRSheetRow *row in group) {
            if ([row.title isEqualToString:title] && (!identifier || [row.identifier isEqualToString:identifier])) {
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
        __weak SGR26MenuSession *weakSelf = self;
        [self closePage:^{ [weakSelf fire:row]; }];
        return;
    }
    sg_firing = self;
    _rowPresented = NO;
    _firedRow = row;
    _firedPlain = [self opensPlainPage:row.title];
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
        UINavigationController *navigation = self.sheet.navigationController;
        SGLog(@"system menu: the row picked (%@) left Spotify's sheet up without pushing a page, so it is shown (it holds %@%@)", row.title,
              navigation ? [[navigation.viewControllers valueForKey:@"class"] componentsJoinedByString:@" > "] : NSStringFromClass(self.sheet.class),
              still.presentedViewController ? [NSString stringWithFormat:@", and presents %@", NSStringFromClass(still.presentedViewController.class)] : @"");
        [self reveal];
    });
}

// The menu is gone. A pick is fired now, on the sheet still hidden under it; anything else leaves the sheet
// nothing to do, so it goes. Done a turn later, once the menu's own presentation is off the sheet.
- (void)menuEnded {
    if (self.ended) return;
    self.ended = YES;
    void (^pick)(void) = self.pick;
    self.pick = nil;
    if (pick && self.song && CACurrentMediaTime() - self.shownAt < kDoubleTap) {
        SGLog(@"system menu: a row picked %.2f s after the menu came up is a second tap on the ⋯, not a pick", CACurrentMediaTime() - self.shownAt);
        pick = nil;
    }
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

// Spotify's sheet as it would have been: what the menu falls back to, and what a row that opens a page of
// the sheet's own leads to. Speed and pitch's block comes back into it (SGPlayerMenuReplacedIOS26).
// The sheet unseen and out of the way of touches, so one left up for any reason never stands between a finger
// and the player.
- (void)hide {
    UIView *container = self.container;
    container.alpha = 0;
    container.userInteractionEnabled = NO;
}

- (void)reveal {
    if (self.revealed || !self.presented) return;
    self.revealed = YES;
    lightRow(self.spotify, NO);
    UIView *container = self.container;
    raiseHost(container.window);
    container.userInteractionEnabled = YES;
    SGRAnimate(SGRMotionFade, ^{ container.alpha = 1; }, nil);
    [self.sheet.viewIfLoaded setNeedsLayout];
}

@end

// The session on the sheet or a controller it is inside of. With `fresh`, as the sheet appears, a session whose
// menu has opened is an earlier showing's (a controller Spotify kept and shows again): it is let go, so this
// showing is looked at afresh rather than left to a session that is over.
static SGR26MenuSession *sessionFor(UIViewController *controller, BOOL fresh) {
    for (UIViewController *vc = controller; vc; vc = vc.parentViewController) {
        SGR26MenuSession *session = objc_getAssociatedObject(vc, &kSessionKey);
        if (!session) continue;
        if (!fresh || !session.opened || session.direct) return session;
        SGLog(@"system menu: a ⋯ sheet appears again holding an earlier showing's session (on %@), let go", NSStringFromClass(vc.class));
        objc_setAssociatedObject(vc, &kSessionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return nil;
}

BOOL SGPlayerMenuReplacedIOS26(UIViewController *menu) {
    SGR26MenuSession *session = sessionFor(menu, NO);
    return session && !session.revealed;
}

#pragma mark - the ⋯

// The mod's button over `button`, made the first time, on top of it and as large.
static SGR26MenuFront *frontOver(UIView *button) {
    SGR26MenuFront *front = objc_getAssociatedObject(button, &kFrontKey);
    if (!front) {
        front = [SGR26MenuFront buttonWithType:UIButtonTypeCustom];
        front.showsMenuAsPrimaryAction = YES;
        // Spotify's order, top to bottom, wherever the menu opens: UIKit turns a menu opening upward from its button
        // upside down otherwise, its first row last.
        front.preferredMenuElementOrder = UIContextMenuConfigurationElementOrderFixed;
        front.menu = [UIMenu menuWithChildren:@[]];
        front.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        front.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        front.isAccessibilityElement = YES;
        front.accessibilityTraits = UIAccessibilityTraitButton;
        front.spotify = (UIControl *)button;
        objc_setAssociatedObject(button, &kFrontKey, front, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // VoiceOver reaches the mod's button rather than Spotify's ⋯, with the ⋯'s own words, so it opens the menu too.
    // The words are read on every pass: a row's cell is used again for another song.
    if (button.accessibilityLabel.length) front.accessibilityLabel = button.accessibilityLabel;
    if (button.isAccessibilityElement) button.isAccessibilityElement = NO;
    if (!front.accessibilityLabel.length) front.accessibilityLabel = SGL(@"More");
    if (front.superview != button) [button addSubview:front];
    else if (button.subviews.lastObject != front) [button bringSubviewToFront:front];
    if (!CGRectEqualToRect(front.frame, button.bounds)) front.frame = button.bounds;
    return front;
}

void SGRSystemMenuWatchIOS26(UIView *button, SGRMenuItems items, SGRMenuKind kind) {
    if (![button isKindOfClass:UIControl.class]) return;
    SGR26MenuFront *before = objc_getAssociatedObject(button, &kFrontKey);
    BOOL placed = before.superview != button || !CGRectEqualToRect(before.frame, button.bounds);
    SGR26MenuFront *front = frontOver(button);
    front.items = items;
    front.kind = kind;
    if (!before) SGLog(@"system menu: the %@ (%@) opens the menu from a button of the mod's over it", items ? @"player's ⋯" : @"page's pinned ⋯",
                       NSStringFromClass(button.class));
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

UIControl *SGRSystemMenuFrontIOS26(UIView *button) {
    return objc_getAssociatedObject(button, &kFrontKey);
}

static SGR26MenuAnchor *anchorIn(UIView *host) {
    SGR26MenuAnchor *anchor = objc_getAssociatedObject(host, &kAnchorKey);
    if (!anchor) {
        anchor = [SGR26MenuAnchor buttonWithType:UIButtonTypeCustom];
        anchor.showsMenuAsPrimaryAction = YES;
        anchor.preferredMenuElementOrder = UIContextMenuConfigurationElementOrderFixed;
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

// A menu of the player's ⋯ opened from code as a tap on it opens one: a session of its own on the rows stored, and
// Spotify's sheet asked for once it is up (shown). From the hidden anchor inside the ⋯, as readRows opens one.
static void openFreshMenu(SGR26MenuFront *front) {
    UIView *button = front.superview;
    if (!front.window || !button) return;
    SGR26MenuSession *session = [SGR26MenuSession new];
    session.direct = YES;
    session.opened = YES;
    session.touchedAt = session.takenAt = CACurrentMediaTime();
    session.front = front;
    session.spotify = front.spotify;
    session.items = front.items;
    session.kind = front.kind ? front.kind() : nil;
    if (front.row) rowKinds(front.spotify, session);
    else if (!front.items) pageKinds(front.spotify, session);
    SGR26MenuAnchor *anchor = anchorIn(button);
    session.anchor = anchor;
    anchor.session = session;
    anchor.menu = [session menu];
    anchor.userInteractionEnabled = YES;
    openAnchorMenu(anchor, ^BOOL{ return session.displayed; });
    dispatch_async(dispatch_get_main_queue(), ^{
        if (session.displayed) return;
        anchor.userInteractionEnabled = NO;
        anchor.session = nil;
        SGLog(@"system menu: the menu did not open again from the ⋯");
    });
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
static void pageKinds(UIView *button, SGR26MenuSession *session) {
    UIViewController *page = nil;
    for (UIResponder *r = button.nextResponder; r && !page; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) page = (UIViewController *)r;
    }
    if (!page) return;
    NSString *identity = pageIdentity(page, button);
    session.fallbackKind = [@"page." stringByAppendingString:NSStringFromClass(page.class)];
    session.kind = identity.length ? [@"page." stringByAppendingString:identity] : session.fallbackKind;
}

#pragma mark - a song's ⋯

// The row of a list Spotify's ⋯ is in, song or episode: Encore's list row (albums, playlists, artists and shows) or the
// element of a song found by Search, which has none. Nil for a ⋯ that is in no row (a page's header, a card on Home).
static UIView *rowOf(UIView *button) {
    static Class listRow;
    if (!listRow) listRow = NSClassFromString(kListRowClass);
    for (UIView *view = button.superview; view; view = view.superview) {
        if ([view isKindOfClass:listRow] || [view.accessibilityIdentifier isEqualToString:@"Components.UI.TrackRowSearch"]) return view;
        if ([view isKindOfClass:UICollectionViewCell.class] || [view isKindOfClass:UITableViewCell.class]) return nil;
    }
    return nil;
}

// What tells one song's row from another's: the words VoiceOver reads for it, and the ⋯'s identifier, which ends in the
// track's id on some pages.
static NSString *songOf(UIView *button) {
    return [NSString stringWithFormat:@"%@ %@", rowOf(button).accessibilityLabel ?: @"", button.accessibilityIdentifier ?: @""];
}

// The kinds a row's menu is stored under: the page it is on, and its kind of page. The songs of one page have the same
// rows but for a title or two (Add to Liked Songs, Remove from Liked Songs), so a menu opens on those of the song before.
static void rowKinds(UIView *button, SGR26MenuSession *session) {
    UIViewController *page = nil;
    for (UIResponder *r = button.nextResponder; r && !page; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) page = (UIViewController *)r;
    }
    session.song = songOf(button);
    if (!page) return;
    NSString *identity = pageIdentity(page, nil);
    NSArray<NSString *> *parts = [identity componentsSeparatedByString:@":"];
    session.fallbackKind = [NSString stringWithFormat:@"row.%@.%@", NSStringFromClass(page.class), parts.count > 1 ? parts[1] : @""];
    session.kind = identity.length ? [@"row." stringByAppendingString:identity] : session.fallbackKind;
}

// The card a row sits in, which its light fills: a podcast's About tab has the episode's row filled by Encore's own
// background layer. Also the mark of a row that takes no light (SGRUnlitRowIdentifier, Search's first result). Nil for a
// row straight on the page.
static UIView *cardBehind(UIView *row) {
    for (UIView *view = row; view.superview; view = view.superview) {
        if ([view isKindOfClass:UICollectionViewCell.class] || [view isKindOfClass:UITableViewCell.class]) return nil;
        for (UIView *behind in view.superview.subviews) {
            if (behind == view) break;
            if ([behind.accessibilityIdentifier isEqualToString:SGRUnlitRowIdentifier]) return behind;
            if (behind.backgroundColor && behind.layer.cornerRadius > 0 && behind.bounds.size.height >= row.bounds.size.height) return behind;
        }
    }
    return nil;
}

static CAShapeLayer *cardFillOf(UIView *row) {
    for (CALayer *layer in row.layer.sublayers) {
        if (![layer.name isEqualToString:@"com.spotify.encore.backgroundLayer"] || ![layer isKindOfClass:CAShapeLayer.class]) continue;
        CAShapeLayer *fill = (CAShapeLayer *)layer;
        return fill.path && fill.fillColor && CGColorGetAlpha(fill.fillColor) > 0 ? fill : nil;
    }
    return nil;
}

// The row whose menu is up, on a lighter surface, so it is clear which song the menu is for: the menu covers half of it.
static void lightRow(UIView *button, BOOL lit) {
    SGR26MenuFront *front = objc_getAssociatedObject(button, &kFrontKey);
    if (!front.row) return;
    UIView *light = objc_getAssociatedObject(front, &kLitKey);
    if (!lit) {
        if (!light) return;
        objc_setAssociatedObject(front, &kLitKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGRAnimate(SGRMotionFade, ^{ light.alpha = 0; }, ^(BOOL finished) { [light removeFromSuperview]; });
        return;
    }
    UIView *row = rowOf(button);
    if (light || !row) return;
    CAShapeLayer *fill = cardFillOf(row);
    UIView *card = fill ? row : cardBehind(row), *under = card ?: row;
    if ([card.accessibilityIdentifier isEqualToString:SGRUnlitRowIdentifier]) return;
    light = [[UIView alloc] initWithFrame:card ? card.bounds : CGRectInset(row.bounds, kLitInset, 0)];
    light.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    light.userInteractionEnabled = NO;
    light.backgroundColor = [UIColor colorWithWhite:1 alpha:kLitAlpha];
    light.layer.cornerRadius = card ? card.layer.cornerRadius : kLitRadius;
    light.layer.cornerCurve = kCACornerCurveContinuous;
    light.alpha = 0;
    [under insertSubview:light atIndex:0];
    if (fill) {
        // Encore's fill is a layer of the row's, over its first subview, with the card's corners in its path.
        [row.layer insertSublayer:light.layer above:fill];
        CAShapeLayer *corners = [CAShapeLayer layer];
        corners.path = fill.path;
        light.layer.mask = corners;
    }
    objc_setAssociatedObject(front, &kLitKey, light, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGRAnimate(SGRMotionFade, ^{ light.alpha = 1; }, nil);
}

static void watchRow(UIView *button) {
    if (!button.window || ![button.accessibilityIdentifier hasPrefix:@"Components.UI.ContextMenuButton"] || !rowOf(button)) return;
    // VoiceOver takes the mod's button for the ⋯ only where it took the ⋯: a playlist's row is one element, its ⋯ none.
    BOOL first = !objc_getAssociatedObject(button, &kFrontKey), element = button.isAccessibilityElement;
    SGR26MenuFront *front = frontOver(button);
    front.row = YES;
    if (first || element) front.isAccessibilityElement = element;
}

// Whether this sheet is a watched ⋯'s, and if so its session, with the sheet's presentation now the menu's.
// `via` says which way in asked, for the log.
static SGR26MenuSession *takeOver(UIViewController *presented, NSString *via) {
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
    SGR26MenuSession *session = [SGR26MenuSession new];
    session.touchedAt = touchedAt;
    session.takenAt = CACurrentMediaTime();
    session.presented = presented;
    session.anchor = anchorIn(button);
    if (!library) pageKinds(button, session);
    if (!library) SGRPinnedMoreSpend();
    objc_setAssociatedObject(presented, &kSessionKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGLog(@"system menu: the ⋯ sheet taken over %@ (%@)", via, session.items ? @"the player's" : @"a page's");
    return session;
}

// Should neither appearance call come to a sheet taken over as it laid out, its menu opens once its
// presentation is over all the same: looked at every tenth of a second for up to 3 s.
static void openWhenUp(SGR26MenuSession *session, UIViewController *sheet, int tries) {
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
    SGR26MenuSession *session = sg_firing;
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
    // The sheet the player's menu asked Spotify for: into the mod's window, unseen.
    SGR26MenuSession *requesting = sg_requesting;
    // Once its menu has closed or its ⋯ has left the screen, the user can have opened something else: only a sheet is
    // taken then.
    if (requesting && ((!requesting.ended && requesting.anchor.window) || mayHoldSheet(presented)) && in != sg_host
        && CACurrentMediaTime() - sg_requestedAt <= kRequestWindow && !SGIsAlertController(presented)) {
        sg_requesting = nil;
        [requesting adoptSheet:presented from:self completion:completion];
        return;
    }
    SGR26MenuSession *firing = sg_firing;
    // A row's page as a sheet of its own (Sleep timer's), hidden, its rows read into the menu. Spotify presents it from
    // the player, which UIKit turns down while the player's menu is up (a submenu keeps it up): it goes up from the hidden
    // sheet instead, over which it stays hidden.
    if (firing && [firing takePage:presented presented:YES]) {
        UIViewController *from = firing.presented;
        while (from.presentedViewController && !from.presentedViewController.isBeingDismissed) from = from.presentedViewController;
        if (!from.viewIfLoaded.window) from = self;
        SGLog(@"system menu: the row picked presents %@ from %@, which goes up from %@, hidden, read for the menu", controllersIn(presented),
              NSStringFromClass(self.class), NSStringFromClass(from.class));
        comesFrom(presented, firing.spotify);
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
    SGR26MenuSession *hosted = sg_hosted;
    if (in && in == sg_host && hosted && !hosted.revealed && presented != hosted.presented) {
        UIViewController *from = hosted.presenter;
        while (from.presentedViewController && !from.presentedViewController.isBeingDismissed) from = from.presentedViewController;
        if (from) {
            SGLog(@"system menu: %@ presented from Spotify's hidden sheet goes up from %@ instead", NSStringFromClass(presented.class), NSStringFromClass(from.class));
            comesFrom(presented, hosted.spotify);
            sg_redirecting = YES;
            [from presentViewController:presented animated:animated completion:completion];
            sg_redirecting = NO;
            return;
        }
    }
    SGR26MenuSession *session = takeOver(presented, @"as it is presented");
    if (!session) {
        %orig;
        return;
    }
    %orig(presented, NO, ^{
        if (completion) completion();
        [session open];
    });
}
%end

// In a wide window (an iPad, an open iPhone Duo) Spotify's sheets are popovers from the control touched, and UIKit presents a
// popover in the window its source view is in, whichever controller it is asked of. One the mod puts up in another window
// gets the menu's ⋯ as its source there. Without it the ⋯'s sheet went to Spotify's window, where the open menu had it
// refused. Changed here, as UIKit asks for the controller: read any earlier, UIKit names the sheet itself as its presenter,
// and one Spotify centers in its presenter would have none to be centered in.
%hook _TtC22NavigationUI_SheetImpl20TransitionController
- (UIPresentationController *)presentationControllerForPresentedViewController:(UIViewController *)presented presentingViewController:(UIViewController *)presenting sourceViewController:(UIViewController *)source {
    UIPresentationController *controller = %orig;
    UIView *more = objc_getAssociatedObject(presented, &kMoreKey);
    UIWindow *window = source.viewIfLoaded.window;
    if (!more || !window || ![controller isKindOfClass:UIPopoverPresentationController.class]) return controller;
    UIPopoverPresentationController *popover = (UIPopoverPresentationController *)controller;
    if (popover.sourceView.window == window) return controller;
    popover.sourceView = window;
    popover.sourceRect = [window convertRect:[more convertRect:more.bounds toView:nil] fromWindow:more.window];
    return controller;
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
    SGR26MenuSession *session = sessionFor(sheet, NO);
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
    SGR26MenuSession *session = sessionFor((UIViewController *)self, YES);
    if (!session) session = takeOver((UIViewController *)self, @"as it appears");
    if (session && !session.revealed) [session hide];
    hidePageSheet((UIViewController *)self);
    if (session && !session.direct) dispatch_async(dispatch_get_main_queue(), ^{ [session tryEarly]; });
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    SGR26MenuSession *session = sessionFor((UIViewController *)self, NO);
    if (session && !session.opened) [session open];
}
%end

// The pinned ⋯ of the playlist, album, artist and profile pages opens its menu the way the player's does: a button of the
// mod's over it takes the touch and opens the menu at once, on the rows that page had last, and Spotify's sheet is asked
// for once the menu is up, in the mod's window, its rows put in as they come. Opened from Spotify's sheet instead (the
// takeover below, still there for a ⋯ the Kit does not pin), a menu took two taps now and then and opened on a loading
// row.
static void watchPinnedMore(SGRMirrorButton *button) {
    SGRSystemMenuWatchIOS26(button, nil, nil);
}

%ctor {
    if (!SGRedesignedUI() || SGBelowiOS26()) return;
    %init;
    SGRPinnedMoreHook = watchPinnedMore;
    // Spotify's two buttons for the ⋯ of a row: albums, artists, shows and Search have the first, playlists the second.
    NSArray<NSString *> *buttons = @[@"_TtC19LegacyUI_ECMCoreKitP33_7AC6ABDB5A3E514EA5239D6986C3C90912EncoreButton",
                                     @"_TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button8Tertiary"];
    for (NSString *name in buttons) SGRPassView(NSClassFromString(name), ^(UIView *button) { watchRow(button); });
    SGRequireClasses([buttons arrayByAddingObject:kListRowClass]);
    SGRPassController(SGRLibraryCreateSheetClass(), ^(UIViewController *controller) {
        SGR26MenuSession *session = sessionFor(controller, NO);
        if (!session) {
            UIViewController *outer = outermost(controller);
            if (!outer.isBeingPresented && !controller.viewIfLoaded.window) return;
            session = takeOver(outer, @"as the create sheet appears");
            if (session) openWhenUp(session, controller, 0);
        }
        if (session && !session.revealed) [session hide];
    });
    SGRequireClasses(@[kSheetClass, @"_TtC22NavigationUI_SheetImpl20TransitionController"]);
}
