#import "SGPage.h"
#import "SGPageStyle.h"
#import "SGRestartBar.h"
#import "Core/SGCore.h"


// Spotify's navigation controller asserts that everything on its stack is one of its own pages
// (SPNavigationController.m:645, "[viewController conformsToProtocol:@protocol(SPTPageController)]"),
// and the tab bar asks it for that page on every tab tap to log the interaction. A plain view
// controller of the mod's pushed onto that stack therefore takes the app down the next time a tab
// is pressed, from wherever it was left. The pages below answer the protocol's two questions
// instead and are registered as conforming at load; if the protocol is gone they are presented
// rather than pushed, so a rename in some later Spotify costs the push, not the app.
static BOOL sg_pagesConform;

static char kPageKey;   // on a page of another library's

BOOL SGIsPage(id object) {
    return [object isKindOfClass:SGPage.class] || objc_getAssociatedObject(object, &kPageKey) != nil;
}

void SGPageLoads(UITableViewController *page) {
    if (![page isKindOfClass:SGPage.class]) objc_setAssociatedObject(page, &kPageKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    page.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    SGDressTable(page.tableView);
}

void SGPageAppears(UITableViewController *page) { SGShowRestartBar(page, YES); }

void SGPageGoes(UITableViewController *page) {
    // Still on top, it is its tab that goes: Spotify may empty the stack of a hidden tab, which calls no page.
    UIViewController *next = page.navigationController.topViewController;
    if (next == page || !SGIsPage(next)) SGShowRestartBar(page, NO);
}

// A page's name in the bar, its type shrunk to fit: UIKit's own title cuts a long one ("Заблокированные исполнители и
// треки", or many at the large text sizes). A title view gets the room the bar's buttons leave.
@interface SGPageTitle : UILabel
- (void)shrinkToFit;
@end

@implementation SGPageTitle

// As far as 11 pt: at the largest text sizes the bar's type is over twice its usual one.
- (void)shrinkToFit {
    [super setAdjustsFontSizeToFitWidth:YES];
    [super setMinimumScaleFactor:MIN(1, 11 / self.font.pointSize)];
}

// UIKit turns both off as the bar takes the label for its title.
- (void)setAdjustsFontSizeToFitWidth:(BOOL)adjusts { [self shrinkToFit]; }
- (void)setMinimumScaleFactor:(CGFloat)factor { [self shrinkToFit]; }

@end

@implementation SGPage

- (void)fitTitle {
    // Below iOS 26 the redesign puts its capsule on UIKit's own title (Redesigned/Pages/ModPageBar.x).
    if (SGRedesignedUI() && SGBelowiOS26()) return;
    UINavigationItem *item = self.navigationItem;
    UINavigationBar *bar = self.navigationController.navigationBar;
    // A page with a title view of its own keeps it.
    if (!bar || (item.titleView && ![item.titleView isKindOfClass:SGPageTitle.class])) return;
    SGPageTitle *label = (SGPageTitle *)item.titleView;
    if (!label) {
        if (!self.title.length) return;
        label = [SGPageTitle new];
        label.textAlignment = NSTextAlignmentCenter;
        label.accessibilityTraits = UIAccessibilityTraitHeader;
    }
    NSDictionary *look = (item.standardAppearance ?: bar.standardAppearance).titleTextAttributes;
    label.font = look[NSFontAttributeName] ?: [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    label.textColor = look[NSForegroundColorAttributeName] ?: UIColor.whiteColor;
    [label shrinkToFit];
    label.text = self.title;
    [label sizeToFit];
    item.titleView = label;
}

- (void)setTitle:(NSString *)title {
    [super setTitle:title];
    [self fitTitle];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    SGPageLoads(self);
}

// Every pushed settings page shares the same navigation chrome, not only
// the pages built from SGModSection rows. The helpers gate the platform/look.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (SGOnGlassSheet(self)) self.tableView.backgroundColor = UIColor.clearColor;
    SGDressPageBar(self);
    [self fitTitle];
    SGPageAppears(self);
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    SGFitPageColumn(self);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGDressPageBar(self);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    SGDressPageBar(self);
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    SGUndressPageBar(self);
    SGPageGoes(self);
}

// The cards let the sheet's glass through.
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    if (SGOnGlassSheet(self)) cell.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    SGPlacePageBar(self);
}

// Asked for all the same where a page has none: without the views the table keeps its own spacing, not the pages' heights.
- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    return nil;
}

- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    return nil;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    return CGFLOAT_MIN;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if (![previous.preferredContentSizeCategory isEqualToString:self.traitCollection.preferredContentSizeCategory]) {
        [self.tableView reloadData];
        [self fitTitle];
    }
}

- (NSString *)spt_pageIdentifier {
    return @"spotifyglass";
}

- (NSURL *)spt_pageURI {
    return [NSURL URLWithString:@"spotify:internal:spotifyglass"];
}

@end

void SGRegisterPages(void) {
    // Swift's own name for the protocol, which is what the runtime registers it under.
    Protocol *page = objc_getProtocol("_TtP19Tome_PageAttributes17SPTPageController_") ?: objc_getProtocol("SPTPageController");
    sg_pagesConform = page && class_addProtocol(SGPage.class, page);
    if (!sg_pagesConform) SGLog(@"SPTPageController not found, the mod's pages are presented instead of pushed");
}

void SGShowPage(UIViewController *owner, UIViewController *page) {
    if (owner.navigationController && sg_pagesConform) [owner.navigationController pushViewController:page animated:YES];
    else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:page];
        SGPresentDark(nav);
        [owner presentViewController:nav animated:YES completion:nil];
    }
}
