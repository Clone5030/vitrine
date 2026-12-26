// Redesign: Spotify's sheets that only pick one value of a short list are menus at the control that opened them, with a
// checkmark on the current value: the library's sort, a playlist's and Liked Songs' sort (from iOS 26; below it
// ContextMenu.x already does that one), and a show's sort and filter.
//
// Spotify's sheet still comes up, unseen, as the ⋯'s does (ContextMenu.x): its rows are read off it and a pick is made
// on it, so what a pick does is Spotify's. A sheet that does not read, or a pick that cannot be made, shows the sheet.
//
// The sort sheet is SPTSortingFilteringPickerViewController, the data source and delegate of its own table, over an
// SPTSortingFilteringViewModel (ObjC metadata of the 9.2.10 binary). Which list is being sorted is told by the picker's
// delegate. A show's is SortAndFilterBottomSheetViewController: each SortAndFilterBottomSheetRow answers -tapped and
// holds a SortAndFilterBottomSheetRowControl with a Bool ivar isActive.
//
// Main thread only.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "SGRContextMenuRows.h"
#import "SGRDropdownController.h"

@interface SPTSortingFilteringViewModel : NSObject
- (NSInteger)numberSections;
- (NSInteger)numberItemsInSectionIndex:(NSInteger)section;
- (id)titleForItemAtIndexPath:(NSIndexPath *)path;
- (BOOL)isItemSelectedAtIndexPath:(NSIndexPath *)path;
- (BOOL)isItemDisabledAtIndexPath:(NSIndexPath *)path;
- (BOOL)isAscendingOrderAtIndexPath:(NSIndexPath *)path;
- (BOOL)shouldUseOrderIconInsteadOfCheckmarkAtIndexPath:(NSIndexPath *)path;
- (id)availableFilterRules;
@end

@interface SPTSortingFilteringPickerViewController : UIViewController <UITableViewDelegate>
- (SPTSortingFilteringViewModel *)viewModel;
- (UITableView *)tableView;
- (id)delegate;
@end

@interface UIView (SGRShowSortRow)
- (void)tapped;
@end

// How recent the last touch has to be for a sheet to be its doing.
static const CFTimeInterval kTouchWindow = 3;
// How often, and how many times, an unread sheet is read again: about each frame, for the 1.5 s it may take.
static const NSTimeInterval kPoll = 1.0 / 60;
static const NSUInteger kTries = 90;
// How long a pick's sheet has to go by itself, and a menu to come up.
static const NSTimeInterval kSettle = 1;
// The menu comes up over the control, so the second of two quick taps lands on one of its rows. From when a pick counts, as
// under the ⋯ (ContextMenuNative26.x).
static const NSTimeInterval kDoubleTap = 0.5;

static char kSessionKey;

// The last touch let go: its control's frame on the screen, and when.
static CGRect sg_touchRect;
static CFTimeInterval sg_touchAt;

static void noteTouch(UITouch *touch) {
    UIWindow *window = touch.window;
    if (!window) return;
    CGPoint point = [touch locationInView:window];
    CGRect rect = CGRectMake(point.x - 12, point.y - 12, 24, 24);
    for (UIView *view = touch.view; view && view != window; view = view.superview) {
        if (![view isKindOfClass:UIControl.class] && !(view.accessibilityTraits & UIAccessibilityTraitButton)) continue;
        if (view.bounds.size.height <= 80) rect = [view convertRect:view.bounds toView:window];
        break;
    }
    sg_touchRect = [window convertRect:rect toCoordinateSpace:window.screen.coordinateSpace];
    sg_touchAt = CACurrentMediaTime();
}

@interface SGRChoice : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) UIImage *image;
@property (nonatomic) BOOL checked, enabled;
// Makes the pick on Spotify's sheet; NO when it cannot be made.
@property (nonatomic, copy) BOOL (^pick)(void);
@end
@implementation SGRChoice
@end

@class SGRChoiceAnchor;

@interface SGRChoiceSession : NSObject
// The sheet's page, and what UIKit presented it in.
@property (nonatomic, weak) UIViewController *content, *outer;
@property (nonatomic, strong) SGRChoiceAnchor *anchor;
// From iOS 26, the window the menu is in.
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic) CFTimeInterval takenAt, shownAt;
// The showing this session is of: a page shown again has another one.
@property (nonatomic, weak) UIPresentationController *showing;
// The touched control, in the screen's coordinates: a later touch moves sg_touchRect.
@property (nonatomic) CGRect touchRect;
@property (nonatomic) NSUInteger tries, waits;
@property (nonatomic) BOOL shown, revealed, ended;
@property (nonatomic, copy) BOOL (^pick)(void);
// The groups of choices: nil while the sheet has not built them yet, empty for a sheet to leave as Spotify's.
@property (nonatomic, copy) NSArray<NSArray<SGRChoice *> *> *(^read)(UIViewController *content);
- (void)hide;
- (void)attempt;
- (void)menuEnded;
@end

// The page of the menu's window. UIKit presents a menu from the controller its button is in, and one that is itself being
// presented has to finish first: from the sheet's own page the menu waited for the sheet's 0.5 s slide, unseen as it was
// (iOS 27.0). This one is free at once. It lies over the app from the moment the sheet is hidden, so a second quick tap
// opens nothing behind it, and turns and shows the status bar as the app's page does.
@interface SGRChoicePage : UIViewController
@property (nonatomic, weak) SGRChoiceSession *session;
@property (nonatomic, weak) UIViewController *under;
@end

@implementation SGRChoicePage
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return self.under ? self.under.supportedInterfaceOrientations : super.supportedInterfaceOrientations;
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

// A touch gets here only with no menu up. Once one has had its time to come, the touch puts the sheet away.
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    SGRChoiceSession *session = self.session;
    if (session && CACurrentMediaTime() - session.takenAt > kSettle) [session menuEnded];
}
@end

// UIKit makes a menu's window the key one, and what looks for the app's page by that (SGTopController, the skip notices)
// would find this one, which is about to go.
@interface SGRChoiceSheetWindow : UIWindow
@end

@implementation SGRChoiceSheetWindow
- (BOOL)canBecomeKeyWindow { return NO; }
@end

// An invisible button where the touched control is, which only hosts the menu.
@interface SGRChoiceAnchor : UIButton
@property (nonatomic, weak) SGRChoiceSession *session;
@end

@implementation SGRChoiceAnchor
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willDisplayMenuForConfiguration:configuration animator:animator];
    self.session.shown = YES;
    self.session.shownAt = CACurrentMediaTime();
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willEndForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willEndForConfiguration:configuration animator:animator];
    SGRChoiceSession *session = self.session;
    if (session) [session menuEnded];
    else [self removeFromSuperview];
}
@end

@implementation SGRChoiceSession {
    NSHashTable<UIView *> *_dimmings;
}

// A sheet Spotify took down with its menu up leaves no button and no window over the screen.
- (void)dealloc {
    [_anchor removeFromSuperview];
    _window.hidden = YES;
    [self restorePresenterDimming];
}

- (void)coverApp {
    UIWindow *app = self.outer.presentingViewController.viewIfLoaded.window;
    UIWindowScene *scene = app.windowScene;
    if (!scene) return;
    UIWindow *window = [[SGRChoiceSheetWindow alloc] initWithWindowScene:scene];
    window.frame = app.frame;
    window.windowLevel = UIWindowLevelNormal + 3;   // over the landscape player's (PlayerLandscape.x)
    window.backgroundColor = UIColor.clearColor;
    window.tintColor = app.tintColor;
    window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    SGRChoicePage *page = [SGRChoicePage new];
    page.session = self;
    page.under = app.rootViewController;
    page.view.backgroundColor = UIColor.clearColor;
    window.rootViewController = page;
    window.hidden = NO;
    self.window = window;
}

- (void)hide {
    if (self.revealed) return;
    UIView *container = self.outer.presentationController.containerView;
    container.alpha = 0;
    container.userInteractionEnabled = NO;
    [self hidePresenterDimming];
}

// A page sheet also darkens the page under it from inside that page, outside its own container (ContextMenu.x's
// hidePresenterDimmerForContainer: does the same for the ⋯). An empty mask, so UIKit still animates the view.
- (void)hidePresenterDimming {
    UIView *root = self.outer.presentingViewController.viewIfLoaded;
    for (UIView *branch = root; branch && branch != root.window; branch = branch.superview) {
        if (!SGClassIs(branch.class, @"UIDropShadowView")) continue;
        for (UIView *dimming in branch.subviews) {
            if (!SGClassIs(dimming.class, @"UIDimmingView") || [root isDescendantOfView:dimming] || dimming.layer.mask) continue;
            dimming.layer.mask = [CALayer layer];
            if (!_dimmings) _dimmings = [NSHashTable weakObjectsHashTable];
            [_dimmings addObject:dimming];
        }
    }
}

- (void)restorePresenterDimming {
    for (UIView *dimming in _dimmings) dimming.layer.mask = nil;
    [_dimmings removeAllObjects];
}

// The anchor and its window go once the menu has shrunk back into it. Touches are the app's again at once.
- (void)finish {
    self.ended = YES;
    SGRChoiceAnchor *anchor = self.anchor;
    UIWindow *window = self.window;
    anchor.userInteractionEnabled = NO;
    window.userInteractionEnabled = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [anchor removeFromSuperview];
        window.hidden = YES;
    });
    self.anchor = nil;
    self.window = nil;
    self.pick = nil;
}

- (void)reveal {
    if (self.revealed) return;
    self.revealed = YES;
    [self restorePresenterDimming];
    UIView *container = self.outer.presentationController.containerView;
    container.userInteractionEnabled = YES;
    SGRAnimate(SGRMotionFade, ^{ container.alpha = 1; }, nil);
    [self finish];
}

- (void)dismiss {
    [self dismissTrying:3];
}

// Through the sheet's presenter, so whatever is still on the sheet goes with it. Never an unseen sheet left up: should UIKit
// turn the dismissal down it is asked again, and at last the sheet is shown.
- (void)dismissTrying:(NSUInteger)tries {
    UIViewController *outer = self.outer;
    if (!outer.presentingViewController || outer.presentationController != self.showing) {
        [self restorePresenterDimming];
        return;
    }
    if (!tries) {
        SGLog(@"redesign choice menu: the sheet did not go, shown");
        [self reveal];
        return;
    }
    if (!outer.isBeingDismissed) [outer.presentingViewController dismissViewControllerAnimated:NO completion:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self dismissTrying:tries - 1]; });
}

- (void)attempt {
    if (self.revealed || self.ended) return;
    UIViewController *content = self.content, *outer = self.outer;
    if (!content || !outer.presentingViewController || outer.isBeingDismissed) {
        [self finish];
        return;
    }
    [self hide];
    // From iOS 26 the menu does not wait for the unseen sheet to slide in: it is in a window of its own.
    BOOL early = SGBelowiOS26() && outer.isBeingPresented;
    NSArray<NSArray<SGRChoice *> *> *groups = early || !content.viewIfLoaded.window ? nil : self.read(content);
    if (!groups) {
        if (++self.tries <= kTries) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kPoll * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self attempt]; });
        } else {
            SGLog(@"redesign choice menu: the sheet did not read, shown");
            [self reveal];
        }
        return;
    }
    if (!groups.count || ![self present:groups]) {
        SGLog(@"redesign choice menu: no menu for this sheet, shown");
        [self reveal];
    }
}

- (BOOL)present:(NSArray<NSArray<SGRChoice *> *> *)groups {
    UIWindow *window = self.content.viewIfLoaded.window;
    if (!window) return NO;
    __weak SGRChoiceSession *weakSelf = self;
    NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];
    for (NSArray<SGRChoice *> *group in groups) {
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
        for (SGRChoice *choice in group) {
            BOOL (^pick)(void) = choice.pick;
            UIAction *action = [UIAction actionWithTitle:choice.title image:choice.image
                                              identifier:[SGRDropdownSortOption stringByAppendingFormat:@".%lu.%@", (unsigned long)elements.count, choice.title]
                                                 handler:^(UIAction *picked) {
                SGRChoiceSession *session = weakSelf;
                if (CACurrentMediaTime() - session.shownAt >= kDoubleTap) session.pick = pick;
            }];
            if (choice.checked) action.state = UIMenuElementStateOn;
            if (!choice.enabled) action.attributes = UIMenuElementAttributesDisabled;
            [actions addObject:action];
        }
        [elements addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:actions]];
    }
    UIMenu *menu = [UIMenu menuWithChildren:elements];
    SGRChoiceAnchor *anchor = [SGRChoiceAnchor buttonWithType:UIButtonTypeCustom];
    anchor.session = self;
    // UIKit brings a menu up only from a view whose controller can present, and the app's is presenting this sheet.
    UIView *host = SGBelowiOS26() ? window : self.window.rootViewController.view;
    if (!host) return NO;
    anchor.frame = [host convertRect:self.touchRect fromCoordinateSpace:window.screen.coordinateSpace];
    anchor.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    anchor.accessibilityElementsHidden = YES;
    [host addSubview:anchor];
    self.anchor = anchor;
    if (SGBelowiOS26()) {
        self.shown = SGRDropdownPresent(anchor, menu, ^(UIMenuElement *selected) {
            if (selected) SGRDropdownPerformAction(selected);
            [weakSelf menuEnded];
        });
        return self.shown;
    }
    if (@available(iOS 17.4, *)) {
        anchor.menu = menu;
        anchor.showsMenuAsPrimaryAction = YES;
        anchor.preferredMenuElementOrder = UIContextMenuConfigurationElementOrderFixed;
        [anchor performPrimaryAction];
        // Should UIKit not bring it up, Spotify's sheet rather than a screen that does nothing.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSettle * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRChoiceSession *session = weakSelf;
            if (session && !session.shown && !session.ended && !session.revealed) {
                SGLog(@"redesign choice menu: the menu did not come up, Spotify's sheet shown");
                [session reveal];
            }
        });
        return YES;
    }
    return NO;
}

// A turn later, so the menu's own presentation is off the sheet and the pick's handler has run.
- (void)menuEnded {
    dispatch_async(dispatch_get_main_queue(), ^{ [self settle]; });
}

- (void)settle {
    if (self.ended || self.revealed) return;
    // A quick tap can end the menu while the sheet still slides in, and UIKit takes no dismissal before it is up.
    if (self.outer.isBeingPresented && ++self.waits <= kTries) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kPoll * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self settle]; });
        return;
    }
    BOOL (^pick)(void) = self.pick;
    if (!pick) {
        [self finish];
        [self dismiss];
        return;
    }
    if (!pick()) {
        SGLog(@"redesign choice menu: the pick could not be made, Spotify's sheet shown");
        [self reveal];
        return;
    }
    [self finish];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSettle * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self dismiss]; });
}

@end

#pragma mark - the sheets

// The sort picker's rows off its view model. A picker with filters is a choice of several, and stays Spotify's.
static NSArray<NSArray<SGRChoice *> *> *sortChoices(UIViewController *controller) {
    SPTSortingFilteringPickerViewController *picker = (SPTSortingFilteringPickerViewController *)controller;
    if (![picker respondsToSelector:@selector(viewModel)] || ![picker respondsToSelector:@selector(tableView)] ||
        ![picker respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) return @[];
    SPTSortingFilteringViewModel *model = picker.viewModel;
    UITableView *table = picker.tableView;
    if (!model || !table) return nil;
    for (NSString *name in @[@"numberSections", @"numberItemsInSectionIndex:", @"titleForItemAtIndexPath:", @"isItemSelectedAtIndexPath:",
                             @"isItemDisabledAtIndexPath:", @"isAscendingOrderAtIndexPath:",
                             @"shouldUseOrderIconInsteadOfCheckmarkAtIndexPath:", @"availableFilterRules"]) {
        if (![model respondsToSelector:NSSelectorFromString(name)]) return @[];
    }
    id filters = model.availableFilterRules;
    if ([filters respondsToSelector:@selector(count)] && [(NSArray *)filters count]) return @[];
    NSInteger sections = model.numberSections;
    if (sections != table.numberOfSections) return nil;
    NSMutableArray<NSArray<SGRChoice *> *> *groups = [NSMutableArray array];
    __weak SPTSortingFilteringPickerViewController *weakPicker = picker;
    for (NSInteger section = 0; section < sections; section++) {
        NSInteger count = [model numberItemsInSectionIndex:section];
        if (count != [table numberOfRowsInSection:section]) return nil;
        NSMutableArray<SGRChoice *> *group = [NSMutableArray array];
        for (NSInteger row = 0; row < count; row++) {
            NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:section];
            NSString *title = [model titleForItemAtIndexPath:path];
            if (![title isKindOfClass:NSString.class] || !title.length) return @[];
            SGRChoice *choice = [SGRChoice new];
            choice.title = title;
            choice.checked = [model isItemSelectedAtIndexPath:path];
            choice.enabled = ![model isItemDisabledAtIndexPath:path];
            // The order's arrow, as the sheet draws in place of its tick: picking the row again turns it around.
            if (choice.checked && [model shouldUseOrderIconInsteadOfCheckmarkAtIndexPath:path])
                choice.image = [UIImage systemImageNamed:[model isAscendingOrderAtIndexPath:path] ? @"arrow.up" : @"arrow.down"];
            choice.pick = ^BOOL {
                SPTSortingFilteringPickerViewController *live = weakPicker;
                UITableView *list = live.tableView;
                if (!list.window || section >= list.numberOfSections || row >= [list numberOfRowsInSection:section] ||
                    ![[live.viewModel titleForItemAtIndexPath:path] isEqual:title]) return NO;
                [live tableView:list didSelectRowAtIndexPath:path];
                return YES;
            };
            [group addObject:choice];
        }
        if (group.count) [groups addObject:group];
    }
    return groups.count ? groups : nil;
}

static BOOL isActive(UIView *control) {
    Ivar ivar = class_getInstanceVariable(control.class, "isActive");
    return ivar && (*((const uint8_t *)(__bridge const void *)control + ivar_getOffset(ivar)) & 1);
}

// A show's rows, top to bottom, a new group after each heading or divider: one value of the order, one of the filter.
static NSArray<NSArray<SGRChoice *> *> *showChoices(UIViewController *controller) {
    UIView *root = controller.viewIfLoaded;
    [root layoutIfNeeded];
    Class rowClass = NSClassFromString(@"_TtC26ShowPage_SortAndFilterImpl27SortAndFilterBottomSheetRow");
    if (!rowClass) return @[];
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    SGForEachView(root, ^(UIView *view) {
        if (!SGRContextMenuShowsIn(view, root) || view.bounds.size.height < 1) return;
        if ([view isKindOfClass:rowClass] || SGClassNamed(view.class, @"SortAndFilterBottomSheetSectionHeading") ||
            SGClassNamed(view.class, @"SortAndFilterBottomSheetDivider")) [found addObject:view];
    });
    [found sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ya = [a convertRect:a.bounds toView:root].origin.y, yb = [b convertRect:b.bounds toView:root].origin.y;
        return ya < yb ? NSOrderedAscending : ya > yb ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableArray<NSArray<SGRChoice *> *> *groups = [NSMutableArray array];
    NSMutableArray<SGRChoice *> *group = [NSMutableArray array];
    BOOL anyActive = NO;
    for (UIView *view in found) {
        if (![view isKindOfClass:rowClass]) {
            if (group.count) [groups addObject:group];
            group = [NSMutableArray array];
            continue;
        }
        UIView *control = SGFirstView(view, ^BOOL(UIView *sub) { return SGClassNamed(sub.class, @"SortAndFilterBottomSheetRowControl"); });
        NSString *title = SGRContextMenuLabels(view).firstObject.text;
        if (!control || !title.length || ![view respondsToSelector:@selector(tapped)]) return nil;
        SGRChoice *choice = [SGRChoice new];
        choice.title = title;
        choice.checked = isActive(control);
        choice.enabled = view.userInteractionEnabled;
        anyActive |= choice.checked;
        __weak UIView *weakRow = view;
        choice.pick = ^BOOL {
            UIView *row = weakRow;
            if (!row.window) return NO;
            [row tapped];
            return YES;
        };
        [group addObject:choice];
    }
    if (group.count) [groups addObject:group];
    // With no row ticked the sheet has not been filled in yet, or says its state some other way: not guessed.
    return groups.count && anyActive ? groups : nil;
}

// The pass on every layout and appearance of a sheet's page: the first one of a showing takes it, the rest keep it unseen.
static void take(UIViewController *content, NSArray<NSArray<SGRChoice *> *> *(^read)(UIViewController *)) {
    UIViewController *outer = content;
    while (outer.parentViewController) outer = outer.parentViewController;
    SGRChoiceSession *session = objc_getAssociatedObject(content, &kSessionKey);
    if (session && !(session.ended && outer.isBeingPresented && session.showing != outer.presentationController)) {
        if (!session.ended) [session hide];
        return;
    }
    if (!outer.presentingViewController || outer.isBeingDismissed || CACurrentMediaTime() - sg_touchAt > kTouchWindow) return;
    // Only a sheet of its own is hidden: never a page pushed onto the app's own stack.
    Class sheet = SGRSwiftClass(@"NavigationUI_SheetImpl", @"ContainerViewController");
    if (outer != content && !(sheet && [outer isKindOfClass:sheet])) return;
    session = [SGRChoiceSession new];
    session.content = content;
    session.outer = outer;
    session.showing = outer.presentationController;
    session.touchRect = sg_touchRect;
    session.read = read;
    session.takenAt = CACurrentMediaTime();
    objc_setAssociatedObject(content, &kSessionKey, session, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [session hide];
    if (!SGBelowiOS26()) [session coverApp];
    dispatch_async(dispatch_get_main_queue(), ^{ [session attempt]; });
}

// The library's sort on every iOS, a playlist's and Liked Songs' from iOS 26.
static BOOL isOurSort(UIViewController *controller) {
    if (![controller respondsToSelector:@selector(delegate)]) return NO;
    id delegate = ((SPTSortingFilteringPickerViewController *)controller).delegate;
    if (!delegate) return NO;
    return SGClassNamed([delegate class], @"YourLibrarySortingFilteringPickerController") ||
        (!SGBelowiOS26() && SGClassNamed([delegate class], @"PlaylistSortOptionsSheetPresenterImpl"));
}

%hook UIApplication
- (void)sendEvent:(UIEvent *)event {
    if (event.type == UIEventTypeTouches) {
        for (UITouch *touch in event.allTouches) {
            if (touch.phase == UITouchPhaseEnded) noteTouch(touch);
        }
    }
    %orig;
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRPassController(NSClassFromString(@"SPTSortingFilteringPickerViewController"), ^(UIViewController *controller) {
        if (isOurSort(controller)) take(controller, ^(UIViewController *page) { return sortChoices(page); });
    });
    SGRPassSwiftController(@"ShowPage_SortAndFilterImpl", @"SortAndFilterBottomSheetViewController", ^(UIViewController *controller) {
        take(controller, ^(UIViewController *page) { return showChoices(page); });
    });
}
