// The name in a page's bar against the place of the page's own title (README.md).
#import <UIKit/UIKit.h>
#import "Redesigned/Kit/SGRActionRow.h"
#import "Redesigned/Kit/SGRBarTitle.h"
#import "Redesigned/Kit/SGRField.h"
#import "Redesigned/Kit/SGRHeaderInfo.h"
#import "Redesigned/Kit/SGRTokens.h"

UIColor *SGRAccentColor(void) { return UIColor.greenColor; }
Class SGRSwiftClass(NSString *module, NSString *name) { return nil; }
BOOL SGRedesignAvailable(void) { return YES; }

static BOOL sideways;
BOOL SGRSideways(UIView *view) { return sideways; }
static CGFloat side;   // an iPhone Duo's, with its clock and tabs
UIEdgeInsets SGRSideInsets(UIView *view) { return UIEdgeInsetsMake(0, side, 0, 0); }

@implementation SGRMirrorButton
@end
@implementation SGRArtworkField
- (UIColor *)fieldColor { return UIColor.brownColor; }
@end
@implementation SGRHeaderInfo {
@public
    UILabel *_label;
}
- (NSString *)titleText { return _label.text; }
- (CGFloat)titleBottomIn:(UIView *)view { return CGRectIsEmpty(_label.frame) ? NAN : CGRectGetMaxY([self convertRect:_label.frame toView:view]); }
@end

@interface SGRFieldVeil : UIView
@end
@implementation SGRFieldVeil
@end
@interface SPTEncoreLabel : UIView
@end
@implementation SPTEncoreLabel
@end
@interface HeaderNavigationBar : UIView
@end
@implementation HeaderNavigationBar
@end

static int fails;
static void check(BOOL ok, NSString *what) {
    if (ok) return;
    fails++;
    printf("FAIL %s\n", what.UTF8String);
}

static void run(CGFloat width) {
    UIView *page = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 874)];
    SGRArtworkField *field = [[SGRArtworkField alloc] initWithFrame:page.bounds];
    [page addSubview:field];
    UIScrollView *list = [[UIScrollView alloc] initWithFrame:page.bounds];
    list.contentSize = CGSizeMake(width, 3000);
    [page addSubview:list];
    HeaderNavigationBar *bar = [HeaderNavigationBar new];
    SPTEncoreLabel *spotifys = [SPTEncoreLabel new];
    [bar addSubview:spotifys];
    [page addSubview:bar];
    SGRHeaderInfo *info = [[SGRHeaderInfo alloc] initWithFrame:CGRectMake(0, 0, width, 500)];
    info->_label = [[UILabel alloc] initWithFrame:CGRectZero];
    info->_label.text = @"A name far too long for any bar between two buttons of forty-four points";
    [info addSubview:info->_label];
    UIView *header = [[UIView alloc] initWithFrame:info.bounds];
    [header addSubview:info];
    [list addSubview:header];
    SGRMirrorButton *more = [[SGRMirrorButton alloc] initWithFrame:CGRectMake(width - 60, 62, 44, 44)];
    [page addSubview:more];

    // The header's first pass, before its text has a place.
    SGRBarTitleFollow(page, info, list, NO);
    [page layoutIfNeeded];
    UIView *title = page.subviews[page.subviews.count - 2], *shade = title.subviews.firstObject;
    UILabel *name = title.subviews.lastObject;
    check([name isKindOfClass:UILabel.class] && page.subviews.lastObject == more, @"the bar's name is not right under the pinned button");
    check(name.alpha == 0 && shade.alpha == 0, @"shown before the page has been laid out");
    check(spotifys.layer.mask != nil, @"Spotify's own name still shows");

    info->_label.frame = CGRectMake(16, 340, width - 32, 28);
    SGRBarTitleFollow(page, info, list, NO);
    check([name.text isEqualToString:info->_label.text], @"another name");
    check(CGRectGetMaxX(name.frame) < CGRectGetMinX(more.frame) && fabs(CGRectGetMidX(name.frame) - width / 2) < 0.5 &&
          CGRectGetMidY(name.frame) == CGRectGetMidY(more.frame), @"the name is not in the middle, clear of the button");

    CGFloat down[400], last = 0;
    int steps = 0;
    for (int y = 0; y < 400; y++) {
        list.contentOffset = CGPointMake(0, y);
        [page layoutIfNeeded];
        // As Spotify does to an album's header, on every step.
        header.alpha = 1 - y / 400.0;
        [title setNeedsLayout], [page layoutIfNeeded];
        check(y == 0 || header.alpha == 1, @"the page's own title is faded with its header");
        CGFloat top = 340 - y, bottom = 368 - y;
        down[y] = name.alpha;
        if (name.alpha > 0) check(top < 106 && bottom < 106, @"the name shows with the page's title not under the bar");
        if (name.alpha > 0) check(shade.alpha == 1, @"the name shows before the shade is in");
        check(name.alpha >= last, @"the name goes back on the way down");
        if (name.alpha > 0 && name.alpha < 1) steps++;
        last = name.alpha;
    }
    check(last == 1, @"the name never comes in whole");
    check(steps >= 20 && steps <= 26, [NSString stringWithFormat:@"the name takes %d points", steps]);
    for (int y = 399; y >= 0; y--) {
        list.contentOffset = CGPointMake(0, y);
        [page layoutIfNeeded];
        check(fabs(name.alpha - down[y]) < 0.02, @"another name on the way up than on the way down");
    }
    check(name.alpha == 0 && shade.alpha == 0, @"something is left in the bar at the top");
    check([title pointInside:CGPointMake(width / 2, 84) withEvent:nil] == NO, @"the bar takes touches with nothing in it");
    list.contentOffset = CGPointMake(0, 2000);
    [page layoutIfNeeded];
    check(name.alpha == 1, @"a jump down leaves the name out");
    check([title pointInside:CGPointMake(width / 2, 84) withEvent:nil] && ![title pointInside:CGPointMake(width / 2, 120) withEvent:nil],
          @"what is hidden under the bar can be tapped, or what shows under it cannot");
    list.contentOffset = CGPointZero;
    [page layoutIfNeeded];
    check(name.alpha == 0, @"a jump to the top leaves the name in");

    // Tabs pinned 6pt under the buttons.
    CGFloat under = CGRectGetMaxY(shade.frame);
    SGRBarTitleFollow(page, info, list, YES);
    check(under == 150 && CGRectGetMaxY(shade.frame) == 112, @"the shade is over pinned tabs, or short without them");
    NSArray<NSNumber *> *stops = ((CAGradientLayer *)shade.layer).locations;
    check(fabs(stops[1].doubleValue * 112 - 106) < 0.1, @"the shade is not whole behind the buttons");
    SGRBarTitleFollow(page, info, list, NO);

    side = 80;
    SGRBarTitleFollow(page, info, list, NO);
    check(fabs(CGRectGetMidX(name.frame) - (80 + width) / 2) < 0.5 && CGRectGetMaxX(name.frame) < CGRectGetMinX(more.frame),
          @"beside an iPhone Duo's side the name is not in the middle of what is left");
    side = 0;
    SGRBarTitleFollow(page, info, list, NO);

    // On its side the title rests between the buttons.
    sideways = YES;
    info->_label.frame = CGRectMake(300, 40, 300, 28);
    [title setNeedsLayout], [page layoutIfNeeded];
    check(name.alpha == 0 && shade.alpha == 0, @"sideways, the bar covers a title at rest");
    list.contentOffset = CGPointMake(0, 80);
    [page layoutIfNeeded];
    check(name.alpha == 1 && shade.alpha == 1, @"sideways, the name does not come in");
    sideways = NO;
    list.contentOffset = CGPointZero;

    // Something of Spotify's on top of all the page has, ⋯ too, and the veil of a page still waiting for its cover.
    UIView *late = [UIView new], *veil = [SGRFieldVeil new];
    [page addSubview:late];
    [page addSubview:veil];
    SGRBarTitleFollow(page, info, list, NO);
    check([page.subviews indexOfObject:title] == [page.subviews indexOfObject:late] + 1, @"the name is under what Spotify added last");
    check([page.subviews indexOfObject:more] > [page.subviews indexOfObject:title], @"the shade is over the pinned button");
    check([page.subviews indexOfObject:veil] > [page.subviews indexOfObject:title], @"the name shows over the veil");
    [veil removeFromSuperview];
    [late removeFromSuperview];
    [page bringSubviewToFront:more];

    // Something of Spotify's added over the page, and a second button beside the first.
    [page addSubview:[UIView new]];
    [page bringSubviewToFront:more];
    SGRMirrorButton *sort = [[SGRMirrorButton alloc] initWithFrame:CGRectMake(width - 112, 62, 44, 44)];
    [page addSubview:sort];
    SGRBarTitleFollow(page, info, list, NO);
    check([page.subviews indexOfObject:title] == page.subviews.count - 3, @"the name is not back over what Spotify added");
    check(CGRectGetMaxX(name.frame) < CGRectGetMinX(sort.frame), @"the name reaches the second button");
}

int main(void) {
    @autoreleasepool {
        run(402);
        run(1000);
    }
    puts(fails ? "FAIL" : "PASS");
    return fails != 0;
}
