// The split of a page in two columns, by numbers seen on the devices (points, 2026-12-23).
#import "Redesigned/Kit/SGRWide.h"
#import "Redesigned/Kit/SGRSideways.h"
#import "Redesigned/Kit/SGRHeaderInfo.h"
#import "Core/SGViewTree.h"

// What SGRWide.m asks of the rest; the rule itself asks nothing.
BOOL SGRSideways(UIView *view) { return NO; }
UIEdgeInsets SGRSideInsets(UIView *view) { return UIEdgeInsetsZero; }
const CGFloat SGRHeaderInfoBottom = 14;
CGRect SGFoldIn(UIView *view) { return CGRectZero; }

static int sFailed;

static void one(const char *page, CGSize size, UIEdgeInsets safe, CGRect fold) {
    SGRWideSides s = SGRWideSidesFor(size, safe, fold);
    if (s.pane > 0) sFailed++, printf("FAIL %s: two columns, a pane of %.0f\n", page, s.pane);
    else printf("ok   %s: one column\n", page);
}

static void two(const char *page, CGSize size, UIEdgeInsets safe, CGRect fold) {
    SGRWideSides s = SGRWideSidesFor(size, safe, fold);
    CGFloat end = fold.size.width > 0 ? CGRectGetMinX(fold) : s.pane, songs = size.width - safe.right - s.pane;
    BOOL right = s.pane > 0 && s.cover >= 300 && s.cover <= 340 && s.leading >= safe.left + 20 && s.leading + s.cover <= end - 20 + 0.5
        && songs >= 300 && (fold.size.width <= 0 || s.pane == CGRectGetMaxX(fold));
    if (!right) sFailed++;
    printf("%s %s: a pane of %.1f, the cover %.0f wide at %.0f, %.0f for the songs\n", right ? "ok  " : "FAIL", page, s.pane, s.cover, s.leading, songs);
}

int main(void) {
    CGRect none = CGRectZero, fold = CGRectMake(455.5, 0, 40, 669);
    UIEdgeInsets pad = UIEdgeInsetsMake(64, 0, 92, 0), duo = UIEdgeInsetsMake(14, 0, 34, 84);
    two("iPad mini on its side", CGSizeMake(1117, 684), pad, none);
    two("iPad mini on its side, the player open", CGSizeMake(747, 684), pad, none);
    two("iPad Pro 13 on its side", CGSizeMake(1360, 984), pad, none);
    two("iPhone Duo open on its side", CGSizeMake(951, 669), duo, fold);
    // The fold right of the middle, as right-to-left text sees it.
    two("iPhone Duo mirrored", CGSizeMake(951, 669), UIEdgeInsetsMake(14, 84, 34, 0), CGRectMake(951 - 495.5, 0, 40, 669));
    one("iPad mini upright", CGSizeMake(728, 1093), pad, none);
    one("iPad Pro 13 on its side, the player open", CGSizeMake(980, 984), pad, none);
    one("iPhone Duo open upright", CGSizeMake(669, 951), UIEdgeInsetsMake(82, 0, 34, 0), none);
    one("iPhone Duo closed", CGSizeMake(466, 678), duo, none);
    one("iPad in half of the screen", CGSizeMake(560, 684), pad, none);
    one("a page before its first layout", CGSizeZero, UIEdgeInsetsZero, none);
    // The two sides of the limits.
    two("700 wide", CGSizeMake(700, 699), UIEdgeInsetsZero, none);
    one("699 wide", CGSizeMake(699, 600), UIEdgeInsetsZero, none);
    one("as tall as wide", CGSizeMake(800, 800), UIEdgeInsetsZero, none);
    printf(sFailed ? "%d failed\n" : "all right\n", sFailed);
    return sFailed ? 1 : 0;
}
