// The settings pages' column (SGFitPageColumn) and the bars at its foot (SGPageBarSpan) at the sizes of an iPhone, an
// iPhone Duo in each pose and an iPad. The table is a stand-in that tells the size classes, the safe area and the margins
// a table in a window would, and the fold one for iOS 27.1's reserved region: no window is opened.
// Fails if a phone's page gets a column, the column is off the middle of the safe area or grows when laid out again, a
// closed Duo keeps the open one's sides or has the field under its side controls, or the search field crosses the fold or passes the column's edge.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Settings/SGPageStyle.h"

@interface Region : NSObject
@property (nonatomic) CGRect frame;
@end
@implementation Region
@end

@interface Host : UIView
@property (nonatomic) CGRect fold;
@end
@implementation Host
@end

// Added by name, as the page asks for it: an SDK that declares the method wants its own types.
static NSArray *regions(Host *self, SEL _cmd, id kind, NSUInteger options) {
    if (CGRectIsEmpty(self.fold) || !(options & 1)) return @[];
    Region *region = [Region new];
    region.frame = self.fold;
    return @[region];
}

@interface Table : UITableView
@property (nonatomic, weak) UIViewController *page;
@property (nonatomic, strong) UITraitCollection *traits;
@property (nonatomic) UIEdgeInsets screen;
@end
@implementation Table
- (UITraitCollection *)traitCollection { return self.traits ?: super.traitCollection; }
- (UIEdgeInsets)safeAreaInsets {
    UIEdgeInsets safe = self.screen, added = self.page.additionalSafeAreaInsets;
    return UIEdgeInsetsMake(safe.top + added.top, safe.left + added.left, safe.bottom + added.bottom, safe.right + added.right);
}
- (UIEdgeInsets)layoutMargins {
    UIEdgeInsets safe = self.safeAreaInsets;
    return UIEdgeInsetsMake(safe.top + 8, safe.left + 16, safe.bottom + 8, safe.right + 16);
}
@end

static int sg_failed;
static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    sg_failed += !ok;
}

static UITableViewController *sg_page;
static Table *sg_table;
static Host *sg_host;

static void resize(CGSize size, UIEdgeInsets safe, BOOL regularWidth, BOOL regularHeight, CGRect fold) {
    sg_host.frame = (CGRect){CGPointZero, size};
    sg_host.fold = fold;
    UITraitCollection *traits = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
        [UITraitCollection traitCollectionWithHorizontalSizeClass:regularWidth ? UIUserInterfaceSizeClassRegular : UIUserInterfaceSizeClassCompact],
        [UITraitCollection traitCollectionWithVerticalSizeClass:regularHeight ? UIUserInterfaceSizeClassRegular : UIUserInterfaceSizeClassCompact]]];
    sg_table.traits = traits;
    sg_table.screen = safe;
    sg_table.frame = sg_host.bounds;
    for (int i = 0; i < 3; i++) SGFitPageColumn(sg_page);   // each layout pass asks again
}

static CGFloat left(void) { return sg_table.layoutMargins.left; }
static CGFloat right(void) { return sg_host.bounds.size.width - sg_table.layoutMargins.right; }

static void expectPhone(NSString *name, UIEdgeInsets safe) {
    CGFloat x, width;
    check(UIEdgeInsetsEqualToEdgeInsets(sg_page.additionalSafeAreaInsets, UIEdgeInsetsZero), [name stringByAppendingString:@": the page adds no sides"]);
    check(left() - safe.left <= 20 && sg_table.layoutMargins.right - safe.right <= 20, [name stringByAppendingString:@": the system's own margins"]);
    check(!SGPageBarSpan(sg_host, sg_table, 480, &x, &width), [name stringByAppendingString:@": the bars place themselves"]);
    check(UIEdgeInsetsEqualToEdgeInsets(SGPageColumnSides(sg_table), UIEdgeInsetsZero), [name stringByAppendingString:@": no sides told"]);
}

static void expectColumn(NSString *name, UIEdgeInsets safe, CGFloat fold) {
    CGFloat x = 0, width = 0, usable = sg_host.bounds.size.width - safe.left - safe.right;
    CGFloat column = right() - left();
    check(column <= 674 && column >= MIN(672, usable - 40), [NSString stringWithFormat:@"%@: a column of %.1f", name, column]);
    check(fabs((left() + right()) / 2 - (safe.left + usable / 2)) < 1, [name stringByAppendingString:@": in the middle of the safe area"]);
    check(SGPageBarSpan(sg_host, sg_table, 480, &x, &width), [name stringByAppendingString:@": the column places the bars"]);
    if (fold) check(x == fold && fabs(x + width - right()) < 0.01, [NSString stringWithFormat:@"%@: the field from the fold to the column's edge, %.1f to %.1f", name, x, x + width]);
    else check(width == 480 && fabs(x + width / 2 - (left() + right()) / 2) < 0.01, [name stringByAppendingString:@": the field in the middle of the column"]);
}

int main(void) {
    @autoreleasepool {
        class_addMethod(Host.class, NSSelectorFromString(@"reservedRegionsOfKind:options:"), (IMP)regions, "@@:@Q");
        sg_host = [Host new];
        sg_page = [[UITableViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
        sg_table = [[Table alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
        sg_table.page = sg_page;
        sg_page.tableView = sg_table;

        UIEdgeInsets upright = {59, 0, 34, 0}, sideways = {0, 62, 21, 62};
        resize(CGSizeMake(393, 852), upright, NO, YES, CGRectZero);
        expectPhone(@"iPhone upright", upright);
        resize(CGSizeMake(956, 440), sideways, YES, NO, CGRectZero);
        expectPhone(@"large iPhone on its side", sideways);

        UIEdgeInsets open = {0, 0, 34, 84}, openUpright = {82, 0, 34, 0}, closed = {0, 0, 34, 84};
        CGRect fold = CGRectMake(455.5, 0, 40, 669);
        resize(CGSizeMake(951, 669), open, YES, YES, fold);
        expectColumn(@"Duo open sideways", open, CGRectGetMaxX(fold));
        resize(CGSizeMake(669, 951), openUpright, YES, YES, CGRectMake(0, 455.5, 669, 40));
        expectColumn(@"Duo open upright", openUpright, 0);
        resize(CGSizeMake(951, 669), open, YES, YES, fold);
        resize(CGSizeMake(466, 678), closed, NO, YES, CGRectZero);
        CGFloat x = 0, width = 0;
        check(UIEdgeInsetsEqualToEdgeInsets(sg_page.additionalSafeAreaInsets, UIEdgeInsetsZero), @"Duo closed after it was open: the page adds no sides");
        UIEdgeInsets sides = SGPageColumnSides(sg_table);
        check(sides.left == 0 && sides.right == closed.right, @"Duo closed: what a page lays out itself is told of the controls at the side");
        check(SGPageBarSpan(sg_host, sg_table, 480, &x, &width) && x == left() && x + width == right() && x + width < 466 - closed.right,
              @"Duo closed: the field as wide as the cards, clear of the controls at the side");

        UIEdgeInsets pad = {32, 0, 20, 0};
        resize(CGSizeMake(744, 1133), pad, YES, YES, CGRectZero);
        expectColumn(@"iPad mini upright", pad, 0);
        resize(CGSizeMake(1133, 744), pad, YES, YES, CGRectZero);
        expectColumn(@"iPad mini sideways", pad, 0);
        printf("%d failed\n", sg_failed);
    }
    return sg_failed ? 1 : 0;
}
